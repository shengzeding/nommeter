import Foundation
import Compression

/// A scanner's state for one log file.
enum ScanState: Codable {
    case codex(CodexScanState)
    case claude(ClaudeScanState)
    case workBuddy(WorkBuddyScanState)
    case antigravity(AntigravityScanState)
    case copilot(CopilotScanState)
    case qwen(QwenScanState)
    case kimi(KimiScanState)
    case deepSeek(DeepSeekScanState)
    case gemini(GeminiScanState)

    var filter: [String] {
        switch self {
        case .codex: CodexScanState.filter
        case .claude: ClaudeScanState.filter
        case .workBuddy: WorkBuddyScanState.filter
        case .antigravity: AntigravityScanState.filter
        case .copilot: CopilotScanState.filter
        case .qwen: QwenScanState.filter
        case .kimi: KimiScanState.filter
        case .deepSeek: DeepSeekScanState.filter
        case .gemini: GeminiScanState.filter
        }
    }

    func sameKind(as other: ScanState) -> Bool {
        switch (self, other) {
        case (.codex, .codex), (.claude, .claude), (.workBuddy, .workBuddy),
             (.antigravity, .antigravity), (.copilot, .copilot), (.qwen, .qwen), (.kimi, .kimi), (.deepSeek, .deepSeek), (.gemini, .gemini): true
        default: false
        }
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        switch self {
        case .codex(var s): s.feed(line, context); self = .codex(s)
        case .claude(var s): s.feed(line, context); self = .claude(s)
        case .workBuddy(var s): s.feed(line, context); self = .workBuddy(s)
        case .antigravity(var s): s.feed(line, context); self = .antigravity(s)
        case .copilot(var s): s.feed(line, context); self = .copilot(s)
        case .qwen(var s): s.feed(line, context); self = .qwen(s)
        case .kimi(var s): s.feed(line, context); self = .kimi(s)
        case .deepSeek(var s): s.feed(line, context); self = .deepSeek(s)
        case .gemini(var s): s.feed(line, context); self = .gemini(s)
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        switch self {
        case .codex(let s): s.finish(file)
        case .claude(let s): s.finish(file)
        case .workBuddy(let s): s.finish(file)
        case .antigravity(let s): s.finish(file)
        case .copilot(let s): s.finish(file)
        case .qwen(let s): s.finish(file)
        case .kimi(let s): s.finish(file)
        case .deepSeek(let s): s.finish(file)
        case .gemini(let s): s.finish(file)
        }
    }
}

/// How far a scan got through one log file. Logs only grow, so the next scan reads on from `offset`
/// (always just after a line break). Hashes of the file's first bytes and of the bytes before `offset`
/// tell a log that grew from one that was replaced, which is read again from the start.
struct ScanProgress: Codable {
    var offset = 0
    var headLength = 0
    var head: UInt64 = 0
    var tailLength = 0
    var tail: UInt64 = 0
    var state: ScanState

    static let headBytes = 4096
    static var chunkSize = 1 << 20   // vars for tests
    static var skipAfter = 4 << 20
    static let maxLineBytes = 32 << 20
    static let tailBytes = 256

    init(state: ScanState) { self.state = state }

    /// Whether the open file still begins with what was read before.
    func continues(_ handle: FileHandle) -> Bool {
        guard offset >= 0, (0...min(offset, Self.headBytes)).contains(headLength),
              (0...min(offset, Self.tailBytes)).contains(tailLength) else { return false }
        guard offset > 0 else { return true }
        guard let size = try? handle.seekToEnd(), size >= offset else { return false }
        return Self.hash(handle, at: 0, length: headLength) == head
            && Self.hash(handle, at: offset - tailLength, length: tailLength) == tail
    }

    mutating func mark(_ handle: FileHandle) {
        headLength = min(offset, Self.headBytes)
        head = Self.hash(handle, at: 0, length: headLength) ?? 0
        tailLength = min(offset, Self.tailBytes)
        tail = Self.hash(handle, at: offset - tailLength, length: tailLength) ?? 0
    }

    private static func hash(_ handle: FileHandle, at offset: Int, length: Int) -> UInt64? {
        guard length > 0 else { return fnv1a(Data()) }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: length), data.count == length else { return nil }
        return fnv1a(data)
    }

