import Charts
import SwiftUI

/// A collapsed card whose content is only built while it is open.
struct AnalysisDisclosure<Content: View>: View {
    let title: String
    let icon: String
    let content: () -> Content
    @State private var expanded = false

    init(_ title: String, icon: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded { content().padding(.top, 10) }
        } label: {
            Label(AppLanguage.current.text(title), systemImage: icon).font(.headline)
        }
        .modifier(CardBackground())
    }
}

enum UsageCostGroups {
    struct Group: Hashable {
        let provider: Provider
        let account: String
        let model: String

        init(_ entry: UsageEntry) {
            provider = entry.provider
            account = entry.account
            model = ModelBreakdown.hides(entry) ? "" : entry.model
        }

        var title: String { model.isEmpty ? label : "\(model) · \(label)" }

        var label: String {
            switch provider {
            case .codex: return "Codex · " + AccountNames.codex(account)
            case .claude: return ClaudeAccounts.hasSeveral ? "Claude Code · " + AccountNames.claude(account) : "Claude Code"
            case .workBuddy, .antigravity, .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: return provider.displayName
            }
        }
    }

    static func totals(_ entries: [UsageEntry], prices: [String: Price]) -> [Group: [Double]] {
        var result: [Group: [Double]] = [:]
        for entry in entries {
            guard let costs = Pricing.components(entry, table: prices) else { continue }
            let group = Group(entry)
            if result[group] == nil { result[group] = Array(repeating: 0, count: costs.count) }
            for index in costs.indices { result[group]![index] += costs[index] }
        }
        return result
    }

    /// Token counts per group and kind, for every entry (priced or not).
    static func tokenTotals(_ entries: [UsageEntry]) -> [Group: [Double]] {
        var result: [Group: [Double]] = [:]
        for entry in entries {
            let tokens = TokenKind.allCases.map { Double($0.tokens(in: entry)) }
            let group = Group(entry)
            if result[group] == nil { result[group] = Array(repeating: 0, count: tokens.count) }
            for index in tokens.indices { result[group]![index] += tokens[index] }
        }
        return result
    }

    static func total(_ groups: [Group: [Double]]) -> [Double] {
        var result = Array(repeating: 0.0, count: TokenKind.allCases.count)
        for costs in groups.values {
            for index in costs.indices { result[index] += costs[index] }
        }
        return result
    }
}

/// Cost by token kind in one period against the period before, as a waterfall.
struct CostWaterfall: View {
    let recent: [UsageEntry]
    let prior: [UsageEntry]
    let start: Date          // the prior period's first day
    let split: Date          // the recent period's first day
    let end: Date
    let days: Int
    let covered: Bool        // the history in scope reaches back to `start`
    let prices: [String: Price]
    var byTokens = false
    @State private var selected = TokenKind.cacheRead

    private func buckets(before: [UsageCostGroups.Group: [Double]],
                         after: [UsageCostGroups.Group: [Double]]) -> [(String, Double, Double)] {
        let before = UsageCostGroups.total(before)
        let after = UsageCostGroups.total(after)
        var level = before.reduce(0, +)
        var rows = [(AppLanguage.current.text("Prior"), 0.0, level)]
        for (index, kind) in TokenKind.allCases.enumerated() {
            let next = level + (after[index] - before[index])
            rows.append((AppLanguage.current.text(kind.axisName), level, next))
            level = next
        }
        rows.append((AppLanguage.current.text("Latest"), 0, after.reduce(0, +)))
        return rows
    }

