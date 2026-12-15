import SwiftUI

private func shortDay(_ date: Date) -> String {
    date.formatted(.dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
}

struct DashboardSummary: View {
    let period: DashboardPeriod
    let bakery: Bool
    let hideCosts: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Tablecloth.key) private var cloth = Tablecloth.plain
    private static let nom = Bundle.main.url(forResource: "ShopkeeperTray", withExtension: "webp")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        let selected = period.day(choices.day)
        let week = period.week(containing: choices.day)
        let today = AppCalendar.current.isDateInToday(choices.day)
        let title = today ? AppLanguage.current.text("Today") : shortDay(choices.day)
        let weekTitle = today ? AppLanguage.current.text("This week") : AppLanguage.current.text("That week")
        let active = period.days.filter { $0.replies > 0 }.count
        HStack(spacing: 18) {
            metric(title, selected.total, selected.replies)
            Divider().frame(height: 62)
            metric(weekTitle, week.total, week.replies)
                .help(shortDay(week.start) + " – " + shortDay(week.end.addingTimeInterval(-1)))
            Divider().frame(height: 62)
            VStack(alignment: .leading, spacing: 9) {
                Text(AppLanguage.current.format("%ld active days out of 30", active))
                    .font(.callout.weight(.medium)).fixedSize()
                Button {
                    choices.navigate(.report(choices.day))
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text")
                        if choices.scope == .all {
                            Text("Weekly report")
                        } else {
                            Text("Weekly report (all)")
                        }
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .font(.callout.weight(.semibold)).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.primary.opacity(0.075), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("View this week for all accounts")
            }
            .frame(minWidth: 166, maxWidth: .infinity, alignment: .leading)
            if bakery, let nom = Self.nom {
                Image(nsImage: nom).resizable().scaledToFit().frame(width: 94, height: 94)
                    .offset(y: 4).accessibilityHidden(true)
            }
        }
        .padding(.leading, 21).padding(.trailing, bakery ? 12 : 20)
        .frame(height: bakery ? 108 : 98)
        .background(alignment: .bottom) {
            if bakery {
                if cloth.patterned { BiscuitTablecloth(style: cloth).frame(height: 9) }
                else { cloth.palette(cloth.panelScheme(scheme)).codex.opacity(0.38).frame(height: 5) }
            }
        }
        .background(bakery ? cloth.palette(cloth.panelScheme(scheme)).background : Color.primary.opacity(0.045))
        .environment(\.colorScheme, bakery ? cloth.panelScheme(scheme) : scheme)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.055)))
    }

    private func metric(_ label: String, _ value: Bucket, _ replies: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Text(hideCosts ? Fmt.tokenCount(value.tokens) : Fmt.usd(value.cost))
                .font(.system(size: 25, weight: .semibold, design: bakery ? .serif : .default))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            let count = AppLanguage.current.format("%@ replies", replies.formatted())
            Text(hideCosts ? count : Fmt.tokenCount(value.tokens) + "  ·  " + count)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, bakery ? 6 : 0)
    }
}

struct DashboardQuotas: View {
    let scope: UsageScope
    let palette: MenuPalette
    @EnvironmentObject private var model: AppModel

    @EnvironmentObject private var choices: UsageWindowChoices

    private struct Account: Identifiable {
        let scope: UsageScope
        let id: String
        let title: String
        let windows: [LimitWindow]
        let updated: Date
        let stale: Bool
        let staleTarget: Provider
        let hasHistory: Bool
        let tint: Color
    }

    private func matches(_ provider: Provider, _ key: String) -> Bool {
        switch scope {
        case .all: true
        case .codex: provider == .codex
        case .claude: provider == .claude
        case .workBuddy: provider == .workBuddy
        case .antigravity: provider == .antigravity
        case .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: false
        case .account(let selected): selected == key
        }
    }

    private var accounts: [Account] {
        let codex = model.codexLimits.filter { matches(.codex, $0.plan) }.map {
            Account(scope: .account($0.plan), id: "codex:" + $0.plan, title: "Codex · " + AccountNames.codex($0.plan),
                    windows: [$0.primary, $0.secondary].compactMap { $0 }, updated: $0.observedAt,
                    stale: false, staleTarget: .codex, hasHistory: true, tint: palette.codex)
        }
        let claude = model.claudeAccounts.filter { matches(.claude, $0.account) }.map {
            Account(scope: model.claudeAccounts.count > 1 ? .account($0.account) : .claude, id: "claude:" + $0.account, title: model.claudeName($0),
                    windows: $0.windows, updated: $0.updatedAt, stale: model.claudeStale($0) != nil,
                    staleTarget: .claude, hasHistory: true, tint: palette.claude)
        }
        let antigravity: [Account] = if let ag = model.antigravityLimits, matches(.antigravity, AntigravityScanState.account) {
            [Account(scope: .antigravity, id: "antigravity", title: ag.plan.map { "Antigravity · \($0)" } ?? "Antigravity",
                     windows: ag.flatWindows, updated: ag.updatedAt, stale: model.antigravityStale(ag) != nil,
                     staleTarget: .antigravity, hasHistory: true, tint: palette.antigravity)]
        } else {
            []
        }
        return (codex + claude + antigravity).filter { !$0.windows.isEmpty }
    }

