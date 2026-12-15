import Foundation

struct FocusBake: Codable, Equatable {
    static let comboKind = "NommeterBiscuitShopCombo"
    static let pomodoroKind = "NommeterPomodoro"
    static let kind = "NommeterFocusOven"
    static let url = URL(string: "\(Edition.urlScheme)://focus")!
    static let presets = [15, 25, 45, 60]
    static let range = 1...90
    static let minutesKey = "focusBake.minutes"
    static var preferredMinutes: Int {
        let value = UserDefaults.standard.integer(forKey: minutesKey)
        return range.contains(value) ? value : 25
    }

    let start: Date
    // Older receipts and widget snapshots only contain the start date.
    private let durationMinutes: Int?
    var minutes: Int { durationMinutes ?? 25 }
    var end: Date { start.addingTimeInterval(Double(minutes * 60)) }

    init(start: Date, minutes: Int = 25) {
        self.start = start
        durationMinutes = minutes == 25 || !Self.range.contains(minutes) ? nil : minutes
    }

    enum Biscuit { case mini, classic, cocoa, sandwich }
    var biscuit: Biscuit {
        switch minutes {
        case ...15: return .mini
        case 16..<45: return .classic
        case 45..<60: return .cocoa
        default: return .sandwich
        }
    }

    func progress(at date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }

    func timeline(from now: Date) -> [Date] {
        [now] + (1...5).map { start.addingTimeInterval(Double(minutes * 12 * $0)) }.filter { $0 > now }
    }
}
