import Foundation

enum Provider: String, CaseIterable, Codable {
    case codex = "Codex"
    case claude = "Claude"
    case workBuddy = "WorkBuddy"
    case antigravity = "Antigravity"
    case opencode = "OpenCode"
    case copilot = "Copilot"
    case qwen = "Qwen"
    case kimi = "Kimi"
    case deepSeek = "DeepSeek"
    case gemini = "Gemini"
    case cline = "Cline"    // Kept for existing ledger entries, receipts and backups.
    static var accountSources: [Provider] { allCases.filter { $0 != .cline } }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .copilot: "Copilot CLI"
        case .qwen: "Qwen Code"
        case .kimi: "Kimi CLI"
        case .deepSeek: "DeepSeek Harness"
        case .gemini: "Gemini CLI"
        default: rawValue
        }
    }
    /// Codex and Claude Code are the main sources: always listed, even with no usage. Others are optional extras.
    var isPrimary: Bool { self == .codex || self == .claude }
}

/// One model response, reduced to numbers. Message text is never stored.
struct UsageEntry: Codable, Equatable {
    var date: Date
    var provider: Provider
    var account: String      // Codex: plan ("plus", "plus#2"…); Claude: "claude-code#1", "claude-code#2"… (see ClaudeAccounts)
    var model: String
    var input: Int           // uncached input tokens
    var cacheRead: Int
    var cacheWrite5m: Int
    var cacheWrite1h: Int
    var output: Int          // includes reasoning/thinking tokens
    var fast: Bool
    /// Number of replies in a daily total or a Copilot shutdown event. Nil for one reply.
    var replies: Int? = nil
    /// Set on a daily total: whether its replies were billed at the long-context rate, which can't be told
    /// from summed token counts. Nil: judged from the reply's own size.
    var longContext: Bool? = nil
    /// Set on a daily total: the replies in it (Ledger.foldHash of their keys, 8 bytes each, base64), so one
    /// read again from a log that comes back (an unmounted drive, a folder added again) isn't counted twice.
    var folded: String? = nil

    var cacheWriteUnspecified: Int? = nil
    /// WorkBuddy credits recorded for this response. Nil means the log had no credit figure.
    var credits: Double? = nil

    var cacheWriteTokens: Int { cacheWrite5m + cacheWrite1h + (cacheWriteUnspecified ?? 0) }
    var totalTokens: Int { input + cacheRead + cacheWriteTokens + output }
    var replyCount: Int { replies ?? 1 }
    var isDailyTotal: Bool { folded != nil }
}

/// Which model names the model breakdown leaves out. OpenCode codenames are hidden by default; the account
/// page can show them by name, and they stay unpriced either way. Their tokens are always in the totals.
enum ModelBreakdown {
    static let showsStealthNamesKey = "opencodeShowStealthModelNames"

    static var showsStealthNames: Bool {
        UserDefaults.standard.bool(forKey: showsStealthNamesKey)
    }

    /// Tokens that are counted but can't have a price: they never belong in the "no price" reminder.
    static func neverPriced(_ entry: UsageEntry) -> Bool {
        entry.model == "unknown" || (entry.provider == .opencode && OpenCodeScanner.isStealthModel(entry.model))
    }

    static func hides(_ entry: UsageEntry) -> Bool {
        if entry.model == "unknown" { return true }
        guard entry.provider == .opencode, OpenCodeScanner.isStealthModel(entry.model) else { return false }
        return !showsStealthNames
    }
}

/// Model names come straight from log fields. Anything that doesn't look like a model id (a sentence that
/// landed in the field, say) is stored as "unknown", so log text never reaches the ledger, backups or posters.
enum ModelName {
    static func clean(_ raw: String?) -> String {
        guard let raw, (1...100).contains(raw.utf8.count),
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._:/@[]-<>".contains($0)) }) else { return "unknown" }
        return raw
    }
}

extension UsageEntry {
    private enum CodingKeys: String, CodingKey {
        case date, provider, account, model, input, cacheRead, cacheWrite5m, cacheWrite1h, output, fast, replies, longContext, folded
        case cacheWriteUnspecified, credits
    }

