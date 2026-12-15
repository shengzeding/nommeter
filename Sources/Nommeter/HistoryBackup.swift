import CryptoKit
import Foundation

/// An explicitly saved file, independent of the rotating copies managed by HistoryFile.
/// The digest covers the exact JSON bytes. This detects damage, not the identity of the sender.
struct HistoryBackup: Codable {
    let created: Date
    let entries: [String: UsageEntry]
    let samples: [QuotaSample]
    let slots: Slots

    struct Slots: Codable, Equatable {
        var codex: [String: [String]]
        var claude: [String]

        static func current(_ defaults: UserDefaults) -> Self {
            Self(codex: defaults.dictionary(forKey: CodexAccounts.slotsKey) as? [String: [String]] ?? [:],
                 claude: defaults.stringArray(forKey: ClaudeAccounts.slotsKey) ?? [])
        }

        /// Account keys like plus#2 are positional. Never silently assign them to another user.
        func adding(_ other: Self) throws -> Self {
            func combine(_ local: [String], _ incoming: [String], claude: Bool = false) throws -> [String] {
                var result = local
                for (i, tag) in incoming.enumerated() {
                    if i >= result.count { result.append(tag); continue }
                    if result[i] == tag { continue }
                    // Older Claude transcripts only identified the organization.
                    if claude && result[i].hasPrefix(tag + ".") { continue }
                    if claude && tag.hasPrefix(result[i] + ".") { result[i] = tag; continue }
                    throw Failure.accounts
                }
                guard Set(result).count == result.count else { throw Failure.accounts }
                return result
            }
            var result = self
            for (plan, tags) in other.codex {
                result.codex[plan] = try combine(codex[plan] ?? [], tags)
            }
            result.claude = try combine(claude, other.claude, claude: true)
            return result
        }
    }

    enum Failure: LocalizedError {
        case invalid, tooLarge, accounts, overlap, partial, empty, changed, rollback
        var errorDescription: String? {
            let lang = AppLanguage.current
            switch self {
            case .changed: return lang.text("History changed. Review the counts and try again.")
            case .rollback: return lang.text("Could not restore quota history on disk. A safety copy is available in Data.")
            case .invalid: return lang.text("This backup is damaged or uses an unsupported format.")
            case .tooLarge: return lang.text("The history backup exceeds the 512 MB limit.")
            case .accounts: return lang.text("Account ordering differs on this Mac. Nothing was imported.")
            case .overlap: return lang.text("Some daily totals overlap existing replies. Import stopped to avoid double counting.")
            case .partial: return lang.text("Only quota history was added. Check disk space and retry the restore.")
            case .empty: return lang.text("There is no saved history to back up yet.")
            }
        }
    }

    private static let header = Data("Nommeter history 1\n".utf8)
    private static let maxBytes = 512 * 1024 * 1024

