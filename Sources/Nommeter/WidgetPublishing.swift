import Foundation
import WidgetKit

/// Publishes just the numbers each widget needs after a local scan.
enum WidgetPublishing {
    static let hiddenKey = "widgetHiddenAccounts"

    // Accessed on the same serial queue as publish. A future-dated entry
    // becomes eligible when the clock catches up, even without a new scan.
    private static var activityMemo: (revision: UUID, first: Date, zone: TimeZone, asOf: Date, next: Date, totals: [String: Int])?

    static func activity(_ result: ScanResult) -> [String: Int] {
        let now = result.scannedAt
        let calendar = AppCalendar.current
        let first = calendar.date(byAdding: .day, value: -84, to: calendar.startOfDay(for: now)).map(calendar.startOfDay) ?? .distantPast
        if let memo = activityMemo, memo.revision == result.usageRevision, memo.first == first,
           memo.zone == calendar.timeZone, memo.asOf <= now, now < memo.next { return memo.totals }
        var totals = [String: Int]()
        var next = Date.distantFuture
        for entry in result.entries where entry.date >= first {
            if entry.date > now { next = min(next, entry.date); continue }
            totals[WidgetSnapshot.dayKey(entry.date, calendar: calendar), default: 0] += entry.totalTokens
        }
        activityMemo = (result.usageRevision, first, calendar.timeZone, now, next, totals)
        return totals
    }

    static func publish(_ result: ScanResult, bake: FocusBake?) {
        let now = result.scannedAt
        let activity = activity(result)
        let language = AppLanguage.current
        let codex = AccountNames.sorted(result.limits.filter { $0.plan != "unknown" }) { $0.plan }
        var accounts = codex.map { snapshot in
            account(snapshot, name: AccountNames.labelled(snapshot.plan, language: language), now: now)
        }
        for claude in result.claudeLimits {
            let name = result.claudeLimits.count > 1 ? "Claude · " + AccountNames.claude(claude.account, language: language) : "Claude"
            var row = account(claude.snapshot, name: name, now: now)
            row.stale = result.claudeStale(claude) != nil ? true : nil
            accounts.append(row)
        }
        if let limits = result.antigravityLimits {
            let stale = result.antigravityStale(limits) != nil
            for item in limits.snapshots {
                var row = account(item.snapshot, name: item.name, now: now)
                row.stale = stale ? true : nil
                accounts.append(row)
            }
        }

        let snapshot = WidgetSnapshot(bake: bake, ovenMinutes: FocusBake.preferredMinutes, biscuitPlan: UserDefaults.standard.string(forKey: "menuBarPlan"), language: language.rawValue, accounts: accounts, activity: activity,
                                      hiddenAccounts: UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [],
                                      weekStart: AppCalendar.weekStart == 0 ? nil : AppCalendar.weekStart,
                                      timeZone: AppCalendar.timeZoneID.isEmpty ? nil : AppCalendar.timeZoneID)
        save(snapshot)
    }

    static func updateBiscuitPlan(_ plan: String) {
        guard var snapshot = WidgetSnapshot.load() else { return }
        snapshot.biscuitPlan = plan
        save(snapshot)
    }

    static func updateBake(_ bake: FocusBake?) {
        var snapshot = WidgetSnapshot.load() ?? WidgetSnapshot(language: AppLanguage.current.rawValue, accounts: [], activity: [:])
        snapshot.bake = bake
        snapshot.ovenMinutes = FocusBake.preferredMinutes
        save(snapshot)
    }

    /// macOS limits how often a widget may reload, so the activity widget follows new usage at most every
    /// 15 minutes; a new day or a changed setting shows at once. Touched only on the scan queue.
    private static var lastActivityReload = Date.distantPast
    private static var activityPending = false
    static let activityReloadInterval: TimeInterval = 900

