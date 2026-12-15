import Foundation

/// Antigravity plan limits written by the optional `agy` CLI companion helper to
/// `~/.gemini/nommeter/antigravity-limits.json`. This app never runs `agy` or opens network connections.
struct AntigravityLimits: Equatable {
    struct Group: Identifiable, Equatable {
        var id: String
        var name: String
        var windows: [LimitWindow]

        var shortName: String {
            switch id {
            case "gemini": "Gemini"
            case "3p": "Claude & GPT"
            default: name
            }
        }
    }

    var updatedAt: Date
    var checkedAt: Date
    var source: String
    var plan: String?
    var groups: [Group]

    static let panelVisibleKey = "showAntigravityLimitsInPanel"
    static let fileName = "antigravity-limits.json"
    static var directory: URL { realHome.appendingPathComponent(".gemini/nommeter", isDirectory: true) }
    /// Warn when activity goes unanswered for five minutes longer than the refresh interval.
    static var staleAfter: TimeInterval { requestAfter + 5 * 60 }

    /// The only folder the app may write. The companion creates it on install, so it also says the companion
    /// is there. Its script lives in ~/.local/share/nommeter/, out of the app's reach.
    static var requestDirectory: URL { directory.appendingPathComponent("requests", isDirectory: true) }
    static let requestFileName = "refresh-request"
    /// Ask for new numbers when the shown ones are older than this: 15 minutes unless the user chose another
    /// (Accounts → Antigravity). Each request makes the helper call `agy usage`, which asks Google's servers.
    static let refreshMinutesKey = "antigravityRefreshMinutes"
    static let refreshChoices = [5, 15, 30, 60]
    static let defaultRefreshMinutes = 15
    static var refreshMinutes: Int {
        let saved = UserDefaults.standard.integer(forKey: refreshMinutesKey)
        return refreshChoices.contains(saved) ? saved : defaultRefreshMinutes
    }
    static var requestAfter: TimeInterval { TimeInterval(refreshMinutes * 60) }
    private static var lastRequest: Date?

    enum RefreshOutcome: Equatable {
        case requested
        case fresh
        case cooldown
        case notInstalled
        case failed
    }

