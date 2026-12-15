import SwiftUI

/// Dashboard → Accounts: a list of sources on the left and that source's own settings on the right.
/// By default Codex, Claude Code and Antigravity are in the list; any source can be hidden from it and shown again
/// under "More sources", where it can still be opened. Every source has the same first switch (count its usage or
/// not); the three with limits also choose whether they show in the menu panel.
struct AccountsPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices
    @AppStorage(AccountsPage.listedKey) private var listedRaw = ""
    @AppStorage(AccountsPage.legacyPinnedKey) private var legacyPinned = ""
    @State private var othersSelected = false
    /// A source opened from "More sources" without being put back in the list.
    @State private var inspected: Provider?

    static let listedKey = "accountListedSources"
    /// Before sources could be hidden, only extra ones were pinned; those stay listed.
    static let legacyPinnedKey = "accountPinnedSources"
    static let main: [Provider] = [.codex, .claude, .antigravity]
    /// How common a tool is: the usual ones first, WorkBuddy always last.
    static let order: [Provider] = main + [.opencode, .copilot, .gemini, .qwen, .kimi, .deepSeek, .workBuddy]

    private static func rank(_ provider: Provider) -> Int { order.firstIndex(of: provider) ?? order.count }

    private var listedSet: Set<String> {
        if listedRaw == "-" { return [] }
        if listedRaw.isEmpty {
            return Set(Self.main.map(\.rawValue)).union(legacyPinned.split(separator: ",").map(String.init))
        }
        return Set(listedRaw.split(separator: ",").map(String.init))
    }
    private var listed: [Provider] {
        Provider.accountSources.filter { listedSet.contains($0.rawValue) }.sorted { Self.rank($0) < Self.rank($1) }
    }
    private var others: [Provider] {
        Provider.accountSources.filter { !listedSet.contains($0.rawValue) }.sorted { Self.rank($0) < Self.rank($1) }
    }

    private enum Entry: Hashable { case source(Provider), others }

    private var entry: Entry {
        !othersSelected && listed.contains(choices.provider) ? .source(choices.provider) : .others
    }

    var body: some View {
        DetailSplit {
            sidebar
        } detail: {
            Form { detail }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .id(entry)
        }
        .onChange(of: choices.provider) { _, _ in othersSelected = false; inspected = nil }
    }

    // MARK: List

    private var sidebar: some View {
        List(selection: Binding<Entry?>(get: { entry }, set: { next in
            switch next {
            case .source(let provider): othersSelected = false; inspected = nil; choices.provider = provider
            case .others: othersSelected = true; inspected = nil
            case nil: break
            }
        })) {
            ForEach(listed, id: \.self) { provider in
                HStack(spacing: 6) {
                    Text(verbatim: provider.displayName).lineLimit(1)
                    Spacer(minLength: 4)
                    if let note = status(provider) {
                        Text(verbatim: note).font(.caption).foregroundStyle(note == "!" ? .orange : .secondary)
                    }
                }
                .tag(Entry.source(provider))
            }
            if !others.isEmpty {
                if !listed.isEmpty { Divider().padding(.vertical, 2) }
                Text("More sources").tag(Entry.others)
            }
        }
    }

    /// A short word beside a source in the list: its account count, or "!" when its limits look out of date.
    private func status(_ provider: Provider) -> String? {
        if model.statsExcluded.contains(provider.rawValue) { return AppLanguage.current.text("Off") }
        switch provider {
        case .codex:
            let n = model.knownCodexPlans.count
            return n > 1 ? "\(n)" : nil
        case .claude:
            let stale = model.claudeAccounts.contains { model.claudeStale($0) != nil }
            if stale { return "!" }
            let n = max(model.claudeAccounts.count, model.knownClaudeAccounts.count)
            return n > 1 ? "\(n)" : nil
        case .antigravity:
            if let limits = model.antigravityLimits, model.antigravityStale(limits) != nil { return "!" }
            return nil
        default: return nil
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        switch entry {
        case .others:
            if let provider = inspected, others.contains(provider) {
                sourceDetail(provider, ListActions(listed: false, back: { inspected = nil }, toggle: { show(provider) }))
            } else {
                OtherSourcesDetail(others: others, show: show, open: { inspected = $0 })
            }
        case .source(let provider):
            sourceDetail(provider, ListActions(listed: true, back: nil, toggle: { hide(provider) }))
        }
    }

    @ViewBuilder private func sourceDetail(_ provider: Provider, _ actions: ListActions) -> some View {
        switch provider {
        case .codex: CodexDetail(actions: actions)
        case .claude: ClaudeDetail(actions: actions)
        case .antigravity: AntigravityDetail(actions: actions)
        default: PlainSourceDetail(provider: provider, actions: actions)
        }
    }

    private func setListed(_ set: Set<String>) {
        listedRaw = set.isEmpty ? "-" : set.sorted().joined(separator: ",")
    }

    private func show(_ provider: Provider) {
        setListed(listedSet.union([provider.rawValue]))
        othersSelected = false
        inspected = nil
        choices.provider = provider
    }

    private func hide(_ provider: Provider) {
        setListed(listedSet.subtracting([provider.rawValue]))
        othersSelected = true
        inspected = nil
    }
}

