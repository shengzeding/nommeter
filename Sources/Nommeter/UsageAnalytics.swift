import Charts
import SwiftUI

enum UsageScope: Hashable {
    case all, codex, claude, workBuddy, antigravity, opencode, copilot, qwen, kimi, deepSeek, gemini, cline, account(String)

    static func biscuitTin(_ snapshot: WidgetSnapshot?) -> Self {
        guard let snapshot, let account = snapshot.biscuitAccount else { return .all }
        // Model group IDs identify quota windows, not usage ledger accounts.
        if AntigravityLimits.isLimit(account.id) { return .antigravity }
        if account.id == "claude" {
            return snapshot.accounts.filter(\.isClaude).count > 1 ? .account(ClaudeAccounts.key + "#1") : .claude
        }
        return .account(account.id)
    }

    var showsLimits: Bool {
        switch self {
        case .workBuddy, .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: false
        default: true
        }
    }

    func includesQuota(_ sample: QuotaSample) -> Bool {
        switch self {
        case .all: true
        case .codex: !ClaudeAccounts.isClaudeLimit(sample.plan) && !AntigravityLimits.isLimit(sample.plan)
        case .claude: ClaudeAccounts.isClaudeLimit(sample.plan)
        case .antigravity: AntigravityLimits.isLimit(sample.plan)
        case .workBuddy, .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: false
        case .account(let key): sample.plan == (ClaudeAccounts.isClaude(key) ? ClaudeAccounts.limitID(key) : key)
        }
    }

    func includes(_ entry: UsageEntry) -> Bool {
        switch self {
        case .all: true
        case .codex: entry.provider == .codex
        case .claude: entry.provider == .claude
        case .workBuddy: entry.provider == .workBuddy
        case .antigravity: entry.provider == .antigravity
        case .opencode: entry.provider == .opencode
        case .copilot: entry.provider == .copilot
        case .qwen: entry.provider == .qwen
        case .kimi: entry.provider == .kimi
        case .deepSeek: entry.provider == .deepSeek
        case .gemini: entry.provider == .gemini
        case .cline: entry.provider == .cline
        case .account(let key): entry.account == key
        }
    }
}

/// The usage window's "Show" picker: all providers, each provider, or one account.
struct ScopePicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var selection: UsageScope

    var body: some View {
        let accounts = model.scopeAccounts()
        let codex = Set(accounts.codex + model.codexLimits.map(\.plan)).sorted()
        let claude = Set(accounts.claude + model.claudeAccounts.map(\.account)).sorted(by: ClaudeAccounts.order)
        let shown = ClaudeAccounts.hasSeveral || claude.count > 1 ? claude : []
        Picker("Show", selection: $selection) {
            Text("All providers").tag(UsageScope.all)
            Text("Codex · All accounts").tag(UsageScope.codex)
            ForEach(codex, id: \.self) { plan in
                Text(verbatim: "Codex · " + AccountNames.codex(plan)).tag(UsageScope.account(plan))
            }
            Text(verbatim: "Claude Code").tag(UsageScope.claude)
            ForEach(shown, id: \.self) { key in
                Text(verbatim: "Claude Code · " + AccountNames.claude(key)).tag(UsageScope.account(key))
            }
            if model.hasWorkBuddyUsage || selection == .workBuddy {
                Text(verbatim: "WorkBuddy").tag(UsageScope.workBuddy)
            }
            if model.hasAntigravityUsage || selection == .antigravity {
                Text(verbatim: "Antigravity").tag(UsageScope.antigravity)
            }
            if model.hasOpenCodeUsage || selection == .opencode {
                Text(verbatim: "OpenCode").tag(UsageScope.opencode)
            }
            if model.hasCopilotUsage || selection == .copilot {
                Text(verbatim: "Copilot CLI").tag(UsageScope.copilot)
            }
            if model.hasQwenUsage || selection == .qwen {
                Text(verbatim: "Qwen Code").tag(UsageScope.qwen)
            }
            if model.hasKimiUsage || selection == .kimi {
                Text(verbatim: "Kimi CLI").tag(UsageScope.kimi)
            }
            if model.hasDeepSeekUsage || selection == .deepSeek {
                Text(verbatim: "DeepSeek Harness").tag(UsageScope.deepSeek)
            }
            if model.hasGeminiUsage || selection == .gemini {
                Text(verbatim: "Gemini CLI").tag(UsageScope.gemini)
            }
            if model.hasClineUsage || selection == .cline {
                Text(verbatim: "Cline").tag(UsageScope.cline)
            }
            if case .account(let key) = selection, !codex.contains(key), !shown.contains(key) {
                Text(verbatim: AccountNames.labelled(key)).tag(selection)
            }
        }
        .lineLimit(1).frame(maxWidth: 270, alignment: .trailing)
    }
}