    var body: some View {
        let rows = accounts
        if rows.isEmpty {
            HStack {
                Text("No limits reported for this selection.").foregroundStyle(.secondary)
                Spacer()
                Button("Accounts") {
                    choices.navigate(.page(.accounts))
                }
            }.font(.callout).padding(12)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                     count: min(2, rows.count)), spacing: 12) {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Circle().fill(row.tint).frame(width: 8, height: 8)
                            Text(verbatim: row.title).font(.headline).lineLimit(1)
                            Spacer()
                            if row.stale {
                                Button { choices.navigate(.accounts(row.staleTarget)) } label: { StaleMark() }
                                    .buttonStyle(.plain)
                                    .help(row.staleTarget == .antigravity ? "Check Antigravity limits" : "Check Claude limits")
                            }
                            Text(Fmt.ago(row.updated)).font(.caption).foregroundStyle(.secondary)
                                .help("Last quota update from this account")
                            if row.hasHistory {
                                Button { choices.navigate(.quotaHistory(row.scope)) } label: {
                                    Image(systemName: "chart.bar").frame(width: 20, height: 16)
                                }
                                .buttonStyle(.plain).help("Quota history").accessibilityLabel("Quota history")
                            }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top),
                                                 count: min(row.windows.count, 2)), spacing: 8) {
                            ForEach(row.windows.indices, id: \.self) { i in
                                UsageBar(window: row.windows[i], tint: row.tint, compact: true)
                            }
                        }
                    }
                    .padding(14)
                    .background(row.tint.opacity(0.085), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(row.tint.opacity(0.16)))
                }
            }
        }
    }
}

/// The 30 bars are buttons. Even a day with zero usage has a full-height target.
struct DashboardTrend: View {
    let days: [DashboardPeriod.Day]
    let palette: MenuPalette
    let hideCosts: Bool
    @EnvironmentObject private var choices: UsageWindowChoices
    @State private var hovered: Date?

    private func amount(_ bucket: Bucket) -> Double { hideCosts ? Double(bucket.tokens) : bucket.cost }
    private func value(_ bucket: Bucket) -> String {
        hideCosts ? Fmt.tokenCount(bucket.tokens) : Fmt.usd(bucket.cost)
    }

    var body: some View {
        let peak = days.map { amount($0.total) }.max() ?? 0
        let focus = days.first { $0.id == (hovered ?? choices.day) }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(hideCosts ? "Daily tokens" : "Daily estimated cost").font(.headline)
                Text("30 days · Click a day").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let focus {
                    Text(shortDay(focus.id)).foregroundStyle(.secondary)
                    ForEach(Provider.allCases.filter { provider in days.contains { $0.bucket(provider).tokens > 0 } }, id: \.self) { provider in
                        legend(provider.rawValue, palette.tint(provider), focus.bucket(provider))
                    }
                }
            }.font(.caption.monospacedDigit()).lineLimit(1)
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing) {
                    Text(hideCosts ? Fmt.tokens(Int(peak)) : Fmt.usd(peak))
                    Spacer()
                    Text("0")
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(height: 94)
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        column(day, peak: peak, label: index % 7 == 1 || index == 29)
                    }
                }
                .background(alignment: .top) {
                    VStack(spacing: 0) {
                        Divider()
                        Spacer()
                        Divider()
                        Spacer()
                        Divider()
                    }.frame(height: 94).opacity(0.55)
                }
            }
            let unpriced = days.reduce(0) { $0 + $1.unpricedTokens }
            if !hideCosts && unpriced > 0 {
                Text(AppLanguage.current.format("%@ tokens from models with no price are counted as $0.", Fmt.tokens(unpriced)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private func legend(_ provider: String, _ tint: Color, _ bucket: Bucket) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(verbatim: provider + "  " + value(bucket))
        }
    }

    private func column(_ day: DashboardPeriod.Day, peak: Double, label: Bool) -> some View {
        let selected = choices.day == day.id
        let scale = peak > 0 ? 90 / peak : 0
        let text = shortDay(day.id) + " · " + value(day.total)
        return Button { choices.selectDay(day.id) } label: {
            VStack(spacing: 6) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        ForEach(Array(Provider.allCases.reversed()), id: \.self) { provider in
                            Rectangle().fill(palette.tint(provider)).frame(height: amount(day.bucket(provider)) * scale)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(.horizontal, 3)
                }
                .frame(height: 94)
                .background((selected ? palette.codex : Color.primary).opacity(selected ? 0.14 : (hovered == day.id ? 0.07 : 0)),
                            in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? palette.codex : .clear))
                Color.clear.frame(height: 14).overlay {
                    if label {
                        Text(shortDay(day.id)).font(.caption2).foregroundStyle(.secondary).fixedSize()
                            .offset(x: day.id == days.last?.id ? -11 : 0)
                    }
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(text)
        .accessibilityHint("Show this day’s usage")
        .onHover { over in
            if over { hovered = day.id } else if hovered == day.id { hovered = nil }
        }
    }
}
