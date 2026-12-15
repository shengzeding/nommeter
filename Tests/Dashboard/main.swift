import Foundation
import SQLite3

// All settings and data are local to the test process.
UserDefaults.standard.setVolatileDomain([AppCalendar.weekStartKey: 2, AppCalendar.timeZoneKey: "America/New_York"],
                                       forName: UserDefaults.argumentDomain)
let cal = AppCalendar.current
let today = cal.date(from: DateComponents(year: 2026, month: 11, day: 4))!
func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today)! }
let prices = ["sample": Price(input: 1, cacheRead: 0, output: 2)]
func entry(_ offset: Int, _ provider: Provider, _ tokens: Int, replies: Int? = nil, model: String = "sample") -> UsageEntry {
    UsageEntry(date: day(offset).addingTimeInterval(3600), provider: provider,
               account: provider == .claude ? "claude-code#1" : "plus", model: model,
               input: tokens, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 0,
               fast: false, replies: replies, folded: replies.map { Data(count: 8 * $0).base64EncodedString() })
}

// Exercise the bundled rates through the same per-response cost calculation the dashboard uses.
let catalogData = try Data(contentsOf: URL(fileURLWithPath: "Resources/prices.json"))
let catalog = try PriceTable(data: catalogData, name: "bundled")
precondition(catalog.problems.isEmpty)
func checkCost(_ usage: UsageEntry, _ expected: Double) {
    guard let cost = Pricing.cost(usage, table: catalog.models) else {
        preconditionFailure("Missing rate for \(usage.model)")
    }
    precondition(abs(cost - expected) < 1e-9, "Unexpected cost for \(usage.model): \(cost)")
}
checkCost(entry(0, .workBuddy, 1_000_000, model: "minimax-m4"), 0.80)
checkCost(entry(0, .workBuddy, 1_000_000, model: "deepseek-v4.1-flash"), 0.30)
checkCost(entry(0, .workBuddy, 199_999, model: "grok-4.7"), 199_999 * 2 / 1_000_000)
checkCost(entry(0, .workBuddy, 200_000, model: "grok-4.7"), 0.80)
checkCost(entry(0, .workBuddy, 200_000, model: "gemini-3.1-pro-preview"), 0.40)
checkCost(entry(0, .workBuddy, 200_001, model: "gemini-3.1-pro-preview"), 200_001 * 4 / 1_000_000)
checkCost(entry(0, .workBuddy, 32_000, model: "qwen3-coder-flash"), 0.0096)
checkCost(entry(0, .workBuddy, 32_001, model: "qwen3-coder-flash"), 0.0160005)
checkCost(entry(0, .workBuddy, 128_001, model: "qwen3-coder-flash"), 0.1024008)
checkCost(entry(0, .workBuddy, 256_001, model: "qwen3-coder-flash"), 0.4096016)
var cachedQwen = entry(0, .workBuddy, 5, model: "qwen4-max")
cachedQwen.cacheRead = 1
precondition(Pricing.cost(cachedQwen, table: catalog.models) == nil)
var flash = entry(0, .workBuddy, 100, model: "gemini-3.8-flash")
let rateChange = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
flash.date = rateChange.addingTimeInterval(-1)
checkCost(flash, 0.000075)
flash.date = rateChange
checkCost(flash, 0.00015)
var old = ["grok": entry(-410, .workBuddy, 200_000, model: "grok-4.7"),
           "qwen": entry(-410, .workBuddy, 32_001, model: "qwen3-coder-flash")]
Ledger.compact(&old, fresh: [], now: today, calendar: cal, prices: { catalog.models })
precondition(old["qwen"] != nil && old["grok"] == nil)
guard let foldedGrok = old.values.first(where: { $0.model == "grok-4.7" }) else {
    preconditionFailure("Missing folded Grok usage")
}
checkCost(foldedGrok, 0.80)

let entries = [entry(-30, .codex, 100), entry(-29, .claude, 300, replies: 5), entry(-3, .codex, 500),
               entry(-2, .codex, 1_000_000), entry(-1, .claude, 123, model: "unpriced"), entry(0, .claude, 42),
               entry(1, .codex, 900)]
let all = DashboardPeriod(entries: entries, prices: prices, end: today, scope: .all)
precondition(all.days.count == 30 && Set(all.days.map(\.id)).count == 30)
precondition(all.days.first?.id == day(-29) && all.days.last?.id == today)
precondition(all.days.filter { $0.replies > 0 }.count == 5)
precondition(all.week(containing: day(-29)).total.tokens == 400)
precondition(all.week(containing: day(-29)).replies == 6)
precondition(all.day(day(-1)).unpricedTokens == 123)
precondition(all.day(day(-4)).total.tokens == 0)
precondition(all.entries(on: day(-29)).first?.isDailyTotal == true)
// A past day shows its whole week, including the days after it.
precondition(all.week(containing: day(-1)).total.tokens == 1_001_065)
precondition(all.week(containing: day(-3)).total.tokens == 500 && all.week(containing: day(-3)).end == day(-2))
precondition(abs(all.week(containing: today).total.cost - 1.000942) < 1e-9 && all.week(containing: today).total.tokens == 1_001_065)
// Paging back: the window ends mid-week, but its last week still counts the days after the window.
let earlier = DashboardPeriod(entries: entries, prices: prices, end: day(-1), scope: .all)
precondition(earlier.days.last?.id == day(-1) && earlier.week(containing: day(-1)).total.tokens == 1_001_065)

for scope in [UsageScope.all, .codex, .claude, .account("plus"), .account("claude-code#1"), .account("other")] {
    let period = DashboardPeriod(entries: entries, prices: prices, end: today, scope: scope)
    for d in period.days {
        let week = period.week(containing: d.id)
        let scoped = entries.filter(scope.includes)
        let expected = CostMath.summarize(scoped, since: week.start, before: week.end, prices: prices)
        precondition(week.total.tokens == expected.totalTokens && abs(week.total.cost - expected.total) < 0.000001)
        precondition(period.entries(on: d.id).reduce(0) { $0 + $1.replyCount } == d.replies)
    }
}
let choices = UsageWindowChoices()
choices.selectDay(today, now: today)
choices.selectDay(day(-29), now: today)
precondition(choices.trendEnd == today && choices.day == day(-29))
choices.selectDay(day(-30), now: today)
precondition(choices.trendEnd == day(-16) && choices.day == day(-30))
choices.selectDay(day(1), now: today)
precondition(choices.trendEnd == today && choices.day == today)
print("Dashboard checks passed for dates, DST, week boundaries, filters, missing prices and compacted history.")

// A menu drill-down can replace another selection on the same page. Back must restore both.
choices.startWindow()
choices.scope = .account("plus")
choices.selectDay(day(-7), now: today)
choices.overviewPosition = "models"
let originalDay = choices.day
let originalEnd = choices.trendEnd
choices.navigate(.day(today, .all))
precondition(choices.scope == .all && choices.overviewPosition == nil)
choices.navigate(.report(today))
precondition(choices.page == .reports && choices.reportPeriod == .week)
choices.navigate(.page(.settings))
choices.settings = .data
choices.back()
precondition(choices.page == .reports && choices.reportDate == today)
choices.back()
precondition(choices.page == .daily && choices.scope == .all)
choices.back()
precondition(choices.day == originalDay && choices.trendEnd == originalEnd)
precondition(choices.scope == .account("plus") && choices.overviewPosition == "models")
precondition(!choices.canGoBack)

choices.navigate(.quotaHistory(.claude))
precondition(choices.page == .advanced && choices.statsPosition == "quota" && choices.scope == .claude)
choices.navigate(.page(.appearance))
choices.navigate(.page(.panel))
precondition(choices.page.section == .appearance)
choices.back()
precondition(choices.page == .appearance)
choices.back()
precondition(choices.statsPosition == "quota" && choices.scope == .claude)
choices.navigate(.details(.week, today, model: nil))
precondition(choices.breakdown?.entries(in: entries).count == 4)
choices.navigate(.details(.week, today, model: "sample"))
precondition(choices.breakdown?.entries(in: entries).count == 3)
choices.navigate(.details(.today, day(-1), model: nil))
precondition(choices.breakdown?.entries(in: entries).map(\.model) == ["unpriced"])
choices.back()
precondition(choices.breakdown?.model == "sample")
choices.startWindow()
precondition(choices.scope == .all && choices.page == .daily && !choices.canGoBack)
precondition(Set([WidgetSnapshot.dailyURL, WidgetSnapshot.tinURL, WidgetSnapshot.activityURL, FocusBake.url]).count == 4)
print("Dashboard navigation, return paths, widget destinations and exact receipt periods passed.")

// Swift Charts traps when a bar refers to a category missing from the explicit color scale.
let chartStyles = MenuSkin.system.palette(.light).providerChartStyles
precondition(chartStyles.map(\.key) == Provider.allCases.map(\.rawValue))