    /// FNV-1a: stable across launches, unlike Hasher.
    static func fnv1a(_ data: Data) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        return h
    }

    /// Reads what the log gained since `previous` (or all of it), and returns the progress to keep and the
    /// file's scan. A last line without a line break may still be being written: it counts in the scan
    /// but not in the progress, so it is read again next time. Nil progress: the file couldn't be read.
    static func scan(_ file: LogFile, previous: ScanProgress?, fresh: ScanState,
                     historyStart: Date) -> (progress: ScanProgress?, scan: FileScan) {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else {
            return (nil, fresh.finish(file))
        }
        defer { try? handle.close() }
        var progress = previous.flatMap { $0.state.sameKind(as: fresh) && $0.continues(handle) ? $0 : nil }
            ?? ScanProgress(state: fresh)
        guard (try? handle.seek(toOffset: UInt64(progress.offset))) != nil else { return (nil, fresh.finish(file)) }
        let context = LineContext(path: file.url.path, historyStart: historyStart)
        let compressed: Bool
        switch fresh {
        case .deepSeek: compressed = file.url.pathExtension == "zstd"
        case .codex: compressed = file.url.lastPathComponent.hasSuffix(".jsonl.zst")
        default: compressed = false
        }
        if compressed {
            let result = progress.readZstd(handle, context: context)
            guard result != .invalid else { return (nil, fresh.finish(file)) }
            var scan = progress.state.finish(file)
            if result == .more { scan.size = -1 } // Resume next scan even without new writes.
            return (progress, scan)
        }
        let filter = progress.state.filter
        // Read in chunks (not mapped: a log cut short while mapped would crash the app), keeping memory flat.
        // A line longer than `skipAfter` without any filter string isn't kept in memory; should one turn up
        // later in it, the line is read again from the file.
        let needles = filter.map { Data($0.utf8) }
        let overlap = max((needles.map(\.count).max() ?? 1) - 1, 0)
        func hasNeedle(_ d: Data) -> Bool { needles.contains { d.range(of: $0) != nil } }
        func reread(from start: Int, to end: Int) -> Data? {
            guard end > start, (try? handle.seek(toOffset: UInt64(start))) != nil,
                  let line = try? handle.read(upToCount: end - start), line.count == end - start else { return nil }
            return line
        }
        var position = progress.offset      // where the next chunk starts in the file
        var lineStart = progress.offset     // where the unfinished line starts
        var carry = Data()                  // the unfinished line, unless skipping it
        var carryChecked = false
        var skipping = false, skipMatched = false
        var skipTail = Data()
        while true {
            let chunk: Data? = autoreleasepool { try? handle.read(upToCount: Self.chunkSize) ?? Data() }
            guard let chunk else { return (nil, fresh.finish(file)) }
            if chunk.isEmpty { break }
            let chunkStart = position
            position += chunk.count
            var from = chunk.startIndex
            if skipping {
                guard let lineEnd = chunk.firstIndex(of: 0x0A) else {
                    if !skipMatched { skipMatched = hasNeedle(skipTail + chunk) }
                    skipTail = (skipTail + chunk).suffix(overlap)
                    continue
                }
                if !skipMatched { skipMatched = hasNeedle(skipTail + chunk[chunk.startIndex..<lineEnd]) }
                let end = chunkStart + (lineEnd - chunk.startIndex)
                if skipMatched && end - lineStart <= Self.maxLineBytes {
                    guard let line = reread(from: lineStart, to: end),
                          (try? handle.seek(toOffset: UInt64(position))) != nil else { return (nil, fresh.finish(file)) }
                    progress.state.feed(line, context)
                }
                skipping = false
                skipMatched = false
                skipTail = Data()
                from = lineEnd + 1
                lineStart = end + 1
            }
            // Only the new chunk is searched for the last line break, so a long line costs no more than its length.
            if let lastBreak = chunk[from...].lastIndex(of: 0x0A) {
                if carry.count + lastBreak - from > Self.maxLineBytes,
                   let end = chunk[from...lastBreak].firstIndex(of: 10),
                   carry.count + end - from > Self.maxLineBytes {
                    carry.removeAll()
                    from = end + 1
                }
                if from <= lastBreak { carry.append(chunk[from...lastBreak]) }
                autoreleasepool {
                    _ = forEachLine(in: carry, any: filter) { progress.state.feed($0, context) }
                }
                carry = chunk.subdata(in: lastBreak + 1..<chunk.endIndex)
                carryChecked = false
                lineStart = chunkStart + (lastBreak + 1 - chunk.startIndex)
            } else {
                carry.append(chunk[from...])
            }
            if carry.count > Self.maxLineBytes {
                // Skip the rest of this oversized line, then resume at the next newline.
                skipping = true
                skipMatched = true
                carryChecked = false
                carry = Data()
            } else if carry.count > Self.skipAfter, !carryChecked {
                if hasNeedle(carry) {
                    carryChecked = true
                } else {
                    skipping = true
                    skipTail = carry.suffix(overlap)
                    carry = Data()
                }
            }
        }
        let read = lineStart - progress.offset
        var final = progress.state
        if skipping {
            if skipMatched, position - lineStart <= Self.maxLineBytes, let partial = reread(from: lineStart, to: position) { final.feed(partial, context) }
        } else if !carry.isEmpty, let partial = forEachLine(in: carry, any: filter, { _ in }).partial {
            final.feed(partial, context)
        }
        if read > 0 {
            progress.offset += read
            progress.mark(handle)
        }
        return (progress, final.finish(file))
    }
}

