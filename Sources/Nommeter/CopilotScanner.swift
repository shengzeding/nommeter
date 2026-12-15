import Foundation

/// GitHub Copilot CLI writes session events to `~/.copilot/session-state/<session-id>/events.jsonl`
/// (and `<session-id>.jsonl` in older versions). Only numeric usage records and shutdown metrics are
/// decoded; message text, tool output, `~/.copilot/data.db` and `~/.copilot/config.json` are never read.
struct CopilotScanState: Codable {
    static let sessionState = realHome.appendingPathComponent(".copilot/session-state", isDirectory: true)
    static let account = "copilot"
    static let filter = ["\"session.usage_record\"", "\"session.shutdown\"", "\"session.usage_checkpoint\""]

    private struct Cumulative: Codable {
        var uncachedInput = 0
        var cacheRead = 0
        var cacheWrite = 0
        var output = 0
        var requests = 0
    }

    private var entries: [String: UsageEntry] = [:]
    private var previousShutdown: [String: Cumulative] = [:]
    private var hasUsageRecords = false
    private var coveredByRecords = false

    static var folders: [URL] { [sessionState] + SourceFolders.roots(.copilot) }

    static func listFiles(in folders: [URL] = folders) -> [LogFile] {
        listLogFiles(in: folders).filter { file in
            folders.contains { isSessionFile(file.url, under: $0) }
        }
    }

    /// Matches `<root>/<session-id>/events.jsonl` or legacy `<root>/<session-id>.jsonl`.
    static func isSessionFile(_ url: URL, under root: URL) -> Bool {
        let file = url.standardizedFileURL
        let base = root.standardizedFileURL
        let parent = file.deletingLastPathComponent()
        if parent.path == base.path {
            return file.pathExtension == "jsonl"
        }
        if file.lastPathComponent == "events.jsonl" && parent.deletingLastPathComponent().path == base.path {
            return true
        }
        return false
    }

    /// Strips Copilot's `-1m` / `-1m-internal` context suffixes and converts dotted Claude minor versions
    /// (`claude-sonnet-5.5` → `claude-sonnet-5-5`) to match `Resources/prices.json`.
    static func normalizeModel(_ raw: String?) -> String {
        var cleaned = ModelName.clean(raw)
        guard cleaned != "unknown" else { return cleaned }
        for suffix in ["-1m-internal", "-1m"] where cleaned.hasSuffix(suffix) {
            cleaned.removeLast(suffix.count)
            break
        }
        let lower = cleaned.lowercased()
        let hyphenated = hyphenateClaudeMinor(lower)
        return hyphenated.isEmpty ? "unknown" : hyphenated
    }

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let record = try? context.decoder.decode(LogObject.self, from: line),
              let type = record.string("type") else { return }

        if type == "session.usage_record" {
            guard let date = parseTimestamp(record.string("timestamp")),
                  let data = record.object("data"),
                  let usage = data.object("usage") else { return }
            let model = Self.normalizeModel(usage.string("model"))
            guard model != "unknown" else { return }

            let rawInput = usage.tokens("inputTokens")
            let output = usage.tokens("outputTokens")
            let cacheRead = usage.tokens("cacheReadTokens")
            let cacheWrite = usage.tokens("cacheWriteTokens")
            let uncachedInput = max(0, rawInput - cacheRead - cacheWrite)
            let total = uncachedInput + cacheRead + cacheWrite + output
            guard total > 0 else { return }

            hasUsageRecords = true
            let session = Self.sessionID(for: context.path)
            let key: String
            if let acc = usage.object("accounting"),
               let source = Self.identifier(acc.string("sourceSessionId")),
               let seq = Self.positiveInt(acc, "sequence") {
                key = "copilot:rec:\(source):\(seq)"
            } else if let eventID = Self.identifier(record.string("id")) {
                key = "copilot:rec:\(session):\(eventID)"
            } else {
                key = "copilot:rec:\(session):\(date.timeIntervalSince1970)#\(total)#\(output)"
            }

            let entry = UsageEntry(date: date, provider: .copilot, account: Self.account, model: model,
                                   input: uncachedInput, cacheRead: cacheRead, cacheWrite5m: cacheWrite,
                                   cacheWrite1h: 0, output: output, fast: false)
            if (entries[key]?.totalTokens ?? 0) <= entry.totalTokens {
                entries[key] = entry
            }
            return
        }

        guard type == "session.shutdown" || type == "session.usage_checkpoint",
              let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let data = obj["data"] as? [String: Any] else { return }

        if Self.hasPositiveWatermark(data["usageAccountingWatermarks"]) {
            coveredByRecords = true
        }
        guard type == "session.shutdown", !hasUsageRecords, !coveredByRecords,
              let date = parseTimestamp(obj["timestamp"] as? String),
              let metrics = data["modelMetrics"] as? [String: [String: Any]] else { return }

        let session = Self.sessionID(for: context.path)
        let eventID = Self.identifier(obj["id"] as? String)

