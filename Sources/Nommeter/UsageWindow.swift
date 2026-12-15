import AppKit
import SwiftUI

@MainActor
enum UsageWindow {
    private static let dashboard = DesktopWindow()

    static func show(model: AppModel, _ destination: DashboardDestination? = nil) {
        let choices = model.usageWindowChoices
        shownChoices = choices
        if !dashboard.isOpen { choices.startWindow() }
        if let destination {
            // Going somewhere specific (a menu item, a widget) ends the guide, as skipping does.
            Onboarding.windowClosed(choices)
            choices.navigate(destination)
        }
        dashboard.show {
            UsagePagesView().environmentObject(model).environmentObject(choices)
        }
        model.refresh()
        model.requestAntigravityRefresh()
    }

    static func updateTitle() { dashboard.updateTitle() }
    static var isOpen: Bool { dashboard.isOpen }

    private static var shownChoices: UsageWindowChoices?
    fileprivate static func closed() {
        if let shownChoices { Onboarding.windowClosed(shownChoices) }
    }
}

/// The Dock icon appears while the main window is open (or always, by choice), so the window can be found
/// with ⌘Tab and the Dock; otherwise Nommeter stays a menu bar app. Clicking the icon opens the window.
@MainActor
enum DockIcon {
    static let alwaysKey = "alwaysShowInDock"

    /// Returns true when the policy changed.
    @discardableResult
    static func update(windowOpen: Bool? = nil) -> Bool {
        let open = windowOpen ?? UsageWindow.isOpen
        let policy: NSApplication.ActivationPolicy = open || UserDefaults.standard.bool(forKey: alwaysKey) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return false }
        NSApp.setActivationPolicy(policy)
        return true
    }

    /// After the window closes: drop the icon, and if none of our titled windows (the focus timer) are left,
    /// hand focus back to the app the user was in instead of leaving a windowless app active.
    static func windowClosed() {
        DispatchQueue.main.async {
            guard update(), NSApp.activationPolicy() == .accessory else { return }
            if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.hide(nil) }
        }
    }
}

@MainActor
private final class DesktopWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    var isOpen: Bool { window != nil }

    func updateTitle() {
        window?.title = AppLanguage.current.text("Nommeter · Dashboard")
    }

    func show<Content: View>(_ content: () -> Content) {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: content()))
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.isReleasedWhenClosed = false
            panel.setContentSize(NSSize(width: 1030, height: 720))
            panel.center()
            panel.setFrameAutosaveName("NommeterWorkspace")
            panel.delegate = self
            window = panel
            updateTitle()
        }
        let becameRegular = DockIcon.update(windowOpen: true)
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        if becameRegular {
            // A policy change takes effect on the next turn: activate again so the app's menu bar and key window follow.
            DispatchQueue.main.async { [weak self] in
                NSApp.activate(ignoringOtherApps: true)
                self?.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        UsageWindow.closed()
        DockIcon.windowClosed()
    }
}

/// The secondary navigation used by Accounts and Settings.
struct DetailSplit<Sidebar: View, Detail: View>: View {
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        HStack(spacing: 0) {
            sidebar().listStyle(.sidebar).scrollContentBackground(.hidden).frame(width: 188)
            Divider()
            detail()
        }
    }
}

/// Only preference categories belong in the Settings sidebar.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case appearance = "Appearance"
    case focus = "Focus"
    case notifications = "Notifications"
    case accounts = "Accounts"
    case prices = "Prices"
    case data = "Data"
    #if ONLINE
    case online = "Online features"
    #endif
    case about = "About"

    var id: Self { self }

    static var preferences: [Self] {
        allCases.filter { ![.appearance, .accounts, .about].contains($0) }
    }
}

struct PreferencesView: View {
    let settingsPane: SettingsPane
    @EnvironmentObject private var choices: UsageWindowChoices
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @State private var loginStatus = LoginItem.statusText
    @State private var loginError: String?
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    @AppStorage(DockIcon.alwaysKey) private var alwaysInDock = false
    @AppStorage(ClassicBackground.key) private var classicBackground = ClassicBackground.system
    @AppStorage(MenuSkin.preferenceKey) private var menuSkin = MenuSkin.system
    @Environment(\.colorScheme) private var scheme

