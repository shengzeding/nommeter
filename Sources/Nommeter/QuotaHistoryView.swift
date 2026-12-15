import Charts
import SwiftUI

struct QuotaHistoryView: View {
    let samples: [QuotaSample]
    /// The picker lists cycles resetting in [start, end + 5 h), as the burn summary counts them.
    let start: Date
    let end: Date
    @State private var account: String?
    @State private var cycle: Date?

    var body: some View {
        let last = end.addingTimeInterval(5 * 3600)
        let inRange = samples.filter { $0.resetsAt >= start && $0.resetsAt < last }
        let plans = Set(inRange.map(\.plan)).sorted()
        let newest = inRange.max { $0.observedAt < $1.observedAt }?.plan
        let plan = plans.contains(account ?? "") ? account : newest
        let cycles = Dictionary(grouping: inRange.filter { $0.plan == plan }, by: \.resetsAt)
        let resets = cycles.keys.sorted(by: >)
        let selected = cycle.flatMap { cycles[$0] == nil ? nil : $0 } ?? resets.first

        VStack(alignment: .leading, spacing: 10) {
            if let selected, let observed = cycles[selected] {
                HStack {
                    Picker("Account", selection: Binding(get: { plan }, set: { account = $0; cycle = nil })) {
                        ForEach(plans, id: \.self) { plan in
                            Text(AntigravityLimits.isLimit(plan)
                                 ? AntigravityLimits.displayName(for: plan)
                                 : ClaudeAccounts.isClaudeLimit(plan)
                                 ? (ClaudeAccounts.hasSeveral ? "Claude Code · " + AccountNames.claude(plan == "claude" ? ClaudeAccounts.key + "#1" : plan) : "Claude Code")
                                 : "Codex · " + AccountNames.codex(plan))
                                .tag(Optional(plan))
                        }
                    }
                    Picker("Cycle", selection: Binding(get: { cycle }, set: { cycle = $0 })) {
                        Text("Latest").tag(nil as Date?)
                        ForEach(resets, id: \.self) { reset in
                            Text(reset.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day().hour().minute()))
                                .tag(Optional(reset))
                        }
                    }
                }
                Text(AppLanguage.current.format("Resets %@ · %ld observed time bins", selected.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day().hour().minute()), observed.count))
                    .font(.caption).foregroundStyle(.secondary)
                quotaChart(observed, earlier: samples.filter { $0.plan == plan && $0.resetsAt < selected })
            } else {
                Text("Waiting for a recorded 5-hour quota snapshot.").foregroundStyle(.secondary)
            }
        }
    }

    private func quotaChart(_ observed: [QuotaSample], earlier: [QuotaSample]) -> some View {
        let bins = Dictionary(grouping: earlier, by: \.bucket)
        let comparable = Set(earlier.map(\.resetsAt)).count
        let bands = bins.keys.sorted().compactMap { bucket -> (Int, UsageStatistics.Distribution)? in
            guard let stats = UsageStatistics.Distribution(bins[bucket, default: []].map(\.used)),
                  stats.count >= 4 else { return nil }
            return (bucket, stats)
        }
        return VStack(alignment: .leading, spacing: 7) {
            Chart {
                ForEach(bands, id: \.0) { band in
                    RectangleMark(xStart: .value("Minutes", band.0 * 5),
                                  xEnd: .value("Minutes", band.0 * 5 + 5),
                                  yStart: .value("25th percentile", band.1.lowerQuartile),
                                  yEnd: .value("75th percentile", band.1.upperQuartile))
                        .foregroundStyle(Color.teal.opacity(0.25))
                    PointMark(x: .value("Minutes", Double(band.0) * 5 + 2.5),
                              y: .value("Median used", band.1.median))
                        .foregroundStyle(Color.teal)
                        .symbolSize(10)
                        .accessibilityValue(AppLanguage.current.format("%@%% used · %ld prior cycles", band.1.median.formatted(), band.1.count))
                }
                ForEach(observed, id: \.observedAt) { sample in
                    PointMark(x: .value("Minutes", sample.minutes), y: .value("Used", sample.used))
                        .foregroundStyle(Color.indigo)
                        .symbolSize(28)
                }
            }
            .chartXScale(domain: 0...300)
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: [0, 60, 120, 180, 240, 300]) { value in
                    if let minutes = value.as(Int.self) { AxisValueLabel(AppLanguage.current.format("%ldh", minutes / 60)) }
                }
            }
            .chartYAxis {
                AxisMarks(values: [0, 25, 50, 75, 100]) { value in
                    if let used = value.as(Int.self) { AxisValueLabel("\(used)%") }
                }
            }
            .frame(height: 160)
            Text(bands.isEmpty
                 ? AppLanguage.current.format("Dots show observed usage. No time bin has 4 comparable earlier cycles yet (%ld earlier cycles recorded).", comparable)
                 : AppLanguage.current.text("Indigo dots show observed usage. Teal shows the median and middle 50% where at least 4 earlier cycles were observed."))
            Text("Missing observations are left blank. Local history covers up to 90 days.")
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}
