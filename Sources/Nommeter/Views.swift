import Charts
import ImageIO
import SwiftUI

struct MenuBarLabel: View {
    @ObservedObject var model: AppModel
    @AppStorage(MenuBarIconStyle.key) private var iconChoice = ""
    @AppStorage(QuotaDesign.preferenceKey) private var quotaDesign = QuotaDesign.classic
    var body: some View {
        Image(nsImage: model.menuBarImage(style: MenuBarIconStyle.resolve(iconChoice, quotaDesign: quotaDesign)))
    }
}

struct MenuContent: View {
    var preview: PanelLayout? = nil
    var previewHeight: CGFloat? = nil
    @AppStorage(PanelLayout.key) private var layoutString = ""
    @AppStorage(PanelLayout.activityKey) private var showActivity = false
    @AppStorage(PanelLayout.modelsKey) private var showModels = false
    @AppStorage(AccountFolding.key) private var folding = ""
    @State private var measuredHeight: CGFloat?
    @State private var yesterday = false

    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(QuotaDesign.preferenceKey) private var paperDesign = QuotaDesign.classic
    @AppStorage(ClassicBackground.key) private var classicBackground = ClassicBackground.system
    @AppStorage(Tablecloth.key) private var cloth = Tablecloth.plain
    @AppStorage(ProviderVisibility.codexKey) private var showCodex = true
    @AppStorage(ProviderVisibility.claudeKey) private var showClaude = true
    @AppStorage(AntigravityLimits.panelVisibleKey) private var showAntigravityLimits = true

    @State private var waitingForStamp = false
    @State private var stampCount = 0

    private var panelScheme: ColorScheme {
        skin == .biscuitJournal ? cloth.panelScheme(colorScheme) : (skin.forcedScheme ?? colorScheme)
    }
    private var patterned: Bool { skin == .biscuitJournal && cloth.patterned }

