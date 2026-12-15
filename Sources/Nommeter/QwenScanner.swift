import Foundation

/// Qwen Code writes session logs to `~/.qwen/projects/<project>/chats/*.jsonl`
/// and records background memory extraction separately in monthly usage logs.
struct QwenScanState: Codable {
    static let projects = realHome.appendingPathComponent(".qwen/projects", isDirectory: true)
    static let usage = realHome.appendingPathComponent(".qwen/usage", isDirectory: true)
    static let account = "qwen"
    static let filter = ["\"usageMetadata\"", "\"managed-auto-memory-extractor\""]

    private var entries: [String: UsageEntry] = [:]

    static func usageFiles(in folder: URL = usage) -> [LogFile] {
        listLogFiles(in: [folder]).filter {
            $0.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
                && $0.url.lastPathComponent.range(of: #"^token-usage-[0-9]{4}-(0[1-9]|1[0-2])\.jsonl$"#,
                                                 options: .regularExpression) != nil
        }
    }

    static func listFiles(in folders: [URL] = [projects]) -> [LogFile] {
        listLogFiles(in: folders).filter { file in
            folders.contains { isChatFile(file.url, under: $0) }
        }
    }

    /// Matches `<projects>/<project>/chats/<file>.jsonl` and `<projects>/<project>/chats/archive/<file>.jsonl`.
    static func isChatFile(_ url: URL, under root: URL) -> Bool {
        let file = url.standardizedFileURL
        let base = root.standardizedFileURL
        guard file.pathExtension == "jsonl",
              file.path.hasPrefix(base.path + "/") else { return false }
        let relative = String(file.path.dropFirst(base.path.count + 1))
        let parts = relative.split(separator: "/")
        if parts.count == 3 {
            return !parts[0].isEmpty && parts[1] == "chats"
        }
        if parts.count == 4 {
            return !parts[0].isEmpty && parts[1] == "chats" && parts[2] == "archive"
        }
        return false
    }

    static func normalizeModel(_ raw: String?) -> String {
        var cleaned = ModelName.clean(raw)
        guard cleaned != "unknown" else { return cleaned }
        let lower = cleaned.lowercased()
        for prefix in ["qwen/", "alibaba/", "dashscope/"] where lower.hasPrefix(prefix) {
            cleaned = String(lower.dropFirst(prefix.count))
            return cleaned.isEmpty ? "unknown" : cleaned
        }
        return lower
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let record = try? context.decoder.decode(LogObject.self, from: line) else { return }
        if context.path.contains("/usage/token-usage-") {
            feedBackground(record)
            return
        }
        guard record.string("type") == "assistant",
              let usage = record.object("usageMetadata"),
              let date = parseTimestamp(record.string("timestamp")) else { return }

        let promptPresent = usage.number("promptTokenCount") != nil
        let promptTokens = usage.tokens("promptTokenCount")
        let totalTokens = usage.tokens("totalTokenCount")
        let cacheRead = min(usage.tokens("cachedContentTokenCount"), promptTokens)
        let uncachedInput = promptTokens - cacheRead
        let thoughts = usage.tokens("thoughtsTokenCount")

        let baseOutput: Int
        let extraThoughts: Int
        if usage.number("candidatesTokenCount") != nil {
            let candidates = usage.tokens("candidatesTokenCount")
            baseOutput = totalTokens > promptTokens ? min(candidates, totalTokens - promptTokens) : candidates
            let accounted = promptTokens + baseOutput
            let remainder = totalTokens > accounted ? totalTokens - accounted : 0
            extraThoughts = totalTokens == 0 ? thoughts : min(thoughts, remainder)
        } else if promptPresent && totalTokens > promptTokens {
            baseOutput = totalTokens - promptTokens
            extraThoughts = 0
        } else if totalTokens == 0 {
            baseOutput = 0
            extraThoughts = thoughts
        } else {
            baseOutput = 0
            extraThoughts = 0
        }

        let output = baseOutput + extraThoughts
        let total = uncachedInput + cacheRead + output
        guard total > 0 else { return }

        let model = Self.normalizeModel(record.string("model"))
        let session = Self.identifier(record.string("sessionId")) ?? Self.sessionFromPath(context.path)
        let key: String
        if let uuid = Self.identifier(record.string("uuid")) {
            key = "qwen:\(session):\(uuid)"
        } else {
            // Preserve pre-fix fallback keys so an existing ledger row is updated in place.
            let keyOutput = totalTokens == 0 && usage.number("candidatesTokenCount") != nil ? baseOutput : output
            key = "qwen:\(session):\(date.timeIntervalSince1970)#\(promptTokens)#\(keyOutput)"
        }

        let entry = UsageEntry(date: date, provider: .qwen, account: Self.account, model: model,
                               input: uncachedInput, cacheRead: cacheRead, cacheWrite5m: 0, cacheWrite1h: 0,
                               output: output, fast: false)
        if (entries[key]?.totalTokens ?? 0) <= entry.totalTokens {
            entries[key] = entry
        }
    }

    // Monthly files also mirror main calls with different IDs. Keep existing chat
    // keys for main calls and add only the independently observed memory requests.
    private mutating func feedBackground(_ record: LogObject) {
        guard record.string("source") == "managed-auto-memory-extractor",
              let id = Self.identifier(record.string("id")),
              let date = parseTimestamp(record.string("timestamp")) else { return }
        let input = record.tokens("inputTokens")
        let read = min(input, record.tokens("cachedTokens"))
        let output = record.tokens("outputTokens")
        let total = record.tokens("totalTokens")
        guard total > 0, input + output <= total, total - input - output <= record.tokens("thoughtsTokens") else { return }
        let key = "qwen:memory-call:\(id)"
        let model = Self.normalizeModel(record.string("model"))
        guard model != "unknown", (entries[key]?.totalTokens ?? 0) < total else { return }
        entries[key] = UsageEntry(date: date, provider: .qwen, account: Self.account, model: model,
                                  input: input - read, cacheRead: read, cacheWrite5m: 0, cacheWrite1h: 0,
                                  output: total - input, fast: false)
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }

    private static func sessionFromPath(_ path: String) -> String {
        let stem = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return identifier(stem) ?? ScanCache.key(path)
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, (1...160).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }) else { return nil }
        return value
    }
}
