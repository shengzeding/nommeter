import AppKit
import SwiftUI

// Compiled by the default build (see Edition); omitted by `./scripts/build-app.sh --offline`.
// Network code may live here and nowhere else; the offline build's source and binary checks rely on that.

/// The opt-in online features: checking for a new version and fetching the price table. Each starts off and
/// stays off until the user turns it on; each runs at most once a day, plus whenever the user asks.
@MainActor
final class OnlineFeatures: ObservableObject {
    static let shared = OnlineFeatures()
    static let interval: TimeInterval = 24 * 3600

    enum Feature: String, CaseIterable {
        case updates, prices
        var enabledKey: String { "online.\(rawValue).enabled" }
        var checkedKey: String { "online.\(rawValue).checkedAt" }
        var statusKey: String { "online.\(rawValue).status" }
        var failedKey: String { "online.\(rawValue).failed" }
        var retryKey: String { "online.\(rawValue).retryAt" }
    }

    enum ManualUpdateState: Equatable {
        case idle
        case checking
        case available(UpdateCheck.Release)
        case upToDate(String)
        case failed(String)
    }

    @Published private(set) var running: Set<Feature> = []
    @Published private(set) var revision = 0      // bumps when saved state changes, so views redraw
    @Published private(set) var manualUpdate: ManualUpdateState = .idle
    private var timer: Timer?
    private var pricesChanged: () -> Void = {}

    private let defaults = UserDefaults.standard

    func isOn(_ f: Feature) -> Bool { defaults.bool(forKey: f.enabledKey) }
    func checkedAt(_ f: Feature) -> Date? { defaults.object(forKey: f.checkedKey) as? Date }
    func status(_ f: Feature) -> String? { defaults.string(forKey: f.statusKey) }
    func failed(_ f: Feature) -> Bool { defaults.bool(forKey: f.failedKey) }

    /// A newer release, once the update check has found one.
    var availableUpdate: UpdateCheck.Release? {
        guard isOn(.updates), let version = defaults.string(forKey: "online.updates.latest"),
              UpdateCheck.isNewer(version, than: UpdateCheck.currentVersion),
              let page = defaults.string(forKey: "online.updates.page").flatMap(URL.init(string:)),
              UpdateCheck.isReleasePage(page) else { return nil }
        return .init(version: version, page: page)
    }

    var isSetUp: Bool { OnlineEndpoints.releasesURL != nil || OnlineEndpoints.pricesURL != nil }