// A tool call and a message may both carry usage, and copied lines must not double count.
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let timestamp = Int(day(-1).addingTimeInterval(3600).timeIntervalSince1970 * 1_000)
    func workBuddyLine(_ type: String, id: String, messageID: String?, credit: Double) throws -> Data {
        var provider: [String: Any] = [
            "model": "sample",
            "usage": ["inputTokens": 20, "outputTokens": 7],
            "rawUsage": [
                "prompt_cache_miss_tokens": 11, "prompt_cache_hit_tokens": 6,
                "prompt_cache_write_tokens": 3, "completion_tokens": 7,
                "completion_thinking_tokens": 5, "credit": credit, "original_credit": 9,
            ] as [String: Any],
        ]
        provider["messageId"] = messageID
        let record: [String: Any] = [
            "id": id, "sessionId": "session-1", "type": type, "timestamp": timestamp, "providerData": provider,
        ]
        return try JSONSerialization.data(withJSONObject: record, options: .sortedKeys) + Data([10])
    }
    func scan(_ previous: ScanProgress?) throws -> (progress: ScanProgress?, scan: FileScan) {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let file = LogFile(url: url, size: values.fileSize!, mtime: values.contentModificationDate!)
        return ScanProgress.scan(file, previous: previous, fresh: .workBuddy(WorkBuddyScanState()), historyStart: day(-2))
    }

    let call = try workBuddyLine("function_call", id: "event-1", messageID: "reply-1", credit: 0.5)
    let zeroDup = try workBuddyLine("message", id: "event-1b", messageID: "reply-1", credit: 0)
    let reply = try workBuddyLine("message", id: "event-2", messageID: nil, credit: 0)
    // Optional cache fields omitted and prompt_tokens fallback: still accepted when usage totals match.
    let sparseRecord: [String: Any] = [
        "id": "event-3", "sessionId": "session-1", "type": "message", "timestamp": timestamp,
        "providerData": [
            "model": "sample",
            "usage": ["inputTokens": 10, "outputTokens": 5],
            "rawUsage": ["prompt_tokens": 10, "completion_tokens": 5, "credit": 0.25] as [String: Any],
        ] as [String: Any],
    ]
    let sparse = try JSONSerialization.data(withJSONObject: sparseRecord, options: .sortedKeys) + Data([10])
    try call.write(to: url)
    let first = try scan(nil)
    precondition(first.scan.entries.count == 1)
    try (call + zeroDup + reply + sparse).write(to: url)
    let appended = try scan(first.progress)
    let rescanned = try scan(nil)
    precondition(appended.scan.entries == rescanned.scan.entries && appended.scan.entries.count == 3)
    // A trailing 0-credit duplicate must not overwrite a positive recorded charge.
    precondition(appended.scan.entries["workbuddy:session-1:reply-1"]?.credits == 0.5)
    precondition(appended.scan.entries["workbuddy:session-1:event-3"]?.input == 10)
    let workBuddy = Array(appended.scan.entries.values)
    let usage = DashboardPeriod(entries: workBuddy + entries, prices: prices, end: today, scope: .workBuddy)
    let dayTotal = usage.day(day(-1))
    precondition(dayTotal.workBuddy.tokens == 69 && dayTotal.total.tokens == 69)
    // sparse (10 in * $1/1M + 5 out * $2/1M = $0.00002) is priced; call+reply (54 tok with unspecified cache write) are unpriced.
    precondition(dayTotal.workBuddyCredits == 0.75 && abs(dayTotal.total.cost - 0.00002) < 1e-12 && dayTotal.unpricedTokens == 54)
    let lines = AdvancedStats.modelLines(workBuddy, prices: prices)
    precondition(lines.first?.tokens == 69 && lines.first?.unpricedTokens == 54 && abs((lines.first?.cost ?? 0) - 0.00002) < 1e-12)
    let encoded = try JSONEncoder().encode(appended.scan.entries)
    let saved = try JSONDecoder().decode([String: UsageEntry].self, from: encoded)
    precondition(saved == appended.scan.entries)
    print("WorkBuddy checks passed for append, deduplication, billing units, scoped totals and saved usage.")
} catch {
    fatalError("WorkBuddy fixture failed: \(error)")
}

// Antigravity: transcript filtering, reasoning suffix normalization, incremental scan, dedupe and scoped totals.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ag-\(UUID().uuidString)", isDirectory: true)
    let logs = root.appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true)
    try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let transcript = logs.appendingPathComponent("transcript.jsonl")
    let full = logs.appendingPathComponent("transcript_full.jsonl")
    let iso = ISO8601DateFormatter()
    let ts = iso.string(from: day(-1).addingTimeInterval(7200))
    func agLine(step: Int, type: String = "PLANNER_RESPONSE", status: String = "DONE", model: String?, input: Int, cacheRead: Int, output: Int) throws -> Data {
        var record: [String: Any] = [
            "step_index": step, "source": "MODEL", "type": type, "status": status,
            "created_at": ts, "input_tokens": input, "cache_read_tokens": cacheRead, "output_tokens": output,
            "content": "ignored text",
        ]
        if let model { record["model"] = model }
        return try JSONSerialization.data(withJSONObject: record, options: .sortedKeys) + Data([10])
    }
    func scan(_ previous: ScanProgress?) throws -> (progress: ScanProgress?, scan: FileScan) {
        let values = try transcript.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let file = LogFile(url: transcript, size: values.fileSize!, mtime: values.contentModificationDate!)
        return ScanProgress.scan(file, previous: previous, fresh: .antigravity(AntigravityScanState()), historyStart: day(-2))
    }

    let step1 = try agLine(step: 1, model: nil, input: 100, cacheRead: 0, output: 20)
    let step2 = try agLine(step: 2, model: "gemini-4-hydrogen-high", input: 1_000_000, cacheRead: 1_000_000, output: 1_000_000)
    let step3 = try agLine(step: 3, status: "RUNNING", model: "gemini-4-neon-xhigh", input: 50, cacheRead: 0, output: 10)
    let step4 = try agLine(step: 4, model: "gemini-5-unreleased-high", input: 10, cacheRead: 0, output: 5)
    // Context compaction CHECKPOINT omits model, so it should inherit the prior PLANNER_RESPONSE model.
    let step5 = try agLine(step: 5, type: "CHECKPOINT", model: nil, input: 1_000, cacheRead: 10_000, output: 500)
    // step4 sets "unknown"?, wait: step4's model is gemini-5-unreleased-high (lastModel becomes that). Put CHECKPOINT right after step2 instead:
    let step2Checkpoint = try agLine(step: 20, type: "CHECKPOINT", model: nil, input: 10_000, cacheRead: 100_000, output: 1_000)
    try step1.write(to: transcript)
    try step1.write(to: full)
    precondition(AntigravityScanState.listFiles(in: [root]).map(\.url.lastPathComponent) == ["transcript.jsonl"])
    precondition(AntigravityScanState.normalizeModel("gemini-4-neon-xhigh") == "gemini-4-neon")
    precondition(AntigravityScanState.normalizeModel("claude-opus-5-5-thinking") == "claude-opus-5-5")
    precondition(AntigravityScanState.normalizeModel("gemini-5-unreleased-high") == "gemini-5-unreleased-high")

    let first = try scan(nil)
    precondition(first.scan.entries.count == 1)
    try (step1 + step1 + step2 + step2Checkpoint + step3 + step4 + step5).write(to: transcript)
    let appended = try scan(first.progress)
    let rescanned = try scan(nil)
    precondition(appended.scan.entries == rescanned.scan.entries && appended.scan.entries.count == 5)
    precondition(appended.scan.entries["antigravity:conv-1:1"]?.model == "unknown")
    precondition(appended.scan.entries["antigravity:conv-1:2"]?.model == "gemini-4-hydrogen")
    precondition(appended.scan.entries["antigravity:conv-1:20"]?.model == "gemini-4-hydrogen")
    precondition(appended.scan.entries["antigravity:conv-1:4"]?.model == "gemini-5-unreleased-high")
    precondition(appended.scan.entries["antigravity:conv-1:5"]?.model == "gemini-5-unreleased-high")
    let agEntries = Array(appended.scan.entries.values)
    let period = DashboardPeriod(entries: agEntries + entries, prices: catalog.models, end: today, scope: .antigravity)
    let dayTotal = period.day(day(-1))
    // gemini-4-hydrogen: step2 ($9.075) + step2Checkpoint (10k*$1.50 + 100k*$0.075 + 1k*$7.50) / 1M = 9.075 + 0.030 = $9.105
    // The unknown model contributes 120 tokens, but only steps 4 and 5 need a price.
    precondition(dayTotal.antigravity.tokens == 3_122_635 && dayTotal.total.tokens == 3_122_635)
    precondition(abs(dayTotal.antigravity.cost - 9.105) < 1e-9 && dayTotal.unpricedTokens == 11_515)
    let encoded = try JSONEncoder().encode(appended.scan.entries)
    let saved = try JSONDecoder().decode([String: UsageEntry].self, from: encoded)
    precondition(saved == appended.scan.entries)
    print("Antigravity checks passed for filtering, normalization, append, deduplication, pricing and scoped totals.")
} catch {
    fatalError("Antigravity fixture failed: \(error)")
}

