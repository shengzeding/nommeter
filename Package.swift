// swift-tools-version:5.10
import PackageDescription
import Foundation

#if arch(arm64)
let brewPrefix = "/opt/homebrew"
#else
let brewPrefix = "/usr/local"
#endif
let zstd = ProcessInfo.processInfo.environment["ZSTD_PREFIX"] ?? brewPrefix + "/opt/zstd"

let package = Package(
    name: "Nommeter",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CZstd", path: "Sources/CZstd", providers: [.brew(["zstd"])]),
        .executableTarget(name: "Nommeter", dependencies: ["CZstd"], path: "Sources", exclude: ["NommeterWidgets", "CZstd"],
                          sources: ["Nommeter", "Shared"],
                          swiftSettings: [.unsafeFlags(["-Xcc", "-I" + zstd + "/include"])],
                          linkerSettings: [.unsafeFlags([zstd + "/lib/libzstd.a"])])
    ]
)
