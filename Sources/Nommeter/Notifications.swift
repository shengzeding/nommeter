import AppKit
import UserNotifications

/// Local notifications about plan limits. Everything is decided on this Mac from the numbers the app already
/// has; macOS delivers them (and holds them back during Focus or Do Not Disturb). Every kind starts off.
enum LimitAlerts {
    enum Kind: String, CaseIterable {
        case low, runOut, reset, stale
        var enabledKey: String { "notify.\(rawValue).enabled" }
    }

    /// Which windows to watch.
    enum Window: String, CaseIterable {
        case session, weekly
        var minutes: Int { self == .session ? 300 : 10080 }
        var enabledKey: String { "notify.window.\(rawValue)" }
        var title: String { AppLanguage.current.text(self == .session ? "5-hour limit" : "Weekly limit") }
    }

    /// Remaining-% levels the user can pick for "running low".
    static let levelChoices = [50, 25, 10, 5]
    static let levelsKey = "notify.low.levels"
    static let mutedKey = "notify.mutedAccounts"
    static let resetOnlyAfterLowKey = "notify.reset.onlyAfterLow"
    static let staleAfterKey = "notify.stale.afterMinutes"
    static let staleChoices = [30, 60, 180]
    static let sentKey = "notify.sent"
    /// "Only after it ran low": at or below this much left.
    static let resetLowLevel = 25.0

    struct Settings: Equatable {
        var kinds: Set<Kind> = []
        var windows: Set<Window> = Set(Window.allCases)
        var levels: [Int] = [25, 10]
        var muted: Set<String> = []
        var resetOnlyAfterLow = true
        var staleAfter: TimeInterval = 3600

        static func load(_ d: UserDefaults = .standard) -> Settings {
            var s = Settings()
            s.kinds = Set(Kind.allCases.filter { d.bool(forKey: $0.enabledKey) })
            s.windows = Set(Window.allCases.filter { d.object(forKey: $0.enabledKey) as? Bool ?? true })
            if let levels = d.array(forKey: levelsKey) as? [Int] { s.levels = levels.filter(levelChoices.contains) }
            s.muted = Set(d.stringArray(forKey: mutedKey) ?? [])
            s.resetOnlyAfterLow = d.object(forKey: resetOnlyAfterLowKey) as? Bool ?? true
            if let minutes = d.object(forKey: staleAfterKey) as? Int, minutes > 0 { s.staleAfter = TimeInterval(minutes * 60) }
            return s
        }
    }

    /// One account's limits, as the app last saw them.
    struct Account {
        var id: String                    // Codex plan or Claude limit id
        var name: String
        var windows: [Window: LimitWindow]
        var observedAt: Date
        var staleSince: Date? = nil       // Claude: the latest reply the mod hasn't answered (see ClaudeLimits.staleSince)
        var silenceStart: Date? = nil     // Claude: the first such reply, when the silence began
        var lastCheckIn: Date? = nil      // Claude: the mod's last sign of life
        var staleTitleName: String? = nil // the name the "limits may be out of date" alert uses, when not `name`
        var staleBodyFormat: String? = nil // that alert's text, when not Claude's (one %@ for the reply, one for the last check-in)
    }

    struct Alert: Equatable {
        var id: String
        var title: String
        var body: String
    }

    /// A notification macOS shows at `at` even if the app isn't running then.
    struct Scheduled: Equatable {
        var id: String
        var at: Date
        var title: String
        var body: String
    }

    struct Decision {
        var alerts: [Alert] = []
        var scheduled: [Scheduled] = []
        var sent: [String: Int] = [:]
    }

    /// Reset times within this many seconds count as the same limit period, in case a source's reset time
    /// moves by a second or so between observations.
    static let sameCycle = 900