// OpenCode: read only completed assistant replies from its database, skip copies made by a fork,
// add reasoning to output, count cache writes at the 5m tier, normalize verified provider IDs without
// guessing unverified -fast/-free rates, and pick up later replies on a rescan.
do {
    let prices = catalog.models
    precondition(OpenCodeScanner.normalizeModel("claude-sonnet-5.5", prices: prices) == ("claude-sonnet-5-5", false))
    precondition(OpenCodeScanner.normalizeModel("anthropic/claude-fable-5.2", prices: prices) == ("claude-fable-5-2", false))
    precondition(OpenCodeScanner.normalizeModel("z-ai/glm-5.3-flash:tee", prices: prices) == ("glm-5.3-flash", false))
    precondition(OpenCodeScanner.normalizeModel("MiniMax-M4", prices: prices) == ("minimax-m4", false))
    precondition(OpenCodeScanner.normalizeModel("claude-fable-5-2@default-fast", prices: prices) == ("claude-fable-5-2", true))
    precondition(OpenCodeScanner.normalizeModel("us.anthropic.claude-sonnet-5-5-v1:0", prices: prices) == ("claude-sonnet-5-5", false))
    precondition(OpenCodeScanner.normalizeModel("claude-opus-5-5-fast", prices: prices) == ("claude-opus-5-5", true))
    precondition(OpenCodeScanner.normalizeModel("claude-opus-5-fast", prices: prices) == ("claude-opus-5-fast", false))
    precondition(OpenCodeScanner.normalizeModel("gpt-6.2-sol-fast", prices: prices) == ("gpt-6.2-sol-fast", false))
    precondition(OpenCodeScanner.normalizeModel("claude-sonnet-4.6", prices: prices) == ("claude-sonnet-4-6", false))
    precondition(OpenCodeScanner.normalizeModel("mystery-alpha-free", prices: prices) == ("mystery-alpha-free", false))
    precondition(OpenCodeScanner.normalizeModel("big-pickle", prices: prices) == ("big-pickle", false))
    precondition(OpenCodeScanner.normalizeModel("cat-jam-free", prices: prices) == ("cat-jam-free", false))
    precondition(OpenCodeScanner.normalizeModel("space-bunny-free", prices: prices) == ("space-bunny-free", false))
    precondition(OpenCodeScanner.normalizeModel("iceman-free", prices: prices) == ("iceman-free", false))
    precondition(OpenCodeScanner.normalizeModel("tidepool-alpha-free", prices: prices) == ("tidepool-alpha-free", false))
    precondition(OpenCodeScanner.normalizeModel("opencode/seaglass-alpha-free", prices: prices) == ("seaglass-alpha-free", false))
    precondition(OpenCodeScanner.normalizeModel("tinsel-alpha-free", prices: prices) == ("tinsel-alpha-free", false))
    precondition(OpenCodeScanner.normalizeModel("deepseek-v4.1-flash-free", prices: prices) == ("deepseek-v4.1-flash", false))
    // Codenames and unreadable models stay counted for OpenCode (their tokens are real usage); other
    // sources' unknown models stay out. Codenames are hidden from breakdowns unless opted in, never priced.
    precondition(ScanStore.isCounted(UsageEntry(date: Date(), provider: .opencode, account: "opencode", model: "unknown",
                                                input: 1, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 1, fast: false)))
    precondition(ScanStore.isCounted(UsageEntry(date: Date(), provider: .opencode, account: "opencode", model: "iceman-free",
                                                input: 1, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 1, fast: false)))
    precondition(!ScanStore.isCounted(UsageEntry(date: Date(), provider: .gemini, account: "gemini", model: "unknown",
                                                 input: 1, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 1, fast: false)))
    precondition(Pricing.cost(UsageEntry(date: Date(), provider: .opencode, account: "opencode", model: "big-pickle",
                                        input: 100, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 100, fast: false),
                              table: prices) == nil)
    var customPrices = prices
    customPrices["claude-sonnet-4-6"] = Price(input: 3, cacheRead: 0.3, cacheWrite5m: 3.75, cacheWrite1h: 6, output: 15)
    precondition(OpenCodeScanner.normalizeModel("claude-sonnet-4.6", prices: customPrices) == ("claude-sonnet-4-6", false))

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("opencode-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let dbURL = root.appendingPathComponent("opencode.db")

    func sql(_ statement: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(dbURL.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
    try sql("""
        CREATE TABLE session_v2 (id text PRIMARY KEY, fork_session_id text, time_created integer NOT NULL);
        CREATE TABLE session_message (id text PRIMARY KEY, session_id text NOT NULL, type text NOT NULL,
                                      time_created integer NOT NULL, data text NOT NULL);
        """)
    func place(_ id: String, _ session: String, _ type: String, _ ms: Int64, _ json: String) throws {
        try sql("INSERT INTO session_message VALUES ('\(id)', '\(session)', '\(type)', \(ms), '\(json)');")
    }
    let base = Int64(day(-1).addingTimeInterval(3_600).timeIntervalSince1970 * 1_000)
    let forkTime = base + 1_000
    try sql("INSERT INTO session_v2 VALUES ('ses_parent', NULL, 0);")
    try sql("INSERT INTO session_v2 VALUES ('ses_fork', 'ses_parent', \(forkTime));")

    func reply(model: String = "deepseek-v4.1-flash-free", provider: String = "opencode",
               input: Int, output: Int, reasoning: Int, read: Int, write: Int) -> String {
        """
        {"model":{"id":"\(model)","providerID":"\(provider)"},"time":{"completed":1},
         "tokens":{"input":\(input),"output":\(output),"reasoning":\(reasoning),"cache":{"read":\(read),"write":\(write)}}}
        """
    }
    try place("msg_a1", "ses_parent", "assistant", base, reply(input: 100, output: 20, reasoning: 5, read: 30, write: 0))
    try place("msg_user", "ses_parent", "user", base + 100, "{}")
    try place("msg_live", "ses_parent", "assistant", base + 200,
              #"{"model":{"id":"deepseek-v4.1-flash-free"},"tokens":{"input":9,"output":9,"reasoning":0,"cache":{"read":0,"write":0}}}"#)
    // A fork copies the reply before its boundary under a new ID; it must not be counted again.
    try place("msg_a1copy", "ses_fork", "assistant", base, reply(input: 100, output: 20, reasoning: 5, read: 30, write: 0))
    try place("msg_a3", "ses_fork", "assistant", forkTime + 1_000, reply(input: 200, output: 40, reasoning: 10, read: 60, write: 0))

    let scanner = OpenCodeScanner(databaseURL: dbURL, prices: prices)
    let first = scanner.scan()
    precondition(first.count == 2, "fork copy or unfinished reply was counted: \(first.keys.sorted())")
    precondition(first["opencode:msg_a1"]?.model == "deepseek-v4.1-flash")
    precondition(first["opencode:msg_a1"]?.output == 25, "reasoning was not added to output")
    precondition(first["opencode:msg_a3"]?.totalTokens == 310)

    try place("msg_a4", "ses_parent", "assistant", base + 5_000,
              reply(model: "claude-sonnet-5.5", provider: "github-copilot", input: 100, output: 20, reasoning: 0, read: 50, write: 40))
    try place("msg_a5", "ses_parent", "assistant", base + 6_000,
              reply(model: "anthropic/claude-opus-5.5-fast", provider: "openrouter", input: 10, output: 5, reasoning: 0, read: 0, write: 10))
    try place("msg_a6", "ses_parent", "assistant", base + 7_000,
              reply(model: "gpt-6.2-sol-fast", provider: "openai", input: 10, output: 10, reasoning: 0, read: 0, write: 0))
    try place("msg_a7", "ses_parent", "assistant", base + 8_000,
              reply(model: "big-pickle", provider: "opencode", input: 30, output: 10, reasoning: 0, read: 0, write: 0))
    let second = scanner.scan()
    precondition(second.count == 6)
    precondition(second["opencode:msg_a4"]?.model == "claude-sonnet-5-5")
    precondition(second["opencode:msg_a4"]?.cacheWrite5m == 40 && second["opencode:msg_a4"]?.cacheWriteUnspecified == nil)
    precondition(second["opencode:msg_a5"]?.model == "claude-opus-5-5" && second["opencode:msg_a5"]?.fast == true)
    precondition(second["opencode:msg_a6"]?.model == "gpt-6.2-sol-fast" && second["opencode:msg_a6"]?.fast == false)
    precondition(second["opencode:msg_a7"]?.model == "big-pickle" && second["opencode:msg_a7"]?.totalTokens == 40)

    let period = DashboardPeriod(entries: Array(second.values), prices: prices, end: today, scope: .opencode)
    let dayTotal = period.day(day(-1))
    precondition(dayTotal.opencode.tokens == 760 && dayTotal.total.tokens == 760)
    // 0.00006018 + 0.00012036 (deepseek) + 0.000505 (sonnet 5m write) + 0.00038 (opus 2x fast); gpt-6.2-sol-fast
    // is missing a price. The stealth big-pickle reply is deliberately never priced.
    precondition(abs(dayTotal.opencode.cost - 0.00106554) < 1e-12, "unexpected OpenCode cost: \(dayTotal.opencode.cost)")
    precondition(dayTotal.unpricedTokens == 20)
    print("OpenCode checks passed for filtering, fork exclusion, normalization, stealth codenames, 5m cache writes, fast guard and scoped totals.")
} catch {
    fatalError("OpenCode fixture failed: \(error)")
}

// Antigravity limits: parse companion snapshot, exact 99% handling, weekly future reset, reset rollover and stale check.
do {
    let iso = ISO8601DateFormatter()
    let now = Date()
    let updated = now.addingTimeInterval(-60)
    let resetsSoon = now.addingTimeInterval(4 * 3600)
    let resetsWeekly = now.addingTimeInterval(6 * 86_400)
    let resetsPast = updated.addingTimeInterval(-60)
    let json: [String: Any] = [
        "format": 1,
        "source": "agy-usage",
        "updatedAt": iso.string(from: updated),
        "checkedAt": iso.string(from: updated),
        "groups": [
            [
                "id": "gemini", "name": "Gemini Models",
                "windows": [
                    ["id": "gemini-5h", "windowMinutes": 300, "percentUsed": 99.4, "resetsAt": iso.string(from: resetsSoon)],
                    ["id": "gemini-weekly", "windowMinutes": 10080, "percentUsed": 12.5, "resetsAt": iso.string(from: resetsWeekly)],
                ],
            ],
            [
                "id": "3p", "name": "Claude and GPT models",
                "windows": [
                    ["id": "3p-5h", "windowMinutes": 300, "percentUsed": 40.0, "resetsAt": iso.string(from: resetsPast)],
                ],
            ],
        ],
    ]
    let data = try JSONSerialization.data(withJSONObject: json)
    guard let limits = AntigravityLimits.parse(data: data) else {
        preconditionFailure("Expected AntigravityLimits to parse")
    }
    precondition(limits.groups.count == 2 && limits.flatWindows.count == 3)
    // Exact fractional percentage: 99.4% must stay 99.4%, not snap to 100%.
    precondition(abs(limits.groups[0].windows[0].effectiveUsed(now: now) - 99.4) < 1e-9)
    // Weekly reset 6 days in the future must be preserved (not dropped by log-date bounds).
    precondition(limits.groups[0].windows[1].resetsAt != nil)
    // Expired reset time resets effective usage to 0%.
    precondition(limits.groups[1].windows[0].effectiveUsed(now: now) == 0)
    precondition(limits.flatWindows[0].label == "Gemini · 5h")
    precondition(limits.flatWindows[2].label == "Claude & GPT · 5h")
    precondition(limits.staleSince(activity: [updated.addingTimeInterval(300)], now: updated.addingTimeInterval(10 * 60)) == nil)
    precondition(limits.staleSince(activity: [updated.addingTimeInterval(300)], now: updated.addingTimeInterval(30 * 60)) != nil)
    precondition(UsageScope.antigravity.showsLimits)
    precondition(AntigravityLimits.displayName(for: "antigravity-gemini") == "Antigravity · Gemini")
    precondition(AntigravityLimits.displayName(for: "antigravity-3p") == "Antigravity · Claude & GPT")
    guard let geminiSnap = limits.snapshots.first(where: { $0.snapshot.plan == "antigravity-gemini" })?.snapshot,
          let sample = QuotaSample(plan: geminiSnap.plan, observedAt: updated, window: geminiSnap.primary) else {
        preconditionFailure("Expected Antigravity QuotaSample")
    }
    precondition(UsageScope.antigravity.includesQuota(sample) && !UsageScope.codex.includesQuota(sample))

    // Alerts: per-group low alert, muted group skipped, and one deduplicated stale alert from the helper.
    let alertSettings = LimitAlerts.Settings(kinds: [.low, .stale], windows: [.session], levels: [25, 10],
                                           muted: ["antigravity-gemini"], staleAfter: 1800)
    let act = [updated.addingTimeInterval(300)]
    let checkNow = updated.addingTimeInterval(3600)
    let alertAccounts: [LimitAlerts.Account] = limits.snapshots.enumerated().map { idx, item in
        LimitAlerts.Account(id: item.snapshot.plan, name: item.name,
                            windows: item.snapshot.primary.map { _ in [.session: LimitWindow(usedPercent: 92, resetsAt: resetsSoon, windowMinutes: 300, observedAt: updated, exact: true)] } ?? [:],
                            observedAt: updated,
                            staleSince: idx == 1 ? limits.staleSince(activity: act, now: checkNow) : nil,
                            silenceStart: idx == 1 ? limits.unansweredSince(activity: act) : nil,
                            lastCheckIn: idx == 1 ? limits.checkedAt : nil,
                            staleTitleName: "Antigravity",
                            staleBodyFormat: "Antigravity was used %@, but its helper hasn't reported since %@. Check Dashboard → Accounts → Antigravity.")
    }
    let decision = LimitAlerts.decide(alertAccounts, settings: alertSettings, sent: [:], now: checkNow)
    precondition(decision.alerts.contains { $0.id.hasPrefix("low|antigravity-3p|session|") })
    precondition(!decision.alerts.contains { $0.id.hasPrefix("low|antigravity-gemini|") })
    precondition(decision.alerts.filter { $0.id.hasPrefix("stale|") }.count == 1)
    precondition(decision.alerts.first { $0.id.hasPrefix("stale|") }?.title.contains("Antigravity") == true)

    // Refresh interval file is synced only when the requests directory already exists (never created by the app).
    let reqParent = FileManager.default.temporaryDirectory.appendingPathComponent("ag-req-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: reqParent) }
    let missingReq = reqParent.appendingPathComponent("requests", isDirectory: true)
    AntigravityLimits.syncRefreshMinutes(30, requestDirectory: missingReq)
    precondition(!FileManager.default.fileExists(atPath: missingReq.path))
    try FileManager.default.createDirectory(at: missingReq, withIntermediateDirectories: true)
    AntigravityLimits.syncRefreshMinutes(30, requestDirectory: missingReq)
    let written = try String(contentsOf: missingReq.appendingPathComponent(AntigravityLimits.refreshMinutesFileName), encoding: .utf8)
    precondition(written.trimmingCharacters(in: .whitespacesAndNewlines) == "30")

    // Panel group selection: defaults to Gemini only (Option B), toggles clean, and stays empty when both are turned off.
    let groupSuite = "Nommeter.AntigravityGroups." + UUID().uuidString
    let groupDefaults = UserDefaults(suiteName: groupSuite)!
    defer { groupDefaults.removePersistentDomain(forName: groupSuite) }
    precondition(AntigravityLimits.groupID(for: "antigravity-3p") == "3p")
    precondition(limits.panelGroups(defaults: groupDefaults).map(\.id) == ["gemini"])
    AntigravityLimits.setPanelGroup("3p", shown: true, defaults: groupDefaults)
    precondition(limits.panelGroups(defaults: groupDefaults).map(\.id) == ["gemini", "3p"])
    AntigravityLimits.setPanelGroup("gemini", shown: false, defaults: groupDefaults)
    precondition(limits.panelGroups(defaults: groupDefaults).map(\.id) == ["3p"])
    AntigravityLimits.setPanelGroup("3p", shown: false, defaults: groupDefaults)
    precondition(limits.panelGroups(defaults: groupDefaults).isEmpty)
    print("Antigravity limits checks passed for parsing, exact percentages, future resets, reset rollover, history, alerts, interval sync, panel groups and staleness.")
} catch {
    fatalError("Antigravity limits fixture failed: \(error)")
}

// Copilot CLI: usage_record uncached input & accounting dedupe, model normalization,
// shutdown cumulative deltas across resumes, and suppression once usage_record/watermarks appear.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("copilot-\(UUID().uuidString)", isDirectory: true)
    let sessionDir = root.appendingPathComponent("ses-1", isDirectory: true)
    let ignoredDir = sessionDir.appendingPathComponent("checkpoints", isDirectory: true)
    try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let events = sessionDir.appendingPathComponent("events.jsonl")
    let legacy = root.appendingPathComponent("ses-legacy.jsonl")
    let ignored = ignoredDir.appendingPathComponent("extra.jsonl")
    let iso = ISO8601DateFormatter()
    let ts1 = iso.string(from: day(-1).addingTimeInterval(3600))
    let ts2 = iso.string(from: day(-1).addingTimeInterval(7200))

    func jsonLine(_ obj: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: obj, options: .sortedKeys) + Data([10])
    }

    // Modern session: two usage_records (one duplicated across resumes with same accounting identity)
    // followed by a shutdown whose modelMetrics must be suppressed to avoid double counting.
    let rec1 = try jsonLine([
        "type": "session.usage_record", "id": "evt-1", "timestamp": ts1,
        "data": [
            "usage": [
                "model": "claude-sonnet-5.5-1m",
                "inputTokens": 10_000, "cacheReadTokens": 6_000, "cacheWriteTokens": 1_000,
                "outputTokens": 500, "reasoningTokens": 100,
                "accounting": ["sourceSessionId": "ses-1", "sequence": 1],
            ] as [String: Any],
        ],
    ])
    let rec1Dup = try jsonLine([
        "type": "session.usage_record", "id": "evt-1-copy", "timestamp": ts1,
        "data": [
            "usage": [
                "model": "claude-sonnet-5.5-1m-internal",
                "inputTokens": 10_000, "cacheReadTokens": 6_000, "cacheWriteTokens": 1_000,
                "outputTokens": 500,
                "accounting": ["sourceSessionId": "ses-1", "sequence": 1],
            ] as [String: Any],
        ],
    ])
    let rec2 = try jsonLine([
        "type": "session.usage_record", "id": "evt-2", "timestamp": ts2,
        "data": [
            "usage": [
                "model": "gpt-6.2-sol",
                "inputTokens": 2_000, "cacheReadTokens": 0, "cacheWriteTokens": 0, "outputTokens": 200,
            ] as [String: Any],
        ],
    ])
    let ignoredShutdown = try jsonLine([
        "type": "session.shutdown", "id": "sd-ignored", "timestamp": ts2,
        "data": [
            "usageAccountingWatermarks": ["ses-1": 1],
            "modelMetrics": [
                "claude-sonnet-5.5": ["requests": ["count": 1], "usage": ["inputTokens": 10_000, "outputTokens": 500]],
            ],
        ],
    ])
    try rec1.write(to: events)
    try Data().write(to: ignored)

    // Legacy session: two cumulative shutdown snapshots across a resume (second must emit only the delta).
    let sd1 = try jsonLine([
        "type": "session.shutdown", "id": "sd-1", "timestamp": ts1,
        "data": [
            "modelMetrics": [
                "claude-opus-5.5": [
                    "requests": ["count": 2],
                    "usage": ["inputTokens": 5_000, "cacheReadTokens": 2_000, "cacheWriteTokens": 0, "outputTokens": 300],
                ],
            ],
        ],
    ])
    let sd2 = try jsonLine([
        "type": "session.shutdown", "id": "sd-2", "timestamp": ts2,
        "data": [
            "modelMetrics": [
                "claude-opus-5.5": [
                    "requests": ["count": 3],
                    "usage": ["inputTokens": 8_000, "cacheReadTokens": 3_000, "cacheWriteTokens": 0, "outputTokens": 500],
                ],
            ],
        ],
    ])
    try (sd1 + sd2).write(to: legacy)

    let listed = CopilotScanState.listFiles(in: [root]).map(\.url.lastPathComponent).sorted()
    precondition(listed == ["events.jsonl", "ses-legacy.jsonl"], "Unexpected Copilot files: \(listed)")
    precondition(CopilotScanState.normalizeModel("claude-sonnet-5.5-1m") == "claude-sonnet-5-5")
    precondition(CopilotScanState.normalizeModel("claude-opus-5.5-1m-internal") == "claude-opus-5-5")

    func scan(_ url: URL, previous: ScanProgress?) throws -> (progress: ScanProgress?, scan: FileScan) {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let file = LogFile(url: url, size: values.fileSize!, mtime: values.contentModificationDate!)
        return ScanProgress.scan(file, previous: previous, fresh: .copilot(CopilotScanState()), historyStart: day(-2))
    }

    let first = try scan(events, previous: nil)
    precondition(first.scan.entries.count == 1)
    try (rec1 + rec1Dup + rec2 + ignoredShutdown).write(to: events)
    let appended = try scan(events, previous: first.progress)
    let rescanned = try scan(events, previous: nil)
    precondition(appended.scan.entries == rescanned.scan.entries && appended.scan.entries.count == 2)
    guard let e1 = appended.scan.entries["copilot:rec:ses-1:1"] else { preconditionFailure("Missing copilot record 1") }
    // uncached input = 10000 - 6000 - 1000 = 3000; total = 3000 + 6000 + 1000 + 500 = 10500
    precondition(e1.model == "claude-sonnet-5-5" && e1.input == 3_000 && e1.cacheRead == 6_000 && e1.cacheWrite5m == 1_000 && e1.output == 500)

    let legacyScan = try scan(legacy, previous: nil)
    precondition(legacyScan.scan.entries.count == 2)
    let legacyEntries = Array(legacyScan.scan.entries.values)
    // Cumulative delta: first 5300 tok (2 replies), second +3200 tok (1 reply) -> total 8500 tok, 3 replies
    precondition(legacyEntries.reduce(0) { $0 + $1.totalTokens } == 8_500)
    precondition(legacyEntries.reduce(0) { $0 + $1.replyCount } == 3)
    precondition(legacyEntries.allSatisfy { $0.model == "claude-opus-5-5" })

    let copilotAll = Array(appended.scan.entries.values) + legacyEntries
    let period = DashboardPeriod(entries: copilotAll + entries, prices: catalog.models, end: today, scope: .copilot)
    let dayTotal = period.day(day(-1))
    precondition(dayTotal.copilot.tokens == 21_200 && dayTotal.total.tokens == 21_200 && dayTotal.unpricedTokens == 0)
    precondition(dayTotal.copilot.cost > 0)
    print("Copilot CLI checks passed for usage_record, shutdown deltas, normalization, dedupe, pricing and scoped totals.")
} catch {
    fatalError("Copilot CLI fixture failed: \(error)")
}

func fixtureScan(_ url: URL, _ fresh: ScanState) throws -> FileScan {
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let file = LogFile(url: url, size: values.fileSize!, mtime: values.contentModificationDate!)
    return ScanProgress.scan(file, previous: nil, fresh: fresh, historyStart: day(-2)).scan
}
func fixtureLine(_ obj: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: obj, options: .sortedKeys) + Data([10])
}

// Qwen Code: chats/ and chats/archive/, usageMetadata with cache subtraction, no thought double count.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("qwen-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let chats = root.appendingPathComponent("proj/chats", isDirectory: true)
    let archive = chats.appendingPathComponent("archive", isDirectory: true)
    let other = root.appendingPathComponent("proj/other", isDirectory: true)
    for dir in [archive, other] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    let iso = ISO8601DateFormatter()
    let ts = iso.string(from: day(-1).addingTimeInterval(3600))
    let live = chats.appendingPathComponent("s1.jsonl")
    let old = archive.appendingPathComponent("s0.jsonl")
    try Data().write(to: other.appendingPathComponent("x.jsonl"))
    // prompt 10000 (4000 cached), candidates 500, thoughts 200, total 10700 -> input 6000, cache 4000, output 700.
    let a1 = try fixtureLine(["type": "assistant", "uuid": "u1", "sessionId": "s1", "timestamp": ts, "model": "qwen3.7-plus",
                              "usageMetadata": ["promptTokenCount": 10_000, "cachedContentTokenCount": 4_000,
                                                "candidatesTokenCount": 500, "thoughtsTokenCount": 200, "totalTokenCount": 10_700]])
    // thoughts already inside candidates: total = prompt + candidates, so thoughts aren't added again.
    let a2 = try fixtureLine(["type": "assistant", "uuid": "u2", "sessionId": "s1", "timestamp": ts, "model": "Qwen/qwen3-coder-flash",
                              "usageMetadata": ["promptTokenCount": 1_000, "candidatesTokenCount": 300,
                                                "thoughtsTokenCount": 100, "totalTokenCount": 1_300]])
    let user = try fixtureLine(["type": "user", "uuid": "u0", "timestamp": ts, "usageMetadata": ["promptTokenCount": 99]])
    try (user + a1 + a2 + a1).write(to: live)
    try fixtureLine(["type": "assistant", "uuid": "u9", "sessionId": "s0", "timestamp": ts, "model": "qwen3-coder-flash",
                     "usageMetadata": ["promptTokenCount": 100, "candidatesTokenCount": 20, "totalTokenCount": 120]]).write(to: old)
    let listed = QwenScanState.listFiles(in: [root]).map(\.url.lastPathComponent).sorted()
    precondition(listed == ["s0.jsonl", "s1.jsonl"], "Unexpected Qwen files: \(listed)")
    let liveScan = try fixtureScan(live, .qwen(QwenScanState()))
    precondition(liveScan.entries.count == 2)
    guard let e1 = liveScan.entries["qwen:s1:u1"], let e2 = liveScan.entries["qwen:s1:u2"] else { preconditionFailure("Missing Qwen entries") }
    precondition(e1.input == 6_000 && e1.cacheRead == 4_000 && e1.output == 700 && e1.model == "qwen3.7-plus")
    precondition(e2.input == 1_000 && e2.output == 300 && e2.model == "qwen3-coder-flash")
    let archived = try fixtureScan(old, .qwen(QwenScanState()))
    let all = Array(liveScan.entries.values) + Array(archived.entries.values)
    let period = DashboardPeriod(entries: all + entries, prices: catalog.models, end: today, scope: .qwen)
    let total = period.day(day(-1))
    precondition(total.qwen.tokens == 12_120 && total.total.tokens == 12_120 && total.unpricedTokens == 0 && total.qwen.cost > 0,
                 "Qwen totals: \(total.qwen) \(total.total) unpriced \(total.unpricedTokens)")
    print("Qwen Code checks passed for chat discovery, cache subtraction, thoughts, dedupe, pricing and scoped totals.")
} catch {
    fatalError("Qwen Code fixture failed: \(error)")
}

// Kimi CLI: depth 3 and 5 wire.jsonl, turn records only, legacy StatusUpdate, model prefix strip.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("kimi-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = root.appendingPathComponent("g1/sess-a", isDirectory: true)
    let agent = session.appendingPathComponent("agents/helper", isDirectory: true)
    let deep = root.appendingPathComponent("g1/sess-a/extra/more", isDirectory: true)
    for dir in [agent, deep] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    let ms = day(-1).addingTimeInterval(3600).timeIntervalSince1970 * 1_000
    let main = session.appendingPathComponent("wire.jsonl")
    let sub = agent.appendingPathComponent("wire.jsonl")
    try Data().write(to: deep.appendingPathComponent("wire.jsonl"))
    let turn = try fixtureLine(["type": "usage.record", "usageScope": "turn", "time": ms, "model": "kimi-code/kimi-k3.1-pro",
                                "usage": ["inputOther": 2_000, "output": 300, "inputCacheCreation": 100, "inputCacheRead": 5_000]])
    let sessionTotal = try fixtureLine(["type": "usage.record", "usageScope": "session", "time": ms + 10, "model": "kimi-k3.1-pro",
                                        "usage": ["inputOther": 99_000, "output": 9_000]])
    let legacy = try fixtureLine(["timestamp": ms / 1_000 + 60, "model": "moonshot/kimi-k3",
                                  "message": ["type": "StatusUpdate",
                                              "payload": ["message_id": "m1",
                                                          "token_usage": ["input_other": 400, "output": 50, "input_cache_read": 1_000]]]])
    try (turn + sessionTotal + legacy + turn).write(to: main)
    try fixtureLine(["type": "usage.record", "usageScope": "turn", "time": ms + 5, "model": "kimi-k3.1-pro",
                     "usage": ["inputOther": 100, "output": 10]]).write(to: sub)
    let listed = KimiScanState.listFiles(in: [root]).map { $0.url.deletingLastPathComponent().lastPathComponent }.sorted()
    precondition(listed == ["helper", "sess-a"], "Unexpected Kimi files: \(listed)")
    let mainScan = try fixtureScan(main, .kimi(KimiScanState()))
    precondition(mainScan.entries.count == 2, "Kimi session-scope rows must be skipped: \(mainScan.entries.keys)")
    let turnEntry = mainScan.entries.values.first { $0.model == "kimi-k3.1-pro" }
    let legacyEntry = mainScan.entries["kimi:msg:sess-a:m1"]
    precondition(turnEntry?.input == 2_000 && turnEntry?.cacheRead == 5_000 && turnEntry?.cacheWrite5m == 100 && turnEntry?.output == 300)
    precondition(legacyEntry?.model == "kimi-k3" && legacyEntry?.totalTokens == 1_450)
    let subScan = try fixtureScan(sub, .kimi(KimiScanState()))
    precondition(subScan.entries.keys.allSatisfy { $0.contains("sess-a:helper") })
    let all = Array(mainScan.entries.values) + Array(subScan.entries.values)
    let period = DashboardPeriod(entries: all + entries, prices: catalog.models, end: today, scope: .kimi)
    let total = period.day(day(-1))
    precondition(total.kimi.tokens == 8_960 && total.total.tokens == 8_960 && total.unpricedTokens == 0 && total.kimi.cost > 0)
    print("Kimi CLI checks passed for wire discovery, turn vs session scope, legacy StatusUpdate, prefixes, pricing and scoped totals.")
} catch {
    fatalError("Kimi CLI fixture failed: \(error)")
}