/// The scanners' progress through every log, kept across launches so the app needn't read all logs
/// again at each start: what each log has yielded so far (as in the ledger: times, models, token counts,
/// hashed account tags, response and turn IDs) and how far it was read. Logs are filed under a hash of their
/// path, not the path. Regenerated when missing; Clear History removes it.
enum ScanCache {
    /// Bump whenever a scanner's results for the same lines change, so saved progress is thrown away.
    static let version = 8

    private struct Saved: Codable {
        var version: Int
        var build: String
        var files: [String: Block]
    }

    // File-local state includes raw account tags and cumulative counters the
    // resolved ledger cannot reconstruct. Pack one log at a time, and decode
    // only logs still present. An invalid block just triggers a fresh scan.
    private struct Block: Codable {
        let size: Int
        let bytes: Data

        init?(_ progress: ScanProgress) throws {
            let raw = try JSONEncoder().encode(progress)
            guard raw.count <= 64 << 20 else { return nil }
            size = raw.count
            if raw.count < 1024 { bytes = raw; return }
            var buffer = Data(count: raw.count)
            let n = buffer.withUnsafeMutableBytes { dest in
                raw.withUnsafeBytes { src in
                    compression_encode_buffer(dest.bindMemory(to: UInt8.self).baseAddress!, dest.count,
                                              src.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_LZFSE)
                }
            }
            bytes = n > 0 && n < raw.count ? Data(buffer.prefix(n)) : raw
        }

        func unpack() -> ScanProgress? {
            guard !bytes.isEmpty, bytes.count <= size, size <= 64 << 20 else { return nil }
            if size == bytes.count { return try? JSONDecoder().decode(ScanProgress.self, from: bytes) }
            var raw = Data(count: size + 1)
            let n = raw.withUnsafeMutableBytes { dest in
                bytes.withUnsafeBytes { src in
                    compression_decode_buffer(dest.bindMemory(to: UInt8.self).baseAddress!, dest.count,
                                              src.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_LZFSE)
                }
            }
            guard n == size else { return nil }
            raw.removeLast()
            return try? JSONDecoder().decode(ScanProgress.self, from: raw)
        }
    }

    static var url: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nommeter/scan-progress.json")
    }

    /// A hash of the app's executable: any new build may read lines differently, so it starts afresh.
    /// (A copy of the same build, such as the installed one, shares the progress.)
    private static let build: String = {
        guard let exe = Bundle.main.executableURL, let data = try? Data(contentsOf: exe, options: .alwaysMapped) else { return "" }
        return String(ScanProgress.fnv1a(data), radix: 16)
    }()

    static func key(_ path: String) -> String { String(ScanProgress.fnv1a(Data(path.utf8)), radix: 16) }

    /// Saved progress by path, for the logs listed now.
    static func load(paths: [String], from url: URL = ScanCache.url) -> [String: ScanProgress] {
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.version == version, saved.build == build else { return [:] }
        var files: [String: ScanProgress] = [:]
        for path in paths { files[path] = autoreleasepool { saved.files[key(path)]?.unpack() } }
        return files
    }

    static func save(_ files: [String: ScanProgress], to url: URL = ScanCache.url) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var keyed: [String: Block] = [:]
            for (path, progress) in files {
                keyed[key(path)] = try autoreleasepool { try Block(progress) }
            }
            try JSONEncoder().encode(Saved(version: version, build: build, files: keyed)).write(to: url, options: .atomic)
        } catch {
            NSLog("Could not save scan progress: %@", error.localizedDescription)
        }
    }

    static func remove() { try? FileManager.default.removeItem(at: url) }
}