    @AppStorage(QuotaDesign.preferenceKey) private var quotaDesign = QuotaDesign.classic
    @AppStorage(MenuBarIconStyle.key) private var menuBarIcon = ""

    var body: some View {
        Group {
            if settingsPane == .accounts {
                AccountsPage()
            } else if settingsPane == .prices {
                PriceSettings()
            } else {
                Form { paneContent }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
            }
        }
            .id(settingsPane)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                loginStatus = LoginItem.statusText
            }
    }

    @ViewBuilder private var paneContent: some View {
        switch settingsPane {
        case .general:
            generalSection
            DateTimeSections()
        case .appearance:
            styleSection
            panelSection
            menuBarSection
        case .focus:
            FocusSettingsSections()
        case .notifications:
            NotificationSettingsSections()
        case .accounts, .prices:
            EmptyView()  // Own their forms, see body
        case .data:
            DataSections()
        case .about:
            AboutSections()
        #if ONLINE
        case .online:
            OnlineFeaturesSection()
        #endif
        }
    }

    private var generalSection: some View {
        Section("General") {
            Picker("Language", selection: $language) {
                Text("System language").tag(AppLanguage.system)
                ForEach(AppLanguage.available, id: \.self) { code in
                    Text(verbatim: AppLanguage.name(code)).tag(AppLanguage(rawValue: code))
                }
            }
            Toggle("Open at login", isOn: Binding(get: { loginStatus == "enabled" }, set: { enabled in
                do { try LoginItem.set(enabled); loginError = nil }
                catch { loginError = error.localizedDescription }
                loginStatus = LoginItem.statusText
            }))
            if let loginError { Text(loginError).foregroundStyle(.secondary) }
            else if loginStatus != "enabled" && loginStatus != "off" { Text(AppLanguage.current.text(loginStatus)) }
            Toggle(isOn: $hideCosts) {
                Text("Hide costs")
                Text("Show token counts instead of API-equivalent costs in the panel, charts, reports and receipts. Prices stay in Settings → Prices.")
            }
            Toggle(isOn: $alwaysInDock) {
                Text("Always show in Dock")
                Text("Otherwise the Dock icon appears only while this window is open. Click it to open the dashboard.")
            }
            .onChange(of: alwaysInDock) { _, _ in DockIcon.update() }
            LabeledContent {
                Button("Run tutorial") { Onboarding.show(model: model) }
            } label: {
                Text("Tutorial")
                Text("Walk through language, accounts, style, alerts and startup again.")
            }
        }
    }

    /// The two recommended looks, one click each; the fitting room keeps every combination.
    private var styleSection: some View {
        Section("Style") {
            HStack(spacing: 12) {
                styleCard(bakery: true)
                styleCard(bakery: false)
            }
            .padding(.vertical, 4)
            LabeledContent {
                Button("More looks…") { choices.navigate(.page(.fitting)) }
            } label: {
                Text("Current look")
                Text(verbatim: menuSkin.panelTitle(classicBackground) + " · " + quotaDesign.title)
            }
        }
    }

    private func applyLook(_ skin: MenuSkin, _ design: QuotaDesign) {
        let timerChanged = menuSkin.usesPomodoro != skin.usesPomodoro
        menuSkin = skin
        if timerChanged { Notifier.shared.syncOven() }
        quotaDesign = design
    }

    private func styleCard(bakery: Bool) -> some View {
        let target: MenuSkin = bakery ? .biscuitJournal : .system
        let meters = bakery ? SkinFittingRoom.shopMeters : SkinFittingRoom.classicMeters
        let selected = menuSkin == target && meters.contains(quotaDesign)
        let colors = target.palette(scheme)
        let backdrop = bakery ? colors.background : classicBackground.color(scheme)
        return Button {
            if !selected { applyLook(target, meters[0]) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                MeterThumbnail(design: meters[0], scheme: scheme, palette: colors)
                    .frame(height: 46).frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Text(bakery ? "Biscuit Shop" : "Classic").lineLimit(1).minimumScaleFactor(0.85)
                        .font(.system(.headline, design: bakery ? .serif : .default))
                    if bakery {
                        Text("Top pick").font(.caption2.bold())
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .foregroundStyle(.white)
                            .background(Color(red: 0.62, green: 0.27, blue: 0.08), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(bakery ? (scheme == .dark ? Color(red: 0.95, green: 0.91, blue: 0.84) : Color(red: 0.40, green: 0.25, blue: 0.14))
                                        : Color.primary)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(backdrop ?? Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).padding(7) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var panelSection: some View {
        Section("Menu panel") {
            LabeledContent("Modules and order") {
                Button("Customize panel…") { choices.navigate(.page(.panel)) }
            }
        }
    }

    private var menuBarSection: some View {
        Section("Menu bar") {
            Picker("Show limits for", selection: Binding(
                get: { model.menuBarPlan == "unknown" ? "" : model.menuBarPlan },
                set: { model.menuBarPlan = $0 }
            )) {
                Text("Automatic").tag("")
                ForEach(model.codexLimits.filter { $0.plan != "unknown" }, id: \.plan) { snap in
                    Text(AccountNames.labelled(snap.plan)).tag(snap.plan)
                }
                if model.claudeAccounts.count > 1 {
                    ForEach(model.claudeAccounts, id: \.id) { limits in
                        Text(model.claudeName(limits)).tag(limits.id)
                    }
                } else {
                    Text(verbatim: model.claudeAccounts.first.map { model.claudeName($0) } ?? "Claude").tag("claude")
                }
                ForEach(model.antigravityLimits?.snapshots ?? [], id: \.snapshot.plan) { item in
                    Text(verbatim: item.name).tag(item.snapshot.plan)
                }
                let claudeTags = model.claudeAccounts.count > 1 ? model.claudeAccounts.map(\.id) : ["claude"]
                if !model.menuBarPlan.isEmpty && model.menuBarPlan != "unknown" && !claudeTags.contains(model.menuBarPlan) &&
                    !model.codexLimits.contains(where: { $0.plan == model.menuBarPlan }) &&
                    model.antigravityLimits?.snapshots.contains(where: { $0.snapshot.plan == model.menuBarPlan }) != true {
                    let plan = model.menuBarPlan
                    Text(AntigravityLimits.isLimit(plan) ? AntigravityLimits.displayName(for: plan) :
                            ClaudeAccounts.isClaudeLimit(plan) ? "Claude" : AccountNames.labelled(plan))
                        .tag(model.menuBarPlan)
                }
            }
            Picker(selection: Binding(get: { MenuBarIconStyle.sanitized(menuBarIcon) }, set: { menuBarIcon = $0 })) {
                Text("Bars (default)").tag("")
                Text("Follow quota display").tag(MenuBarIconStyle.follow)
                Divider()
                ForEach(MenuBarIconStyle.designs, id: \.self) { design in
                    Text(design.title).tag(design.rawValue)
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Menu bar icon")
                    Image(nsImage: model.menuBarImage(style: MenuBarIconStyle.resolve(menuBarIcon, quotaDesign: quotaDesign)))
                        .foregroundStyle(.primary)
                }
            }
        }
    }

}

/// Renames one Codex account; an empty name falls back to the plan name.
struct AccountNameField: View {
    let plan: String
    @EnvironmentObject private var model: AppModel
    @State private var name: String

    init(plan: String) {
        self.plan = plan
        _name = State(initialValue: AccountNames.custom[plan] ?? "")
    }

    var body: some View {
        let isClaude = ClaudeAccounts.isClaude(plan)
        let defaultName = isClaude ? ClaudeAccounts.defaultName(plan) : AccountNames.planName(plan)
        TextField((isClaude ? "Claude · " : "Codex · ") + defaultName, text: $name, prompt: Text(defaultName))
            .onChange(of: name) { _, value in model.renameAccount(plan, to: value) }
    }
}