    /// What to send now and what to schedule. `sent` remembers what each limit period has already said:
    /// "low|…" and "runout|…" keys end in the period's reset time, "stale|…" keys in the mod's last check-in
    /// and hold when they were sent. The result carries the updated memory.
    static func decide(_ accounts: [Account], settings: Settings, sent: [String: Int], now: Date) -> Decision {
        var d = Decision(sent: sent)
        let levels = settings.levels.sorted(by: >)
        /// The remembered key for this period, if one is within `sameCycle` of `cycle`.
        func key(_ prefix: String, _ cycle: Int) -> String {
            let found = d.sent.keys.first { k in
                k.hasPrefix(prefix) && abs((Int(k.dropFirst(prefix.count)) ?? Int.min / 2) - cycle) <= sameCycle
            }
            return found ?? prefix + String(cycle)
        }
        // A provider may repeat a group. Each account owns one cycle per window.
        var seen = Set<String>()
        for account in accounts where !settings.muted.contains(account.id) && seen.insert(account.id).inserted {
            for kind in Window.allCases where settings.windows.contains(kind) {
                guard let window = account.windows[kind], window.usedPercent.isFinite else { continue }
                let cycle = window.resetsAt.map { Int($0.timeIntervalSince1970) } ?? 0
                let tag = "\(account.id)|\(kind.rawValue)|"
                let left = max(0, 100 - window.effectiveUsed(now: now))
                let title = account.name + " · " + kind.title

                // Running low: the lowest level crossed this cycle, once.
                if settings.kinds.contains(.low), let crossed = levels.last(where: { left <= Double($0) }) {
                    let key = key("low|" + tag, cycle)
                    if crossed < (d.sent[key] ?? 101) {
                        d.sent[key] = crossed
                        d.alerts.append(Alert(id: key, title: title, body: AppLanguage.current.format(
                            "%ld%% left. %@.", Int(left.rounded(.down)), Fmt.countdown(to: window.resetsAt, now: now))))
                    }
                }

                // Runs out before the reset at the pace so far, once per cycle. The estimate is anchored to the
                // observation, as the panel's is, so a quiet hour doesn't move it; an observation older than a tenth
                // of the window says too little about the pace now, and a projected time already past is no news.
                let observed = window.observedAt ?? account.observedAt
                if settings.kinds.contains(.runOut), left > 0, let reset = window.resetsAt, reset > now,
                   now.timeIntervalSince(observed) <= Double(window.windowMinutes) * 6 {
                    if let pace = window.pace(now: observed), pace.expectedLeft < 90, let runsOut = pace.runsOutIn {
                        let empty = observed.addingTimeInterval(runsOut)
                        let key = key("runout|" + tag, cycle)
                        if empty > now, empty < reset, d.sent[key] == nil {
                            d.sent[key] = 1
                            d.alerts.append(Alert(id: key, title: title, body: AppLanguage.current.format(
                                "At this pace it runs out in about %@, before it resets in %@.",
                                Fmt.duration(empty.timeIntervalSince(now)), Fmt.duration(reset.timeIntervalSince(now)))))
                        }
                    }
                }

                // Back to full: scheduled for the reset time, so it arrives even when the app isn't looking.
                if settings.kinds.contains(.reset), let reset = window.resetsAt, reset > now,
                   !settings.resetOnlyAfterLow || left <= resetLowLevel {
                    d.scheduled.append(Scheduled(id: "reset|\(account.id)|\(kind.rawValue)", at: reset, title: title,
                                                 body: AppLanguage.current.text("Reset: the full limit is available again.")))
                }
            }

            // Claude limits that stopped arriving while Claude Code is used: once per silence, counted from the
            // first reply the mod didn't answer.
            if settings.kinds.contains(.stale), let since = account.staleSince, let start = account.silenceStart,
               let checkIn = account.lastCheckIn, now.timeIntervalSince(start) >= settings.staleAfter {
                let key = "stale|\(account.id)|\(Int(checkIn.timeIntervalSince1970))"
                if d.sent[key] == nil {
                    d.sent[key] = Int(now.timeIntervalSince1970)
                    d.alerts.append(Alert(id: key, title: AppLanguage.current.format("%@ limits may be out of date", account.staleTitleName ?? account.name),
                                          body: AppLanguage.current.format(
                                            account.staleBodyFormat ?? "Claude Code was used %@, but the Claude mod hasn't reported since %@. It may need updating; see the panel.",
                                            Fmt.ago(since, now: now), Fmt.ago(checkIn, now: now))))
                }
            }
        }
        // Forget periods that ended, and stale alerts sent, more than ten days ago.
        let cutoff = Int(now.timeIntervalSince1970) - 10 * 86400
        d.sent = d.sent.filter { key, value in
            if key.hasPrefix("stale|") { return value >= cutoff }
            return (Int(key.split(separator: "|").last ?? "") ?? Int.max) >= cutoff || key.hasSuffix("|0")
        }
        return d
    }
}

