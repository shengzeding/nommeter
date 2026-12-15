import Foundation
import AppKit
import SwiftUI

struct NommeterApp: App {
    @NSApplicationDelegateAdaptor(UsageAppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(delegate.model)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class UsageAppDelegate: NSObject, NSApplicationDelegate {
    /// Read before the model is made: its first scan writes the ledger.
    private let hadHistory = FileManager.default.fileExists(atPath: Ledger.url.path)
    let model = AppModel()

    private var termination: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill`/`pkill` (as the install script does) quits properly, so unsaved history is written.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        termination = source
        Notifier.shared.start(model: model)
        PanelShortcut.shared.start()
        DockIcon.update(windowOpen: false)
        Onboarding.showIfNew(model: model, hadHistory: hadHistory)
        #if ONLINE
        OnlineFeatures.shared.start { [weak self] in self?.model.refresh() }
        #endif
    }

    /// Clicking the Dock icon (or opening the app again from Finder) brings up the dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        UsageWindow.show(model: model)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Onboarding.windowClosed(model.usageWindowChoices)
        model.flush()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if urls.contains(Onboarding.url) {
            Onboarding.show(model: model)
        } else if urls.contains(FocusBake.url) {
            FocusPanel.show(model: model)
            return
        } else if urls.contains(WidgetSnapshot.dailyURL) {
            UsageWindow.show(model: model, .day(Date(), .all))
        } else if urls.contains(WidgetSnapshot.activityURL) {
            UsageWindow.show(model: model, .activity)
        } else if urls.contains(WidgetSnapshot.tinURL) {
            let scope = UsageScope.biscuitTin(WidgetSnapshot.load())
            UsageWindow.show(model: model, .day(Date(), scope))
        }
    }
}

/// `--dump` prints the computed numbers to the terminal (for checking), then exits.
enum Dump {
    static func run() {
        let r = ScanStore().scanAll()
        let priceInfo = Pricing.loadDetailed()
        let prices = priceInfo.table
        print("prices: table \(priceInfo.updated ?? "missing"), \(priceInfo.table.count) models, yours: \(priceInfo.custom.joined(separator: ", "))")
        for problem in priceInfo.problems { print("prices: \(problem)") }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        print("files: \(r.fileCount)  responses: \(r.entries.reduce(0) { $0 + $1.replyCount }) (\(r.retainedOnly) from deleted logs)  scan: \(String(format: "%.2f", r.seconds))s")
        for s in r.limits {
            func w(_ x: LimitWindow?) -> String {
                guard let x else { return "-" }
                var p = ""
                if let pc = x.pace() {
                    let runway: String = pc.runsOutIn.map { "runs out in " + Fmt.duration($0) } ?? "lasts"
                    let head: String = pc.headroom.map { String(format: ", %.1fx headroom", $0) } ?? ""
                    p = " [reserve \(Int(pc.reserve.rounded()))%, " + runway + head + "]"
                }
                return "\(Fmt.windowName(x.windowMinutes)) \(Int(x.effectiveUsed().rounded()))% used, \(Fmt.countdown(to: x.resetsAt))\(p)"
            }
            print("limits [\(AccountNames.codex(s.plan))] as of \(df.string(from: s.observedAt)): \(w(s.primary)) | \(w(s.secondary))")
        }
        for c in r.claudeLimits {
            let name = r.claudeLimits.count > 1 ? "Claude · " + AccountNames.claude(c.account) : "Claude"
            let ws = c.windows.map { "\($0.label ?? Fmt.windowName($0.windowMinutes)) \(Int($0.effectiveUsed().rounded()))% used, \(Fmt.countdown(to: $0.resetsAt))" }
            print("limits [\(name)] as of \(df.string(from: c.updatedAt)): \(ws.joined(separator: " | "))")
            let activity = r.claudeActivity(for: c)
            let used = activity.max().map { df.string(from: $0) } ?? "never"
            print("limits [\(name)] \(c.staleSince(claudeActivity: activity) != nil ? "STALE" : "fresh"): mod checked in \(df.string(from: c.checkedAt)), last Claude Code reply \(used)")
        }
        if r.claudeLimits.isEmpty { print("limits [Claude]: no file from the nommeter-limits mod yet") }
        if let ag = r.antigravityLimits {
            let ws = ag.flatWindows.map { "\($0.label ?? Fmt.windowName($0.windowMinutes)) \(Int($0.effectiveUsed().rounded()))% used, \(Fmt.countdown(to: $0.resetsAt))" }
            print("limits [Antigravity] as of \(df.string(from: ag.updatedAt)) (\(ag.source)): \(ws.joined(separator: " | "))")
        } else {
            print("limits [Antigravity]: no file from the agy companion helper yet")
        }
        func modelList(_ entries: [UsageEntry]) -> String {
            let names = Set(entries.filter { !ModelBreakdown.hides($0) }.map(\.model)).sorted()
            return names.isEmpty ? "" : ", " + names.joined(separator: ", ")
        }
        let opencode = r.entries.filter { $0.provider == .opencode }
        if opencode.isEmpty {
            print("opencode: no usage found")
        } else {
            print("opencode: \(opencode.reduce(0) { $0 + $1.replyCount }) responses, \(Fmt.tokens(opencode.reduce(0) { $0 + $1.totalTokens })) tok\(modelList(opencode))")
        }
        for (provider, tag) in [(Provider.copilot, "copilot"), (.qwen, "qwen"), (.kimi, "kimi"), (.deepSeek, "dsh"), (.gemini, "gemini"), (.cline, "cline")] {
            let entries = r.entries.filter { $0.provider == provider }
            if !entries.isEmpty {
                print("\(tag): \(entries.reduce(0) { $0 + $1.replyCount }) responses, \(Fmt.tokens(entries.reduce(0) { $0 + $1.totalTokens })) tok\(modelList(entries))")
            }
        }
        for folder in r.claudeFolderHints { print("limits [Claude]: sessions in a folder not added yet: \(CodexFolders.displayPath(URL(fileURLWithPath: folder)))") }
        print("claude sign-ins: \(r.claudeSignIns.files) transcripts with a sign-in line, \(r.claudeSignIns.withAccount) naming the account")
        for range in CostRange.allCases {
            let s = CostMath.summarize(r.entries, since: CostMath.startDate(for: range), prices: prices)
            let workBuddy = r.entries.filter { $0.provider == .workBuddy && $0.date >= CostMath.startDate(for: range) }
            let credits = workBuddy.compactMap(\.credits)
            if !workBuddy.isEmpty {
                let creditText = credits.isEmpty ? "unavailable" : String(credits.reduce(0, +))
                print("WorkBuddy \(range.rawValue): \(workBuddy.reduce(0) { $0 + $1.replyCount }) responses, \(workBuddy.reduce(0) { $0 + $1.totalTokens }) tokens, \(creditText) credits recorded")
            }
            let parts = Provider.allCases.map { p -> String in
                let b = s.byProvider[p] ?? Bucket()
                return "\(p.rawValue) \(Fmt.usd(b.cost)) (\(Fmt.tokens(b.tokens)) tok)"
            }
            let accts = s.byCodexAccount.map { "\(AccountNames.codex($0.key)) \(Fmt.usd($0.value.cost))" }.sorted()
            let claudeAccts = s.byClaudeAccount.map { "\(AccountNames.claude($0.key)) \(Fmt.usd($0.value.cost))" }.sorted()
            print("cost \(range.rawValue): \(parts.joined(separator: ", ")) | total \(Fmt.usd(s.total)) | codex accounts: \(accts.joined(separator: ", ")) | claude accounts: \(claudeAccts.joined(separator: ", "))")
            if range == .month {
                for m in s.byModel { print("   \(m.key): \(Fmt.tokens(m.tokens)) tok, \(s.amount(for: m) ?? "no price")") }
            }
        }
    }
}

// The time zone picked in Settings, before anything reads a date.
AppCalendar.applyTimeZone()
if CommandLine.arguments.contains("--snapshot") {
    MainActor.assumeIsolated {
        let model = AppModel()
        let deadline = Date().addingTimeInterval(60)
        while model.result == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        // Scroll views and native controls need an AppKit host to appear in a snapshot.
        let host = NSHostingView(rootView: MenuContent().environmentObject(model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("panel.png")
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: url)
            print(url.path)
        }
    }
    exit(0)
}
if CommandLine.arguments.contains("--dump") {
    Dump.run()
    exit(0)
}
if let index = CommandLine.arguments.firstIndex(of: "--claude-collection-mode") {
    let action = CommandLine.arguments.dropFirst(index + 1).first ?? "status"
    do {
        if let mode = ClaudeCollectionMode(rawValue: action) { try mode.save() }
        else if action != "status" {
            print("Usage: --claude-collection-mode [status|session-only|session-and-poll]")
            exit(2)
        }
        print(ClaudeCollectionMode.load().rawValue)
        exit(0)
    } catch {
        print("Could not save Claude collection mode: \(error.localizedDescription)")
        exit(1)
    }
}
// `--login-item on|off|status`: manage "Open at login" from the terminal (used by install.sh).
if let i = CommandLine.arguments.firstIndex(of: "--login-item") {
    let action = CommandLine.arguments.dropFirst(i + 1).first ?? "status"
    do {
        if action == "on" { try LoginItem.set(true) }
        if action == "off" { try LoginItem.set(false) }
        print("Open at login: \(LoginItem.statusText)")
        exit(0)
    } catch {
        print("Open at login: failed (\(error.localizedDescription)); now \(LoginItem.statusText)")
        exit(1)
    }
}
// One copy at a time: two would both write the same history files. A second launch hands over to the first.
if let id = Bundle.main.bundleIdentifier,
   let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
       .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }) {
    running.activate()
    exit(0)
}
QuotaDesign.migrateRetiredStyles()
NommeterApp.main()