// Mirrored main calls have different IDs from their matching chat lines.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appendingPathComponent("usage")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let monthly = directory.appendingPathComponent("token-usage-2026-11.jsonl")
    func request(_ id: String, _ source: String) throws -> Data {
        try fixtureLine(["id": id, "source": source, "timestamp": ISO8601DateFormatter().string(from: day(-1)),
                         "model": "qwen3-coder-flash", "inputTokens": 1000, "cachedTokens": 300,
                         "outputTokens": 100, "thoughtsTokens": 20, "totalTokens": 1100])
    }
    let memory = try request("memory", "managed-auto-memory-extractor")
    let mirror = try request("chat", "main")
    try (mirror + memory + memory).write(to: monthly)
    try memory.write(to: directory.appendingPathComponent("other.jsonl"))
    let files = QwenScanState.usageFiles(in: directory)
    precondition(files.count == 1 && files.first?.url.lastPathComponent == monthly.lastPathComponent)
    let result = try fixtureScan(monthly, .qwen(QwenScanState()))
    let e = result.entries["qwen:memory-call:memory"]
    precondition(result.entries.count == 1 && e?.input == 700 && e?.cacheRead == 300 && e?.totalTokens == 1100)
    print("Qwen background call counted once, main mirror excluded.")
}

// Kimi writes the alias first and identifies the underlying model at turn end.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let wire = root.appendingPathComponent("wire.jsonl")
    let ms = Int64(day(-1).timeIntervalSince1970 * 1000)
    let start = try fixtureLine(["type": "turn.prompt", "agentId": "main", "turnId": 0])
    let usage = try fixtureLine(["type": "usage.record", "usageScope": "turn", "agentId": "main",
                                 "time": ms, "model": "localtest", "usage": ["inputOther": 700, "inputCacheRead": 300, "output": 100]])
    func end(_ id: Int, _ names: [String]) throws -> Data {
        try fixtureLine(["type": "turn.ended", "turnId": id, "agentId": "main",
                         "replyModel": ["model": "kimi-k3"], "modelSteps": names.map { ["model": $0] }])
    }
    let part = start + usage
    try part.write(to: wire)
    let first = ScanProgress.scan(LogFile(url: wire, size: part.count, mtime: Date()), previous: nil,
                                  fresh: .kimi(KimiScanState()), historyStart: day(-2))
    precondition(first.scan.entries.values.first?.model == "localtest")
    let saved = try JSONEncoder().encode(first.progress!)
    let resumed = try JSONDecoder().decode(ScanProgress.self, from: saved)
    let complete = try part + end(0, ["kimi-k3", "kimi-k3"]) + usage
    try complete.write(to: wire)
    let result = ScanProgress.scan(LogFile(url: wire, size: complete.count, mtime: Date()), previous: resumed,
                                   fresh: .kimi(KimiScanState()), historyStart: day(-2)).scan
    precondition(result.entries.count == 1 && result.confirmedKimiModels.count == 1)
    let actual = result.entries.values.first!
    precondition(actual.model == "kimi-k3" && actual.totalTokens == 1100 && Pricing.cost(actual, table: catalog.models) != nil)
    for suffix in [try end(1, ["kimi-k3"]), try end(0, ["kimi-k3", "other"]), try end(0, [])] {
        try (part + suffix).write(to: wire)
        let unresolved = try fixtureScan(wire, .kimi(KimiScanState()))
        precondition(unresolved.entries.values.first?.model == "localtest" && unresolved.confirmedKimiModels.isEmpty)
    }
    print("Kimi turn identity, incremental alias correction and mixed-model fallback passed.")
}

