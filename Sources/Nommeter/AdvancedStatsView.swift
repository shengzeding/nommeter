import Charts
import SwiftUI

/// The Advanced stats page: complete days through yesterday, for a range and a scope. Every figure comes
/// from AppModel.advancedStats, worked out once per scan, scope, range and day.
struct AdvancedStatsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices

    var body: some View {
        let scope = choices.scope
        let range = choices.range
        let stats = model.advancedStats(scope: scope, range: range)
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                header(stats.window).id("range")
                if stats.isEmpty {
                    ContentUnavailableView(
                        model.result == nil ? AppLanguage.current.text("Reading local logs…")
                            : AppLanguage.current.text("No recorded usage in the completed days"),
                        systemImage: "chart.bar",
                        description: model.result == nil ? nil : Text("Today’s activity appears here tomorrow. Try a wider range or another account.")
                    ).frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    GlanceCard(stats: stats, range: range).id("glance")
                    CostTrendCard(stats: stats).id("trend")
                    ActiveHoursCard(heatmap: stats.heatmap).id("hours")
                    ModelsCard(stats: stats).id("models")
                    CacheCard(cache: stats.cache).id("cache")
                    if scope.showsLimits {
                        let quota = model.quotaWindow(range)
                        QuotaBurnCard(burn: model.quotaBurn(scope: scope, range: range)).id("quota")
                        AnalysisDisclosure("Cycle detail", icon: "gauge.with.dots.needle.67percent") {
                            QuotaHistoryView(samples: (model.result?.quotaSamples ?? []).filter(scope.includesQuota),
                                             start: quota.start, end: quota.end)
                        }
                    }
                    CostDetails(stats: stats, range: range, prices: model.prices).id("cost")
                }
            }
            .scrollTargetLayout()
            .padding()
        }
        .scrollPosition(id: $choices.statsPosition)
    }

    private func header(_ window: AdvancedStats.Window) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Range", selection: $choices.range) {
                    ForEach([CostRange.week, .month, .all]) { Text(AppLanguage.current.text($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
                Spacer()
                ScopePicker(selection: $choices.scope)
            }
            if window.days > 0 {
                let last = AppCalendar.current.date(byAdding: .day, value: -1, to: window.end) ?? window.end
                Text(AppLanguage.current.format("Through yesterday · %@ – %@", AdvancedText.day(window.start), AdvancedText.day(last)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Formatting shared by the page's sections.
private enum AdvancedText {
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
    }

    static func percent(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.percent.precision(.fractionLength(digits)))
    }

    /// Signed, rounded like every other amount on the page (Fmt.usd drops cents from $1,000 up).
    static func signedUSD(_ value: Double) -> String {
        (value < 0 ? "−" : "+") + Fmt.usd(abs(value))
    }

    static func hour(_ hour: Int) -> String { String(format: "%02ld:00", hour) }
}

/// A section title in the page's one style.
private struct SectionTitle: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View { Text(AppLanguage.current.text(key)).font(.headline) }
}

private struct Tile: View {
    let title: String
    let value: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppLanguage.current.text(title)).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: 1. At a glance

private struct GlanceCard: View {
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    let stats: AdvancedStats
    let range: CostRange

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle("At a glance")
                Spacer()
                if let days = range.days {
                    Group {
                        if hideCosts, let previous = stats.previousTokens {
                            let delta = stats.tokens - previous
                            Text(AppLanguage.current.format("vs previous %ld days: %@ (%@)", days, Fmt.signedTokens(delta),
                                                            previous > 0 ? (Double(delta) / Double(previous)).formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
                                                                         : "—"))
                        } else if !hideCosts, let previous = stats.previousCost {
                            let delta = stats.pricedCost - previous
                            Text(AppLanguage.current.format("vs previous %ld days: %@ (%@)", days, AdvancedText.signedUSD(delta),
                                                            previous > 0 ? (delta / previous).formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
                                                                         : "—"))
                        } else {
                            Text(AppLanguage.current.format("No recorded usage in the previous %ld days.", days))
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack(alignment: .top, spacing: 12) {
                // Hidden costs: the tokens are already in the line below, so the Cost tile just goes.
                if !hideCosts { Tile(title: "Cost", value: Fmt.usd(stats.pricedCost)) }
                Tile(title: "Active days", value: AppLanguage.current.format("%ld of %ld days", stats.activeDays, stats.window.days))
                if hideCosts {
                    Tile(title: "Tokens per active day", value: stats.tokensPerActiveDay.map(Fmt.tokens) ?? "—")
                } else {
                    Tile(title: "Cost per active day", value: stats.costPerActiveDay.map(Fmt.usd) ?? "—")
                }
                Tile(title: "Longest streak", value: AppLanguage.current.format("%ld days", stats.longestStreak?.days ?? 0),
                     detail: AppLanguage.current.format("Current streak: %ld days", stats.currentStreak))
                    .help(stats.longestStreak.map { "\(AdvancedText.day($0.start)) – \(AdvancedText.day($0.end))" } ?? "")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(AppLanguage.current.format("%@ responses · %@ tokens", stats.responses.formatted(), Fmt.tokens(stats.tokens)))
                    .foregroundStyle(.secondary)
                if stats.unpricedTokens > 0 && !hideCosts {
                    Text(AppLanguage.current.format("%@ tokens from models with no price are counted as $0.", Fmt.tokens(stats.unpricedTokens)))
                        .foregroundStyle(.orange)
                        .help(stats.unpricedModels.joined(separator: ", "))
                }
                Text("Streaks count all recorded history, not only this range.").foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .modifier(CardBackground())
    }
}

// MARK: 2. Daily cost

private struct CostTrendCard: View {
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @Environment(\.colorScheme) private var scheme
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    let stats: AdvancedStats

    var body: some View {
        let palette = (skin == .biscuitJournal ? MenuSkin.biscuitJournal : .system).palette(scheme)
        let values = Provider.allCases.map { provider in
            hideCosts ? Double(stats.providerTokens[provider] ?? 0) : stats.providerCost[provider] ?? 0
        }
        let total = values.reduce(0, +)
        let unit: Calendar.Component = stats.weekly ? .weekOfYear : .day
        let measure = hideCosts ? "Tokens" : "USD"
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(hideCosts ? "Daily tokens" : "Daily cost")
            if values.filter({ $0 > 0 }).count > 1 {
                let shares = zip(Provider.allCases, values).compactMap { provider, amount in
                    amount > 0 ? provider.displayName + " " + AdvancedText.percent(amount / total) : nil
                }
                Text(verbatim: shares.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(stats.periods) { row in
                    BarMark(x: .value("Day", row.start, unit: unit), y: .value(measure, hideCosts ? Double(row.tokens) : row.cost))
                        .foregroundStyle(by: .value("Provider", row.provider.rawValue))
                        .opacity(stats.partialWeeks.contains(row.start) ? 0.45 : 1)
                        .accessibilityValue(hideCosts ? Fmt.tokens(row.tokens) : Fmt.usd(row.cost))
                }
                if !stats.weekly {
                    ForEach(stats.days.filter { $0.mean(tokens: hideCosts) != nil }) { day in
                        LineMark(x: .value("Day", day.date, unit: .day), y: .value(measure, day.mean(tokens: hideCosts) ?? 0),
                                 series: .value("Series", "mean"))
                            .foregroundStyle(Color.primary.opacity(0.6))
                    }
                }
            }
            .chartForegroundStyleScale(domain: palette.chartScale(stats.periods.map(\.provider)).domain, range: palette.chartScale(stats.periods.map(\.provider)).range)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) {
                    if stats.weekly {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).year(.twoDigits))
                    } else {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
                    }
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    if hideCosts {
                        AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.tokens(Int(v))) } }
                    } else {
                        AxisValueLabel(format: .currency(code: "USD"))
                    }
                }
            }
            .frame(height: 175)
            HStack(spacing: 12) {
                if stats.weekly {
                    if stats.partialWeeks.isEmpty { Text("Weekly totals") } else { Text("Weekly totals · faded weeks are partial") }
                } else if stats.days.contains(where: { $0.mean(tokens: hideCosts) != nil }) {
                    HStack(spacing: 4) {
                        Capsule().fill(Color.primary.opacity(0.6)).frame(width: 14, height: 2)
                        Text("7-day average")
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary)

        }
        .modifier(CardBackground())
    }
}

