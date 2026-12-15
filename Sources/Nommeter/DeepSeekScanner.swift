import CZstd
import Foundation

/// DeepSeek Harness persists one row per event, normally in concatenated Zstandard frames.
/// Only the session header, model context and settled response metrics affect the ledger.
struct DeepSeekScanState: Codable {
    static let root = realHome.appendingPathComponent(".dsh/sessions", isDirectory: true)
    // JSON may escape "/" in event names. Match suffixes and check the decoded type below.
    static let filter = ["\"session\"", "end-seed\"", "context\"", "message\"", "attempt\"", "retry-started\""]
    private var session: String?
    private var waitingForSeed = false
    private var model: String?
    private var retries: [String: Int] = [:]
    private var entries: [String: UsageEntry] = [:]

    static func listFiles(in directory: URL = root) -> [LogFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles]) else { return [] }
        var latest: [String: (Int, LogFile)] = [:]
        for case let url as URL in files {
            guard files.level >= 3 else { continue }
            files.skipDescendants()
            let name = url.lastPathComponent
            guard name.range(of: #"^session(\.v[0-9]+)?\.jsonl(\.zstd)?$"#, options: .regularExpression) != nil,
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  let size = info.fileSize, size > 0 else { continue }
            let version = Int(name.split(separator: ".")[1].dropFirst()) ?? 0
            let folder = url.deletingLastPathComponent().path
            if let old = latest[folder], old.0 > version || (old.0 == version && old.1.url.pathExtension == "zstd") { continue }
            latest[folder] = (version, LogFile(url: url, size: size, mtime: info.contentModificationDate ?? .distantPast))
        }
        return latest.values.map { $0.1 }.sorted { $0.url.path < $1.url.path }
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let row = try? context.decoder.decode(LogObject.self, from: line), let type = row.string("type") else { return }
        if type == "session" {
            guard session == nil, let id = row.string("id"), (1...160).contains(id.utf8.count),
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }) else { return }
            session = id
            waitingForSeed = row.bool("isSeeded") == true
            return
        }
        guard let session, let data = row.object("data") else { return }
        if type == "session/end-seed", data.bool("inherited") == true {
            // Fork chains can contain several inherited boundaries. Only the final suffix belongs here.
            entries.removeAll()
            retries.removeAll()
            model = nil
            waitingForSeed = false
            return
        }
        guard !waitingForSeed else { return }
        if type == "request/context" {
            model = data.string("model").map { ModelName.clean($0).lowercased() }
            return
        }
        guard let turn = data.number("turn").flatMap(Int.init(exactly:)), turn >= 0,
              let step = data.number("step").flatMap(Int.init(exactly:)), step >= 0 else { return }
        let slot = "\(session):\(turn):\(step)"
        if type == "llm/retry-started" {
            retries[slot, default: 0] += 1
            return
        }
        guard type == "assistant/message" || type == "assistant/attempt",
              let time = row.number("time"), let date = validLogDate(Date(timeIntervalSince1970: time / 1000)),
              let usage = data.object("usage") ?? Self.streamUsage(data) else { return }
        let input = usage.tokens("inputTokens"), output = usage.tokens("outputTokens")
        let read = usage.tokens("cacheReadTokens"), write = usage.tokens("cacheWriteTokens")
        let total = input + output + read + write
        guard total > 0, usage.number("totalTokens") == nil || usage.tokens("totalTokens") == total else { return }
        let source = data.object("message")?.object("source")
        let name = ModelName.clean(source?.string("model") ?? model).lowercased()
        guard name != "unknown" else { return }
        // An attempt and its final message replace one another. A retry starts a new billed attempt.
        let key = "dsh:\(slot):\(retries[slot, default: 0])"
        entries[key] = UsageEntry(date: date, provider: .deepSeek, account: "dsh", model: name, input: input,
                                  cacheRead: read, cacheWrite5m: 0, cacheWrite1h: 0, output: output,
                                  fast: false, cacheWriteUnspecified: write > 0 ? write : nil)
    }

    private static func streamUsage(_ data: LogObject) -> LogObject? {
        data.objects("stream")?.last { $0.object("chunk")?.string("type") == "usage" }?.object("chunk")?.object("usage")
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }
}