        // Keep each variant's cumulative watermark separate. Combine only its new
        // usage into the existing normalized event key so rescans remain idempotent.
        var deltas: [String: Cumulative] = [:]
        for (rawModel, metric) in metrics {
            let model = Self.normalizeModel(rawModel)
            guard model != "unknown", let usage = metric["usage"] as? [String: Any] else { continue }
            let rawInput = Self.jsonTokens(usage["inputTokens"])
            let output = Self.jsonTokens(usage["outputTokens"])
            let cacheRead = Self.jsonTokens(usage["cacheReadTokens"])
            let cacheWrite = Self.jsonTokens(usage["cacheWriteTokens"])
            let uncachedInput = max(0, rawInput - cacheRead - cacheWrite)
            let requests = (metric["requests"] as? [String: Any]).map { Self.jsonTokens($0["count"]) } ?? 0

            let prev = previousShutdown[rawModel] ?? Cumulative()
            let deltaInput = max(0, uncachedInput - prev.uncachedInput)
            let deltaCacheRead = max(0, cacheRead - prev.cacheRead)
            let deltaCacheWrite = max(0, cacheWrite - prev.cacheWrite)
            let deltaOutput = max(0, output - prev.output)
            let deltaRequests = max(0, requests - prev.requests)

            previousShutdown[rawModel] = Cumulative(
                uncachedInput: max(prev.uncachedInput, uncachedInput),
                cacheRead: max(prev.cacheRead, cacheRead),
                cacheWrite: max(prev.cacheWrite, cacheWrite),
                output: max(prev.output, output),
                requests: max(prev.requests, requests)
            )

            var delta = deltas[model] ?? Cumulative()
            delta.uncachedInput = min(1 << 40, delta.uncachedInput + deltaInput)
            delta.cacheRead = min(1 << 40, delta.cacheRead + deltaCacheRead)
            delta.cacheWrite = min(1 << 40, delta.cacheWrite + deltaCacheWrite)
            delta.output = min(1 << 40, delta.output + deltaOutput)
            delta.requests = min(1 << 40, delta.requests + deltaRequests)
            deltas[model] = delta
        }

        for (model, delta) in deltas {
            let deltaInput = delta.uncachedInput, deltaCacheRead = delta.cacheRead
            let deltaCacheWrite = delta.cacheWrite, deltaOutput = delta.output
            let deltaRequests = delta.requests
            let deltaTotal = deltaInput + deltaCacheRead + deltaCacheWrite + deltaOutput
            guard deltaTotal > 0 else { continue }

            let key = eventID.map { "copilot:sd:\(session):\($0):\(model)" }
                ?? "copilot:sd:\(session):\(date.timeIntervalSince1970):\(model):\(deltaTotal):\(deltaOutput)"
            let entry = UsageEntry(date: date, provider: .copilot, account: Self.account, model: model,
                                   input: deltaInput, cacheRead: deltaCacheRead, cacheWrite5m: deltaCacheWrite,
                                   cacheWrite1h: 0, output: deltaOutput, fast: false,
                                   replies: (2...10_000_000).contains(deltaRequests) ? deltaRequests : nil)
            if (entries[key]?.totalTokens ?? 0) <= entry.totalTokens {
                entries[key] = entry
            }
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }

    private static func hasPositiveWatermark(_ value: Any?) -> Bool {
        guard let map = value as? [String: Any] else { return false }
        return map.values.contains { ($0 as? NSNumber)?.int64Value ?? 0 > 0 }
    }

    private static func sessionID(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let candidate = url.lastPathComponent == "events.jsonl"
            ? url.deletingLastPathComponent().lastPathComponent
            : url.deletingPathExtension().lastPathComponent
        return identifier(candidate) ?? ScanCache.key(path)
    }

    private static func positiveInt(_ object: LogObject, _ key: String) -> Int? {
        guard let value = object.number(key), value >= 1, value <= Double(1 << 40) else { return nil }
        return Int(exactly: value)
    }

    private static func jsonTokens(_ value: Any?) -> Int {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, number >= 0 else { return 0 }
        return Int(min(number.rounded(.towardZero), Double(1 << 40)))
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, (1...160).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }) else { return nil }
        return value
    }

    /// Converts `claude-<tier>-<major>.<minor>[suffix]` into `claude-<tier>-<major>-<minor>[suffix]`.
    private static func hyphenateClaudeMinor(_ model: String) -> String {
        guard model.hasPrefix("claude-") else { return model }
        let afterClaude = model.dropFirst("claude-".count)
        guard let tierDash = afterClaude.firstIndex(of: "-"), tierDash > afterClaude.startIndex,
              afterClaude[..<tierDash].allSatisfy({ $0.isASCII && $0.isLetter }) else { return model }
        let afterTier = afterClaude[afterClaude.index(after: tierDash)...]
        guard let dot = afterTier.firstIndex(of: "."), dot > afterTier.startIndex,
              afterTier[..<dot].allSatisfy({ $0.isASCII && $0.isNumber }) else { return model }
        let afterDot = afterTier[afterTier.index(after: dot)...]
        let minorEnd = afterDot.firstIndex(where: { !($0.isASCII && $0.isNumber) }) ?? afterDot.endIndex
        guard minorEnd > afterDot.startIndex else { return model }
        let rest = afterDot[minorEnd...]
        guard rest.isEmpty || rest.first == "-" || rest.first == "[" else { return model }
        var copy = model
        copy.replaceSubrange(dot...dot, with: "-")
        return copy
    }
}