// MARK: 3. Active hours

private struct ActiveHoursCard: View {
    private enum Measure: String, CaseIterable {
        case share = "Active share"
        case responses = "Responses per hour"
    }

    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @Environment(\.colorScheme) private var scheme
    private var heat: Color {
        skin == .biscuitJournal ? ActivityCalendar.caramel(scheme) : .teal
    }
    let heatmap: AdvancedStats.Heatmap
    @State private var measure = Measure.share

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Active hours")
            if heatmap.hasSingleReplies {
                grid
            } else {
                Text("No single-response records in this period.").font(.callout).foregroundStyle(.secondary)
            }
            Text("Local time, from single responses. Records older than 400 days are kept as daily totals and are not shown here.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .modifier(CardBackground())
    }

    private func value(_ weekday: Int, _ hour: Int) -> Double? {
        measure == .share ? heatmap.activeShare(weekday, hour) : heatmap.responsesPerHour(weekday, hour)
    }

    private func label(_ value: Double) -> String {
        measure == .share ? AdvancedText.percent(value) : value.formatted(.number.precision(.fractionLength(1)))
    }

    private var grid: some View {
        let calendar = AppLanguage.calendar
        let weekdays = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        let maxValue = measure == .share ? 1 : (weekdays.flatMap { weekday in (0..<24).compactMap { value(weekday, $0) } }.max() ?? 0)
        return VStack(alignment: .leading, spacing: 7) {
            Picker("Measure", selection: $measure) {
                ForEach(Measure.allCases, id: \.self) { Text(AppLanguage.current.text($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)

            Grid(alignment: .leading, horizontalSpacing: 3, verticalSpacing: 3) {
                GridRow {
                    Color.clear.frame(width: 30, height: 12)
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hour.isMultiple(of: 4) ? hour.formatted() : "")
                            .font(.system(size: 9)).frame(maxWidth: .infinity)
                    }
                }
                ForEach(weekdays, id: \.self) { weekday in
                    GridRow {
                        Text(calendar.shortWeekdaySymbols[weekday - 1]).frame(width: 30, alignment: .leading)
                        ForEach(0..<24, id: \.self) { hour in
                            cell(weekday, hour, maxValue: maxValue, name: calendar.shortWeekdaySymbols[weekday - 1])
                        }
                    }
                }
            }
            HStack {
                Text(label(0))
                ForEach(0..<5, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == 0 ? Color.secondary.opacity(0.13) : heat.opacity(0.15 + 0.85 * Double(step) / 4))
                        .frame(width: 12, height: 9)
                }
                Text(label(maxValue))
            }
            HStack(spacing: 18) {
                if let busiest = heatmap.busiest {
                    Text(AppLanguage.current.format("Busiest time: %@ %@", calendar.weekdaySymbols[busiest.weekday - 1], AdvancedText.hour(busiest.hour)))
                }
                if let weekday = heatmap.busiestWeekday {
                    Text(AppLanguage.current.format("Most active weekday: %@", calendar.weekdaySymbols[weekday - 1]))
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func cell(_ weekday: Int, _ hour: Int, maxValue: Double, name: String) -> some View {
        let slots = heatmap.slots[weekday - 1][hour]
        let value = value(weekday, hour) ?? 0
        let fraction = maxValue > 0 ? min(value / maxValue, 1) : 0
        let help = measure == .share
            ? AppLanguage.current.format("%@ %@ · active in %ld of %ld weeks", name, AdvancedText.hour(hour), heatmap.active[weekday - 1][hour], heatmap.weeks[weekday - 1][hour])
            : AppLanguage.current.format("%@ %@ · %@ responses per hour", name, AdvancedText.hour(hour), label(value))
        return RoundedRectangle(cornerRadius: 2)
            .fill(slots == 0 ? Color.clear : fraction == 0 ? Color.secondary.opacity(0.13) : heat.opacity(0.15 + 0.85 * fraction))
            .overlay {
                if slots == 0 { RoundedRectangle(cornerRadius: 2).strokeBorder(.secondary.opacity(0.2)) }
            }
            .frame(height: 15)
            .help(slots == 0 ? "" : help)
            .accessibilityLabel(help)
            .accessibilityHidden(slots == 0)
    }
}

// MARK: 4. Models

private struct ModelsCard: View {
    static let colors: [Color] = [
        Color(red: 0.16, green: 0.57, blue: 0.56), Color(red: 0.88, green: 0.55, blue: 0.27),
        Color(red: 0.42, green: 0.50, blue: 0.69), Color(red: 0.64, green: 0.71, blue: 0.43),
        Color(red: 0.74, green: 0.42, blue: 0.46)
    ]

    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    let stats: AdvancedStats

    private func name(_ key: String) -> String {
        key == AdvancedStats.otherKey ? AppLanguage.current.text("Other") : key
    }

    var body: some View {
        let lines = hideCosts ? AdvancedStats.ModelLine.byTokens(stats.modelLines) : stats.modelLines
        // Hidden costs: stack, legend and colours follow the token order of the list, not the cost order.
        let rank = Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($1.key, $0) })
        let keys = hideCosts
            ? stats.modelKeys.filter { $0 != AdvancedStats.otherKey }.sorted { rank[$0, default: .max] < rank[$1, default: .max] }
              + stats.modelKeys.filter { $0 == AdvancedStats.otherKey }
            : stats.modelKeys
        let names = keys.map(name)
        let colors = keys.enumerated().map { index, key in
            key == AdvancedStats.otherKey ? Color.gray : Self.colors[index % Self.colors.count]
        }
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Models")
            Text("Share of responses").font(.subheadline.weight(.medium))
            Chart(stats.modelShares) { share in
                BarMark(x: .value("Period", share.period, unit: stats.modelShareUnit),
                        y: .value("Responses", share.responses), stacking: .normalized)
                    .foregroundStyle(by: .value("Model", name(share.key)))
            }
            .chartForegroundStyleScale(domain: names, range: colors)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) {
                    if stats.modelShareUnit == .month {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).year(.twoDigits))
                    } else {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
                    }
                }
            }
            // Each bar is 100%; the counts are Int, so percent marks on a normalized axis pile up at zero.
            .chartYAxis(.hidden)
            .frame(height: 150)
            Group {
                if hideCosts {
                    Text("Dated versions are grouped with their model.")
                } else {
                    Text("Dated versions are grouped with their model. Shares count responses, so unpriced models are included.")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            Divider()
            ModelLinesView(lines: lines, colors: Dictionary(zip(keys, colors), uniquingKeysWith: { first, _ in first }))
        }
        .modifier(CardBackground())
    }
}