precondition(!Provider.accountSources.contains(.cline))
let legacyProvider = try JSONDecoder().decode(Provider.self, from: Data("\"Cline\"".utf8))
precondition(legacyProvider == .cline)

import CZstd

func compress(_ plain: Data) -> Data {
    var dst = Data(count: ZSTD_compressBound(plain.count))
    let count = dst.withUnsafeMutableBytes { target in
        plain.withUnsafeBytes { ZSTD_compress(target.baseAddress, target.count, $0.baseAddress, $0.count, 1) }
    }
    precondition(ZSTD_isError(count) == 0)
    return dst.prefix(count)
}

// Codex archives share reply keys with plain rollouts and survive a cached restart.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("rollout-test.jsonl.zst")
    let plain = url.deletingPathExtension()
    func reply(_ id: String) throws -> Data {
        try fixtureLine(["type": "token_usage_record", "timestamp": "2026-10-20T10:00:00Z",
                         "payload": ["response_id": id, "usage": ["input_tokens": 31, "cached_input_tokens": 10, "output_tokens": 2]]])
    }
    let one = try reply("one"), two = try reply("two")
    let a = compress(one), b = compress(two)
    func scan(_ previous: ScanProgress? = nil) -> (progress: ScanProgress?, scan: FileScan) {
        let file = listLogFiles(in: [root], includeCodexZstd: true).first { $0.url.lastPathComponent == url.lastPathComponent }!
        return ScanProgress.scan(file, previous: previous, fresh: .codex(CodexScanState()), historyStart: .distantPast)
    }
    try (a + b.dropLast(2)).write(to: url)
    precondition(listLogFiles(in: [root]).isEmpty && CodexFolders.logFolders(root, fresh: true) != nil)
    let first = scan()
    precondition(first.progress?.offset == a.count && first.scan.entries.count == 1)
    let saved = try JSONEncoder().encode(first.progress!)
    try (a + b).write(to: url)
    let resumed = scan(try JSONDecoder().decode(ScanProgress.self, from: saved))
    precondition(resumed.scan.entries.count == 2 && resumed.progress?.offset == a.count + b.count)
    try one.write(to: plain)
    let copies = listLogFiles(in: [root], includeCodexZstd: true)
    precondition(copies.count == 2)
    var ledger = resumed.scan.entries
    for file in copies {
        let result = ScanProgress.scan(file, previous: nil, fresh: .codex(CodexScanState()), historyStart: .distantPast)
        ledger.merge(result.scan.entries) { old, _ in old }
    }
    precondition(ledger.count == 2 && ledger["codex:one"]?.totalTokens == 33)
    try compress(two.dropLast()).write(to: url)
    precondition(scan(resumed.progress).scan.entries.count == 1)
    try Data([1, 2, 3, 4, 5]).write(to: url)
    precondition(scan().scan.entries.isEmpty)
    // A single frame larger than the line limit, with enough entropy to pass the expansion guard.
    var large = one
    for i in 0..<34000 {
        large.append(Data((String(i) + String(repeating: "x", count: 1000)).utf8))
        large.append(10)
    }
    let archive = compress(large + two)
    try archive.dropLast().write(to: url)
    precondition(scan().scan.entries.isEmpty)
    try archive.write(to: url)
    precondition(scan().scan.entries.count == 2)
    print("Codex Zstd discovery, resume, replacement, duplicate and large frame checks passed.")
}

