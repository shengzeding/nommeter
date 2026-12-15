import Foundation
import SQLite3

// Minimal stand-ins for types that `Models.swift` names in ScanResult, so the OpenCode suite can
// compile without the rest of the app (and while other sources are being edited).
struct QuotaSample {
    struct Key: Hashable {}
}
struct ClaudeLimits {
    var account = ""
    func staleSince(claudeActivity: [Date], now: Date = Date()) -> Date? { nil }
}
struct AntigravityLimits {
    func staleSince(activity: [Date], now: Date = Date()) -> Date? { nil }
}
enum ClaudeAccounts {
    static let hasSeveral = false
    static let key = "claude-code"
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError("OpenCode check failed: \(message)") }
}

func openDB(_ url: URL) throws -> OpaquePointer {
    var db: OpaquePointer?
    let code = sqlite3_open(url.path, &db)
    guard code == SQLITE_OK, let db else {
        if let db { sqlite3_close(db) }
        throw NSError(domain: "OpenCodeTests", code: Int(code), userInfo: [NSLocalizedDescriptionKey: "could not open \(url.path)"])
    }
    return db
}

func openReadOnlyDB(_ url: URL) throws -> OpaquePointer {
    var db: OpaquePointer?
    let code = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
    guard code == SQLITE_OK, let db else {
        if let db { sqlite3_close(db) }
        throw NSError(domain: "OpenCodeTests", code: Int(code), userInfo: [NSLocalizedDescriptionKey: "could not read \(url.path)"])
    }
    return db
}

