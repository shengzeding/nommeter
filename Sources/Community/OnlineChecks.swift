import Foundation

/// Asks GitHub for the newest release and compares its version with this app's. Never downloads or installs.
enum UpdateCheck {
    struct Release: Equatable {
        var version: String
        var page: URL
    }

    enum Failure: Error { case unreadable }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func latest() async throws -> Release {
        let data = try await OnlineClient.get(OnlineEndpoints.releasesURL, accept: "application/vnd.github+json")
        return try parse(data)
    }

    /// GitHub's release JSON: `tag_name` ("v0.2.0") and `html_url`. Untrusted links fall back
    /// to the releases index built from the configured repository.
    static func parse(_ data: Data) throws -> Release {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String, !numbers(tag).isEmpty else { throw Failure.unreadable }
        var page = (object["html_url"] as? String).flatMap(URL.init(string:))
        if !isReleasePage(page) { page = OnlineEndpoints.releasesPage }
        guard let page, isReleasePage(page) else { throw Failure.unreadable }
        return Release(version: tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag, page: page)
    }

    /// Only a page under this repository's own releases on github.com is opened.
    static func isReleasePage(_ url: URL?, repository: String? = OnlineEndpoints.repository) -> Bool {
        guard let url, url.baseURL == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.percentEncodedHost?.lowercased() == "github.com",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil else { return false }

        // Validate the original path, before any browser or URL normalization.
        // Unusual tags (including escaped separators) can use the releases index.
        let path = parts.percentEncodedPath
        guard path.hasPrefix("/"), !path.contains("//"), !path.contains("%"),
              path == url.standardized.path(percentEncoded: true) else { return false }
        let segments = path.split(separator: "/")
        guard segments.count >= 3, segments[2] == "releases",
              segments.allSatisfy({ $0 != "." && $0 != ".." }) else { return false }
        if let repository {
            guard segments.prefix(2).joined(separator: "/").lowercased() == repository.lowercased() else { return false }
        } else {
            // Only an explicitly configured test endpoint may omit the repository.
            guard OnlineEndpoints.releasesURL != nil else { return false }
        }
        return segments.count == 3 || (segments.count == 4 && segments[3] == "latest")
            || (segments.count >= 5 && segments[3] == "tag")
    }

    /// "v1.2.3-beta" → [1, 2, 3]: the leading dot-separated numbers.
    static func numbers(_ version: String) -> [Int] {
        var text = Substring(version)
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        var out: [Int] = []
        for part in text.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = part.prefix { $0.isNumber }
            guard let n = Int(digits) else { break }
            out.append(n)
            if digits.count != part.count { break }
        }
        return out
    }

    /// Whether `candidate` is a later version than `current` (missing parts count as 0).
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = numbers(candidate), b = numbers(current)
        guard !a.isEmpty else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Downloads the price table from the repository. The file is checked as strictly as the bundled one and is
/// saved only when it is newer than every table the app already has; the app falls back to its own table
/// whenever the download is older or missing.
enum PriceUpdate {
    enum Outcome: Equatable { case updated(String), upToDate(String) }
    enum Failure: Error, Equatable { case invalid(String) }

    /// Highest price per million tokens that is still believable.
    static let maxPrice = 1_000.0
    /// Highest believable multiplier (fast mode, long context).
    static let maxMultiplier = 10.0
    /// How far a price may move from the bundled one in a single update.
    static let maxChange = 10.0

    /// `current` is the date of the table in use and `reference` the bundled prices; read them on the main thread.
    static func run(current: String?, reference: [String: Price], now: Date = Date()) async throws -> Outcome {
        let data = try await OnlineClient.get(OnlineEndpoints.pricesURL, accept: "application/json")
        return try install(data, now: now, current: current, reference: reference)
    }

    /// The bundled table, the yardstick for downloaded prices.
    static var bundledPrices: [String: Price] {
        guard let url = Pricing.bundledURL, let data = try? Data(contentsOf: url),
              let table = try? PriceTable(data: data, name: "bundled") else { return [:] }
        return table.models
    }

