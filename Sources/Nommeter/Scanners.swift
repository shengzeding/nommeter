import Foundation

/// What a scanner needs besides the line itself.
struct LineContext {
    let path: String
    let historyStart: Date
    let decoder = JSONDecoder()
}

/// Codex session logs carry three kinds of records we need:
///  - turn_context: which model a turn used
///  - token_usage_record: token counts per model response (newer logs)
///  - event_msg/token_count: token counts (older logs) and the account's rate limits
///
/// The state is fed one line at a time and saved between scans, so a growing log is read on from where the
/// last scan stopped. Change `ScanCache.version` whenever what it finds in a line changes.
struct CodexScanState: Codable {
    static let filter = ["\"session_meta\"", "\"turn_context\"", "\"token_usage_record\"", "\"token_count\""]

    struct Pending: Codable { var key: String; var entry: UsageEntry }

    var entries: [String: UsageEntry] = [:]
    var limits: [String: LimitSnapshot] = [:]
    var turnModel: [String: String] = [:]
    var lastModel = "unknown"
    var accountTag: String?
    var firstPlan: String?
    var currentPlan: String?
    var pendingResponseKey: String?
    var hasRecords = false
    var tokenCountEntries: [Pending] = []
    var lastCumulative = -1
    var quotaSamples: [QuotaSample.Key: QuotaSample] = [:]

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let o = try? context.decoder.decode(LogObject.self, from: line),
              let p = o.object("payload") else { return }
        let type = o.string("type")
        let ts = parseTimestamp(o.string("timestamp"))

        if type == "session_meta" {
            if accountTag == nil { accountTag = CodexAccounts.tag(account: p.string("creator_account_id"), user: p.string("creator_user_id")) }
        } else if type == "turn_context" {
            let m = ModelName.clean(p.string("model"))
            lastModel = m
            if let t = p.string("turn_id") { turnModel[t] = m }
        } else if type == "token_usage_record" {
            hasRecords = true
            tokenCountEntries = []      // only used for logs without these records
            guard let u = p.object("usage"), let ts else { return }
            let model = p.string("turn_id").flatMap { turnModel[$0] }
                ?? p.string("root_turn_id").flatMap { turnModel[$0] }
                ?? lastModel
            // Without a response id, the time and token counts name the response: the same in a moved,
            // archived or forked copy of the log, unlike the file path.
            let key = "codex:" + (p.string("response_id") ?? "\(ts.timeIntervalSince1970)#\(u.tokens("total_tokens"))#\(u.tokens("output_tokens"))")
            pendingResponseKey = key
            entries[key] = Self.entry(u, date: ts, model: model, plan: currentPlan ?? "")
        } else if type == "event_msg", p.string("type") == "token_count" {
            defer { pendingResponseKey = nil }
            if let rl = p.object("rate_limits"), (rl.string("limit_id") ?? "codex") == "codex" {
                if let observed = rl.string("plan_type") {
                    currentPlan = observed
                    if firstPlan == nil { firstPlan = observed }
                    // The response record precedes its quota event, including after an account switch.
                    if let key = pendingResponseKey { entries[key]?.account = observed }
                }
                let plan = currentPlan ?? "unknown"
                if let ts {
                    let snap = LimitSnapshot(observedAt: ts, plan: plan,
                                             primary: Self.window(rl.object("primary")), secondary: Self.window(rl.object("secondary")))
                    if ts >= context.historyStart, let sample = QuotaSample(plan: plan, observedAt: ts, window: snap.primary) {
                        QuotaSample.insert(sample, into: &quotaSamples)
                    }
                    if let old = limits[plan], old.observedAt > ts { } else { limits[plan] = snap }
                }
            }
            if let info = p.object("info"),
               let total = info.object("total_token_usage")?.number("total_tokens").flatMap({ Int(exactly: $0) }),
               total != lastCumulative,
               let last = info.object("last_token_usage"), let ts {
                lastCumulative = total
                // Keyed by time and running total, which a moved or forked copy of the log repeats.
                if !hasRecords { tokenCountEntries.append(Pending(key: "codex-tc:\(ts.timeIntervalSince1970)#\(total)",
                                                 entry: Self.entry(last, date: ts, model: lastModel, plan: currentPlan ?? ""))) }
            }
        }
    }

    func finish(_ file: LogFile) -> FileScan {
        var entries = entries
        var limits = limits
        var quotaSamples = quotaSamples
        // Older logs have no per-response records; fall back to token_count events.
        if !hasRecords {
            for pending in tokenCountEntries { entries[pending.key] = pending.entry }
        }
        // Responses logged before the first rate-limit event get the file's account.
        let filePlan = firstPlan ?? "unknown"
        for (k, e) in entries where e.account.isEmpty { entries[k]?.account = filePlan }
        // Mark everything with the session's account; CodexAccounts.resolve turns it into a stable key.
        // Numbers logged without a plan are marked too: the account still tells whose they are.
        if let accountTag {
            let tagged = { (plan: String) in plan + "|" + accountTag }
            for (k, e) in entries { entries[k]?.account = tagged(e.account) }
            limits = Dictionary(uniqueKeysWithValues: limits.map { plan, s in
                (tagged(plan), LimitSnapshot(observedAt: s.observedAt, plan: tagged(plan), primary: s.primary, secondary: s.secondary))
            })
            quotaSamples = Dictionary(uniqueKeysWithValues: quotaSamples.values.map { sample in
                let relabelled = sample.relabelled(tagged(sample.plan))
                return (relabelled.key, relabelled)
            })
        }
        return FileScan(size: file.size, mtime: file.mtime, entries: entries, quotaSamples: quotaSamples, limits: limits)
    }

    private static func entry(_ u: LogObject, date: Date, model: String, plan: String) -> UsageEntry {
        let input = u.tokens("input_tokens")      // includes cached input
        let cached = min(u.tokens("cached_input_tokens"), input)
        return UsageEntry(date: date, provider: .codex, account: plan, model: model,
                          input: input - cached, cacheRead: cached, cacheWrite5m: 0, cacheWrite1h: 0,
                          output: u.tokens("output_tokens"),  // includes reasoning tokens
                          fast: false)
    }

    private static func window(_ w: LogObject?) -> LimitWindow? {
        guard let w, let used = w.number("used_percent") else { return nil }
        // A reset time outside 1970...2096 is junk; turning it into minutes later would overflow.
        let resets = w.number("resets_at").flatMap { (0...4e9).contains($0) ? Date(timeIntervalSince1970: $0) : nil }
        return LimitWindow(usedPercent: used, resetsAt: resets, windowMinutes: w.integer("window_minutes"))
    }
}

