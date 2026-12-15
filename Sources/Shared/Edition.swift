import Foundation

/// Which build this is. `./scripts/build-app.sh` makes the default build with `-D ONLINE` and adds
/// `Sources/Community`, the only place network code may live; its online features stay off until the
/// user turns them on. `./scripts/build-app.sh --offline` leaves out `Sources/Community` and the
/// network entitlement so macOS blocks every connection.
enum Edition {
    #if ONLINE
    static let hasOnlineFeatures = true
    #else
    static let hasOnlineFeatures = false
    #endif

    /// Widgets open the app through this scheme (registered in Info.plist).
    static let urlScheme = "nommeter"

    /// The widget extension's bundle ID. The app hands the widget its snapshot in a cache folder with this name.
    static var widgetBundleID: String {
        let id = Bundle.main.bundleIdentifier ?? "local.nommeter"
        return id.hasSuffix(".widgets") ? id : id + ".widgets"
    }
}
