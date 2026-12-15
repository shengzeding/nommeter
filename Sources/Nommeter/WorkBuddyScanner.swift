import Foundation

/// WorkBuddy writes per-response usage on both messages and tool calls.
struct WorkBuddyScanState: Codable {
    static let projects = realHome.appendingPathComponent(".workbuddy-ai/projects", isDirectory: true)
    static let account = "workbuddy"
    static let filter = ["\"rawUsage\""]
    private var entries: [String: UsageEntry] = [:]

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let record = try? context.decoder.decode(LogObject.self, from: line),
              let timestamp = record.number("timestamp"),
              let date = validLogDate(Date(timeIntervalSince1970: timestamp / 1_000)),
              let session = Self.identifier(record.string("sessionId")),
              let provider = record.object("providerData"),
              let response = Self.identifier(provider.string("messageId")) ?? Self.identifier(record.string("id")),
              let raw = provider.object("rawUsage") else { return }

        guard let usage = provider.object("usage"),
              let usageInput = Self.count(usage, "inputTokens"),
              let usageOutput = Self.count(usage, "outputTokens"),
              let cacheRead = Self.optionalCount(raw, "prompt_cache_hit_tokens"),
              let cacheWrite = Self.optionalCount(raw, "prompt_cache_write_tokens"),
              let input = Self.uncachedInput(raw, usageInput: usageInput, cacheRead: cacheRead, cacheWrite: cacheWrite),
              let output = Self.count(raw, "completion_tokens"),
              input + cacheRead + cacheWrite == usageInput,
              output == usageOutput,
              input + cacheRead + cacheWrite + output > 0 else { return }

        let key = "workbuddy:\(session):\(response)"
        let credit = raw.number("credit").flatMap(Self.validCredits)
        let mergedCredits = Self.mergeCredits(entries[key]?.credits, credit)
        let entry = UsageEntry(date: date, provider: .workBuddy, account: Self.account,
                               model: ModelName.clean(provider.string("model")), input: input, cacheRead: cacheRead,
                               cacheWrite5m: 0, cacheWrite1h: 0, output: output, fast: false,
                               cacheWriteUnspecified: cacheWrite > 0 ? cacheWrite : nil,
                               credits: mergedCredits)
        if (entries[key]?.totalTokens ?? 0) <= entry.totalTokens {
            entries[key] = entry
        } else {
            entries[key]?.credits = mergedCredits
        }
    }

    // Discard implausible charges without losing the response's tokens.
    static func validCredits(_ value: Double) -> Double? {
        (0...1e12).contains(value) ? value : nil
    }

    static func mergeCredits(_ first: Double?, _ second: Double?) -> Double? {
        switch (first, second) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:])
    }

    private static func uncachedInput(_ raw: LogObject, usageInput: Int, cacheRead: Int, cacheWrite: Int) -> Int? {
        if let miss = count(raw, "prompt_cache_miss_tokens") { return miss }
        guard let prompt = count(raw, "prompt_tokens") else { return nil }
        if prompt == usageInput && prompt >= cacheRead + cacheWrite { return prompt - cacheRead - cacheWrite }
        if prompt + cacheRead + cacheWrite == usageInput { return prompt }
        return nil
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
