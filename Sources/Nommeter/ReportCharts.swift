import Charts
import SwiftUI

struct ReportTrend: View {
    let report: PeriodReport
    let tint: Color

    var body: some View {
        let bars = report.bars
        let year = report.period == .year
        let peak = bars.max { ($0.tokens ?? 0) < ($1.tokens ?? 0) }
        let step = year ? 2 : max(1, (bars.count + 4) / 5)
        let ticks = bars.indices.filter { $0.isMultiple(of: step) }.map { bars[$0].id }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(AppLanguage.current.text(year ? "Monthly tokens" : "Daily tokens"))
                    .font(.title3.bold())
                Spacer()
                if year, let peak, let tokens = peak.tokens, tokens > 0 {
                    Text(peak.id, format: .dateTime.locale(AppLanguage.current.locale).month(.wide))
                    Text(Fmt.tokens(tokens)).bold()
                }
            }
            Chart(bars) { bar in
                if let tokens = bar.tokens {
                    BarMark(x: .value("Date", bar.id, unit: year ? .month : .day), y: .value("Tokens", tokens))
                        .foregroundStyle(bar.id == peak?.id ? tint : tint.opacity(0.52))
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            .chartXScale(domain: report.interval.start...report.chartEnd)
            .chartXAxis {
                AxisMarks(values: ticks) {
                    if year {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated))
                    } else {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { mark in
                    if let n = mark.as(Int.self) { AxisValueLabel(Fmt.tokens(n)) }
                }
            }
            .frame(height: 128)
        }
    }
}

/// Week rows follow the first weekday selected in Settings.
struct MonthActivity: View {
    let report: PeriodReport
    let tint: Color

    var body: some View {
        let cal = report.calendar
        let first = report.interval.start
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 0
        let totals = Dictionary(uniqueKeysWithValues: report.daily.map { ($0.date, $0.tokens) })
        let maxTokens = max(1, totals.values.max() ?? 0)
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Activity calendar").font(.headline)
                Text("Daily tokens").font(.caption)
                HStack(spacing: 4) {
                    ForEach(0..<5) { i in
                        Circle().fill(tint.opacity(0.1 + Double(i) * 0.225)).frame(width: 9, height: 9)
                    }
                }
                Text("Outlined days are outside the recorded range.").font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Longest streak").font(.caption).padding(.top, 5)
                Text(AppLanguage.current.format("%ld days", report.longestRun)).font(.title3.bold())
            }
            Spacer(minLength: 0)
            Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                GridRow {
                    ForEach(0..<7) { col in
                        Text(AppLanguage.calendar.veryShortWeekdaySymbols[(cal.firstWeekday - 1 + col) % 7])
                            .font(.caption).frame(width: 17)
                    }
                }
                ForEach(0..<((count + offset + 6) / 7), id: \.self) { row in
                    GridRow {
                        ForEach(0..<7) { col in
                            let i = row * 7 + col - offset
                            if i >= 0, i < count, let day = cal.date(byAdding: .day, value: i, to: first) {
                                let n = totals[cal.startOfDay(for: day), default: 0]
                                let covered = day >= report.firstDay && day < report.end
                                Circle()
                                    .fill(covered ? tint.opacity(n == 0 ? 0.1 : 0.25 + 0.75 * sqrt(Double(n) / Double(maxTokens))) : .clear)
                                    .overlay { if !covered { Circle().strokeBorder(tint.opacity(0.32)) } }
                                    .frame(width: 13, height: 13)
                            } else {
                                Color.clear.frame(width: 13, height: 13)
                            }
                        }
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
    }
}
