import AppKit
import CryptoKit
import Foundation

/// Account names. Codex accounts are told apart by the plan in their logs; each shows the plan's
/// name unless the user has renamed it. Claude accounts are numbered. Names stay on this Mac.
enum AccountNames {
    static let key = "accountNames"

    static func codex(_ plan: String, language: AppLanguage = .current) -> String {
        if let name = custom[plan]?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return planName(plan, language: language)
    }

    /// A Claude account's name: "Account 1", "Account 2", unless the user renamed it.
    static func claude(_ key: String, language: AppLanguage = .current) -> String {
        if let name = custom[key]?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return ClaudeAccounts.defaultName(key, language: language)
    }

    /// Any account's name, for places that list both services' accounts.
    static func any(_ key: String, language: AppLanguage = .current) -> String {
        ClaudeAccounts.isClaude(key) ? claude(key, language: language) : codex(key, language: language)
    }

    /// The name with its service, for places outside the Codex card (widgets, menus).
    static func labelled(_ plan: String, language: AppLanguage = .current) -> String {
        if let name = custom[plan]?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return "Codex · " + planName(plan, language: language)
    }

    /// "plus" → "Plus"; a second Plus account ("plus#2") → "Plus 2".
    static func planName(_ key: String, language: AppLanguage = .current) -> String {
        let (plan, index) = CodexAccounts.split(key: key)
        return baseName(plan, language: language) + (index > 1 ? " \(index)" : "")
    }