// A DeepSeek session may grow across Zstd frames, and a fork replays its parent's prefix.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = root.appendingPathComponent("work/session-test")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("session.v4.jsonl.zstd")
    let ms = Int64(day(-1).timeIntervalSince1970 * 1000)
    let usage = ["inputTokens": 700, "cacheReadTokens": 300, "outputTokens": 100, "totalTokens": 1100]
    let header = try fixtureLine(["type": "session", "id": "session-test", "isSeeded": true])
    let context = try fixtureLine(["type": "request/context", "data": ["model": "deepseek-flash"]])
    let boundary = try fixtureLine(["type": "session/end-seed", "data": ["inherited": true]])
    let reply = try fixtureLine(["type": "assistant/message", "time": ms, "data": ["turn": 1, "step": 1, "usage": usage]])
    let stream: [[String: Any]] = [["type": "chunk", "chunk": ["type": "usage", "usage": usage]]]
    let attempt = try fixtureLine(["type": "assistant/attempt", "time": ms, "data": ["turn": 1, "step": 1, "stream": stream]])
    let retry = try fixtureLine(["type": "llm/retry-started", "data": ["turn": 1, "step": 1]])
    let original = header + context + reply + boundary + context + attempt + reply
    let a = compress(original), b = compress(retry + attempt)
    try original.write(to: dir.appendingPathComponent("session.v3.jsonl"))
    try (a + b.dropLast(3)).write(to: url)
    let files = DeepSeekScanState.listFiles(in: root)
    precondition(files.count == 1 && files[0].url.lastPathComponent == url.lastPathComponent)
    let first = ScanProgress.scan(files[0], previous: nil, fresh: .deepSeek(DeepSeekScanState()), historyStart: day(-2))
    precondition(first.scan.entries.count == 1 && first.progress?.offset == a.count)
    try (a + b).write(to: url)
    let second = ScanProgress.scan(DeepSeekScanState.listFiles(in: root)[0], previous: first.progress,
                                   fresh: .deepSeek(DeepSeekScanState()), historyStart: day(-2))
    let values = Array(second.scan.entries.values)
    precondition(values.count == 2 && values.allSatisfy { $0.cacheRead == 300 && $0.input == 700 && $0.output == 100 })
    let period = DashboardPeriod(entries: values + entries, prices: catalog.models, end: today, scope: .deepSeek)
    let result = period.day(day(-1))
    precondition(result.deepSeek.tokens == 2200 && result.total.tokens == 2200 && result.unpricedTokens == 0)
    precondition(!UsageScope.deepSeek.showsLimits)
    let reader = try FileHandle(forReadingFrom: url)
    var partial = ScanProgress(state: .deepSeek(DeepSeekScanState()))
    let ctx = LineContext(path: url.path, historyStart: day(-2))
    precondition(partial.readZstd(reader, context: ctx, budget: 1) == .more && partial.offset == a.count)
    try reader.seek(toOffset: UInt64(partial.offset))
    precondition(partial.readZstd(reader, context: ctx) == .complete && partial.offset == a.count + b.count)
    try reader.close()
    // Individually small frames must not reset the expansion budget.
    let frame = compress(Data(repeating: 32, count: 4 << 20) + Data([10]))
    var frames = Data()
    for _ in 0..<9 { frames.append(frame) }
    try frames.write(to: url)
    let huge = ScanProgress.scan(DeepSeekScanState.listFiles(in: root)[0], previous: nil,
                                 fresh: .deepSeek(DeepSeekScanState()), historyStart: day(-2))
    precondition(huge.progress == nil)

    print("DeepSeek Harness frame resume, fork, attempt, cache, pricing and scope checks passed.")
}

for (tokens, rate) in [(32000, 0.06), (32001, 0.10), (128001, 0.16), (256001, 0.32)] {
    var cached = entry(0, .qwen, 0, model: "qwen3-coder-flash")
    cached.cacheRead = tokens
    checkCost(cached, Double(tokens) * rate / 1_000_000)
}

// A mixed-model turn must be attributable by step, even when the aliases and counts coincide.
do {
    let ctx = LineContext(path: "/group/session/agents/main/wire.jsonl", historyStart: day(-2))
    let ms = Int64(day(-1).timeIntervalSince1970 * 1000)
    for mismatch in [false, true] {
        var state = KimiScanState()
        state.feed(try fixtureLine(["type": "turn.prompt", "turnId": 1, "agentId": "main"]), ctx)
        for step in 1...2 {
            var counts = ["inputOther": 700, "inputCacheRead": 300, "output": 100]
            state.feed(try fixtureLine(["type": "usage.record", "usageScope": "turn", "time": ms + Int64(step),
                                       "model": "alias", "agentId": "main", "usage": counts]), ctx)
            if mismatch && step == 2 { counts["output"] = 90 }
            let event: [String: Any] = ["type": "step.end", "turnId": 1, "step": step, "usage": counts]
            state.feed(try fixtureLine(["type": "context.append_loop_event", "agentId": "main", "event": event]), ctx)
        }
        let steps: [[String: Any]] = [["model": "kimi-k3.1-pro", "step": 2, "role": "step"],
                                      ["model": "kimi-k3", "step": 1, "role": "step"]]
        state.feed(try fixtureLine(["type": "turn.ended", "agentId": "main", "turnId": 1, "modelSteps": steps]), ctx)
        let result = state.finish(LogFile(url: URL(fileURLWithPath: ctx.path), size: 0, mtime: Date()))
        let models = result.entries.values.sorted { $0.date < $1.date }.map(\.model)
        precondition(models == (mismatch ? ["alias", "alias"] : ["kimi-k3", "kimi-k3.1-pro"]))
    }
    print("Kimi mixed-model step matching and ambiguous usage fallback passed.")
}

// Distinct steps can share a millisecond and totals, even across a scan boundary.
do {
    let ctx = LineContext(path: "/group/session/agents/main/wire.jsonl", historyStart: day(-2))
    let ms = Int64(day(-1).timeIntervalSince1970 * 1000)
    let file = LogFile(url: URL(fileURLWithPath: ctx.path), size: 0, mtime: today)
    let base = "kimi:turn:session:main:\(ms)#1100#100"
    for split in [false, true] {
        var state = KimiScanState()
        for _ in 1...2 {
            state.feed(try fixtureLine(["type": "turn.prompt", "agentId": "main", "turnId": 1]), ctx)
            for step in 1...2 {
                let read = split && step == 2 ? 100 : 300
                let counts = ["inputOther": 1000 - read, "inputCacheRead": read, "output": 100]
                let row = try fixtureLine(["type": "usage.record", "usageScope": "turn", "time": ms,
                                           "agentId": "main", "model": "alias", "usage": counts])
                let event: [String: Any] = ["type": "step.end", "step": step, "turnId": 1, "usage": counts]
                let end = try fixtureLine(["type": "context.append_loop_event", "agentId": "main", "event": event])
                state.feed(row, ctx)
                if step == 2 {
                    state = try JSONDecoder().decode(KimiScanState.self, from: JSONEncoder().encode(state))
                }
                state.feed(end, ctx)
                state.feed(row, ctx)
                state.feed(end, ctx)
            }
            let steps: [[String: Any]] = [["model": "kimi-k3", "step": 1, "role": "step"],
                                          ["model": "kimi-k3.1-pro", "step": 2, "role": "step"]]
            state.feed(try fixtureLine(["type": "turn.ended", "agentId": "main", "turnId": 1, "modelSteps": steps]), ctx)
            let rows = state.finish(file).entries
            let second = rows[base + "#step:1:2"]
            precondition(rows.count == 2 && rows[base]?.model == "kimi-k3" && rows[base]?.cacheRead == 300)
            precondition(second?.model == "kimi-k3.1-pro" && second?.cacheRead == (split ? 100 : 300))
            precondition(rows.values.reduce(0) { $0 + $1.totalTokens } == 2200)
        }
    }
    print("Kimi same-ms step collisions, incremental resume and replay checks passed.")
}