    func save(to url: URL) throws {
        guard !entries.isEmpty || !samples.isEmpty else { throw Failure.empty }
        try validate()
        let body = try JSONEncoder().encode(self)
        guard body.count + Self.header.count + SHA256.Digest.byteCount <= Self.maxBytes else { throw Failure.tooLarge }
        var file = Self.header
        file.append(contentsOf: SHA256.hash(data: body))
        file.append(body)
        try file.write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> Self {
        // URL resource values can still describe the file replaced by a subsequent atomic save.
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard info[.type] as? FileAttributeType == .typeRegular, let size = info[.size] as? Int else { throw Failure.invalid }
        guard size <= maxBytes else { throw Failure.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let file = try handle.read(upToCount: size + 1),
              file.count == size, file.starts(with: header) else { throw Failure.invalid }
        let payload = file.dropFirst(header.count)
        let json = payload.dropFirst(SHA256.Digest.byteCount)
        guard SHA256.hash(data: json).elementsEqual(payload.prefix(SHA256.Digest.byteCount)),
              let backup = try? JSONDecoder().decode(Self.self, from: json) else { throw Failure.invalid }
        try backup.validate()
        return backup
    }

    private func validate() throws {
        let tomorrow = Date().addingTimeInterval(86_400)
        func validDate(_ d: Date) -> Bool { d.timeIntervalSince1970 >= 0 && d <= tomorrow }
        func label(_ s: String) -> Bool {
            !s.isEmpty && s.utf8.count <= 128 && !s.contains("|") && s.rangeOfCharacter(from: .controlCharacters) == nil
        }
        func hash(_ tag: String) -> Bool { tag.utf8.count == 12 && tag.allSatisfy(\.isHexDigit) }
        func plan(_ p: String) -> Bool { label(p) && p != "unknown" && p.utf8.count <= 64 && !p.contains("|") && !p.contains("#") }
        guard validDate(created), slots.codex.keys.allSatisfy(plan), slots.codex.values.allSatisfy({ $0.allSatisfy(hash) }),
              slots.claude.allSatisfy({ tag in
                  let parts = tag.components(separatedBy: ".")
                  return parts.count <= 2 && parts.allSatisfy(hash)
              }) else { throw Failure.invalid }
        var total = 0
        for (key, e) in entries {
            guard !key.isEmpty, key.utf8.count <= 512, (e.account.isEmpty || label(e.account)), validDate(e.date), !e.model.isEmpty,
                  [e.input, e.cacheRead, e.cacheWrite5m, e.cacheWrite1h, e.cacheWriteUnspecified ?? 0, e.output].allSatisfy({ (0...(1 << 40)).contains($0) }),
                  e.credits.map({ WorkBuddyScanState.validCredits($0) != nil && e.provider == .workBuddy }) ?? true,
                  e.isDailyTotal == Ledger.isDailyTotal(key),
                  (1...10_000_000).contains(e.replyCount) else { throw Failure.invalid }
            if e.isDailyTotal {
                // A Copilot shutdown can represent several requests under one source key,
                // including in daily totals written by older releases.
                guard e.replies != nil, let folded = e.folded, folded.utf8.count <= 12 * e.replyCount,
                      let data = Data(base64Encoded: folded), !data.isEmpty, data.count % 8 == 0,
                      data.count <= 8 * e.replyCount,
                      e.provider == .copilot || data.count == 8 * e.replyCount else { throw Failure.invalid }
            } else if e.replies != nil && !(e.provider == .copilot && key.hasPrefix("copilot:sd:")) {
                throw Failure.invalid
            }
            total += e.totalTokens
            guard total <= Int.max / 4 else { throw Failure.invalid }
        }
        for sample in samples {
            guard label(sample.plan), validDate(sample.observedAt),
                  (0...100).contains(sample.used),
                  sample.resetsAt > sample.observedAt,
                  sample.resetsAt.timeIntervalSince(sample.observedAt) <= 18000 else { throw Failure.invalid }
        }
    }

    struct Preview: Identifiable {
        let id = UUID()
        let backup: HistoryBackup
        let first: Date?
        let last: Date?
        let replies: Int
        let samples: Int
        let expired: Int
    }

    struct Merge {
        var entries: [String: UsageEntry]
        var samples: [QuotaSample.Key: QuotaSample]
        let slots: Slots
        let preview: Preview
    }

    /// Add only missing records. Recalculate on the scan queue when the user confirms,
    /// since another scan may have finished while the preview was open.
    func merging(into current: [String: UsageEntry], quota: [QuotaSample.Key: QuotaSample],
                 localSlots: Slots, now: Date = Date(), retention: Ledger.Retention = .current) throws -> Merge {
        let combinedSlots = try localSlots.adding(slots)
        let keep = retention.start(now: now)
        var merged = current
        var limits = quota
        var expired = 0, replies = 0
        var first: Date?, last: Date?
        func include(_ date: Date) {
            first = min(first ?? date, date)
            last = max(last ?? date, date)
        }
        var counted = Ledger.foldedKeys(current)
        // A daily total might also exist locally as individual replies. Only whole,
        // disjoint totals are safe to add because individual token counts are gone.
        if entries.values.contains(where: \.isDailyTotal) {
            for key in current.keys where !Ledger.isDailyTotal(key) { counted.insert(Ledger.foldHash(key)) }
            for (key, entry) in entries where entry.isDailyTotal {
                include(entry.date)
                if entry.date < keep { expired += entry.replyCount; continue }
                let hashes = Ledger.hashes(entry.folded)
                let ids = Set(hashes)
                guard !ids.isEmpty, ids.count == hashes.count else { throw Failure.invalid }
                if ids.isSubset(of: counted) { continue }
                guard ids.isDisjoint(with: counted), merged[key] == nil else { throw Failure.overlap }
                merged[key] = entry
                counted.formUnion(ids)
                replies += entry.replyCount
            }
        }
        for (key, entry) in entries where !entry.isDailyTotal {
            include(entry.date)
            guard merged[key] == nil, !counted.contains(Ledger.foldHash(key)) else { continue }
            if entry.date < keep { expired += entry.replyCount; continue }
            merged[key] = entry
            replies += entry.replyCount
        }
        let cutoff = QuotaHistory.cutoff(now)
        for sample in samples {
            include(sample.observedAt)
            if sample.observedAt < cutoff { expired += 1; continue }
            if limits[sample.key] == nil { limits[sample.key] = sample }
        }
        let preview = Preview(backup: self, first: first, last: last, replies: replies,
                              samples: limits.count - quota.count, expired: expired)
        return Merge(entries: merged, samples: limits, slots: combinedSlots, preview: preview)
    }
}