/// Claude Code transcripts: each assistant line carries message.model and message.usage.
/// One response can span several lines with the same message id, so entries are keyed by it.
/// Fed and saved like CodexScanState.
struct ClaudeScanState: Codable {
    static let filter = ["\"credential_org\"", "\"usage\""]

    var entries: [String: UsageEntry] = [:]
    var organization: String?       // hashed tag; set by the session's sign-in line
    var firstOrganization: String?
    var signIns: [ClaudeSignIn] = []

    mutating func feed(_ line: Data, _ context: LineContext) {
        guard let o = try? context.decoder.decode(LogObject.self, from: line) else { return }
        if o.string("type") == "attachment", let a = o.object("attachment"), a.string("type") == "credential_org" {
            organization = ClaudeAccounts.tag(organization: a.string("organizationUuid"), account: a.string("accountUuid"))
            if firstOrganization == nil { firstOrganization = organization }
            if let organization { signIns.append(ClaudeSignIn(at: parseTimestamp(o.string("timestamp")), tag: organization)) }
            return
        }
        guard o.string("type") == "assistant",
              let msg = o.object("message"),
              let u = msg.object("usage"),
              let ts = parseTimestamp(o.string("timestamp")) else { return }
        if msg.string("model")?.hasPrefix("<") == true { return }   // synthetic placeholder messages
        let model = ModelName.clean(msg.string("model"))
        var w5 = 0, w1 = 0
        if let cc = u.object("cache_creation") {
            w5 = cc.tokens("ephemeral_5m_input_tokens")
            w1 = cc.tokens("ephemeral_1h_input_tokens")
        } else {
            w5 = u.tokens("cache_creation_input_tokens")
        }
        let e = UsageEntry(date: ts, provider: .claude, account: organization.map { ClaudeAccounts.scanned(tag: $0, inferred: false) } ?? "", model: model,
                           input: u.tokens("input_tokens"), cacheRead: u.tokens("cache_read_input_tokens"),
                           cacheWrite5m: w5, cacheWrite1h: w1, output: u.tokens("output_tokens"),
                           fast: u.string("speed") == "fast")
        let key = "claude:" + (msg.string("id") ?? o.string("requestId") ?? "\(context.path)#\(entries.count)")
        if let old = entries[key], old.totalTokens >= e.totalTokens { return }
        entries[key] = e
    }

    func finish(_ file: LogFile) -> FileScan {
        var entries = entries
        // Lines written before the sign-in line are taken to belong to the session's first account,
        // marked as inferred so a transcript that saw the sign-in can correct them.
        let fileAccount = firstOrganization.map { ClaudeAccounts.scanned(tag: $0, inferred: true) } ?? ClaudeAccounts.key
        for (k, e) in entries where e.account.isEmpty { entries[k]?.account = fileAccount }
        return FileScan(size: file.size, mtime: file.mtime, entries: entries, limits: [:], claudeSignIns: signIns)
    }
}

enum CodexScanner {
    static var folders: [URL] { CodexFolders.sessionFolders }
}

enum ClaudeScanner {
    static var folders: [URL] { ClaudeFolders.projectFolders }
}

/// Every response ever counted, saved as numbers only (time, account, model, token counts).
/// Codex and Claude Code delete or migrate old session logs; the ledger keeps their usage
/// so past costs don't vanish with the files. Lives in the app's sandbox container.
enum Ledger {
    /// Replies are kept one by one this long; older ones whose log is gone become daily totals (see compact).
    static let keepDays = 400

    /// How long daily totals are kept (Settings → Data).
    enum Retention: String, CaseIterable, Identifiable {
        case detailOnly = "400d", twoYears = "2y", fiveYears = "5y", forever = "all"
        static let key = "historyRetention"
        static var current: Retention { UserDefaults.standard.string(forKey: key).flatMap(Retention.init) ?? .forever }
        var id: String { rawValue }
        var title: String {
            switch self {
            case .detailOnly: "400 days"
            case .twoYears: "2 years"
            case .fiveYears: "5 years"
            case .forever: "Forever"
            }
        }
        /// The first day kept.
        func start(now: Date) -> Date {
            switch self {
            case .detailOnly: now.addingTimeInterval(-Double(Ledger.keepDays) * 86_400)
            case .twoYears: AppCalendar.current.date(byAdding: .year, value: -2, to: now) ?? .distantPast
            case .fiveYears: AppCalendar.current.date(byAdding: .year, value: -5, to: now) ?? .distantPast
            case .forever: .distantPast
            }
        }
    }

    static func isDailyTotal(_ key: String) -> Bool { key.hasPrefix("day:") }