    private var layout: PanelLayout {
        preview ?? PanelLayout(encoded: layoutString, codex: showCodex, claude: showClaude, antigravity: showAntigravityLimits,
                               activityExpanded: showActivity, modelsExpanded: showModels)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.allowsHitTesting(preview == nil)
            ScrollView(.vertical) {
                modules
                    .frame(maxWidth: .infinity)
                    .padding(.trailing, 10)
                    .allowsHitTesting(preview == nil)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { measuredHeight = $0 }
                    .background(WarmScrollBarInstaller(warm: skin != .system, tint: skin == .biscuitJournal && cloth != .plain ? NSColor(cloth.palette(panelScheme).codex) : nil))
            }
            .padding(.trailing, -10)
            .frame(height: min(scrollHeight, measuredHeight ?? scrollHeight))
            .background {
                if patterned {
                    BiscuitTablecloth(style: cloth)
                        .padding(.horizontal, -14)
                        .padding(.vertical, -5)
                }
            }
            #if ONLINE
            if preview == nil { UpdateNotice() }
            #endif
            if !patterned { Divider() }
            footer.allowsHitTesting(preview == nil)
        }
        .padding(14)
        .frame(width: 340)
        .fontDesign(skin.typeDesign)
        .background((skin == .system ? classicBackground.color(colorScheme) : skin.palette(panelScheme, cloth: cloth).background) ?? .clear)
        .environment(\.menuSkin, skin)
        .environment(\.paperDesign, paperDesign)
        .environment(\.colorScheme, panelScheme)
        .environment(\.bakeryCloth, cloth)
        .tint(skin == .biscuitJournal ? cloth.palette(panelScheme).codex : nil)
        .environment(\.locale, language.locale)
        .id(language)
        .onAppear { if preview == nil { model.refresh(); model.requestAntigravityRefresh() } }
        .onDisappear { waitingForStamp = false }
        .onChange(of: model.scanning) { _, scanning in
            guard !scanning, waitingForStamp else { return }
            waitingForStamp = false
            if skin == .biscuitJournal && !reduceMotion { stampCount += 1 }
        }
    }

    private var modules: some View {
        let selection = layout
        let paper = patterned ? skin.palette(colorScheme).background : nil
        let codex = !model.panelCodexLimits.isEmpty
        let claude = !model.panelClaudeAccounts.isEmpty || (model.claudeAccounts.isEmpty && ProviderVisibility.claudeInstalled)
        let antigravityGroups = model.panelAntigravityGroups
        let antigravity = antigravityGroups.isEmpty ? nil : model.antigravityLimits
        var available = Set(PanelModule.allCases)
        if !codex { available.remove(.codex) }
        if !claude && model.claudeFolderHints.isEmpty { available.remove(.claude) }
        if antigravity == nil { available.remove(.antigravity) }
        let blocks = selection.blocks(available: available)
        let firstPeriod = selection.visible.first(where: \.usesRange)
        let requestedQuota = selection.visible.contains(where: \.isProvider)
        let hasQuota = (codex && !selection.hidden.contains(.codex)) || (claude && !selection.hidden.contains(.claude))
            || (antigravity != nil && !selection.hidden.contains(.antigravity))

        return VStack(alignment: .leading, spacing: 12) {
            if selection.visible.isEmpty {
                Text("Choose at least one module.").font(.callout).foregroundStyle(.secondary)
                    .clothBacking(paper)
            } else if model.result == nil {
                if !selection.hidden.contains(.focus) { FocusMenuRow().clothBacking(paper) }
                HStack { ProgressView().controlSize(.small); Text("Reading local logs…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .clothBacking(paper)
            } else {
                if requestedQuota && !hasQuota {
                    Text(!model.hasHiddenPanelAccount || model.widgetAccounts.isEmpty
                         ? "No limits found yet."
                         : "All accounts are hidden. Show them in Dashboard → Accounts.")
                        .font(.callout).foregroundStyle(.secondary)
                        .clothBacking(paper)
                }
                ForEach(blocks) { block in
                    switch block.id {
                    case .focus:
                        FocusMenuRow().clothBacking(paper)
                    case .codex:
                        CodexLimitCard(accounts: model.panelCodexLimits)
                    case .claude:
                        if claude {
                            ClaudeLimitCard()
                        } else {
                            ForEach(model.claudeFolderHints, id: \.self) {
                                ClaudeFolderHint(folder: $0).clothBacking(paper)
                            }
                        }
                    case .antigravity:
                        if let antigravity { AntigravityLimitCard(limits: antigravity, groups: antigravityGroups) }
                    case .report:
                        Button {
                            UsageWindow.show(model: model, .report(Date()))
                        } label: {
                            HStack {
                                Label("This week’s report", systemImage: "doc.text")
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .font(.callout.weight(.medium)).contentShape(Rectangle())
                        }.buttonStyle(.plain).clothBacking(paper)
                    case .summary, .trend, .models, .activity:
                        if !patterned && block.id != blocks.first?.id { Divider() }
                        CostSection(modules: block.modules, firstPeriod: firstPeriod,
                                    compactPicker: patterned, yesterday: $yesterday,
                                    showActivity: preview == nil ? $showActivity : .constant(selection.activityExpanded),
                                    showModels: preview == nil ? $showModels : .constant(selection.modelsExpanded))
                            .clothBacking(paper)
                    }
                }
            }
        }
    }

    /// Every fold the panel shows right now: account rows (with the defaults each card uses) and the two
    /// disclosure groups, each only while its module is visible.
    private var foldIDs: [(id: String, byDefault: Bool)] {
        var ids: [(id: String, byDefault: Bool)] = []
        if !layout.hidden.contains(.codex) {
            ids += model.panelCodexLimits.enumerated().map { ($1.plan, $0 < CodexLimitCard.unfoldedByDefault) }
        }
        if !layout.hidden.contains(.claude) {
            if model.claudeAccounts.count > 1 {
                ids += model.panelClaudeAccounts.enumerated().map { ("claude:" + $1.account, $0 < CodexLimitCard.unfoldedByDefault) }
            } else if !model.claudeAccounts.isEmpty {
                ids.append(("claude", true))
            }
        }
        if !layout.hidden.contains(.antigravity), model.antigravityLimits != nil {
            ids += model.panelAntigravityGroups.map { ("antigravity:" + $0.id, true) }
        }
        return ids
    }

    /// What is open now, by fold: the account rows, then the calendar and the model list when shown.
    private var foldStates: [Bool] {
        var states = foldIDs.map { AccountFolding.isOpen($0.id, in: folding, byDefault: $0.byDefault) }
        if !layout.hidden.contains(.activity) { states.append(showActivity) }
        if !layout.hidden.contains(.models) { states.append(showModels) }
        return states
    }

    private var anythingOpen: Bool { foldStates.contains(true) }

    /// Open or close every fold at once, whatever state each one is in.
    private func setAll(open: Bool) {
        folding = AccountFolding.setAll(foldIDs.map(\.id), open: open, in: folding)
        if !layout.hidden.contains(.activity) { showActivity = open }
        if !layout.hidden.contains(.models) { showModels = open }
    }

    private var scrollHeight: CGFloat {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let maxHeight = previewHeight ?? screen?.visibleFrame.height ?? 750
        return min(720, max(100, maxHeight - (skin == .biscuitJournal ? 126 : 104)))
    }

    private var header: some View {
        HStack {
            if skin == .biscuitJournal {
                if reduceMotion {
                    ShopkeeperStamp(trigger: 0)
                } else {
                    Button { stampCount += 1 } label: {
                        ShopkeeperStamp(trigger: stampCount).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Stamp the receipt")
                    .accessibilityLabel("Stamp the receipt")
                }
            }
            Text(verbatim: "Nommeter").font(.headline)
            Spacer()
            if model.scanning && skin == .biscuitJournal && !reduceMotion {
                NomRefresh(tint: skin.palette(panelScheme, cloth: cloth).codex)
            } else {
                if model.scanning { ProgressView().controlSize(.mini) }
                if let r = model.result {
                    Text(AppLanguage.current.format("Updated %@", Fmt.ago(r.scannedAt))).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !foldStates.isEmpty {
                let foldTitle = AppLanguage.current.text(anythingOpen ? "Collapse all" : "Expand all")
                Button {
                    withAnimation(.snappy(duration: 0.2)) { setAll(open: !anythingOpen) }
                } label: {
                    Image(systemName: anythingOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help(foldTitle)
                .accessibilityLabel(foldTitle)
            }
            Button {
                waitingForStamp = skin == .biscuitJournal && !reduceMotion
                model.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
            }
                .buttonStyle(.borderless)
                .help("Re-read the logs")
        }
    }

    private var footer: some View {
        HStack {
            Button { UsageWindow.show(model: model) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chart.bar.xaxis")
                    Text("Dashboard")
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.secondary)
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(FooterPillStyle())
            Spacer()
            #if ONLINE
            Text(verbatim: "v\(AppInfo.version)")
                .font(.caption).foregroundStyle(.secondary)
            #else
            Image(systemName: "lock.shield").foregroundStyle(.secondary)
            Text(verbatim: "v\(AppInfo.version) · \(AppLanguage.current.text("Offline"))")
                .font(.caption).foregroundStyle(.secondary)
            #endif
            if preview == nil { PanelActionsMenu() }
            else { Image(systemName: "ellipsis.circle") }
        }
    }
}

/// A quiet pill: a light fill that reads as a button without competing with the cards; a touch darker on hover.
private struct FooterPillStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.11 : 0.06), in: Capsule())
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

private extension View {
    @ViewBuilder func clothBacking(_ paper: Color?) -> some View {
        if let paper {
            self.frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(paper, in: RoundedRectangle(cornerRadius: MenuSkin.biscuitJournal.cornerRadius))
        } else {
            self
        }
    }
}

private struct ShopkeeperStamp: View {
    let trigger: Int

    private static let frames: [CGImage] = {
        guard let url = Bundle.main.url(forResource: "ShopkeeperStamp", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let atlas = CGImageSourceCreateImageAtIndex(source, 0, nil),
              atlas.width == atlas.height * 9 else { return [] }
        let side = atlas.height
        return (0..<(atlas.width / side)).compactMap { index in
            atlas.cropping(to: CGRect(x: index * side, y: 0, width: side, height: side))
        }
    }()

    var body: some View {
        let frames = Self.frames
        if let resting = frames.first {
            Image(decorative: resting, scale: 3)
                .keyframeAnimator(initialValue: 0.0, trigger: trigger) { _, lift in
                    // Frames 0...6 lift the paw. The last two curl the paper on impact.
                    let phase = min(6, max(-2, Int(lift.rounded())))
                    let index = phase < 0 ? 6 - phase : phase
                    Image(decorative: frames[index], scale: 3)
                        .resizable().frame(width: 40, height: 40)
                } keyframes: { _ in
                    CubicKeyframe(6, duration: 0.28)
                    LinearKeyframe(6, duration: 0.11)
                    LinearKeyframe(0, duration: 0.09)
                    LinearKeyframe(-2, duration: 0.07)
                    CubicKeyframe(0, duration: 0.16)
                }
                .accessibilityHidden(true)
        }
    }
}

struct NomRefresh: View {
    let tint: Color
    @State private var start = Date()

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.22)) { tick in
            let active = Int(tick.date.timeIntervalSince(start) / 0.22) % 3
            HStack(spacing: 4) {
                ForEach(0..<3) { index in
                    Text(verbatim: "nom")
                        .opacity(index == active ? 1 : 0.5)
                        .offset(y: index == active ? -2 : 0)
                }
            }.font(.system(.caption, design: .rounded, weight: .bold)).foregroundStyle(tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading local logs…")
    }
}

struct PanelActionsMenu: View {
    @EnvironmentObject private var model: AppModel
    // Read on appear: an initial value here would ask macOS on every redraw of the panel.
    @State private var openAtLogin = false

    var body: some View {
        Menu {
            Button("Customize panel…") { UsageWindow.show(model: model, .page(.panel)) }
            Button("Style & layout") { UsageWindow.show(model: model, .page(.appearance)) }
            Button("Settings…") { UsageWindow.show(model: model, .page(.settings)) }
                .keyboardShortcut(",", modifiers: .command)
            Divider()
            Toggle("Open at Login", isOn: Binding(
                get: { openAtLogin },
                set: { on in
                    try? LoginItem.set(on)
                    openAtLogin = LoginItem.isEnabled
                }
            ))
            Divider()
            #if ONLINE
            Button("Check for updates…") { OnlineFeatures.shared.checkForUpdatesAndAlert() }
            #else
            if let releases = AppInfo.releasesURL {
                Button("Open releases page…") { NSWorkspace.shared.open(releases) }
            }
            #endif
            if let issues = AppInfo.issuesURL {
                Button("Report an issue…") { NSWorkspace.shared.open(issues) }
            }
            Divider()
            Button("Quit Nommeter") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More actions")
        .help("More actions")
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onAppear { openAtLogin = LoginItem.isEnabled }
    }
}

struct CardBackground: ViewModifier {
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.paperDesign) private var design
    @Environment(\.bakeryCloth) private var cloth
    var provider: Provider? = nil

    func body(content: Content) -> some View {
        let palette = skin.palette(colorScheme, cloth: cloth)
        let tint = provider.map(palette.tint) ?? palette.codex
        let fill = skin == .system || provider == nil ? Color.primary.opacity(0.05) : tint.opacity(palette.cardOpacity)
        let shape = RoundedRectangle(cornerRadius: skin == .journal ? 8 : skin.cornerRadius)
        let paper = JournalPaper(design, scheme: colorScheme)
        content
            .padding(10)
            .background(skin == .journal ? paper.page : fill, in: shape)
            .background {
                if skin == .biscuitJournal, let page = palette.background { shape.fill(cloth.patterned || cloth == .plain ? page : cloth.paper(colorScheme)) }
            }
            .overlay {
                if skin == .journal { shape.strokeBorder(paper.edge.opacity(0.28), lineWidth: 0.5) }
                if skin == .biscuitJournal { shape.strokeBorder(tint.opacity(0.19), lineWidth: 0.7) }
            }
    }
}

private struct AccountDetailsButton: View {
    let scope: UsageScope
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button { UsageWindow.show(model: model, .day(Date(), scope)) } label: {
            Image(systemName: "arrow.up.right").font(.caption.weight(.medium))
                .frame(width: 17, height: 17).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help("View account usage").accessibilityLabel("View account usage")
    }
}

struct CodexLimitCard: View {
    let accounts: [LimitSnapshot]
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AccountFolding.key) private var folding = ""

    /// Up to three accounts start unfolded; more start as one-line summaries so the panel stays short.
    static let unfoldedByDefault = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if accounts.count > 1 {
                HStack(spacing: 6) {
                    ProviderMark(tool: .codex)
                    Text(verbatim: "Codex").font(.subheadline.weight(.semibold))
                    Spacer()
                }
            }
            ForEach(Array(accounts.enumerated()), id: \.element.plan) { index, account in
                if index > 0 { Divider() }
                let open = AccountFolding.isOpen(account.plan, in: folding, byDefault: index < Self.unfoldedByDefault)
                HStack(spacing: 4) {
                    Button { folding = AccountFolding.set(account.plan, open: !open, in: folding) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            HStack(spacing: 6) {
                                if accounts.count == 1 {
                                    ProviderMark(tool: .codex)
                                    Text(verbatim: "Codex").font(.subheadline.weight(.semibold))
                                }
                                Text(AccountNames.codex(account.plan)).font(.subheadline)
                                    .foregroundStyle(accounts.count == 1 ? Color.secondary : Color.primary)
                            }
                                .lineLimit(1).truncationMode(.tail)
                                .modifier(JournalTab())
                            Spacer(minLength: 4)
                            if open {
                                Text(Fmt.ago(account.observedAt)).font(.caption).foregroundStyle(.secondary)
                                    .help("Last quota update from this account")
                            } else {
                                FoldedSummary(windows: [account.primary, account.secondary].compactMap { $0 })
                            }
                            FoldChevron(open: open)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(open ? AppLanguage.current.text("Collapse") : AppLanguage.current.text("Expand"))
                    AccountDetailsButton(scope: .account(account.plan))
                }
                if open {
                    QuotaWindows(windows: [account.primary, account.secondary].compactMap { $0 },
                                 tint: skin.palette(colorScheme).codex)
                }
            }
        }
        .modifier(CardBackground(provider: .codex))
    }
}

/// Which accounts are folded in the panel, shared by every card. Stored as "key=1|key=0";
/// accounts the user never touched follow their card's default.
enum AccountFolding {
    static let key = "foldedAccounts"

    static func isOpen(_ account: String, in stored: String, byDefault: Bool) -> Bool {
        choices(stored)[account] ?? byDefault
    }

    static func set(_ account: String, open: Bool, in stored: String) -> String {
        var all = choices(stored)
        all[account] = open
        return all.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value ? 1 : 0)" }.joined(separator: "|")
    }

    static func setAll(_ accounts: [String], open: Bool, in stored: String) -> String {
        var all = choices(stored)
        for account in accounts { all[account] = open }
        return all.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value ? 1 : 0)" }.joined(separator: "|")
    }

    private static func choices(_ stored: String) -> [String: Bool] {
        Dictionary(stored.split(separator: "|").compactMap { pair -> (String, Bool)? in
            let parts = pair.split(separator: "=")
            return parts.count == 2 ? (String(parts[0]), parts[1] == "1") : nil
        }, uniquingKeysWith: { $1 })
    }
}

/// What a folded account shows on its one line: how much is left in each window.
struct FoldedSummary: View {
    let windows: [LimitWindow]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(windows.indices, id: \.self) { i in
                let window = windows[i]
                let left = Int((100 - min(max(window.effectiveUsed(), 0), 100)).rounded())
                let name = window.windowMinutes == 300 ? AppLanguage.current.text("5h") : Fmt.windowName(window.windowMinutes)
                HStack(spacing: 3) {
                    Text(name).foregroundStyle(.secondary)
                    Text("\(left)%").fontWeight(.semibold).foregroundStyle(left <= 10 ? Color.red : Color.primary)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
    }
}

struct FoldChevron: View {
    let open: Bool

    var body: some View {
        Image(systemName: open ? "chevron.down" : "chevron.right")
            .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            .frame(width: 10)
    }
}

struct UsageBar: View {
    let window: LimitWindow
    var tint: Color = .accentColor
    var compact = false
    @Environment(\.menuSkin) private var skin

    var body: some View {
        let used = min(max(window.effectiveUsed(), 0), 100)
        let left = 100 - used
        let pace = window.pace()
        let name = window.windowMinutes == 300 ? AppLanguage.current.text("5h") : Fmt.windowName(window.windowMinutes)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.displayLabel ?? name).font(.caption.weight(.medium))
                Spacer(minLength: 4)
                if !compact { Text(Fmt.countdown(to: window.resetsAt)).font(.caption2).foregroundStyle(.secondary) }
                Text(AppLanguage.current.format("%ld%% left", Int(left.rounded())))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(left <= 10 ? Color.red : Color.primary)
                    .frame(minWidth: compact ? 0 : 56, alignment: .trailing)
                    .alignmentGuide(.quotaReading) { $0[.firstTextBaseline] }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    SkinMeter(tint: tint, fraction: left / 100, segmented: skin == .pocket)
                        .frame(height: 5)
                    if let p = pace {
                        // Where the bar would end at an even pace.
                        Capsule().fill(Color.primary.opacity(0.8))
                            .frame(width: 2, height: 8)
                            .offset(x: min(max(geo.size.width * p.expectedLeft / 100 - 1, 0), geo.size.width - 2))
                    }
                }.frame(height: 5)
            }
            .frame(height: 7)
            if compact { Text(Fmt.countdown(to: window.resetsAt)).font(.caption2).foregroundStyle(.secondary) }
            QuotaPaceNote(pace: pace)
        }
    }
}