extension ScanProgress {
    enum FrameResult { case complete, more, invalid }

    /// Resume only at complete frames ending on a line boundary. An interrupted write is
    /// retried on the next refresh. No decompressed text is written to disk.
    mutating func readZstd(_ handle: FileHandle, context: LineContext, budget: Int = 224 << 20) -> FrameResult {
        guard let stream = ZSTD_createDStream() else { return .invalid }
        defer { ZSTD_freeDStream(stream) }
        guard ZSTD_isError(ZSTD_initDStream(stream)) == 0,
              ZSTD_isError(ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 26)) == 0 else { return .invalid }
        var buffer = [UInt8](repeating: 0, count: ZSTD_DStreamOutSize())
        var pending = Data()
        let filter = state.filter
        // A Codex archive may be one large frame. Parse complete lines as we go,
        // committing only at a validated frame boundary so truncation rolls back.
        var staged = state
        let isCodex: Bool
        if case .codex = state { isCodex = true } else { isCodex = false }
        var frameComplete = false
        let initial = offset
        var expanded = 0
        var start = offset
        do {
            while let bytes = try handle.read(upToCount: 128 * 1024), !bytes.isEmpty {
                let ok = bytes.withUnsafeBytes { source -> Bool in
                    var input = ZSTD_inBuffer(src: source.baseAddress, size: source.count, pos: 0)
                    while input.pos < input.size {
                        let before = input.pos
                        let (remaining, written) = buffer.withUnsafeMutableBytes { dst -> (Int, Int) in
                            var output = ZSTD_outBuffer(dst: dst.baseAddress, size: dst.count, pos: 0)
                            let result = ZSTD_decompressStream(stream, &output, &input)
                            return (result, output.pos)
                        }
                        guard ZSTD_isError(remaining) == 0, input.pos > before || written > 0 else { return false }
                        // Bound work across all frames, including frames ending in a newline.
                        expanded += written
                        let consumed = start - initial + input.pos
                        guard expanded <= 256 << 20,
                              expanded <= 32 << 20 || expanded / 1024 <= consumed else { return false }
                        frameComplete = remaining == 0
                        let chunk = buffer.prefix(written)
                        if isCodex, let newline = chunk.lastIndex(of: 10) {
                            pending.append(contentsOf: chunk[...newline])
                            _ = forEachLine(in: pending, any: filter) { line in
                                if line.count <= Self.maxLineBytes { staged.feed(line, context) }
                            }
                            pending.removeAll(keepingCapacity: true)
                            pending.append(contentsOf: chunk[(newline + 1)...])
                        } else {
                            pending.append(contentsOf: chunk)
                        }
                        guard pending.count <= Self.maxLineBytes else { return false }
                        if frameComplete && (pending.isEmpty || pending.last == 10) {
                            if isCodex { state = staged }
                            else { _ = forEachLine(in: pending, any: filter) { state.feed($0, context) } }
                            pending.removeAll(keepingCapacity: true)
                            offset = start + input.pos
                            // Leave one frame of headroom and resume large, normal logs next scan.
                            if expanded >= budget { return true }
                        }
                    }
                    return true
                }
                guard ok else { return .invalid }
                if expanded >= budget && pending.isEmpty {
                    mark(handle)
                    return .more
                }
                start += bytes.count
            }
            // An immutable Codex archive may omit the last newline.
            if isCodex, frameComplete, !pending.isEmpty {
                pending.append(10)
                _ = forEachLine(in: pending, any: filter) { staged.feed($0, context) }
                state = staged
                offset = start
            }
            mark(handle)
            return .complete
        } catch { return .invalid }
    }
}