    /// FNV-1a: the same on every launch (Swift's Hasher is seeded per process).
    static func foldHash(_ key: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    static func hashes(_ folded: String?) -> [UInt64] {
        guard let folded, let data = Data(base64Encoded: folded) else { return [] }
        return stride(from: 0, to: data.count - 7, by: 8).map { i in
            data[data.startIndex + i ..< data.startIndex + i + 8].enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * $1.offset) }
        }
    }

    /// Every reply already counted in a daily total.
    static func foldedKeys(_ entries: [String: UsageEntry]) -> Set<UInt64> {
        var set = Set<UInt64>()
        for (key, e) in entries where isDailyTotal(key) { set.formUnion(hashes(e.folded)) }
        return set
    }

    /// Turns replies older than keepDays whose log is gone (`fresh`: keys still read from a log) into one total
    /// per day, provider, account, model and billing rate, and drops totals older than `retention` keeps.
    /// A total keeps every token count, so costs, days and the split by account and model stay as they were;
    /// only the time of day and each reply's own size are lost. `prices` (loaded only when needed) tell which
    /// replies were billed at the long-context rate; replies of a model with no price yet stay as they are,
    /// since that can't be told for them. So do replies with no response ID (keyed by a log's path, or imported
    /// from CodexBar): the app matches those against the same reply read again by time and token counts,
    /// which a daily total no longer has.
    static func compact(_ entries: inout [String: UsageEntry], fresh: Set<String>, now: Date = Date(),
                        retention: Retention = .current, calendar: Calendar = AppCalendar.current,
                        prices: () -> [String: Price] = { Pricing.load() }) {
        let detail = now.addingTimeInterval(-Double(keepDays) * 86_400)
        let keep = retention.start(now: now)
        let old = entries.filter { !isDailyTotal($0.key) && !fresh.contains($0.key) && $0.value.date < detail }
        func foldable(_ key: String) -> Bool { !key.hasPrefix("codexbar:") && !key.contains("/") }
        let expired = entries.filter { isDailyTotal($0.key) && $0.value.date < keep }.keys
        guard !old.isEmpty || !expired.isEmpty else { return }
        for key in expired { entries[key] = nil }
        guard !old.isEmpty else { return }
        let table = prices()
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        var added: [String: [UInt64]] = [:]
        for (key, e) in old {
            let start = calendar.startOfDay(for: e.date)
            guard start >= keep || e.date >= keep else { entries[key] = nil; continue }
            guard foldable(key), let price = Pricing.price(for: e.model, in: table),
                  price.bands?.isEmpty ?? true, Pricing.components(e, price: price) != nil else { continue }
            let prompt = e.input + e.cacheRead + e.cacheWriteTokens
            let long = e.longContext ?? price.longContextAbove.map { prompt > $0 } ?? false
            let total = "day:\(day.string(from: start))|\(e.provider.rawValue)|\(e.account)|\(e.model)|\(e.fast ? 1 : 0)|\(long ? 1 : 0)"
            // Noon, so the day stays the same after a small time zone change.
            var sum = entries[total] ?? UsageEntry(date: start.addingTimeInterval(12 * 3600), provider: e.provider, account: e.account,
                                                    model: e.model, input: 0, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0,
                                                    output: 0, fast: e.fast, replies: 0, longContext: long)
            // Never fold into an out-of-range total that could no longer be backed up.
            let credits = e.credits.flatMap(WorkBuddyScanState.validCredits)
            let combined = (sum.credits ?? 0) + (credits ?? 0)
            guard WorkBuddyScanState.validCredits(combined) != nil,
                  (0...10_000_000).contains(sum.replyCount), (1...10_000_000).contains(e.replyCount),
                  sum.replyCount + e.replyCount <= 10_000_000,
                  [sum.input + e.input, sum.cacheRead + e.cacheRead, sum.cacheWrite5m + e.cacheWrite5m,
                   sum.cacheWrite1h + e.cacheWrite1h, (sum.cacheWriteUnspecified ?? 0) + (e.cacheWriteUnspecified ?? 0),
                   sum.output + e.output].allSatisfy({ $0 <= 1 << 40 }) else { continue }
            entries[key] = nil
            sum.input += e.input
            sum.cacheRead += e.cacheRead
            sum.cacheWrite5m += e.cacheWrite5m
            sum.cacheWrite1h += e.cacheWrite1h
            if let writes = e.cacheWriteUnspecified { sum.cacheWriteUnspecified = (sum.cacheWriteUnspecified ?? 0) + writes }
            if credits != nil { sum.credits = combined }
            sum.output += e.output
            sum.replies = (sum.replies ?? 0) + e.replyCount
            entries[total] = sum
            added[total, default: []].append(foldHash(key))
        }
        for (total, new) in added {
            var data = entries[total]?.folded.flatMap { Data(base64Encoded: $0) } ?? Data()
            for var h in new { withUnsafeBytes(of: &h) { data.append(contentsOf: $0) } }
            entries[total]?.folded = data.base64EncodedString()
        }
    }

    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nommeter/ledger.json")
    }

    static func load(_ file: HistoryFile) -> [String: UsageEntry] {
        file.load { data in
            let saved = try JSONDecoder().decode([String: Lenient<UsageEntry>].self, from: data)
            // Counts are kept within what a log can give (LogObject.tokens), so sums can't overflow.
            let entries = saved.compactMapValues(\.value).mapValues { e in
                var e = e
                if let writes = e.cacheWriteUnspecified { e.cacheWriteUnspecified = min(max(writes, 0), 1 << 40) }
                e.credits = e.credits.flatMap(WorkBuddyScanState.validCredits)
                if e.provider == .copilot, !e.isDailyTotal, !(1...10_000_000).contains(e.replyCount) { e.replies = nil }
                for k in [\UsageEntry.input, \.cacheRead, \.cacheWrite5m, \.cacheWrite1h, \.output] { e[keyPath: k] = min(max(e[keyPath: k], 0), 1 << 40) }
                return e
            }
            return (entries, saved.count - entries.count)
        } ?? [:]
    }

    static func save(_ entries: [String: UsageEntry], to file: HistoryFile) throws {
        // Keep the existing JSON object format and atomic replacement, but bound
        // the encoder's temporary object graph for large histories.
        let encoder = JSONEncoder()
        guard entries.count > 4096 else { return try file.save(encoder.encode(entries)) }
        var data = Data([0x7b])
        var batch: [String: UsageEntry] = [:]
        func appendBatch() throws {
            guard !batch.isEmpty else { return }
            let part = try encoder.encode(batch)
            if data.count > 1 { data.append(0x2c) }
            data.append(part.dropFirst().dropLast())
            batch.removeAll(keepingCapacity: true)
        }
        for (key, value) in entries {
            batch[key] = value
            if batch.count == 4096 { try appendBatch() }
        }
        try appendBatch()
        data.append(0x7d)
        try file.save(data)
    }
}