struct QuotaPaceNote: View {
    let pace: Pace?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let p = pace, p.expectedLeft < 90, p.runsOutIn != 0 {
            let gap = Int(abs(p.reserve).rounded())
            let detail = gap == 0
                ? AppLanguage.current.text("Remaining quota matches an even pace.")
                : (p.reserve > 0
                    ? AppLanguage.current.format("Remaining quota is %ld percentage points above an even pace.", gap)
                    : AppLanguage.current.format("Remaining quota is %ld percentage points below an even pace.", gap))
            if let t = p.runsOutIn {
                let duration = Fmt.duration(t)
                Text(AppLanguage.current.format("Est. empty in %@", duration))
                    .font(.caption2)
                    .foregroundStyle(scheme == .dark ? Color(red: 1, green: 0.77, blue: 0.37) : Color(red: 0.53, green: 0.32, blue: 0.06))
                    .help(detail)
                    .accessibilityHint(detail)
            } else {
                Text(gap == 0 ? AppLanguage.current.text("On pace") : AppLanguage.current.text("Room to spare"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(detail)
                    .accessibilityHint(detail)
            }
        }
    }
}

struct ClaudeLimitCard: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AccountFolding.key) private var folding = ""

    var body: some View {
        let accounts = model.panelClaudeAccounts
        VStack(alignment: .leading, spacing: 8) {
            if model.claudeAccounts.count > 1 {
                HStack(spacing: 6) {
                    ProviderMark(tool: .claude)
                    Text(verbatim: "Claude").font(.subheadline.weight(.semibold))
                    Spacer()
                }
                ForEach(Array(accounts.enumerated()), id: \.element.account) { index, limits in
                    if index > 0 { Divider() }
                    let id = "claude:" + limits.account
                    let open = AccountFolding.isOpen(id, in: folding, byDefault: index < CodexLimitCard.unfoldedByDefault)
                    HStack(spacing: 4) {
                        Button { folding = AccountFolding.set(id, open: !open, in: folding) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(AccountNames.claude(limits.account)).font(.callout.weight(.medium))
                                    .lineLimit(1).truncationMode(.tail)
                                    .modifier(JournalTab())
                                Spacer(minLength: 4)
                                if open {
                                    ClaudeUpdateTime(limits: limits)
                                } else {
                                    if model.claudeStale(limits) != nil { StaleMark() }
                                    FoldedSummary(windows: [limits.snapshot.primary, limits.snapshot.secondary].compactMap { $0 })
                                }
                                FoldChevron(open: open)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(open ? AppLanguage.current.text("Collapse") : AppLanguage.current.text("Expand"))
                        AccountDetailsButton(scope: .account(limits.account))
                    }
                    if open { ClaudeLimitDetail(limits: limits) }
                }
            } else {
                let open = AccountFolding.isOpen("claude", in: folding, byDefault: true)
                HStack(spacing: 4) {
                    Button { folding = AccountFolding.set("claude", open: !open, in: folding) } label: {
                        HStack(spacing: 6) {
                            HStack(spacing: 6) {
                                ProviderMark(tool: .claude)
                                Text(verbatim: "Claude").font(.subheadline.weight(.semibold))
                                if let plan = ClaudeAccounts.planName(accounts.first?.plan) {
                                    Text(verbatim: plan).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.modifier(JournalTab())
                            Spacer(minLength: 4)
                            if open, let limits = accounts.first {
                                ClaudeUpdateTime(limits: limits)
                            }
                            if !open, let limits = accounts.first {
                                if model.claudeStale(limits) != nil { StaleMark() }
                                FoldedSummary(windows: [limits.snapshot.primary, limits.snapshot.secondary].compactMap { $0 })
                            }
                            FoldChevron(open: open)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(open ? AppLanguage.current.text("Collapse") : AppLanguage.current.text("Expand"))
                    AccountDetailsButton(scope: .claude)
                }
                if !open {
                    EmptyView()
                } else if let limits = accounts.first {
                    ClaudeLimitDetail(limits: limits)
                } else {
                    Button { UsageWindow.show(model: model, .accounts(.claude)) } label: {
                        Text("Waiting for a Claude Code session to report limits. Enable the nommeter-limits mod if needed.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "arrow.up.right").font(.caption)
                    }.buttonStyle(.plain).help("Check Claude limits")
                }
            }
            ForEach(model.claudeFolderHints, id: \.self) { folder in
                ClaudeFolderHint(folder: folder)
            }
        }
        .modifier(CardBackground(provider: .claude))
    }
}

private struct ClaudeUpdateTime: View {
    @EnvironmentObject var model: AppModel
    let limits: ClaudeLimits

    var body: some View {
        let source = model.claudeCollectionMode == .sessionOnly ? AppLanguage.current.text("Local session") : "Claude Code"
        Text(Fmt.ago(limits.updatedAt)).font(.caption).foregroundStyle(.secondary)
            .help(AppLanguage.current.format("As of %@ · %@", Fmt.ago(limits.updatedAt), source))
    }
}

/// One Claude account's windows, with when they were last updated.
struct ClaudeLimitDetail: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    let limits: ClaudeLimits

    var body: some View {
        QuotaWindows(windows: limits.windows, tint: skin.palette(colorScheme).claude)
        if let used = model.claudeStale(limits) {
            Button { UsageWindow.show(model: model, .accounts(.claude)) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    StaleMark()
                    Text(AppLanguage.current.format("Last updated %@, but Claude Code was used %@", Fmt.ago(limits.updatedAt), Fmt.ago(used)))
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "arrow.up.right").font(.caption)
            }
            .buttonStyle(.plain)
            .help(AppLanguage.current.text("These numbers may be out of date. The nommeter-limits plugin may have stopped working, often after a Claude Code update. Update it with: claude plugin update nommeter-limits@nommeter-local"))
        }
    }
}

/// Claude Code also keeps sessions in a folder this app can't read yet (another CLAUDE_CONFIG_DIR):
/// until it is added, limits from those sessions can't be matched to an account.
struct ClaudeFolderHint: View {
    @EnvironmentObject var model: AppModel
    let folder: String
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "folder.badge.plus").font(.caption2).foregroundStyle(.secondary)
                Text(AppLanguage.current.format("Claude Code also keeps sessions in %@.", CodexFolders.displayPath(URL(fileURLWithPath: folder))))
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Add…") {
                    do {
                        if try ClaudeFolders.choose(suggested: folder) { error = nil; model.refresh() }
                    } catch let e {
                        error = e.localizedDescription
                    }
                }
                .controlSize(.small)
                .help(AppLanguage.current.text("Add this folder so its sessions' limits and costs can be told apart by account. Only its transcripts are read."))
            }
            if let error { Text(error).font(.caption2).foregroundStyle(.red) }
        }
    }
}