/// What a source's page needs to put it in or out of the list.
private struct ListActions {
    let listed: Bool
    let back: (() -> Void)?
    let toggle: () -> Void
}

/// A way back when the page was opened from "More sources".
private struct ListBackRow: View {
    let actions: ListActions

    var body: some View {
        if let back = actions.back {
            Section {
                Button { back() } label: { Label("More sources", systemImage: "chevron.left") }
                    .buttonStyle(.link)
            }
        }
    }
}

private struct ListToggleSection: View {
    let actions: ListActions

    var body: some View {
        Section {
            Button(AppLanguage.current.text(actions.listed ? "Hide from list" : "Show in list"), action: actions.toggle)
            Text(AppLanguage.current.text(actions.listed ? "It stays available under More sources." : "It then gets its own entry in the list on the left."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Shared pieces

/// The two layers: counting a source at all, and showing it in the menu panel.
private struct SourceSwitches: View {
    let provider: Provider
    var panel: Binding<Bool>?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let counted = !model.statsExcluded.contains(provider.rawValue)
        Section {
            Toggle(isOn: Binding(get: { counted }, set: { on in
                // Showing something that isn't counted would show nothing, so the two switches move together.
                panel?.wrappedValue = on
                model.setCounted(provider, on)
            })) {
                Text("Count usage and cost")
                Text("Off: left out of totals, charts and reports after the next refresh. Saved history is kept.")
            }
            if let panel {
                Toggle(isOn: panel) {
                    Text("Show in menu panel")
                    Text("Limits only. Switching a single account is done in its row below.")
                }
                .disabled(!counted)
            }
        }
    }
}

/// One account: its name, and where it shows. `limitID` is nil for an account the logs know but that has no limits.
private struct AccountRow: View {
    let nameKey: String
    let limitID: String?
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var notifier = Notifier.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            AccountNameField(plan: nameKey)
            if let limitID {
                let panelHidden = model.panelHidden
                let widgetHidden = Set(UserDefaults.standard.stringArray(forKey: WidgetPublishing.hiddenKey) ?? [])
                let muted = notifier.settings.muted
                HStack(spacing: 18) {
                    Toggle("Menu panel", isOn: Binding(get: { !panelHidden.contains(limitID) },
                                                       set: { model.setPanelAccount(limitID, shown: $0) }))
                    Toggle("Widget", isOn: Binding(get: { !widgetHidden.contains(limitID) },
                                                   set: { model.setWidgetAccount(limitID, shown: $0) }))
                    Toggle("Notifications", isOn: Binding(get: { !muted.contains(limitID) }, set: { on in
                        var next = muted
                        if on { next.remove(limitID) } else { next.insert(limitID) }
                        notifier.set(LimitAlerts.mutedKey, next.sorted())
                    }))
                    Spacer(minLength: 0)
                }
                .toggleStyle(.checkbox).controlSize(.small).font(.callout)
            }
        }
        .padding(.vertical, 2)
    }
}

private func folderLabel(_ folder: FolderBookmarks.Folder, read: (URL) -> Bool) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(CodexFolders.displayPath(folder.url))
        if !folder.available {
            Text("Can't be opened. Add it again if it moved.").font(.caption).foregroundStyle(.red)
        } else if !read(folder.url) {
            Text("Not read: it holds no logs, or much more than logs. Remove it and pick the folder with the logs.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The same folder list for every source: where the tool keeps its data by default, the folders added besides
/// it, "Add folder…" (for the sources that can read another folder), and one plain sentence on when that is needed.
private struct FolderSection<Extra: View>: View {
    let title: String
    let defaultPath: String
    let isRead: (URL) -> Bool
    let load: () -> [FolderBookmarks.Folder]
    let remove: (FolderBookmarks.Folder) -> Void
    let choose: (() throws -> Bool)?
    let caption: String
    let extra: Extra
    @EnvironmentObject private var model: AppModel
    @State private var folders: [FolderBookmarks.Folder]
    @State private var error: String?

    init(title: String, defaultPath: String, isRead: @escaping (URL) -> Bool,
         load: @escaping () -> [FolderBookmarks.Folder], remove: @escaping (FolderBookmarks.Folder) -> Void,
         choose: (() throws -> Bool)?, caption: String, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.title = title
        self.defaultPath = defaultPath
        self.isRead = isRead
        self.load = load
        self.remove = remove
        self.choose = choose
        self.caption = caption
        self.extra = extra()
        _folders = State(initialValue: load())
    }

    var body: some View {
        Section(title) {
            LabeledContent(defaultPath) { Text("Default").foregroundStyle(.secondary) }
            ForEach(folders, id: \.self) { folder in
                LabeledContent {
                    Button("Remove") {
                        remove(folder)
                        folders = load()
                        model.refresh()
                    }
                } label: {
                    folderLabel(folder, read: isRead)
                }
            }
            extra
            if let choose {
                Button("Add folder…") {
                    do {
                        if try choose() {
                            folders = load()
                            error = nil
                            model.refresh()
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Whether the tool's data folder is there, when it was last used and how much was counted: the first thing to
/// look at when a source shows nothing.
private struct SourceStatusSection: View {
    let provider: Provider
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var choices: UsageWindowChoices

    static func defaultFolders(_ provider: Provider) -> [URL] {
        switch provider {
        case .codex: [CodexFolders.defaultRoot.appendingPathComponent("sessions")]
        case .claude: [ClaudeFolders.defaultRoot.appendingPathComponent("projects")]
        case .workBuddy: [WorkBuddyScanState.projects]
        case .qwen: [QwenScanState.projects, QwenScanState.usage]
        case .deepSeek: [DeepSeekScanState.root]
        case .gemini: [realHome.appendingPathComponent(".gemini/tmp")]
        default: SourceFolders.defaultFolders(provider).filter { $0.lastPathComponent != ".copilot" }
        }
    }

    var body: some View {
        let counted = !model.statsExcluded.contains(provider.rawValue)
        let folders = Self.defaultFolders(provider)
        let present = folders.contains { FileManager.default.fileExists(atPath: $0.path) }
        let mine = model.result?.entries.filter { $0.provider == provider } ?? []
        let latest = mine.map(\.date).max()
        Section("Status") {
            LabeledContent("Data folder") {
                Text(AppLanguage.current.text(present ? "Found" : "Not found")).foregroundStyle(present ? Color.secondary : Color.orange)
            }
            if counted {
                LabeledContent("Last usage") {
                    HStack(spacing: 10) {
                        Text(verbatim: latest.map { Fmt.ago($0) } ?? "–").foregroundStyle(.secondary)
                        if let latest {
                            Button("View usage") { choices.navigate(.day(latest, UsageScope.of(provider))) }
                        }
                    }
                }
                LabeledContent("Responses counted", value: mine.reduce(0) { $0 + $1.replyCount }.formatted())
            } else {
                Text("Not counted").foregroundStyle(.secondary)
            }
            if !present && mine.isEmpty && model.result != nil {
                Text("Nothing to read yet. If you use this tool with its data in another folder, add that folder below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// What a helper does, what it may touch and what it can't see: folded, so the page stays short.
private struct PluginInfo: View {
    let title: String
    let how: [String]
    let access: [String]
    let blind: [String]

    var body: some View {
        DisclosureGroup(title) {
            VStack(alignment: .leading, spacing: 12) {
                block("How it works", how)
                block("What it can do", access)
                block("What it can't see", blind)
            }
            .padding(.top, 6)
        }
    }

    private func block(_ heading: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppLanguage.current.text(heading)).font(.subheadline.weight(.semibold))
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                    Text(verbatim: line).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Codex

private struct CodexDetail: View {
    let actions: ListActions
    @EnvironmentObject private var model: AppModel
    @AppStorage(ProviderVisibility.codexKey) private var showCodex = true

    var body: some View {
        ListBackRow(actions: actions)
        SourceSwitches(provider: .codex, panel: $showCodex)
        SourceStatusSection(provider: .codex)
        Section("Accounts") {
            ForEach(model.knownCodexPlans, id: \.self) { plan in
                AccountRow(nameKey: plan, limitID: model.codexLimits.contains { $0.plan == plan } ? plan : nil)
            }
            if model.knownCodexPlans.isEmpty {
                Text("No Codex accounts found yet.").foregroundStyle(.secondary)
            }
            Text("Codex accounts are told apart by the account each session signs in with and named after their plan. Leave a name empty to use the plan name.")
                .font(.caption).foregroundStyle(.secondary)
        }
        FolderSection(title: AppLanguage.current.text("Codex folders"), defaultPath: CodexFolders.displayPath(CodexFolders.defaultRoot),
                      isRead: CodexFolders.isRead, load: { CodexFolders.listed }, remove: CodexFolders.remove,
                      choose: { try CodexFolders.choose() },
                      caption: AppLanguage.current.text("Only needed if you run Codex with another home folder. Only its session logs are read."))
        ListToggleSection(actions: actions)
    }
}

// MARK: - Claude Code

private struct ClaudeDetail: View {
    let actions: ListActions
    @EnvironmentObject private var model: AppModel
    @AppStorage(ProviderVisibility.claudeKey) private var showClaude = true
    @State private var collectionError: String?
    @State private var hintError: String?

    var body: some View {
        ListBackRow(actions: actions)
        SourceSwitches(provider: .claude, panel: $showClaude)
        SourceStatusSection(provider: .claude)
        Section("Accounts") {
            ForEach(model.namableClaudeAccounts, id: \.self) { key in
                AccountRow(nameKey: key, limitID: model.claudeAccounts.first { $0.account == key }?.id)
            }
            if model.namableClaudeAccounts.isEmpty {
                if model.result?.entries.contains(where: { $0.provider == .claude }) == true {
                    Text("Names can be set once Claude Code has reported its limits.").foregroundStyle(.secondary)
                } else {
                    Text("No Claude accounts found yet.").foregroundStyle(.secondary)
                }
            }
            Text("Claude accounts are told apart by the account and organization each session signs in with, so one email on two plans counts as two.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Claude mod") {
            if let latest = model.claudeAccounts.map(\.checkedAt).max() {
                LabeledContent("Last report", value: Fmt.ago(latest))
                if model.claudeAccounts.contains(where: { model.claudeStale($0) != nil }) {
                    Text("Claude Code is in use but the mod has not reported for a while, for example after a Claude Code update.")
                        .font(.caption).foregroundStyle(.orange)
                }
            } else if model.result?.entries.contains(where: { $0.provider == .claude }) == true {
                Text("Claude Code usage is found, but no limits have been reported yet. Start a Claude Code session with the mod installed (see the tutorial).")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("No limits reported yet.").foregroundStyle(.secondary)
            }
            Picker("Collect limits from", selection: Binding(get: { model.claudeCollectionMode }, set: { mode in
                do { try model.setClaudeCollectionMode(mode); collectionError = nil }
                catch { collectionError = error.localizedDescription }
            })) {
                ForEach(ClaudeCollectionMode.allCases, id: \.self) { mode in
                    Text(AppLanguage.current.text(mode.title)).tag(mode)
                }
            }
            Text(model.claudeCollectionMode == .sessionOnly
                 ? AppLanguage.current.text("Uses limits already reported by Claude Code sessions. Model-specific weekly limits may be unavailable.")
                 : AppLanguage.current.text("The Claude mod also asks Anthropic for limits every 15 minutes while a Claude Code session is active."))
                .font(.caption).foregroundStyle(.secondary)
            if let collectionError {
                Text(AppLanguage.current.format("Could not save collection mode. %@", collectionError)).foregroundStyle(.red)
            }
            PluginInfo(
                title: AppLanguage.current.text("How the Claude mod works and what it can access"),
                how: [
                    AppLanguage.current.text("A small plugin that runs inside Claude Code. While a session is open it saves the 5-hour and weekly limit numbers Claude Code reports into ~/.claude/nommeter/."),
                    AppLanguage.current.text("Every minute or two it also saves a “still alive” time, so Nommeter can tell you when it has stopped reporting."),
                    AppLanguage.current.text("Nommeter only reads those files. It never talks to Claude Code or Anthropic itself."),
                    AppLanguage.current.text("With “Session + periodic lookup”, the mod also asks Claude Code every 15 minutes to look up your usage at Anthropic, which adds model-specific weekly limits."),
                ],
                access: [
                    AppLanguage.current.text("Writes only inside ~/.claude/nommeter/."),
                    AppLanguage.current.text("Reads your plan type (Pro, Max, Team, Enterprise) from ~/.claude.json: only the organization type and rate-limit tier."),
                    AppLanguage.current.text("With the periodic lookup, its only network contact is Anthropic’s usage address, made by Claude Code with its own sign-in. The mod gets an opaque handle, never a token."),
                ],
                blind: [
                    AppLanguage.current.text("Your name, email, account or organization IDs, and sign-in tokens."),
                    AppLanguage.current.text("Your conversations, prompts and code."),
                    AppLanguage.current.text("Anything while Claude Code is closed: the numbers update only while a session is open."),
                ])
        }
        FolderSection(title: AppLanguage.current.text("Claude folders"), defaultPath: CodexFolders.displayPath(ClaudeFolders.defaultRoot),
                      isRead: ClaudeFolders.isRead, load: { ClaudeFolders.listed }, remove: ClaudeFolders.remove,
                      choose: { try ClaudeFolders.choose(suggested: nil) },
                      caption: AppLanguage.current.text("Only needed if you run Claude Code with another folder (CLAUDE_CONFIG_DIR), for example for a second account. Only its transcripts are read.")) {
            ForEach(model.claudeFolderHints, id: \.self) { folder in
                LabeledContent(CodexFolders.displayPath(URL(fileURLWithPath: folder))) {
                    Button("Add…") { addHint(folder) }
                }
                .foregroundStyle(.secondary)
            }
            if let hintError { Text(hintError).foregroundStyle(.red) }
        }
        ListToggleSection(actions: actions)
    }

    private func addHint(_ folder: String) {
        do {
            if try ClaudeFolders.choose(suggested: folder) { hintError = nil; model.refresh() }
        } catch { hintError = error.localizedDescription }
    }
}

// MARK: - Antigravity

private struct AntigravityDetail: View {
    let actions: ListActions
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var notifier = Notifier.shared
    @AppStorage(AntigravityLimits.panelVisibleKey) private var showLimits = true
    @AppStorage(AntigravityLimits.refreshMinutesKey) private var minutes = AntigravityLimits.defaultRefreshMinutes
    @State private var asking: Int?
    @State private var message: String?

    var body: some View {
        ListBackRow(actions: actions)
        SourceSwitches(provider: .antigravity, panel: $showLimits)
        SourceStatusSection(provider: .antigravity)
        Section("Limits") {
            if let limits = model.antigravityLimits {
                if let plan = limits.plan { LabeledContent("Plan", value: plan) }
                LabeledContent("Last limits update") {
                    HStack(spacing: 10) {
                        Text(verbatim: Fmt.ago(limits.updatedAt)).foregroundStyle(.secondary)
                        Button("Refresh now") {
                            switch model.refreshAntigravityNow() {
                            case .requested:
                                message = AppLanguage.current.text("Asked the helper for new limits.")
                            case .cooldown:
                                message = AppLanguage.current.text("Already requested a moment ago — wait a few seconds, or check that the background helper is running.")
                            case .notInstalled:
                                message = AppLanguage.current.text("The helper is not installed yet. Run ./antigravity-companion/install.sh in a terminal.")
                            case .failed:
                                message = AppLanguage.current.text("Could not send the refresh request. Re-run ./antigravity-companion/install.sh to repair the helper.")
                            case .fresh:
                                message = nil
                            }
                        }
                    }
                }
                if limits.requestUnanswered() {
                    Text("The background helper hasn't answered the latest refresh request. Check Login Items & Extensions, re-run ./antigravity-companion/install.sh, or check that agy is signed in.")
                        .font(.caption).foregroundStyle(.orange)
                } else if model.antigravityStale(limits) != nil {
                    Text("Limits may be out of date. Re-run ./antigravity-companion/install.sh or check that agy is signed in.")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            } else {
                Text("No Antigravity limits file found yet. Install agy and run ./antigravity-companion/install.sh to record limits offline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Limits come from an optional helper and may change if the agy command changes. Usage is read from local session logs.")
                .font(.caption).foregroundStyle(.secondary)
            Text("One account only. Make sure agy is signed in to the same Google account as the Antigravity app or IDE: signing in to another one replaces these limits, and usage from both accounts is counted together.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let groups = model.antigravityLimits?.snapshots, !groups.isEmpty {
            Section("Model groups") {
                ForEach(groups, id: \.snapshot.plan) { item in
                    let id = item.snapshot.plan
                    let groupID = AntigravityLimits.groupID(for: id)
                    let hidden = Set(UserDefaults.standard.stringArray(forKey: WidgetPublishing.hiddenKey) ?? [])
                    let muted = notifier.settings.muted
                    VStack(alignment: .leading, spacing: 7) {
                        Text(verbatim: item.name)
                        HStack(spacing: 18) {
                            Toggle("Menu panel", isOn: Binding(get: { model.isAntigravityPanelGroupShown(groupID) },
                                                               set: { model.setAntigravityPanelGroup(groupID, shown: $0) }))
                            Toggle("Widget", isOn: Binding(get: { !hidden.contains(id) },
                                                           set: { model.setWidgetAccount(id, shown: $0) }))
                            Toggle("Notifications", isOn: Binding(get: { !muted.contains(id) }, set: { on in
                                var next = muted
                                if on { next.remove(id) } else { next.insert(id) }
                                notifier.set(LimitAlerts.mutedKey, next.sorted())
                            }))
                            Spacer(minLength: 0)
                        }
                        .toggleStyle(.checkbox).controlSize(.small).font(.callout)
                    }
                    .padding(.vertical, 2)
                }
                Text("The quota widget has room for three rows. Each model group counts as one.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("Antigravity helper") {
            Picker(selection: Binding(get: { AntigravityLimits.refreshChoices.contains(minutes) ? minutes : AntigravityLimits.defaultRefreshMinutes },
                                      set: { value in
                if value < AntigravityLimits.defaultRefreshMinutes { asking = value } else { minutes = value; AntigravityLimits.syncRefreshMinutes(value) }
            })) {
                ForEach(AntigravityLimits.refreshChoices, id: \.self) { value in
                    Text(value < 60 ? AppLanguage.current.format("%ld min", value) : AppLanguage.current.format("%ld h", value / 60)).tag(value)
                }
            } label: {
                Text("Ask for new limits every")
                Text("There is no timer. The helper checks when you open the menu or the main window, and when a reply finishes in Antigravity, only if the numbers are older than this.")
            }
            PluginInfo(
                title: AppLanguage.current.text("How the Antigravity helper works and what it can access"),
                how: [
                    AppLanguage.current.text("A small script that ./antigravity-companion/install.sh puts in ~/.local/share/nommeter/. It gets your limits from the official agy command, agy usage --json, which uses no tokens."),
                    AppLanguage.current.text("It also installs a small Antigravity plugin, nommeter-limits, that the app, the IDE and agy all load. When a reply ends it only checks how old the numbers are and, if they are older than the time above, touches a request file."),
                    AppLanguage.current.text("While you use agy in a terminal, a status-line hook records the numbers too. Installing adds that hook to agy’s settings file."),
                    AppLanguage.current.text("Otherwise it runs only when asked: a background item with no timer starts it when the request file changes, at most once a minute."),
                ],
                access: [
                    AppLanguage.current.text("The script runs outside the sandbox and saves limits in ~/.gemini/nommeter/. Installation adds the script in ~/.local/share/nommeter/, a LaunchAgent in ~/Library/LaunchAgents/, an agy status line and a plugin in ~/.gemini/config/plugins/."),
                    AppLanguage.current.text("Asking Google for your limits uses agy’s own sign-in, so that part goes online. Nommeter itself has no network access."),
                    AppLanguage.current.text("Nommeter can read ~/.gemini/nommeter/ and write only the request file and your refresh-interval choice inside its requests folder. The script sits where Nommeter can’t write, so the app can’t change what runs outside its sandbox."),
                ],
                blind: [
                    AppLanguage.current.text("Your email, sign-in credentials and conversations. The file holds only model group names, window lengths, percentages, reset times and plan tier."),
                    AppLanguage.current.text("Which account the numbers belong to. The Antigravity app and the IDE don’t log it, and agy can switch accounts, so everything counts as one account."),
                    AppLanguage.current.text("Any limits when agy is not installed or not signed in."),
                ])
            Text("To remove it, run ./antigravity-companion/uninstall.sh.").font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog(AppLanguage.current.format("Check Antigravity limits every %ld minutes?", asking ?? 0),
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button(AppLanguage.current.format("Use %ld minutes", asking ?? 0)) {
                if let asking { minutes = asking; AntigravityLimits.syncRefreshMinutes(asking) }
                asking = nil
            }
            Button("Cancel", role: .cancel) { asking = nil }
        } message: {
            Text("Each check makes the helper run agy usage, which asks Google's servers for your limits. Very frequent checks can hit rate limits or look unusual on your account. Nommeter itself still makes no network connection.")
        }
        folders
        ListToggleSection(actions: actions)
    }

    private var folders: some View {
        FolderSection(title: AppLanguage.current.format("%@ folders", "Antigravity"), defaultPath: "~/.gemini/antigravity*/brain/",
                      isRead: { SourceFolders.isRead(.antigravity, $0) }, load: { SourceFolders.listed(.antigravity) },
                      remove: { SourceFolders.remove($0, for: .antigravity) },
                      choose: { try SourceFolders.choose(for: .antigravity) },
                      caption: PlainSourceInfo.folderHint(.antigravity))
    }
}

// MARK: - Sources with only usage

private struct PlainSourceDetail: View {
    let provider: Provider
    let actions: ListActions
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let info = PlainSourceInfo.of(provider)
        ListBackRow(actions: actions)
        SourceSwitches(provider: provider)
        SourceStatusSection(provider: provider)
        Section {
            Text(AppLanguage.current.text(info.about)).foregroundStyle(.secondary)
        }
        if provider == .opencode {
            Section {
                Text(AppLanguage.current.text("OpenCode sometimes runs a model under a codename until its maker reveals it. Those tokens count towards OpenCode totals, but Nommeter doesn't guess the model or a price: they stay out of model breakdowns unless you show them below."))
                    .foregroundStyle(.secondary)
                Toggle(isOn: $model.showStealthModelNames) {
                    Text(AppLanguage.current.text("Show codenamed models by name"))
                }
                Text(AppLanguage.current.text("Codenamed models appear in model breakdowns by their codename. They stay unpriced, so only their token counts are shown."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        FolderSection(title: AppLanguage.current.format("%@ folders", provider.displayName), defaultPath: info.path,
                      isRead: { SourceFolders.isRead(provider, $0) }, load: { SourceFolders.listed(provider) },
                      remove: { SourceFolders.remove($0, for: provider) },
                      choose: SourceFolders.supported.contains(provider) ? { try SourceFolders.choose(for: provider) } : nil,
                      caption: PlainSourceInfo.folderHint(provider))
        ListToggleSection(actions: actions)
    }
}

private struct PlainSourceInfo {
    let about: String
    let path: String

    static func of(_ provider: Provider) -> PlainSourceInfo {
        switch provider {
        case .workBuddy: PlainSourceInfo(about: "WorkBuddy usage is read from local session logs.", path: "~/.workbuddy-ai/projects/")
        case .opencode: PlainSourceInfo(about: "OpenCode usage is read from its local session database.", path: "~/.local/share/opencode/")
        case .copilot: PlainSourceInfo(about: "Copilot CLI usage is read from local session logs. Local logs don't show plan limits.", path: "~/.copilot/session-state/")
        case .qwen: PlainSourceInfo(about: "Qwen Code usage is read from local session logs. Local logs don't show plan limits.", path: "~/.qwen/projects/ · ~/.qwen/usage/")
        case .kimi: PlainSourceInfo(about: "Kimi CLI usage is read from local session logs. Local logs don't show plan limits.", path: "~/.kimi/sessions/ · ~/.kimi-code/sessions/")
        case .deepSeek: PlainSourceInfo(about: "DeepSeek Harness usage is read from local session logs. Local logs don't show plan limits.", path: "~/.dsh/sessions/")
        case .gemini: PlainSourceInfo(about: "Gemini CLI usage is read from local session logs. Local logs don't show plan limits.", path: "~/.gemini/tmp/")
        default: PlainSourceInfo(about: "", path: "")
        }
    }

    /// One plain sentence: where the tool keeps its data, and when adding a folder is needed.
    static func folderHint(_ provider: Provider) -> String {
        switch provider {
        case .opencode: AppLanguage.current.text("OpenCode keeps its data in ~/.local/share/opencode. Only add a folder if you moved it: choose the folder that contains opencode.db. Only its logs are read.")
        case .copilot: AppLanguage.current.text("Copilot CLI keeps its data in ~/.copilot. Only add a folder if you moved it: choose the folder that contains session-state. Only its logs are read.")
        case .kimi: AppLanguage.current.text("Kimi CLI keeps its sessions in ~/.kimi (or ~/.kimi-code). Only add a folder if you moved them: choose the folder that contains sessions. Only its logs are read.")
        case .antigravity: AppLanguage.current.text("Antigravity keeps its sessions in ~/.gemini. Only add a folder to read logs you moved or copied from another Mac. They are counted with the same account.")
        default: AppLanguage.current.text("Adding another folder isn't supported for this source yet.")
        }
    }
}

extension UsageScope {
    /// The dashboard filter that shows only one source.
    static func of(_ provider: Provider) -> UsageScope {
        switch provider {
        case .codex: .codex
        case .claude: .claude
        case .workBuddy: .workBuddy
        case .antigravity: .antigravity
        case .opencode: .opencode
        case .copilot: .copilot
        case .qwen: .qwen
        case .kimi: .kimi
        case .deepSeek: .deepSeek
        case .gemini: .gemini
        case .cline: .cline
        }
    }
}

// MARK: - More sources

/// Sources not in the list. The ones with their own limits are only hidden; the rest only report usage.
private struct OtherSourcesDetail: View {
    let others: [Provider]
    let show: (Provider) -> Void
    let open: (Provider) -> Void
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let hiddenMain = others.filter { AccountsPage.main.contains($0) }
        let usageOnly = others.filter { !AccountsPage.main.contains($0) }
        if !hiddenMain.isEmpty {
            Section("Hidden from the list") {
                ForEach(hiddenMain, id: \.self) { provider in
                    LabeledContent {
                        HStack(spacing: 14) {
                            Button("Show in list") { show(provider) }
                            detailsButton(provider)
                        }
                    } label: {
                        Text(verbatim: provider.displayName)
                    }
                }
                Text("These have their own limits and settings. They are only hidden from the list on the left; nothing else changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if !usageOnly.isEmpty {
            Section("Usage-only sources") {
                ForEach(usageOnly, id: \.self) { provider in
                    let counted = !model.statsExcluded.contains(provider.rawValue)
                    LabeledContent {
                        HStack(spacing: 14) {
                            Toggle("Count usage and cost", isOn: Binding(get: { counted }, set: { model.setCounted(provider, $0) }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            Button("Show in list") { show(provider) }
                            detailsButton(provider)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: provider.displayName)
                            Text(verbatim: lastUsed(provider)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("These sources only report usage from local logs, and support for them is still in testing, so they may be unstable. The switch counts them in totals, charts and reports; saved history is kept.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func detailsButton(_ provider: Provider) -> some View {
        Button { open(provider) } label: { Image(systemName: "chevron.right") }
            .buttonStyle(.borderless).help("Details").accessibilityLabel("Details")
    }

    private func lastUsed(_ provider: Provider) -> String {
        guard let result = model.result else { return "" }
        if let latest = result.entries.lazy.filter({ $0.provider == provider }).map(\.date).max() {
            return AppLanguage.current.format("Last used %@", Fmt.ago(latest))
        }
        return AppLanguage.current.text(model.statsExcluded.contains(provider.rawValue) ? "Not counted" : "No usage found yet")
    }
}