/// Keeps per-file results so a refresh only re-reads logs that changed.
final class ScanStore {
    private var cache: [String: FileScan] = [:]
    private var progress: [String: ScanProgress] = [:]
    private var progressLoaded = false
    private let ledgerFile: HistoryFile
    private let quotaFile: HistoryFile
    /// One reader per OpenCode database (the default folder's, and any in folders the user added), kept between scans.
    nonisolated(unsafe) private var opencodeStores: [String: OpenCodeScanner] = [:]
    private let defaults: UserDefaults

    init(ledgerURL: URL = Ledger.url, quotaURL: URL = QuotaHistory.url, defaults: UserDefaults = .standard) {
        ledgerFile = HistoryFile(ledgerURL)
        quotaFile = HistoryFile(quotaURL)
        self.defaults = defaults
    }

    private lazy var ledger = Ledger.load(ledgerFile)
    private lazy var quotaHistory = QuotaHistory.load(quotaFile)
    private var ledgerNeedsSave = false
    private var quotaNeedsSave = false
    private var progressNeedsSave = false
    private var lastLedgerSave = Date.distantPast
    private var lastProgressSave = Date.distantPast
    private var savedRetained = 0
    /// The ledger is only needed again after a restart, and the logs still hold recent usage, so it is
    /// written at most this often, at once when usage whose log is gone joins it, and when the app quits.
    static let ledgerInterval: TimeInterval = 600
    /// Lost progress only means reading some logs again.
    static let progressInterval: TimeInterval = 1800

    /// Set when the app quits: a scan in progress stops reading logs.
    private let stopLock = NSLock()
    private var stopRequested = false
    var stopped: Bool {
        stopLock.lock(); defer { stopLock.unlock() }
        return stopRequested
    }
    func stop() {
        stopLock.lock(); stopRequested = true; stopLock.unlock()
    }

    func mergeOpenCode(_ databases: [URL], prices: [String: Price] = Pricing.load(), into merged: inout [String: UsageEntry], freshKeys: inout Set<String>) -> Int {
        // OpenCode's replies come from its SQLite database rather than a session log. They are added on
        // every scan: the ledger supplies older ones when the database no longer holds them.
        var opencode: [String: UsageEntry] = [:]
        var refound = 0
        var folded: Set<UInt64>?
        let detail = Date().addingTimeInterval(-Double(Ledger.keepDays) * 86_400)
        for url in databases {
            let store = opencodeStores[url.path] ?? OpenCodeScanner(databaseURL: url)
            opencodeStores[url.path] = store
            let rows = store.scan(prices: prices)
            if opencode.isEmpty { opencode = rows }
            else { opencode.merge(rows) { old, new in new.totalTokens >= old.totalTokens ? new : old } }
        }
        // A database that is gone keeps what it gave (the ledger has it too), so a removed folder loses nothing here.
        if !opencode.isEmpty {
            for (key, entry) in opencode {
                if merged[key] == nil, entry.date < detail {
                    if folded == nil { folded = Ledger.foldedKeys(merged) }
                    if folded?.contains(Ledger.foldHash(key)) == true {
                        refound += 1
                        continue
                    }
                }
                if let old = merged[key], old.totalTokens > entry.totalTokens || old == entry {
                    continue
                } else if let old = merged[key], old.totalTokens == entry.totalTokens,
                          entry.model == "unknown", old.model != "unknown",
                          !OpenCodeScanner.isStealthModel(old.model) {
                    continue
                }
                merged[key] = entry
            }
            freshKeys.formUnion(opencode.keys)
        }
        return refound
    }

    /// Bumped when a log's results or the saved history change; while neither does, the merged results
    /// of the last scan are reused.
    private var generation = 0
    private struct Inputs: Equatable {
        let generation: Int
        let hour: Int
        let calendar: Calendar
        let retention: Ledger.Retention
        let databases: [URL]
        let folders: [URL]
        let records: [ClaudeLimitRecord]
        let antigravity: AntigravityLimits?
        let prices: [String: Price]
        let excluded: Set<String>
    }
    private var lastScan: (inputs: Inputs, result: ScanResult, sole: String?)?

    private struct Merge {
        var entries: [String: UsageEntry]
        var limits: [String: LimitSnapshot]
        var quota: [QuotaSample.Key: QuotaSample]
        var freshKeys: Set<String>
        var signedInActivity: [Date]
        var refound = 0          // replies in daily totals whose log is back
    }

    /// What went wrong reading the history files this run, for diagnostics.
    var historyNotes: [String] { ledgerFile.notes + quotaFile.notes }

    // Run these operations on the same serial queue as scanAll, including pending in-memory rows.
    func saveBackup(to url: URL) throws {
        let backup = HistoryBackup(created: Date(), entries: ledger, samples: Array(quotaHistory.values),
                                   slots: .current(defaults))
        try backup.save(to: url)
    }

    func previewBackup(from url: URL) throws -> HistoryBackup.Preview {
        try HistoryBackup.read(from: url).merging(into: ledger, quota: quotaHistory,
                                                  localSlots: .current(defaults)).preview
    }

    func previewRemoteUsage(from url: URL) throws -> RemoteUsage.Review {
        try RemoteUsage.read(url).review(against: ledger)
    }

    func importRemoteUsage(_ preview: RemoteUsage.Review) throws -> Int {
        let reviewed = try preview.package.review(against: ledger)
        guard reviewed.entries == preview.entries else { throw HistoryBackup.Failure.changed }
        let backup = HistoryBackup(created: Date(), entries: reviewed.entries, samples: [],
                                   slots: .current(defaults))
        return try restoreBackup(backup).replies
    }