    /// Asks the companion for fresh numbers by touching `refresh-request`; launchd starts the helper when
    /// that file changes. Only when the helper is installed, the numbers are missing or past the selected interval, and not
    /// more than once a minute. Returns why no request was written so the UI can explain the state accurately.
    @discardableResult
    static func requestRefresh(current: AntigravityLimits?, requestDirectory: URL = requestDirectory,
                               now: Date = Date()) -> RefreshOutcome {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: requestDirectory.path, isDirectory: &isFolder),
              isFolder.boolValue else { return .notInstalled }
        // The helper's Stop hook reads the interval from here, so a change in Accounts reaches it.
        syncRefreshMinutes(requestDirectory: requestDirectory)
        if let current, now.timeIntervalSince(current.checkedAt) < requestAfter { return .fresh }
        if let lastRequest, now.timeIntervalSince(lastRequest) < 60 { return .cooldown }
        // Overwritten in place, not replaced, so launchd's WatchPaths sees the change.
        let stamp = Data(ISO8601DateFormatter().string(from: now).utf8)
        guard writeRequest(stamp, name: requestFileName, in: requestDirectory) else { return .failed }
        lastRequest = now
        return .requested
    }

    /// Convenience Bool wrapper used when opening the menu or Dashboard quietly asks for fresh numbers.
    @discardableResult
    static func requestRefreshIfNeeded(current: AntigravityLimits?, requestDirectory: URL = requestDirectory,
                                       now: Date = Date()) -> Bool {
        requestRefresh(current: current, requestDirectory: requestDirectory, now: now) == .requested
    }

    static let refreshMinutesFileName = "refresh-minutes"

    /// Tells the helper's Stop hook how often to ask for new numbers. Written only when the helper's requests
    /// folder already exists: the app never creates it, so it also never pretends the helper is installed.
    static func syncRefreshMinutes(_ minutes: Int = refreshMinutes, requestDirectory: URL = requestDirectory) {
        var isFolder: ObjCBool = false
        guard refreshChoices.contains(minutes),
              FileManager.default.fileExists(atPath: requestDirectory.path, isDirectory: &isFolder),
              isFolder.boolValue else { return }
        _ = writeRequest(Data("\(minutes)\n".utf8), name: refreshMinutesFileName, in: requestDirectory)
    }

    // Keep the watched inode. Never follow a link or wait on a pipe, even if a file
    // is replaced between opening the requests directory and writing the stamp.
    private static func writeRequest(_ data: Data, name: String, in directory: URL) -> Bool {
        let parent = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { return false }
        defer { close(parent) }
        let fd = openat(parent, name, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid() else { return false }
        if name == refreshMinutesFileName, info.st_size == data.count {
            var old = Data(count: data.count)
            let readCount = old.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
            if readCount == data.count && old == data { return true }
        }
        guard ftruncate(fd, 0) == 0 else { return false }
        return data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) == $0.count }
    }

    static func load(directory: URL = directory) -> AntigravityLimits? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return parse(data: data)
    }

    static func parse(data: Data) -> AntigravityLimits? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["format"] as? Int) == 1,
              let updatedAt = ClaudeLimitRecord.isoDate(root["updatedAt"]),
              let rawGroups = root["groups"] as? [[String: Any]] else { return nil }
        let checkedAt = ClaudeLimitRecord.isoDate(root["checkedAt"]) ?? updatedAt
        let source = (root["source"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "agy"
        let plan = (root["plan"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        var groups: [Group] = []
        for raw in rawGroups {
            guard let id = raw["id"] as? String, !id.isEmpty,
                  let name = raw["name"] as? String, !name.isEmpty,
                  let rawWindows = raw["windows"] as? [[String: Any]] else { continue }
            var windows: [LimitWindow] = []
            for item in rawWindows {
                guard let used = double(item["percentUsed"]), used.isFinite, (0...100).contains(used),
                      let mins = (item["windowMinutes"] as? NSNumber)?.intValue, mins > 0 else { continue }
                let resets = ClaudeLimitRecord.isoDate(item["resetsAt"], allowFuture: true).flatMap { date in
                    date.timeIntervalSince(updatedAt) <= 31 * 86_400 ? date : nil
                }
                windows.append(LimitWindow(usedPercent: used, resetsAt: resets, windowMinutes: mins,
                                           observedAt: updatedAt, label: nil, exact: true))
            }
            if !windows.isEmpty {
                groups.append(Group(id: id, name: name, windows: windows))
            }
        }
        guard !groups.isEmpty else { return nil }
        return AntigravityLimits(updatedAt: updatedAt, checkedAt: checkedAt, source: source, plan: plan, groups: groups)
    }

    static let planPrefix = "antigravity-"
    static func isLimit(_ plan: String) -> Bool { plan.hasPrefix(planPrefix) }

    static let panelGroupsKey = "antigravityPanelGroups"
    static let defaultPanelGroups: Set<String> = ["gemini"]
    static let standardGroups: [(id: String, name: String)] = [
        ("gemini", "Gemini"),
        ("3p", "Claude & GPT"),
    ]

    static func panelGroups(defaults: UserDefaults = .standard) -> Set<String> {
        if let saved = defaults.stringArray(forKey: panelGroupsKey) {
            return Set(saved)
        }
        return defaultPanelGroups
    }

    static func setPanelGroup(_ groupID: String, shown: Bool, defaults: UserDefaults = .standard) {
        var next = panelGroups(defaults: defaults)
        if shown { next.insert(groupID) } else { next.remove(groupID) }
        defaults.set(next.sorted(), forKey: panelGroupsKey)
    }

    /// Extracts the group ID (`"gemini"`, `"3p"`) from a snapshot plan ID (`"antigravity-gemini"`).
    static func groupID(for plan: String) -> String {
        plan.hasPrefix(planPrefix) ? String(plan.dropFirst(planPrefix.count)) : plan
    }

    func panelGroups(defaults: UserDefaults = .standard) -> [Group] {
        let allowed = Self.panelGroups(defaults: defaults)
        let filtered = groups.filter { allowed.contains($0.id) }
        if filtered.isEmpty && defaults.object(forKey: Self.panelGroupsKey) == nil {
            return groups.first.map { [$0] } ?? []
        }
        return filtered
    }

    /// "Antigravity · Gemini" for a limit id such as `antigravity-gemini`.
    static func displayName(for plan: String) -> String {
        let group = plan.hasPrefix(planPrefix) ? String(plan.dropFirst(planPrefix.count)) : plan
        switch group {
        case "gemini": return "Antigravity · Gemini"
        case "3p": return "Antigravity · Claude & GPT"
        default: return "Antigravity · " + group
        }
    }

    /// Each model group as its own account (id `antigravity-<group>`) with a 5-hour and a weekly window, like Codex and Claude.
    var snapshots: [(name: String, snapshot: LimitSnapshot)] {
        groups.map { group in
            let five = group.windows.first { $0.windowMinutes == 300 }
            let week = group.windows.first { $0.windowMinutes == 10080 }
            let rest = group.windows.filter { $0.windowMinutes != 300 && $0.windowMinutes != 10080 }
            return ("Antigravity · " + group.shortName,
                    LimitSnapshot(observedAt: updatedAt, plan: Self.planPrefix + group.id,
                                  primary: five ?? rest.first, secondary: week ?? (five == nil ? rest.dropFirst().first : rest.first)))
        }
    }

    /// Flat list with group-prefixed labels for the Dashboard quota grid.
    var flatWindows: [LimitWindow] {
        groups.flatMap { group in
            group.windows.map { window in
                var copy = window
                let suffix = window.windowMinutes == 300 ? "5h"
                    : (window.windowMinutes == 10080 ? "Weekly" : Fmt.windowName(window.windowMinutes))
                copy.label = "\(group.shortName) · \(suffix)"
                return copy
            }
        }
    }

    /// The first reply the helper hasn't answered, when the silence began.
    func unansweredSince(activity dates: [Date]) -> Date? {
        dates.filter { $0 > checkedAt.addingTimeInterval(120) }.min()
    }

    /// True when a refresh request was written after `checkedAt` and has gone unanswered for at least `grace` seconds
    /// (e.g. the LaunchAgent was removed/disabled in Login Items & Extensions, or `agy` failed).
    func requestUnanswered(requestDirectory: URL = Self.requestDirectory, now: Date = Date(), grace: TimeInterval = 25) -> Bool {
        let url = requestDirectory.appendingPathComponent(Self.requestFileName)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let requestedAt = values.contentModificationDate else { return false }
        return requestedAt > checkedAt && now.timeIntervalSince(requestedAt) >= grace
    }

    func staleSince(activity dates: [Date], now: Date = Date()) -> Date? {
        let unanswered = dates.filter { $0 > checkedAt.addingTimeInterval(120) }
        guard let first = unanswered.min(), now.timeIntervalSince(first) > Self.staleAfter else { return nil }
        return unanswered.max()
    }
}
