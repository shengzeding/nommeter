import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Settings panes and rows added for opening the project up: data, about, date and time, refresh, shortcut.

/// Settings → General: refresh rate and the panel shortcut, then week start and time zone.
struct DateTimeSections: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppCalendar.weekStartKey) private var weekStart = 0
    @AppStorage(AppCalendar.timeZoneKey) private var timeZone = ""

    var body: some View {
        Section("Updates and shortcut") {
            Picker("Re-read logs every", selection: Binding(get: { AppModel.refreshMinutes }, set: { model.setRefreshMinutes($0) })) {
                ForEach(AppModel.refreshChoices, id: \.self) { m in
                    Text(m == 1 ? AppLanguage.current.text("1 minute") : AppLanguage.current.format("%ld minutes", m)).tag(m)
                }
            }
            PanelShortcutRow()
        }
        Section("Date & time") {
            Picker("Weeks start on", selection: $weekStart) {
                Text(AppLanguage.current.format("Mac setting (%@)", weekday(Calendar.current.firstWeekday))).tag(0)
                ForEach([1, 2, 7], id: \.self) { day in Text(weekday(day)).tag(day) }
            }
            Picker("Time zone", selection: $timeZone) {
                Text(AppLanguage.current.format("Mac setting (%@)", zoneName(systemZone))).tag("")
                ForEach(TimeZone.knownTimeZoneIdentifiers.sorted(), id: \.self) { id in
                    Text(verbatim: zoneName(id)).tag(id)
                }
            }
            Text("Days, weeks and months in charts, reports and widgets are counted in this time zone.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: weekStart) { _, _ in model.calendarChanged() }
        .onChange(of: timeZone) { _, _ in model.calendarChanged() }
    }

    private var systemZone: String { AppCalendar.macTimeZone }

    private func weekday(_ day: Int) -> String { Self.weekday(day) }
    private func zoneName(_ id: String) -> String { Self.zoneName(id) }

    /// Also used by the first-run guide.
    static func weekday(_ day: Int) -> String { AppLanguage.calendar.weekdaySymbols[(day - 1 + 7) % 7] }

    static func zoneName(_ id: String) -> String {
        guard let zone = TimeZone(identifier: id) else { return id }
        let hours = Double(zone.secondsFromGMT()) / 3600
        let offset = hours == hours.rounded() ? String(format: "%+.0f", hours) : String(format: "%+.1f", hours)
        return "\(id.replacingOccurrences(of: "_", with: " ")) (GMT\(offset))"
    }
}

/// Settings → Data.
struct DataSections: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(Ledger.Retention.key) private var retention = Ledger.Retention.forever.rawValue
    @State private var shorter: (choice: Ledger.Retention, responses: Int)?
    @State private var confirmClear = false
    @State private var showClearSheet = false
    @State private var message: String?

    /// A shorter choice that would remove saved totals asks first.
    private func choose(_ raw: String) {
        guard let choice = Ledger.Retention(rawValue: raw) else { return }
        let start = choice.start(now: Date())
        // Daily totals, and single replies kept as they are (no price, no response ID) once their log is gone.
        let lost = (model.result?.entries ?? []).filter { $0.date < start }.reduce(0) { $0 + $1.replyCount }
        if lost > 0 { shorter = (choice, lost) } else { retention = raw }
    }

    var body: some View {
        BackupSection()
        RemoteUsageSection()
        Section("Data") {
            LabeledContent {
                Button("Open in Finder") { model.openDataFolder() }
            } label: {
                Text("Data folder")
                Text("The saved history, your prices and settings files. Nothing here leaves this Mac.")
            }
            LabeledContent {
                Button("Export…") {
                    message = model.exportUsage().map { AppLanguage.current.format("Saved %ld rows.", $0) }
                }
                .disabled(model.result == nil)
            } label: {
                Text("Export usage")
                Text("A CSV file with tokens and estimated cost per day, account and model.")
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        Section {
            Picker(selection: Binding(get: { retention }, set: choose)) {
                ForEach(Ledger.Retention.allCases) { Text(AppLanguage.current.text($0.title)).tag($0.rawValue) }
            } label: {
                Text("Keep history")
                Text("Replies from the last 400 days are kept one by one. Older ones whose logs are gone are kept as daily totals per account and model, with the same costs.")
            }
            .disabled(model.historyBusy)
            .onChange(of: retention) { model.refresh() }
            .confirmationDialog(AppLanguage.current.format("Remove %ld older responses?", shorter?.responses ?? 0),
                                isPresented: Binding(get: { shorter != nil }, set: { if !$0 { shorter = nil } })) {
                Button("Remove", role: .destructive) {
                    if let choice = shorter?.choice { retention = choice.rawValue }
                    shorter = nil
                }
                Button("Cancel", role: .cancel) { shorter = nil }
            } message: {
                Text("Those whose logs are gone can't be brought back.")
            }
        }
        Section {
            LabeledContent {
                Button("Clear History…", role: .destructive) { confirmClear = true }
            } label: {
                Text("Clear history")
                Text("Forgets saved usage and limit history. Usage in logs still on this Mac is read again; usage from logs that are gone is lost.")
            }
            .disabled(model.historyBusy)
            // Step one: a plain confirmation. Step two: a sheet that spells out what is lost, offers an export,
            // and needs a tick and a typed word before the button works.
            .confirmationDialog("Clear the saved history?", isPresented: $confirmClear) {
                Button("Continue…", role: .destructive) { showClearSheet = true }
            } message: {
                Text("Backups you saved separately, settings, account names and prices will be kept.")
            }
            .sheet(isPresented: $showClearSheet) {
                ClearHistorySheet { cleared in
                    showClearSheet = false
                    if cleared { message = AppLanguage.current.text("History cleared. Reading the logs again.") }
                }
                .environment(\.locale, AppLanguage.current.locale)
            }
        }
        SourceHistorySection()
    }
}

/// Settings → About.
struct AboutSections: View {
    private static let shopkeeper = Bundle.main.url(forResource: "ShopkeeperStanding", withExtension: "webp").flatMap(NSImage.init(contentsOf:))
    @EnvironmentObject private var model: AppModel
    @State private var copied = false

    var body: some View {
        Section {
            LabeledContent("Version", value: AppInfo.versionText)
            #if ONLINE
            AboutUpdateRow()
            #else
            if let releases = AppInfo.releasesURL {
                LabeledContent("Updates") {
                    Button("Open releases page…") { NSWorkspace.shared.open(releases) }
                }
            }
            #endif
            LabeledContent("License", value: "MIT")
            if let url = AppInfo.projectURL {
                LabeledContent("Project") {
                    Link(url.absoluteString.replacingOccurrences(of: "https://", with: ""), destination: url)
                }
            }
        } header: {
            HStack(spacing: 12) {
                if let shopkeeper = Self.shopkeeper {
                    Image(nsImage: shopkeeper).resizable().scaledToFit()
                        .frame(width: 50, height: 76)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "Nommeter").font(.headline)
                    Text("Track AI usage and plan limits on your Mac.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        Section("Privacy") {
            VStack(alignment: .leading, spacing: 6) {
                Text(Edition.hasOnlineFeatures
                     ? "This build can go online only for the features you turn on in Settings → Online features; they send no usage data."
                     : "This build has no network access: macOS's sandbox blocks every connection.")
                Text("Reads only usage fields from local logs. Never parses conversations or code.")
                Text("History stays in the app container. Widget data, plugin settings, refresh requests and files you export are saved separately on this Mac.")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
        Section {
            LabeledContent {
                Button(copied ? "Copied" : "Copy diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.diagnostics(), forType: .string)
                    copied = true
                }
            } label: {
                Text("Diagnostics")
                Text("Versions, counts and settings for a bug report. No names, IDs, file paths or conversation content.")
            }
            if let issues = AppInfo.issuesURL {
                LabeledContent {
                    Button("Report an issue…") { NSWorkspace.shared.open(issues) }
                } label: {
                    Text("Feedback")
                    Text("Open GitHub Issues in your browser.")
                }
            }
        }
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    static var edition: String { Edition.hasOnlineFeatures ? "standard" : "offline" }
    static var versionText: String {
        if Edition.hasOnlineFeatures {
            return "\(version) (\(build))"
        }
        return AppLanguage.current.format("%@ (%@), %@ build", version, build, AppLanguage.current.text("offline"))
    }

    /// The project page, if this build was made with NOMMETER_REPOSITORY=owner/name.
    static var projectURL: URL? {
        guard let repo = Bundle.main.object(forInfoDictionaryKey: "NommeterRepository") as? String,
              repo.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://github.com/\(repo)")
    }

    static var issuesURL: URL? { projectURL?.appendingPathComponent("issues") }
    static var releasesURL: URL? { projectURL?.appendingPathComponent("releases") }
}

extension AppModel {
    var dataFolder: URL { Ledger.url.deletingLastPathComponent() }

    func openDataFolder() {
        try? FileManager.default.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dataFolder)
    }

    /// Asks where to save, then writes one row per day, provider, account and model. Returns the row count.
    func exportUsage() -> Int? {
        guard let entries = result?.entries else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Nommeter-\(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let csv = Self.usageCSV(entries, prices: prices, calendar: AppCalendar.current)
        do {
            try csv.text.write(to: url, atomically: true, encoding: .utf8)
            return csv.rows
        } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    static func usageCSV(_ entries: [UsageEntry], prices: [String: Price], calendar: Calendar, hideCosts: Bool = CostDisplay.hidden) -> (text: String, rows: Int) {
        struct Key: Hashable { var day: Date; var provider: Provider; var account: String; var model: String }
        struct Row { var responses = 0, input = 0, cacheRead = 0, cacheWrite = 0, output = 0; var cost: Double?; var unpricedTokens = 0 }
        var rows: [Key: Row] = [:]
        for e in entries {
            let key = Key(day: calendar.startOfDay(for: e.date), provider: e.provider, account: e.account, model: ModelBreakdown.hides(e) ? "" : e.model)
            var row = rows[key] ?? Row()
            row.responses += e.replyCount
            row.input += e.input
            row.cacheRead += e.cacheRead
            row.cacheWrite += e.cacheWriteTokens
            row.output += e.output
            if !hideCosts, !ModelBreakdown.neverPriced(e) {
                if let cost = Pricing.cost(e, table: prices) { row.cost = (row.cost ?? 0) + cost }
                else { row.unpricedTokens += e.totalTokens }
            }
            rows[key] = row
        }
        let df = DateFormatter()
        df.calendar = calendar
        df.timeZone = calendar.timeZone
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        // Text cells come from logs (model names) and the user (account names). A spreadsheet runs a cell that
        // starts with = + - @ as a formula, so those get a leading apostrophe, which shows it as text.
        func field(_ s: String) -> String {
            let s = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var lines = ["date,provider,account,model,responses,input_tokens,cache_read_tokens,cache_write_tokens,output_tokens,total_tokens" + (hideCosts ? "" : ",estimated_cost_usd,unpriced_tokens")]
        for (key, row) in rows.sorted(by: { ($0.key.day, $0.key.provider.rawValue, $0.key.account, $0.key.model) < ($1.key.day, $1.key.provider.rawValue, $1.key.account, $1.key.model) }) {
            let total = row.input + row.cacheRead + row.cacheWrite + row.output
            let name: String
            switch key.provider {
            case .codex: name = AccountNames.labelled(key.account, language: .english)
            case .claude: name = "Claude · " + AccountNames.claude(key.account, language: .english)
            case .workBuddy, .antigravity, .opencode, .copilot, .qwen, .kimi, .deepSeek, .gemini, .cline: name = key.provider.displayName
            }
            var fields = [df.string(from: key.day), key.provider.rawValue, field(name), field(key.model), "\(row.responses)", "\(row.input)",
                          "\(row.cacheRead)", "\(row.cacheWrite)", "\(row.output)", "\(total)"]
            if !hideCosts {
                fields.append(row.cost.map { String(format: "%.4f", $0) } ?? "")
                fields.append(String(row.unpricedTokens))
            }
            lines.append(fields.joined(separator: ","))
        }
        return (lines.joined(separator: "\n") + "\n", rows.count)
    }

    /// Numbers and versions only, for a bug report.
    func diagnostics() -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var arch = utsname()
        uname(&arch)
        let machine = withUnsafeBytes(of: &arch.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var lines = [
            "Nommeter \(AppInfo.version) (\(AppInfo.build)), \(AppInfo.edition) build",
            "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(machine), language \(AppLanguage.current.rawValue.isEmpty ? "system" : AppLanguage.current.rawValue)",
        ]
        if let r = result {
            let month = Date().addingTimeInterval(-30 * 86400)
            let recent = r.entries.filter { $0.date >= month }
            let codex = recent.filter { $0.provider == .codex }.count
            let claude = recent.filter { $0.provider == .claude }.count
            let totals = r.entries.filter(\.isDailyTotal)
            lines.append("Scan: \(r.fileCount) log files, \(r.entries.reduce(0) { $0 + $1.replyCount }) responses (\(r.retainedOnly) from deleted logs), \(String(format: "%.2f", r.seconds)) s")
            if !totals.isEmpty {
                lines.append("Daily totals: \(totals.count) rows holding \(totals.reduce(0) { $0 + $1.replyCount }) responses, kept \(Ledger.Retention.current.rawValue)")
            }
            lines.append("Last 30 days: Codex \(codex) responses, Claude \(claude) responses")
            lines.append("Codex limits: \(codexLimits.filter { $0.plan != "unknown" }.count) accounts")
            let stale = claudeAccounts.filter { claudeStale($0) != nil }.count
            lines.append("Claude limits: \(claudeAccounts.count) sets, \(stale) may be out of date, mod lookup \(claudeCollectionMode.rawValue)")
            lines.append("Claude sign-ins: \(r.claudeSignIns.files) transcripts, \(r.claudeSignIns.withAccount) naming the account; \(r.claudeFolderHints.count) folders not added")
            let unpriced = Set(recent.filter { !ModelBreakdown.neverPriced($0) && Pricing.cost($0, table: prices) == nil }.map(\.model)).count
            lines.append("History files: " + (r.historyNotes.isEmpty ? "ok" : r.historyNotes.joined(separator: "; ")))
            lines.append("Prices: table \(priceInfo.updated ?? "missing")\(priceInfo.downloaded ? " (downloaded)" : ""), \(prices.count) models, \(priceInfo.custom.count) of yours, \(priceInfo.problems.count) problems, \(unpriced) models unpriced in 30 days")
        } else {
            lines.append("Scan: not finished")
        }
        let alerts = LimitAlerts.Settings.load().kinds.map(\.rawValue).sorted()
        lines.append("Settings: refresh \(AppModel.refreshMinutes) min, week start \(AppCalendar.weekStart == 0 ? "Mac" : "\(AppCalendar.weekStart)"), time zone \(AppCalendar.timeZoneID.isEmpty ? "Mac" : "custom"), notifications \(alerts.isEmpty ? "off" : alerts.joined(separator: "+")), shortcut \(UserDefaults.standard.string(forKey: "panelShortcut") == nil ? "off" : "on")")
        lines.append("Extra folders: Codex \(CodexFolders.extra.count), Claude \(ClaudeFolders.extra.count)")
        return lines.joined(separator: "\n")
    }
}

/// The last step before clearing history.
private struct ClearHistorySheet: View {
    @EnvironmentObject private var model: AppModel
    let done: (Bool) -> Void
    @State private var understood = false
    @State private var typed = ""
    @State private var exported: String?

    @State private var saved: ScanStore.HistoryCounts?
    @State private var failure: String?

    private var word: String { AppLanguage.current.text("CLEAR") }
    private var ready: Bool { understood && typed.trimmingCharacters(in: .whitespaces) == word }

    var body: some View {
        let lost = model.result?.retainedOnly ?? 0
        VStack(alignment: .leading, spacing: 14) {
            Label("Clear the saved history?", systemImage: "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 6) {
                if let failure {
                    Text(failure).foregroundStyle(.red)
                } else if let saved {
                    Text(AppLanguage.current.format("This will remove %ld saved responses and %ld quota samples.", saved.replies, saved.samples))
                } else {
                    ProgressView().controlSize(.small)
                }
                if lost > 0 {
                    Text(AppLanguage.current.format("%ld responses have no remaining logs. Save a backup first to recover them later.", lost))
                        .foregroundStyle(.red)
                } else {
                    Text("Only records still in local logs can be read again. Save a backup first to keep the rest.")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                SaveBackupButton()
                Button("Export usage first…") {
                    exported = model.exportUsage().map { AppLanguage.current.format("Saved %ld rows.", $0) }
                }
                if let exported { Text(exported).font(.caption).foregroundStyle(.secondary) }
            }
            Divider()
            Toggle("I understand this can't be undone.", isOn: $understood)
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLanguage.current.format("Type %@ to confirm:", word))
                TextField(word, text: $typed).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { done(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Clear History", role: .destructive) {
                    guard let saved else { return }
                    Task { @MainActor in
                        do {
                            try await model.historyTask { try $0.clearHistory(expected: saved) }
                            done(true)
                            model.refresh()
                        } catch { failure = error.localizedDescription }
                    }
                }
                .disabled(saved == nil || failure != nil || !ready || model.historyBusy)
            }
        }
        .padding(20)
        .frame(width: 420)
        .task {
            do { saved = try await model.historyTask { $0.historyCounts() } }
            catch { failure = error.localizedDescription }
        }
    }
}