    func restoreBackup(_ backup: HistoryBackup) throws -> HistoryBackup.Preview {
        let slots = HistoryBackup.Slots.current(defaults)
        let merged = try backup.merging(into: ledger, quota: quotaHistory, localSlots: slots)
        let change = merged.preview
        guard change.replies > 0 || change.samples > 0 else { return change }

        // Both writes are atomic. Restore the previous quota file if the ledger cannot be saved.
        if change.samples > 0 { try QuotaHistory.save(merged.samples, to: quotaFile) }
        if change.replies > 0 {
            do {
                try Ledger.save(merged.entries, to: ledgerFile)
            } catch {
                if change.samples > 0 {
                    do { try QuotaHistory.save(quotaHistory, to: quotaFile) }
                    catch {
                        quotaHistory = merged.samples
                        generation += 1
                        throw HistoryBackup.Failure.partial
                    }
                }
                throw error
            }
            ledger = merged.entries
            ledgerNeedsSave = false
            lastLedgerSave = Date()
        }
        if change.samples > 0 {
            quotaHistory = merged.samples
            quotaNeedsSave = false
        }
        if merged.slots != slots {
            defaults.set(merged.slots.codex, forKey: CodexAccounts.slotsKey)
            defaults.set(merged.slots.claude, forKey: ClaudeAccounts.slotsKey)
        }
        generation += 1
        lastScan = nil
        return change
    }

    /// Forgets the saved history (the ledger and limit history). Usage in logs still on disk is read again
    /// at the next scan; usage from logs that are gone is lost. Call on the scan queue.
    func clearHistory(expected: HistoryCounts? = nil) throws {
        if let expected, historyCounts() != expected { throw HistoryBackup.Failure.changed }
        // Keep the in-memory history available for backup if removal fails.
        try ledgerFile.removeAll()
        try quotaFile.removeAll()
        ledger = [:]
        quotaHistory = [:]
        ledgerNeedsSave = false
        quotaNeedsSave = false
        invalidateHistoryCaches()
    }

    private func invalidateHistoryCaches() {
        opencodeStores.removeAll()
        cache = [:]
        progress = [:]
        progressLoaded = true
        progressNeedsSave = false
        lastScan = nil
        generation += 1
        savedRetained = 0
        if ledgerFile.url == Ledger.url { ScanCache.remove() }
    }

    struct HistoryCounts: Equatable {
        var replies = 0
        var samples = 0
    }

    private func belongs(_ sample: QuotaSample, to provider: Provider) -> Bool {
        switch provider {
        case .claude: ClaudeAccounts.isClaudeLimit(sample.plan)
        case .antigravity: AntigravityLimits.isLimit(sample.plan)
        case .codex: !ClaudeAccounts.isClaudeLimit(sample.plan) && !AntigravityLimits.isLimit(sample.plan)
        default: false
        }
    }

    func historyCounts() -> HistoryCounts {
        HistoryCounts(replies: ledger.values.reduce(0) { $0 + $1.replyCount }, samples: quotaHistory.count)
    }

    func historyCounts(for provider: Provider) -> HistoryCounts {
        HistoryCounts(replies: ledger.values.lazy.filter { $0.provider == provider }.reduce(0) { $0 + $1.replyCount },
                      samples: quotaHistory.values.count { belongs($0, to: provider) })
    }

    /// Snapshot both files before clearing. Logs still on disk are read again on the next scan.
    @discardableResult
    func clearHistory(of provider: Provider, safetyCopy: URL, expected: HistoryCounts? = nil) throws -> Int {
        let counts = historyCounts(for: provider)
        if let expected, counts != expected { throw HistoryBackup.Failure.changed }
        let mine = ledger.filter { $0.value.provider == provider }
        let samples = quotaHistory.filter { belongs($0.value, to: provider) }
        guard !mine.isEmpty || !samples.isEmpty else { return 0 }
        try HistoryBackup(created: Date(), entries: mine, samples: Array(samples.values), slots: .current(defaults)).save(to: safetyCopy)
        let keptLedger = ledger.filter { $0.value.provider != provider }
        let keptQuota = quotaHistory.filter { !belongs($0.value, to: provider) }
        if !samples.isEmpty { try QuotaHistory.save(keptQuota, to: quotaFile) }
        do {
            if !mine.isEmpty { try Ledger.save(keptLedger, to: ledgerFile) }
        } catch {
            if !samples.isEmpty {
                do { try QuotaHistory.save(quotaHistory, to: quotaFile) }
                catch {
                    quotaNeedsSave = true
                    throw HistoryBackup.Failure.rollback
                }
            }
            throw error
        }
        ledger = keptLedger
        quotaHistory = keptQuota
        if !mine.isEmpty { ledgerNeedsSave = false }
        if !samples.isEmpty { quotaNeedsSave = false }
        invalidateHistoryCaches()
        return counts.replies
    }

    /// Writes what is waiting to be saved (when the app quits). Call on the scan queue.
    func flush() {
        saveLedger(force: true)
        saveProgress(force: true)
    }

    private func saveLedger(force: Bool = false) {
        guard ledgerNeedsSave, force || Date().timeIntervalSince(lastLedgerSave) >= Self.ledgerInterval else { return }
        do {
            try Ledger.save(ledger, to: ledgerFile)
            ledgerNeedsSave = false
            lastLedgerSave = Date()
        } catch {
            NSLog("Could not save the ledger: %@", error.localizedDescription)
        }
    }

    private func saveProgress(force: Bool = false) {
        guard progressNeedsSave, force || Date().timeIntervalSince(lastProgressSave) >= Self.progressInterval else { return }
        ScanCache.save(progress)
        progressNeedsSave = false
        lastProgressSave = Date()
    }

