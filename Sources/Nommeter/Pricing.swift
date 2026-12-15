import Foundation

/// USD per 1M tokens, Standard tier.
struct Price: Codable, Equatable {
    var input: Double
    var cacheRead: Double?
    var cacheWrite5m: Double?
    var cacheWrite1h: Double?
    var output: Double
    var fastMultiplier: Double?
    /// Requests whose prompt (input incl. cached) exceeds this many tokens are billed at the
    /// long-context rate: input-side prices x longContextInputMultiplier, output x longContextOutputMultiplier.
    var longContextAbove: Int?
    var longContextInputMultiplier: Double?
    var longContextOutputMultiplier: Double?
    /// Later matching bands take precedence. Dates are UTC instants and prompt thresholds are inclusive.
    var bands: [Band]?

    struct Band: Codable, Equatable {
        var minimumPrompt: Int?
        var effectiveFrom: Date?
        var input: Double
        var cacheRead: Double?
        var output: Double

        var isValid: Bool {
            (minimumPrompt != nil || effectiveFrom != nil) && (minimumPrompt ?? 0) >= 0
                && ([input, output] + [cacheRead].compactMap { $0 }).allSatisfy { $0.isFinite && $0 >= 0 }
        }
    }

    /// Every number present is finite and not negative; multipliers are positive.
    var isValid: Bool {
        let amounts = [input, output] + [cacheRead, cacheWrite5m, cacheWrite1h].compactMap { $0 }
        let multipliers = [fastMultiplier, longContextInputMultiplier, longContextOutputMultiplier].compactMap { $0 }
        return amounts.allSatisfy { $0.isFinite && $0 >= 0 } && multipliers.allSatisfy { $0.isFinite && $0 > 0 }
            && (longContextAbove ?? 0) >= 0 && (bands ?? []).allSatisfy(\.isValid)
    }
}

enum TokenKind: String, CaseIterable {
    case input = "Uncached input"
    case cacheRead = "Cache read"
    case cacheWrite5m = "Cache write · 5 min"
    case cacheWrite1h = "Cache write · 1 hour"
    case cacheWriteUnspecified = "Cache write"
    case output = "Output"

    /// A short name for chart axes, where the full names don't fit at the window's minimum width.
    var axisName: String {
        switch self {
        case .input: "Uncached"
        case .cacheRead: "Cache read"
        case .cacheWrite5m: "Write 5m"
        case .cacheWrite1h: "Write 1h"
        case .cacheWriteUnspecified: "Cache write"
        case .output: "Output"
        }
    }

    func tokens(in entry: UsageEntry) -> Int {
        switch self {
        case .input: entry.input
        case .cacheRead: entry.cacheRead
        case .cacheWrite5m: entry.cacheWrite5m
        case .cacheWrite1h: entry.cacheWrite1h
        case .cacheWriteUnspecified: entry.cacheWriteUnspecified ?? 0
        case .output: entry.output
        }
    }
}

/// A price file: the one bundled with the app (Resources/prices.json), a downloaded update (opt-in online sync),
/// or the user's own prices. The user's file may also be a bare `{ "model": { … } }` map.
/// One model's bad entry leaves out only that model.
struct PriceTable {
    var updated: String?             // yyyy-MM-dd
    var models: [String: Price] = [:]
    var problems: [String] = []

