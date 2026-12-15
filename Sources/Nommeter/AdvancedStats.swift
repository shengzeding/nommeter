import Foundation

/// Every figure on the Advanced stats page, worked out in one pass over the responses in scope.
/// Foundation only (no SwiftUI, no interface text), so it can be checked outside the app.
/// The range always ends at the start of today: the page shows complete days through yesterday.
struct AdvancedStats {
    struct Window: Equatable {
        let start: Date
        let end: Date       // start of today, not included
        let days: Int
    }

    struct Streak: Equatable {
        let days: Int
        let start: Date
        let end: Date       // the last day of the run (its start of day)
    }

    /// Weekday × hour, from single responses (daily totals don't know the hour). Indexed [weekday - 1][hour],
    /// weekday numbered as Calendar does (1 = Sunday).
    struct Heatmap {
        var weekdayCounts = Array(repeating: 0, count: 7)
        var responses = Self.grid()
        var active = Self.grid()     // weeks with activity at this local weekday and hour
        var weeks = Self.grid()      // weeks where that hour existed
        var slots = Self.grid()      // how many of each weekday-hour the period holds
        var hasSingleReplies = false

        static func grid() -> [[Int]] { Array(repeating: Array(repeating: 0, count: 24), count: 7) }

        func activeShare(_ weekday: Int, _ hour: Int) -> Double? {
            let n = weeks[weekday - 1][hour]
            return n == 0 ? nil : Double(active[weekday - 1][hour]) / Double(n)
        }

        func responsesPerHour(_ weekday: Int, _ hour: Int) -> Double? {
            let n = slots[weekday - 1][hour]
            return n == 0 ? nil : Double(responses[weekday - 1][hour]) / Double(n)
        }

        /// The weekday-hour with the most responses per hour on average.
        var busiest: (weekday: Int, hour: Int)? {
            var best: (weekday: Int, hour: Int, value: Double)?
            for weekday in 1...7 {
                for hour in 0..<24 {
                    guard let value = responsesPerHour(weekday, hour), value > 0 else { continue }
                    if value > best?.value ?? 0 { best = (weekday, hour, value) }
                }
            }
            return best.map { ($0.weekday, $0.hour) }
        }

        /// The weekday with the most responses per day on average.
        var busiestWeekday: Int? {
            var best: (weekday: Int, value: Double)?
            for weekday in 1...7 {
                let days = weekdayCounts[weekday - 1]
                guard days > 0 else { continue }
                let value = Double(responses[weekday - 1].reduce(0, +)) / Double(days)
                if value > 0, value > best?.value ?? 0 { best = (weekday, value) }
            }
            return best?.weekday
        }
    }

    struct ModelShare: Identifiable {
        let period: Date
        let key: String
        let responses: Int
        var id: String { "\(period.timeIntervalSince1970)|\(key)" }
    }

    struct ModelLine: Identifiable {
        let key: String
        var responses = 0
        var tokens = 0
        var unpricedTokens = 0
        var kindTokens = Array(repeating: 0, count: TokenKind.allCases.count)
        /// One cost per TokenKind; nil when no response for this model could be priced.
        var components: [Double]?
        var cost: Double? { components?.reduce(0, +) }
        var id: String { key }

        init(key: String) { self.key = key }

        mutating func add(_ entry: UsageEntry, components parts: [Double]?) {
            responses += entry.replyCount
            tokens += entry.totalTokens
            for (index, kind) in TokenKind.allCases.enumerated() { kindTokens[index] += kind.tokens(in: entry) }
            if let parts {
                var sum = components ?? Array(repeating: 0, count: parts.count)
                for index in parts.indices { sum[index] += parts[index] }
                components = sum
            } else if !ModelBreakdown.neverPriced(entry) {
                unpricedTokens += entry.totalTokens
            }
        }

        static func sorted(_ lines: [String: ModelLine]) -> [ModelLine] {
            lines.values.sorted { ($0.cost ?? 0, $0.tokens, $1.key) > ($1.cost ?? 0, $1.tokens, $0.key) }
        }

        /// Most tokens first: the order when costs are hidden, so it doesn't give away which model cost most.
        static func byTokens(_ lines: [ModelLine]) -> [ModelLine] {
            lines.sorted { ($0.tokens, $1.key) > ($1.tokens, $0.key) }
        }
    }

