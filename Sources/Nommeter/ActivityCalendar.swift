import SwiftUI

struct ActivityCalendar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var scheme
    private let weeks: [[Date]]
    private let today: Date
    private let totals: [Date: Int]
    private let thresholds: [Int]
    private let calendar = AppCalendar.current
    private let cell: CGFloat = 10

    init(entries: [UsageEntry], now: Date) {
        let cal = AppCalendar.current
        let today = cal.startOfDay(for: now)
        self.today = today
        // Each column is one week from the chosen first weekday, with the current week at the right.
        let offset = 19 * 7 + (cal.component(.weekday, from: today) - cal.firstWeekday + 7) % 7
        let first = cal.date(byAdding: .day, value: -offset, to: today)!
        weeks = (0..<20).map { week in
            (0..<7).map { day in cal.startOfDay(for: cal.date(byAdding: .day, value: week * 7 + day, to: first)!) }
        }
        let key = Memo.Key(now: now, first: first, count: entries.count, timeZone: cal.timeZone.identifier)
        if let memo = Self.memo, memo.key == key {
            totals = memo.totals
            thresholds = memo.thresholds
            return
        }
        var totals: [Date: Int] = [:]
        for entry in entries where entry.date >= first && entry.date <= now {
            totals[cal.startOfDay(for: entry.date), default: 0] += entry.totalTokens
        }
        self.totals = totals
        let active = totals.values.filter { $0 > 0 }.sorted()
        thresholds = active.isEmpty ? [] : (1...3).map { active[(active.count * $0 - 1) / 4] }
        Self.memo = Memo(key: key, totals: totals, thresholds: thresholds)
    }

    /// The panel rebuilds this view on every redraw; the sums only change with a new scan (`now`).
    private struct Memo {
        struct Key: Equatable { let now: Date; let first: Date; let count: Int; let timeZone: String }
        let key: Key
        let totals: [Date: Int]
        let thresholds: [Int]
    }
    @MainActor private static var memo: Memo?

    static func caramel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 1, green: 0.75, blue: 0.42) : Color(red: 0.62, green: 0.31, blue: 0.11)
    }

    private func color(_ level: Int) -> Color {
        guard skin == .biscuitJournal else {
            return level == 0 ? .primary.opacity(0.09) : .green.opacity(0.22 + 0.19 * Double(level))
        }
        return Self.caramel(scheme).opacity([0.08, 0.28, 0.48, 0.72, 1][level])
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(alignment: .bottom, spacing: 5) {
                VStack(alignment: .trailing, spacing: 3) {
                    ForEach(0..<7) { row in
                        Text([1, 3, 5].contains(row) ? AppLanguage.calendar.shortWeekdaySymbols[(calendar.firstWeekday - 1 + row) % 7] : "")
                            .frame(height: cell)
                    }
                }
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(weeks.indices, id: \.self) { index in
                        let week = weeks[index]
                        VStack(spacing: 3) {
                            ForEach(week, id: \.self) { day in
                                let tokens = totals[day, default: 0]
                                let level = tokens == 0 ? 0 : 1 + thresholds.filter { tokens > $0 }.count
                                let label = "\(day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.current.locale))) · " + AppLanguage.current.format("%@ tokens", tokens.formatted())
                                Button { UsageWindow.show(model: model, .day(day, .all)) } label: {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(color(level))
                                        .overlay {
                                            if day == today {
                                                RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.65))
                                            }
                                        }
                                        .frame(width: cell, height: cell)
                                        .contentShape(Rectangle())
                                }
                                    .buttonStyle(.plain)
                                    .disabled(day > today)
                                    .opacity(day > today ? 0 : 1)
                                    .help(label)
                                    .accessibilityLabel(label)
                                    .accessibilityHidden(day > today)
                            }
                        }
                        .padding(.top, 14)
                        .overlay(alignment: index == weeks.count - 1 ? .topTrailing : .topLeading) {
                            if calendar.component(.day, from: week[0]) <= 7 {
                                Text(week[0], format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated)).fixedSize()
                            }
                        }
                    }
                }
            }
            HStack(spacing: 3) {
                Text("Fewer tokens")
                ForEach(0..<5) { level in
                    RoundedRectangle(cornerRadius: 2).fill(color(level)).frame(width: 8, height: 8)
                }
                Text("More")
            }
        }
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }
}