    init(data: Data, name: String) throws {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let root = object as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        let entries: [String: Any]
        if let models = root["models"] {
            guard let models = models as? [String: Any] else {
                problems.append(AppLanguage.current.format("“models” in %@ isn't an object, so none of its prices are used.", name))
                return
            }
            entries = models
            updated = root["updated"] as? String
        } else {
            entries = root
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for (model, value) in entries {
            do {
                guard let fields = value as? [String: Any], fields["cacheRead"] != nil else {
                    throw CocoaError(.coderInvalidValue)
                }
                let price = try decoder.decode(Price.self, from: JSONSerialization.data(withJSONObject: fields))
                guard price.isValid else { throw CocoaError(.coderInvalidValue) }
                models[model] = price
            } catch {
                problems.append(AppLanguage.current.format("Left out the price of %@ in %@: a number is missing, negative or not finite.", model, name))
            }
        }
    }
}

enum Pricing {
    /// The table that ships with the app. Debug builds outside an app bundle (Xcode, `swift run`) read it
    /// from the source tree; other ad hoc builds can point NOMMETER_PRICES at it.
    static var bundledURL: URL? {
        if let url = Bundle.main.url(forResource: "prices", withExtension: "json") { return url }
        if let path = ProcessInfo.processInfo.environment["NOMMETER_PRICES"] { return URL(fileURLWithPath: path) }
        #if DEBUG
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/prices.json").standardizedFileURL
        if FileManager.default.fileExists(atPath: source.path) { return source }
        #endif
        return nil
    }

    private static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nommeter")
    }

    /// A newer table fetched by the community build's opt-in price update (not yet built). Used only when
    /// it is at least as new as the bundled one, so an app update is never undone by an old download.
    static var downloadedURL: URL { support.appendingPathComponent("prices-downloaded.json") }

    /// The user's own prices: Application Support/Nommeter/prices.json. They win over every other table.
    /// The entry "Edit your prices…" puts in a new file to show the format. It is ignored, so it prices nothing.
    static let exampleName = "example-model-name"

    static var overridesURL: URL { support.appendingPathComponent("prices.json") }

    /// The merged table and where its prices came from.
    struct Loaded {
        var table: [String: Price] = [:]
        var updated: String?             // the bundled or downloaded table's date, whichever is used
        var downloaded = false
        var custom: [String] = []        // models priced in the user's file
        var problems: [String] = []      // files that couldn't be read, prices that were left out
    }

    static func load() -> [String: Price] { loadDetailed().table }

    static func loadDetailed(bundled: URL? = bundledURL, downloaded: URL = downloadedURL, overrides: URL = overridesURL) -> Loaded {
        var loaded = Loaded()
        func read(_ url: URL, _ what: String) -> PriceTable? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            do {
                let table = try PriceTable(data: data, name: what)
                loaded.problems += table.problems
                return table
            } catch {
                loaded.problems.append(AppLanguage.current.format("Could not read %@: it isn't valid JSON.", what))
                return nil
            }
        }
        func merge(_ table: PriceTable) -> [String] {
            loaded.table.merge(table.models) { _, new in new }
            return Array(table.models.keys)
        }

