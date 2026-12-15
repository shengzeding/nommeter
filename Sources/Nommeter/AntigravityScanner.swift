import Foundation

/// Antigravity writes per-response token counts on `PLANNER_RESPONSE` entries and context-compaction
/// counts on `CHECKPOINT` entries in `<surface>/brain/<conversation-id>/.system_generated/logs/transcript.jsonl`.
/// Message content, thinking text and tool calls are never decoded.
struct AntigravityScanState: Codable {
    static var folders: [URL] { defaultFolders + SourceFolders.roots(.antigravity) }
    static let defaultFolders: [URL] = [
        realHome.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true),
        realHome.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true),
        realHome.appendingPathComponent(".gemini/antigravity-ide/brain", isDirectory: true),
    ]
    static let account = "antigravity"
    static let filter = ["\"PLANNER_RESPONSE\"", "\"CHECKPOINT\""]

    /// Base model IDs in the bundled price table that Antigravity logs with a reasoning-level suffix.
    /// Unknown models keep their raw name so they show as unpriced rather than matching an older model.
    private static let pricedBases = [
        "gemini-4-carbon",
        "gemini-4-neon",
        "gemini-4-hydrogen",
        "gemini-3.8-flash",
        "gemini-3.6-flash",
        "gemini-3.1-pro-preview",
        "claude-fable-5-2",
        "claude-opus-5-5",
        "claude-opus-5",
        "claude-sonnet-5-5",
        "claude-haiku-5-5",
    ]
    private static let effortSuffixes = [
        "-minimal", "-low", "-medium", "-high", "-xhigh", "-thinking", "-tiered-high", "-tiered-xhigh",
    ]

    private var entries: [String: UsageEntry] = [:]
    private var lastModel: String?

    static func listFiles(in folders: [URL] = folders) -> [LogFile] {
        listLogFiles(in: folders).filter { isTranscript($0.url) }
    }

    static func isTranscript(_ url: URL) -> Bool {
        guard url.lastPathComponent == "transcript.jsonl" else { return false }
        let logs = url.deletingLastPathComponent()
        let generated = logs.deletingLastPathComponent()
        return logs.lastPathComponent == "logs" && generated.lastPathComponent == ".system_generated"
    }

    static func normalizeModel(_ raw: String?) -> String {
        let cleaned = ModelName.clean(raw)
        for base in pricedBases where cleaned.hasPrefix(base) {
            let rest = String(cleaned.dropFirst(base.count))
            if effortSuffixes.contains(rest) { return base }
        }
        return cleaned
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let record = try? context.decoder.decode(LogObject.self, from: line),
              let type = record.string("type"), type == "PLANNER_RESPONSE" || type == "CHECKPOINT",
              record.string("status") == "DONE",
              let date = parseTimestamp(record.string("created_at")),
              let step = Self.count(record, "step_index"),
              let input = Self.count(record, "input_tokens"),
              let output = Self.count(record, "output_tokens"),
              let cacheRead = Self.optionalCount(record, "cache_read_tokens"),
              input + cacheRead + output > 0 else { return }

        let parsed = Self.normalizeModel(record.string("model"))
        let model: String
        if parsed != "unknown" {
            lastModel = parsed
            model = parsed
        } else {
            model = type == "CHECKPOINT" ? (lastModel ?? "unknown") : "unknown"
        }

        let session = Self.conversationID(for: context.path)
        let key = "antigravity:\(session):\(step)"
        let entry = UsageEntry(date: date, provider: .antigravity, account: Self.account,
                               model: model,
                               input: input, cacheRead: cacheRead,
                               cacheWrite5m: 0, cacheWrite1h: 0, output: output, fast: false)
        if let old = entries[key] {
            if entry.totalTokens > old.totalTokens || (entry.totalTokens == old.totalTokens && old.model == "unknown" && entry.model != "unknown") {
                entries[key] = entry
            }
        } else {
            entries[key] = entry
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }

    private static func conversationID(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if isTranscript(url) {
            let folder = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            if let valid = identifier(folder) { return valid }
        }
        return ScanCache.key(path)
    }

    private static func count(_ object: LogObject, _ key: String) -> Int? {
        guard let value = object.number(key), (0...Double(1 << 40)).contains(value) else { return nil }
        return Int(exactly: value)
    }

    private static func optionalCount(_ object: LogObject, _ key: String) -> Int? {
        guard object.number(key) != nil else { return 0 }
        return count(object, key)
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, (1...160).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }) else { return nil }
        return value
    }
}
