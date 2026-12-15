import AppKit
import SwiftUI

/// The first-run guide, shown full-page inside the dashboard: language and time, Claude limits, style, where things are.
enum Onboarding {
    static let doneKey = "onboardingDone"
    static var done: Bool { UserDefaults.standard.bool(forKey: doneKey) }
    static let url = URL(string: "\(Edition.urlScheme)://guide")!

    /// Opens the guide on a new install. Someone who already has saved history has used Nommeter
    /// before this guide existed, so they are not interrupted.
    /// `hadHistory` is read before AppModel exists: its first scan writes the ledger straight away.
    @MainActor static func showIfNew(model: AppModel, hadHistory: Bool) {
        guard !done else { return }
        if hadHistory {
            UserDefaults.standard.set(true, forKey: doneKey)
            return
        }
        show(model: model)
    }

    @MainActor static func show(model: AppModel) {
        UsageWindow.show(model: model)
        model.usageWindowChoices.guidePlatforms = nil
        model.usageWindowChoices.guideStep = .welcome
        model.usageWindowChoices.showingGuide = true
    }

    /// Closing the window part way through counts as skipping.
    @MainActor static func windowClosed(_ choices: UsageWindowChoices) {
        guard choices.showingGuide else { return }
        choices.showingGuide = false
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    enum Step: Int, CaseIterable {
        case welcome, language, platforms, codex, claude, antigravity, style, alerts, ready
    }

    static func steps(selected: Set<Provider>, hasCodexAccounts: Bool) -> [Step] {
        var result: [Step] = [.welcome, .language, .platforms]
        if selected.contains(.codex) && hasCodexAccounts { result.append(.codex) }
        if selected.contains(.claude) { result.append(.claude) }
        if selected.contains(.antigravity) { result.append(.antigravity) }
        result.append(contentsOf: [.style, .alerts, .ready])
        return result
    }

    static func initialPlatforms(detected: Set<Provider>, defaults: UserDefaults = .standard) -> Set<Provider> {
        let mainSet = Set(AccountsPage.main)
        if defaults.bool(forKey: doneKey) {
            let listedRaw = defaults.string(forKey: AccountsPage.listedKey) ?? ""
            if listedRaw == "-" { return [] }
            if listedRaw.isEmpty { return mainSet }
            return Set(listedRaw.split(separator: ",").compactMap { Provider(rawValue: String($0)) }).intersection(mainSet)
        }
        let found = detected.intersection(mainSet)
        return found.isEmpty ? mainSet : found
    }

    /// Syncs the platform choice to the Accounts sidebar list and menu panel switches without changing what's counted.
    static func applyPlatforms(_ selected: Set<Provider>, defaults: UserDefaults = .standard) {
        let mainRaw = Set(AccountsPage.main.map(\.rawValue))
        let existingNonMain: Set<String>
        let listedRaw = defaults.string(forKey: AccountsPage.listedKey) ?? ""
        if listedRaw == "-" {
            existingNonMain = []
        } else if listedRaw.isEmpty {
            let legacy = defaults.string(forKey: AccountsPage.legacyPinnedKey) ?? ""
            existingNonMain = Set(legacy.split(separator: ",").map(String.init)).subtracting(mainRaw)
        } else {
            existingNonMain = Set(listedRaw.split(separator: ",").map(String.init)).subtracting(mainRaw)
        }
        let chosenMain = Set(selected.filter { AccountsPage.main.contains($0) }.map(\.rawValue))
        let next = existingNonMain.union(chosenMain)
        defaults.set(next.isEmpty ? "-" : next.sorted().joined(separator: ","), forKey: AccountsPage.listedKey)
        defaults.set(selected.contains(.codex), forKey: ProviderVisibility.codexKey)
        defaults.set(selected.contains(.claude), forKey: ProviderVisibility.claudeKey)
        defaults.set(selected.contains(.antigravity), forKey: AntigravityLimits.panelVisibleKey)
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(AppCalendar.weekStartKey) private var weekStart = 0
    @AppStorage(AppCalendar.timeZoneKey) private var timeZone = ""
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(QuotaDesign.preferenceKey) private var design = QuotaDesign.classic
    @Environment(\.colorScheme) private var scheme
    /// Kept outside the view: changing the language rebuilds the window.
    @Binding var step: Onboarding.Step
    @State private var copiedClaude = false
    @State private var copiedAntigravity = false
    /// Called when the guide ends, finished or skipped.
    var finish: () -> Void = {}

    init(step: Binding<Onboarding.Step>, finish: @escaping () -> Void = {}) {
        _step = step
        self.finish = finish
    }

    /// The guide always wears the shop's warm paper and brown ink, whatever style is picked.
    private var warm: MenuPalette { MenuSkin.biscuitJournal.palette(scheme) }
    private var ink: Color { warm.claude }
    private var brown: Color { scheme == .dark ? Color(red: 0.95, green: 0.91, blue: 0.84) : Color(red: 0.40, green: 0.25, blue: 0.14) }

    private static func art(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "webp").flatMap(NSImage.init(contentsOf:))
    }
    private static let standing = art("ShopkeeperStanding")
    private static let tray = art("ShopkeeperTray")

    var body: some View {
        VStack(spacing: 0) {
            progress.padding(.top, 28).opacity(step == .welcome ? 0 : 1).accessibilityHidden(step == .welcome)
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        page
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, 32).padding(.vertical, 26)
                    // Centred in the window, a little above the middle; scrolls when the window is short.
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height * 0.88)
                }
            }
            Divider()
            controls.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .overlay(alignment: .topTrailing) {
            if step == .welcome { languageSwitch.padding(18) }
        }
        .background(warm.background ?? Color(nsColor: .windowBackgroundColor))
        .tint(ink)
        .onChange(of: weekStart) { _, _ in model.calendarChanged() }
        .onChange(of: timeZone) { _, _ in model.calendarChanged() }
    }

    private var progress: some View {
        let visibleSteps = Array(activeSteps.dropFirst())
        let currentIdx = visibleSteps.firstIndex(of: step) ?? 0
        return HStack(spacing: 6) {
            ForEach(Array(visibleSteps.enumerated()), id: \.element) { idx, item in
                Capsule().fill(idx <= currentIdx ? ink : brown.opacity(0.15))
                    .frame(width: item == step ? 22 : 8, height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(AppLanguage.current.format("Step %ld of %ld", currentIdx + 1, max(1, visibleSteps.count)))
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .welcome: welcomePage
        case .language: languagePage
        case .platforms: platformsPage
        case .codex: codexPage
        case .claude: claudePage
        case .antigravity: antigravityPage
        case .style: stylePage
        case .alerts: alertsPage
        case .ready: readyPage
        }
    }

    private func title(_ text: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.system(.title2, design: .serif).bold()).foregroundStyle(brown)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Nom's line at the top of a step: a small shopkeeper and a speech bubble.
    private func nomSays(_ line: LocalizedStringKey) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if let nom = Self.standing {
                Image(nsImage: nom).resizable().scaledToFit().frame(width: 44, height: 62).accessibilityHidden(true)
            }
            Text(line)
                .font(.system(.callout, design: .rounded)).foregroundStyle(brown)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.white.opacity(scheme == .dark ? 0.08 : 0.7), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(brown.opacity(0.15)))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 0. Welcome

    private var welcomePage: some View {
        VStack(spacing: 14) {
            if let nom = Self.standing {
                Image(nsImage: nom).resizable().scaledToFit().frame(height: 170).accessibilityHidden(true)
            }
            NomNomNom(color: brown)
            Text("I'm Nom, keeper of this little biscuit shop. Let's get it open together — it only takes a minute.")
                .font(.system(.title3, design: .rounded)).foregroundStyle(brown.opacity(0.8))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// The welcome page's corner switch, each language written in itself, so it can be found
    /// before anything else is readable.
    private var languageSwitch: some View {
        HStack(spacing: 2) {
            ForEach(AppLanguage.available, id: \.self) { code in
                let on = language.identifier == code
                Button { language = AppLanguage(rawValue: code) } label: {
                    Text(verbatim: AppLanguage.name(code))
                        .font(.callout.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : brown)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .background(on ? ink : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(scheme == .dark ? 0.08 : 0.6), in: Capsule())
        .overlay(Capsule().strokeBorder(brown.opacity(0.15)))
    }

    // MARK: 1. Language and time

    private func languageChoice(_ choice: AppLanguage) -> some View {
        let on = language == choice
        return Button { language = choice } label: {
            VStack(alignment: .leading, spacing: 3) {
                if choice == .system {
                    Text("System language").font(.headline)
                    Text(verbatim: AppLanguage.name(AppLanguage.system.identifier)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: AppLanguage.name(choice.rawValue)).font(.headline)
                    Text(verbatim: " ").font(.caption)
                }
            }
            .foregroundStyle(brown)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(scheme == .dark ? 0.06 : (on ? 0.85 : 0.45)), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(on ? ink : brown.opacity(0.14), lineWidth: on ? 2 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(ink).padding(7) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var languagePage: some View {
        Group {
            nomSays("First, which language do you read and which clock do you live by? Then the ledger adds up right.")
            title("Language and time", "Days, weeks and months in charts, reports and widgets are counted in this time zone.")
            HStack(spacing: 10) {
                languageChoice(.system)
                ForEach(AppLanguage.available, id: \.self) { code in languageChoice(AppLanguage(rawValue: code)) }
            }
            Form {
                Picker("Time zone", selection: $timeZone) {
                    Text(AppLanguage.current.format("Mac setting (%@)", DateTimeSections.zoneName(AppCalendar.macTimeZone))).tag("")
                    ForEach(TimeZone.knownTimeZoneIdentifiers.sorted(), id: \.self) { id in
                        Text(verbatim: DateTimeSections.zoneName(id)).tag(id)
                    }
                }
                Picker("Weeks start on", selection: $weekStart) {
                    Text(AppLanguage.current.format("Mac setting (%@)", DateTimeSections.weekday(Calendar.current.firstWeekday))).tag(0)
                    ForEach([1, 2, 7], id: \.self) { day in Text(verbatim: DateTimeSections.weekday(day)).tag(day) }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: 120)
            .padding(.horizontal, -20)
        }
    }

    // MARK: 2. Platforms and per-platform setup

    private var codexFound: Bool { !model.codexLimits.isEmpty || model.result?.entries.contains { $0.provider == .codex } == true }
    private var claudeFound: Bool { model.result?.entries.contains { $0.provider == .claude } == true || ProviderVisibility.claudeInstalled }
    private var limitsReceived: Bool { !model.claudeAccounts.isEmpty }
    private var antigravityFound: Bool { model.result?.entries.contains { $0.provider == .antigravity } == true }
    private var antigravityLimitsReceived: Bool { model.antigravityLimits != nil }

    private var detectedMain: Set<Provider> {
        var found = Set<Provider>()
        if codexFound { found.insert(.codex) }
        if claudeFound || limitsReceived { found.insert(.claude) }
        if antigravityFound || antigravityLimitsReceived { found.insert(.antigravity) }
        return found
    }

    private var detectedOther: [Provider] {
        guard let entries = model.result?.entries else { return [] }
        let present = Set(entries.map(\.provider))
        return AccountsPage.order.filter { !AccountsPage.main.contains($0) && present.contains($0) }
    }

    private var selectedPlatforms: Set<Provider> {
        choices.guidePlatforms ?? Onboarding.initialPlatforms(detected: detectedMain)
    }

    private var activeSteps: [Onboarding.Step] {
        Onboarding.steps(selected: selectedPlatforms, hasCodexAccounts: !model.knownCodexPlans.isEmpty)
    }

    private func togglePlatform(_ provider: Provider) {
        var next = selectedPlatforms
        if next.contains(provider) { next.remove(provider) } else { next.insert(provider) }
        choices.guidePlatforms = next
    }

    private var platformsPage: some View {
        Group {
            nomSays("Which platforms do you use? We'll set up only the ones you pick.")
            title("Choose your platforms", "Codex, Claude Code and Antigravity are the main platforms with both usage and plan limits.")
            if model.result == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading local logs…").font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 10) {
                platformCard(.codex, subtitle: "Local logs & limits · Ready out of the box", detected: codexFound)
                platformCard(.claude, subtitle: "Local logs · Plugin needed for limits", detected: claudeFound || limitsReceived)
                platformCard(.antigravity, subtitle: "Local logs · Helper needed for limits", detected: antigravityFound || antigravityLimitsReceived)
            }
            .onChange(of: model.result != nil) { _, loaded in
                if loaded && choices.guidePlatforms == nil {
                    choices.guidePlatforms = Onboarding.initialPlatforms(detected: detectedMain)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if !detectedOther.isEmpty {
                    let list = joinNames(detectedOther.map(\.displayName))
                    Text(AppLanguage.current.format("Also detected local logs for %@. They are counted automatically; manage them in Accounts → More sources.", list))
                    Text(AppLanguage.current.format("Currently, %@ only track usage and are in beta.", list))
                } else {
                    Text("Manage other local usage sources in Accounts → More sources.")
                    Text("Currently, these sources only track usage and are in beta.")
                }
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func joinNames(_ items: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = AppLanguage.current.locale
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }

    private func platformCard(_ provider: Provider, subtitle: LocalizedStringKey, detected: Bool) -> some View {
        let on = selectedPlatforms.contains(provider)
        return Button { togglePlatform(provider) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(verbatim: provider.displayName).font(.headline)
                        if detected {
                            Text("Detected")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .foregroundStyle(Color(red: 0.22, green: 0.44, blue: 0.22))
                                .background(Color(red: 0.36, green: 0.56, blue: 0.33).opacity(0.16), in: Capsule())
                        }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? ink : brown.opacity(0.3))
            }
            .foregroundStyle(brown)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(scheme == .dark ? 0.06 : (on ? 0.85 : 0.45)), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(on ? ink : brown.opacity(0.14), lineWidth: on ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var codexPage: some View {
        let codexPlans = model.knownCodexPlans
        return Group {
            nomSays("Codex limits come straight from its logs — nothing extra to install.")
            title("Codex", "Give your Codex accounts custom names if you like, or leave them blank to use the plan name.")
            VStack(alignment: .leading, spacing: 10) {
                statusRow(codexFound, found: "Codex logs found", missing: "No Codex logs yet")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            if !codexPlans.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Account names").font(.headline).foregroundStyle(brown)
                    Form {
                        ForEach(codexPlans, id: \.self) { AccountNameField(plan: $0) }
                    }
                    .formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true)
                    .frame(height: CGFloat(codexPlans.count) * 36 + 40)
                    .padding(.horizontal, -20).padding(.vertical, -8)
                    Text("Optional. Leave a name empty to use the plan name.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Extra Codex folders can be added later in Accounts → Codex.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var claudePage: some View {
        let claudeNames = model.namableClaudeAccounts
        return Group {
            nomSays("Claude Code doesn't log its plan limits, so a small plugin brings them over.")
            title("Claude Code", "Costs come from local logs; the optional Claude Code plugin reports 5-hour and weekly limits.")
            VStack(alignment: .leading, spacing: 10) {
                if model.result == nil {
                    HStack { ProgressView().controlSize(.small); Text("Reading local logs…").foregroundStyle(.secondary) }
                } else {
                    statusRow(claudeFound, found: "Claude Code logs found", missing: "No Claude Code logs yet")
                    statusRow(limitsReceived, found: "Claude limits received", missing: "No Claude limits yet")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            if !claudeNames.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Account names").font(.headline).foregroundStyle(brown)
                    Form {
                        ForEach(claudeNames, id: \.self) { AccountNameField(plan: $0) }
                    }
                    .formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true)
                    .frame(height: CGFloat(claudeNames.count) * 36 + 40)
                    .padding(.horizontal, -20).padding(.vertical, -8)
                    Text("Optional. Leave a name empty to use the plan name.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if limitsReceived {
                Text("The mod is already working. Nothing to install.").foregroundStyle(.secondary)
            } else {
                modInstall
            }
            Text("The mod runs inside Claude Code. It saves the limit numbers Claude Code reports and reads only your plan type from ~/.claude.json, never conversations. It makes no network request by default; the optional periodic lookup in Accounts → Claude has Claude Code ask Anthropic every 15 minutes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: limitsReceived) {
            guard !limitsReceived else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                model.refresh()
            }
        }
    }

    private static var antigravityInstallScript: String {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("antigravity-companion/install.sh"),
           FileManager.default.fileExists(atPath: url.path) {
            let path = url.path
            return path.contains(" ") ? "\"\(path)\"" : path
        }
        return "/Applications/Nommeter.app/Contents/Resources/antigravity-companion/install.sh"
    }

    private static var antigravityInstallCommands: String {
        """
        curl -fsSL https://antigravity.google/cli/install.sh | bash
        \(antigravityInstallScript)
        """
    }

    private var antigravityPage: some View {
        Group {
            nomSays("Antigravity's limits come from the official agy CLI helper — Nommeter itself stays offline.")
            title("Antigravity", "Costs come from local transcripts; the optional companion helper keeps 5-hour and weekly limits up to date.")
            VStack(alignment: .leading, spacing: 10) {
                if model.result == nil {
                    HStack { ProgressView().controlSize(.small); Text("Reading local logs…").foregroundStyle(.secondary) }
                } else {
                    statusRow(antigravityFound, found: "Antigravity logs found", missing: "No Antigravity logs yet")
                    statusRow(antigravityLimitsReceived, found: "Antigravity limits received", missing: "No Antigravity limits yet")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            if antigravityLimitsReceived {
                Text("The Antigravity helper is already working. Nothing to install.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(antigravityFound
                         ? "Install the official agy CLI and the companion helper in a terminal:"
                         : "If you use Antigravity later, install agy and the companion helper in a terminal:")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top) {
                        Text(verbatim: Self.antigravityInstallCommands)
                            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        Spacer(minLength: 8)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.antigravityInstallCommands, forType: .string)
                            copiedAntigravity = true
                        } label: {
                            if copiedAntigravity { Text("Copied") } else { Text("Copy") }
                        }
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    Text("Once installed, \"No Antigravity limits yet\" turns green automatically. You can also skip this and set it up later in Accounts → Antigravity.")
                        .fixedSize(horizontal: false, vertical: true)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            let panelGroups: [(id: String, name: String)] = model.antigravityLimits?.groups.map { ($0.id, $0.shortName) }
                ?? AntigravityLimits.standardGroups
            VStack(alignment: .leading, spacing: 8) {
                Text("Show in menu panel").font(.headline).foregroundStyle(brown)
                HStack(spacing: 18) {
                    ForEach(panelGroups, id: \.id) { group in
                        Toggle(isOn: Binding(get: { model.isAntigravityPanelGroupShown(group.id) },
                                             set: { model.setAntigravityPanelGroup(group.id, shown: $0) })) {
                            Text(verbatim: group.name)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .toggleStyle(.checkbox)
                Text("Only Gemini is shown in the menu panel by default to keep it compact. Dashboard always shows all groups, and you can change this anytime in Accounts → Antigravity.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            Text("One account only. Make sure agy is signed in to the same Google account as the Antigravity app or IDE: signing in to another one replaces these limits, and usage from both accounts is counted together.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: antigravityLimitsReceived) {
            guard !antigravityLimitsReceived else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                model.refresh()
            }
        }
    }

    private static let installCommands = """
        claude plugin marketplace add shengzeding/nommeter
        claude plugin install nommeter-limits@nommeter-local
        """

    private var modInstall: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if claudeFound {
                    Text("Install the mod in a terminal, then restart Claude Code:")
                } else {
                    Text("If you use Claude Code later, install the mod in a terminal, then restart Claude Code:")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                Text(verbatim: Self.installCommands)
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Spacer(minLength: 8)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.installCommands, forType: .string)
                    copiedClaude = true
                } label: {
                    if copiedClaude { Text("Copied") } else { Text("Copy") }
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            Text("After the next Claude Code reply, \"No Claude limits yet\" turns green automatically. Plans without usage limits, such as API keys, never report any. You can also skip this and install later.")
                .fixedSize(horizontal: false, vertical: true)
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func statusRow(_ ok: Bool, found: LocalizedStringKey, missing: LocalizedStringKey) -> some View {
        Label {
            if ok { Text(found) } else { Text(missing).foregroundStyle(.secondary) }
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? Color(red: 0.36, green: 0.56, blue: 0.33) : Color.secondary)
        }
    }

    // MARK: 3. Style

    private var stylePage: some View {
        Group {
            nomSays("How should the shop look? You decide.")
            title("Pick a style", "This is how the menu bar panel looks. Changes show right away.")
            HStack(spacing: 14) {
                styleCard(bakery: true)
                styleCard(bakery: false)
            }
            looks
            Text("Night and other skins, plus the panel layout, are in Style & layout in the sidebar.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @AppStorage(Tablecloth.key) private var cloth = Tablecloth.plain
    @AppStorage(ClassicBackground.key) private var classicBackground = ClassicBackground.system

    private var bakery: Bool { SkinFittingRoom.shopMeters.contains(design) || skin == .biscuitJournal }

    /// Every meter of the chosen family, and its tablecloth or background colour.
    private var looks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Meter").font(.headline).foregroundStyle(brown)
            let meters = bakery ? SkinFittingRoom.shopMeters : SkinFittingRoom.classicMeters
            HStack(spacing: 8) {
                ForEach(meters, id: \.self) { meter in
                    tile(selected: design == meter, action: { design = meter }) {
                        MeterThumbnail(design: meter, scheme: scheme, palette: skin.palette(scheme))
                            .frame(height: 46).frame(maxWidth: .infinity)
                        Text(meter.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
            if bakery {
                BakeryBackgroundPicker(selection: $cloth)
            } else {
                Text("Background color").font(.headline).foregroundStyle(brown)
                HStack(spacing: 8) {
                    ForEach(ClassicBackground.allCases, id: \.self) { color in
                        tile(selected: classicBackground == color, action: { classicBackground = color }) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(color.color(scheme) ?? Color(nsColor: .windowBackgroundColor))
                                .frame(height: 26)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09)))
                            Text(AppLanguage.current.text(color.title)).font(.caption.weight(.medium))
                        }
                    }
                }
            }
        }
    }

    private func tile<Content: View>(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            VStack(spacing: 5) { content() }
                .foregroundStyle(brown)
                .padding(6)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(scheme == .dark ? 0.06 : (selected ? 0.85 : 0.45)), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? ink : brown.opacity(0.14), lineWidth: selected ? 2 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 5. Alerts and startup

    @ObservedObject private var notifier = Notifier.shared
    @AppStorage(DockIcon.alwaysKey) private var alwaysInDock = false
    // Read on appear: an initial value here would ask macOS every time the view is rebuilt.
    @State private var openAtLogin = false

    private func alertBinding(_ kind: LimitAlerts.Kind) -> Binding<Bool> {
        Binding(get: { _ = notifier.revision; return LimitAlerts.Settings.load().kinds.contains(kind) },
                set: { notifier.set(kind.enabledKey, $0) })
    }

    private var alerts: LimitAlerts.Settings { _ = notifier.revision; return LimitAlerts.Settings.load() }

    private var lowLevels: String {
        let levels = alerts.levels.sorted(by: >)
        guard !levels.isEmpty else { return AppLanguage.current.text("Pick the levels in Settings → Notifications.") }
        let list = ListFormatter.localizedString(byJoining: levels.map { "\($0)%" })
        return AppLanguage.current.format("At %@ left.", list)
    }

    private var alertsPage: some View {
        Group {
            nomSays("Want a little bell when the biscuit tin is running low?")
            title("Alerts and startup", "Everything here can be changed later in Settings.")
            Form {
                Section {
                    Toggle(isOn: alertBinding(.low)) {
                        Text("Running low")
                        Text(lowLevels)
                    }
                    Toggle(isOn: alertBinding(.runOut)) {
                        Text("Runs out before the reset")
                        Text("When the pace so far would use a limit up before it resets.")
                    }
                    Toggle(isOn: alertBinding(.reset)) {
                        Text("Limit resets")
                        if alerts.resetOnlyAfterLow {
                            Text("Once it ran low, tell me when it's full again.")
                        } else {
                            Text("Tell me when a limit is full again.")
                        }
                    }
                }
                Section {
                    Toggle(isOn: Binding(get: { openAtLogin }, set: { on in
                        try? LoginItem.set(on)
                        openAtLogin = LoginItem.isEnabled
                    })) {
                        Text("Open at login")
                    }
                    Toggle(isOn: $alwaysInDock) {
                        Text("Always show in Dock")
                        Text("Otherwise the Dock icon appears only while this window is open. Click it to open the dashboard.")
                    }
                    .onChange(of: alwaysInDock) { _, _ in DockIcon.update() }
                }
            }
            .formStyle(.grouped).scrollContentBackground(.hidden).scrollDisabled(true)
            .frame(height: 330)
            .onAppear { openAtLogin = LoginItem.isEnabled }
            .padding(.horizontal, -20)
            if notifier.permission == .denied {
                HStack {
                    Text("Notifications are turned off for this app in System Settings.").foregroundStyle(.red)
                    Button("Open System Settings") { notifier.openSystemSettings() }
                }.font(.caption)
            }
        }
    }

    private func styleCard(bakery: Bool) -> some View {
        let target: MenuSkin = bakery ? .biscuitJournal : .system
        let meters = bakery ? SkinFittingRoom.shopMeters : SkinFittingRoom.classicMeters
        let selected = skin == target && meters.contains(design)
        let colors = target.palette(scheme)
        return Button {
            guard !selected else { return }
            let timerChanged = skin.usesPomodoro != target.usesPomodoro
            skin = target
            design = meters[0]
            if timerChanged { Notifier.shared.syncOven() }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                MeterThumbnail(design: meters[0], scheme: scheme, palette: colors)
                    .frame(height: 80).frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if bakery {
                        Text("Biscuit Shop").font(.system(.headline, design: .serif))
                        Text("Warm and playful, with interactive meters and the focus oven.").font(.caption)
                    } else {
                        Text("Classic").font(.headline)
                        Text("Plain macOS look with bars and a Pomodoro timer.").font(.caption)
                    }
                }
                .foregroundStyle(bakery ? (scheme == .dark ? Color(red: 0.95, green: 0.91, blue: 0.84) : Color(red: 0.40, green: 0.25, blue: 0.14))
                                        : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((bakery ? colors.background : nil) ?? Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(ink).padding(9) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? ink : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 4. Where things are

    private var readyPage: some View {
        Group {
            HStack(alignment: .bottom, spacing: 16) {
                if let nom = Self.tray {
                    Image(nsImage: nom).resizable().scaledToFit().frame(height: 110).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    NomNomNom(color: brown, size: 26)
                    title("We're open!", "Fresh numbers are on the counter. Here is where to find things.")
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                pointer("menubar.rectangle", "Menu bar", "Click the Nommeter icon at the top of the screen for limits and today's usage.")
                pointer("macwindow", "This window", "Overview, statistics and reports, plus style, accounts and settings in the sidebar. While it's open, Nommeter is in the Dock.")
                pointer("square.grid.2x2", "Widgets", "Right-click the desktop, choose Edit Widgets and search for Nommeter.")
                pointer("arrow.counterclockwise", "This guide", "Run it again any time from Settings.")
            }
        }
    }

    private func pointer(_ symbol: String, _ heading: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(ink).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        let steps = activeSteps
        let idx = steps.firstIndex(of: step) ?? 0
        return HStack {
            if step != .ready {
                Button("Skip guide") { end() }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            Spacer()
            if idx > 0 {
                Button("Back") { step = steps[idx - 1] }
            }
            if step == .welcome {
                Button("Let's open up") { step = .language }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            } else if idx + 1 < steps.count {
                Button("Continue") {
                    if step == .platforms {
                        if choices.guidePlatforms == nil { choices.guidePlatforms = selectedPlatforms }
                        Onboarding.applyPlatforms(selectedPlatforms)
                        let updated = Onboarding.steps(selected: selectedPlatforms, hasCodexAccounts: !model.knownCodexPlans.isEmpty)
                        if let i = updated.firstIndex(of: .platforms), i + 1 < updated.count {
                            step = updated[i + 1]
                        } else {
                            step = .style
                        }
                    } else {
                        step = steps[idx + 1]
                    }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            } else {
                Button("Start using Nommeter") { end() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
    }

    private func end() {
        UserDefaults.standard.set(true, forKey: Onboarding.doneKey)
        finish()
    }
}

/// "Nom nom nom!" with the panel's refresh bounce: each word hops in turn, a few rounds, then rests.
private struct NomNomNom: View {
    let color: Color
    var size: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active = -1
    private static let beat = 0.22
    private static let rounds = 3

    var body: some View {
        HStack(spacing: size * 0.22) {
            ForEach(0..<3) { index in
                Text(verbatim: index == 2 ? "nom!" : "nom")
                    .opacity(active < 0 || index == active ? 1 : 0.45)
                    .offset(y: index == active ? -size * 0.18 : 0)
                    .animation(.spring(response: 0.18, dampingFraction: 0.55), value: active)
            }
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .foregroundStyle(color)
        // A few hops, then it rests: nothing keeps redrawing afterwards.
        .task {
            guard !reduceMotion else { return }
            for step in 0..<(Self.rounds * 3) {
                active = step % 3
                try? await Task.sleep(for: .seconds(Self.beat))
            }
            active = -1
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Nom nom nom!"))
    }
}