struct AntigravityLimitCard: View {
    let limits: AntigravityLimits
    let groups: [AntigravityLimits.Group]
    @EnvironmentObject private var model: AppModel
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AccountFolding.key) private var folding = ""

    /// Laid out like the Codex card with several accounts: one foldable row per model group, drawn with
    /// the meter style the user picked.
    var body: some View {
        let tint = skin.palette(colorScheme).antigravity
        let stale = model.antigravityStale(limits)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 9.6, height: 9.6).frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(verbatim: "Antigravity").font(.subheadline.weight(.semibold))
                if let plan = limits.plan {
                    Text(verbatim: plan).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if stale != nil {
                    Button { UsageWindow.show(model: model, .accounts(.antigravity)) } label: { StaleMark() }
                        .buttonStyle(.plain)
                        .help("Antigravity limits may be out of date")
                }
                Text(Fmt.ago(limits.updatedAt)).font(.caption).foregroundStyle(.secondary)
                    .help("Last quota update from this account")
                AccountDetailsButton(scope: .antigravity)
            }
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 { Divider() }
                let id = "antigravity:" + group.id
                let open = AccountFolding.isOpen(id, in: folding, byDefault: true)
                Button { folding = AccountFolding.set(id, open: !open, in: folding) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: group.shortName).font(.subheadline)
                            .lineLimit(1).truncationMode(.tail)
                            .modifier(JournalTab())
                        Spacer(minLength: 4)
                        if !open { FoldedSummary(windows: group.windows) }
                        FoldChevron(open: open)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(open ? AppLanguage.current.text("Collapse") : AppLanguage.current.text("Expand"))
                if open { QuotaWindows(windows: group.windows, tint: tint) }
            }
        }
        .modifier(CardBackground(provider: .antigravity))
    }
}