    private static func baseName(_ plan: String, language: AppLanguage) -> String {
        switch plan {
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "edu", "edu_plus": return "Edu"
        case "remote_unassigned": return language.text("Remote Codex (unassigned)")
        case "unknown": return language.text("Unknown account")
        default: return plan.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static var custom: [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func rename(_ plan: String, to name: String) {
        var names = custom
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        names[plan] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(names, forKey: key)
    }

    /// A stable order for Codex accounts: larger plans first, then in the order they were first seen.
    static func sorted<T>(_ items: [T], plan: (T) -> String) -> [T] {
        let order = ["pro", "plus", "business", "team", "enterprise", "edu_plus", "edu", "free", "unknown"]
        func rank(_ key: String) -> (Int, String, Int) {
            let (p, index) = CodexAccounts.split(key: key)
            return (order.firstIndex(of: p) ?? order.count - 1, p, index)
        }
        return items.sorted { rank(plan($0)) < rank(plan($1)) }
    }
}

/// Where Codex session logs are read from: ~/.codex, plus any folders the user added.
/// Added folders are remembered as security-scoped bookmarks, so the sandbox lets the app
/// read only folders the user picked.
enum CodexFolders {
    static let key = "extraCodexFolders"
    static let defaultRoot = realHome.appendingPathComponent(".codex")
    private static let bookmarks = FolderBookmarks(key: key)

    /// Folders the user added, resolved and opened for reading.
    static var extra: [URL] { bookmarks.available }
    /// Every added folder, including those that can't be opened now, so they can be removed.
    static var listed: [FolderBookmarks.Folder] { bookmarks.all }

    /// The session folders to scan. A picked folder can be a Codex home (holding `sessions`)
    /// or a sessions folder itself.
    static var sessionFolders: [URL] {
        homeFolders(defaultRoot) + extra.flatMap { logFolders($0) ?? [] }
    }

    private static func homeFolders(_ home: URL) -> [URL] {
        [home.appendingPathComponent("sessions"), home.appendingPathComponent("archived_sessions")]
    }

    private static func isRollout(_ name: String) -> Bool { name.hasPrefix("rollout-") }

    /// A Codex home: a "sessions" or "archived_sessions" folder, and Codex's own files or session logs.
    private static func isHome(_ root: URL) -> Bool {
        let logs = FolderCheck.subfolders(of: root).filter { ["sessions", "archived_sessions"].contains($0.lastPathComponent) }
        guard !logs.isEmpty else { return false }
        return FolderCheck.holdsFile(root, ["config.toml", "auth.json"])
            || logs.contains { FolderCheck.holdsLogs($0, depth: 4, includeCodexZstd: true, name: isRollout) }
    }

    /// What is read of an added folder (see FolderCheck): a Codex home's log folders, those of the Codex homes
    /// right inside it, or the folder itself when it holds Codex session logs. Nil when nothing is read.
    static func logFolders(_ url: URL, fresh: Bool = false) -> [URL]? {
        FolderCheck.memo("codex", url, fresh: fresh) {
            if FolderCheck.tooBroad(url) && !(FolderCheck.isDisk(url) && isHome(url)) { return nil }
            if isHome(url) { return homeFolders(url) }
            let homes = FolderCheck.subfolders(of: url).filter(isHome)
            if !homes.isEmpty { return homes.flatMap(homeFolders) }
            return FolderCheck.holdsLogs(url, depth: 4, includeCodexZstd: true, name: isRollout) ? [url] : nil
        }
    }

    static func isRead(_ url: URL) -> Bool { logFolders(url) != nil }

    static func add(_ url: URL) throws {
        let standard = url.standardizedFileURL
        guard standard != defaultRoot.standardizedFileURL else { return }
        guard logFolders(url, fresh: true) != nil else { throw FolderCheck.tooBroad(url) ? FolderCheck.Refusal.tooBroad : FolderCheck.Refusal.notCodex }
        try bookmarks.add(url)
    }

    static func remove(_ folder: FolderBookmarks.Folder) { bookmarks.remove(folder) }

    /// Asks the user for a Codex folder. Returns true when one was added.
    @MainActor static func choose() throws -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.message = AppLanguage.current.text("Choose a Codex folder (the one that contains “sessions”).")
        panel.prompt = AppLanguage.current.text("Add")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try add(url)
        return true
    }

    static func displayPath(_ url: URL) -> String {
        let path = url.path
        return path.hasPrefix(realHome.path) ? "~" + path.dropFirst(realHome.path.count) : path
    }
}

/// Which services the panel shows. A service appears once its data is found, unless hidden here.
enum ProviderVisibility {
    static let codexKey = "showCodex"
    static let claudeKey = "showClaude"

    static var claudeInstalled: Bool {
        FileManager.default.fileExists(atPath: realHome.appendingPathComponent(".claude/projects").path)
            || !ClaudeFolders.extra.isEmpty
    }
}

/// Tells Codex accounts apart. Each session log names the account that started it
/// (`creator_account_id`); only a short hash of it is kept, never the ID itself.
/// Accounts get stable keys: the first account seen on a plan keeps the plan's name ("plus"),
/// later ones on the same plan become "plus#2", "plus#3".
enum CodexAccounts {
    static let slotsKey = "codexAccountSlots"
    static let planlessKey = "codexPlanlessAccounts"

    static func tag(account: String?, user: String?) -> String? {
        let parts = [account, user].compactMap { $0 }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data(("ai-usage|" + parts.joined(separator: "|")).utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// A resolved key's plan and position: "plus" → ("plus", 1), "plus#2" → ("plus", 2).
    static func split(key: String) -> (plan: String, index: Int) {
        let parts = key.split(separator: "#", maxSplits: 1)
        guard parts.count == 2, let n = Int(parts[1]) else { return (key, 1) }
        return (String(parts[0]), n)
    }

    /// Prefer a session's account tag over a resolved slot, then a bare plan.
    /// A longer copy of a reply need not have the better account metadata.
    static func better(_ old: String, _ new: String) -> String {
        func rank(_ account: String) -> Int {
            let raw = split(raw: account)
            if raw.plan == "unknown" || raw.plan.isEmpty { return 0 }
            if raw.tag != nil { return 3 }
            return split(key: account).index > 1 ? 2 : 1
        }
        return rank(new) > rank(old) ? new : old
    }

    /// A scanned key's plan and session account: "plus|ab12cd" → ("plus", "ab12cd").
    private static func split(raw: String) -> (plan: String, tag: String?) {
        guard let bar = raw.firstIndex(of: "|") else { return (raw, nil) }
        return (String(raw[..<bar]), String(raw[raw.index(after: bar)...]))
    }

    /// Returns the sole Codex account, if there is just one (see the end).
    @discardableResult
    static func resolve(entries: inout [String: UsageEntry], limits: inout [String: LimitSnapshot],
                        quota: inout [QuotaSample.Key: QuotaSample]) -> String? {
        // A session can switch accounts or be resumed by another one, so an account belongs to
        // the plan it is seen with most; on other plans its records count as that plan's, except those from
        // before the account first showed up on its main plan: that is its own earlier plan (before an upgrade).
        var counts: [String: [String: Int]] = [:]
        var firstSeen: [String: Date] = [:]
        func note(_ raw: String, _ date: Date) {
            let (plan, tag) = split(raw: raw)
            guard let tag, plan != "unknown" else { return }
            counts[tag, default: [:]][plan, default: 0] += 1
            if date < firstSeen[raw] ?? .distantFuture { firstSeen[raw] = date }
        }
        for e in entries.values where e.provider == .codex { note(e.account, e.date) }
        for s in limits.values { note(s.plan, s.observedAt) }
        let seenHome = counts.compactMapValues { plans in
            plans.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }

        // The order of accounts on each plan is kept across launches, so names never swap.
        var slots = UserDefaults.standard.dictionary(forKey: slotsKey) as? [String: [String]] ?? [:]
        let saved = slots
        for plan in Set(seenHome.values) {
            let known = slots[plan] ?? []
            let fresh = seenHome.filter { $0.value == plan && !known.contains($0.key) }.map(\.key)
                .sorted { (firstSeen["\(plan)|\($0)"] ?? .distantFuture, $0) < (firstSeen["\(plan)|\($1)"] ?? .distantFuture, $1) }
            if !fresh.isEmpty { slots[plan] = known + fresh }
        }
        if slots != saved { UserDefaults.standard.set(slots, forKey: slotsKey) }
        // An account seen before keeps its plan when only its plan-less logs are left.
        var home = seenHome
        for (plan, tags) in slots where !plan.isEmpty && plan != "unknown" {
            for tag in tags where home[tag] == nil { home[tag] = plan }
        }
        // Session accounts never seen with a plan. Remembered, so their usage (saved without the account once
        // nothing places it) is never given to another account after their logs are gone.
        let tags = entries.values.filter { $0.provider == .codex }.compactMap { split(raw: $0.account).tag }
            + limits.keys.compactMap { split(raw: $0).tag }
        let savedStrangers = Set(UserDefaults.standard.stringArray(forKey: planlessKey) ?? [])
        let strangers = savedStrangers.union(tags).filter { home[$0] == nil }
        if strangers != savedStrangers { UserDefaults.standard.set(strangers.sorted(), forKey: planlessKey) }

        func key(_ raw: String, at date: Date? = nil) -> String? {
            let (plan, tag) = split(raw: raw)
            // A home plan of "unknown" would send the lookup round in circles.
            guard let tag, let main = home[tag], main != "unknown" else { return nil }
            // Codex sometimes logs limits without the plan: they are the account's own.
            if plan == "unknown" { return key("\(main)|\(tag)") }
            if main != plan {
                guard let date, let joined = firstSeen["\(main)|\(tag)"], date < joined else { return nil }
                return key("\(main)|\(tag)")
            }
            guard let index = slots[plan]?.firstIndex(of: tag) else { return nil }
            return index == 0 ? plan : "\(plan)#\(index + 1)"
        }
        func plan(_ raw: String) -> String { split(raw: raw).plan }

        for (k, e) in entries where e.provider == .codex && e.account.contains("|") {
            entries[k]?.account = key(e.account, at: e.date) ?? plan(e.account)
        }

        var resolved: [String: LimitSnapshot] = [:]
        func put(_ s: LimitSnapshot, as k: String) {
            if let old = resolved[k], old.observedAt >= s.observedAt { return }
            resolved[k] = LimitSnapshot(observedAt: s.observedAt, plan: k, primary: s.primary, secondary: s.secondary)
        }
        var loose: [LimitSnapshot] = []
        for s in limits.values {
            if let k = key(s.plan, at: s.observedAt) { put(s, as: k) } else { loose.append(s) }
        }
        // Each account has its own weekly window: a snapshot with no known account belongs to
        // the account whose weekly reset time it shares.
        for s in loose.sorted(by: { $0.observedAt < $1.observedAt }) {
            let p = plan(s.plan)
            let match = s.secondary?.resetsAt.flatMap { reset in
                resolved.values.first { r in
                    (p == "unknown" || split(key: r.plan).plan == p)
                        && abs((r.secondary?.resetsAt ?? .distantPast).timeIntervalSince(reset)) < 120
                }
            }
            put(s, as: match?.plan ?? p)
        }

        // Numbers Codex logged with neither a plan nor an account. With one account they are its own: limits
        // join its card here (see fold), usage and samples only where results are shown, so saved history keeps
        // them unassigned and they move back to a line of their own once a second account turns up. With
        // several they can't be told apart and get no card, since a whole account's worth of dials would mostly
        // show numbers nobody can place. An account seen only without a plan counts as one of several; when it is
        // the only one, the unplaced numbers keep their card.
        let accounts = Set(entries.values.filter { $0.provider == .codex }.map(\.account) + resolved.keys)
            .subtracting(["unknown", ""])
        let identities = accounts.count + strangers.count
        let sole = identities == 1 ? accounts.first : nil
        if let lost = resolved.removeValue(forKey: "unknown") {
            if let sole { fold(lost, into: sole, &resolved) } else if accounts.isEmpty && identities <= 1 { resolved["unknown"] = lost }
        }
        limits = resolved

        var relabelled: [QuotaSample.Key: QuotaSample] = [:]
        for sample in quota.values {
            let s = sample.plan.contains("|") ? sample.relabelled(key(sample.plan, at: sample.observedAt) ?? plan(sample.plan)) : sample
            QuotaSample.insert(s, into: &relabelled)
        }
        quota = relabelled
        return sole
    }

    /// Takes in a newer snapshot that carries no account, window by window. An account's week can restart
    /// early, but never moves to an earlier reset: a snapshot whose week ends before the account's is left out.
    private static func fold(_ lost: LimitSnapshot, into k: String, _ resolved: inout [String: LimitSnapshot]) {
        guard let mine = resolved[k] else {
            resolved[k] = LimitSnapshot(observedAt: lost.observedAt, plan: k, primary: lost.primary, secondary: lost.secondary)
            return
        }
        guard lost.observedAt > mine.observedAt else { return }
        if let theirs = lost.secondary?.resetsAt, let reset = mine.secondary?.resetsAt, theirs < reset.addingTimeInterval(-120) { return }
        func own(_ w: LimitWindow?) -> LimitWindow? {
            guard var w else { return nil }
            if w.observedAt == nil { w.observedAt = mine.observedAt }
            return w
        }
        resolved[k] = LimitSnapshot(observedAt: lost.observedAt, plan: k,
                                    primary: lost.primary ?? own(mine.primary), secondary: lost.secondary ?? own(mine.secondary))
    }
}

/// Claude Code accounts, told apart by the sign-in line each transcript records when its session signs in
/// (a `credential_org` attachment). Since Claude Code 2.1.341 that line names the account as well as the
/// organization; older ones name only the organization. Only short hashes of either are kept.
///
/// An account in an organization is one seat with its own limits: a personal plan, or one person's seat on
/// a team. So the same email on two plans counts as two accounts, and so do two people on one team.
/// A scanned tag is "<org>" or "<org>.<account>" (each a 12-digit hash). An organization-only tag belongs to
/// the organization's one account when only one has been seen there; with several it can't be told.
///
/// Scanned records carry "claude-code|<tag>", or "claude-code?|<tag>" when the account is only inferred
/// (lines written before the file's first sign-in line). `resolve` turns tags into "claude-code#1",
/// "claude-code#2"… in the order accounts were first seen. Plain "claude-code" marks records whose account
/// can't be told: those saved before accounts were told apart whose transcripts are gone, transcripts with no
/// sign-in line, and organization-only lines of an organization with several accounts. Nothing shows
/// per-account rows until a second account has been seen.
enum ClaudeAccounts {
    static let key = "claude-code"
    static let slotsKey = "claudeAccountSlots"
    static let heirsKey = "claudeOrganizationHeirs"
    static let heirsSinceKey = "claudeOrganizationHeirsSince"

    static func tag(organization: String?, account: String? = nil) -> String? {
        guard let org = hash("ai-usage|claude|", organization) else { return nil }
        return hash("ai-usage|claude-account|", account).map { org + "." + $0 } ?? org
    }

    private static func hash(_ salt: String, _ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return SHA256.hash(data: Data((salt + value).utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static func scanned(tag: String, inferred: Bool) -> String { key + (inferred ? "?|" : "|") + tag }

    static var hasSeveral: Bool {
        (UserDefaults.standard.stringArray(forKey: slotsKey) ?? []).count > 1
    }

    static func isClaude(_ account: String) -> Bool {
        account == key || account.hasPrefix(key + "#") || account.hasPrefix(key + "|") || account.hasPrefix(key + "?|")
    }

    /// How sure a record's account is: 2 seen with a sign-in line, 1 inferred, 0 none or already resolved.
    static func certainty(_ account: String) -> Int {
        guard account.contains("|") else { return 0 }
        return account.hasPrefix(key + "?|") ? 1 : 2
    }

    /// Which account to keep when the same response turns up in several transcripts (resumed or forked sessions):
    /// the surer one, completed with the account from the other copy when that copy names one in the same organization.
    static func better(_ old: String, _ new: String) -> String {
        let (winner, loser) = certainty(new) > certainty(old) ? (new, old) : (old, new)
        guard let w = tagOf(winner), let l = tagOf(loser), !w.contains("."), l.hasPrefix(w + "."),
              let bar = winner.firstIndex(of: "|") else { return winner }
        return String(winner[...bar]) + l
    }

    static func tagOf(_ account: String) -> String? {
        account.firstIndex(of: "|").map { String(account[account.index(after: $0)...]) }
    }

    /// Turns scanned tags into stable keys, and answers the key for any scanned tag (nil: can't be told).
    @discardableResult
    static func resolve(entries: inout [String: UsageEntry], extraTags: [String] = []) -> (String) -> String? {
        var firstSeen: [String: Date] = [:]
        for e in entries.values where e.provider == .claude {
            guard let tag = tagOf(e.account) else { continue }
            if e.date < firstSeen[tag] ?? .distantFuture { firstSeen[tag] = e.date }
        }
        for tag in extraTags where firstSeen[tag] == nil { firstSeen[tag] = .distantFuture }

        var accountsIn: [String: Set<String>] = [:]
        for tag in firstSeen.keys where tag.contains(".") {
            accountsIn[String(tag.prefix { $0 != "." }), default: []].insert(tag)
        }
        let saved = UserDefaults.standard.stringArray(forKey: slotsKey) ?? []
        // Accounts named before stay known after their transcripts are gone (cleaned up, or Claude Code downgraded).
        for slot in saved where slot.contains(".") {
            accountsIn[String(slot.prefix { $0 != "." }), default: []].insert(slot)
        }
        // Records that name only the organization come from Claude Code versions that didn't name accounts. Those
        // from before an organization's first named account (its heir, while it was the only one) stay with it
        // once a second account in that organization shows up: no other account was in use with a name yet.
        // Later ones (an older Claude Code on another account) can't be told apart, and limits never go by them.
        let savedHeirs = UserDefaults.standard.dictionary(forKey: heirsKey) as? [String: String] ?? [:]
        let savedSince = UserDefaults.standard.dictionary(forKey: heirsSinceKey) as? [String: Double] ?? [:]
        var heirs = savedHeirs, since = savedSince
        for (org, accounts) in accountsIn where heirs[org] == nil && accounts.count == 1 {
            guard let heir = accounts.first else { continue }
            // Its first record: in the transcripts still there, or earlier in the saved history (under its key).
            var first = firstSeen[heir] ?? .distantFuture
            if let index = saved.firstIndex(of: heir) {
                let saved = "\(key)#\(index + 1)"
                for e in entries.values where e.provider == .claude && e.account == saved && e.date < first { first = e.date }
            }
            guard first < .distantFuture else { continue }
            heirs[org] = heir
            since[org] = first.timeIntervalSinceReferenceDate
        }
        if heirs != savedHeirs { UserDefaults.standard.set(heirs, forKey: heirsKey) }
        if since != savedSince { UserDefaults.standard.set(since, forKey: heirsSinceKey) }
        func canonical(_ tag: String, at date: Date? = nil) -> String? {
            if tag.contains(".") { return tag }
            let accounts = accountsIn[tag] ?? []
            if accounts.count <= 1 { return accounts.first ?? tag }
            guard let date, let heir = heirs[tag], accounts.contains(heir), let from = since[tag],
                  date.timeIntervalSinceReferenceDate < from else { return nil }
            return heir
        }

        // Slots keep their order across launches, so names never swap. An organization's slot passes to its
        // account once that is known (Claude Code started naming accounts), keeping the name the user gave it.
        var slots = saved.map { slot -> String in
            guard !slot.contains("."), let account = canonical(slot), account != slot, !saved.contains(account) else { return slot }
            return account
        }
        var earliest: [String: Date] = [:]
        for (tag, date) in firstSeen {
            guard let c = canonical(tag) else { continue }
            earliest[c] = min(earliest[c] ?? .distantFuture, date)
        }
        slots += earliest.keys.filter { !slots.contains($0) }.sorted { (earliest[$0]!, $0) < (earliest[$1]!, $1) }
        if slots != saved { UserDefaults.standard.set(slots, forKey: slotsKey) }

        func slotKey(_ c: String?) -> String? {
            guard let c, let index = slots.firstIndex(of: c) else { return nil }
            return "\(key)#\(index + 1)"
        }
        let lookup = { (tag: String) -> String? in slotKey(canonical(tag)) }
        for (k, e) in entries where e.provider == .claude {
            guard let tag = tagOf(e.account) else { continue }
            entries[k]?.account = slotKey(canonical(tag, at: e.date)) ?? key
        }
        return lookup
    }

    /// "claude-code#1" before "claude-code#2" before "claude-code#10"; unknown records last.
    static func order(_ a: String, _ b: String) -> Bool {
        func rank(_ k: String) -> Int { k == key ? Int.max : CodexAccounts.split(key: k).index }
        return rank(a) < rank(b)
    }

    /// An account with a known plan goes by it ("Team"; "Team 2" when another account has the same plan),
    /// else by its number.
    static func defaultName(_ account: String, language: AppLanguage = .current) -> String {
        if account == key { return language.text("Unknown account") }
        let index = CodexAccounts.split(key: account).index
        let known = plans
        if let plan = known[account], let name = planName(plan) {
            let shared = known.contains { $0.key != account && $0.key != key && $0.value == plan }
            return shared ? "\(name) \(index)" : name
        }
        return language.format("Account %ld", index)
    }

    /// The plan kind each account last reported through the mod, kept so names stay put between scans.
    static let plansKey = "claudeAccountPlans"
    static var plans: [String: String] { UserDefaults.standard.dictionary(forKey: plansKey) as? [String: String] ?? [:] }

    static func remember(plans found: [String: String]) {
        let saved = plans
        let merged = saved.merging(found) { $1 }
        if merged != saved { UserDefaults.standard.set(merged, forKey: plansKey) }
    }

    /// The mod's plan kinds as shown; nil for anything else.
    static func planName(_ plan: String?) -> String? {
        switch plan {
        case "pro": "Pro"
        case "max": "Max"
        case "max_5x": "Max 5x"
        case "max_20x": "Max 20x"
        case "team": "Team"
        case "enterprise": "Enterprise"
        default: nil
        }
    }

    /// What an account's limits go by in the menu bar, the widget and the quota history. The first account
    /// keeps "claude", so choices and history from before accounts were told apart carry over.
    static func limitID(_ account: String) -> String {
        account == key + "#1" ? "claude" : account
    }

    static func isClaudeLimit(_ id: String) -> Bool { id == "claude" || isClaude(id) }
}

/// Where Claude Code transcripts are read from: ~/.claude/projects, plus the Claude folders the user added
/// (another `CLAUDE_CONFIG_DIR`). Added folders are remembered as read-only security-scoped bookmarks.
enum ClaudeFolders {
    static let key = "extraClaudeFolders"
    static let defaultRoot = realHome.appendingPathComponent(".claude")
    private static let bookmarks = FolderBookmarks(key: key)

    static var extra: [URL] { bookmarks.available }
    /// Every added folder, including those that can't be opened now, so they can be removed.
    static var listed: [FolderBookmarks.Folder] { bookmarks.all }

    /// The transcript folders to scan. A picked folder can be a Claude folder (holding `projects`) or a projects folder.
    static var projectFolders: [URL] {
        [defaultRoot.appendingPathComponent("projects")] + extra.flatMap { projectFolders($0) ?? [] }
    }

    /// Whether a folder holds Claude Code's project folders (named like "-Users-me-code", or "C--Users-me-code"
    /// from Windows) with transcripts in them.
    private static func holdsProjects(_ url: URL) -> Bool {
        FolderCheck.subfolders(of: url).contains {
            $0.lastPathComponent.range(of: "^([A-Za-z]-)?-", options: .regularExpression) != nil
                && FolderCheck.holdsLogs($0, depth: 1, name: { _ in true })
        }
    }

    /// A Claude folder's "projects", when the folder also holds Claude Code's own files or the projects hold transcripts.
    private static func projects(_ root: URL) -> URL? {
        guard let projects = FolderCheck.subfolders(of: root).first(where: { $0.lastPathComponent == "projects" }) else { return nil }
        return FolderCheck.holdsFile(root, ["settings.json", ".claude.json", "settings.local.json"]) || holdsProjects(projects) ? projects : nil
    }

    /// What is read of an added folder (see FolderCheck): a Claude folder's projects, those of the Claude folders
    /// right inside it, or the folder itself when it is a projects folder. Nil when nothing is read.
    static func projectFolders(_ url: URL, fresh: Bool = false) -> [URL]? {
        FolderCheck.memo("claude", url, fresh: fresh) {
            if FolderCheck.tooBroad(url) && !(FolderCheck.isDisk(url) && projects(url) != nil) { return nil }
            if let own = projects(url) { return [own] }
            let inside = FolderCheck.subfolders(of: url).compactMap(projects)
            if !inside.isEmpty { return inside }
            return holdsProjects(url) ? [url] : nil
        }
    }

    static func isRead(_ url: URL) -> Bool { projectFolders(url) != nil }

    /// The Claude folder a transcript path lies in ("…/.claude-work" for "…/.claude-work/projects/x/y.jsonl").
    static func root(ofTranscript path: String) -> String? {
        guard let range = path.range(of: "/projects/", options: .backwards) else { return nil }
        return String(path[..<range.lowerBound])
    }

    static func add(_ url: URL) throws {
        let standard = url.standardizedFileURL
        guard standard != defaultRoot.standardizedFileURL,
              standard != defaultRoot.appendingPathComponent("projects").standardizedFileURL else { return }
        guard projectFolders(url, fresh: true) != nil else { throw FolderCheck.tooBroad(url) ? FolderCheck.Refusal.tooBroad : FolderCheck.Refusal.notClaude }
        try bookmarks.add(url)
    }

    static func remove(_ folder: FolderBookmarks.Folder) { bookmarks.remove(folder) }

    /// Asks the user for a Claude folder, starting at `suggested`. Returns true when one was added.
    @MainActor static func choose(suggested: String? = nil) throws -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let suggested { panel.directoryURL = URL(fileURLWithPath: suggested, isDirectory: true) }
        panel.message = AppLanguage.current.text("Choose a Claude folder (the one that contains “projects”).")
        panel.prompt = AppLanguage.current.text("Add")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try add(url)
        return true
    }
}

/// A folder that is read as a whole (not a Codex home or Claude folder, of which only the log folders are read)
/// is read to the bottom, so one holding much more than logs (the home folder, Documents, a code folder) would
/// open far more to the app than it needs, and cost a long scan each time. It is read only when it holds logs
/// and is not one of the wide folders below; others are refused when added, and not read if added earlier.
enum FolderCheck {
    enum Refusal: LocalizedError {
        case tooBroad, notCodex, notClaude
        var errorDescription: String? {
            switch self {
            case .tooBroad: AppLanguage.current.text("This folder holds much more than logs. Pick the Codex or Claude folder inside it.")
            case .notCodex: AppLanguage.current.text("No Codex session logs were found in this folder. Pick the one that contains “sessions”.")
            case .notClaude: AppLanguage.current.text("No Claude Code transcripts were found in this folder. Pick the one that contains “projects”.")
            }
        }
    }

    private static func resolved(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    /// The disk's top, or the home folder or anything above it: never read, even as a Codex home or Claude folder.
    static func isTop(_ url: URL) -> Bool {
        let path = resolved(url), home = resolved(realHome)
        return path == "/" || path == home || home.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }

    /// A disk's top (/Volumes/<disk>). It is refused, unless it is itself a Codex home or Claude folder, of which
    /// only the log folders are read.
    static func isDisk(_ url: URL) -> Bool { url.standardizedFileURL.deletingLastPathComponent().path == "/Volumes" }

    /// Folders too wide to add: those of isTop, a disk's top, the home folder's own document folders, and the
    /// cloud drives' tops (with Google Drive's "My Drive").
    static func tooBroad(_ url: URL) -> Bool {
        if isTop(url) || isDisk(url) { return true }
        let path = resolved(url).lowercased(), home = resolved(realHome).lowercased()
        // The disk's own first level (/Volumes, /System, /opt…), and the system's view of the data volume.
        if path.split(separator: "/").count <= 1 || path.hasPrefix("/system/") { return true }
        let wide = [".gemini", ".local", ".local/share", "applications", "desktop", "documents", "downloads", "library", "movies", "music", "pictures", "public",
                    "library/mobile documents", "library/mobile documents/com~apple~clouddocs", "library/cloudstorage"]
        let cloud = home + "/library/cloudstorage/"
        let inCloud = path.hasPrefix(cloud) ? path.dropFirst(cloud.count).split(separator: "/") : []
        // Google Drive's own level ("My Drive", named in the Mac's language) is the drive too.
        let cloudTop = inCloud.count == 1 || inCloud.count == 2 && inCloud[0].hasPrefix("googledrive-")
        return wide.contains { path == home + "/" + $0 } || cloudTop
    }

    static func holdsFile(_ url: URL, _ names: [String]) -> Bool {
        names.contains { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    nonisolated(unsafe) private static var memos: [String: (at: Date, folders: [URL]?)] = [:]

    /// What a folder's check found, reused for a minute: Settings asks on each redraw, and each scan asks again.
    /// `fresh` checks again (when the folder is added: it may have just got its first log).
    static func memo(_ kind: String, _ url: URL, fresh: Bool = false, _ check: () -> [URL]?) -> [URL]? {
        let key = kind + "|" + url.standardizedFileURL.path
        if !fresh, let hit = lock.withLock({ memos[key] }), Date().timeIntervalSince(hit.at) < 60 { return hit.folders }
        let folders = check()
        lock.withLock { memos[key] = (Date(), folders) }
        return folders
    }

    /// The folders right inside one (hidden ones too: Codex homes are often named ".codex-work").
    static func subfolders(of url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var found: Set<String> = []


    /// Whether a supported log that `name` accepts lies within `depth` folders. Looks at no more than a few
    /// thousand items; a folder found to hold logs is remembered while the app runs.
    static func holdsLogs(_ url: URL, depth: Int, includeCodexZstd: Bool = false, name: (String) -> Bool) -> Bool {
        let key = "\(depth)|\(includeCodexZstd)|" + url.standardizedFileURL.path
        if lock.withLock({ found.contains(key) }) { return true }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { return false }
        var seen = 0
        for case let item as URL in e {
            seen += 1
            if seen > 5_000 { break }
            if e.level > depth { e.skipDescendants(); continue }
            if item.pathExtension == "jsonl" || (includeCodexZstd && item.lastPathComponent.hasSuffix(".jsonl.zst")),
               name(item.lastPathComponent) {
                lock.withLock { _ = found.insert(key) }
                return true
            }
        }
        return false
    }
}

/// Folders the user picked, kept as read-only security-scoped bookmarks. A bookmark macOS reports as stale
/// (the folder was moved or renamed) is saved again; one that can't be opened at all stays listed by its
/// last known path, so it can be removed.
final class FolderBookmarks {
    struct Folder: Hashable {
        let bookmark: Data
        let url: URL
        let available: Bool
    }

    private let key: String
    private let lock = NSLock()
    private var opened: [Data: URL] = [:]

    init(key: String) { self.key = key }

    private var saved: [Data] { UserDefaults.standard.array(forKey: key) as? [Data] ?? [] }

    var available: [URL] { all.filter(\.available).map(\.url) }

    var all: [Folder] {
        lock.lock(); defer { lock.unlock() }
        var bookmarks = saved
        var renewed = false
        let folders = bookmarks.indices.map { i -> Folder in
            let data = bookmarks[i]
            if let url = opened[data] { return Folder(bookmark: data, url: url, available: true) }
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               url.startAccessingSecurityScopedResource() {
                var current = data
                if stale, let fresh = try? Self.bookmark(url) {
                    bookmarks[i] = fresh
                    current = fresh
                    renewed = true
                }
                opened[current] = url
                return Folder(bookmark: current, url: url, available: true)
            }
            let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?.path ?? "?"
            return Folder(bookmark: data, url: URL(fileURLWithPath: path), available: false)
        }
        if renewed { UserDefaults.standard.set(bookmarks, forKey: key) }
        return folders
    }

    func add(_ url: URL) throws {
        let data = try Self.bookmark(url)
        let standard = url.standardizedFileURL
        guard !all.contains(where: { $0.url.standardizedFileURL == standard }) else { return }
        lock.lock(); defer { lock.unlock() }
        UserDefaults.standard.set(saved + [data], forKey: key)
    }

    func remove(_ folder: Folder) {
        lock.lock(); defer { lock.unlock() }
        if let url = opened.removeValue(forKey: folder.bookmark) { url.stopAccessingSecurityScopedResource() }
        UserDefaults.standard.set(saved.filter { $0 != folder.bookmark }, forKey: key)
    }

    private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                             includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
