import Foundation
import SQLite3

/// OpenCode 2.x keeps sessions and per-response token counts in its own SQLite database
/// (`~/.local/share/opencode/opencode.db`). Only numeric fields are read: the model the response used,
/// its token counts and when it finished. Message text, tool output and sign-ins are never decoded.
///
/// The database is opened read-only while OpenCode runs. Its WAL contains the newest replies, and a
/// read-only connection sees them as long as the shared-memory file is readable. Nothing is written here.
final class OpenCodeScanner {
    static let account = "opencode"
    static let databaseURL = realHome.appendingPathComponent(".local/share/opencode/opencode.db")

    /// Explicit aliases where OpenCode routes or names a verified first-party model differently.
    /// Free routes without a verified first-party counterpart are intentionally left out so they stay unpriced.
    static let modelAliases = [
        "deepseek-v4.1-flash-free": "deepseek-v4.1-flash",
        "glm-5.3-flash-free": "glm-5.3-flash",
        "hy3-free": "hy3",
        "hy4-flash-free": "hy4-flash",
        "minimax-m3.1-flash-free": "minimax-m3.1-flash",
        "qwen4-max-free": "qwen4-max",
        "mimo-v2.6-flash-free": "mimo-v2.6-flash",
        "muse-ember-1.1-free": "muse-ember-1.1",
        "subq-savant-1.4-free": "subq-savant-1.4",
        "gemini-3.1-pro": "gemini-3.1-pro-preview",
        "gemini-3.1-pro-preview-customtools": "gemini-3.1-pro-preview",
    ]

    /// OpenCode Zen lists these under a codename until the maker reveals the model. Their tokens are real
    /// usage, but the model behind the codename is not public: they are kept under the codename, left out of
    /// model breakdowns unless the account page opts in, and never priced. Revealed models (Beam, Flint,
    /// Inkling, Muse Ember, MiniMax M3.1 Flash, GLM-5.3 Flash) appear under their public names and are not in
    /// this list. Keep it in sync with `scripts/check-prices.py`.
    static let stealthModels: Set<String> = [
        "big-pickle",
        "tidepool-alpha", "tidepool-alpha-free",
        "seaglass-alpha", "seaglass-alpha-free",
        "iceman", "iceman-free", "iceman-contributor-free",
        "tinsel-alpha", "tinsel-alpha-free",
        "cat-jam", "cat-jam-free",
        "space-bunny", "space-bunny-free",
        "ll-alpha", "ll-alpha-free",
        "ox-alpha", "ox-alpha-free", "x-preview-f", "x-preview-f-free",
        "crouton-alpha", "crouton-alpha-free",
        "fledge-alpha", "fledge-alpha-free",
        "pulse-alpha", "pulse-alpha-free",
        "exo", "exo-free",
        "union-alpha", "omen-alpha",
    ]

    private static let vendorPrefixes = [
        "anthropic/", "openai/", "google/", "deepseek/", "deepseek-ai/",
        "x-ai/", "xai/", "qwen/", "alibaba/", "moonshotai/", "z-ai/", "zai-org/",
        "minimax/", "tencent/",
    ]
    private static let bedrockRegions = ["global.", "us.", "eu.", "apac.", "au.", "ca.", "jp.", "in."]
    private static let bedrockVendors = [
        "anthropic.", "openai.", "moonshotai.", "xai.", "zai.", "qwen.", "deepseek.", "minimax.",
    ]

    /// Re-read this much before the newest reply seen, so a response that was streaming last time and has
    /// since finished is counted, and a clock step doesn't skip replies.
    static let overlap: Int64 = 2 * 60 * 60 * 1000

    private let databaseURL: URL
    private let fixedPrices: [String: Price]?
    private var entries: [String: UsageEntry] = [:]
    /// Newest `time_created` read, in milliseconds. Nil until the first successful read.
    private var lastTime: Int64?
    private var lastPrices: [String: Price]?
    private var lastRead: Stamp?
    private var lastDatabase: FileStamp?

    // WAL commits need not touch the main file. Use nanosecond timestamps, including
    // metadata changes, and distinguish a missing sidecar from a failed lookup.
    private struct FileStamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified, changed: Int
        let modifiedNanos, changedNanos: Int