/// A small warning sign for numbers that may be out of date.
struct StaleMark: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(scheme == .dark ? Color(red: 1, green: 0.77, blue: 0.37) : Color(red: 0.53, green: 0.32, blue: 0.06))
            .accessibilityLabel(Text("May be out of date"))
    }
}

struct CostSection: View {
    let modules: [PanelModule]
    let firstPeriod: PanelModule?
    let compactPicker: Bool
    @Binding var yesterday: Bool
    @Binding var showActivity: Bool
    @Binding var showModels: Bool
    @EnvironmentObject var model: AppModel
    @Environment(\.menuSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false

    var body: some View {
        let bakery = skin == .biscuitJournal
        let calendar = AppCalendar.current
        let now = Date()
        let previousDay = bakery && yesterday && model.costRange == .today
        let date = previousDay ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        let past = previousDay ? model.yesterday() : nil
        let s = past?.summary ?? model.summary(model.costRange)
        let firstRange = modules.first(where: \.usesRange)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(modules, id: \.self) { module in
                VStack(alignment: .leading, spacing: 8) {
                    if module == firstRange {
                        rangePicker(previousDay: previousDay)
                    }
                    switch module {
                    case .summary:
                        Button {
                            if model.costRange == .today {
                                UsageWindow.show(model: model, .day(date, .all))
                            } else {
                                UsageWindow.show(model: model, .details(model.costRange, date, model: nil))
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                if bakery {
                                    BiscuitReceipt(summary: s, date: date, range: model.costRange,
                                                   period: AppLanguage.current.text(previousDay ? "Yesterday" : model.costRange.rawValue),
                                                   earliest: model.costRange == .all ? model.earliestDate : nil, animatePrint: true)
                                } else {
                                    classicSummary(s)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Usage details")
                    case .trend:
                        trend(past?.chart ?? model.chart(model.costRange), summary: s)
                    case .activity:
                        DisclosureGroup(isExpanded: $showActivity) {
                            if showActivity, let result = model.result {
                                ActivityCalendar(entries: result.entries, now: result.scannedAt)
                            }
                        } label: {
                            Text("Activity · 20 weeks").font(.caption)
                        }
                    case .models:
                        modelRows(s, date: date)
                    default: EmptyView()
                    }
                    if module == firstPeriod && !s.unpriced.isEmpty && !hideCosts {
                        let tokens = s.unpriced.values.reduce(0, +)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            StaleMark()
                            Text(AppLanguage.current.format("%@ tokens from %ld models have no price and aren't in the total.", Fmt.tokens(tokens), s.unpriced.count))
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .help(s.unpriced.keys.sorted().joined(separator: ", ") + (s.missingPrices.isEmpty ? "" : "\n" + AppLanguage.current.text("Add their prices in Settings → Prices.")))
                    }
                }.id(module)
            }
        }
    }

    @ViewBuilder private func classicSummary(_ s: CostSummary) -> some View {
        let palette = skin.palette(colorScheme)
        HStack(alignment: .firstTextBaseline) {
            if hideCosts {
                Text("Tokens").font(.subheadline.weight(.semibold))
            } else {
                Text("Cost").font(.subheadline.weight(.semibold))
            }
            Spacer()
            Text(hideCosts ? Fmt.tokens(s.totalTokens) : Fmt.usd(s.total))
                .font(.title2.weight(.semibold).monospacedDigit())
        }
        VStack(spacing: 4) {
            costRow("Codex", s.byProvider[.codex], tint: palette.codex)
            if s.byCodexAccount.count > 1 {
                ForEach(AccountNames.sorted(Array(s.byCodexAccount.keys)) { $0 }, id: \.self) { account in
                    costRow(AccountNames.codex(account), s.byCodexAccount[account])
                }
            }
        }
        VStack(spacing: 4) {
            costRow("Claude Code", s.byProvider[.claude], tint: palette.claude)
            if ClaudeAccounts.hasSeveral {
                ForEach(s.byClaudeAccount.keys.sorted(by: ClaudeAccounts.order), id: \.self) { account in
                    costRow(AccountNames.claude(account), s.byClaudeAccount[account])
                }
            }
        }
        if let bucket = s.byProvider[.workBuddy] { costRow("WorkBuddy", bucket, tint: palette.workBuddy) }
        if let bucket = s.byProvider[.antigravity] { costRow("Antigravity", bucket, tint: palette.antigravity) }
        if let bucket = s.byProvider[.opencode] { costRow("OpenCode", bucket, tint: palette.opencode) }
        if let bucket = s.byProvider[.copilot] { costRow("Copilot CLI", bucket, tint: palette.copilot) }
        if let bucket = s.byProvider[.qwen] { costRow("Qwen Code", bucket, tint: palette.qwen) }
        if let bucket = s.byProvider[.kimi] { costRow("Kimi CLI", bucket, tint: palette.kimi) }
        if let bucket = s.byProvider[.deepSeek] { costRow("DeepSeek Harness", bucket, tint: palette.deepSeek) }
        if let bucket = s.byProvider[.gemini] { costRow("Gemini CLI", bucket, tint: palette.gemini) }
        if let bucket = s.byProvider[.cline] { costRow("Cline", bucket, tint: palette.cline) }
    }

    @ViewBuilder private func rangePicker(previousDay: Bool) -> some View {
        if skin == .biscuitJournal {
            Picker("", selection: Binding(get: { previousDay ? "Yesterday" : model.costRange.rawValue }, set: { key in
                yesterday = key == "Yesterday"
                model.costRange = CostRange(rawValue: key) ?? .today
            })) {
                ForEach(CostRange.allCases) { range in
                    Text(AppLanguage.current.text(range.rawValue)).tag(range.rawValue)
                    if range == .today { Text("Yesterday").tag("Yesterday") }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(compactPicker ? .small : .regular)
        } else {
            Picker("", selection: $model.costRange) {
                ForEach(CostRange.allCases) { Text(AppLanguage.current.text($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.bottom, 6)
        }

        if model.costRange == .all, let first = model.earliestDate {
            Text(AppLanguage.current.format("Since %@", first.formatted(.dateTime.locale(AppLanguage.current.locale).year().month(.abbreviated).day())))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func trend(_ points: [PeriodCost], summary s: CostSummary) -> some View {
        let bakery = skin == .biscuitJournal
        let palette = skin.palette(colorScheme)
        if !points.isEmpty && (hideCosts ? s.totalTokens > 0 : s.total > 0) {
            if bakery || !modules.contains(.summary) {
                HStack {
                    if hideCosts {
                        Text("Token trend").font(.callout.bold())
                    } else {
                        Text("Cost trend").font(.callout.bold())
                    }
                    Spacer()
                    Text(verbatim: hideCosts ? AppLanguage.current.text("tokens") : "USD").font(.caption.monospaced()).foregroundStyle(.secondary)
                }.padding(.top, 5)
            }
            Chart(points) {
                BarMark(x: .value("Time", $0.start, unit: model.costRange.chartUnit),
                        y: hideCosts ? .value("Tokens", Double($0.tokens)) : .value("USD", $0.cost))
                    .foregroundStyle(by: .value("Provider", $0.provider.rawValue))
            }
            .chartForegroundStyleScale(domain: palette.chartScale(points.map(\.provider)).domain, range: palette.chartScale(points.map(\.provider)).range)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    if hideCosts {
                        AxisValueLabel { if let v = value.as(Double.self) { Text(Fmt.tokens(Int(v))) } }
                    } else {
                        AxisValueLabel(format: .currency(code: "USD").precision(.fractionLength(0...4)))
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) {
                    if model.costRange == .today {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).hour())
                    } else {
                        AxisValueLabel(format: .dateTime.locale(AppLanguage.current.locale).month(.abbreviated).day())
                    }
                }
            }
            .chartLegend(.hidden)
            .frame(height: 96)
            .chartOverlay { chart in
                GeometryReader { geo in
                    if let anchor = chart.plotFrame, let first = points.first, let last = points.last {
                        let plot = geo[anchor]
                        TrendDayControl(first: first.start, last: last.start, dateAt: { x in
                            chart.value(atX: x, as: Date.self)
                        }, open: { day in
                            UsageWindow.show(model: model, .day(day, .all))
                        })
                        .frame(width: plot.width, height: plot.height)
                        .position(x: plot.midX, y: plot.midY)
                    }
                }
            }
        } else if !modules.contains(.summary) {
            Text("No recorded usage in this period").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func modelRows(_ s: CostSummary, date: Date) -> some View {
        let lines = s.models(hidingCosts: hideCosts)
        return DisclosureGroup(isExpanded: $showModels) {
            VStack(spacing: 4) {
                if lines.isEmpty {
                    Text("No recorded usage in this period").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(lines) { line in
                    Button {
                        UsageWindow.show(model: model, .details(model.costRange, date, model: line.key))
                    } label: {
                        HStack {
                            Text(line.key).font(.caption)
                            Spacer()
                            if hideCosts {
                                Text(Fmt.tokens(line.tokens)).font(.caption.monospacedDigit())
                            } else {
                                Text(Fmt.tokens(line.tokens)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(s.amount(for: line) ?? AppLanguage.current.text("No price"))
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 70, alignment: .trailing)
                            }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("By model")
                }
            }
            .padding(.top, 4)
        } label: {
            Text("By model").font(.caption)
        }
    }

    private func costRow(_ name: String, _ b: Bucket?, tint: Color? = nil) -> some View {
        let isAccount = tint == nil
        return HStack(spacing: 8) {
            if let tint { Circle().fill(tint).frame(width: 6, height: 6) }
            Text(name)
                .font(isAccount ? .caption : .callout)
                .foregroundStyle(isAccount ? .secondary : .primary)
                .padding(.leading, isAccount ? 22 : 0)
            Spacer(minLength: 0)
            if hideCosts {
                // Tokens move into the primary column.
                Text(Fmt.tokens(b?.tokens ?? 0) + " tok")
                    .font((isAccount ? Font.caption : .callout).monospacedDigit())
                    .frame(width: 80, alignment: .trailing)
            } else {
                Text(Fmt.tokens(b?.tokens ?? 0) + " tok")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .trailing)
                Text(Fmt.usd(b?.cost ?? 0))
                    .font((isAccount ? Font.caption : .callout).monospacedDigit())
                    .frame(width: 80, alignment: .trailing)
            }
        }
    }
}


/// Keep a single keyboard stop even when the chart contains years of history.
/// Pointer hits still use the chart's date scale, including on DST transition days.
private struct TrendDayControl: View {
    let first: Date
    let last: Date
    let dateAt: (CGFloat) -> Date?
    let open: (Date) -> Void
    @State private var selected: Date?
    @FocusState private var focused: Bool

    private var calendar: Calendar { AppCalendar.current }
    private var bounds: ClosedRange<Date> { calendar.startOfDay(for: first)...calendar.startOfDay(for: last) }
    private var day: Date {
        if let selected, bounds.contains(selected) { return selected }
        return bounds.upperBound
    }

    private func move(_ delta: Int) {
        guard let next = calendar.date(byAdding: .day, value: delta, to: day) else { return }
        let date = calendar.startOfDay(for: next)
        if bounds.contains(date) { selected = date }
    }

    var body: some View {
        let label = day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted,
                                                  locale: AppLanguage.current.locale, calendar: calendar,
                                                  timeZone: calendar.timeZone))
        Color.clear.contentShape(Rectangle())
            .onTapGesture { point in
                guard let date = dateAt(point.x) else { return }
                open(min(max(calendar.startOfDay(for: date), bounds.lowerBound), bounds.upperBound))
            }
            .focusable()
            .focused($focused)
            .onKeyPress(.leftArrow) { move(-1); return .handled }
            .onKeyPress(.rightArrow) { move(1); return .handled }
            .onKeyPress(keys: [.return, .space]) { _ in open(day); return .handled }
            .overlay(alignment: .topTrailing) {
                if focused {
                    Text(label).font(.caption).padding(3).background(.regularMaterial, in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: first) { _, _ in selected = nil }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Show this day’s usage")
            .accessibilityValue(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(day) }
            .accessibilityAdjustableAction { direction in move(direction == .increment ? 1 : -1) }
            .help("Show this day’s usage")
    }
}