// Gemini CLI 0.66 appends a second copy of the message when usage arrives.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let chats = root.appendingPathComponent("project/chats")
    try FileManager.default.createDirectory(at: chats.appendingPathComponent("parent"), withIntermediateDirectories: true)
    let url = chats.appendingPathComponent("session-test.jsonl")
    var msg: [String: Any] = ["type": "gemini", "id": UUID().uuidString, "model": "gemini-3.1-pro-preview",
                              "timestamp": ISO8601DateFormatter().string(from: day(-1))]
    let first = try fixtureLine(msg)
    try first.write(to: url)
    let initialFiles = GeminiScanState.listFiles(in: root)
    precondition(initialFiles.count == 1)
    let pending = ScanProgress.scan(initialFiles[0], previous: nil,
                                    fresh: .gemini(GeminiScanState()), historyStart: day(-2))
    precondition(pending.scan.entries.isEmpty)
    msg["tokens"] = ["input": 1000, "cached": 300, "output": 70, "thoughts": 30, "tool": 0, "total": 1100]
    let line = try fixtureLine(msg)
    try (first + line + line).write(to: url)
    try line.write(to: root.appendingPathComponent("project/session-unrelated.jsonl"))
    msg["id"] = UUID().uuidString
    msg["tokens"] = ["input": 980, "cached": 300, "output": 70, "thoughts": 30, "tool": 20, "total": 1100]
    try fixtureLine(msg).write(to: chats.appendingPathComponent("parent/child.jsonl"))
    let files = GeminiScanState.listFiles(in: root)
    precondition(files.count == 2)
    let values = files.flatMap { file in
        ScanProgress.scan(file, previous: file.url.lastPathComponent == url.lastPathComponent ? pending.progress : nil,
                          fresh: .gemini(GeminiScanState()), historyStart: day(-2)).scan.entries.values
    }
    precondition(values.count == 2 && values.allSatisfy { $0.input == 700 && $0.cacheRead == 300 && $0.output == 100 })
    let result = DashboardPeriod(entries: values + entries, prices: catalog.models, end: today, scope: .gemini).day(day(-1))
    precondition(result.gemini.tokens == 2200 && result.total.tokens == 2200 && result.unpricedTokens == 0)
    precondition(!UsageScope.gemini.showsLimits)
    print("Gemini CLI message revisions, subagents, cache, thoughts, tools, pricing and scope passed.")
}

// Onboarding platform picker & dynamic per-platform step order.
do {
    precondition(Onboarding.steps(selected: [.codex], hasCodexAccounts: false)
                 == [.welcome, .language, .platforms, .style, .alerts, .ready])
    precondition(Onboarding.steps(selected: [.codex], hasCodexAccounts: true)
                 == [.welcome, .language, .platforms, .codex, .style, .alerts, .ready])
    precondition(Onboarding.steps(selected: [.claude, .antigravity], hasCodexAccounts: true)
                 == [.welcome, .language, .platforms, .claude, .antigravity, .style, .alerts, .ready])

    let suiteName = "Nommeter.OnboardingTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    precondition(Onboarding.initialPlatforms(detected: [.claude], defaults: defaults) == [.claude])
    precondition(Onboarding.initialPlatforms(detected: [], defaults: defaults) == Set(AccountsPage.main))

    // Applying selected main platforms preserves any non-main source already in the sidebar and leaves statsExcluded untouched.
    defaults.set("Codex,OpenCode", forKey: AccountsPage.listedKey)
    defaults.set(["Kimi"], forKey: AppModel.statsExcludedKey)
    defaults.set(true, forKey: Onboarding.doneKey)
    Onboarding.applyPlatforms([.antigravity], defaults: defaults)

    precondition(defaults.string(forKey: AccountsPage.listedKey) == "Antigravity,OpenCode")
    precondition(!defaults.bool(forKey: ProviderVisibility.codexKey))
    precondition(!defaults.bool(forKey: ProviderVisibility.claudeKey))
    precondition(defaults.bool(forKey: AntigravityLimits.panelVisibleKey))
    precondition(defaults.stringArray(forKey: AppModel.statsExcludedKey) == ["Kimi"])
    precondition(Onboarding.initialPlatforms(detected: [.codex, .claude], defaults: defaults) == [.antigravity])

    // Selecting none of the main platforms keeps only existing non-main listed sources (or "-" if none).
    defaults.removeObject(forKey: AccountsPage.listedKey)
    defaults.removeObject(forKey: AccountsPage.legacyPinnedKey)
    Onboarding.applyPlatforms([], defaults: defaults)
    precondition(defaults.string(forKey: AccountsPage.listedKey) == "-")
    precondition(Onboarding.initialPlatforms(detected: [.codex], defaults: defaults).isEmpty)
    print("Onboarding platform picker, step order and settings sync passed.")
}

do {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let target = folder.appendingPathComponent("test")
    let request = folder.appendingPathComponent("refresh-request")
    let minutes = folder.appendingPathComponent("refresh-minutes")
    let original = Data("unchanged".utf8)
    try original.write(to: target)
    try FileManager.default.createSymbolicLink(at: request, withDestinationURL: target)
    precondition(mkfifo(minutes.path, 0o600) == 0)
    let now = Date().addingTimeInterval(86400)
    let missing = folder.appendingPathComponent("missing")
    precondition(AntigravityLimits.requestRefresh(current: nil, requestDirectory: missing, now: now) == .notInstalled)
    precondition(AntigravityLimits.requestRefresh(current: nil, requestDirectory: folder, now: now) == .failed)
    precondition(!AntigravityLimits.requestRefreshIfNeeded(current: nil, requestDirectory: folder, now: now))
    let after = try Data(contentsOf: target)
    precondition(after == original)
    try FileManager.default.removeItem(at: request)
    try FileManager.default.removeItem(at: minutes)
    precondition(AntigravityLimits.requestRefresh(current: nil, requestDirectory: folder, now: now) == .requested)
    precondition(AntigravityLimits.requestRefresh(current: nil, requestDirectory: folder, now: now.addingTimeInterval(10)) == .cooldown)
    let fresh = AntigravityLimits(updatedAt: now.addingTimeInterval(60), checkedAt: now.addingTimeInterval(60),
                                  source: "agy", plan: nil, groups: [])
    precondition(AntigravityLimits.requestRefresh(current: fresh, requestDirectory: folder, now: now.addingTimeInterval(120)) == .fresh)
    let requestedAt = try FileManager.default.attributesOfItem(atPath: request.path)[.modificationDate] as! Date
    let answered = AntigravityLimits(updatedAt: requestedAt, checkedAt: requestedAt, source: "agy", plan: nil, groups: [])
    precondition(!answered.requestUnanswered(requestDirectory: folder, now: requestedAt.addingTimeInterval(60)))
    let pending = AntigravityLimits(updatedAt: requestedAt.addingTimeInterval(-5),
                                    checkedAt: requestedAt.addingTimeInterval(-5), source: "agy", plan: nil, groups: [])
    precondition(!pending.requestUnanswered(requestDirectory: folder, now: requestedAt.addingTimeInterval(10)))
    precondition(pending.requestUnanswered(requestDirectory: folder, now: requestedAt.addingTimeInterval(30)))
    AntigravityLimits.syncRefreshMinutes(30, requestDirectory: folder)
    let interval = try String(contentsOf: minutes, encoding: .utf8)
    precondition(interval == "30\n")
    print("Antigravity request checks passed.")
}

// Different raw variants share a price name, but have independent cumulative counters.
do {
    let context = LineContext(path: "/fixtures/session/events.jsonl", historyStart: .distantPast)
    let file = LogFile(url: URL(fileURLWithPath: context.path), size: 0, mtime: today)
    var state = CopilotScanState()
    func metric(_ count: Int) -> [String: Any] {
        ["requests": ["count": count], "usage": ["inputTokens": 1000 * count, "outputTokens": 100 * count]]
    }
    func shutdown(_ id: String, _ models: [String: Any]) throws {
        let data = try fixtureLine(["id": id, "timestamp": "2026-06-01T10:00:00Z", "type": "session.shutdown",
                                    "data": ["modelMetrics": models]])
        state.feed(data, context)
    }
    let base = "claude-sonnet-5.5", variant = base + "-1m"
    try shutdown("one", [base: metric(1), variant: metric(2)])
    let first = state.finish(file).entries
    precondition(first.count == 1 && first.values.first?.totalTokens == 3300 && first.values.first?.replyCount == 3)
    try shutdown("two", [variant: metric(3)])
    try shutdown("three", [base: metric(2), variant: metric(3)])
    try shutdown("three", [base: metric(2), variant: metric(3)])
    let rows = state.finish(file).entries
    precondition(rows.count == 3 && rows.values.reduce(0) { $0 + $1.totalTokens } == 5500)
    var qwen = QwenScanState()
    for (i, total) in ([nil, 1100, 1600] as [Int?]).enumerated() {
        var usage = ["promptTokenCount": 1000, "candidatesTokenCount": 100, "thoughtsTokenCount": 500]
        usage["totalTokenCount"] = total
        let data = try fixtureLine(["type": "assistant", "uuid": "u\(i)", "sessionId": "s", "timestamp": "2026-06-01T10:00:00Z",
                                    "model": "qwen3.7-plus", "usageMetadata": usage])
        qwen.feed(data, context)
    }
    precondition(qwen.finish(file).entries.values.map(\.output).sorted() == [100, 600, 600])
    for weak in ["unknown", "plus", "plus#2"] {
        let tag = "plus|abcdef012345"
        precondition(CodexAccounts.better(weak, tag) == tag && CodexAccounts.better(tag, weak) == tag)
    }
    precondition(CodexAccounts.better("plus#2", "plus") == "plus#2")
    print("Variant deltas, thought tokens and account precedence passed.")
}