        if let url = bundled, let table = read(url, "prices.json (bundled)") {
            _ = merge(table)
            loaded.updated = table.updated
        } else {
            loaded.problems.append(AppLanguage.current.text("The bundled price table is missing, so costs can't be worked out."))
        }
        #if ONLINE
        if let table = read(downloaded, "prices-downloaded.json"),
           let date = table.updated, date >= (loaded.updated ?? "") {
            _ = merge(table)
            loaded.updated = date
            loaded.downloaded = true
        }
        #endif
        if var custom = read(overrides, "prices.json") {
            custom.models[exampleName] = nil
            loaded.custom = merge(custom).sorted()
        }
        return loaded
    }

    /// The table key a model is priced under: its own name, else a known name followed only by a date
    /// ("-20261101", "-2026-11-01") and/or a bracketed tag ("[1m]"). A different model that merely starts the
    /// same way ("claude-opus-5-6" vs "claude-opus-5") is not priced as the older one: it shows as unpriced.
    static func priceKey(for model: String, in table: [String: Price]) -> String? {
        if table[model] != nil { return model }
        return table.keys.filter { model.hasPrefix($0) && isVariantSuffix(model.dropFirst($0.count)) }
            .max { $0.count < $1.count }
    }

    /// "", "-20261101", "-2026-11-01", each optionally followed by one "[...]" tag.
    static func isVariantSuffix(_ rest: Substring) -> Bool {
        var rest = rest
        if rest.hasSuffix("]") {
            guard let open = rest.lastIndex(of: "["), !rest[rest.index(after: open)...].dropLast().contains("]") else { return false }
            rest = rest[..<open]
        }
        guard !rest.isEmpty else { return true }
        let date = Array(rest.dropFirst())
        guard rest.first == "-" else { return false }
        func digits(_ part: ArraySlice<Character>) -> Bool { part.allSatisfy { $0.isASCII && $0.isNumber } }
        if date.count == 8 { return digits(date[...]) }
        if date.count == 10 { return date[4] == "-" && date[7] == "-" && digits(date[0..<4]) && digits(date[5..<7]) && digits(date[8..<10]) }
        return false
    }

    static func price(for model: String, in table: [String: Price]) -> Price? {
        priceKey(for: model, in: table).flatMap { table[$0] }
    }

    static func cost(_ e: UsageEntry, table: [String: Price]) -> Double? {
        components(e, table: table)?.reduce(0, +)
    }

    /// One cost per TokenKind, in declaration order.
    static func components(_ e: UsageEntry, table: [String: Price]) -> [Double]? {
        guard let p = price(for: e.model, in: table) else { return nil }
        return components(e, price: p)
    }

    static func applicablePrice(_ p: Price, for entry: UsageEntry) -> Price? {
        guard let bands = p.bands, !bands.isEmpty else { return p }
        let prompt = entry.input + entry.cacheRead + entry.cacheWriteTokens
        if entry.isDailyTotal {
            // Older ledgers may predate tiered pricing. A folded day is stamped
            // twelve hours after its start. Only use rates certain for every reply.
            let start = entry.date.addingTimeInterval(-12 * 3600)
            for band in bands {
                if let date = band.effectiveFrom, date > start {
                    if date < start.addingTimeInterval(26 * 3600) { return nil }
                    continue
                }
                if let minimum = band.minimumPrompt, minimum > 0, prompt >= minimum, entry.replyCount > 1 {
                    return nil
                }
            }
        }
        guard let band = bands.last(where: {
            prompt >= ($0.minimumPrompt ?? 0) && entry.date >= ($0.effectiveFrom ?? .distantPast)
        }) else { return p }
        var price = p
        price.input = band.input
        price.cacheRead = band.cacheRead
        price.output = band.output
        return price
    }

    /// The long-context and fast-mode factors that apply to one entry at a price.
    static func multipliers(_ e: UsageEntry, _ p: Price) -> (input: Double, output: Double, fast: Double) {
        let prompt = e.input + e.cacheRead + e.cacheWriteTokens
        let long = e.longContext ?? p.longContextAbove.map { prompt > $0 } ?? false
        return (long ? p.longContextInputMultiplier ?? 1 : 1,
                long ? p.longContextOutputMultiplier ?? 1 : 1,
                e.fast ? p.fastMultiplier ?? 1 : 1)
    }

    static func components(_ e: UsageEntry, price: Price) -> [Double]? {
        // The model behind an OpenCode codename isn't public: never bill it, even if a price row appears.
        guard !ModelBreakdown.neverPriced(e) else { return nil }
        guard let p = applicablePrice(price, for: e), e.cacheRead == 0 || p.cacheRead != nil,
              (e.cacheWriteUnspecified ?? 0) == 0 else { return nil }
        let (inputMultiplier, outputMultiplier, fast) = multipliers(e, p)
        let scale = fast / 1_000_000
        return [
            Double(e.input) * p.input * inputMultiplier * scale,
            Double(e.cacheRead) * (p.cacheRead ?? 0) * inputMultiplier * scale,
            Double(e.cacheWrite5m) * (p.cacheWrite5m ?? p.input) * inputMultiplier * scale,
            Double(e.cacheWrite1h) * (p.cacheWrite1h ?? p.input) * inputMultiplier * scale,
            0, // Cache writes without a known duration have no matching rate.
            Double(e.output) * p.output * outputMultiplier * scale,
        ]
    }
}