    /// Automatic reviews and models whose name couldn't be read stay out of usage statistics. OpenCode's
    /// stealth models are the exception: their tokens are real, so they count under "unknown".
    static func isCounted(_ entry: UsageEntry) -> Bool {
        (entry.model != "unknown" || entry.provider == .opencode)
            && !(entry.provider == .codex && entry.model == "codex-auto-review")
    }

    func scanAll(prices: [String: Price] = Pricing.load(), excluding excluded: Set<String> = []) -> ScanResult {
        let started = Date()
        let historyStart = QuotaHistory.cutoff(started)
        var files = listLogFiles(in: CodexScanner.folders, includeCodexZstd: true).map { ($0, ScanState.codex(CodexScanState())) }
            + listLogFiles(in: ClaudeScanner.folders).map { ($0, ScanState.claude(ClaudeScanState())) }

            + listLogFiles(in: [WorkBuddyScanState.projects]).map { ($0, ScanState.workBuddy(WorkBuddyScanState())) }
            + AntigravityScanState.listFiles().map { ($0, ScanState.antigravity(AntigravityScanState())) }
            + CopilotScanState.listFiles().map { ($0, ScanState.copilot(CopilotScanState())) }
            + QwenScanState.listFiles().map { ($0, ScanState.qwen(QwenScanState())) }
            + QwenScanState.usageFiles().map { ($0, ScanState.qwen(QwenScanState())) }
            + KimiScanState.listFiles().map { ($0, ScanState.kimi(KimiScanState())) }

        files += DeepSeekScanState.listFiles().map { ($0, ScanState.deepSeek(DeepSeekScanState())) }
        files += GeminiScanState.listFiles().map { ($0, ScanState.gemini(GeminiScanState())) }
        if !progressLoaded {
            progress = ScanCache.load(paths: files.map { $0.0.url.path })
            progressLoaded = true
        }
        var seen = Set<String>()
        for (file, fresh) in files {
            let path = file.url.path
            seen.insert(path)
            if let c = cache[path], c.size == file.size, c.mtime == file.mtime { continue }
            if stopped { continue }
            let (kept, scan) = autoreleasepool {
                ScanProgress.scan(file, previous: progress[path], fresh: fresh, historyStart: historyStart)
            }
            if let kept {
                progress[path] = kept
                progressNeedsSave = true
                cache[path] = scan
                generation += 1
            } else if cache[path] == nil {
                // Couldn't be read: no results yet, and the size mismatch makes the next scan try again.
                // A file that was read before keeps its earlier results meanwhile.
                cache[path] = FileScan(size: -1, mtime: file.mtime, entries: [:], limits: [:])
                generation += 1
            }
        }
        if cache.keys.contains(where: { !seen.contains($0) }) {
            cache = cache.filter { seen.contains($0.key) }
            generation += 1
        }
        if progress.keys.contains(where: { !seen.contains($0) }) {
            progress = progress.filter { seen.contains($0.key) }
            progressNeedsSave = true
        }
        saveProgress()

        let databases = SourceFolders.openCodeDatabases()
        let records = ClaudeLimitRecord.load()
        let antigravityLimits = AntigravityLimits.load()
        let folders = ClaudeScanner.folders
        let inputs = Inputs(generation: generation, hour: Int(started.timeIntervalSince1970 / 3600),
                            calendar: AppCalendar.current, retention: .current, databases: databases,
                            folders: folders, records: records, antigravity: antigravityLimits,
                            prices: prices, excluded: excluded)
        // Always discover new logs and read companion snapshots. Only bypass the
        // full merge when all inputs are stable and no quota write needs retrying.
        if let lastScan, lastScan.inputs == inputs, !quotaNeedsSave,
           databases.allSatisfy({ opencodeStores[$0.path]?.isCurrent(prices: prices) == true }) {
            saveLedger(force: false)
            var result = lastScan.result
            result.scannedAt = Date()
            result.seconds = result.scannedAt.timeIntervalSince(started)
            return result
        }
        let paths = Set(databases.map(\.path))
        opencodeStores = opencodeStores.filter { paths.contains($0.key) }
        var m = mergeFiles(files.map { $0.0.url.path }, historyStart: historyStart)
        var merged = m.entries
        m.entries = [:]
        var limits = m.limits
        var quota = m.quota
        var freshKeys = m.freshKeys
        m.freshKeys = []
        let signedInActivity = m.signedInActivity
        let refound = m.refound + mergeOpenCode(databases, prices: prices, into: &merged, freshKeys: &freshKeys)
        let signedIn = cache.values.filter { !$0.claudeSignIns.isEmpty }
        let signIns = (files: signedIn.count, withAccount: signedIn.filter { $0.claudeSignIns.contains { $0.tag.contains(".") } }.count)

        // Turn session accounts into stable keys ("plus", "plus#2"), and match snapshots that
        // carry no account to one by their weekly reset time.
        let sole = CodexAccounts.resolve(entries: &merged, limits: &limits, quota: &quota)
        // Transcripts by file name (the session id): the enumerator resolves symlinks, while the mod writes
        // the path Claude Code reports, so full paths may not match.
        let transcripts = Dictionary(files.compactMap { file, state -> (String, FileScan)? in
            guard case .claude = state, let scan = cache[file.url.path] else { return nil }
            let path = file.url.path
            return scan.claudeSignIns.isEmpty && !path.contains("/projects/") ? nil : ((path as NSString).lastPathComponent, scan)
        }, uniquingKeysWith: { a, b in a.claudeSignIns.count >= b.claudeSignIns.count ? a : b })
        let scannedFolders = folders.flatMap { [$0.path, $0.resolvingSymlinksInPath().path] }
        let located = records.map { Self.locate($0, transcripts: transcripts, scannedFolders: scannedFolders) }
        let lookup = ClaudeAccounts.resolve(entries: &merged, extraTags: located.compactMap(\.tag))
        let (claudeAccounts, folderHints) = Self.claudeLimits(records: records, located: located, lookup: lookup)
        Ledger.compact(&merged, fresh: freshKeys, prices: { prices })

        let changed = merged != ledger
        if changed {
            ledger = merged
            ledgerNeedsSave = true
        }
        // Usage whose log just disappeared exists nowhere else: save it now.
        let retained = merged.keys.lazy.filter { !freshKeys.contains($0) }.count
        saveLedger(force: retained > savedRetained)
        if !ledgerNeedsSave { savedRetained = retained }

        for claude in claudeAccounts where claude.id != ClaudeAccounts.key {
            if let window = claude.snapshot.primary, let observedAt = window.observedAt, observedAt >= historyStart,
               let sample = QuotaSample(plan: claude.id, observedAt: observedAt, window: window) {
                QuotaSample.insert(sample, into: &quota)
            }
        }
        if let ag = antigravityLimits {
            for item in ag.snapshots {
                if let window = item.snapshot.primary, let observedAt = window.observedAt, observedAt >= historyStart,
                   let sample = QuotaSample(plan: item.snapshot.plan, observedAt: observedAt, window: window) {
                    QuotaSample.insert(sample, into: &quota)
                }
            }
        }
        if quota != quotaHistory || quotaNeedsSave {
            quotaHistory = quota
            do {
                try QuotaHistory.save(quota, to: quotaFile)
                quotaNeedsSave = false
            } catch {
                quotaNeedsSave = true
                NSLog("Could not save quota history: %@", error.localizedDescription)
            }
        }

        // Filter directly into the result instead of copying the ledger into
        // two temporary dictionaries. Quota-only updates reuse the usage revision.
        var counted: [UsageEntry] = []
        counted.reserveCapacity(merged.count)
        var retainedReplies = 0
        for (key, var entry) in merged where Self.isCounted(entry) {
            if !freshKeys.contains(key) { retainedReplies += entry.replyCount }
            if let sole, entry.provider == .codex, entry.account == "unknown" { entry.account = sole }
            counted.append(entry)
        }
        var shownQuota = quota
        if let sole {
            shownQuota = [:]
            for sample in quota.values {
                QuotaSample.insert(sample.plan == "unknown" ? sample.relabelled(sole) : sample, into: &shownQuota)
            }
        }
        var result = ScanResult(entries: counted,
                          limits: limits.values.sorted { $0.plan < $1.plan },
                          quotaSamples: Array(shownQuota.values),
                          retainedOnly: max(0, retainedReplies - refound),
                          claudeLimits: claudeAccounts,
                          antigravityLimits: antigravityLimits,
                          claudeFolderHints: folderHints,
                          claudeSignIns: signIns,
                          claudeSignedInActivity: signedInActivity,
                          historyNotes: historyNotes,
                          scannedAt: Date(), fileCount: files.count,
                          seconds: Date().timeIntervalSince(started))
        counted = []
        result.excludeFromStats(excluded)
        if !changed, let lastScan, lastScan.sole == sole, lastScan.inputs.excluded == excluded {
            result.usageRevision = lastScan.result.usageRevision
        }
        lastScan = (inputs, result, sole)
        return result
    }

