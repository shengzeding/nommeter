import Foundation
import SQLite3

// Run with scripts/check-backup.sh. Exercise the real persistence code in a fresh directory.
// No log scanning, user ledger, account preferences or app cache are touched.
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
let suite = UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
defer { prefs.removePersistentDomain(forName: suite) }

let now = Date()
let backupURL = root.appendingPathComponent("history.nommeter")
let ledgerURL = root.appendingPathComponent("ledger.json")
let quotaURL = root.appendingPathComponent("quota-history.json")
let slots = HistoryBackup.Slots(codex: ["plus": ["abcdef012345"]], claude: ["000000000001.123456789abc"])
let entry = UsageEntry(date: now.addingTimeInterval(-3600), provider: .codex, account: "plus",
                       model: "test", input: 100, cacheRead: 0, cacheWrite5m: 0, cacheWrite1h: 0, output: 99, fast: false)
let sample = QuotaSample(plan: "plus", observedAt: now, resetsAt: now.addingTimeInterval(3600), used: 37)
let backup = HistoryBackup(created: now, entries: ["a": entry, "b": entry], samples: [sample], slots: slots)
try backup.save(to: backupURL)
func store() -> ScanStore { ScanStore(ledgerURL: ledgerURL, quotaURL: quotaURL, defaults: prefs) }
func rejects(_ action: () throws -> Void) {
    do { try action(); fatalError("Expected operation to fail") } catch {}
}

var different = entry
different.output = 125
try Ledger.save(["a": different, "newer": different], to: HistoryFile(ledgerURL))
let local = store()
let preview = try local.previewBackup(from: backupURL)
precondition(preview.replies == 1 && preview.samples == 1)
precondition(Ledger.load(HistoryFile(ledgerURL)).count == 2)
precondition(!fm.fileExists(atPath: quotaURL.path))
_ = try local.restoreBackup(preview.backup)
precondition(Ledger.load(HistoryFile(ledgerURL)) == ["a": different, "b": entry, "newer": different])
precondition(QuotaHistory.load(HistoryFile(quotaURL)) == [sample.key: sample])
precondition(HistoryBackup.Slots.current(prefs) == slots)
let repeated = try store().restoreBackup(backup)
precondition(repeated.replies == 0 && repeated.samples == 0)
try store().saveBackup(to: backupURL)
try HistoryFile(ledgerURL).removeAll()
try HistoryFile(quotaURL).removeAll()
let fresh = store()
let archived = try fresh.previewBackup(from: backupURL)
precondition(archived.replies == 3 && archived.samples == 1)
_ = try fresh.restoreBackup(archived.backup)
precondition(Ledger.load(HistoryFile(ledgerURL))["newer"] == different)

// Damage and unsupported files must never reach the merge step.
var bytes = try Data(contentsOf: backupURL)
bytes[bytes.count - 1] ^= 1
try bytes.write(to: backupURL)
rejects { _ = try local.previewBackup(from: backupURL) }
try Data("{}".utf8).write(to: backupURL)
rejects { _ = try local.previewBackup(from: backupURL) }
let mismatch = HistoryBackup.Slots(codex: ["plus": ["0123456789ab"]], claude: [])
rejects { _ = try backup.merging(into: [:], quota: [:], localSlots: mismatch) }
var invalid = entry
invalid.output = -1
rejects { try HistoryBackup(created: now, entries: ["bad": invalid], samples: [], slots: slots).save(to: backupURL) }
let expired = try backup.merging(into: [:], quota: [:], localSlots: slots,
                                 now: now.addingTimeInterval(500 * 86400), retention: .detailOnly)
precondition(expired.preview.expired == 3 && expired.entries.isEmpty && expired.samples.isEmpty)

// Totals folded before or after the backup must not double count their replies.
var total = entry
total.replies = 2
total.input *= 2
total.output *= 2
total.folded = [Ledger.foldHash("a"), Ledger.foldHash("b")].withUnsafeBytes { Data($0).base64EncodedString() }
let folded = HistoryBackup(created: now, entries: ["day:test": total], samples: [], slots: slots)
try folded.save(to: backupURL)
let dedup = try backup.merging(into: folded.entries, quota: [:], localSlots: slots)
precondition(dedup.preview.replies == 0)
let reverse = try folded.merging(into: backup.entries, quota: [:], localSlots: slots)
precondition(reverse.preview.replies == 0)
rejects { _ = try folded.merging(into: ["a": entry], quota: [:], localSlots: slots) }

