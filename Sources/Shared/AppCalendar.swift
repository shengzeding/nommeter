import Foundation

/// The week start and time zone the user picked in Settings (both default to the Mac's own).
/// The time zone is applied to the whole process, so every calendar, formatter and chart follows it.
enum AppCalendar {
    static let weekStartKey = "calendar.weekStart"   // 0 = the Mac's setting, 1 = Sunday … 7 = Saturday
    static let timeZoneKey = "calendar.timeZone"     // "" = the Mac's setting

    static var weekStart: Int { UserDefaults.standard.integer(forKey: weekStartKey) }
    static var timeZoneID: String { UserDefaults.standard.string(forKey: timeZoneKey) ?? "" }

    /// The calendar for days, weeks and months.
    static var current: Calendar { calendar(weekStart: weekStart, timeZone: timeZoneID) }

    static func calendar(weekStart: Int?, timeZone: String? = nil) -> Calendar {
        var calendar = Calendar.current
        if let weekStart, (1...7).contains(weekStart) { calendar.firstWeekday = weekStart }
        if let id = timeZone, !id.isEmpty, let zone = TimeZone(identifier: id) { calendar.timeZone = zone }
        return calendar
    }

    /// The Mac's own time zone, noted before the app switches to the chosen one.
    private(set) static var macTimeZone = TimeZone.current.identifier

    /// Makes the chosen time zone the process's own. Call at launch and whenever it changes.
    static func applyTimeZone(_ id: String? = nil) {
        if getenv("TZ") == nil { macTimeZone = TimeZone.current.identifier }
        let id = id ?? timeZoneID
        if !id.isEmpty, TimeZone(identifier: id) != nil { setenv("TZ", id, 1) } else { unsetenv("TZ") }
        tzset()
        NSTimeZone.resetSystemTimeZone()
    }
}
