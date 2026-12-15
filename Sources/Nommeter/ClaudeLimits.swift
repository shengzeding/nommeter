import Foundation

enum ClaudeCollectionMode: String, CaseIterable {
    case sessionOnly = "session-only"
    case sessionAndPoll = "session-and-poll"

    private static var file: URL {
        realHome.appendingPathComponent(".claude/nommeter/settings/collection-mode")
    }

    var title: String {
        switch self {
        case .sessionOnly: return "Local session only"
        case .sessionAndPoll: return "Session + periodic lookup"
        }
    }

    static func load() -> Self {
        guard let value = try? String(contentsOf: file, encoding: .utf8) else { return .sessionOnly }
        return Self(rawValue: value.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .sessionOnly
    }

    func save() throws {
        let file = Self.file
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data((rawValue + "\n").utf8).write(to: file, options: .atomic)
    }
}

/// One session's limits as the companion mod filed them. This app never makes a usage request.
struct ClaudeLimitRecord: Equatable {
    var session: String              // "" for numbers from a mod older than 0.2, which kept no sessions
    var transcript: String?          // the session's transcript file; nil or empty when unknown
    var plan: String?                // the plan's kind the mod saw (0.3+): pro, max_5x, team…
    var checkedAt: Date?             // the mod's last sign of life in this session
    var windows: [String: LimitWindow]

    var lastObserved: Date? { windows.values.compactMap(\.observedAt).max() }

    /// Every session's record in the mod's two files. Numbers filed only at the top of a file (by a mod older
    /// than 0.2, perhaps still running in a session started before an update) count as a record with no session.
    static func load(mode: ClaudeCollectionMode = .load(),
                     directory: URL = realHome.appendingPathComponent(".claude/nommeter")) -> [ClaudeLimitRecord] {
        var records: [ClaudeLimitRecord] = []
        // The first file can also contain session observations from an older mod.
        for file in ["claude-limits.json", "claude-session-limits.json"] {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)),
                  let snapshot = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let sessions = snapshot["sessions"] as? [String: [String: Any]] ?? [:]
            var fileRecords: [ClaudeLimitRecord] = []
            for (id, record) in sessions.sorted(by: { $0.key < $1.key }) {
                let windows = parse(record["windows"], fallbackDate: isoDate(record["updatedAt"]), mode: mode)
                fileRecords.append(ClaudeLimitRecord(session: id, transcript: record["transcript"] as? String,
                                                     plan: record["plan"] as? String,
                                                     checkedAt: isoDate(record["checkedAt"]), windows: windows))
            }
            var legacy = parse(snapshot["windows"], fallbackDate: isoDate(snapshot["updatedAt"]), mode: mode)
            legacy = legacy.filter { key, window in
                fileRecords.allSatisfy { ($0.windows[key]?.observedAt ?? .distantPast) < (window.observedAt ?? .distantPast) }
            }
            let latestCheck = fileRecords.compactMap(\.checkedAt).max() ?? .distantPast
            let legacyCheck = isoDate(snapshot["checkedAt"]).flatMap { $0 > latestCheck ? $0 : nil }
            if !legacy.isEmpty || legacyCheck != nil {
                fileRecords.append(ClaudeLimitRecord(session: "", transcript: nil, plan: nil, checkedAt: legacyCheck, windows: legacy))
            }
            records += fileRecords
        }
        return records
    }

    private static func parse(_ value: Any?, fallbackDate: Date?, mode: ClaudeCollectionMode) -> [String: LimitWindow] {
        guard let raw = value as? [String: [String: Any]] else { return [:] }
        var windows: [String: LimitWindow] = [:]
        for (key, record) in raw {
            let fromSession = record["source"] as? String == "session"
            guard fromSession || mode == .sessionAndPoll,
                  let used = double(record["percentUsed"]),
                  let observedAt = isoDate(record["observedAt"]) ?? fallbackDate else { continue }
            windows[key] = LimitWindow(usedPercent: used, resetsAt: isoDate(record["resetsAt"], allowFuture: true),
                                       windowMinutes: key == "five_hour" ? 300 : 10080,
                                       observedAt: observedAt, label: ClaudeLimits.label(for: key), exact: true)
        }
        return windows
    }

    /// ISO 8601 with any number of fractional digits ("…59.526122+00:00" from the API).
    static func isoDate(_ v: Any?, allowFuture: Bool = false) -> Date? {
        guard let s = v as? String else { return nil }
        let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return allowFuture ? parseFutureTimestamp(trimmed) : parseTimestamp(trimmed)
    }
}