    /// Saved entries (ledger, scan cache, backups) are cleaned the same way as newly read ones.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let provider = try c.decode(Provider.self, forKey: .provider)
        let cleaned = ModelName.clean(try c.decode(String.self, forKey: .model))
        // Keep an OpenCode codename so the account page can show it on request; it is never priced.
        let model = provider == .opencode ? (OpenCodeScanner.stealthName(cleaned) ?? cleaned) : cleaned
        self.init(date: try c.decode(Date.self, forKey: .date),
                  provider: provider,
                  account: try c.decode(String.self, forKey: .account),
                  model: model,
                  input: try c.decode(Int.self, forKey: .input),
                  cacheRead: try c.decode(Int.self, forKey: .cacheRead),
                  cacheWrite5m: try c.decode(Int.self, forKey: .cacheWrite5m),
                  cacheWrite1h: try c.decode(Int.self, forKey: .cacheWrite1h),
                  output: try c.decode(Int.self, forKey: .output),
                  fast: try c.decode(Bool.self, forKey: .fast),
                  replies: try c.decodeIfPresent(Int.self, forKey: .replies),
                  longContext: try c.decodeIfPresent(Bool.self, forKey: .longContext),
                  folded: try c.decodeIfPresent(String.self, forKey: .folded),
                  cacheWriteUnspecified: try c.decodeIfPresent(Int.self, forKey: .cacheWriteUnspecified),
                  credits: try c.decodeIfPresent(Double.self, forKey: .credits))
    }
}

struct LimitWindow: Codable, Equatable {
    var usedPercent: Double
    var resetsAt: Date?
    var windowMinutes: Int
    var observedAt: Date? = nil
    var label: String? = nil     // overrides the name derived from windowMinutes ("Weekly · Opus")
    /// True for Claude, whose mod reports exact (even fractional) percentages: no rounding up at 99%.
    var exact: Bool? = nil

    /// The log only updates when Codex is used; once the reset time has passed the window is fresh.
    var displayLabel: String? {
        label.map {
            $0.replacingOccurrences(of: "Weekly · ", with: AppLanguage.current.text("Weekly") + " · ")
                .replacingOccurrences(of: " · Weekly", with: " · " + AppLanguage.current.text("Weekly"))
                .replacingOccurrences(of: " · 5h", with: " · " + AppLanguage.current.text("5h"))
        }
    }

    func effectiveUsed(now: Date = Date()) -> Double {
        if let resetsAt, resetsAt <= now { return 0 }
        return reportedUsed
    }

    /// Codex logs whole percents and, once a limit is reached, refuses requests without logging 100%,
    /// so 99% is the fullest reading it leaves. Show that (and any reading under 1% left) as used up.
    static let usedUpAt = 99.0
    var reportedUsed: Double { exact != true && usedPercent >= Self.usedUpAt ? 100 : usedPercent }
}

struct LimitSnapshot: Codable {
    var observedAt: Date
    var plan: String
    var primary: LimitWindow?
    var secondary: LimitWindow?
}

/// Cached result for one log file, reused while the file's size and mtime are unchanged.
struct FileScan {
    var size: Int
    var mtime: Date
    var entries: [String: UsageEntry]       // dedupe key -> entry
    var quotaSamples: [QuotaSample.Key: QuotaSample] = [:]
    var limits: [String: LimitSnapshot]     // plan -> latest snapshot in this file
    var confirmedKimiModels: Set<String> = [] // Entries matched to verified turn or step models.
    var claudeSignIns: [ClaudeSignIn] = []  // Claude transcripts: the accounts the session signed in with, in order
}

/// A Claude Code session signing in, as its transcript records it (see ClaudeAccounts).
struct ClaudeSignIn: Equatable, Codable {
    var at: Date?
    var tag: String
}

struct CostLine: Identifiable {
    var id: String { key }
    var key: String
    var cost: Double
    var tokens: Int
}

struct PeriodCost: Identifiable {
    var id: String { "\(start.timeIntervalSince1970)-\(provider.rawValue)" }
    var start: Date
    var provider: Provider
    var cost: Double
    /// Every entry's tokens, priced or not: what charts plot when costs are hidden.
    var tokens = 0
}

/// Settings → General → Hide costs: token counts stand in for API-equivalent costs everywhere except the
/// Prices pane (a price table is not spending) and the --dump console output.
enum CostDisplay {
    static let hideKey = "hideCosts"
    static var hidden: Bool { UserDefaults.standard.bool(forKey: hideKey) }
}

enum CostRange: String, CaseIterable, Identifiable {
    case today = "Today"
    case week = "7 days"
    case month = "30 days"
    case all = "All"
    var id: String { rawValue }
    var chartUnit: Calendar.Component { self == .today ? .hour : .day }
    /// nil = everything in the logs and the saved ledger.
    var days: Int? { switch self { case .today: 1; case .week: 7; case .month: 30; case .all: nil } }
}

