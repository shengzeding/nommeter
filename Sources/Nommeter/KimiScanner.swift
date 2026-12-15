import Foundation

/// Kimi CLI / Kimi Code writes wire logs to `~/.kimi/sessions/<group>/<session>/wire.jsonl`
/// (and agent-specific wire logs). The actual model may arrive after usage.
struct KimiScanState: Codable {
    static var folders: [URL] { defaultFolders + SourceFolders.roots(.kimi) }
    static let defaultFolders: [URL] = [
        realHome.appendingPathComponent(".kimi/sessions", isDirectory: true),
        realHome.appendingPathComponent(".kimi-code/sessions", isDirectory: true),
    ]
    static let account = "kimi"
    static let filter = ["\"usage.record\"", "\"token_usage\"", "\"turn.prompt\"", "\"turn.ended\"", "\"step.end\""]

    private var entries: [String: UsageEntry] = [:]
    private var confirmedModels: Set<String> = []

    // The first verified step keeps the historical key. Later collisions need a
    // distinct turn/step witness before they can add another charge.
    private var firstStep: [String: String] = [:]
    private struct Pending: Codable {
        let base: String
        let entry: UsageEntry
    }

    // Saved with incremental progress, including when a refresh splits a turn.
    private struct Turn: Codable {
        let id: Int
        let agent: String
        var keys: Set<String> = []
        var pending: Pending?
        var byStep: [Int: String] = [:]
        var ambiguous = false
    }
    private var turn: Turn?

    static func listFiles(in folders: [URL] = folders) -> [LogFile] {
        listLogFiles(in: folders).filter { file in
            folders.contains { isWireFile(file.url, under: $0) }
        }
    }

    /// Matches `<sessions>/<group>/<session>/wire.jsonl` (depth 3) or
    /// `<sessions>/<group>/<session>/agents/<agent>/wire.jsonl` (depth 5).
    static func isWireFile(_ url: URL, under root: URL) -> Bool {
        let file = url.standardizedFileURL
        let base = root.standardizedFileURL
        guard file.lastPathComponent == "wire.jsonl",
              file.path.hasPrefix(base.path + "/") else { return false }
        let parts = file.path.dropFirst(base.path.count + 1).split(separator: "/")
        return parts.count == 3 || (parts.count == 5 && parts[2] == "agents")
    }

