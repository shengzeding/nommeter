import Foundation

enum ReportPeriod: String, CaseIterable {
    case week = "Weekly"
    case month = "Monthly"
    case year = "Yearly"

    var component: Calendar.Component {
        switch self { case .week: .weekOfYear; case .month: .month; case .year: .year }
    }
}

struct PeriodReport {
    let period: ReportPeriod
    let interval: DateInterval
    let end: Date
    let entries: [UsageEntry]
    let summary: CostSummary
    let daily: [(date: Date, tokens: Int, cost: Double)]
    let calendar: Calendar
    let coverage: Date?
    let previousCost: Double?
    /// The previous period's tokens, every entry counted, for when costs are hidden.
    let previousTokens: Int?
    /// Share of tokens between 00:00 and 06:00, from single replies (daily totals have no time of day);
    /// nil when daily totals hold more than a tenth of the period's tokens.
    let nightShare: Double?
    let unpricedTokens: Int

    init(all: [UsageEntry], period: ReportPeriod, date: Date, prices: [String: Price],
         now: Date = Date(), calendar: Calendar = AppCalendar.current) {
        self.calendar = calendar
        self.period = period
        let interval = calendar.dateInterval(of: period.component, for: date)!
        self.interval = interval
        let end = min(interval.end, now)
        self.end = end
        coverage = all.lazy.map(\.date).min()
        entries = all.filter { $0.date >= interval.start && $0.date < end }
            .sorted { $0.date < $1.date }
        summary = CostMath.summarize(entries, since: interval.start, prices: prices)
        unpricedTokens = summary.unpriced.values.reduce(0, +)
        let timed = entries.filter { !$0.isDailyTotal }
        let timedTokens = timed.reduce(0) { $0 + $1.totalTokens }
        let allTokens = entries.reduce(0) { $0 + $1.totalTokens }
        nightShare = timedTokens == 0 || Double(timedTokens) < 0.9 * Double(allTokens) ? nil
            : Double(timed.filter { calendar.component(.hour, from: $0.date) < 6 }.reduce(0) { $0 + $1.totalTokens }) / Double(timedTokens)
        if end == interval.end,
           let priorDate = calendar.date(byAdding: period.component, value: -1, to: interval.start),
           let prior = calendar.dateInterval(of: period.component, for: priorDate),
           let coverage, calendar.startOfDay(for: coverage) <= prior.start {
            let previous = CostMath.summarize(all.filter { $0.date < prior.end }, since: prior.start, prices: prices)
            previousCost = previous.total
            previousTokens = previous.byProvider.values.reduce(0) { $0 + $1.tokens }
        } else { previousCost = nil; previousTokens = nil }

        var buckets: [Date: Bucket] = [:]
        for entry in entries {
            let day = calendar.startOfDay(for: entry.date)
            buckets[day, default: Bucket()].tokens += entry.totalTokens
            buckets[day, default: Bucket()].cost += Pricing.cost(entry, table: prices) ?? 0
        }
        daily = buckets.map { (date: $0.key, tokens: $0.value.tokens, cost: $0.value.cost) }
            .sorted { $0.date < $1.date }
    }

    var title: String {
        switch period {
        case .week: interval.start.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day()) + " – " +
            calendar.date(byAdding: .day, value: -1, to: interval.end)!.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day().year())
        case .month: interval.start.formatted(.dateTime.locale(AppLanguage.current.locale).month(.wide).year())
        case .year: interval.start.formatted(.dateTime.locale(AppLanguage.current.locale).year())
        }
    }

    /// The interval end is exclusive. A completed report must not include the next day.
    var lastDay: Date { calendar.startOfDay(for: max(interval.start, end.addingTimeInterval(-0.001))) }
    var firstDay: Date { calendar.startOfDay(for: max(interval.start, coverage ?? interval.start)) }

    var coverageLabel: String {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.current.locale)
        let status = AppLanguage.current.text(end < interval.end ? "In progress" : "Completed period")
        if firstDay == interval.start && calendar.isDate(lastDay, inSameDayAs: interval.end.addingTimeInterval(-1)) {
            return status
        }
        return AppLanguage.current.format("%@ · Records %@ – %@", status, firstDay.formatted(style), lastDay.formatted(style))
    }

    var longestRun: Int {
        AdvancedStats.streaks(Set(daily.map(\.date)), today: lastDay, calendar: calendar).longest?.days ?? 0
    }

    /// Keep quiet days in the chart and distinguish them from months outside the recorded interval.
    struct Bar: Identifiable {
        let id: Date
        let tokens: Int?
    }

    var bars: [Bar] {
        let yearly = period == .year
        let unit: Calendar.Component = yearly ? .month : .day
        var sums: [Date: Int] = [:]
        for day in daily {
            let date = calendar.dateInterval(of: unit, for: day.date)?.start ?? day.date
            sums[date, default: 0] += day.tokens
        }
        var result: [Bar] = []
        var current = interval.start
        while current < (yearly ? interval.end : end) {
            guard let next = calendar.dateInterval(of: unit, for: current)?.end, next > current else { break }
            let covered = current < end && next > firstDay
            result.append(Bar(id: current, tokens: covered ? sums[current, default: 0] : nil))
            current = next
        }
        return result
    }

    var chartEnd: Date { period == .year ? interval.end : (calendar.dateInterval(of: .day, for: lastDay)?.end ?? end) }

    var topModels: ArraySlice<CostLine> {
        summary.byModel.sorted {
            $0.tokens == $1.tokens ? $0.key < $1.key : $0.tokens > $1.tokens
        }.prefix(8)
    }

    var totalTokens: Int { entries.reduce(0) { $0 + $1.totalTokens } }
    var activeDays: Int { daily.count }
}