    private static func reloadActivity() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.activityKind)
        WidgetCenter.shared.reloadTimelines(ofKind: FocusBake.comboKind)
        lastActivityReload = Date()
        activityPending = false
    }

    /// Limit widgets reload at once when something they show changes (a whole percent, a reset, a name,
    /// staleness); smaller changes (a newer observation, a moved estimate) wait up to 15 minutes, so a busy
    /// day doesn't spend WidgetKit's reload budget on every scan. Touched only on the scan queue.
    private static var lastQuotaReload = Date.distantPast
    private static var lastBiscuitReload = Date.distantPast
    private static var quotaPending = false
    private static var biscuitPending = false

    private static func shown(_ account: WidgetSnapshot.Account?) -> [String] {
        guard let account else { return [] }
        func quota(_ q: WidgetSnapshot.Quota?) -> String {
            q.map { "\(Int($0.used.rounded()))|\($0.resetsAt?.timeIntervalSince1970 ?? 0)" } ?? "-"
        }
        return [account.id, account.name, String(describing: account.stale), quota(account.session), quota(account.weekly)]
    }

    private static func reloadQuota() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.quotaKind)
        lastQuotaReload = Date()
        quotaPending = false
    }

    private static func reloadBiscuit() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.biscuitKind)
        WidgetCenter.shared.reloadTimelines(ofKind: FocusBake.comboKind)
        lastBiscuitReload = Date()
        biscuitPending = false
    }

    private static func save(_ snapshot: WidgetSnapshot) {
        defer {
            if activityPending, Date().timeIntervalSince(lastActivityReload) >= activityReloadInterval { reloadActivity() }
            if quotaPending, Date().timeIntervalSince(lastQuotaReload) >= activityReloadInterval { reloadQuota() }
            if biscuitPending, Date().timeIntervalSince(lastBiscuitReload) >= activityReloadInterval { reloadBiscuit() }
        }
        let previous = WidgetSnapshot.load()
        let languageChanged = snapshot.language != previous?.language
        guard previous != snapshot else { return }
        do {
            let file = WidgetSnapshot.file
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
            let timerChanged = snapshot.ovenMinutes != previous?.ovenMinutes || snapshot.bake != previous?.bake
            if timerChanged || languageChanged {
                WidgetCenter.shared.reloadTimelines(ofKind: FocusBake.pomodoroKind)
                WidgetCenter.shared.reloadTimelines(ofKind: FocusBake.kind)
            }
            if timerChanged || languageChanged || shown(snapshot.biscuitAccount) != shown(previous?.biscuitAccount) {
                reloadBiscuit()
            } else if snapshot.biscuitAccount != previous?.biscuitAccount {
                biscuitPending = true
            }
            if languageChanged || snapshot.quotaAccounts.map(shown) != (previous?.quotaAccounts ?? []).map(shown) {
                reloadQuota()
            } else if snapshot.quotaAccounts != previous?.quotaAccounts {
                quotaPending = true
            }
            if languageChanged || snapshot.weekStart != previous?.weekStart || snapshot.timeZone != previous?.timeZone
                || Set(snapshot.activity.keys) != Set(previous?.activity.keys.map { $0 } ?? []) {
                reloadActivity()
            } else if snapshot.activity != previous?.activity {
                activityPending = true
            }
        } catch {
            NSLog("Could not write desktop widget snapshot: %@", error.localizedDescription)
        }
    }

    private static func account(_ snapshot: LimitSnapshot, name: String, now: Date) -> WidgetSnapshot.Account {
        func quota(_ window: LimitWindow?) -> WidgetSnapshot.Quota? {
            guard let window, window.usedPercent.isFinite else { return nil }
            // Anchor the estimate to the actual observation so idle rescans do not move it.
            let observed = window.observedAt ?? snapshot.observedAt
            let pace = window.pace(now: observed)
            let exhaustion = pace.flatMap { $0.expectedLeft < 90 ? $0.runsOutIn : nil }.flatMap { $0 > 0 ? $0 : nil }
                .map { observed.addingTimeInterval($0) }
            return WidgetSnapshot.Quota(used: min(100, max(0, window.reportedUsed)),
                                        resetsAt: window.resetsAt, projectedExhaustion: exhaustion)
        }
        let observed = [snapshot.primary, snapshot.secondary].compactMap { $0?.observedAt }.min() ?? snapshot.observedAt
        return WidgetSnapshot.Account(id: snapshot.plan, name: name, observedAt: min(now, observed),
                                      session: quota(snapshot.primary), weekly: quota(snapshot.secondary))
    }
}