    /// Starts the daily schedule. `pricesChanged` runs after a newer price table was saved or removed.
    func start(pricesChanged: @escaping () -> Void) {
        self.pricesChanged = pricesChanged
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in OnlineFeatures.shared.runDue() }
        }
        // Give the first scan a head start; nothing here is urgent.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.runDue() }
    }

    func setOn(_ f: Feature, _ on: Bool) {
        defaults.set(on, forKey: f.enabledKey)
        if on {
            run(f)
        } else {
            defaults.removeObject(forKey: f.checkedKey)
            defaults.removeObject(forKey: f.statusKey)
            defaults.removeObject(forKey: f.failedKey)
            defaults.removeObject(forKey: f.retryKey)
            if f == .updates {
                defaults.removeObject(forKey: "online.updates.latest")
                defaults.removeObject(forKey: "online.updates.page")
            } else if FileManager.default.fileExists(atPath: Pricing.downloadedURL.path) {
                // Off means the app's own table again.
                try? FileManager.default.removeItem(at: Pricing.downloadedURL)
                pricesChanged()
            }
        }
        revision += 1
    }

    func runDue(now: Date = Date()) {
        for f in Feature.allCases where isOn(f) {
            // After a failure, try again within the hour instead of the next day.
            if let retry = defaults.object(forKey: f.retryKey) as? Date, now >= retry { run(f); continue }
            if let last = checkedAt(f), now.timeIntervalSince(last) < Self.interval, now >= last { continue }
            run(f)
        }
    }

    func run(_ f: Feature) {
        guard isOn(f), !running.contains(f) else { return }
        running.insert(f)
        Task { @MainActor in
            defer { running.remove(f); revision += 1 }
            do {
                switch f {
                case .updates:
                    let release = try await UpdateCheck.latest()
                    guard isOn(f) else { return }
                    defaults.set(release.version, forKey: "online.updates.latest")
                    defaults.set(release.page.absoluteString, forKey: "online.updates.page")
                    let newer = UpdateCheck.isNewer(release.version, than: UpdateCheck.currentVersion)
                    record(f, newer ? AppLanguage.current.format("Version %@ is available.", release.version)
                                    : AppLanguage.current.format("Up to date (%@).", UpdateCheck.currentVersion), failed: false)
                case .prices:
                    let outcome = try await PriceUpdate.run(current: Pricing.loadDetailed().updated,
                                                             reference: PriceUpdate.bundledPrices)
                    guard isOn(f) else { try? FileManager.default.removeItem(at: Pricing.downloadedURL); return }
                    switch outcome {
                    case .updated(let date):
                        record(f, AppLanguage.current.format("Prices updated to %@.", date), failed: false)
                        pricesChanged()
                    case .upToDate(let date):
                        record(f, AppLanguage.current.format("Prices are up to date (%@).", date), failed: false)
                    }
                }
            } catch {
                guard isOn(f) else { return }
                record(f, Self.describe(error), failed: true)
            }
        }
    }

    /// Checks GitHub for a newer release right now, even if daily automatic checks are off.
    @discardableResult
    func checkForUpdatesNow() async -> ManualUpdateState {
        if case .checking = manualUpdate { return manualUpdate }
        manualUpdate = .checking
        let state: ManualUpdateState
        do {
            let release = try await UpdateCheck.latest()
            let newer = UpdateCheck.isNewer(release.version, than: UpdateCheck.currentVersion)
            if isOn(.updates) {
                defaults.set(release.version, forKey: "online.updates.latest")
                defaults.set(release.page.absoluteString, forKey: "online.updates.page")
                record(.updates, newer ? AppLanguage.current.format("Version %@ is available.", release.version)
                                       : AppLanguage.current.format("Up to date (%@).", UpdateCheck.currentVersion), failed: false)
                revision += 1
            }
            state = newer ? .available(release) : .upToDate(UpdateCheck.currentVersion)
        } catch {
            let message = Self.describe(error)
            if isOn(.updates) {
                record(.updates, message, failed: true)
                revision += 1
            }
            state = .failed(message)
        }
        manualUpdate = state
        return state
    }

    /// Runs an on-demand update check and presents the result in a native alert (used from the menu panel).
    func checkForUpdatesAndAlert() {
        guard manualUpdate != .checking else { return }
        Task { @MainActor in
            let result = await checkForUpdatesNow()
            let language = AppLanguage.current
            let alert = NSAlert()
            alert.icon = NSApp.applicationIconImage
            switch result {
            case .available(let release):
                alert.alertStyle = .informational
                alert.messageText = language.format("Version %@ is available.", release.version)
                alert.informativeText = language.text("Opens the release page. Nothing is downloaded automatically.")
                alert.addButton(withTitle: language.text("Open release page"))
                alert.addButton(withTitle: language.text("Later"))
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(release.page)
                }
            case .upToDate(let current):
                alert.alertStyle = .informational
                alert.messageText = language.format("You're up to date (v%@).", current)
                alert.informativeText = language.text("Nommeter is on the latest published release.")
                alert.addButton(withTitle: language.text("OK"))
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            case .failed(let reason):
                alert.alertStyle = .warning
                alert.messageText = language.text("Couldn't check for updates.")
                alert.informativeText = reason
                alert.addButton(withTitle: language.text("OK"))
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            case .idle, .checking:
                break
            }
        }
    }

    private func record(_ f: Feature, _ status: String, failed: Bool) {
        defaults.set(Date(), forKey: f.checkedKey)
        defaults.set(status, forKey: f.statusKey)
        defaults.set(failed, forKey: f.failedKey)
        // A little under the hourly timer, so the next tick retries rather than the one after.
        if failed { defaults.set(Date().addingTimeInterval(Self.retryAfter - 300), forKey: f.retryKey) }
        else { defaults.removeObject(forKey: f.retryKey) }
    }

    static let retryAfter: TimeInterval = 3600

    static func describe(_ error: Error) -> String {
        let language = AppLanguage.current
        switch error {
        case OnlineClient.Failure.notSetUp: return language.text("This build has no repository to check.")
        case OnlineClient.Failure.status(404): return language.text("Nothing published there yet.")
        case OnlineClient.Failure.status(let code): return language.format("The server answered %ld.", code)
        case OnlineClient.Failure.tooLarge: return language.text("The answer was too large and was ignored.")
        case OnlineClient.Failure.offline(let why): return language.format("Couldn't connect: %@", why)
        case PriceUpdate.Failure.invalid(let why): return language.format("The downloaded price table was rejected: %@.", why)
        case UpdateCheck.Failure.unreadable: return language.text("The release information couldn't be read.")
        default: return error.localizedDescription
        }
    }
}