    /// The saved history with every log's results merged in. Resumed or forked sessions repeat earlier
    /// responses; the dedupe keys collapse them.
    private func mergeFiles(_ paths: [String], historyStart: Date) -> Merge {
        var quota = quotaHistory.filter { $0.value.observedAt >= historyStart }
        // Replies older than Ledger.keepDays are compacted after the merge (see Ledger.compact).
        var merged = ledger
        var limits: [String: LimitSnapshot] = [:]
        var freshKeys = Set<String>()
        var signedInActivity: [Date] = []
        let detail = Date().addingTimeInterval(-Double(Ledger.keepDays) * 86_400)
        var folded: Set<UInt64>?
        var refound = 0
        for path in paths {
            guard let result = cache[path] else { continue }
            for (k, value) in result.entries where value.totalTokens > 0 {
                var e = value
                // Older scan caches may predate the credit bound.
                e.credits = e.credits.flatMap(WorkBuddyScanState.validCredits)
                freshKeys.insert(k)
                // Already in a daily total: its log was out of reach when it was folded, and is back.
                if merged[k] == nil, e.date < detail {
                    if folded == nil { folded = Ledger.foldedKeys(ledger) }
                    if folded?.contains(Ledger.foldHash(k)) == true { refound += 1; continue }
                }
                if let old = merged[k], e.provider == .workBuddy {
                    // Keep the highest recorded charge when another copy of the response omits or zeroes it.
                    var entry = e.totalTokens >= old.totalTokens ? e : old
                    entry.credits = WorkBuddyScanState.mergeCredits(old.credits, e.credits)
                    merged[k] = entry
                    continue
                }
                if let old = merged[k], e.provider == .codex {
                    let account = CodexAccounts.better(old.account, e.account)
                    if old.totalTokens >= e.totalTokens {
                        if old.account != account { merged[k]?.account = account }
                        continue
                    }
                    e.account = account
                }
                if let old = merged[k], old.totalTokens >= e.totalTokens {
                    if old.totalTokens == e.totalTokens {
                        if old.account != e.account {
                            if e.provider == .claude {
                                // Keep the surest account any copy of this response names.
                                merged[k]?.account = ClaudeAccounts.better(old.account, e.account)
                            }
                        }
                        if e.provider == .antigravity, old.model == "unknown", e.model != "unknown" {
                            merged[k]?.model = e.model
                        }
                        // The ledger may already contain the alias from an earlier scan of this turn.
                        if e.provider == .kimi, result.confirmedKimiModels.contains(k) {
                            // A formerly collapsed pair can have different cache splits.
                            merged[k] = e
                        }
                    }
                    continue
                }
                if e.provider == .claude, let old = merged[k] { e.account = ClaudeAccounts.better(e.account, old.account) }
                merged[k] = e
            }
            if !result.claudeSignIns.isEmpty {
                signedInActivity += result.entries.values.filter { $0.totalTokens > 0 && $0.model != "unknown" }.map(\.date)
            }
            for sample in result.quotaSamples.values where sample.observedAt >= historyStart {
                QuotaSample.insert(sample, into: &quota)
            }
            for (plan, s) in result.limits {
                if let old = limits[plan], old.observedAt >= s.observedAt { continue }
                limits[plan] = s
            }
        }
        Self.dropPathKeyedCopies(&merged)
        return Merge(entries: merged, limits: limits, quota: quota, freshKeys: freshKeys, signedInActivity: signedInActivity,
                     refound: refound)
    }