do {
    let defs = UserDefaults.standard
    let domain = defs.volatileDomain(forName: UserDefaults.argumentDomain)
    func settings(_ zone: String, show: Bool = false) {
        var values = domain
        values[AppCalendar.timeZoneKey] = zone
        values[ModelBreakdown.showsStealthNamesKey] = show
        defs.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
    }
    defer { defs.setVolatileDomain(domain, forName: UserDefaults.argumentDomain) }
    settings("America/New_York")
    let hidden = entry(-1, .opencode, 800, model: "iceman-free")
    let unknown = entry(-1, .opencode, 200, model: "unknown")
    var partial = entry(-1, .opencode, 30)
    partial.cacheWriteUnspecified = 10
    let rows = [hidden, unknown, partial, entry(-1, .opencode, 1_000_000)]
    let summary = CostMath.summarize(rows, since: .distantPast, prices: prices)
    precondition(summary.totalTokens == 1_001_040 && summary.total == 1 && summary.byModel.count == 1)
    precondition(summary.unpriced == ["sample": 40] && summary.missingPrices.isEmpty)
    precondition(summary.amount(for: summary.byModel[0])?.hasSuffix("+") == true)
    let stats = AdvancedStats.make(entries: rows, scope: .all, range: .week, prices: prices, now: today, calendar: cal)
    precondition(stats.tokens == summary.totalTokens && stats.unpricedTokens == 40 && stats.unpricedModels == ["sample"])
    let groups = UsageCostGroups.tokenTotals(rows)
    precondition(groups.keys.allSatisfy { $0.model == "" || $0.model == "sample" })
    precondition(UsageCostGroups.total(groups).reduce(0,+) == Double(summary.totalTokens))
    let receipt = BakeReceipt(bake: FocusBake(start: hidden.date), entries: [unknown, hidden], prices: prices)
    precondition(receipt.opencode?.tokens == 1000 && receipt.opencode?.unpriced == false)
    let csv = AppModel.usageCSV(rows, prices: prices, calendar: cal, hideCosts: false)
    precondition(csv.rows == 2 && !csv.text.contains("iceman-free") && !csv.text.contains("unknown") && csv.text.contains(",1.0000,40"))
    settings("America/New_York", show: true)
    let noCosts = AppModel.usageCSV(rows, prices: prices, calendar: cal, hideCosts: true)
    precondition(noCosts.rows == 3 && noCosts.text.contains("iceman-free") && !noCosts.text.contains("unknown"))
    precondition(!noCosts.text.contains("estimated_cost_usd") && !noCosts.text.contains("1.0000"))
    let visible = AdvancedStats.modelLines(rows, prices: prices)
    precondition(visible.count == 2 && visible.first { $0.key == hidden.model }?.unpricedTokens == 0)
    let samples = ["plus", "claude", "antigravity-gemini"].map {
        QuotaSample(plan: $0, observedAt: day(-1), resetsAt: today, used: 25)
    }
    var scan = ScanResult(entries: [entry(-1,.claude,10),entry(-1,.codex,20),entry(-1,.antigravity,30)],
                          limits: [], quotaSamples: samples, retainedOnly: 0, claudeLimits: [], claudeFolderHints: [],
                          scannedAt: today, fileCount: 0, seconds: 0)
    let claude = scan.claudeActivity, ag = scan.antigravityActivity
    scan.excludeFromStats([Provider.claude.rawValue, Provider.antigravity.rawValue])
    precondition(scan.entries.count == 1 && scan.quotaSamples.map(\.plan) == ["plus"])
    precondition(scan.claudeActivity == claude && scan.antigravityActivity == ag)
    print("Partial pricing, hidden models, CSV, receipt and source exclusion checks passed.")

    let iso = ISO8601DateFormatter()
    func timed(_ stamp: String) -> UsageEntry {
        var row = entry(-1, .codex, 100)
        row.date = iso.date(from: stamp)!
        return row
    }
    let repeated = [timed("2026-11-01T05:10:00Z"), timed("2026-11-01T06:10:00Z")]
    let heat = AdvancedStats.make(entries: repeated, scope: .all, range: .week, prices: prices, now: today, calendar: cal).heatmap
    precondition(heat.activeShare(1, 1) == 1 && heat.responses[0][1] == 2 && heat.slots[0][1] == 2 && heat.weeks[0][1] == 1 && heat.active[0][1] == 1)
    precondition(heat.responsesPerHour(1, 1) == 1)
    let chart = CostMath.chart(repeated, range: .today, prices: prices, now: repeated[1].date)
    precondition(chart.filter { $0.provider == .codex }.count == 25 && chart.reduce(0) { $0 + $1.tokens } == 200)
    settings("America/Havana")
    let havana = AppCalendar.current
    let four = ["07","08","09","10"].map { timed("2026-03-\($0)T16:00:00Z") }
    let bars = CostMath.chart(four, range: .week, prices: prices, now: four.last!.date)
    precondition(bars.filter { $0.tokens > 0 }.count == 4 && bars.reduce(0) { $0 + $1.tokens } == 400)
    let spring = AdvancedStats.make(entries: four, scope: .all, range: .week, prices: prices, now: four[1].date, calendar: havana)
    precondition(spring.comparisonSplit == havana.startOfDay(for: spring.comparisonSplit))
    precondition(spring.comparisonStart == havana.startOfDay(for: spring.comparisonStart))
    let following = timed("2026-03-15T16:00:00Z")
    let week = AdvancedStats.make(entries: four, scope: .all, range: .week, prices: prices, now: following.date, calendar: havana)
    precondition(week.window.days == 7 && week.days.count == 7 && week.heatmap.slots[0][0] == 0)
    precondition(week.heatmap.activeShare(1, 0) == nil && week.heatmap.busiestWeekday != nil)
    print("Repeated hours and midnight DST checks passed.")
}

do {
    var oldDay = entry(-4, .codex, 100, replies: 2, model: "gemini-3.8-flash")
    oldDay.date = rateChange.addingTimeInterval(-48 * 3600)
    checkCost(oldDay, 0.000075)
    oldDay.date = rateChange.addingTimeInterval(48 * 3600)
    checkCost(oldDay, 0.00015)
    oldDay.date = rateChange
    precondition(Pricing.cost(oldDay, table: catalog.models) == nil)
    oldDay.model = "qwen3-coder-flash"
    checkCost(oldDay, 0.00003)
    oldDay.input = 32_001
    precondition(Pricing.cost(oldDay, table: catalog.models) == nil)
    print("Historical tariff boundary checks passed.")
}

do {
    var scan = ScanResult(entries: [entry(-84, .codex, 10), entry(0, .claude, 20)],
                          limits: [], quotaSamples: [], retainedOnly: 0, claudeLimits: [], claudeFolderHints: [],
                          scannedAt: today, fileCount: 0, seconds: 0)
    func total() -> Int { WidgetPublishing.activity(scan).values.reduce(0, +) }
    precondition(total() == 10)
    scan.scannedAt = today.addingTimeInterval(30)
    precondition(total() == 10)
    scan.scannedAt = today.addingTimeInterval(3600)
    precondition(total() == 30)
    scan.scannedAt = day(1)
    precondition(total() == 20)
    scan.scannedAt = today
    precondition(total() == 10)
    print("Widget activity cache time boundaries passed.")
}

// The menu bar and tin use identical fallback order. A group ID is never a usage account.
do {
    func tin(_ ids: [String], _ choice: String? = nil) -> WidgetSnapshot {
        WidgetSnapshot(biscuitPlan: choice, accounts: ids.map {
            WidgetSnapshot.Account(id: $0, name: $0, observedAt: today, session: nil, weekly: nil)
        }, activity: [:])
    }
    let ag = "antigravity-gemini"
    let second = "claude-code#2"
    let ids = ["unknown", "plus", "claude", second, ag]
    let limits = ids.map { LimitSnapshot(observedAt: today, plan: $0) }
    for choice in ["", "unknown", "pro", "plus", "claude", second, "claude-code#3", ag] {
        let menu = WidgetSnapshot.preferred(limits, plan: choice, id: \.plan)
        precondition(menu?.plan == tin(ids, choice).biscuitAccount?.id)
    }
    precondition(tin(["unknown"]).biscuitAccount == nil)
    precondition(tin(["unknown", "claude"]).biscuitAccount?.id == "claude")
    precondition(tin([ag]).biscuitAccount?.id == ag)
    precondition(tin(ids, "claude-code#3").biscuitAccount?.id == "claude")
    precondition(UsageScope.biscuitTin(nil) == .all)
    precondition(UsageScope.biscuitTin(tin(ids)) == .account("plus"))
    precondition(UsageScope.biscuitTin(tin(["claude"])) == .claude)
    precondition(UsageScope.biscuitTin(tin(ids, "claude")) == .account("claude-code#1"))
    precondition(UsageScope.biscuitTin(tin(ids, second)) == .account(second))
    for group in [ag, "antigravity-3p"] {
        let scope = UsageScope.biscuitTin(tin(ids + ["antigravity-3p"], group))
        precondition(scope == .antigravity && scope.includes(entry(0, .antigravity, 1)))
        precondition(!scope.includes(entry(0, .codex, 1)))
    }
    let window = LimitWindow(usedPercent: 90, resetsAt: day(1), windowMinutes: 300)
    let accounts = [ag, "antigravity-3p"].map {
        LimitAlerts.Account(id: $0, name: $0, windows: [.session: window], observedAt: today)
    }
    var settings = LimitAlerts.Settings(kinds: [.reset])
    let resets = LimitAlerts.decide(accounts + accounts, settings: settings, sent: [:], now: today).scheduled
    precondition(resets.count == 2 && Set(resets.map(\.id)).count == 2)
    settings.muted = [ag]
    let muted = LimitAlerts.decide(accounts + accounts, settings: settings, sent: [:], now: today).scheduled
    precondition(muted.count == 1 && muted.first?.id == resets.last?.id)
    print("Menu and tin fallback, widget navigation and reset schedule checks passed.")
}