    /// Lines per model name as logged (the Daily page), most expensive first. Hidden codenames stay out;
    /// their tokens are still in the totals.
    static func modelLines(_ entries: [UsageEntry], prices: [String: Price]) -> [ModelLine] {
        var lines: [String: ModelLine] = [:]
        var priceCache: [String: Price?] = [:]
        for entry in entries where !ModelBreakdown.hides(entry) {
            let price = priceCache[entry.model] ?? Pricing.price(for: entry.model, in: prices)
            priceCache[entry.model] = .some(price)
            lines[entry.model, default: ModelLine(key: entry.model)]
                .add(entry, components: price.flatMap { Pricing.components(entry, price: $0) })
        }
        return ModelLine.sorted(lines)
    }

    struct CacheSavings: Equatable {
        var cacheReadTokens = 0
        var cacheWriteTokens = 0     // 5-minute and 1-hour cache writes, priced or not
        var promptTokens = 0         // uncached input + cache reads + cache writes, priced or not
        var gross = 0.0              // what cache reads saved against the uncached input price
        var writePremium = 0.0       // what cache writes cost above the uncached input price
        var promptShare: Double { promptTokens == 0 ? 0 : Double(cacheReadTokens) / Double(promptTokens) }
        var net: Double { gross - writePremium }

        mutating func add(_ e: UsageEntry, price p: Price?) {
            cacheReadTokens += e.cacheRead
            cacheWriteTokens += e.cacheWriteTokens
            promptTokens += e.input + e.cacheRead + e.cacheWriteTokens
            guard let p, let p = Pricing.applicablePrice(p, for: e) else { return }
            let m = Pricing.multipliers(e, p)
            let scale = m.input * m.fast / 1_000_000
            if let cacheRead = p.cacheRead {
                gross += Double(e.cacheRead) * (p.input - cacheRead) * scale
            }
            writePremium += (Double(e.cacheWrite5m) * ((p.cacheWrite5m ?? p.input) - p.input)
                             + Double(e.cacheWrite1h) * ((p.cacheWrite1h ?? p.input) - p.input)) * scale
        }
    }

    /// The share chart's bucket for models outside the top five.
    static let otherKey = "Other"
    static let topModels = 5
    /// Longer ranges show weekly bars, so the chart keeps a readable number of bars.
    static let dailyBarsUpTo = 120

    let window: Window
    var responses = 0
    var tokens = 0
    var pricedCost = 0.0
    var unpricedTokens = 0
    var unpricedModels: [String] = []
    var activeDays = 0
    var costPerActiveDay: Double? { activeDays == 0 ? nil : pricedCost / Double(activeDays) }
    var tokensPerActiveDay: Int? { activeDays == 0 ? nil : tokens / activeDays }
    /// Over all retained history in scope, independent of the range.
    var longestStreak: Streak?
    var currentStreak = 0
    /// Cost bars per provider: by day, or by week when the range is longer than dailyBarsUpTo days.
    var weekly = false
    var periods: [PeriodCost] = []
    /// Weekly bars whose week reaches before the range or past yesterday: they hold fewer than 7 days.
    var partialWeeks: Set<Date> = []
    /// Priced cost per complete day in the range, zero-filled, with the trailing 7-day mean where 7 days exist
    /// (left out with weekly bars).
    var days: [UsageStatistics.Day] = []
    /// Priced cost in the same number of days just before the range (7 and 30 days only); nil without records.
    var previousCost: Double?
    /// The same comparison and split in tokens, every entry counted, for when costs are hidden.
    var previousTokens: Int?
    var providerCost: [Provider: Double] = [:]
    var providerTokens: [Provider: Int] = [:]
    var workBuddyCredits: Double?
    var heatmap = Heatmap()
    var hasDailyTotals = false
    var modelShareUnit = Calendar.Component.day
    var modelShares: [ModelShare] = []
    var modelKeys: [String] = []        // the top keys by responses, then otherKey when it is used
    var modelLines: [ModelLine] = []    // by price key, across accounts
    var cache = CacheSavings()
    /// The single responses in the range (not daily totals), for the per-response analyses under Cost details.
    var singleEntries: [UsageEntry] = []
    var entryCount = 0
    /// Changes with every build, so views can skip work on a redraw that brings the same numbers.
    var generation = UUID()
    /// The first recorded day in scope; days before it are zero-filled in `days`.
    var firstRecorded: Date?
    /// `days` from the first recorded day: trend and spread analyses shouldn't count days before any history as $0.
    var trendDays: [UsageStatistics.Day] { days.filter { $0.date >= firstRecorded ?? .distantFuture } }
    /// The cost change comparison: the range against the one before it, or for All the last 30 days against the 30 before.
    var comparisonDays = 30
    var comparisonStart: Date
    var comparisonSplit: Date
    var comparisonRecent: [UsageEntry] = []
    var comparisonPrior: [UsageEntry] = []
    var comparisonCovered = false        // the history in scope reaches back to comparisonStart