// Simulate an unwritable ledger after the first file was saved.
let broken = ScanStore(ledgerURL: ledgerURL.appendingPathComponent("invalid"), quotaURL: quotaURL, defaults: prefs)
let extra = sample.relabelled("different")
let next = HistoryBackup(created: now, entries: ["another": entry], samples: [extra], slots: slots)
rejects { _ = try broken.restoreBackup(next) }
precondition(QuotaHistory.load(HistoryFile(quotaURL)) == [sample.key: sample])

// Event counts and folded source IDs are different units.
let log = root.appendingPathComponent("events.jsonl")
let line = """
{"type":"session.shutdown","id":"e","timestamp":"2026-06-01T10:00:00Z","data":{"modelMetrics":{"test":{"usage":{"inputTokens":100,"outputTokens":20},"requests":{"count":3}}}}}
""" + "\n"
try Data(line.utf8).write(to: log)
let file = LogFile(url: log, size: line.utf8.count, mtime: now)
let scan = ScanProgress.scan(file, previous: nil, fresh: .copilot(CopilotScanState()), historyStart: .distantPast)
var events = scan.scan.entries
precondition(events.count == 1 && events.values.first?.replyCount == 3 && events.values.first?.isDailyTotal == false)
let old = now.addingTimeInterval(-450 * 86400)
events[events.keys.first!]!.date = old
let prices = ["test": Price(input: 1, cacheRead: 0, output: 2)]
var daily = events
Ledger.compact(&daily, fresh: [], retention: .forever, prices: { prices })
precondition(daily.values.first?.isDailyTotal == true && Ledger.foldedKeys(daily).count == 1)
for rows in [events, daily] {
    try Ledger.save(rows, to: HistoryFile(ledgerURL))
    let db = store()
    let counts = db.historyCounts(for: .copilot)
    precondition(counts.replies == 3)
    try db.saveBackup(to: backupURL)
    rejects { try db.clearHistory(of: .copilot, safetyCopy: backupURL, expected: .init()) }
    rejects { try db.clearHistory(of: .copilot, safetyCopy: ledgerURL.appendingPathComponent("invalid")) }
    precondition(db.historyCounts(for: .copilot) == counts)
    let removed = try db.clearHistory(of: .copilot, safetyCopy: backupURL, expected: counts)
    precondition(removed == 3 && db.historyCounts(for: .copilot).replies == 0)
    let copy = try HistoryBackup.read(from: backupURL)
    let restored = try copy.merging(into: [:], quota: [:], localSlots: slots, retention: .forever)
    precondition(restored.preview.replies == 3 && restored.entries == rows)
    let duplicate = try copy.merging(into: rows == events ? daily : events, quota: [:], localSlots: slots, retention: .forever)
    precondition(duplicate.preview.replies == 0)
}

// Force a ledger write failure AFTER quota was saved. Check the original quota on disk.
let rollback = root.appendingPathComponent("rollback")
try fm.createDirectory(at: rollback, withIntermediateDirectories: true)
let path = rollback.appendingPathComponent("ledger.json")
try Ledger.save(["a": entry], to: HistoryFile(path))
let failing = ScanStore(ledgerURL: path, quotaURL: quotaURL, defaults: prefs)
precondition(failing.historyCounts(for: .codex) == .init(replies: 1, samples: 1))
try fm.moveItem(at: rollback, to: root.appendingPathComponent("moved"))
try Data().write(to: rollback)
rejects { try failing.clearHistory(of: .codex, safetyCopy: backupURL) }
precondition(QuotaHistory.load(HistoryFile(quotaURL)) == [sample.key: sample])
precondition(failing.historyCounts(for: .codex).replies == 1)

func rejectRow(_ change: (inout UsageEntry) -> Void) {
    var row = entry
    change(&row)
    rejects { try HistoryBackup(created: now, entries: ["x": row], samples: [], slots: slots).save(to: backupURL) }
}
rejectRow { $0.account = "plus|abcdef012345" }
rejectRow { $0.date = now.addingTimeInterval(10 * 86400) }
rejectRow { $0.folded = "AAAAAAAAAAA=" }
rejectRow { $0.provider = .workBuddy; $0.credits = 1e308 }
for bad in ["x|y", "x\ny", String(repeating: "x", count: 129)] {
    rejects { try HistoryBackup(created: now, entries: [:], samples: [sample.relabelled(bad)], slots: slots).save(to: backupURL) }
}
var charge = entry
charge.provider = .workBuddy
charge.date = old
charge.credits = 1e308
try Ledger.save(["x": charge, "y": charge], to: HistoryFile(ledgerURL))
var charges = Ledger.load(HistoryFile(ledgerURL))
precondition(charges.values.allSatisfy { $0.credits == nil })
Ledger.compact(&charges, fresh: [], retention: .forever, prices: { prices })
try Ledger.save(charges, to: HistoryFile(ledgerURL))
precondition(charges.count == 1 && charges.values.first?.totalTokens == 398)

