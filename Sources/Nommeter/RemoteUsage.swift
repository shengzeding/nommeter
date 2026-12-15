import Foundation

/// Versioned interchange for usage extracted on another machine.
struct RemoteUsage: Decodable {
    let version: Int
    let rows: [Row]
    let skippedFiles: Int

    struct Row: Decodable {
        let timestamp: String
        let model: String
        let input: Int
        let cached: Int
        let output: Int
        let responseID: String?
        let cumulative: Int?
        let total: Int?
    }

    struct Review: Identifiable {
        let id = UUID()
        let package: RemoteUsage
        let entries: [String: UsageEntry]
        let duplicates: Int
        let conflicts: Int
        let expired: Int
        var tokens: Int { entries.values.reduce(0) { $0 + $1.totalTokens } }
    }

    static let exportFolder = "Nommeter Exports"

    static func exportCommand(host: String, script: URL) -> String? {
        guard !host.isEmpty, host.utf8.count <= 253, !host.hasPrefix("-"),
              host.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || [45, 46, 95].contains($0) })
        else { return nil }
        let quotedPath = "'" + script.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        (
          umask 077
          folder="$HOME/\(exportFolder)"
          mkdir -p "$folder" || exit 1
          temporary=$(mktemp "$folder/.codex-usage.XXXXXX") || exit 1
          trap 'rm -f -- "$temporary"' EXIT
          ssh -- '\(host)' python3 - < \(quotedPath) > "$temporary" &&
            mv -f -- "$temporary" "$folder/\(host)-codex-usage.json"
        )
        """
    }

    static func read(_ url: URL) throws -> Self {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let limit = 32 * 1024 * 1024
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= limit else { throw HistoryBackup.Failure.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), data.count == size,
              let package = try? JSONDecoder().decode(Self.self, from: data),
              package.version == 1, package.skippedFiles >= 0, package.rows.count <= 100_000
        else { throw HistoryBackup.Failure.invalid }
        return package
    }

    private struct Counts: Hashable {
        let input: Int
        let cached: Int
        let output: Int

        init(_ entry: UsageEntry) {
            input = entry.input
            cached = entry.cacheRead
            output = entry.output
        }
    }

    private struct Fingerprint: Hashable {
        let millis: Int64
        let counts: Counts
        init(_ entry: UsageEntry) {
            millis = Int64((entry.date.timeIntervalSince1970 * 1000).rounded())
            counts = Counts(entry)
        }
    }

    func review(against current: [String: UsageEntry], now: Date = Date()) throws -> Review {
        guard version == 1, skippedFiles >= 0, rows.count <= 100_000 else { throw HistoryBackup.Failure.invalid }
        let folded = Ledger.foldedKeys(current)
        let cutoff = Ledger.Retention.current.start(now: now)
        var exact: [Fingerprint: Set<String>] = [:]
        var imported: [Counts: [Date]] = [:]
        for (key, entry) in current where entry.provider == .codex && !entry.isDailyTotal {
            exact[Fingerprint(entry), default: []].insert(key)
            if key.hasPrefix("codexbar:") { imported[Counts(entry), default: []].append(entry.date) }
        }
        var candidates: [String: UsageEntry] = [:]
        var conflicting = Set<String>()
        var duplicates = 0, conflicts = 0, expired = 0
        func hasResponseID(_ key: String) -> Bool {
            key.hasPrefix("codex:") && !key.contains("#") && !key.hasPrefix("codex:/")
        }

        for row in rows {
            guard let date = parseTimestamp(row.timestamp), date.timeIntervalSince1970 >= 0,
                  date <= now.addingTimeInterval(86_400),
                  !row.model.isEmpty, row.model.utf8.count <= 128,
                  row.model.rangeOfCharacter(from: .controlCharacters) == nil,
                  [row.input, row.cached, row.output, row.cumulative ?? 0, row.total ?? 0].allSatisfy({ (0...(1 << 40)).contains($0) }),
                  row.cached <= row.input, row.input + row.output > 0
            else { throw HistoryBackup.Failure.invalid }
            let model = ModelName.clean(row.model)
            guard model != "unknown", model != "codex-auto-review" else { continue }
            let entry = UsageEntry(date: date, provider: .codex, account: "remote_unassigned", model: model,
                                   input: row.input - row.cached, cacheRead: row.cached, cacheWrite5m: 0,
                                   cacheWrite1h: 0, output: row.output, fast: false)
            let key: String
            if let id = row.responseID {
                guard !id.isEmpty, id.utf8.count <= 256, !id.contains("#"), !id.contains("/"),
                      id.rangeOfCharacter(from: .controlCharacters) == nil else { throw HistoryBackup.Failure.invalid }
                key = "codex:" + id
            } else if let cumulative = row.cumulative {
                key = "codex-tc:\(date.timeIntervalSince1970)#\(cumulative)"
            } else {
                key = "codex:\(date.timeIntervalSince1970)#\(row.total ?? entry.totalTokens)#\(row.output)"
            }
            if date < cutoff { expired += 1; continue }
            if let existing = current[key] ?? candidates[key] {
                if Fingerprint(existing) == Fingerprint(entry) { duplicates += 1 }
                else { conflicting.insert(key); conflicts += 1 }
                continue
            }
            if folded.contains(Ledger.foldHash(key)) { duplicates += 1; continue }
            candidates[key] = entry
        }

        var entries: [String: UsageEntry] = [:]
        // Prefer real response IDs when a legacy record has the same precise metadata.
        let keys = candidates.keys.sorted { (hasResponseID($0) ? 0 : 1, $0) < (hasResponseID($1) ? 0 : 1, $1) }
        for key in keys where !conflicting.contains(key) {
            guard let entry = candidates[key] else { continue }
            let fingerprint = Fingerprint(entry)
            let matching = exact[fingerprint] ?? []
            if matching.contains(where: { !hasResponseID($0) || !hasResponseID(key) }) {
                duplicates += 1
                continue
            }
            let counts = Counts(entry)
            if var dates = imported[counts],
               let index = dates.indices.min(by: {
                   abs(dates[$0].timeIntervalSince(entry.date)) < abs(dates[$1].timeIntervalSince(entry.date))
               }), abs(dates[index].timeIntervalSince(entry.date)) <= 2 {
                dates.remove(at: index)
                imported[counts] = dates
                duplicates += 1
                continue
            }
            entries[key] = entry
            exact[fingerprint, default: []].insert(key)
        }
        return Review(package: self, entries: entries, duplicates: duplicates, conflicts: conflicts, expired: expired)
    }
}