    var isEmpty: Bool { entryCount == 0 }
    var rollingMean: [Date: Double] {
        Dictionary(uniqueKeysWithValues: days.compactMap { day in day.rollingMean.map { (day.date, $0) } })
    }

    init(window: Window) {
        self.window = window
        comparisonStart = window.start
        comparisonSplit = window.start
    }

    static func window(range: CostRange, earliest: Date?, now: Date, calendar: Calendar) -> Window {
        let end = calendar.startOfDay(for: now)
        var start = end
        if let days = range.days {
            start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -days, to: end) ?? end)
        } else if let earliest, earliest < end {
            start = calendar.startOfDay(for: earliest)
        }
        // Count calendar dates even when the first date begins at 01:00.
        let count = (calendar.ordinality(of: .day, in: .era, for: end) ?? 0)
            - (calendar.ordinality(of: .day, in: .era, for: start) ?? 0)
        return Window(start: start, end: end, days: max(0, count))
    }

    static func make(entries: [UsageEntry], scope: UsageScope, range: CostRange, prices: [String: Price],
                     now: Date, calendar: Calendar) -> AdvancedStats {
        var earliest: Date?
        for entry in entries where scope.includes(entry) && entry.date < earliest ?? .distantFuture { earliest = entry.date }
        let window = window(range: range, earliest: earliest, now: now, calendar: calendar)
        var stats = AdvancedStats(window: window)
        let today = window.end
        let firstRecorded = earliest.map { calendar.startOfDay(for: $0) }
        stats.firstRecorded = firstRecorded
        let priorStart = range.days.flatMap { calendar.date(byAdding: .day, value: -$0, to: window.start).map(calendar.startOfDay) }
        stats.comparisonDays = range.days ?? 30
        stats.comparisonSplit = calendar.date(byAdding: .day, value: -stats.comparisonDays, to: today).map(calendar.startOfDay) ?? today
        stats.comparisonStart = calendar.date(byAdding: .day, value: -stats.comparisonDays, to: stats.comparisonSplit).map(calendar.startOfDay)
            ?? stats.comparisonSplit
        stats.comparisonCovered = firstRecorded.map { $0 <= stats.comparisonStart } ?? false
        stats.weekly = window.days > dailyBarsUpTo
        stats.modelShareUnit = window.days <= 31 ? .day : window.days <= 182 ? .weekOfYear : .month
        // The 7-day mean needs the 6 days before the range, where there is history.
        let sixBefore = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -6, to: window.start) ?? window.start)
        let lookback = min(window.start, max(firstRecorded ?? window.start, sixBefore))

        var priceCache: [String: (key: String?, price: Price?)] = [:]
        var dayOf = Buckets(calendar: calendar, unit: .day)
        var hourOf = Buckets(calendar: calendar, unit: .hour)
        var periodStart: [Date: Date] = [:]      // day -> week (weekly bars)
        var shareStart: [Date: Date] = [:]       // day -> model share period
        var activeAll = Set<Date>()
        var activeInWindow = Set<Date>()
        var dayCost: [Date: Double] = [:]
        var dayTokens: [Date: Double] = [:]
        var periodCost: [Date: [Provider: Double]] = [:]
        var periodTokens: [Date: [Provider: Int]] = [:]
        var shares: [Date: [String: Int]] = [:]
        var keyResponses: [String: Int] = [:]
        var lines: [String: ModelLine] = [:]
        var unpriced = Set<String>()
        var activeHours: [Date: (weekday: Int, hour: Int)] = [:]
        var firstSingle: Date?
        var previous = 0.0
        var previousTokens = 0
        var previousSeen = false

        for entry in entries where scope.includes(entry) {
            let day = dayOf.start(of: entry.date)
            activeAll.insert(day)
            guard entry.date < today, entry.date >= min(lookback, stats.comparisonStart, priorStart ?? lookback) else { continue }
            let lookup: (key: String?, price: Price?)
            if let cached = priceCache[entry.model] {
                lookup = cached
            } else {
                let key = Pricing.priceKey(for: entry.model, in: prices)
                lookup = (key, key.flatMap { prices[$0] })
                priceCache[entry.model] = lookup
            }
            let parts = lookup.price.flatMap { Pricing.components(entry, price: $0) }
            let cost = parts?.reduce(0, +)

            if entry.date >= stats.comparisonStart {
                if entry.date < stats.comparisonSplit { stats.comparisonPrior.append(entry) } else { stats.comparisonRecent.append(entry) }
            }
            if let priorStart, entry.date >= priorStart, entry.date < window.start {
                previousSeen = true
                previous += cost ?? 0
                previousTokens += entry.totalTokens
            }
            if entry.date >= lookback {
                if let cost { dayCost[day, default: 0] += cost }
                dayTokens[day, default: 0] += Double(entry.totalTokens)
            }
            guard entry.date >= window.start else { continue }

            stats.entryCount += 1
            if !entry.isDailyTotal { stats.singleEntries.append(entry) }
            stats.responses += entry.replyCount
            stats.tokens += entry.totalTokens
            activeInWindow.insert(day)
            stats.providerTokens[entry.provider, default: 0] += entry.totalTokens
            if let credits = entry.credits { stats.workBuddyCredits = (stats.workBuddyCredits ?? 0) + credits }
            var period = day
            if stats.weekly {
                if let cached = periodStart[day] { period = cached } else {
                    period = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
                    periodStart[day] = period
                }
            }
            periodTokens[period, default: [:]][entry.provider, default: 0] += entry.totalTokens
            if let cost {
                stats.pricedCost += cost
                stats.providerCost[entry.provider, default: 0] += cost
                periodCost[period, default: [:]][entry.provider, default: 0] += cost
            } else if !ModelBreakdown.neverPriced(entry) {
                stats.unpricedTokens += entry.totalTokens
                unpriced.insert(entry.model)
            }
            if !ModelBreakdown.hides(entry) {
                let key = lookup.key ?? entry.model
                lines[key, default: ModelLine(key: key)].add(entry, components: parts)
                let share: Date
                if let cached = shareStart[day] { share = cached } else {
                    share = calendar.dateInterval(of: stats.modelShareUnit, for: day)?.start ?? day
                    shareStart[day] = share
                }
                shares[share, default: [:]][key, default: 0] += entry.replyCount
                keyResponses[key, default: 0] += entry.replyCount
            }
            stats.cache.add(entry, price: parts == nil ? nil : lookup.price)

            if entry.isDailyTotal {
                stats.hasDailyTotals = true
            } else {
                stats.heatmap.hasSingleReplies = true
                let hour = hourOf.start(of: entry.date)
                let slot = activeHours[hour] ?? {
                    let parts = calendar.dateComponents([.weekday, .hour], from: hour)
                    return (parts.weekday ?? 1, parts.hour ?? 0)
                }()
                activeHours[hour] = slot
                stats.heatmap.responses[slot.weekday - 1][slot.hour] += entry.replyCount
                if entry.date < firstSingle ?? .distantFuture { firstSingle = entry.date }
            }
        }

        stats.activeDays = activeInWindow.count
        stats.unpricedModels = unpriced.sorted()
        // Compare only with a previous window the history fully covers; a half-recorded one looks like a drop-off.
        let priorCovered = priorStart.flatMap { start in firstRecorded.map { $0 <= start } } ?? false
        stats.previousCost = priorCovered && previousSeen ? previous : nil
        stats.previousTokens = priorCovered && previousSeen ? previousTokens : nil

        // Daily series with the trailing mean, and the provider bars.
        let providers = Provider.allCases.filter { $0.isPrimary || stats.providerTokens[$0] != nil }
        var recent: [Double] = []
        var recentTokens: [Double] = []
        var date = lookback
        while date < today {
            let cost = dayCost[date, default: 0]
            let tokens = dayTokens[date, default: 0]
            recent.append(cost)
            recentTokens.append(tokens)
            if recent.count > 7 { recent.removeFirst(); recentTokens.removeFirst() }
            if date >= window.start {
                let mean = !stats.weekly && recent.count == 7
                stats.days.append(UsageStatistics.Day(date: date, cost: cost,
                                                      rollingMean: mean ? recent.reduce(0, +) / 7 : nil,
                                                      tokens: tokens,
                                                      tokenRollingMean: mean ? recentTokens.reduce(0, +) / 7 : nil))
                if !stats.weekly {
                    for provider in providers {
                        stats.periods.append(PeriodCost(start: date, provider: provider, cost: periodCost[date]?[provider] ?? 0,
                                                        tokens: periodTokens[date]?[provider] ?? 0))
                    }
                }
            }
            // Snap to the start of the day: where a day starts at 01:00 (DST at midnight), +1 day keeps that hour.
            guard let next = calendar.date(byAdding: .day, value: 1, to: date).map(calendar.startOfDay), next > date else { break }
            date = next
        }
        if stats.weekly, var week = calendar.dateInterval(of: .weekOfYear, for: window.start)?.start {
            while week < today {
                for provider in providers {
                    stats.periods.append(PeriodCost(start: week, provider: provider, cost: periodCost[week]?[provider] ?? 0,
                                                    tokens: periodTokens[week]?[provider] ?? 0))
                }
                guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: week)
                    .flatMap({ calendar.dateInterval(of: .weekOfYear, for: $0)?.start }), next > week else { break }
                if week < window.start || next > today { stats.partialWeeks.insert(week) }
                week = next
            }
        }

        // Match the numerator's real hour intervals on short and long days.
        // The repeated hour can have two independent observations.
        if let firstSingle {
            var day = calendar.startOfDay(for: firstSingle)
            while day < today {
                let weekday = calendar.component(.weekday, from: day)
                guard let next = calendar.dateInterval(of: .day, for: day)?.end, next > day else { break }
                stats.heatmap.weekdayCounts[weekday - 1] += 1
                if next.timeIntervalSince(day) == 86400 {
                    for hour in 0..<24 {
                        stats.heatmap.slots[weekday - 1][hour] += 1
                        stats.heatmap.weeks[weekday - 1][hour] += 1
                    }
                } else {
                    var cursor = day
                    var seen = Set<Int>(), active = Set<Int>()
                    while cursor < next {
                        let hour = calendar.component(.hour, from: cursor)
                        stats.heatmap.slots[weekday - 1][hour] += 1
                        if seen.insert(hour).inserted {
                            stats.heatmap.weeks[weekday - 1][hour] += 1
                        }
                        // Both occurrences count toward the hourly rate, once toward active weeks.
                        if activeHours[cursor] != nil, !active.insert(hour).inserted { activeHours[cursor] = nil }
                        guard let end = calendar.dateInterval(of: .hour, for: cursor)?.end, end > cursor else { break }
                        cursor = end
                    }
                }
                day = next
            }
            for slot in activeHours.values { stats.heatmap.active[slot.weekday - 1][slot.hour] += 1 }
        }

        // Model shares: the top keys by responses, the rest folded into Other.
        stats.modelLines = ModelLine.sorted(lines)
        let topSet = Set(keyResponses.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(topModels).map(\.key))
        // Keep stack, legend and cost breakdown in the same order.
        let top = stats.modelLines.map(\.key).filter(topSet.contains)
        var usesOther = false
        for period in shares.keys.sorted() {
            let counts = shares[period, default: [:]]
            for key in top { if let n = counts[key] { stats.modelShares.append(ModelShare(period: period, key: key, responses: n)) } }
            let other = counts.reduce(0) { topSet.contains($1.key) ? $0 : $0 + $1.value }
            if other > 0 {
                usesOther = true
                stats.modelShares.append(ModelShare(period: period, key: otherKey, responses: other))
            }
        }
        stats.modelKeys = top + (usesOther ? [otherKey] : [])

        let streaks = streaks(activeAll, today: today, calendar: calendar)
        stats.longestStreak = streaks.longest
        stats.currentStreak = streaks.current
        return stats
    }

    /// The longest run of consecutive active days (ties: the most recent), and the run that ends today,
    /// else yesterday, else 0. Days are start-of-day dates in `calendar`.
    static func streaks(_ days: Set<Date>, today: Date, calendar: Calendar) -> (longest: Streak?, current: Int) {
        var longest: Streak?
        var runStart: Date?
        var runLength = 0
        var previous: Date?
        for day in days.sorted() {
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous).map(calendar.startOfDay) == day {
                runLength += 1
            } else {
                runStart = day
                runLength = 1
            }
            previous = day
            if let runStart, runLength >= longest?.days ?? 0 {
                longest = Streak(days: runLength, start: runStart, end: day)
            }
        }
        func run(endingAt end: Date) -> Int {
            var count = 0
            var day = end
            while days.contains(day) {
                count += 1
                guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = calendar.startOfDay(for: before)
            }
            return count
        }
        let yesterday = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        let current = days.contains(today) ? run(endingAt: today) : run(endingAt: yesterday)
        return (longest, current)
    }

    /// Start of the day or hour holding a date, reusing the last interval: responses mostly come in date order.
    private struct Buckets {
        let calendar: Calendar
        let unit: Calendar.Component
        var last: DateInterval?

        init(calendar: Calendar, unit: Calendar.Component) {
            self.calendar = calendar
            self.unit = unit
        }

        mutating func start(of date: Date) -> Date {
            if let last, date >= last.start, date < last.end { return last.start }
            guard let interval = calendar.dateInterval(of: unit, for: date) else { return date }
            last = interval
            return interval.start
        }
    }
}