/// The dashboard links a calendar day to hourly and model detail in the same account scope.
struct UsageAnalytics: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @Environment(\.colorScheme) private var scheme

    private var palette: MenuPalette {
        (skin == .biscuitJournal ? MenuSkin.biscuitJournal : .system).palette(scheme)
    }

    var body: some View {
        let day = choices.day
        let scope = choices.scope
        let period = model.dashboard(ending: choices.trendEnd, scope: scope)
        let entries = period.entries(on: day)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.help("Previous day")
                    DatePicker("Date", selection: Binding(get: { day }, set: { choices.selectDay($0) }),
                               in: ...Date(), displayedComponents: .date)
                        .labelsHidden().fixedSize()
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(AppCalendar.current.isDateInToday(day)).help("Next day")
                    Button("Today") { choices.selectDay(Date()) }.disabled(AppCalendar.current.isDateInToday(day))
                    Spacer()
                    ScopePicker(selection: $choices.scope)
                }.id("day")
                if model.result == nil {
                    ProgressView("Reading local logs…").frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    if period.days.contains(where: { $0.replies > 0 }) {
                        DashboardSummary(period: period, bakery: skin == .biscuitJournal, hideCosts: hideCosts).id("summary")
                        DashboardTrend(days: period.days, palette: palette, hideCosts: hideCosts).id("trend")
                    }
                    if scope.showsLimits && AppCalendar.current.isDateInToday(day) {
                        DashboardQuotas(scope: scope, palette: palette).id("limits")
                    }
                    if entries.isEmpty {
                        ContentUnavailableView("No recorded usage", systemImage: "chart.bar",
                            description: Text("Choose another date or check your log folders in Accounts."))
                            .frame(maxWidth: .infinity, minHeight: 150)
                    } else {
                        if entries.contains(where: \.isDailyTotal) {
                            Text("This day is kept as daily totals, so the time of day isn't known.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            trend(entries, date: day).id("hours")
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Text("By model").font(.headline)
                            ModelLinesView(lines: AdvancedStats.modelLines(entries, prices: model.prices))
                        }
                        .modifier(CardBackground()).id("models")
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 22).padding(.vertical, 16)
        }
        .scrollPosition(id: $choices.overviewPosition)
    }

    private func step(_ offset: Int) {
        if let date = AppCalendar.current.date(byAdding: .day, value: offset, to: choices.day) {
            choices.selectDay(date)
        }
    }

    private func trend(_ entries: [UsageEntry], date: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if hideCosts {
                Text("Hourly tokens").font(.headline)
            } else {
                Text("Hourly estimated cost").font(.headline)
            }
            // CostMath always adds empty Codex/Claude rows; a row whose source is missing from the
            // colour domain traps inside Swift Charts, so draw only the sources this day has.
            let present = Set(entries.map(\.provider))
            let scale = palette.chartScale(present)
            Chart(CostMath.chart(entries, range: .today, prices: model.prices, now: date).filter { present.contains($0.provider) }) { row in
                BarMark(x: .value("Time", row.start, unit: .hour),
                        y: hideCosts ? .value("Tokens", Double(row.tokens)) : .value("USD", row.cost))
                    .foregroundStyle(by: .value("Provider", row.provider.rawValue))
                    .accessibilityValue(hideCosts ? AppLanguage.current.format("%@ tokens", Fmt.tokens(row.tokens)) : Fmt.usd(row.cost))
            }
            .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
            .chartLegend(present.count > 1 ? .visible : .hidden)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) {
                    AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).hour())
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
            .frame(height: 116)
        }
        .modifier(CardBackground())
    }
}

/// Models as disclosure rows: tokens and cost, opening to a grid by token kind.
/// With costs hidden: no cost columns, most tokens first.
struct ModelLinesView: View {
    let lines: [AdvancedStats.ModelLine]
    var colors: [String: Color] = [:]
    var expanded = false
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(hideCosts ? AdvancedStats.ModelLine.byTokens(lines) : lines) { line in
                if expanded {
                    tokenBreakdown(line)
                } else {
                    DisclosureGroup {
                        tokenBreakdown(line)
                            .padding(.top, 8)
                    } label: {
                        HStack {
                            if !colors.isEmpty {
                                Circle().fill(colors[line.key] ?? .gray).frame(width: 8, height: 8).accessibilityHidden(true)
                            }
                            Text(verbatim: line.key).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(AppLanguage.current.format("%@ tokens", line.tokens.formatted())).foregroundStyle(.secondary)
                            if !hideCosts {
                                Text(line.cost.map { Fmt.usd($0) + (line.unpricedTokens > 0 ? "+" : "") }
                                     ?? AppLanguage.current.text("Unpriced"))
                                    .frame(minWidth: 72, alignment: .trailing)
                            }
                        }
                        .monospacedDigit()
                    }
                }
                Divider()
            }
        }
    }

    private func tokenBreakdown(_ line: AdvancedStats.ModelLine) -> some View {
        let kinds = TokenKind.allCases
        return VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                ForEach(kinds.indices, id: \.self) { index in
                    let tokens = line.kindTokens[index]
                    let share = line.tokens == 0 ? 0 : Double(tokens) / Double(line.tokens)
                    let kindUnpriced = kinds[index] == .cacheWriteUnspecified && tokens > 0 && line.unpricedTokens > 0
                    GridRow {
                        Text(AppLanguage.current.text(kinds[index].rawValue))
                        Text(tokens.formatted()).gridColumnAlignment(.trailing)
                        Text(share.formatted(.percent.precision(.fractionLength(1)))).gridColumnAlignment(.trailing)
                        if !hideCosts {
                            let label = kindUnpriced ? AppLanguage.current.text("Unpriced")
                                : (line.components.map { Fmt.usd($0[index]) } ?? AppLanguage.current.text("Unpriced"))
                            Text(label).gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            if !hideCosts && line.components != nil && line.unpricedTokens > 0 {
                Text(AppLanguage.current.format("Excludes %@ tokens without a known price.", Fmt.tokens(line.unpricedTokens)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }
}