/// Sends what LimitAlerts decides, keeps the memory of what was sent, and asks macOS for permission.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    enum Permission { case unknown, allowed, denied }
    @Published private(set) var permission: Permission = .unknown
    @Published private(set) var revision = 0

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }
    private weak var model: AppModel?
    /// Bumped by every evaluate and clear, so a slower callback from an earlier one can't undo a later one.
    private var generation = 0

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        center.delegate = self
        syncOven()
        updatePermission()
    }

    func syncOven() {
        let id = OvenAlerts.identifier
        guard let model, let bake = model.bake else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        // An ended bake keeps its alert, also when the clock is set back after it rang. If the alert is still
        // waiting (the Mac slept past the end, or the clock jumped past it), it is sent now, with the chime.
        guard bake.end > Date(), model.finishedBake != bake.start else {
            Task { @MainActor in
                guard let waiting = await center.pendingNotificationRequests().first(where: { $0.identifier == id }) else { return }
                center.removePendingNotificationRequests(withIdentifiers: [id])
                try? await center.add(UNNotificationRequest(identifier: id, content: waiting.content, trigger: nil))
            }
            return
        }
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        guard UserDefaults.standard.bool(forKey: OvenAlerts.notificationKey) else { return }
        let content = UNMutableNotificationContent()
        let classic = MenuSkin.currentFocusSkin.usesPomodoro
        content.title = AppLanguage.current.text(classic ? "Focus complete" : "Fresh from the oven")
        content.body = AppLanguage.current.format(classic ? "You focused for %ld min. View your summary." : "You focused for %ld min. View your receipt.", bake.minutes)
        content.userInfo = ["start": bake.start.timeIntervalSince1970]
        // The app plays the chime separately, including when banners are disabled.
        // A clock time, not a countdown, so it stays at the bake's end when the Mac sleeps or the clock changes.
        let due = Calendar.current.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: bake.end)
        let trigger = UNCalendarNotificationTrigger(dateMatching: due, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                             withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        guard request.identifier == OvenAlerts.identifier, response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let start = request.content.userInfo["start"] as? Double else { completionHandler(); return }
        Task { @MainActor in
            defer { completionHandler() }
            guard let model = self.model, let bake = model.bake,
                  abs(bake.start.timeIntervalSince1970 - start) < 0.001 else { return }
            FocusPanel.show(model: model, receipt: true)
        }
    }

    var settings: LimitAlerts.Settings { LimitAlerts.Settings.load() }
    var anyOn: Bool { !settings.kinds.isEmpty }

    func set(_ key: String, _ value: Any?) {
        UserDefaults.standard.set(value, forKey: key)
        revision += 1
        if anyOn { requestPermission { _ in self.evaluate() } } else { clearScheduled() }
    }

    /// Runs after every scan, and when a setting or the permission changes. Nothing is decided (or marked as
    /// sent) until macOS allows notifications, so turning them on later doesn't lose an alert.
    func evaluate() {
        guard model != nil else { return }
        guard anyOn else { clearScheduled(); return }
        generation += 1
        let mine = generation
        // Ask macOS each time: notifications can be turned off in System Settings while the app runs.
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                self.permission = status == .authorized || status == .provisional ? .allowed : status == .denied ? .denied : .unknown
                guard mine == self.generation else { return }
                if self.permission == .allowed { self.decideAndSend(generation: mine) }
                else if self.permission == .denied { self.clearScheduled() }
            }
        }
    }

    private func decideAndSend(generation mine: Int) {
        guard let model else { return }
        let s = settings
        guard !s.kinds.isEmpty else { return }
        let now = Date()
        let d = LimitAlerts.decide(Self.accounts(model), settings: s,
                                   sent: UserDefaults.standard.dictionary(forKey: LimitAlerts.sentKey) as? [String: Int] ?? [:],
                                   now: now)
        UserDefaults.standard.set(d.sent, forKey: LimitAlerts.sentKey)
        for alert in d.alerts { deliver(id: alert.id, title: alert.title, body: alert.body, at: nil) }
        // Replace the scheduled resets with the current set.
        center.getPendingNotificationRequests { requests in
            let wanted = Set(d.scheduled.map(\.id))
            let stale = requests.map(\.identifier).filter { $0.hasPrefix("reset|") && !wanted.contains($0) }
            Task { @MainActor in
                guard mine == self.generation else { return }
                self.center.removePendingNotificationRequests(withIdentifiers: stale)
                for item in d.scheduled { self.deliver(id: item.id, title: item.title, body: item.body, at: item.at) }
            }
        }
    }

    static func accounts(_ model: AppModel) -> [LimitAlerts.Account] {
        let codex = model.codexLimits.filter { $0.plan != "unknown" }.map { snap in
            LimitAlerts.Account(id: snap.plan, name: AccountNames.labelled(snap.plan),
                                windows: windows(snap), observedAt: snap.observedAt)
        }
        let claude = model.claudeAccounts.map { limits in
            LimitAlerts.Account(id: limits.id, name: model.claudeName(limits), windows: windows(limits.snapshot),
                                observedAt: limits.updatedAt, staleSince: model.claudeStale(limits),
                                silenceStart: model.claudeSilenceStart(limits), lastCheckIn: limits.checkedAt)
        }
        // One helper serves every Antigravity model group, so its "out of date" alert goes with the first group that
        // isn't muted: one outage, one alert. Low, pace and reset alerts stay per group.
        let muted = LimitAlerts.Settings.load().muted
        var staleCarrier = true
        var antigravity: [LimitAlerts.Account] = []
        if let limits = model.antigravityLimits {
            let since = model.antigravityStale(limits)
            let silence = model.antigravitySilenceStart(limits)
            for item in limits.snapshots {
                var account = LimitAlerts.Account(id: item.snapshot.plan, name: item.name, windows: windows(item.snapshot),
                                                  observedAt: item.snapshot.observedAt)
                if staleCarrier, !muted.contains(account.id) {
                    staleCarrier = false
                    account.staleSince = since
                    account.silenceStart = silence
                    account.lastCheckIn = limits.checkedAt
                    account.staleTitleName = "Antigravity"
                    account.staleBodyFormat = "Antigravity was used %@, but its helper hasn't reported since %@. Check Dashboard → Accounts → Antigravity."
                }
                antigravity.append(account)
            }
        }
        return codex + claude + antigravity
    }

    private static func windows(_ snap: LimitSnapshot) -> [LimitAlerts.Window: LimitWindow] {
        var out: [LimitAlerts.Window: LimitWindow] = [:]
        for w in [snap.primary, snap.secondary].compactMap({ $0 }) {
            if w.windowMinutes == 300 { out[.session] = w } else if w.windowMinutes == 10080 { out[.weekly] = w }
        }
        return out
    }

    func sendTest() {
        requestPermission { allowed in
            guard allowed else { return }
            self.deliver(id: "test|\(UUID().uuidString)", title: AppLanguage.current.text("Nommeter notifications are on"),
                         body: AppLanguage.current.text("This is how limit notifications will look."), at: nil)
        }
    }

    func requestPermission(then done: ((Bool) -> Void)? = nil) {
        center.requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            Task { @MainActor in
                self.updatePermission()
                done?(allowed)
            }
        }
    }

    func updatePermission() {
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                let was = self.permission
                switch status {
                case .authorized, .provisional: self.permission = .allowed
                case .denied: self.permission = .denied
                default: self.permission = .unknown
                }
                if was != .allowed && self.permission == .allowed { self.evaluate() }
            }
        }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func clearScheduled() {
        generation += 1
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix("reset|") }
            Task { @MainActor in self.center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }

    private func deliver(id: String, title: String, body: String, at: Date?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = at.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // Show banners even while the panel is open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.identifier == OvenAlerts.identifier ? [.banner] : [.banner, .sound])
    }
}