// MARK: 5. Cache

private struct CacheCard: View {
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    let cache: AdvancedStats.CacheSavings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Cache")
            HStack(alignment: .top, spacing: 12) {
                Tile(title: "Input from cache", value: AdvancedText.percent(cache.promptShare, digits: 1))
                if hideCosts {
                    // Token counts in place of savings; a net saving has no token meaning.
                    Tile(title: "Read from cache", value: Fmt.tokens(cache.cacheReadTokens))
                    if cache.cacheWriteTokens > 0 {
                        Tile(title: "Written to cache", value: Fmt.tokens(cache.cacheWriteTokens))
                    }
                } else {
                    Tile(title: "Saved by cache reads", value: Fmt.usd(cache.gross))
                    // Only Claude writes to the cache at a premium; Codex has no cache writes.
                    if cache.writePremium > 0 {
                        Tile(title: "Extra cost of cache writes", value: Fmt.usd(cache.writePremium))
                        Tile(title: "Net savings", value: AdvancedText.signedUSD(cache.net))
                    }
                }
            }
            if !hideCosts {
                Text("Compared with paying the uncached input price for the same tokens. Unpriced models are left out.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .modifier(CardBackground())
    }
}

// MARK: 6. 5-hour quota burn

private struct QuotaBurnCard: View {
    let burn: QuotaBurn

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("5-hour quota burn")
            if let typical = burn.typical {
                HStack(alignment: .top, spacing: 12) {
                    Tile(title: "Typical burn",
                         value: AppLanguage.current.format("%@ per hour", AdvancedText.percent(typical.median / 100)),
                         detail: "\(AdvancedText.percent(typical.lowerQuartile / 100)) – \(AdvancedText.percent(typical.upperQuartile / 100))")
                    Tile(title: "Cycles that reached the limit",
                         value: AppLanguage.current.format("%ld of %ld", burn.reachedCount, typical.count))
                    Tile(title: "Median time to the limit",
                         value: burn.timeToLimit.map { Fmt.duration($0.median * 60) } ?? "—")
                }
                Text(AppLanguage.current.format("From %ld cycles with at least 3 readings over 30 minutes or more. Quota history is kept for 90 days; Claude is read once per refresh.", typical.count))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Not enough quota readings in this period.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .modifier(CardBackground())
    }
}

// MARK: 7. Cost details

/// Redraws its content only when the stats were rebuilt: an open analysis prices and sorts every response,
/// and the page redraws often (scanning, page switches) while it stays alive in the window.
/// Toggling Hide costs counts as a rebuild too.
private struct SameBuild<Content: View>: View, Equatable {
    let generation: UUID
    let tokens: Bool
    let content: () -> Content
    init(_ generation: UUID, tokens: Bool, @ViewBuilder content: @escaping () -> Content) {
        self.generation = generation
        self.tokens = tokens
        self.content = content
    }
    var body: some View { content() }
    static func == (a: Self, b: Self) -> Bool { a.generation == b.generation && a.tokens == b.tokens }
}

private struct CostDetails: View {
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    let stats: AdvancedStats
    let range: CostRange
    let prices: [String: Price]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(hideCosts ? "Token details" : "Cost details")
            AnalysisDisclosure(hideCosts ? "Token change waterfall" : "Cost change waterfall", icon: "chart.bar.xaxis") {
                VStack(alignment: .leading, spacing: 8) {
                    if range == .all {
                        Text("All compares the last 30 days with the 30 before.").font(.caption).foregroundStyle(.secondary)
                    }
                    CostWaterfall(recent: stats.comparisonRecent, prior: stats.comparisonPrior, start: stats.comparisonStart,
                                  split: stats.comparisonSplit, end: stats.window.end, days: stats.comparisonDays,
                                  covered: stats.comparisonCovered, prices: prices, byTokens: hideCosts)
                }
            }
            AnalysisDisclosure(hideCosts ? "Response token concentration" : "Response cost concentration", icon: "chart.line.uptrend.xyaxis") {
                SameBuild(stats.generation, tokens: hideCosts) {
                    CostConcentration(entries: stats.singleEntries, prices: prices, byTokens: hideCosts)
                }.equatable()
            }
            AnalysisDisclosure(hideCosts ? "Change in daily tokens" : "Change in daily cost", icon: "arrow.up.right") {
                SameBuild(stats.generation, tokens: hideCosts) { DailyCostTrend(days: stats.trendDays, byTokens: hideCosts) }.equatable()
            }
            AnalysisDisclosure(hideCosts ? "Token distribution by weekday" : "Cost distribution by weekday", icon: "calendar") {
                SameBuild(stats.generation, tokens: hideCosts) { WeekdayCostDistribution(days: stats.trendDays, byTokens: hideCosts) }.equatable()
            }
        }
    }
}
