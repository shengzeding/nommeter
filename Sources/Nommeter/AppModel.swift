import AppKit
import SwiftUI

final class AppModel: ObservableObject {
    @Published private(set) var result: ScanResult? {
        didSet {
            let day = AppCalendar.current.startOfDay(for: result?.scannedAt ?? Date())
            if result?.usageRevision != oldValue?.usageRevision || costMemo.day != day {
                costMemo = CostMemo()
                costMemo.day = day
            } else if result?.quotaSamples != oldValue?.quotaSamples {
                costMemo.quotaBurn.removeAll()
            }
        }
    }
    @Published private(set) var scanning = false
    @Published var costRange: CostRange = .today
    let usageWindowChoices = UsageWindowChoices()
    @Published private(set) var claudeCollectionMode = ClaudeCollectionMode.load()
    @Published var menuBarPlan: String {
        didSet {
            UserDefaults.standard.set(menuBarPlan, forKey: "menuBarPlan")
            queue.async { [menuBarPlan] in WidgetPublishing.updateBiscuitPlan(menuBarPlan) }
        }
    }
    // Every refresh reloads the table; only a real change drops the sums (an Advanced build walks all responses).
    private(set) var priceInfo = Pricing.loadDetailed() { didSet { if oldValue.table != priceInfo.table { costMemo = CostMemo() } } }

    /// Whether OpenCode codenames appear in model breakdowns. Their tokens count either way; they are never
    /// priced. Changing this only changes the breakdown, so drop the memo instead of rescanning.
    @Published var showStealthModelNames = UserDefaults.standard.bool(forKey: ModelBreakdown.showsStealthNamesKey) {
        didSet {
            guard oldValue != showStealthModelNames else { return }
            UserDefaults.standard.set(showStealthModelNames, forKey: ModelBreakdown.showsStealthNamesKey)
            costMemo = CostMemo()
        }
    }

    /// Sums over every response, kept until the next scan or price change: the panel redraws often
    /// (every animation frame of a meter), and each sum walks all responses.
    private final class CostMemo {
        var day: Date?
        var providers: Set<Provider>?
        var summaries: [String: CostSummary] = [:]
        var charts: [String: [PeriodCost]] = [:]
        var earliest: Date??
        var dashboard: DashboardPeriod?
        var advanced: [String: AdvancedStats] = [:]
        var quotaBurn: [String: QuotaBurn] = [:]
        var accounts: (codex: [String], claude: [String])?
    }
    private var costMemo = CostMemo()
    var prices: [String: Price] { priceInfo.table }

    private static let bakeStartKey = "focusBake.start"
    private static let receiptKey = "focusBake.receipt"
    private static let activeMinutesKey = "focusBake.activeMinutes"
    @Published private(set) var bake = (UserDefaults.standard.object(forKey: AppModel.bakeStartKey) as? Date).map {
        FocusBake(start: $0, minutes: UserDefaults.standard.integer(forKey: AppModel.activeMinutesKey))
    }
    @Published private(set) var finishedBake: Date?
    @Published var bakeMinutes = FocusBake.preferredMinutes {
        didSet {
            UserDefaults.standard.set(bakeMinutes, forKey: FocusBake.minutesKey)
            queue.async { [bake] in WidgetPublishing.updateBake(bake) }
        }
    }
    @Published private(set) var bakeReceipt = UserDefaults.standard.data(forKey: AppModel.receiptKey)
        .flatMap { try? JSONDecoder().decode(BakeReceipt.self, from: $0) }
    private var bakeAlarm: Timer?

    @MainActor func startBake() {
        let now = Date()
        guard bake.map({ $0.end <= now }) ?? true else { return }
        let next = FocusBake(start: now, minutes: bakeMinutes)
        UserDefaults.standard.set(next.minutes, forKey: Self.activeMinutesKey)
        UserDefaults.standard.removeObject(forKey: Self.receiptKey)
        finishedBake = nil
        UserDefaults.standard.set(now, forKey: Self.bakeStartKey)
        bake = next
        Notifier.shared.syncOven()
        bakeReceipt = nil
        scheduleBakeAlarm()
        queue.async { WidgetPublishing.updateBake(next) }
    }