    static func install(_ data: Data, now: Date = Date(), current: String?, reference: [String: Price] = [:],
                        destination: URL = Pricing.downloadedURL) throws -> Outcome {
        let date = try validate(data, now: now, reference: reference)
        if let current, date <= current { return .upToDate(current) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        return .updated(date)
    }

    private static func checkChange(_ new: Double?, _ old: Double?) throws {
        guard let new, let old, old > 0 else { return }
        guard new > 0, new / old <= maxChange, old / new <= maxChange else {
            throw Failure.invalid("a price changed too much")
        }
    }

    /// The table's date when it is usable as a whole: format 1, a real date not in the future, at least one
    /// model, every model priced above zero and below `maxPrice`, multipliers up to `maxMultiplier`, model
    /// names that can't swallow other models, and no price more than `maxChange` times off the bundled one.
    static func validate(_ data: Data, now: Date = Date(), reference: [String: Price] = [:]) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.invalid("not JSON") }
        guard let version = root["format"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(), version == 1 else {
            throw Failure.invalid("unknown format")
        }
        guard root["currency"] == nil || root["currency"] as? String == "USD" else { throw Failure.invalid("not USD") }
        guard let models = root["models"] as? [String: Any], !models.isEmpty else { throw Failure.invalid("no models") }
        let table: PriceTable
        do { table = try PriceTable(data: data, name: "download") } catch { throw Failure.invalid("not JSON") }
        guard table.problems.isEmpty, table.models.count == models.count else { throw Failure.invalid("a model's price is unusable") }
        for (name, price) in table.models {
            // Names match as prefixes, so a short or odd one would price models it doesn't mean.
            guard name.count >= 3, name.range(of: #"^[a-z0-9][a-z0-9.\-\[\]]*$"#, options: .regularExpression) != nil else {
                throw Failure.invalid("a model name is unusable")
            }
            guard price.input > 0, price.output > 0 else { throw Failure.invalid("a price is zero") }
            let amounts = [price.input, price.output] + [price.cacheRead, price.cacheWrite5m, price.cacheWrite1h].compactMap { $0 }
            guard amounts.allSatisfy({ $0 <= maxPrice }) else { throw Failure.invalid("a price is implausibly high") }
            let multipliers = [price.fastMultiplier, price.longContextInputMultiplier, price.longContextOutputMultiplier].compactMap { $0 }
            guard multipliers.allSatisfy({ $0 >= 1 && $0 <= maxMultiplier }) else { throw Failure.invalid("a multiplier is implausible") }
            if let above = price.longContextAbove, above < 1_000 { throw Failure.invalid("a long-context threshold is too low") }
            // Preserve the bundled prefix check for newly introduced variants.
            let shadowed = reference[name] != nil ? name : reference.keys.filter { name.hasPrefix($0) }.max { $0.count < $1.count }
            let old = shadowed.flatMap { reference[$0] }
            try checkChange(price.input, old?.input)
            try checkChange(price.output, old?.output)
            try checkChange(price.cacheRead, old?.cacheRead)
            try checkChange(price.cacheWrite5m, old?.cacheWrite5m)
            try checkChange(price.cacheWrite1h, old?.cacheWrite1h)
            for band in price.bands ?? [] {
                guard band.input > 0, band.output > 0, band.input <= maxPrice,
                      band.output <= maxPrice, (band.cacheRead ?? 0) <= maxPrice else {
                    throw Failure.invalid("a tier price is out of range")
                }
                let prior = old?.bands?.last {
                    $0.minimumPrompt == band.minimumPrompt && $0.effectiveFrom == band.effectiveFrom
                }
                try checkChange(band.input, prior?.input ?? old?.input)
                try checkChange(band.output, prior?.output ?? old?.output)
                try checkChange(band.cacheRead, prior?.cacheRead ?? old?.cacheRead)
            }
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyy-MM-dd"
        guard let updated = table.updated, let day = format.date(from: updated), format.string(from: day) == updated else {
            throw Failure.invalid("no date")
        }
        guard day <= now.addingTimeInterval(36 * 3600) else { throw Failure.invalid("dated in the future") }
        return updated
    }
}
