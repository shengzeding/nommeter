import Foundation

struct UsageStatistics {
    struct Day: Identifiable {
        let date: Date
        let cost: Double
        let rollingMean: Double?
        /// The same day in tokens (every entry, priced or not), for when costs are hidden.
        var tokens: Double = 0
        var tokenRollingMean: Double? = nil
        var id: Date { date }
        func value(tokens byTokens: Bool) -> Double { byTokens ? tokens : cost }
        func mean(tokens byTokens: Bool) -> Double? { byTokens ? tokenRollingMean : rollingMean }
    }

    struct Distribution {
        let count: Int
        let lowerQuartile: Double
        let median: Double
        let upperQuartile: Double

        init?(_ values: [Double]) {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            func percentile(_ p: Double) -> Double {
                let position = p * Double(sorted.count - 1)
                let lower = Int(position)
                let upper = min(lower + 1, sorted.count - 1)
                return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
            }
            count = sorted.count
            lowerQuartile = percentile(0.25)
            median = percentile(0.5)
            upperQuartile = percentile(0.75)
        }
    }

    let days: [Day]

    /// Theil–Sen slope: the median slope over all pairs of daily observations.
    /// The series contains consecutive calendar days.
    var weeklyTrend: Double? { weeklyTrend(tokens: false) }

    /// The same slope over cost or, with `tokens`, over daily tokens.
    func weeklyTrend(tokens byTokens: Bool) -> Double? {
        guard days.count >= 14 else { return nil }
        var slopes: [Double] = []
        for later in days.indices.dropFirst() {
            for earlier in 0..<later {
                slopes.append((days[later].value(tokens: byTokens) - days[earlier].value(tokens: byTokens)) / Double(later - earlier))
            }
        }
        return Distribution(slopes).map { $0.median * 7 }
    }

    /// The series is built by AdvancedStats.make (complete days in the page range, zero-filled).
    init(days: [Day]) {
        self.days = days
    }
}