struct ScanResult {
    /// Reused only when the visible usage records are unchanged.
    var usageRevision = UUID()
    var entries: [UsageEntry]
    var limits: [LimitSnapshot]      // latest per Codex plan
    var quotaSamples: [QuotaSample]
    var retainedOnly: Int            // responses kept in the ledger whose log file is gone
    var claudeLimits: [ClaudeLimits] // per Claude account, from the nommeter-limits mod inside Claude Code
    var antigravityLimits: AntigravityLimits? = nil // from the optional agy CLI companion helper
    var claudeFolderHints: [String]  // Claude folders with sessions this app can't read yet
    var claudeSignIns = (files: 0, withAccount: 0)  // transcripts with a sign-in line, and those naming the account
    var claudeSignedInActivity: [Date] = []          // replies in transcripts that have a sign-in line
    var historyNotes: [String] = []                  // problems reading the ledger or limit history this run
    // Quota freshness still needs activity from sources excluded from statistics.
    var excludedClaudeActivity: [String: [Date]] = [:]
    var excludedAntigravityActivity: [Date] = []
    var claudeActivity: [Date] {
        if !excludedClaudeActivity.isEmpty { return excludedClaudeActivity.values.flatMap { $0 } }
        return entries.filter { $0.provider == .claude }.map(\.date)
    }
    var antigravityActivity: [Date] {
        if !excludedAntigravityActivity.isEmpty { return excludedAntigravityActivity }
        return entries.filter { $0.provider == .antigravity }.map(\.date)
    }

    func antigravityStale(_ limits: AntigravityLimits) -> Date? {
        limits.staleSince(activity: antigravityActivity, now: scannedAt)
    }

    /// Replies that should have moved a set of limits: those from its account, or with one set, every reply
    /// from a signed-in session. Sessions with no sign-in line (an API key, a cloud provider) have no plan
    /// limits for the mod to report, so their replies never make limits look stale. Only where no transcript
    /// records a sign-in at all (a Claude Code too old to write the line) does every reply count.
    func claudeActivity(for limits: ClaudeLimits) -> [Date] {
        // With two accounts known, only one may report limits; its check must still ignore the other's replies.
        if claudeLimits.count > 1 || ClaudeAccounts.hasSeveral {
            guard limits.account != ClaudeAccounts.key else { return [] }
            if let dates = excludedClaudeActivity[limits.account] { return dates }
            return entries.filter { $0.provider == .claude && $0.account == limits.account }.map(\.date)
        }
        return claudeSignIns.files > 0 ? claudeSignedInActivity : claudeActivity
    }

    /// The last reply a set of limits hasn't caught up with, when it looks stale (see ClaudeLimits.staleSince).
    func claudeStale(_ limits: ClaudeLimits) -> Date? {
        limits.staleSince(claudeActivity: claudeActivity(for: limits), now: scannedAt)
    }
    var scannedAt: Date
    var fileCount: Int
    var seconds: Double
}

/// How usage compares with an even pace through the window.
struct Pace {
    var reserve: Double          // elapsed % minus used %: positive = under pace
    var expectedLeft: Double     // % that would be left now at an even pace (where the marker goes)
    var runsOutIn: TimeInterval? // nil = lasts until the reset at the current rate
    var headroom: Double?        // how many times the current rate the remaining budget allows
}

extension LimitWindow {
    func pace(now: Date = Date()) -> Pace? {
        guard let resetsAt else { return nil }
        let total = Double(windowMinutes) * 60
        let remainingTime = resetsAt.timeIntervalSince(now)
        guard total > 0, remainingTime > 0, remainingTime <= total else { return nil }
        let elapsed = 1 - remainingTime / total                 // 0…1
        let used = min(max(effectiveUsed(now: now), 0), 100)
        var pace = Pace(reserve: elapsed * 100 - used, expectedLeft: (1 - elapsed) * 100,
                        runsOutIn: nil, headroom: nil)
        guard elapsed > 0.02, used > 0 else { return pace }      // too early, or nothing used yet
        let ratePerSecond = used / (elapsed * total)             // % per second so far
        let secondsToEmpty = (100 - used) / ratePerSecond
        if secondsToEmpty < remainingTime { pace.runsOutIn = secondsToEmpty }
        pace.headroom = ((100 - used) / remainingTime) / ratePerSecond
        return pace
    }
}