// Exercise the same OpenCode merge as scanAll, isolated from actual source folders.
let dbURL = root.appendingPathComponent("opencode.db")
func sql(_ statement: String) {
    var handle: OpaquePointer?
    precondition(sqlite3_open(dbURL.path, &handle) == SQLITE_OK)
    defer { sqlite3_close(handle) }
    precondition(sqlite3_exec(handle, statement, nil, nil, nil) == SQLITE_OK)
}
sql("""
CREATE TABLE session_v2(id TEXT, fork_session_id TEXT, time_created INTEGER);
CREATE TABLE session_message(id TEXT, session_id TEXT, type TEXT, time_created INTEGER, data TEXT);
INSERT INTO session_v2 VALUES ('s', NULL, 0);
""")
let insert = """
INSERT INTO session_message VALUES ('id','s','assistant',\(Int64(old.timeIntervalSince1970*1000)),
'{"time":{"completed":1},"model":{"id":"test"},"tokens":{"input":10,"output":5}}');
"""
let folder = root.appendingPathComponent("picked")
try fm.createDirectory(at: folder, withIntermediateDirectories: true)
let link = folder.appendingPathComponent("opencode.db")
try fm.createSymbolicLink(at: link, withDestinationURL: dbURL)
precondition(SourceFolders.roots(.opencode, in: folder, fresh: true) == nil)
for all in [false, true] {
    sql(insert)
    precondition(OpenCodeScanner(databaseURL: link, prices: prices).scan().isEmpty)
    var rows: [String: UsageEntry] = [:]
    var keys = Set<String>()
    let source = store()
    _ = source.mergeOpenCode([dbURL], into: &rows, freshKeys: &keys)
    precondition(rows.count == 1)
    try Ledger.save(rows, to: HistoryFile(ledgerURL))
    let live = store()
    _ = live.mergeOpenCode([dbURL], into: &rows, freshKeys: &keys)
    var aggregate = rows.values.first!
    aggregate.replies = 1
    aggregate.folded = [Ledger.foldHash("opencode:id")].withUnsafeBytes { Data($0).base64EncodedString() }
    var compact = ["day:old": aggregate]
    precondition(live.mergeOpenCode([dbURL], into: &compact, freshKeys: &keys) == 1 && compact.count == 1)
    sql("DELETE FROM session_message;")
    if all {
        rejects { try live.clearHistory(expected: .init()) }
        try live.clearHistory(expected: live.historyCounts())
    } else { try live.clearHistory(of: .opencode, safetyCopy: backupURL) }
    rows = Ledger.load(HistoryFile(ledgerURL))
    _ = live.mergeOpenCode([dbURL], into: &rows, freshKeys: &keys)
    precondition(rows.isEmpty)
    sql(insert)
    _ = live.mergeOpenCode([dbURL], into: &rows, freshKeys: &keys)
    precondition(rows.count == 1)
    sql("DELETE FROM session_message;")
}
print("History backup, clear, rollback, compaction and OpenCode checks passed.")

