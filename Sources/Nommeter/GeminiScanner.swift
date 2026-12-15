import Foundation

/// Gemini CLI appends complete message revisions, sometimes adding tokens after the reply.
struct GeminiScanState: Codable {
    static let filter = ["\"tokens\""]
    private var entries: [String: UsageEntry] = [:]

    static func listFiles(in root: URL = realHome.appendingPathComponent(".gemini/tmp")) -> [LogFile] {
        guard let projects = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        ) else { return [] }
        let chats = projects.map { $0.appendingPathComponent("chats", isDirectory: true) }
        return listLogFiles(in: chats).filter { file in
            let parent = file.url.deletingLastPathComponent()
            if parent.lastPathComponent == "chats" {
                return file.url.lastPathComponent.hasPrefix("session-")
            }
            // Subagent files use the full session ID inside the parent session folder.
            return parent.deletingLastPathComponent().lastPathComponent == "chats"
        }
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let msg = try? context.decoder.decode(LogObject.self, from: line),
              msg.string("type") == "gemini", let usage = msg.object("tokens"),
              let id = msg.string("id"), let uuid = UUID(uuidString: id),
              let date = parseTimestamp(msg.string("timestamp")) else { return }
        let model = ModelName.clean(msg.string("model")).lowercased()
        guard model != "unknown" else { return }
        let prompt = usage.tokens("input")
        let cached = min(prompt, usage.tokens("cached"))
        let output = usage.tokens("output") + usage.tokens("thoughts")
        // Some versions already include tool prompts in input. Only add the
        // portion outside the prompt when the reported total confirms it.
        let total = usage.tokens("total")
        let tool = usage.tokens("tool")
        let extra = total == 0 ? tool : min(tool, max(0, total - prompt - output))
        let entry = UsageEntry(date: date, provider: .gemini, account: "gemini", model: model,
                               input: prompt - cached + extra, cacheRead: cached, cacheWrite5m: 0,
                               cacheWrite1h: 0, output: output, fast: false)
        let key = "gemini:" + uuid.uuidString
        guard entry.totalTokens > 0, entry.totalTokens >= (entries[key]?.totalTokens ?? 0) else { return }
        entries[key] = entry
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }
}