/// Settings for the opt-in online features.
struct OnlineFeaturesSection: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var online = OnlineFeatures.shared

    var body: some View {
        Section("Online features") {
            row(.updates, title: "Check for new versions",
                detail: "Once a day, asks GitHub for the newest release of this app. Nothing is downloaded or installed.")
            row(.prices, title: "Update the price table",
                detail: "Once a day, downloads the price table from this app's repository. It replaces the built-in table only when it is newer; turning this off goes back to the built-in table.")
            if !online.isSetUp {
                Text("This build has no repository set, so these features have nothing to check.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Requests carry no account or usage details: only the app's name and version. Like any connection, they reveal this Mac's IP address to GitHub.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(online.revision)
    }

    private func row(_ f: OnlineFeatures.Feature, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: Binding(get: { online.isOn(f) }, set: { online.setOn(f, $0) }))
            Text(detail).font(.caption).foregroundStyle(.secondary)
            if online.isOn(f) {
                HStack(spacing: 6) {
                    if online.running.contains(f) {
                        ProgressView().controlSize(.mini)
                        Text("Checking…").font(.caption).foregroundStyle(.secondary)
                    } else if let status = online.status(f) {
                        Text(status + (online.checkedAt(f).map { " · " + Fmt.ago($0) } ?? ""))
                            .font(.caption).foregroundStyle(online.failed(f) ? .red : .secondary)
                    }
                    Spacer()
                    Button("Check now") { online.run(f) }
                        .controlSize(.small)
                        .disabled(online.running.contains(f))
                    if f == .updates, let update = online.availableUpdate {
                        Button("Open release page") { NSWorkspace.shared.open(update.page) }.controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Settings → About: on-demand update check with inline status (works even when daily checks are off).
struct AboutUpdateRow: View {
    @ObservedObject private var online = OnlineFeatures.shared

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if case .available(let release) = online.manualUpdate {
                    Button("Open release page") { NSWorkspace.shared.open(release.page) }
                }
                Button("Check for updates…") {
                    Task { await online.checkForUpdatesNow() }
                }
                .disabled(online.manualUpdate == .checking)
            }
        } label: {
            Text("Updates")
            switch online.manualUpdate {
            case .idle:
                EmptyView()
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Checking…")
                }
            case .available(let release):
                Text(AppLanguage.current.format("Version %@ is available.", release.version))
            case .upToDate(let current):
                Text(AppLanguage.current.format("You're up to date (v%@).", current))
            case .failed(let message):
                Text(message).foregroundStyle(.red)
            }
        }
    }
}

/// A line in the panel when a newer version is out.
struct UpdateNotice: View {
    @ObservedObject private var online = OnlineFeatures.shared

    var body: some View {
        if let update = online.availableUpdate {
            Button { NSWorkspace.shared.open(update.page) } label: {
                Label(AppLanguage.current.format("Version %@ is available", update.version), systemImage: "arrow.down.circle")
                    .font(.caption)
            }
            .buttonStyle(.link)
            .help(AppLanguage.current.text("Opens the release page. Nothing is downloaded automatically."))
            .id(online.revision)
        }
    }
}