// Price edits must round-trip tiered rates and leave unrelated user fields intact.
do {
    let url = root.appendingPathComponent("custom/prices.json")
    let first = try CustomPrices(url: url)
    let tier = Price.Band(minimumPrompt: 100, input: 2, cacheRead: 0, output: 8)
    var p = Price(input: 1, cacheRead: 0.5, cacheWrite5m: 2, output: 4, fastMultiplier: 2, bands: [tier])
    try first.save(p, for: "sample")
    rejects { try first.save(nil, for: "sample") }
    rejects { try CustomPrices(url: url).save(p, for: "invalid model") }
    for bad in ["-1", "nan", "inf", "oops"] { rejects { _ = try RateFields.number(bad) } }
    rejects { _ = try RateFields(nil, 1, nil).amounts() }
    let amounts = try RateFields(0, 3, nil).amounts()
    precondition(amounts.0 == 0 && amounts.1 == 3 && amounts.2 == nil)
    var doc = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    doc["metadata"] = "keep"
    var models = doc["models"] as! [String: [String: Any]]
    models["sample"]?["extra"] = "keep"
    models["other"] = models["sample"]
    doc["models"] = models
    try JSONSerialization.data(withJSONObject: doc).write(to: url)
    p.cacheWrite5m = nil
    p.cacheRead = nil
    p.bands?[0].output = 5
    try CustomPrices(url: url).save(p, for: "sample")
    let data = try Data(contentsOf: url)
    let saved = try PriceTable(data: data, name: "test")
    precondition(saved.problems.isEmpty && saved.models["sample"] == p)
    let updated = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let rows = updated["models"] as! [String: [String: Any]]
    precondition(updated["metadata"] as? String == "keep" && rows["sample"]?["extra"] as? String == "keep")
    try CustomPrices(url: url).save(nil, for: "sample")
    let remaining = try PriceTable(data: Data(contentsOf: url), name: "test")
    precondition(remaining.models.count == 1 && remaining.models["other"] == saved.models["other"])
    try Data("{".utf8).write(to: url)
    rejects { try CustomPrices(url: url).save(p, for: "sample") }
}
do {
    let file = HistoryFile(root.appendingPathComponent("large.json"))
    let batch = Dictionary(uniqueKeysWithValues: (0..<5000).map { ("item-\($0)", entry) })
    try Ledger.save(batch, to: file)
    precondition(Ledger.load(file) == batch)
    let url = root.appendingPathComponent("progress.json")
    var state = CodexScanState()
    state.entries = batch
    ScanCache.save(["synthetic": ScanProgress(state: .codex(state))], to: url)
    precondition(ScanCache.load(paths: ["missing"], from: url).isEmpty)
    guard case .codex(let restored)? = ScanCache.load(paths: ["synthetic"], from: url)["synthetic"]?.state else {
        fatalError("Missing scan state")
    }
    precondition(restored.entries == batch)
    try Data("corrupt".utf8).write(to: url)
    precondition(ScanCache.load(paths: ["synthetic"], from: url).isEmpty)
}
print("Price editor, batched ledger and packed scan cache checks passed.")

// Remote packages use the same canonical keys as local scans and never write during preview.
let remoteLedger = root.appendingPathComponent("remote-ledger.json")
let remoteStore = ScanStore(ledgerURL: remoteLedger, quotaURL: quotaURL, defaults: prefs)
let remoteURL = root.appendingPathComponent("remote.json")
let stamp = now.addingTimeInterval(-60).ISO8601Format()
let response: [String: Any] = ["timestamp": stamp, "model": "gpt-6.1-sol", "input": 100,
                               "cached": 70, "output": 20, "responseID": "remote-test"]
let oldResponse = response.merging(["responseID": "remote-old", "output": 99]) { _, new in new }
let oldConflict = oldResponse.merging(["output": 98]) { _, new in new }
try JSONSerialization.data(withJSONObject: ["version": 1, "skippedFiles": 0,
                                             "rows": [response, response, oldResponse, oldConflict]]).write(to: remoteURL)
let remotePreview = try remoteStore.previewRemoteUsage(from: remoteURL)
precondition(remotePreview.tokens == 120 && remotePreview.duplicates == 1 && remotePreview.conflicts == 1)
precondition(!fm.fileExists(atPath: remoteLedger.path))
let remoteAdded = try remoteStore.importRemoteUsage(remotePreview)
precondition(remoteAdded == 1)
rejects { _ = try remoteStore.importRemoteUsage(remotePreview) }
let reopened = ScanStore(ledgerURL: remoteLedger, quotaURL: quotaURL, defaults: prefs)
let repeatedRemote = try reopened.previewRemoteUsage(from: remoteURL)
precondition(repeatedRemote.entries.isEmpty)

if let package = ProcessInfo.processInfo.environment["NOMMETER_TEST_REMOTE_PACKAGE"],
   let existing = ProcessInfo.processInfo.environment["NOMMETER_TEST_EXISTING_LEDGER"] {
    let sandboxLedger = root.appendingPathComponent("real-data-copy.json")
    try fm.copyItem(at: URL(fileURLWithPath: existing), to: sandboxLedger)
    let sampleStore = ScanStore(ledgerURL: sandboxLedger, quotaURL: quotaURL, defaults: prefs)
    let url = URL(fileURLWithPath: package)
    let actual = try sampleStore.previewRemoteUsage(from: url)
    let imported = try sampleStore.importRemoteUsage(actual)
    let again = try ScanStore(ledgerURL: sandboxLedger, quotaURL: quotaURL, defaults: prefs)
        .previewRemoteUsage(from: url)
    precondition(imported == actual.entries.count && again.entries.isEmpty)
    print("Actual remote package: \(imported) added, \(actual.tokens) tokens, \(actual.duplicates) duplicates, \(actual.conflicts) conflicts, \(actual.expired) outside retention, repeat \(again.entries.count)")
}