/// One Claude account's limits: the newest of each window across the sessions signed in to it.
struct ClaudeLimits {
    var account: String              // "claude-code#1"…, or ClaudeAccounts.key when the account can't be told
    var id: String                   // what the menu bar, widget and quota history call it (ClaudeAccounts.limitID)
    var updatedAt: Date
    var checkedAt: Date              // the mod's last sign of life (0.1.2+), or updatedAt
    var windows: [LimitWindow]       // session (5h) first, then weekly, then per-model weekly
    var plan: String?                // the newest plan kind its sessions reported, if any

    init?(account: String, id: String, records: [ClaudeLimitRecord]) {
        var windows: [String: LimitWindow] = [:]
        for record in records {
            for (key, window) in record.windows where (window.observedAt ?? .distantPast) >= (windows[key]?.observedAt ?? .distantPast) {
                windows[key] = window
            }
        }
        guard let updated = windows.values.compactMap(\.observedAt).max() else { return nil }
        let preferred = ["five_hour", "seven_day"]
        let ordered = preferred + windows.keys.filter { !preferred.contains($0) }.sorted()
        self.account = account
        self.id = id
        updatedAt = updated
        checkedAt = max(updated, records.compactMap(\.checkedAt).max() ?? updated)
        self.windows = ordered.compactMap { windows[$0] }
        plan = records.filter { ClaudeAccounts.planName($0.plan) != nil }
            .max { ($0.checkedAt ?? $0.lastObserved ?? .distantPast) < ($1.checkedAt ?? $1.lastObserved ?? .distantPast) }?.plan
    }

    /// While a Claude Code session with plan limits is open, the mod checks in every minute (0.1.2+;
    /// older versions only when the numbers change). Claude Code use that long goes unanswered
    /// means the mod has likely stopped, usually after a Claude Code update changed its interface.
    static let staleAfter: TimeInterval = 10 * 60

    /// The last Claude Code reply, when a reply more than `staleAfter` ago has had no check-in since.
    /// Replies within a couple of minutes of a check-in count as answered by it.
    func staleSince(claudeActivity dates: [Date], now: Date = Date()) -> Date? {
        let unanswered = dates.filter { $0 > checkedAt.addingTimeInterval(120) }
        guard let first = unanswered.min(), now.timeIntervalSince(first) > Self.staleAfter else { return nil }
        return unanswered.max()
    }

    /// The first reply since the last check-in that the mod hasn't answered: when a silence began.
    func unansweredSince(claudeActivity dates: [Date]) -> Date? {
        dates.filter { $0 > checkedAt.addingTimeInterval(120) }.min()
    }

    /// The 5-hour and weekly windows as a snapshot, so the menu bar meter can show Claude too.
    var snapshot: LimitSnapshot {
        LimitSnapshot(observedAt: updatedAt, plan: id,
                      primary: windows.first { $0.windowMinutes == 300 },
                      secondary: windows.first { $0.windowMinutes == 10080 && $0.label == nil })
    }

    static func label(for key: String) -> String? {
        switch key {
        case "five_hour", "seven_day": return nil
        default:
            var scope = key
            for prefix in ["seven_day:", "seven_day_"] where scope.hasPrefix(prefix) { scope.removeFirst(prefix.count) }
            let words = scope.replacingOccurrences(of: "_", with: " ")
            return "Weekly · " + words.prefix(1).uppercased() + words.dropFirst()
        }
    }

}
