import SwiftUI

struct AnnualActivityCalendar: View {
    let report: PeriodReport
    var bakery = false
    private var mint: Color { bakery ? Color(red: 1, green: 0.76, blue: 0.45) : Color(red: 0.48, green: 0.89, blue: 0.74) }
    private var gold: Color { bakery ? .white : Color(red: 1.0, green: 0.79, blue: 0.42) }

    var body: some View {
        let cal = report.calendar
        let daily = report.daily
        let totals = Dictionary(uniqueKeysWithValues: daily.map { ($0.date, $0.tokens) })
        let peak = daily.max { $0.tokens < $1.tokens }
        let months = cal.range(of: .month, in: .year, for: report.interval.start)?.count ?? 12
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("Activity calendar").font(.title2.weight(.semibold))
                Spacer()
                Text("Daily tokens").font(.caption)
                HStack(spacing: 3) {
                    ForEach([0.12, 0.38, 0.68, 1.0], id: \.self) { opacity in
                        RoundedRectangle(cornerRadius: 2).fill(mint.opacity(opacity)).frame(width: 8, height: 8)
                    }
                }
            }
            Grid(horizontalSpacing: bakery ? 10 : 16, verticalSpacing: 16) {
                ForEach(0..<((months + 3) / 4), id: \.self) { row in
                    GridRow {
                        ForEach(0..<4, id: \.self) { column in
                            let index = row * 4 + column
                            if index < months, let month = cal.date(byAdding: .month, value: index, to: report.interval.start) {
                                monthGrid(month, totals: totals, peakDay: peak?.date, maximum: peak?.tokens ?? 1)
                            }
                        }
                    }
                }
            }
            Text(AppLanguage.current.format("Weeks start on %@ · Outlined days are outside recorded coverage", AppLanguage.calendar.weekdaySymbols[cal.firstWeekday - 1]))
                .font(.caption2).foregroundStyle(.white.opacity(0.75))
            if let peak {
                let models = report.entries.filter { cal.isDate($0.date, inSameDayAs: peak.date) && !ModelBreakdown.hides($0) }
                    .reduce(into: [String: Int]()) { sums, entry in
                        sums[entry.model, default: 0] += entry.totalTokens
                    }
                let leading = models.sorted { first, second in
                    if first.value == second.value { return first.key < second.key }
                    return first.value > second.value
                }.first?.key
                Divider().overlay(.white.opacity(0.22))
                HStack(alignment: .firstTextBaseline) {
                    Circle().fill(gold).frame(width: 8, height: 8)
                    Text("Busiest day").font(.callout.weight(.medium))
                    Text(peak.date.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())).font(.callout)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Fmt.tokenCount(peak.tokens)).font(.headline.monospacedDigit())
                        if let leading { Text(leading).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.white.opacity(0.8)) }
                    }
                }
            }
        }
        .padding(bakery ? 14 : 20)
        .foregroundStyle(.white)
        .background(bakery ? Color(red: 0.32, green: 0.21, blue: 0.13) : Color(red: 0.08, green: 0.20, blue: 0.20), in: RoundedRectangle(cornerRadius: 14))
    }

    private func monthGrid(_ month: Date, totals: [Date: Int], peakDay: Date?, maximum: Int) -> some View {
        let cal = report.calendar
        let offset = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 0
        let coverage = cal.startOfDay(for: report.coverage ?? report.end)
        return VStack(alignment: .leading, spacing: 5) {
            Text(month.formatted(.dateTime.locale(AppLanguage.current.locale).month(bakery ? .abbreviated : .wide))).font(.callout.weight(.medium))
            Canvas { context, size in
                let pitch = min(size.width / 7, size.height / 6)
                for index in 0..<days {
                    guard let date = cal.date(byAdding: .day, value: index, to: month).map(cal.startOfDay) else { continue }
                    let slot = offset + index
                    let rect = CGRect(x: CGFloat(slot % 7) * pitch + 0.5, y: CGFloat(slot / 7) * pitch + 0.5,
                                      width: pitch - 2.5, height: pitch - 2.5)
                    let shape = Path(roundedRect: rect, cornerRadius: 2)
                    if date < coverage || date >= report.end {
                        context.stroke(shape, with: .color(.white.opacity(0.24)), lineWidth: 0.7)
                    } else {
                        let tokens = totals[date, default: 0]
                        let level = sqrt(Double(tokens) / Double(max(1, maximum)))
                        let fill = date == peakDay ? gold : mint.opacity(tokens == 0 ? 0.12 : 0.30 + 0.70 * level)
                        context.fill(shape, with: .color(fill))
                    }
                }
            }
            .frame(height: bakery ? 68 : 74)
            .accessibilityLabel(AppLanguage.current.format("Activity in %@", month.formatted(.dateTime.locale(AppLanguage.current.locale).month(.wide))))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