/// How fast the 5-hour quota is used, per cycle (one reset time of one account).
struct QuotaBurn {
    struct Cycle: Equatable {
        let plan: String
        let resetsAt: Date
        let ratePerHour: Double      // percentage points per hour
        let reachedLimit: Bool
        let minutesToLimit: Int?
    }

    var cycles: [Cycle] = []
    var typical: UsageStatistics.Distribution? { UsageStatistics.Distribution(cycles.map(\.ratePerHour)) }
    var reachedCount: Int { cycles.filter(\.reachedLimit).count }
    var timeToLimit: UsageStatistics.Distribution? {
        UsageStatistics.Distribution(cycles.compactMap(\.minutesToLimit).map(Double.init))
    }

    static let minimumSamples = 3
    static let minimumMinutes = 30.0

    /// Cycles resetting in [start, end + 5 h) with at least 3 readings spanning 30 minutes or more, and rising use.
    static func make(samples: [QuotaSample], scope: UsageScope, start: Date, end: Date) -> QuotaBurn {
        let last = end.addingTimeInterval(5 * 3600)
        let groups = Dictionary(grouping: samples.filter { scope.includesQuota($0) && $0.resetsAt >= start && $0.resetsAt < last }) {
            "\($0.plan)|\($0.resetsAt.timeIntervalSince1970)"
        }
        var burn = QuotaBurn()
        for group in groups.values {
            let sorted = group.sorted { $0.minutes < $1.minutes }
            guard sorted.count >= minimumSamples, let first = sorted.first, let final = sorted.last,
                  final.minutes - first.minutes >= minimumMinutes, final.used > first.used else { continue }
            let rate = (final.used - first.used) / (final.minutes - first.minutes) * 60
            let full = sorted.first { $0.used >= LimitWindow.usedUpAt }
            burn.cycles.append(Cycle(plan: first.plan, resetsAt: first.resetsAt, ratePerHour: rate,
                                     reachedLimit: full != nil, minutesToLimit: full.map { Int($0.minutes.rounded()) }))
        }
        burn.cycles.sort { ($0.resetsAt, $0.plan) < ($1.resetsAt, $1.plan) }
        return burn
    }
}
