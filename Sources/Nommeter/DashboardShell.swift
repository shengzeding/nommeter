import SwiftUI

struct UsagePagesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(QuotaDesign.preferenceKey) private var design = QuotaDesign.classic
    @AppStorage(QuotaDesign.concentricKey) private var concentric = false
    @Environment(\.colorScheme) private var scheme

    @AppStorage(Tablecloth.key) private var cloth = Tablecloth.plain
    private var bakery: Bool { skin == .biscuitJournal }
    private var accent: Color { bakery ? cloth.palette(scheme).claude : .accentColor }

    var body: some View {
        Group {
            if choices.showingGuide {
                OnboardingView(step: $choices.guideStep) {
                    choices.showingGuide = false
                    choices.navigate(.page(.daily))
                }
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    VStack(spacing: 0) {
                        header
                        Divider()
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .background {
                        if bakery { cloth.palette(scheme).background?.opacity(scheme == .dark ? 0.35 : 0.26) }
                    }
                }
            }
        }
        .frame(minWidth: 930, minHeight: 558)
        .environment(\.locale, language.locale)
        .environment(\.timeZone, AppCalendar.current.timeZone)
        .id(language)
        .onChange(of: language) { _, _ in
            UsageWindow.updateTitle()
            model.refreshWidgetLanguage()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if AppCalendar.current.isDateInYesterday(choices.day) { choices.selectDay(Date()) }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                // The icon artwork has a ~9% transparent margin; draw it larger so the visible tile fills the 32pt slot.
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 39, height: 39).frame(width: 32, height: 32)
                Text(verbatim: "Nommeter").font(.system(size: 17, weight: .semibold, design: bakery ? .serif : .default))
            }.padding(.leading, 5).padding(.bottom, 17)
            link(.daily)
            link(.advanced)
            link(.reports)
            Divider().padding(.horizontal, 10).padding(.vertical, 11)
            link(.appearance)
            link(.accounts)
            Spacer()
            link(.settings).keyboardShortcut(",", modifiers: .command)
            link(.about)
        }
        .padding(.vertical, 18).padding(.horizontal, 12)
        .frame(width: 184)
        .background(bakery ? cloth.palette(scheme).background : Color.primary.opacity(0.035))
    }

    private func link(_ page: DashboardPage) -> some View {
        let selected = choices.page.section == page
        return Button {
            choices.navigate(.page(page))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: page.symbol).font(.system(size: 15)).frame(width: 18)
                    .foregroundStyle(selected ? accent : Color.secondary)
                Text(AppLanguage.current.text(page.rawValue))
                    .fontWeight(selected ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 35)
            .background(selected ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { choices.back() } label: {
                Image(systemName: "chevron.left").frame(width: 22, height: 24)
            }
            .keyboardShortcut("[", modifiers: .command).disabled(!choices.canGoBack)
            .accessibilityLabel("Back").help("Back")
            Text(AppLanguage.current.text(choices.page.section == .appearance ? "Style & layout" : choices.page.rawValue))
                .font(.title3.weight(.semibold))
            Spacer()
            if model.scanning {
                ProgressView().controlSize(.small)
            } else if let scan = model.result {
                Text(AppLanguage.current.format("Updated %@", Fmt.ago(scan.scannedAt)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button { model.refresh() } label: {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 20)
            }.help("Re-read the logs").disabled(model.scanning)
            Divider().frame(height: 16)
            focusButton
        }
        .buttonStyle(.plain).padding(.horizontal, 18).frame(height: 52)
    }

    private var focusButton: some View {
        Button { FocusPanel.show(model: model) } label: {
            if !skin.usesPomodoro, let oven = FocusOvenArt.oven {
                HStack(spacing: 6) {
                    Image(nsImage: oven).resizable().scaledToFit()
                        .frame(width: 46, height: 46)
                        .accessibilityHidden(true)
                    Text(skin.focusTitle)
                    focusCountdown
                }
                .font(.callout.weight(.semibold))
                .contentShape(Rectangle())
            } else {
                HStack(spacing: 6) {
                    Label(skin.focusTitle, systemImage: skin.usesPomodoro ? "timer" : "oven")
                    focusCountdown
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(accent, in: Capsule())
                .shadow(color: accent.opacity(0.35), radius: 3, y: 1)
                .contentShape(Capsule())
            }
        }
        .help(skin.focusTitle)
    }

    @ViewBuilder private var focusCountdown: some View {
        if let bake = model.bake, bake.end > Date() {
            Text(timerInterval: bake.start...bake.end, countsDown: true, showsHours: false)
                .monospacedDigit().fixedSize()
        }
    }

    @ViewBuilder private var content: some View {
        switch choices.page {
        case .daily: UsageAnalytics()
        case .advanced: AdvancedStatsView().padding(.horizontal, 8)
        case .reports: ReportsView().padding(.horizontal, 16)
        case .accounts: PreferencesView(settingsPane: .accounts)
        case .appearance: PreferencesView(settingsPane: .appearance)
        case .about: PreferencesView(settingsPane: .about)
        case .settings:
            DetailSplit {
                List(selection: Binding<SettingsPane?>(
                    get: { choices.settings },
                    set: { if let pane = $0 { choices.settings = pane } }
                )) {
                    ForEach(SettingsPane.preferences) { pane in
                        Text(AppLanguage.current.text(pane.rawValue)).tag(pane)
                    }
                }
                .accessibilityLabel("Settings")
            } detail: {
                PreferencesView(settingsPane: choices.settings)
            }
        case .panel:
            PanelEditor(close: choices.back)
        case .fitting:
            SkinFittingRoom(skin: skin, design: design, concentric: concentric, apply: { next, meter, rings in
                let changed = skin.usesPomodoro != next.usesPomodoro
                skin = next
                design = meter
                concentric = rings
                if changed { Notifier.shared.syncOven() }
            }, dismiss: choices.back)
        case .details:
            if let selection = choices.breakdown {
                PanelBreakdown(selection: selection).id(selection.model)
            }
        }
    }
}

/// The panel's rolling ranges include today, unlike the complete days used by Statistics.
private struct PanelBreakdown: View {
    let selection: UsageWindowChoices.Breakdown
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false

    var body: some View {
        let entries = selection.entries(in: model.result?.entries ?? [])
        let lines = AdvancedStats.modelLines(entries, prices: model.prices)
        let tokens = entries.reduce(0) { $0 + $1.totalTokens }
        let amount = lines.reduce(0) { $0 + ($1.cost ?? 0) }
        let unpriced = lines.reduce(0) { $0 + $1.unpricedTokens }
        let first = selection.range == .all ? model.earliestDate ?? selection.date : selection.start
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted).locale(AppLanguage.current.locale)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(first == selection.date ? first.formatted(format) : first.formatted(format) + " – " + selection.date.formatted(format))
                            .font(.headline)
                        Text("All providers").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Fmt.tokenCount(tokens)).foregroundStyle(.secondary)
                    if !hideCosts { Text(Fmt.usd(amount)).font(.title2.bold()) }
                }
                if let name = selection.model, !lines.isEmpty {
                    Text(verbatim: name).font(.headline)
                    ModelLinesView(lines: lines, expanded: true)
                } else {
                    Text("By model").font(.headline)
                    ModelLinesView(lines: lines)
                }
                if entries.isEmpty { Text("No recorded usage in this period").foregroundStyle(.secondary) }
                if !hideCosts && unpriced > 0 {
                    Text(AppLanguage.current.format("%@ tokens from models with no price are counted as $0.",
                                                    Fmt.tokens(unpriced)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("View daily usage") { choices.navigate(.day(selection.date, .all)) }
            }.padding(24)
        }
    }
}
