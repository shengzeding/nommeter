import Foundation

// The harness supplies a temporary bundle and a volatile defaults domain.
// Do not start the scheduler, touch installed preferences or make requests.
let repository = "example/nommeter"
let base = "https://github.com/\(repository)/releases"
let valid = base + "/tag/v2.0.0"
let invalid = [
    "http://github.com/example/nommeter/releases",
    "https://github.com.example.org/example/nommeter/releases",
    "https://user@github.com/example/nommeter/releases",
    "https://github.com:8080/example/nommeter/releases",
    "https://github.com/example/different/releases",
    base + "/../issues", base + "/tag/../../issues", base + "/%2e%2e/issues",
    base + "/tag/%2E%2E", base + "/tag/v1%2F..%2F..", base + "/tag/%252e%252e",
    base + "/tag/v2\\other", base + "//tag/v2", base + "/download/v2/app.zip",
    base + "?next=other", base + "#other", "file:///example/nommeter/releases"
]
func setCache(_ page: String, enabled: Bool = true) {
    UserDefaults.standard.setVolatileDomain([
        "online.updates.enabled": enabled, "online.updates.latest": "2.0.0",
        "online.updates.page": page, "OnlineReleasesURL": ""
    ], forName: UserDefaults.argumentDomain)
}
func release(_ page: String) throws -> UpdateCheck.Release {
    let data = try JSONSerialization.data(withJSONObject: ["tag_name": "v2.0.0", "html_url": page])
    return try UpdateCheck.parse(data)
}

setCache(valid)
MainActor.assumeIsolated {
    let features = OnlineFeatures()
    if CommandLine.arguments.contains("--unset") {
        precondition(OnlineEndpoints.repository == nil && !features.isSetUp)
        precondition(features.availableUpdate == nil)
        return
    }
    precondition(OnlineEndpoints.repository == repository)
    for page in [base, base + "/", valid, base + "/latest", base + "/tag/release/v2.0.0"] {
        setCache(page)
        let parsed = try? release(page)
        precondition(parsed?.page.absoluteString == page && parsed?.version == "2.0.0")
        precondition(features.availableUpdate == parsed)
    }
    for page in invalid {
        setCache(page)
        precondition(!UpdateCheck.isReleasePage(URL(string: page)), "Unexpected release page: \(page)")
        let parsed = try? release(page)
        precondition(parsed?.page.absoluteString == base)
        precondition(features.availableUpdate == nil)
    }
    setCache(valid, enabled: false)
    precondition(features.availableUpdate == nil)
}
print("Release response and cached link checks passed.")

do {
    let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/prices.json"))
    let bundled = try PriceTable(data: data, name: "test")
    let now = Date(timeIntervalSince1970: 4_102_444_800)
    _ = try PriceUpdate.validate(data, now: now, reference: bundled.models)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let destination = folder.appendingPathComponent("download.json")
    let base = Price(input: 1, cacheRead: 0.1, output: 2)
    func install(_ output: Double) throws {
        let tier = ["minimumPrompt": 100, "input": 2, "output": output]
        let row: [String: Any] = ["input": 1, "output": 2, "cacheRead": 0.1, "bands": [tier]]
        let doc: [String: Any] = ["models": ["demo": row], "format": 1, "updated": "2026-01-01"]
        _ = try PriceUpdate.install(JSONSerialization.data(withJSONObject: doc), now: now, current: nil,
                                    reference: ["demo": base], destination: destination)
    }
    try install(5)
    let previous = try Data(contentsOf: destination)
    for bad in [0.0, 0.01, 21, 1001] {
        do { try install(bad); fatalError("Unexpected tier accepted") }
        catch PriceUpdate.Failure.invalid { }
        let current = try Data(contentsOf: destination)
        precondition(current == previous)
    }
    print("Bundled price compatibility and tiered download checks passed.")
}