    /// Older versions keyed Codex responses without a response id by file path, so a log that was moved
    /// or archived counted twice. Drops path-keyed entries that another entry already covers (same time and
    /// token counts); those whose log is gone and that nothing else covers stay.
    static func dropPathKeyedCopies(_ entries: inout [String: UsageEntry]) {
        func isPathKeyed(_ key: String) -> Bool { key.hasPrefix("codex-tc:/") || key.hasPrefix("codex:/") }
        struct Signature: Hashable { let date: Date; let input: Int; let cacheRead: Int; let output: Int }
        func signature(_ e: UsageEntry) -> Signature { Signature(date: e.date, input: e.input, cacheRead: e.cacheRead, output: e.output) }
        let legacy = entries.keys.filter(isPathKeyed)
        if !legacy.isEmpty {
            var covered = Set(entries.filter { $0.value.provider == .codex && !isPathKeyed($0.key) }.values.map(signature))
            for key in legacy.sorted() {
                guard let e = entries[key] else { continue }
                if covered.contains(signature(e)) { entries[key] = nil } else { covered.insert(signature(e)) }
            }
        }
        dropImportedCopies(&entries)
    }

    /// Requests imported from CodexBar's cache without a response id (scripts/import-codexbar-history.py) are keyed
    /// by CodexBar's row, so they never match this app's own copy of the same request. Drops those that another
    /// Codex entry already covers: the same token counts within two seconds (CodexBar's times are rounded).
    static func dropImportedCopies(_ entries: inout [String: UsageEntry]) {
        let imported = entries.keys.filter { $0.hasPrefix("codexbar:") }
        guard !imported.isEmpty else { return }
        struct Tokens: Hashable { let input: Int; let cacheRead: Int; let output: Int }
        var times: [Tokens: [Date]] = [:]
        for (key, e) in entries where e.provider == .codex && !key.hasPrefix("codexbar:") {
            times[Tokens(input: e.input, cacheRead: e.cacheRead, output: e.output), default: []].append(e.date)
        }
        // In a stable order, so the same copy is kept each time; a kept one covers later imported copies too
        // (CodexBar can hold a request twice, under a moved log's old and new names).
        for key in imported.sorted() {
            guard let e = entries[key] else { continue }
            let tokens = Tokens(input: e.input, cacheRead: e.cacheRead, output: e.output)
            if (times[tokens] ?? []).contains(where: { abs($0.timeIntervalSince(e.date)) <= 2 }) {
                entries[key] = nil
            } else {
                times[tokens, default: []].append(e.date)
            }
        }
    }

    /// Where a limits record's session lies: the account its transcript signed in with at the time, or the
    /// Claude folder holding a transcript this app can't read.
    static func locate(_ record: ClaudeLimitRecord, transcripts: [String: FileScan],
                       scannedFolders: [String]) -> (tag: String?, unreadFolder: String?) {
        guard let transcript = record.transcript, !transcript.isEmpty else { return (nil, nil) }
        let path = (transcript as NSString).standardizingPath
        if let scan = transcripts[(path as NSString).lastPathComponent] {
            let at = record.lastObserved ?? record.checkedAt ?? .distantFuture
            let signIn = scan.claudeSignIns.last { ($0.at ?? .distantPast) <= at } ?? scan.claudeSignIns.first
            return (signIn?.tag, nil)
        }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let scanned = scannedFolders.map { ($0 as NSString).standardizingPath }
        if scanned.contains(where: { path.hasPrefix($0 + "/") || resolved.hasPrefix($0 + "/") }) { return (nil, nil) }   // gone, or not written yet
        return (nil, ClaudeFolders.root(ofTranscript: path))
    }

    /// Groups the records by account. A record whose account can't be told joins the only account there is,
    /// unless its transcript lies in a folder not added yet: that may well be another account.
    static func claudeLimits(records: [ClaudeLimitRecord], located: [(tag: String?, unreadFolder: String?)],
                             lookup: (String) -> String?) -> ([ClaudeLimits], [String]) {
        let slots = (UserDefaults.standard.stringArray(forKey: ClaudeAccounts.slotsKey) ?? []).count
        var groups: [String: [ClaudeLimitRecord]] = [:]
        var hints = Set<String>()
        for (record, place) in zip(records, located) {
            var account = place.tag.flatMap(lookup) ?? ClaudeAccounts.key
            if let folder = place.unreadFolder, !record.windows.isEmpty { hints.insert(folder) }
            if account == ClaudeAccounts.key, place.unreadFolder == nil, slots == 1 { account = ClaudeAccounts.key + "#1" }
            groups[account, default: []].append(record)
        }
        var accounts = groups.compactMap { account, records in
            ClaudeLimits(account: account, id: ClaudeAccounts.limitID(account), records: records)
        }.sorted { ClaudeAccounts.order($0.account, $1.account) }
        // Numbers that can't be told apart may stand for the only account, never for Account 1 among several.
        if accounts.count == 1, accounts[0].account == ClaudeAccounts.key, slots <= 1 { accounts[0].id = "claude" }
        ClaudeAccounts.remember(plans: Dictionary(accounts.compactMap { a in a.plan.map { (a.account, $0) } },
                                                  uniquingKeysWith: { $1 }))
        return (accounts, hints.sorted())
    }
}
