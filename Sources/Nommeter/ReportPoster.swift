import SwiftUI

struct ReportPoster: View {
    static let width: CGFloat = 660
    let report: PeriodReport
    let bakery: Bool
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    private var ink: Color {
        bakery ? Color(red: 0.32, green: 0.21, blue: 0.13) : Color(red: 0.09, green: 0.17, blue: 0.22)
    }
    private var accent: Color {
        bakery ? Color(red: 0.65, green: 0.34, blue: 0.12) : Color(red: 0.04, green: 0.43, blue: 0.41)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            rule
            HStack(alignment: .top) {
                number(Fmt.tokens(report.totalTokens), "Tokens")
                number(report.activeDays.formatted(), "Active days")
                if !hideCosts { number(Fmt.usd(report.summary.total), "API equivalent") }
            }
            ReportTrend(report: report, tint: accent)
            highlights
            rule
            details
            if report.period == .month {
                rule
                MonthActivity(report: report, tint: accent)
            }
            if report.period == .year { AnnualActivityCalendar(report: report, bakery: bakery) }
            if bakery {
                rule
                BakeryReportFooter().foregroundStyle(accent)
            }
        }
        .padding(32)
        .frame(width: Self.width)
        .foregroundStyle(ink)
        .background {
            if bakery { ReceiptPaper().fill(Color(red: 1, green: 0.975, blue: 0.91)) }
            else { Color(red: 0.975, green: 0.985, blue: 0.985) }
        }
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(verbatim: "NOMMETER").tracking(3)
                    Text(bakery ? BakeryReportHeader.heading(report.period) : periodTitle)
                }.font(.caption.bold()).foregroundStyle(accent)
                Text(verbatim: report.title)
                    .font(.system(size: 32, weight: .bold, design: bakery ? .serif : .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(verbatim: report.coverageLabel).font(.callout).foregroundStyle(ink.opacity(0.72))
            }
            Spacer()
            if bakery { BakeryReportHeader() }
        }.frame(minHeight: 84)
    }

    private var rule: some View {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: Self.width - 64, y: 0))
        }
        .stroke(ink.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: bakery ? [4, 4] : []))
        .frame(height: 1).accessibilityHidden(true)
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let busiest = report.daily.max(by: { $0.tokens < $1.tokens }),
               let peak = report.daily.max(by: { $0.cost < $1.cost }) {
                HStack(alignment: .top) {
                    // With costs hidden the busiest day replaces the cost peak, yearly too.
                    if report.period != .year || hideCosts {
                        fact("Busiest day", busiest.date.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day()), Fmt.tokenCount(busiest.tokens))
                    }
                    if !hideCosts, peak.cost > 0 {
                        fact("Cost peak", Fmt.usd(peak.cost), peak.date.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day()))
                    }
                    if let share = report.nightShare {
                        fact("After midnight", share.formatted(.percent.precision(.fractionLength(1))), "Token share · 00:00–06:00")
                    }
                }
            }
            if hideCosts, let prior = report.previousTokens {
                Text(tokenChange(Fmt.signedTokens(report.totalTokens - prior)))
                    .font(.callout)
            } else if !hideCosts, let prior = report.previousCost {
                let delta = report.summary.total - prior
                Text(costChange(delta.formatted(.currency(code: "USD").sign(strategy: .always()))))
                    .font(.callout)
            } else {
                Text("Period comparison available when both complete periods are covered by the saved history.")
                    .font(.caption).foregroundStyle(ink.opacity(0.65))
            }
            if report.unpricedTokens > 0, !hideCosts {
                Text("Cost excludes models without a price.").font(.caption).foregroundStyle(ink.opacity(0.7))
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(modelsHeading).font(.title3.bold())
            let models = report.topModels
            let maxTokens = models.first?.tokens ?? 1
            VStack(alignment: .leading, spacing: 12) {
                ForEach(models) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(verbatim: row.key).lineLimit(1).truncationMode(.middle).font(.callout.weight(.medium))
                            Spacer()
                            Text(Fmt.tokens(row.tokens)).font(.callout.monospacedDigit())
                        }
                        GeometryReader { proxy in
                            Capsule().fill(accent.opacity(0.12))
                            Capsule().fill(accent).frame(width: proxy.size.width * Double(row.tokens) / Double(max(1, maxTokens)))
                        }.frame(height: 5)
                    }
                }
            }
            rule
            Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 9) {
                GridRow {
                    Text("Provider").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Tokens")
                    if hideCosts { Text("Token share") } else { Text("API equivalent") }
                }.font(.callout.bold()).foregroundStyle(accent)
                ForEach(Provider.allCases.filter { $0.isPrimary || report.summary.byProvider[$0] != nil }, id: \.self) { provider in
                    let bucket = report.summary.byProvider[provider] ?? Bucket()
                    GridRow {
                        Text(verbatim: provider.displayName).frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: Fmt.tokens(bucket.tokens))
                        if hideCosts {
                            Text(Double(bucket.tokens) / Double(max(1, report.totalTokens)), format: .percent.precision(.fractionLength(0)))
                        } else {
                            Text(verbatim: Fmt.usd(bucket.cost))
                        }
                    }.accessibilityElement(children: .combine)
                }
            }.font(.callout.monospacedDigit())
        }
    }

    private var periodTitle: String {
        switch report.period {
        case .week: AppLanguage.current.text("WEEKLY REPORT")
        case .month: AppLanguage.current.text("MONTHLY REPORT")
        case .year: AppLanguage.current.text("YEARLY REPORT")
        }
    }

    private var modelsHeading: String {
        switch report.period {
        case .week: AppLanguage.current.text("Models that shaped this week")
        case .month: AppLanguage.current.text("Models that shaped this month")
        case .year: AppLanguage.current.text("Models that shaped this year")
        }
    }

    private func costChange(_ delta: String) -> String {
        switch report.period {
        case .week: AppLanguage.current.format("Cost change vs previous weekly period · %@", delta)
        case .month: AppLanguage.current.format("Cost change vs previous monthly period · %@", delta)
        case .year: AppLanguage.current.format("Cost change vs previous yearly period · %@", delta)
        }
    }

    private func tokenChange(_ delta: String) -> String {
        switch report.period {
        case .week: AppLanguage.current.format("Token change vs previous weekly period · %@", delta)
        case .month: AppLanguage.current.format("Token change vs previous monthly period · %@", delta)
        case .year: AppLanguage.current.format("Token change vs previous yearly period · %@", delta)
        }
    }

    private func number(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
            Text(AppLanguage.current.text(title)).font(.caption).foregroundStyle(ink.opacity(0.65))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(AppLanguage.current.text(title)).font(.caption).foregroundStyle(accent)
            Text(value).font(.headline)
            Text(AppLanguage.current.text(detail)).font(.caption).foregroundStyle(ink.opacity(0.65))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