    static func normalizeModel(_ raw: String?) -> String {
        var cleaned = ModelName.clean(raw)
        guard cleaned != "unknown" else { return cleaned }
        let lower = cleaned.lowercased()
        for prefix in ["kimi-code/", "moonshot/", "moonshotai/"] where lower.hasPrefix(prefix) {
            cleaned = String(lower.dropFirst(prefix.count))
            return cleaned.isEmpty ? "unknown" : cleaned
        }
        return lower
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let record = try? context.decoder.decode(LogObject.self, from: line) else { return }
        let type = record.string("type")
        if type == "turn.prompt" {
            turn = nil
            if let number = record.number("turnId"), let id = Int(exactly: number),
               let agent = Self.identifier(record.string("agentId")) {
                turn = Turn(id: id, agent: agent)
            }
            return
        }
        if type == "context.append_loop_event", let event = record.object("event"),
           event.string("type") == "step.end", let current = turn, record.string("agentId") == current.agent,
           event.number("turnId") == Double(current.id) {
            // Only associate a usage record with its immediately following step when every
            // token bucket agrees. Retries or partial logs can break that correspondence.
            guard let step = event.number("step").flatMap(Int.init(exactly:)), step > 0,
                  let pending = current.pending,
                  let usage = event.object("usage"),
                  usage.tokens("inputOther") == pending.entry.input, usage.tokens("output") == pending.entry.output,
                  usage.tokens("inputCacheRead") == pending.entry.cacheRead,
                  usage.tokens("inputCacheCreation") == pending.entry.cacheWrite5m else {
                turn?.ambiguous = true
                return
            }
            turn?.pending = nil
            let base = pending.base
            let identity = "\(current.id):\(step)"
            let key = (firstStep[base] ?? identity) == identity ? base : "\(base)#step:\(identity)"
            if let existing = current.byStep[step] {
                if existing != key { turn?.ambiguous = true }
                return
            }
            if firstStep[base] == nil { firstStep[base] = identity }
            if !confirmedModels.contains(key) { entries[key] = pending.entry }
            turn?.keys.insert(key)
            turn?.byStep[step] = key
            return
        }
        if type == "turn.ended" {
            defer { turn = nil }
            guard let turn, record.number("turnId") == Double(turn.id),
                  record.string("agentId") == turn.agent, !turn.keys.isEmpty,
                  let steps = record.objects("modelSteps"), !steps.isEmpty else { return }
            let names = steps.map { Self.normalizeModel($0.string("model")) }
            guard !names.contains("unknown") else { return }
            if let only = names.first, names.allSatisfy({ $0 == only }),
               Self.normalizeModel(record.object("replyModel")?.string("model")) == only {
                for key in turn.keys { entries[key]?.model = only }
            } else {
                guard !turn.ambiguous, turn.pending == nil, steps.count == turn.keys.count,
                      Set(turn.byStep.values) == turn.keys else { return }
                var resolved: [String: String] = [:]
                for (step, name) in zip(steps, names) {
                    guard step.string("role") == "step", let number = step.number("step").flatMap(Int.init(exactly:)),
                          let key = turn.byStep[number], resolved[key] == nil else { return }
                    resolved[key] = name
                }
                for (key, name) in resolved { entries[key]?.model = name }
            }
            confirmedModels.formUnion(turn.keys)
            return
        }
        let session = Self.sessionID(for: context.path)

        if type == "usage.record" {
            // Skip cumulative `usageScope: "session"` rows so turn totals are never double-counted.
            guard record.string("usageScope") == "turn",
                  let ms = record.number("time"), let millis = Int64(exactly: ms.rounded(.towardZero)),
                  let date = validLogDate(Date(timeIntervalSince1970: ms / 1_000)),
                  let usage = record.object("usage") else { return }
            let input = usage.tokens("inputOther")
            let output = usage.tokens("output")
            let cacheWrite = usage.tokens("inputCacheCreation")
            let cacheRead = usage.tokens("inputCacheRead")
            let total = input + cacheRead + cacheWrite + output
            guard total > 0 else { return }

            let model = Self.normalizeModel(record.string("model") ?? "kimi-for-coding")
            let key = "kimi:turn:\(session):\(millis)#\(total)#\(output)"
            let entry = UsageEntry(date: date, provider: .kimi, account: Self.account, model: model,
                                   input: input, cacheRead: cacheRead, cacheWrite5m: cacheWrite,
                                   cacheWrite1h: 0, output: output, fast: false)
            if let current = turn, record.string("agentId") == current.agent {
                if let previous = current.pending, previous.base != key { turn?.ambiguous = true }
                turn?.pending = Pending(base: key, entry: entry)
                if firstStep[key] == nil { turn?.keys.insert(key) }
            }
            // A repeated usage row alone is not evidence of a second step.
            if firstStep[key] == nil && !confirmedModels.contains(key) { entries[key] = entry }
            return
        }

        if let message = record.object("message"),
           message.string("type") == "StatusUpdate",
           let payload = message.object("payload"),
           let usage = payload.object("token_usage"),
           let ts = record.number("timestamp"),
           let date = validLogDate(Date(timeIntervalSince1970: ts)) {
            let input = usage.tokens("input_other")
            let output = usage.tokens("output")
            let cacheWrite = usage.tokens("input_cache_creation")
            let cacheRead = usage.tokens("input_cache_read")
            let total = input + cacheRead + cacheWrite + output
            guard total > 0 else { return }

            let model = Self.normalizeModel(record.string("model") ?? "kimi-for-coding")
            let key: String
            if let messageID = Self.identifier(payload.string("message_id")) {
                key = "kimi:msg:\(session):\(messageID)"
            } else {
                key = "kimi:ts:\(session):\(Int64((ts * 1000).rounded()))#\(total)#\(output)"
            }
            let entry = UsageEntry(date: date, provider: .kimi, account: Self.account, model: model,
                                   input: input, cacheRead: cacheRead, cacheWrite5m: cacheWrite,
                                   cacheWrite1h: 0, output: output, fast: false)
            if (entries[key]?.totalTokens ?? 0) <= entry.totalTokens {
                entries[key] = entry
            }
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:], confirmedKimiModels: confirmedModels)
    }

    private static func sessionID(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent()
        let parent = dir.deletingLastPathComponent()
        let candidate = parent.lastPathComponent == "agents"
            ? parent.deletingLastPathComponent().lastPathComponent + ":" + dir.lastPathComponent
            : dir.lastPathComponent
        return identifier(candidate) ?? ScanCache.key(path)
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, (1...160).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.:".contains($0)) }) else { return nil }
        return value
    }
}