    @MainActor func cancelBake() {
        guard let bake, bake.end > Date() else { return }
        bakeAlarm?.invalidate()
        bakeAlarm = nil
        UserDefaults.standard.removeObject(forKey: Self.bakeStartKey)
        UserDefaults.standard.removeObject(forKey: Self.receiptKey)
        UserDefaults.standard.removeObject(forKey: Self.activeMinutesKey)
        self.bake = nil
        Notifier.shared.syncOven()
        bakeReceipt = nil
        queue.async { WidgetPublishing.updateBake(nil) }
    }

    /// A run-loop timer counts elapsed time from when it was set, while a bake ends at a clock time: after the
    /// Mac sleeps or its clock is changed the two disagree. So the timer only prompts a check against the clock,
    /// and waking up or a clock change prompts the same check.
    private func scheduleBakeAlarm() {
        bakeAlarm?.invalidate()
        bakeAlarm = nil
        guard let bake, bake.end > Date() else { return }
        let alarm = Timer(fire: bake.end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkBakeClock() }
        }
        RunLoop.main.add(alarm, forMode: .common)
        bakeAlarm = alarm
    }

    /// Rings for a bake whose end has passed and that hasn't rung yet (the alarm is still set), or moves the
    /// alarm to the bake's end. A bake that ended while the app wasn't running stays quiet.
    @MainActor private func checkBakeClock() {
        guard let bake, bakeAlarm != nil else { return }
        guard bake.end.timeIntervalSinceNow <= 0.5 else { scheduleBakeAlarm(); return }
        bakeAlarm?.invalidate()
        bakeAlarm = nil
        finishedBake = bake.start
        if bake.end.timeIntervalSinceNow > -60 && OvenAlerts.soundEnabled {
            OvenAlerts.ring()
        }
        refresh()
    }

    private var clockObservers: [(NotificationCenter, NSObjectProtocol)] = []

    private func watchClock() {
        let check: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkBakeClock()
                Notifier.shared.syncOven()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        clockObservers = [
            (workspace, workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: check)),
            (NotificationCenter.default, NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil,
                                                                                 queue: .main, using: check)),
        ]
    }

    private let store = ScanStore()
    private let queue = DispatchQueue(label: "log-scan", qos: .utility)
    private var timer: Timer?
    private var refreshPending = false
    private var calendarPending = false

    init() {
        menuBarPlan = UserDefaults.standard.string(forKey: "menuBarPlan") ?? ""
        refresh()
        scheduleRefresh()
        scheduleBakeAlarm()
        watchClock()
    }

    /// How often the logs are re-read, in minutes (Settings → General).
    static let refreshKey = "refreshMinutes"
    static let refreshChoices = [1, 2, 5, 10, 15]
    static var refreshMinutes: Int {
        let m = UserDefaults.standard.integer(forKey: refreshKey)
        return refreshChoices.contains(m) ? m : 2
    }

    func setRefreshMinutes(_ minutes: Int) {
        UserDefaults.standard.set(minutes, forKey: Self.refreshKey)
        scheduleRefresh()
        objectWillChange.send()
    }

    private func scheduleRefresh() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(Self.refreshMinutes * 60), repeats: true) { [weak self] _ in
            self?.refresh()
        }
        // Lets macOS batch the wakeup with others.
        timer?.tolerance = TimeInterval(Self.refreshMinutes * 60) * 0.15
    }

    /// A new week start or time zone: redraw everything and hand the widgets the new calendar.
    func calendarChanged() {
        costMemo = CostMemo()
        usageWindowChoices.resetDates()
        objectWillChange.send()
        // The time zone is changed between scans, so no scan reads the environment while it changes;
        // waiting for a running scan here would freeze the window. Scan again with the new calendar.
        // A backup save, preview or restore also holds the queue.
        if scanning || historyBusy {
            calendarPending = true
            refreshPending = true
        } else {
            applyTimeZone()
            refresh()
        }
    }

    private func applyTimeZone() {
        queue.sync { AppCalendar.applyTimeZone() }   // the queue is idle or nearly so here
        usageWindowChoices.resetDates()
        objectWillChange.send()
    }

    /// Saves what the scanner holds back between saves. Called when the app quits.
    func flush() {
        store.stop()        // a scan in progress stops reading logs, so quitting doesn't wait for it
        queue.sync { store.flush() }
    }

    @Published private(set) var historyBusy = false

    @MainActor func historyTask<T>(_ action: @escaping (ScanStore) throws -> T) async throws -> T {
        guard !historyBusy else { throw CocoaError(.fileLocking) }
        historyBusy = true
        defer {
            historyBusy = false
            if calendarPending && !scanning {
                calendarPending = false
                refreshPending = false
                applyTimeZone()
                refresh()
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async(execute: DispatchWorkItem { [store] in
                continuation.resume(with: Result { try action(store) })
            })
        }
    }

    // MARK: Accounts left out of the menu panel

    static let panelHiddenKey = "panelHiddenAccounts"
    var panelHidden: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.panelHiddenKey) ?? []) }
    var panelCodexLimits: [LimitSnapshot] { codexLimits.filter { $0.plan != "unknown" && !panelHidden.contains($0.plan) } }
    var panelClaudeAccounts: [ClaudeLimits] { claudeAccounts.filter { !panelHidden.contains($0.id) } }
    var panelAntigravityGroups: [AntigravityLimits.Group] { antigravityLimits?.panelGroups() ?? [] }

    var hasHiddenPanelAccount: Bool {
        if !panelHidden.isEmpty { return true }
        if let limits = antigravityLimits, panelAntigravityGroups.count < limits.groups.count { return true }
        return false
    }

    func isAntigravityPanelGroupShown(_ groupID: String) -> Bool {
        AntigravityLimits.panelGroups().contains(groupID)
    }

    func setAntigravityPanelGroup(_ groupID: String, shown: Bool) {
        AntigravityLimits.setPanelGroup(groupID, shown: shown)
        objectWillChange.send()
    }

    func setPanelAccount(_ id: String, shown: Bool) {
        var hidden = panelHidden
        if shown { hidden.remove(id) } else { hidden.insert(id) }
        UserDefaults.standard.set(hidden.sorted(), forKey: Self.panelHiddenKey)
        objectWillChange.send()
    }

    // MARK: Sources left out of the statistics

    static let statsExcludedKey = "statsExcludedSources"
    var statsExcluded: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.statsExcludedKey) ?? []) }

    /// Counting is the deeper switch: a source that isn't counted is dropped from every total, chart and report
    /// after the next scan. Its saved history stays on disk, so switching it back on brings it back.
    func setCounted(_ provider: Provider, _ counted: Bool) {
        var excluded = statsExcluded
        if counted { excluded.remove(provider.rawValue) } else { excluded.insert(provider.rawValue) }
        UserDefaults.standard.set(excluded.sorted(), forKey: Self.statsExcludedKey)
        objectWillChange.send()
        refresh()
    }

    /// Scans the logs; asked during a scan, scans again once it ends.
    func refresh() {
        guard !scanning else {
            refreshPending = true
            return
        }
        scanning = true
        priceInfo = Pricing.loadDetailed()
        // The mod's setting file is shared with any other installed Nommeter build, so re-read it.
        claudeCollectionMode = ClaudeCollectionMode.load()
        let settledBake = bake.flatMap { $0.end <= Date() ? $0 : nil }
        let activeBake = bake
        let table = prices
        let excluded = statsExcluded
        queue.async { [store] in
            let r = store.scanAll(prices: table, excluding: excluded)
            if store.stopped { return }     // quitting: the scan may have skipped logs
            WidgetPublishing.publish(r, bake: activeBake)
            let receipt = settledBake.map { BakeReceipt(bake: $0, entries: r.entries, prices: table) }
            let covered = settledBake.map { bake in r.entries.contains { !$0.isDailyTotal && $0.date <= bake.start } } ?? false
            DispatchQueue.main.async {
                if let receipt, receipt.bake == self.bake, receipt.replaces(self.bakeReceipt, historyCoversBake: covered) {
                    self.bakeReceipt = receipt
                    if let data = try? JSONEncoder().encode(receipt) {
                        UserDefaults.standard.set(data, forKey: Self.receiptKey)
                    }
                }
                self.result = r
                self.scanning = false
                Notifier.shared.evaluate()
                if self.calendarPending {
                    self.calendarPending = false
                    self.applyTimeZone()
                }
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                }
            }
        }
    }

    /// Accounts that can appear in the quota widget: Codex accounts with limits, then Claude.
    var widgetAccounts: [(id: String, name: String)] {
        codexLimits.filter { $0.plan != "unknown" }.map { ($0.plan, AccountNames.labelled($0.plan)) }
            + claudeAccounts.map { ($0.id, claudeName($0)) }
            + (antigravityLimits?.snapshots.map { ($0.snapshot.plan, $0.name) } ?? [])
    }

    func setWidgetAccount(_ id: String, shown: Bool) {
        var hidden = Set(UserDefaults.standard.stringArray(forKey: WidgetPublishing.hiddenKey) ?? [])
        if shown { hidden.remove(id) } else { hidden.insert(id) }
        UserDefaults.standard.set(hidden.sorted(), forKey: WidgetPublishing.hiddenKey)
        objectWillChange.send()
        if let result { queue.async { [bake] in WidgetPublishing.publish(result, bake: bake) } }
    }

    func renameAccount(_ plan: String, to name: String) {
        AccountNames.rename(plan, to: name)
        objectWillChange.send()
        if let result { queue.async { [bake] in WidgetPublishing.publish(result, bake: bake) } }
    }

    /// Claude accounts, for naming them in Settings once there is more than one.
    var knownClaudeAccounts: [String] {
        guard ClaudeAccounts.hasSeveral else { return [] }
        let accounts = Set(result?.entries.filter { $0.provider == .claude }.map(\.account) ?? [])
        return accounts.subtracting([ClaudeAccounts.key]).sorted(by: ClaudeAccounts.order)
    }

    /// Codex plans seen in quota events or usage, for naming them in Settings.
    var knownCodexPlans: [String] {
        let plans = Set((result?.limits.map(\.plan) ?? []) + (result?.entries.filter { $0.provider == .codex }.map(\.account) ?? []))
        return AccountNames.sorted(Array(plans.subtracting(["unknown", ""]))) { $0 }
    }

    @MainActor func refreshWidgetLanguage() {
        Notifier.shared.syncOven()
        // Republish names as well as the locale. A queued scan also keeps the snapshot current.
        refresh()
    }

    func setClaudeCollectionMode(_ mode: ClaudeCollectionMode) throws {
        try mode.save()
        claudeCollectionMode = mode
        refresh()
    }

    var codexLimits: [LimitSnapshot] {
        AccountNames.sorted(result?.limits ?? []) { $0.plan }
    }

    /// Claude limits, one set per account; a single set when only one account is known.
    var claudeAccounts: [ClaudeLimits] { result?.claudeLimits ?? [] }

    /// Claude folders holding sessions whose transcripts this app can't read yet.
    var claudeFolderHints: [String] { result?.claudeFolderHints ?? [] }

    /// "Claude", "Claude · Team" once the mod reports the plan, or "Claude · Account 2" / "Claude · Max 5x" once there are several.
    func claudeName(_ limits: ClaudeLimits, language: AppLanguage = .current) -> String {
        if claudeAccounts.count > 1 { return "Claude · " + AccountNames.claude(limits.account, language: language) }
        if let name = AccountNames.custom[limits.account]?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return "Claude · " + name }
        return ClaudeAccounts.planName(limits.plan).map { "Claude · " + $0 } ?? "Claude"
    }

    /// Every Claude account that can be named: those with limits, and those only seen in the logs.
    var namableClaudeAccounts: [String] {
        var keys = claudeAccounts.map(\.account).filter { $0 != ClaudeAccounts.key }
        for key in knownClaudeAccounts where !keys.contains(key) { keys.append(key) }
        return keys.sorted(by: ClaudeAccounts.order)
    }

    /// The last Claude Code reply on that account, when its limits haven't been confirmed since well before it.
    func claudeStale(_ limits: ClaudeLimits) -> Date? {
        result?.claudeStale(limits)
    }

    var antigravityLimits: AntigravityLimits? { result?.antigravityLimits }

    /// When the menu or Dashboard opens: ask the optional agy companion for new Antigravity limits if the
    /// shown ones are old, then read again once it has had time to answer.
    func requestAntigravityRefresh() {
        // Before the first scan the shown numbers aren't known yet; the next open decides.
        guard result != nil, AntigravityLimits.requestRefreshIfNeeded(current: antigravityLimits) else { return }
        for delay in [8.0, 25.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
    }

    /// The "Refresh now" button: asks the helper whatever the age of the numbers, then reads again once it has answered.
    @discardableResult
    func refreshAntigravityNow() -> AntigravityLimits.RefreshOutcome {
        let outcome = AntigravityLimits.requestRefresh(current: nil)
        guard outcome == .requested else { return outcome }
        for delay in [4.0, 12.0, 28.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
        return outcome
    }

    func antigravityStale(_ limits: AntigravityLimits) -> Date? {
        result?.antigravityStale(limits)
    }

    /// When the current silence began, while the Antigravity numbers look stale.
    func antigravitySilenceStart(_ limits: AntigravityLimits) -> Date? {
        guard let result, result.antigravityStale(limits) != nil else { return nil }
        return limits.unansweredSince(activity: result.antigravityActivity)
    }

    /// When the current silence began, while a set of Claude limits looks stale.
    func claudeSilenceStart(_ limits: ClaudeLimits) -> Date? {
        guard let result, result.claudeStale(limits) != nil else { return nil }
        return limits.unansweredSince(claudeActivity: result.claudeActivity(for: limits))
    }

    var menuBarSnapshot: LimitSnapshot? {
        let all = codexLimits + claudeAccounts.map(\.snapshot) + (antigravityLimits?.snapshots.map(\.snapshot) ?? [])
        return WidgetSnapshot.preferred(all, plan: menuBarPlan, id: \.plan)
    }

    var menuBarImage: NSImage { menuBarImage(style: .classic) }

    private var lastGlyph: (style: QuotaDesign, session: Double?, weekly: Double?, image: NSImage)?

    func menuBarImage(style: QuotaDesign) -> NSImage {
        let s = menuBarSnapshot
        let remaining = { (w: LimitWindow?) -> Double? in w.map { 1 - min(max($0.effectiveUsed(), 0), 100) / 100 } }
        let session = remaining(s?.primary), weekly = remaining(s?.secondary)
        if let lastGlyph, lastGlyph.style == style, lastGlyph.session == session, lastGlyph.weekly == weekly {
            return lastGlyph.image
        }
        let image = MenuBarGlyph.make(style, session: session, weekly: weekly)
        lastGlyph = (style, session, weekly, image)
        return image
    }

    func summary(_ range: CostRange) -> CostSummary {
        let since = CostMath.startDate(for: range)
        let key = "\(range.rawValue)|\(since.timeIntervalSince1970)|\(AppCalendar.current.timeZone.identifier)"
        if let memo = costMemo.summaries[key] { return memo }
        let s = CostMath.summarize(result?.entries ?? [], since: since, prices: prices)
        costMemo.summaries[key] = s
        return s
    }

    /// Yesterday's totals and chart (the Biscuit Shop receipt), kept like the others until the hour turns.
    func yesterday() -> (summary: CostSummary, chart: [PeriodCost]) {
        let now = Date()
        let cal = AppCalendar.current
        let today = cal.startOfDay(for: now)
        let hour = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let key = "yesterday|\(today.timeIntervalSince1970)|\(hour.timeIntervalSince1970)|\(cal.timeZone.identifier)"
        let date = cal.date(byAdding: .day, value: -1, to: now) ?? now
        let summary = costMemo.summaries[key] ?? CostMath.summarize(result?.entries ?? [], since: cal.startOfDay(for: date),
                                                                    before: today, prices: prices)
        let chart = costMemo.charts[key] ?? CostMath.chart(result?.entries ?? [], range: .today, prices: prices, now: date)
        costMemo.summaries[key] = summary
        costMemo.charts[key] = chart
        return (summary, chart)
    }

    /// Models with no price, most tokens first, over everything counted.
    var unpricedModels: [(model: String, tokens: Int)] {
        summary(.all).missingPrices
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { ($0.key, $0.value) }
    }

    func reloadPrices() {
        objectWillChange.send()
        priceInfo = Pricing.loadDetailed()
        refresh()
    }

    /// Opens the user's price file, creating it with one example entry first.
    func editPrices() {
        let url = Pricing.overridesURL
        if !FileManager.default.fileExists(atPath: url.path) {
            let example = """
            {
              "models": {
                "\(Pricing.exampleName)": { "input": 1.0, "cacheRead": 0.1, "cacheWrite5m": 1.25, "cacheWrite1h": 2.0, "output": 5.0 }
              }
            }

            """
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(example.utf8).write(to: url, options: .withoutOverwriting)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Oldest response counted (shown with the "All" range).
    var earliestDate: Date? {
        if let memo = costMemo.earliest { return memo }
        let first = result?.entries.lazy.map(\.date).min()
        costMemo.earliest = .some(first)
        return first
    }

    /// The Advanced stats page for a scope and range. The range ends at the start of today, so the memo
    /// rolls over at midnight; it is also cleared on a new scan, a price change and a calendar change.
    func advancedStats(scope: UsageScope, range: CostRange) -> AdvancedStats {
        let cal = AppCalendar.current
        let now = Date()
        let key = "\(scope)|\(range.rawValue)|\(cal.startOfDay(for: now).timeIntervalSince1970)|\(cal.timeZone.identifier)|\(cal.firstWeekday)"
        if let memo = costMemo.advanced[key] { return memo }
        let stats = AdvancedStats.make(entries: result?.entries ?? [], scope: scope, range: range, prices: prices,
                                       now: now, calendar: cal)
        costMemo.advanced[key] = stats
        return stats
    }

    /// The quota cycles the Advanced stats page summarizes: those resetting in the range (for All, the whole
    /// 90-day quota history) up to 5 hours into today.
    func quotaWindow(_ range: CostRange) -> (start: Date, end: Date) {
        let cal = AppCalendar.current
        let end = cal.startOfDay(for: Date())
        let start = range.days.flatMap { cal.date(byAdding: .day, value: -$0, to: end).map(cal.startOfDay) } ?? .distantPast
        return (start, end)
    }

    func quotaBurn(scope: UsageScope, range: CostRange) -> QuotaBurn {
        let cal = AppCalendar.current
        let window = quotaWindow(range)
        let key = "\(scope)|\(range.rawValue)|\(window.end.timeIntervalSince1970)|\(cal.timeZone.identifier)"
        if let memo = costMemo.quotaBurn[key] { return memo }
        let burn = QuotaBurn.make(samples: result?.quotaSamples ?? [], scope: scope, start: window.start, end: window.end)
        costMemo.quotaBurn[key] = burn
        return burn
    }

    /// A single window of filtered entries. Selecting another bar only changes the day detail.
    func dashboard(ending end: Date, scope: UsageScope) -> DashboardPeriod {
        if let period = costMemo.dashboard, period.end == end, period.scope == scope { return period }
        let period = DashboardPeriod(entries: result?.entries ?? [], prices: prices, end: end, scope: scope)
        costMemo.dashboard = period
        return period
    }

    /// Codex plans and Claude accounts with recorded usage, for the usage window's scope pickers.
    private var usageProviders: Set<Provider> {
        if let cached = costMemo.providers { return cached }
        let providers = Set((result?.entries ?? []).lazy.map(\.provider))
        costMemo.providers = providers
        return providers
    }

    var hasWorkBuddyUsage: Bool { usageProviders.contains(.workBuddy) }
    var hasAntigravityUsage: Bool { usageProviders.contains(.antigravity) }
    var hasOpenCodeUsage: Bool { usageProviders.contains(.opencode) }
    var hasCopilotUsage: Bool { usageProviders.contains(.copilot) }
    var hasQwenUsage: Bool { usageProviders.contains(.qwen) }
    var hasKimiUsage: Bool { usageProviders.contains(.kimi) }
    var hasDeepSeekUsage: Bool { usageProviders.contains(.deepSeek) }
    var hasGeminiUsage: Bool { usageProviders.contains(.gemini) }
    var hasClineUsage: Bool { usageProviders.contains(.cline) }

    func scopeAccounts() -> (codex: [String], claude: [String]) {
        if let memo = costMemo.accounts { return memo }
        var codex = Set<String>()
        var claude = Set<String>()
        for entry in result?.entries ?? [] {
            switch entry.provider {
            case .codex: codex.insert(entry.account)
            case .claude: claude.insert(entry.account)
            case .workBuddy, .antigravity, .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: break
            }
        }
        let accounts = (codex.sorted(), claude.sorted(by: ClaudeAccounts.order))
        costMemo.accounts = accounts
        return accounts
    }

    func chart(_ range: CostRange) -> [PeriodCost] {
        let now = Date()
        // The chart's last bar runs to now, so it is redone each local day and hour as well.
        let cal = AppCalendar.current
        let hour = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let key = "\(range.rawValue)|\(cal.startOfDay(for: now).timeIntervalSince1970)|\(hour.timeIntervalSince1970)|\(cal.timeZone.identifier)"
        if let memo = costMemo.charts[key] { return memo }
        let c = CostMath.chart(result?.entries ?? [], range: range, prices: prices, now: now)
        costMemo.charts[key] = c
        return c
    }
}

enum MeterIcon {
    /// Two bars like a battery meter: session on top, weekly below. Filled part = remaining.
    static func make(session: Double?, weekly: Double?) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            func bar(y: CGFloat, h: CGFloat, remaining: Double?) {
                let track = NSRect(x: 1, y: y, width: 18, height: h)
                NSColor.black.withAlphaComponent(0.3).setFill()
                NSBezierPath(roundedRect: track, xRadius: h / 2, yRadius: h / 2).fill()
                if let r = remaining, r > 0 {
                    let w = max(h, 18 * CGFloat(min(r, 1)))
                    NSColor.black.setFill()
                    NSBezierPath(roundedRect: NSRect(x: 1, y: y, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
                }
            }
            bar(y: 8, h: 5.5, remaining: session)
            bar(y: 2, h: 3.5, remaining: weekly)
            return true
        }
        img.isTemplate = true
        return img
    }
}

extension ScanResult {
    mutating func excludeFromStats(_ excluded: Set<String>) {
        guard !excluded.isEmpty else { return }
        if excluded.contains(Provider.claude.rawValue) {
            for entry in entries where entry.provider == .claude {
                excludedClaudeActivity[entry.account, default: []].append(entry.date)
            }
        }
        if excluded.contains(Provider.antigravity.rawValue) { excludedAntigravityActivity = antigravityActivity }
        entries.removeAll { excluded.contains($0.provider.rawValue) }
        quotaSamples.removeAll { sample in
            let provider: Provider = ClaudeAccounts.isClaudeLimit(sample.plan) ? .claude
                : AntigravityLimits.isLimit(sample.plan) ? .antigravity : .codex
            return excluded.contains(provider.rawValue)
        }
    }
}
