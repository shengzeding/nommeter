import Foundation

// Compiled by the default build (see Edition); omitted by `./scripts/build-app.sh --offline`.
// Network code may live here and nowhere else; the offline build's source and binary checks rely on that.

/// Where the online features look. The default build names its public repository in Info.plist
/// (`NommeterRepository`, "owner/name", overrideable via `NOMMETER_REPOSITORY=owner/name ./scripts/build-app.sh`).
/// Without one, the features say they aren't set up. For testing, `defaults write <bundle id> OnlineReleasesURL …`
/// and `OnlinePricesURL …` point them elsewhere: https anywhere, or plain http on this Mac only.
enum OnlineEndpoints {
    static var repository: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "NommeterRepository") as? String,
              !value.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              value.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    /// The repository's newest published release (GitHub leaves out drafts and pre-releases).
    static var releasesURL: URL? {
        override("OnlineReleasesURL") ?? repository.flatMap { URL(string: "https://api.github.com/repos/\($0)/releases/latest") }
    }

    /// The price table on the repository's main branch.
    static var pricesURL: URL? {
        override("OnlinePricesURL") ?? repository.flatMap { repo in
            let path = Bundle.main.object(forInfoDictionaryKey: "NommeterPricesPath") as? String ?? "Resources/prices.json"
            return URL(string: "https://raw.githubusercontent.com/\(repo)/main/\(path)")
        }
    }

    /// The releases page, for when a release's own page can't be trusted.
    static var releasesPage: URL? {
        repository.flatMap { URL(string: "https://github.com/\($0)/releases") }
    }

    private static func override(_ key: String) -> URL? {
        guard let text = UserDefaults.standard.string(forKey: key), let url = URL(string: text), let host = url.host else { return nil }
        if url.scheme == "https" { return url }
        if url.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(host) { return url }
        return nil
    }
}

/// Fetches public files. Requests carry no cookies, no cache, no account and nothing about this Mac or its
/// usage: only the app's name and version, which GitHub asks every client to send.
enum OnlineClient {
    enum Failure: Error {
        case notSetUp, status(Int), tooLarge, offline(String)
    }

    static let maxBytes = 512 * 1024

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "Nommeter/\(version)"
    }

    static func get(_ url: URL?, accept: String) async throws -> Data {
        guard let url else { throw Failure.notSetUp }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        // Fixed, so the system's own language list isn't sent along.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) } catch {
            throw Failure.offline(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Failure.status(http.statusCode) }
        if response.expectedContentLength > Int64(maxBytes) { throw Failure.tooLarge }
        // Read at most maxBytes, so a huge or endless answer is dropped early instead of held in memory.
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { throw Failure.tooLarge }
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.offline(error.localizedDescription)
        }
        return data
    }
}