    var body: some View {
        let before = byTokens ? UsageCostGroups.tokenTotals(prior) : UsageCostGroups.totals(prior, prices: prices)
        let after = byTokens ? UsageCostGroups.tokenTotals(recent) : UsageCostGroups.totals(recent, prices: prices)
        let rows = buckets(before: before, after: after)
        let delta = (rows.last?.2 ?? 0) - (rows.first?.2 ?? 0)
        VStack(alignment: .leading, spacing: 9) {
            if covered {
                LabeledContent(AppLanguage.current.format("%@ vs %@", dates(start, split), dates(split, end)),
                               value: signed(delta))
                    .font(.caption).foregroundStyle(.secondary)
                Chart(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    let total = index == 0 || index == rows.count - 1
                    BarMark(x: .value("Component", row.0),
                            yStart: .value("From", min(row.1, row.2)),
                            yEnd: .value("To", max(row.1, row.2)))
                        .foregroundStyle(total ? Color.secondary : (row.2 >= row.1 ? Color.red.opacity(0.7) : Color.green.opacity(0.7)))
                        .accessibilityLabel(index > 0 && index <= TokenKind.allCases.count
                                            ? AppLanguage.current.text(TokenKind.allCases[index - 1].rawValue) : row.0)
                        .accessibilityValue(byTokens
                                            ? AppLanguage.current.format("%@ tokens", Fmt.tokens(Int(total ? row.2 : row.2 - row.1)))
                                            : (total ? row.2 : row.2 - row.1).formatted(.currency(code: "USD")))
                }
                .chartXScale(domain: rows.map(\.0))
                .chartYAxis {
                    AxisMarks { value in
                        if byTokens {
                            AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.tokens(Int(v))) } }
                        } else {
                            AxisValueLabel(format: .currency(code: "USD"))
                        }
                    }
                }
                .frame(height: 150)
                HStack(spacing: 12) {
                    legend(Color.red.opacity(0.7), "Increase")
                    legend(Color.green.opacity(0.7), "Decrease")
                }
                .font(.caption).foregroundStyle(.secondary)
                Picker("Break down change in", selection: $selected) {
                    ForEach(TokenKind.allCases, id: \.self) { Text(AppLanguage.current.text($0.rawValue)).tag($0) }
                }
                contributors(before: before, after: after)
            } else {
                Text(AppLanguage.current.format("This comparison needs %ld complete days of history for this selection.", days * 2))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(AppLanguage.current.text(title))
        }
    }

    private func signed(_ delta: Double) -> String {
        byTokens ? Fmt.signedTokens(Int(delta)) : delta.formatted(.currency(code: "USD").sign(strategy: .always()))
    }

    private func dates(_ start: Date, _ end: Date) -> String {
        let last = AppCalendar.current.date(byAdding: .day, value: -1, to: end) ?? end
        return "\(start.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day()))–\(last.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day()))"
    }

    private func contributors(before prior: [UsageCostGroups.Group: [Double]],
                              after recent: [UsageCostGroups.Group: [Double]]) -> some View {
        let index = TokenKind.allCases.firstIndex(of: selected) ?? 0
        let changes = Set(prior.keys).union(recent.keys).map { group in
            (group, (recent[group]?[index] ?? 0) - (prior[group]?[index] ?? 0))
        }.filter { abs($0.1) >= (byTokens ? 1 : 0.005) }.sorted { abs($0.1) > abs($1.1) }   // any token, or one cent
        return VStack(alignment: .leading, spacing: 5) {
            if changes.isEmpty {
                if byTokens {
                    Text("No model's token use changed.").foregroundStyle(.secondary)
                } else {
                    Text("No model changed by at least one cent.").foregroundStyle(.secondary)
                }
            }
            ForEach(changes, id: \.0) { group, delta in
                LabeledContent(group.title,
                               value: signed(delta))
            }
        }.font(.caption)
    }
}

struct CostConcentration: View {
    struct Point: Identifiable {
        let responseShare: Double
        let costShare: Double
        var id: Double { responseShare }
    }

    /// Fewer priced responses than this make "the top 10%" a handful of replies.
    static let minimumResponses = 20

    let entries: [UsageEntry]
    let prices: [String: Price]
    var byTokens = false