func exec(_ db: OpaquePointer, _ statement: String) throws {
    let code = sqlite3_exec(db, statement, nil, nil, nil)
    guard code == SQLITE_OK else {
        throw NSError(domain: "OpenCodeTests", code: Int(code),
                      userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }
}

func executeSQL(at url: URL, _ statement: String) throws {
    let db = try openDB(url)
    defer { sqlite3_close(db) }
    try exec(db, statement)
}

func quoteSQL(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
}

func makeSchema(_ url: URL) throws {
    try executeSQL(at: url, """
        CREATE TABLE session_v2 (id text PRIMARY KEY, fork_session_id text, time_created integer NOT NULL);
        CREATE TABLE session_message (id text PRIMARY KEY, session_id text NOT NULL, type text NOT NULL,
                                      time_created integer NOT NULL, data text NOT NULL);
        """)
}

func put(_ url: URL, id: String, session: String, ms: Int64, json: String, type: String = "assistant") throws {
    try executeSQL(at: url, """
        INSERT OR REPLACE INTO session_message VALUES
        (\(quoteSQL(id)), \(quoteSQL(session)), \(quoteSQL(type)), \(ms), \(quoteSQL(json)));
        """)
}

func reply(model: String, provider: String = "opencode", input: Int, output: Int = 0, reasoning: Int = 0,
           read: Int = 0, write: Int = 0, completed: Bool = true) -> String {
    let time = completed ? "\"time\":{\"completed\":1}," : ""
    return """
    {"model":{"id":"\(model)","providerID":"\(provider)"},\(time)
     "tokens":{"input":\(input),"output":\(output),"reasoning":\(reasoning),"cache":{"read":\(read),"write":\(write)}}}
    """
}

let priceData = try Data(contentsOf: URL(fileURLWithPath: "Resources/prices.json"))
let priceTable = try PriceTable(data: priceData, name: "bundled")
expect(priceTable.problems.isEmpty, "bundled prices have problems: \(priceTable.problems)")
let prices = priceTable.models
expect(prices.count >= 40, "unexpectedly small price table: \(prices.count)")

// MARK: - Model ID normalization

func normalized(_ raw: String, _ model: String, fast: Bool = false, label: String? = nil) {
    let got = OpenCodeScanner.normalizeModel(raw, prices: prices)
    expect(got.model == model && got.fast == fast,
           "\(label ?? raw): expected \(model) fast=\(fast), got \(got.model) fast=\(got.fast)")
}

// Verified free-route aliases on OpenCode Zen.
for (raw, expected) in OpenCodeScanner.modelAliases.sorted(by: { $0.key < $1.key }) {
    normalized(raw, expected)
    normalized(raw.uppercased(), expected)
}
normalized("gemini-3.1-pro", "gemini-3.1-pro-preview")
normalized("gemini-3.1-pro-preview-customtools", "gemini-3.1-pro-preview")

// Direct first-party IDs and case folding.
normalized("claude-sonnet-5-5", "claude-sonnet-5-5")
normalized("claude-opus-5-5", "claude-opus-5-5")
normalized("claude-fable-5-2", "claude-fable-5-2")
normalized("claude-haiku-5-5", "claude-haiku-5-5")
normalized("gpt-6.2-sol", "gpt-6.2-sol")
normalized("gemini-3.6-flash", "gemini-3.6-flash")
normalized("MiniMax-M4", "minimax-m4")
normalized("GLM-5.3-Flash", "glm-5.3-flash")
normalized("Kimi-K3", "kimi-k3")

// Copilot's dotted Claude versions become hyphenated only when that key is in the table.
normalized("claude-sonnet-5.5", "claude-sonnet-5-5")
normalized("Claude-Opus-5.5", "claude-opus-5-5")
normalized("claude-fable-5.2", "claude-fable-5-2")
normalized("claude-sonnet-4.6", "claude-sonnet-4-6")
normalized("claude-sonnet-9.9", "claude-sonnet-9.9", label: "unpriced dotted model keeps raw name")

// OpenRouter / vendor-prefixed IDs: strip the wrapper, then match.
normalized("anthropic/claude-sonnet-5.5", "claude-sonnet-5-5")
normalized("openai/gpt-6.2-sol", "gpt-6.2-sol")
normalized("google/gemini-3.1-pro", "gemini-3.1-pro-preview")
normalized("x-ai/grok-4.7", "grok-4.7")
normalized("xai/grok-4.7", "grok-4.7")
normalized("qwen/qwen3.8-max", "qwen3.8-max")
normalized("alibaba/qwen3.8-max", "qwen3.8-max")
normalized("moonshotai/kimi-k3", "kimi-k3")
normalized("z-ai/glm-5.3-flash:tee", "glm-5.3-flash")
normalized("anthropic/claude-opus-5-5:free", "claude-opus-5-5")
normalized("openai/gpt-6.2-sol:free", "gpt-6.2-sol")
normalized("Anthropic/Claude-Sonnet-5.5:free", "claude-sonnet-5-5")
normalized("MiniMax/MiniMax-M4", "minimax-m4")
normalized("unknown-vendor/still-a-model", "unknown-vendor/still-a-model")

// Vertex tags, Bedrock wrappers and Alibaba MaaS suffixes.
normalized("claude-opus-5@default", "claude-opus-5")
normalized("claude-fable-5-2@default-fast", "claude-fable-5-2", fast: true)
normalized("us.anthropic.claude-sonnet-5-5-v1:0", "claude-sonnet-5-5")
normalized("global.anthropic.claude-opus-5", "claude-opus-5")
normalized("us.anthropic.claude-fable-5-2@default-fast", "claude-fable-5-2", fast: true)
normalized("eu.openai.gpt-6.2-sol", "gpt-6.2-sol")
normalized("apac.xai.grok-4.7", "grok-4.7")
normalized("claude-opus-5-5-maas", "claude-opus-5-5")
normalized("openai/gpt-6.2-sol-maas", "gpt-6.2-sol")

// Price-table variants: dates and context tags resolve; near misses never borrow a shorter key.
normalized("claude-opus-5-5[1m]", "claude-opus-5-5[1m]")
normalized("claude-opus-5-5-20261101", "claude-opus-5-5-20261101")
normalized("claude-opus-5-5-2026-11-01", "claude-opus-5-5-2026-11-01")
normalized("Claude-Opus-5-5-2026-11-01", "claude-opus-5-5-2026-11-01")
normalized("claude-opus-5-5-2026110", "claude-opus-5-5-2026110", label: "bad date suffix keeps raw")
normalized("claude-opus-5-6", "claude-opus-5-6")
normalized("gpt-6.3", "gpt-6.3")

// -fast only resolves when the base model actually has a fastMultiplier; otherwise stay unpriced
// rather than silently charging 1x for a 2x (or unknown) mode.
normalized("claude-opus-5-5-fast", "claude-opus-5-5", fast: true)
normalized("claude-fable-5-2-fast", "claude-fable-5-2", fast: true)
normalized("anthropic/claude-opus-5.5-fast", "claude-opus-5-5", fast: true)
normalized("us.anthropic.claude-sonnet-5-5-v1:0-fast", "us.anthropic.claude-sonnet-5-5-v1:0-fast",
           label: "unrecognized Bedrock suffix keeps raw")
normalized("claude-opus-5-fast", "claude-opus-5-fast", label: "no fastMultiplier keeps raw")
normalized("gpt-6.2-sol-fast", "gpt-6.2-sol-fast", label: "OpenAI -fast keeps raw")
normalized("unpriced-model-xyz-fast", "unpriced-model-xyz-fast")

normalized("unpriced-model-xyz", "unpriced-model-xyz")
normalized("mystery-alpha-free", "mystery-alpha-free", label: "unrecognized codename is not guessed")
normalized("this is not a model id", "unknown")
normalized("", "unknown")
normalized(String(repeating: "a", count: 101), "unknown")

// Known stealth codenames keep their codename everywhere (including wrappers/tags/case); they are never priced.
for name in OpenCodeScanner.stealthModels.sorted() {
    normalized(name, name)
    normalized("opencode/\(name)", name)
    normalized("openrouter/\(name):free", name)
    normalized(name.uppercased(), name)
    normalized("\(name)@default", name)
    normalized("\(name)@default-fast", name)
    expect(OpenCodeScanner.isStealthModel(name) && OpenCodeScanner.isStealthModel("opencode/\(name.uppercased())"),
           "isStealthModel \(name)")
    expect(OpenCodeScanner.stealthName("opencode/\(name.uppercased()):free") == name, "stealthName \(name)")
}
normalized("big-pickle", "big-pickle")
normalized("big-pickle:free", "big-pickle")
normalized("big-pickle@default-fast", "big-pickle")
normalized("big-pickle-fast", "big-pickle-fast", label: "suffix -fast is not a known codename alias")
normalized("cat-jam-free", "cat-jam-free")
normalized("space-bunny-free", "space-bunny-free")
normalized("iceman-free", "iceman-free")
normalized("iceman-contributor-free", "iceman-contributor-free")
normalized("opencode/iceman-contributor-free:free", "iceman-contributor-free")
normalized("tidepool-alpha-free", "tidepool-alpha-free")
normalized("seaglass-alpha-free", "seaglass-alpha-free")
normalized("tinsel-alpha-free", "tinsel-alpha-free")
normalized("crouton-alpha-free", "crouton-alpha-free")
normalized("fledge-alpha-free", "fledge-alpha-free")
normalized("pulse-alpha-free", "pulse-alpha-free")
normalized("exo-free", "exo-free")
normalized("x-preview-f-free", "x-preview-f-free")
normalized("grok-code", "grok-code", label: "publicly named free model stays")
normalized("big-pickle-2", "big-pickle-2", label: "only exact codenames match")
expect(OpenCodeScanner.isStealthModel("big-pickle"), "isStealthModel big-pickle")
expect(OpenCodeScanner.isStealthModel("opencode/Cat-Jam-Free"), "isStealthModel prefixed/case")
expect(OpenCodeScanner.isStealthModel("big-pickle@default-fast"), "isStealthModel vertex tag")
expect(!OpenCodeScanner.isStealthModel("big-pickle-fast"), "isStealthModel does not guess -fast")
expect(!OpenCodeScanner.isStealthModel("deepseek-v4.1-flash-free"), "named free model is not stealth")
expect(!OpenCodeScanner.isStealthModel("unknown"), "unknown is not stealth")
expect(!OpenCodeScanner.isStealthModel("mystery-alpha-free"), "unknown codename is not stealth")

// Revealed stealth models now have public IDs; those must stay under their public names.
// Free routes with a priced public counterpart resolve to it; Flint has no published list price and stays raw.
normalized("inkling-2-small-free", "inkling-2-small-free")
normalized("muse-ember-1.1-free", "muse-ember-1.1")
normalized("mimo-v2.6-flash-free", "mimo-v2.6-flash")
normalized("subq-savant-1.4-free", "subq-savant-1.4")
normalized("flint-v1.1-free", "flint-v1.1-free")
normalized("nemotron-3.5-lightning-free", "nemotron-3.5-lightning-free", label: "no single first-party list price")
expect(!OpenCodeScanner.isStealthModel("inkling-2-small-free"), "revealed Inkling is public")
expect(!OpenCodeScanner.isStealthModel("flint-v1.1-free"), "revealed Flint is public")

// A user-provided price can still price an ordinary unpriced model, but not reprice a stealth codename.
var customPrices = prices
customPrices["claude-sonnet-4-6"] = Price(input: 3, cacheRead: 0.3, cacheWrite5m: 3.75, cacheWrite1h: 6, output: 15)
let custom = OpenCodeScanner.normalizeModel("claude-sonnet-4.6", prices: customPrices)
expect(custom.model == "claude-sonnet-4-6" && !custom.fast, "custom price should resolve dotted ID")
let stealthWithPrice = OpenCodeScanner.normalizeModel("big-pickle", prices: {
    var p = prices
    p["big-pickle"] = Price(input: 1, output: 2)
    return p
}())
expect(stealthWithPrice.model == "big-pickle", "stealth codename keeps its name even if a price row exists")

// MARK: - Pricing components

let baseDate = Date(timeIntervalSince1970: 1_796_000_000)
func makeEntry(_ model: String, input: Int = 0, output: Int = 0, cacheRead: Int = 0,
               write5m: Int = 0, write1h: Int = 0, fast: Bool = false, unspecified: Int? = nil) -> UsageEntry {
    UsageEntry(date: baseDate, provider: .opencode, account: "opencode", model: model,
               input: input, cacheRead: cacheRead, cacheWrite5m: write5m, cacheWrite1h: write1h,
               output: output, fast: fast, cacheWriteUnspecified: unspecified)
}
func cost(_ entry: UsageEntry) -> Double? {
    Pricing.cost(entry, table: prices)
}
func near(_ a: Double?, _ b: Double, _ label: String) {
    guard let a else { fatalError("OpenCode check failed: \(label): missing cost") }
    expect(abs(a - b) < 1e-12, "\(label): expected \(b), got \(a)")
}

// DeepSeek V4.1 Flash (via its free route): input 0.30, cache read 0.006, output 1.20 per 1M;
// no cache-write price means writes fall back to input.
near(cost(makeEntry("deepseek-v4.1-flash", input: 1_000_000)), 0.30, "deepseek input")
near(cost(makeEntry("deepseek-v4.1-flash", cacheRead: 1_000_000)), 0.006, "deepseek cache read")
near(cost(makeEntry("deepseek-v4.1-flash", write5m: 1_000_000)), 0.30, "deepseek 5m write falls back to input")
near(cost(makeEntry("deepseek-v4.1-flash", output: 1_000_000)), 1.20, "deepseek output")

// Muse Ember 1.1 (Meta list): input 0.07, cache read 0.002, output 0.35, no long-context premium.
// Muse Ember 1.0: input 0.10, cache read 0.004, output 0.50; prompts over 200K bill at 3x.
near(cost(makeEntry("muse-ember-1.1", input: 1_000_000)), 0.07, "ember 1.1 input")
near(cost(makeEntry("muse-ember-1.1", cacheRead: 1_000_000)), 0.002, "ember 1.1 cache read")
near(cost(makeEntry("muse-ember-1.1", output: 1_000_000)), 0.35, "ember 1.1 output")
near(cost(makeEntry("muse-ember-1.0", input: 200_000)), 0.02, "ember 1.0 at 200K threshold")
near(cost(makeEntry("muse-ember-1.0", input: 200_001)), 0.0600003, "ember 1.0 long-context 3x")

// MiMo V2.6 Flash (Xiaomi list): input 0.14, cache read 0.0028, output 0.28.
// SubQ Savant 1.4 (Subquadratic list): input 0.10, cache read 0.01, output 0.50.
near(cost(makeEntry("mimo-v2.6-flash", input: 1_000_000)), 0.14, "mimo flash input")
near(cost(makeEntry("mimo-v2.6-flash", cacheRead: 1_000_000)), 0.0028, "mimo flash cache read")
near(cost(makeEntry("mimo-v2.6-flash", output: 1_000_000)), 0.28, "mimo flash output")
near(cost(makeEntry("subq-savant-1.4", input: 1_000_000)), 0.10, "subq savant input")
near(cost(makeEntry("subq-savant-1.4", cacheRead: 1_000_000)), 0.01, "subq savant cache read")
near(cost(makeEntry("subq-savant-1.4", output: 1_000_000)), 0.50, "subq savant output")

// Claude Sonnet 5.5: input 2, cache read 0.1, 5m write 2.5, 1h write 4, output 10.
near(cost(makeEntry("claude-sonnet-5-5", input: 1_000_000)), 2.0, "sonnet input")
near(cost(makeEntry("claude-sonnet-5-5", cacheRead: 1_000_000)), 0.1, "sonnet cache read")
near(cost(makeEntry("claude-sonnet-5-5", write5m: 1_000_000)), 2.5, "sonnet 5m write")
near(cost(makeEntry("claude-sonnet-5-5", write1h: 1_000_000)), 4.0, "sonnet 1h write")
near(cost(makeEntry("claude-sonnet-5-5", output: 1_000_000)), 10.0, "sonnet output")
near(cost(makeEntry("claude-opus-5-5-20261101", input: 1_000_000)), 4.0, "dated variant uses same price")
near(cost(makeEntry("claude-opus-5-5[1m]", input: 1_000_000)), 4.0, "tagged variant uses same price")

// Claude Opus 5.5 fast: every component is 2x base (input 4, 5m write 5, output 20).
near(cost(makeEntry("claude-opus-5-5", input: 1_000_000, fast: true)), 8.0, "opus fast input")
near(cost(makeEntry("claude-opus-5-5", cacheRead: 1_000_000, fast: true)), 0.4, "opus fast cache read")
near(cost(makeEntry("claude-opus-5-5", write5m: 1_000_000, fast: true)), 10.0, "opus fast 5m write")
near(cost(makeEntry("claude-opus-5-5", output: 1_000_000, fast: true)), 40.0, "opus fast output")
near(cost(makeEntry("claude-opus-5-5", input: 1_000_000)), 4.0, "opus normal input")

// Long-context threshold uses the whole prompt (input + cache read + cache writes).
near(cost(makeEntry("gemini-3.1-pro-preview", input: 200_000)), 0.40, "gemini below long-context")
near(cost(makeEntry("gemini-3.1-pro-preview", input: 200_001)), 0.800004, "gemini above long-context")
near(cost(makeEntry("gemini-3.1-pro-preview", input: 190_001, cacheRead: 10_000)), 0.764004, "gemini prompt includes cache read")
near(cost(makeEntry("gemini-3.1-pro-preview", input: 100_000, write5m: 150_000)), 1.0, "gemini prompt includes cache write")
near(cost(makeEntry("gpt-6.2-sol", input: 272_000)), 0.544, "gpt low context")
near(cost(makeEntry("gpt-6.2-sol", input: 272_001)), 1.088004, "gpt high context")

// Unknown duration cache writes keep the conservative unpriced guard; missing cacheRead price too.
expect(cost(makeEntry("claude-sonnet-5-5", unspecified: 10)) == nil, "unspecified cache write must stay unpriced")
expect(cost(makeEntry("deepseek-v4.1-flash", cacheRead: 10)) != nil, "deepseek has a cache-read price")
expect(cost(makeEntry("claude-sonnet-9-9", input: 100)) == nil, "unpriced model has no cost")
expect(cost(makeEntry("unknown", input: 100)) == nil, "unknown model has no cost")
// Even a price row for the codename itself must not bill it: the model behind it isn't public.
var stealthPriced = prices
stealthPriced["big-pickle"] = Price(input: 1, output: 2)
expect(Pricing.cost(makeEntry("big-pickle", input: 100, output: 100), table: stealthPriced) == nil,
       "codename stays unpriced even with a price row")
expect(cost(makeEntry("iceman-free", input: 100)) == nil, "iceman-free has no cost")
var noCacheRead = prices
noCacheRead["claude-sonnet-5-5"]?.cacheRead = nil
expect(Pricing.cost(makeEntry("claude-sonnet-5-5", input: 100), table: noCacheRead) != nil,
       "zero cache read can be priced without a cache-read rate")
expect(Pricing.cost(makeEntry("claude-sonnet-5-5", cacheRead: 1), table: noCacheRead) == nil,
       "cache read without a cache-read rate must stay unpriced")

// MARK: - Scanner: synthetic OpenCode database

let root = FileManager.default.temporaryDirectory.appendingPathComponent("opencode-suite-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let dbURL = root.appendingPathComponent("opencode.db")
try makeSchema(dbURL)
func sql(_ statement: String) throws {
    try executeSQL(at: dbURL, statement)
}
func place(_ id: String, _ session: String, _ type: String, _ ms: Int64, _ json: String) throws {
    try sql("INSERT OR REPLACE INTO session_message VALUES ('\(id)', '\(session)', '\(type)', \(ms), '\(json)');")
}

let base = Int64(baseDate.timeIntervalSince1970 * 1_000)
let forkTime = base + 1_000
try sql("INSERT INTO session_v2 VALUES ('ses_parent', NULL, 0);")
try sql("INSERT INTO session_v2 VALUES ('ses_fork', 'ses_parent', \(forkTime));")

// Normal reply, reasoning included in output, cache read and write separated.
try place("m_normal", "ses_parent", "assistant", base,
          reply(model: "deepseek-v4.1-flash-free", input: 100, output: 20, reasoning: 5, read: 30, write: 0))
// Non-assistant, unfinished, zero-token, invalid-date and fork copies must stay out.
try place("m_user", "ses_parent", "user", base + 10, "{}")
try place("m_live", "ses_parent", "assistant", base + 20,
          reply(model: "deepseek-v4.1-flash-free", input: 9, output: 9, completed: false))
try place("m_zero", "ses_parent", "assistant", base + 30,
          reply(model: "claude-sonnet-5-5", input: 0, output: 0))
try place("m_epoch", "ses_parent", "assistant", 1,
          reply(model: "claude-sonnet-5-5", input: 999, output: 1))
try place("m_fork_copy", "ses_fork", "assistant", base,
          reply(model: "deepseek-v4.1-flash-free", input: 100, output: 20, reasoning: 5, read: 30))
try place("m_fork_new", "ses_fork", "assistant", forkTime + 1_000,
          reply(model: "claude-sonnet-5-5", provider: "github-copilot", input: 200, output: 20, read: 50, write: 40))

// Cross-provider normalization inside the same database: OpenRouter fast, OpenAI -fast guard,
// stealth codename, Bedrock wrapper, Google date-free alias, unreadable model name.
try place("m_or_fast", "ses_parent", "assistant", base + 4_000,
          reply(model: "anthropic/claude-opus-5.5-fast", provider: "openrouter", input: 10, output: 5, write: 10))
try place("m_gpt_fast", "ses_parent", "assistant", base + 5_000,
          reply(model: "gpt-6.2-sol-fast", provider: "openai", input: 10, output: 10))
try place("m_stealth", "ses_parent", "assistant", base + 6_000,
          reply(model: "big-pickle", input: 30, output: 10))
try place("m_bedrock", "ses_parent", "assistant", base + 7_000,
          reply(model: "us.anthropic.claude-sonnet-5-5-v1:0", provider: "amazon-bedrock", input: 1_000, output: 100))
try place("m_vertex", "ses_parent", "assistant", base + 8_000,
          reply(model: "gemini-3.1-pro@default", provider: "google-vertex", input: 1_000, output: 10))
try place("m_badname", "ses_parent", "assistant", base + 9_000,
          reply(model: "not a model id", input: 5, output: 5))
// A message that streams: first seen without completion, later completed under the same ID.
try place("m_stream", "ses_parent", "assistant", base + 10_000,
          reply(model: "claude-haiku-5-5", input: 10, output: 5, completed: false))

let scanner = OpenCodeScanner(databaseURL: dbURL, prices: prices)
let first = scanner.scan()
let expectedFirst: Set<String> = ["opencode:m_normal", "opencode:m_fork_new", "opencode:m_or_fast",
                                  "opencode:m_gpt_fast", "opencode:m_stealth", "opencode:m_bedrock",
                                  "opencode:m_vertex", "opencode:m_badname"]
expect(Set(first.keys) == expectedFirst, "first scan keys: \(first.keys.sorted())")
expect(first["opencode:m_normal"]?.model == "deepseek-v4.1-flash", "free route normalization")
expect(first["opencode:m_normal"]?.totalTokens == 155, "reasoning added to output")
expect(first["opencode:m_normal"]?.output == 25, "output includes reasoning")
expect(first["opencode:m_normal"]?.account == "opencode", "OpenCode account")
expect(first["opencode:m_fork_new"]?.model == "claude-sonnet-5-5", "Copilot dotted normalization")
expect(first["opencode:m_fork_new"]?.cacheWrite5m == 40 && first["opencode:m_fork_new"]?.cacheWrite1h == 0,
       "OpenCode cache write is 5m")
expect(first["opencode:m_fork_new"]?.cacheWriteUnspecified == nil, "no unspecified cache writes")
expect(first["opencode:m_or_fast"]?.model == "claude-opus-5-5" && first["opencode:m_or_fast"]?.fast == true,
       "OpenRouter fast variant")
expect(first["opencode:m_gpt_fast"]?.model == "gpt-6.2-sol-fast" && first["opencode:m_gpt_fast"]?.fast == false,
       "guarded -fast variant stays unpriced")
expect(first["opencode:m_stealth"]?.model == "big-pickle" && first["opencode:m_stealth"]?.totalTokens == 40,
       "stealth codename keeps its name with tokens kept")
expect(first["opencode:m_bedrock"]?.model == "claude-sonnet-5-5", "Bedrock wrapper")
expect(first["opencode:m_vertex"]?.model == "gemini-3.1-pro-preview", "Vertex tag and alias")
expect(first["opencode:m_badname"]?.model == "unknown" && first["opencode:m_badname"]?.totalTokens == 10,
       "unreadable model id becomes unknown with tokens kept")
expect(first["opencode:m_live"] == nil && first["opencode:m_zero"] == nil, "unfinished/empty replies skipped")
expect(first["opencode:m_epoch"] == nil, "out-of-range dates skipped")
expect(first["opencode:m_fork_copy"] == nil, "fork copy before boundary skipped")
expect(first["opencode:m_user"] == nil, "user message skipped")

// Finish the streaming reply; the same message ID grows in place.
try place("m_stream", "ses_parent", "assistant", base + 10_000,
          reply(model: "claude-haiku-5-5", input: 12, output: 8))
try place("m_new", "ses_parent", "assistant", base + 11_000,
          reply(model: "deepseek-v4.1-flash-free", input: 1, output: 1))
let second = scanner.scan()
expect(second.count == first.count + 2, "second scan should add streamed and new replies")
expect(second["opencode:m_stream"]?.totalTokens == 20 && second["opencode:m_stream"]?.model == "claude-haiku-5-5",
       "streamed reply updates in place")
expect(second["opencode:m_new"]?.totalTokens == 2, "new reply after rescan")
expect(second["opencode:m_normal"]?.totalTokens == 155, "earlier reply kept")

// Independent totals over the scanner result (10 replies: m_normal, m_fork_new, m_or_fast, m_gpt_fast,
// m_stealth, m_bedrock, m_vertex, m_badname, m_stream, m_new).
let period = second.values.reduce(into: (tokens: 0, unpriced: 0, cost: 0.0)) { acc, entry in
    acc.tokens += entry.totalTokens
    if let c = Pricing.cost(entry, table: prices) { acc.cost += c } else { acc.unpriced += entry.totalTokens }
}
let normalCost = (100 * 0.3 + 30 * 0.006 + 25 * 1.2) / 1_000_000
let sonnetCost = (200 * 2.0 + 50 * 0.1 + 40 * 2.5 + 20 * 10.0) / 1_000_000
let opusFastCost = (10 * 4.0 * 2 + 10 * 5.0 * 2 + 5 * 20.0 * 2) / 1_000_000
let bedrockCost = (1_000 * 2.0 + 100 * 10.0) / 1_000_000
let vertexCost = (1_000 * 2.0 + 10 * 12.0) / 1_000_000
let haikuCost = (12 * 0.1 + 8 * 0.5) / 1_000_000
let newDeepseekCost = (1 * 0.3 + 1 * 1.2) / 1_000_000
let totalCost = normalCost + sonnetCost + opusFastCost + bedrockCost + vertexCost + haikuCost + newDeepseekCost
expect(abs(period.cost - totalCost) < 1e-12, "scanner total cost mismatch: \(period.cost) vs \(totalCost)")
expect(period.tokens == 2_692, "scanner total tokens: \(period.tokens)")
expect(period.unpriced == 70, "unpriced tokens: \(period.unpriced)")

// MARK: - Scanner edge cases: forks, bad rows, clamped counts and watermark

let edgeURL = root.appendingPathComponent("edge.db")
try makeSchema(edgeURL)
let edgeBase = base + 100_000
try executeSQL(at: edgeURL, "INSERT INTO session_v2 VALUES ('ses_a', NULL, 0);")
try executeSQL(at: edgeURL, "INSERT INTO session_v2 VALUES ('ses_child', NULL, 0);")
try executeSQL(at: edgeURL, "INSERT INTO session_v2 VALUES ('ses_fork', 'ses_a', \(edgeBase + 1_000));")
try executeSQL(at: edgeURL, "INSERT INTO session_v2 VALUES ('ses_nested', 'ses_fork', \(edgeBase + 5_000));")

func placeEdge(_ id: String, _ session: String, _ ms: Int64, _ json: String, type: String = "assistant") throws {
    try put(edgeURL, id: id, session: session, ms: ms, json: json, type: type)
}
try placeEdge("edge_root", "ses_a", edgeBase, reply(model: "deepseek-v4.1-flash-free", input: 10, output: 1))
try placeEdge("edge_child", "ses_child", edgeBase + 100, reply(model: "deepseek-v4.1-flash-free", input: 10))
try placeEdge("edge_fork_copy", "ses_fork", edgeBase, reply(model: "deepseek-v4.1-flash-free", input: 99))
try placeEdge("edge_fork_boundary", "ses_fork", edgeBase + 1_000,
              reply(model: "deepseek-v4.1-flash-free", input: 5))
try placeEdge("edge_fork_new", "ses_fork", edgeBase + 1_001,
              reply(model: "deepseek-v4.1-flash-free", input: 6))
try placeEdge("edge_nested_copy", "ses_nested", edgeBase + 4_000,
              reply(model: "deepseek-v4.1-flash-free", input: 98))
try placeEdge("edge_nested_new", "ses_nested", edgeBase + 5_001,
              reply(model: "deepseek-v4.1-flash-free", input: 7))
try placeEdge("edge_orphan", "missing_session", edgeBase + 6_000,
              reply(model: "deepseek-v4.1-flash-free", input: 97))
try placeEdge("bad id", "ses_a", edgeBase + 7_000, reply(model: "deepseek-v4.1-flash-free", input: 96))
let longID = String(repeating: "L", count: 161)
try placeEdge(longID, "ses_a", edgeBase + 7_001, reply(model: "deepseek-v4.1-flash-free", input: 95))
try placeEdge("A_b-c.d:e", "ses_a", edgeBase + 7_002, reply(model: "deepseek-v4.1-flash-free", input: 8))
// Malformed JSON must be skipped without aborting the statement or blocking later rows.
try placeEdge("edge_malformed", "ses_a", edgeBase + 8_000, "not json")
try placeEdge("edge_after_malformed", "ses_a", edgeBase + 8_001,
              reply(model: "deepseek-v4.1-flash-free", input: 9))
try placeEdge("edge_jsonarray", "ses_a", edgeBase + 8_100, "[]")
try placeEdge("edge_jsonstring", "ses_a", edgeBase + 8_101, "\"hello\"")
try placeEdge("edge_emptyobject", "ses_a", edgeBase + 8_102, "{}")
try placeEdge("edge_negative_only", "ses_a", edgeBase + 8_200,
              reply(model: "deepseek-v4.1-flash-free", input: -5, output: -4, reasoning: -3, read: -2, write: -1))
try placeEdge("edge_negative_mix", "ses_a", edgeBase + 8_201,
              reply(model: "deepseek-v4.1-flash-free", input: 10, output: -5))
try placeEdge("edge_cacheonly", "ses_a", edgeBase + 8_202,
              reply(model: "deepseek-v4.1-flash-free", input: 0, write: 7))
try placeEdge("edge_nullmodel", "ses_a", edgeBase + 8_203,
              #"{"model":{"id":null},"time":{"completed":1},"tokens":{"input":3,"output":0,"reasoning":0,"cache":{"read":0,"write":0}}}"#)
try placeEdge("edge_missingtokens", "ses_a", edgeBase + 8_204,
              #"{"model":{"id":"deepseek-v4.1-flash-free"},"time":{"completed":1}}"#)
try placeEdge("edge_completed_zero", "ses_a", edgeBase + 8_205,
              #"{"model":{"id":"deepseek-v4.1-flash-free"},"time":{"completed":0},"tokens":{"input":4,"output":0,"reasoning":0,"cache":{"read":0,"write":0}}}"#)
let futureMs = Int64(Date().addingTimeInterval(2 * 86_400).timeIntervalSince1970 * 1_000)
try placeEdge("edge_future", "ses_a", futureMs, reply(model: "deepseek-v4.1-flash-free", input: 94))
try placeEdge("bad id high", "ses_a", edgeBase + 9_000, reply(model: "deepseek-v4.1-flash-free", input: 93))
try placeEdge("edge_after_badid", "ses_a", edgeBase + 9_001,
              reply(model: "deepseek-v4.1-flash-free", input: 11))

let edgeScanner = OpenCodeScanner(databaseURL: edgeURL, prices: prices)
let edgeFirst = edgeScanner.scan()
let expectedEdge: Set<String> = ["opencode:edge_root", "opencode:edge_child", "opencode:edge_fork_boundary",
                                 "opencode:edge_fork_new", "opencode:edge_nested_new", "opencode:A_b-c.d:e",
                                 "opencode:edge_after_malformed", "opencode:edge_negative_mix",
                                 "opencode:edge_cacheonly", "opencode:edge_nullmodel",
                                 "opencode:edge_completed_zero", "opencode:edge_after_badid"]
expect(Set(edgeFirst.keys) == expectedEdge, "edge scan keys: \(edgeFirst.keys.sorted())")
expect(edgeFirst["opencode:edge_root"]?.totalTokens == 11, "root reply")
expect(edgeFirst["opencode:edge_child"]?.totalTokens == 10, "non-fork session counted")
expect(edgeFirst["opencode:edge_fork_copy"] == nil, "fork copy skipped")
expect(edgeFirst["opencode:edge_nested_copy"] == nil, "nested fork copy skipped")
expect(edgeFirst["opencode:edge_fork_boundary"]?.totalTokens == 5, "reply exactly at fork boundary counted")
expect(edgeFirst["opencode:edge_nested_new"]?.totalTokens == 7, "nested fork new reply counted")
expect(edgeFirst["opencode:edge_after_malformed"]?.totalTokens == 9, "malformed JSON did not abort scan")
expect(edgeFirst["opencode:edge_negative_only"] == nil, "all-negative counts are empty")
expect(edgeFirst["opencode:edge_negative_mix"]?.totalTokens == 10
       && edgeFirst["opencode:edge_negative_mix"]?.output == 0, "negative components clamp to zero")
expect(edgeFirst["opencode:edge_cacheonly"]?.cacheWrite5m == 7
       && edgeFirst["opencode:edge_cacheonly"]?.totalTokens == 7, "cache-only reply counted at 5m")
expect(edgeFirst["opencode:edge_nullmodel"]?.model == "unknown"
       && edgeFirst["opencode:edge_nullmodel"]?.totalTokens == 3, "missing model becomes unknown")
expect(edgeFirst["opencode:edge_completed_zero"]?.totalTokens == 4, "completed timestamp 0 counts")
expect(edgeFirst["opencode:edge_future"] == nil, "out-of-range future date skipped")
expect(edgeFirst["opencode:edge_after_badid"]?.totalTokens == 11, "bad ID did not block later reply")
expect(edgeFirst.values.reduce(0) { $0 + $1.totalTokens } == 91, "edge token total")
// A skipped future row must not advance the watermark and hide a later older reply.
try placeEdge("edge_late", "ses_a", edgeBase + 9_002, reply(model: "deepseek-v4.1-flash-free", input: 12))
let edgeSecond = edgeScanner.scan()
expect(edgeSecond.count == edgeFirst.count + 1 && edgeSecond["opencode:edge_late"]?.totalTokens == 12,
       "row inserted after a skipped future row should still be read")
expect(edgeSecond.values.reduce(0) { $0 + $1.totalTokens } == 103, "edge second token total")

// MARK: - Scanner updates, missing database, retention and WAL reads

let streamURL = root.appendingPathComponent("stream.db")
try makeSchema(streamURL)
try executeSQL(at: streamURL, "INSERT INTO session_v2 VALUES ('ses_s', NULL, 0);")
try put(streamURL, id: "s_grow", session: "ses_s", ms: base + 100,
        json: reply(model: "deepseek-v4.1-flash-free", input: 10, output: 5))
try put(streamURL, id: "s_shrink", session: "ses_s", ms: base + 200,
        json: reply(model: "deepseek-v4.1-flash-free", input: 20, output: 10))
try put(streamURL, id: "s_unknown_to_known", session: "ses_s", ms: base + 300,
        json: reply(model: "not a model id", input: 10))
try put(streamURL, id: "s_known_to_unknown", session: "ses_s", ms: base + 400,
        json: reply(model: "deepseek-v4.1-flash-free", input: 11))
let streamScanner = OpenCodeScanner(databaseURL: streamURL, prices: prices)
let streamFirst = streamScanner.scan()
expect(streamFirst.count == 4, "stream initial replies")
expect(streamFirst["opencode:s_unknown_to_known"]?.model == "unknown", "bad model initially unknown")
try put(streamURL, id: "s_grow", session: "ses_s", ms: base + 100,
        json: reply(model: "deepseek-v4.1-flash-free", input: 20, output: 10))
try put(streamURL, id: "s_shrink", session: "ses_s", ms: base + 200,
        json: reply(model: "deepseek-v4.1-flash-free", input: 5, output: 1))
try put(streamURL, id: "s_unknown_to_known", session: "ses_s", ms: base + 300,
        json: reply(model: "deepseek-v4.1-flash-free", input: 10))
try put(streamURL, id: "s_known_to_unknown", session: "ses_s", ms: base + 400,
        json: reply(model: "bad name", input: 11))
let streamSecond = streamScanner.scan()
expect(streamSecond.count == 4, "stream replies stayed four")
expect(streamSecond["opencode:s_grow"]?.totalTokens == 30, "completed reply grew in place")
expect(streamSecond["opencode:s_shrink"]?.totalTokens == 30, "shrunken count kept the larger reading")
expect(streamSecond["opencode:s_unknown_to_known"]?.model == "deepseek-v4.1-flash",
       "known model replaces earlier unknown at same tokens")
expect(streamSecond["opencode:s_known_to_unknown"]?.model == "deepseek-v4.1-flash",
       "known model not replaced by unknown at same tokens")
// The in-memory reader keeps its history if the database disappears.
try FileManager.default.removeItem(at: streamURL)
let streamThird = streamScanner.scan()
expect(streamThird == streamSecond, "reader should retain entries after database removal")

let lateURL = root.appendingPathComponent("late.db")
let lateScanner = OpenCodeScanner(databaseURL: lateURL, prices: prices)
expect(lateScanner.scan().isEmpty, "missing database should scan empty")
try makeSchema(lateURL)
try executeSQL(at: lateURL, "INSERT INTO session_v2 VALUES ('ses_late', NULL, 0);")
try put(lateURL, id: "late_row", session: "ses_late", ms: base + 500,
        json: reply(model: "deepseek-v4.1-flash-free", input: 13, output: 2))
let late = lateScanner.scan()
expect(late.count == 1 && late["opencode:late_row"]?.totalTokens == 15, "database appearing later is read")

let walURL = root.appendingPathComponent("wal.db")
let walWriter = try openDB(walURL)
defer { sqlite3_close(walWriter) }
try exec(walWriter, "PRAGMA journal_mode=WAL;")
try exec(walWriter, """
    CREATE TABLE session_v2 (id text PRIMARY KEY, fork_session_id text, time_created integer NOT NULL);
    CREATE TABLE session_message (id text PRIMARY KEY, session_id text NOT NULL, type text NOT NULL,
                                  time_created integer NOT NULL, data text NOT NULL);
    INSERT INTO session_v2 VALUES ('ses_wal', NULL, 0);
    """)
try exec(walWriter, """
    INSERT INTO session_message VALUES ('wal_committed', 'ses_wal', 'assistant', \(base + 600),
      \(quoteSQL(reply(model: "deepseek-v4.1-flash-free", input: 14, output: 1))));
    """)
let walScanner = OpenCodeScanner(databaseURL: walURL, prices: prices)
let walFirst = walScanner.scan()
expect(walFirst.count == 1 && walFirst["opencode:wal_committed"]?.totalTokens == 15,
       "committed reply in WAL should be visible read-only")
try exec(walWriter, """
    BEGIN;
    INSERT INTO session_message VALUES ('wal_uncommitted', 'ses_wal', 'assistant', \(base + 601),
      \(quoteSQL(reply(model: "deepseek-v4.1-flash-free", input: 99))));
    """)
let walSecond = walScanner.scan()
expect(walSecond.count == 1 && walSecond["opencode:wal_uncommitted"] == nil,
       "uncommitted WAL row must not be visible")
try exec(walWriter, "ROLLBACK;")

expect(walScanner.isCurrent(prices: prices), "an unchanged WAL should be reusable")
expect(!walScanner.isCurrent(prices: [:]), "a price change must invalidate model normalization")
try exec(walWriter, """
    INSERT INTO session_message VALUES ('after_commit', 'ses_wal', 'assistant', \(base + 602),
      \(quoteSQL(reply(model: "deepseek-v4.1-flash-free", input: 27))));
    """)
expect(!walScanner.isCurrent(prices: prices), "a WAL-only commit must invalidate the snapshot")
expect(walScanner.scan()["opencode:after_commit"] != nil, "a WAL-only commit should appear on refresh")
expect(walScanner.isCurrent(prices: prices), "the committed snapshot should be reusable")

// MARK: - Saved entries

let encoder = JSONEncoder()
let decoder = JSONDecoder()
func roundTrip(_ entry: UsageEntry) throws -> UsageEntry {
    try decoder.decode(UsageEntry.self, from: encoder.encode(entry))
}
let savedStealth = try roundTrip(makeEntry("big-pickle", input: 10, output: 5))
expect(savedStealth.model == "big-pickle", "saved OpenCode codename keeps its name")
let savedPrefixedStealth = try roundTrip(makeEntry("opencode/Cat-Jam-Free", input: 10))
expect(savedPrefixedStealth.model == "cat-jam-free", "saved prefixed codename loads as the codename")
let savedStealthFastVariant = try roundTrip(makeEntry("big-pickle@default-fast", input: 10))
expect(savedStealthFastVariant.model == "big-pickle", "saved tagged codename loads as the codename")
let savedClaude = try roundTrip(UsageEntry(date: baseDate, provider: .claude, account: "claude-code#1",
                                           model: "big-pickle", input: 10, cacheRead: 0, cacheWrite5m: 0,
                                           cacheWrite1h: 0, output: 5, fast: false))
expect(savedClaude.model == "big-pickle", "codename handling must only apply to OpenCode")
let savedNormal = try roundTrip(makeEntry("claude-sonnet-5-5", input: 1))
expect(savedNormal.model == "claude-sonnet-5-5", "normal saved model unchanged")
let savedUnknown = try roundTrip(makeEntry("unknown", input: 1))
expect(savedUnknown.model == "unknown", "unknown stays unknown")

// Model breakdown hiding: unknown always hidden; codenames hidden unless the opt-in is on.
let breakdownStealth = makeEntry("iceman-free", input: 10)
let breakdownUnknown = makeEntry("unknown", input: 10)
let breakdownNamed = makeEntry("deepseek-v4.1-flash", input: 10)
let breakdownOther = UsageEntry(date: baseDate, provider: .claude, account: "claude-code#1",
                                model: "big-pickle", input: 10, cacheRead: 0, cacheWrite5m: 0,
                                cacheWrite1h: 0, output: 0, fast: false)
UserDefaults.standard.removeObject(forKey: ModelBreakdown.showsStealthNamesKey)
expect(ModelBreakdown.hides(breakdownStealth), "codename hidden by default")
expect(ModelBreakdown.hides(breakdownUnknown), "unknown hidden by default")
expect(!ModelBreakdown.hides(breakdownNamed), "named model shown by default")
expect(!ModelBreakdown.hides(breakdownOther), "codename hiding is OpenCode-only")
UserDefaults.standard.set(true, forKey: ModelBreakdown.showsStealthNamesKey)
expect(!ModelBreakdown.hides(breakdownStealth), "codename shown when opted in")
expect(ModelBreakdown.hides(breakdownUnknown), "unknown hidden even when opted in")
UserDefaults.standard.removeObject(forKey: ModelBreakdown.showsStealthNamesKey)

// MARK: - Real database audit (read-only; skipped when absent)

let realDB = realHome.appendingPathComponent(".local/share/opencode/opencode.db")
if FileManager.default.isReadableFile(atPath: realDB.path) {
    // Independent SQL view of the live database: same filter, only numeric/token fields and model IDs.
    struct AuditRow { var model: String?; var tokens: Int }
    var expected: [String: AuditRow] = [:]
    let readDB = try openReadOnlyDB(realDB)
    defer { sqlite3_close(readDB) }
    sqlite3_busy_timeout(readDB, 1_500)
    let query = """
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
        ORDER BY m.time_created
        """
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(readDB, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
        fatalError("OpenCode check failed: real database query could not be prepared")
    }
    defer { sqlite3_finalize(stmt) }
    func columnCount(_ index: Int32) -> Int {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return 0 }
        return Int(min(max(sqlite3_column_int64(stmt, index), 0), 1 << 40))
    }
    while sqlite3_step(stmt) == SQLITE_ROW {
        guard let rawID = sqlite3_column_text(stmt, 0) else { continue }
        let id = String(cString: rawID)
        guard (1...160).contains(id.utf8.count),
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.:".contains($0)) }) else { continue }
        let ms = sqlite3_column_int64(stmt, 1)
        guard ms >= 0, validLogDate(Date(timeIntervalSince1970: Double(ms) / 1_000)) != nil else { continue }
        let model = sqlite3_column_text(stmt, 2).map { String(cString: $0) }
        let tokens = columnCount(3) + columnCount(4) + columnCount(5) + columnCount(6) + columnCount(7)
        guard tokens > 0 else { continue }
        expected[id] = AuditRow(model: model, tokens: tokens)
    }

    let realScanner = OpenCodeScanner(databaseURL: realDB, prices: prices)
    let real = realScanner.scan()
    expect(!real.isEmpty, "local OpenCode database returned no replies")
    expect(real.count >= expected.count, "scanner saw fewer replies than independent SQL: \(real.count) < \(expected.count)")
    for (id, row) in expected {
        let key = "opencode:\(id)"
        guard let entry = real[key] else { fatalError("OpenCode check failed: SQL row \(key) missing from scanner") }
        expect(entry.totalTokens >= row.tokens,
               "\(key): scanner tokens \(entry.totalTokens) < SQL \(row.tokens) for a live row")
        if let rawModel = row.model, OpenCodeScanner.isStealthModel(rawModel) {
            expect(entry.model == OpenCodeScanner.stealthName(rawModel),
                   "\(key): stealth codename should keep its name, got \(entry.model)")
        }
    }
    for (key, entry) in real {
        expect(key.hasPrefix("opencode:"), "unexpected key \(key)")
        expect(entry.provider == .opencode, "unexpected provider in OpenCode scan")
        expect(entry.account == "opencode", "unexpected account in OpenCode scan")
        expect(entry.cacheWriteUnspecified == nil, "OpenCode entry has unspecified cache write")
        expect(entry.cacheWrite1h == 0, "OpenCode entry has 1h cache write")
        expect(entry.totalTokens > 0, "zero-token entry")
        expect(entry.input >= 0 && entry.cacheRead >= 0 && entry.cacheWrite5m >= 0 && entry.output >= 0,
               "negative token field in \(key)")
        expect(!entry.model.isEmpty, "empty model name")
        if OpenCodeScanner.isStealthModel(entry.model) {
            expect(Pricing.cost(entry, table: prices) == nil, "stealth codename must stay unpriced: \(key)")
        }
        if let c = Pricing.cost(entry, table: prices) { expect(c.isFinite && c >= 0, "invalid cost for \(key)") }
    }
    print("Real OpenCode database: \(real.count) replies, \(real.values.reduce(0) { $0 + $1.totalTokens }) tokens, models: \(Set(real.values.map(\.model)).sorted()) (independent SQL rows: \(expected.count))")
}

print("OpenCode suite passed: normalization, stealth codenames, pricing, scanner filtering/forks/malformed rows, streaming updates, WAL reads, saved entries and local database audit.")