        init?(_ path: String) throws {
            var info = stat()
            guard lstat(path, &info) == 0 else {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadUnknown)
            }
            guard info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
            changed = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }
    }

    private struct Stamp: Equatable {
        let database: FileStamp
        let wal, journal: FileStamp?
    }

    private func stamp() -> Stamp? {
        let path = databaseURL.path
        guard let database = try? FileStamp(path) else { return nil }
        return try? Stamp(database: database, wal: FileStamp(path + "-wal"), journal: FileStamp(path + "-journal"))
    }

    func isCurrent(prices: [String: Price]) -> Bool {
        guard let lastRead, lastPrices == prices else { return false }
        return lastRead == stamp()
    }

    init(databaseURL: URL = OpenCodeScanner.databaseURL, prices: [String: Price]? = nil) {
        self.databaseURL = databaseURL
        self.fixedPrices = prices
    }

    /// Every response read so far, including replies that have since left the database. The ledger keeps
    /// history, so a cleared database doesn't make past costs disappear.
    func scan(prices supplied: [String: Price]? = nil) -> [String: UsageEntry] {
        let prices = fixedPrices ?? supplied ?? Pricing.load()
        let before = stamp()
        if let before, lastRead == before, lastPrices == prices { return entries }
        lastRead = nil
        guard FileManager.default.isReadableFile(atPath: databaseURL.path) else { return entries }
        var db: OpaquePointer?
        // SQLite also checks ancestors. Resolve macOS aliases such as /var, never the leaf.
        guard let parent = realpath(databaseURL.deletingLastPathComponent().path, nil) else { return entries }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + databaseURL.lastPathComponent
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let db else {
            sqlite3_close(db)
            return entries
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 1_500)

        if lastPrices != prices || lastDatabase?.inode != before?.database.inode
            || lastDatabase?.device != before?.database.device
            || (before?.database.size ?? 0) < (lastDatabase?.size ?? 0) {
            lastTime = nil
        }

        let cutoff = max(0, (lastTime ?? 0) - (lastTime == nil ? 0 : Self.overlap))
        let sql = """
            SELECT m.id, m.time_created,
                   json_extract(m.data, '$.model.id'),
                   json_extract(m.data, '$.tokens.input'),
                   json_extract(m.data, '$.tokens.output'),
                   json_extract(m.data, '$.tokens.reasoning'),
                   json_extract(m.data, '$.tokens.cache.read'),
                   json_extract(m.data, '$.tokens.cache.write')
            FROM session_message AS m
            JOIN session_v2 AS s ON s.id = m.session_id
            WHERE m.type = 'assistant'
              AND json_valid(m.data)
              AND json_extract(m.data, '$.time.completed') IS NOT NULL
              AND (s.fork_session_id IS NULL OR m.time_created >= s.time_created)
              AND m.time_created >= ?
            ORDER BY m.time_created
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return entries }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, cutoff)

        var newest = lastTime
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { return entries }
            let ms = sqlite3_column_int64(statement, 1)
            guard let id = Self.identifier(sqlite3_column_text(statement, 0)),
                  let date = validLogDate(Date(timeIntervalSince1970: Double(ms) / 1_000)),
                  ms >= 0 else { continue }
            let normalized = Self.normalizeModel(sqlite3_column_text(statement, 2).map { String(cString: $0) }, prices: prices)
            let input = Self.count(statement, 3)
            let output = Self.count(statement, 4)
            let reasoning = Self.count(statement, 5)
            let cacheRead = Self.count(statement, 6)
            let cacheWrite = Self.count(statement, 7)
            let total = input + cacheRead + cacheWrite + output + reasoning
            guard total > 0 else { continue }
            // Only a stored reply moves the watermark, so a malformed row can't make later replies unreadable.
            newest = max(newest ?? ms, ms)

            let key = "opencode:\(id)"
            // OpenCode uses the standard 5-minute prompt-cache TTL and does not split 5m vs 1h writes;
            // like Claude transcripts without a cache_creation breakdown, count cache writes at the 5m tier.
            let entry = UsageEntry(date: date, provider: .opencode, account: Self.account, model: normalized.model,
                                   input: input, cacheRead: cacheRead, cacheWrite5m: cacheWrite, cacheWrite1h: 0,
                                   output: output + reasoning, fast: normalized.fast)
            // A streaming reply grows in place: keep the larger count, or refreshed model metadata at the same count.
            if let old = entries[key] {
                if entry == old { continue }
                if entry.totalTokens > old.totalTokens
                    || (entry.totalTokens == old.totalTokens && (old.model == "unknown" || entry.model != "unknown")) {
                    entries[key] = entry
                }
            } else {
                entries[key] = entry
            }
        }
        // Never cache a busy, interrupted or concurrently modified snapshot.
        if let before, before == stamp() {
            lastTime = newest
            lastRead = before
            lastDatabase = before.database
            lastPrices = prices
        }
        return entries
    }

    /// Canonicalizes provider-specific OpenCode model IDs (case, Copilot/OpenRouter dotted Claude IDs,
    /// OpenRouter/Vertex/Bedrock wrappers, and verified `-fast` variants) only when the target resolves in `prices`.
    /// Unrecognized models keep their cleaned raw ID so they stay unpriced rather than borrowing a neighbor's rate.
    static func normalizeModel(_ raw: String?, prices: [String: Price]) -> (model: String, fast: Bool) {
        let cleaned = ModelName.clean(raw)
        guard cleaned != "unknown" else { return ("unknown", false) }
        if let stealth = stealthName(cleaned) { return (stealth, false) }
        if Pricing.priceKey(for: cleaned, in: prices) != nil { return (cleaned, false) }

        var candidate = cleaned.lowercased()
        if Pricing.priceKey(for: candidate, in: prices) != nil { return (candidate, false) }

        if candidate.hasSuffix("@default-fast") {
            candidate = String(candidate.dropLast("@default-fast".count)) + "-fast"
        } else {
            for tag in [":free", ":tee", "@default"] where candidate.hasSuffix(tag) {
                candidate.removeLast(tag.count)
                break
            }
        }

        if let prefix = vendorPrefixes.first(where: { candidate.hasPrefix($0) }) {
            candidate.removeFirst(prefix.count)
        } else {
            var bedrock = candidate
            if let region = bedrockRegions.first(where: { bedrock.hasPrefix($0) }) {
                bedrock.removeFirst(region.count)
            }
            if let vendor = bedrockVendors.first(where: { bedrock.hasPrefix($0) }) {
                bedrock.removeFirst(vendor.count)
                candidate = stripBedrockVersion(bedrock)
            }
        }

        if candidate.hasSuffix("-maas") {
            candidate.removeLast("-maas".count)
        }

        if candidate.hasSuffix("-fast") {
            let rawStem = String(candidate.dropLast("-fast".count))
            let stem = hyphenateClaudeMinor(modelAliases[rawStem] ?? rawStem)
            if let key = Pricing.priceKey(for: stem, in: prices), prices[key]?.fastMultiplier != nil {
                return (key, true)
            }
            return (cleaned, false)
        }

        let aliased = hyphenateClaudeMinor(modelAliases[candidate] ?? candidate)
        if Pricing.priceKey(for: aliased, in: prices) != nil {
            return (aliased, false)
        }
        return (cleaned, false)
    }

    /// The codename OpenCode uses for an unrevealed model, without a provider prefix or route tag; nil for
    /// every other name. The codename is kept so the account page can show it on request, but it is never
    /// priced: the model behind it is not public.
    static func stealthName(_ raw: String) -> String? {
        var name = ModelName.clean(raw).lowercased()
        guard name != "unknown" else { return nil }
        if let slash = name.lastIndex(of: "/") {
            name = String(name[name.index(after: slash)...])
        }
        if stealthModels.contains(name) { return name }
        for tag in [":free", ":tee", "@default", "@default-fast"] where name.hasSuffix(tag) {
            let base = String(name.dropLast(tag.count))
            if stealthModels.contains(base) { return base }
        }
        return nil
    }

    /// True for a known OpenCode stealth codename, including provider prefixes and `:free`/`@default` tags.
    /// Only names in `stealthModels` match: an unrecognized codename keeps its raw name rather than being guessed.
    static func isStealthModel(_ raw: String) -> Bool {
        stealthName(raw) != nil
    }

    /// Converts Copilot/OpenRouter `claude-<tier>-<major>.<minor>[suffix]` into `claude-<tier>-<major>-<minor>[suffix]`.
    private static func hyphenateClaudeMinor(_ model: String) -> String {
        guard model.hasPrefix("claude-") else { return model }
        let afterClaude = model.dropFirst("claude-".count)
        guard let tierDash = afterClaude.firstIndex(of: "-"), tierDash > afterClaude.startIndex,
              afterClaude[..<tierDash].allSatisfy({ $0.isASCII && $0.isLetter }) else { return model }
        let afterTier = afterClaude[afterClaude.index(after: tierDash)...]
        guard let dot = afterTier.firstIndex(of: "."), dot > afterTier.startIndex,
              afterTier[..<dot].allSatisfy({ $0.isASCII && $0.isNumber }) else { return model }
        let afterDot = afterTier[afterTier.index(after: dot)...]
        let minorEnd = afterDot.firstIndex(where: { !($0.isASCII && $0.isNumber) }) ?? afterDot.endIndex
        guard minorEnd > afterDot.startIndex else { return model }
        let rest = afterDot[minorEnd...]
        guard rest.isEmpty || rest.first == "-" || rest.first == "[" else { return model }
        var copy = model
        copy.replaceSubrange(dot...dot, with: "-")
        return copy
    }

    /// Strips trailing Bedrock version suffixes such as `-v1:0` or `:0`.
    private static func stripBedrockVersion(_ model: String) -> String {
        guard let colon = model.lastIndex(of: ":"), colon < model.index(before: model.endIndex),
              model[model.index(after: colon)...].allSatisfy({ $0.isASCII && $0.isNumber }) else { return model }
        var prefix = model[..<colon]
        if let dash = prefix.lastIndex(of: "-"), prefix[dash...].dropFirst().first == "v",
           prefix[dash...].dropFirst(2).allSatisfy({ $0.isASCII && $0.isNumber }),
           !prefix[dash...].dropFirst(2).isEmpty {
            prefix = prefix[..<dash]
        }
        return String(prefix)
    }

    private static func count(_ statement: OpaquePointer?, _ column: Int32) -> Int {
        guard let statement, sqlite3_column_type(statement, column) != SQLITE_NULL else { return 0 }
        let value = sqlite3_column_int64(statement, column)
        return Int(min(max(value, 0), 1 << 40))
    }

    /// Response IDs are opaque; anything with spaces or punctuation is left out rather than stored.
    private static func identifier(_ raw: UnsafePointer<UInt8>?) -> String? {
        guard let raw else { return nil }
        let value = String(cString: raw)
        guard (1...160).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.:".contains($0)) }) else { return nil }
        return value
    }
}