    var body: some View {
        // In token mode `cost` holds the entry's tokens, and every entry counts.
        let priced: [(entry: UsageEntry, cost: Double)] = byTokens
            ? entries.map { ($0, Double($0.totalTokens)) }
            : entries.compactMap { entry in
                guard let cost = Pricing.cost(entry, table: prices) else { return nil }
                return (entry, cost)
            }
        let ranked = priced.sorted { first, second in
            if first.cost != second.cost { return first.cost > second.cost }
            return first.entry.date < second.entry.date
        }
        let n = ranked.count
        let cost = ranked.reduce(0) { $0 + $1.1 }
        if cost <= 0 {
            if byTokens {
                Text("No tokens in this period.").foregroundStyle(.secondary)
            } else {
                Text("No priced spend in this period.").foregroundStyle(.secondary)
            }
        } else if n < Self.minimumResponses {
            Text("Too few responses to compare.").foregroundStyle(.secondary)
        } else {
            let topCount = (n + 9) / 10
            let top = Array(ranked.prefix(topCount))
            let share = top.reduce(0) { $0 + $1.1 } / cost
            let groups = byTokens ? UsageCostGroups.tokenTotals(top.map(\.0)) : UsageCostGroups.totals(top.map(\.0), prices: prices)
            let rankLabel: LocalizedStringKey = byTokens ? "Response share" : "Ranked response share"
            let shareLabel: LocalizedStringKey = byTokens ? "Token share" : "Cost share"
            let xLabel: LocalizedStringKey = byTokens ? "Responses, most tokens first" : "Responses, most expensive first"
            let yLabel: LocalizedStringKey = byTokens ? "Cumulative tokens" : "Cumulative cost"
            let list = groups.sorted { $0.value.reduce(0, +) > $1.value.reduce(0, +) }
            let shareText = share.formatted(.percent.precision(.fractionLength(1)))
            let summary = byTokens
                ? AppLanguage.current.format("The top %@ of %@ responses account for %@ of tokens.", topCount.formatted(), n.formatted(), shareText)
                : AppLanguage.current.format("The top %@ of %@ priced responses account for %@ of estimated cost.", topCount.formatted(), n.formatted(), shareText)
            VStack(alignment: .leading, spacing: 8) {
                Text(summary)
                    .font(.callout)
                Chart(curve(ranked.map(\.1), total: cost, topCount: topCount)) { point in
                    LineMark(x: .value(rankLabel, point.responseShare), y: .value(shareLabel, point.costShare))
                        .foregroundStyle(Color.indigo)
                    if point.responseShare == Double(topCount) / Double(n) {
                        PointMark(x: .value(rankLabel, point.responseShare), y: .value(shareLabel, point.costShare))
                            .foregroundStyle(Color.orange)
                    }
                }
                .chartXScale(domain: 0...1)
                .chartYScale(domain: 0...1)
                .chartXAxis { AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) { AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
                .chartYAxis { AxisMarks(values: [0.0, 0.25, 0.5, 0.75, 1.0]) { AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
                .chartXAxisLabel(xLabel)
                .chartYAxisLabel(yLabel)
                .frame(height: 160)
                Text("Top 10% breakdown").font(.subheadline.weight(.semibold))
                ForEach(list, id: \.key) { pair in
                    DisclosureGroup {
                        ForEach(Array(zip(TokenKind.allCases, pair.value)), id: \.0) { kind, amount in
                            LabeledContent(AppLanguage.current.text(kind.rawValue), value: amountText(amount))
                        }
                    } label: {
                        LabeledContent(pair.key.title, value: amountText(pair.value.reduce(0, +)))
                    }
                    .font(.caption)
                }
            }
        }
    }

    private func amountText(_ amount: Double) -> String {
        byTokens ? Fmt.tokens(Int(amount)) : Fmt.usd(amount)
    }

    private func curve(_ costs: [Double], total: Double, topCount: Int) -> [Point] {
        var points = [Point(responseShare: 0, costShare: 0)]
        var cumulative = 0.0
        let step = max(1, costs.count / 160)
        for (index, cost) in costs.enumerated() {
            let rank = index + 1
            cumulative += cost
            if rank.isMultiple(of: step) || rank == topCount || rank == costs.count {
                points.append(Point(responseShare: Double(rank) / Double(costs.count), costShare: cumulative / total))
            }
        }
        return points
    }
}

/// The Theil–Sen trend of daily cost: the median slope over all pairs of days, per week. O(days²), so it is
/// only worked out while its disclosure is open.
struct DailyCostTrend: View {
    let days: [UsageStatistics.Day]
    var byTokens = false

    var body: some View {
        if let trend = UsageStatistics(days: days).weeklyTrend(tokens: byTokens) {
            LabeledContent {
                Text(AppLanguage.current.format("%@ / week", byTokens ? Fmt.signedTokens(Int(trend.rounded()))
                                                                      : trend.formatted(.currency(code: "USD").sign(strategy: .always()))))
                    .monospacedDigit()
            } label: {
                Text("Theil–Sen trend · historical estimate").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("The trend needs at least 14 days in the range.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Daily cost by weekday: each day as a dot, the median as a diamond, the middle 50% as a band.
struct WeekdayCostDistribution: View {
    let days: [UsageStatistics.Day]
    var byTokens = false

    var body: some View {
        let valueLabel: LocalizedStringKey = byTokens ? "Tokens" : "USD"
        let calendar = AppCalendar.current
        let groups = Dictionary(grouping: days) { calendar.component(.weekday, from: $0.date) }
        let weekdayOrder = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        let labels = Dictionary(uniqueKeysWithValues: weekdayOrder.map { weekday in
            let name = AppLanguage.calendar.shortWeekdaySymbols[weekday - 1]
            return (weekday, name + " · " + AppLanguage.current.format("%ld days", groups[weekday]?.count ?? 0))
        })
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(weekdayOrder, id: \.self) { weekday in
                    let observations = groups[weekday, default: []]
                    if let label = labels[weekday],
                       let stats = UsageStatistics.Distribution(observations.map { $0.value(tokens: byTokens) }) {
                        if stats.count >= 4 {
                            BarMark(xStart: .value("25th percentile", stats.lowerQuartile),
                                    xEnd: .value("75th percentile", stats.upperQuartile),
                                    y: .value("Weekday", label), height: .fixed(10))
                                .foregroundStyle(Color.teal.opacity(0.4))
                        }
                        ForEach(observations) { day in
                            PointMark(x: .value(valueLabel, day.value(tokens: byTokens)), y: .value("Weekday", label))
                                .foregroundStyle(Color.secondary.opacity(0.35))
                                .symbolSize(14)
                        }
                        PointMark(x: .value("Median", stats.median), y: .value("Weekday", label))
                            .symbol(.diamond)
                            .symbolSize(45)
                            .foregroundStyle(Color.indigo)
                    }
                }
            }
            .chartYScale(domain: weekdayOrder.compactMap { labels[$0] })
            .chartXAxis {
                AxisMarks { value in
                    if byTokens {
                        AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.tokens(Int(v))) } }
                    } else {
                        AxisValueLabel(format: .currency(code: "USD"))
                    }
                }
            }
            .frame(height: 188)
            Text("Dots show individual days, diamonds show medians. Shaded bands show the middle 50% when a weekday has at least 4 observations.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
