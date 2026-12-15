import Foundation

struct WidgetSnapshot: Codable, Equatable {
    static let quotaKind = "NommeterQuota"
    static let biscuitKind = "NommeterBiscuitTin"
    static let activityKind = "NommeterActivity"
    static let dailyURL = URL(string: "\(Edition.urlScheme)://daily")!

    static let activityURL = URL(string: "\(Edition.urlScheme)://activity")!
    static let tinURL = URL(string: "\(Edition.urlScheme)://tin")!

    static var file: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Caches/\(Edition.widgetBundleID)/snapshot.json")
    }

    struct Quota: Codable, Equatable {
        let used: Double
        let resetsAt: Date?
        let projectedExhaustion: Date?
    }

    struct Account: Codable, Equatable, Identifiable {
        let id: String
        let name: String
        let observedAt: Date
        let session: Quota?
        let weekly: Quota?
        var stale: Bool? = nil       // Claude limits that may be out of date (the mod may have stopped)
        var isClaude: Bool { WidgetSnapshot.isClaudePlan(id) }
    }

    var bake: FocusBake? = nil
    var ovenMinutes: Int? = nil
    var biscuitPlan: String? = nil
    static func isClaudePlan(_ plan: String) -> Bool {
        plan == "claude" || plan.hasPrefix("claude-code")
    }

    /// The menu bar and biscuit tin must pick the same account, even if a saved plan disappears.
    static func preferred<T>(_ rows: [T], plan: String?, id: KeyPath<T, String>) -> T? {
        let known = rows.filter { $0[keyPath: id] != "unknown" }
        if let plan {
            if let match = known.first(where: { $0[keyPath: id] == plan }) { return match }
            if isClaudePlan(plan), let claude = known.first(where: { isClaudePlan($0[keyPath: id]) }) { return claude }
        }
        return known.first
    }

    var biscuitAccount: Account? { Self.preferred(accounts, plan: biscuitPlan, id: \.id) }
    var language: String? = nil
    let accounts: [Account]
    let activity: [String: Int]
    /// Accounts the user left out of the quota widget.
    var hiddenAccounts: [String]? = nil
    /// The week start and time zone chosen in the app (nil: the Mac's own).
    var weekStart: Int? = nil
    var timeZone: String? = nil
    var calendar: Calendar { AppCalendar.calendar(weekStart: weekStart, timeZone: timeZone) }
    /// The accounts the quota widget shows, in order. It has room for three; Claude keeps its rows.
    var quotaAccounts: [Account] {
        let shown = accounts.filter { !(hiddenAccounts ?? []).contains($0.id) }
        let claude = Array(shown.filter(\.isClaude).prefix(3))
        return Array(shown.filter { !$0.isClaude }.prefix(3 - claude.count)) + claude
    }

    static func dayKey(_ day: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    static func load() -> Self? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
