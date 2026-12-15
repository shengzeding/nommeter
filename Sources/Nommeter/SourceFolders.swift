import AppKit

/// Extra folders for the sources that only report usage (OpenCode, Copilot CLI, Kimi CLI, Antigravity), for a user
/// who moved a tool's data (COPILOT_HOME, OPENCODE_DB, KIMI_CODE_HOME…). Like Codex and Claude folders they are
/// read-only, security-scoped bookmarks the user picked; nothing else is opened. A picked folder is accepted only
/// when it holds that tool's logs, and is refused when it is one of the wide folders (see FolderCheck.tooBroad).
enum SourceFolders {
    enum Refusal: LocalizedError {
        case none(String)
        var errorDescription: String? {
            switch self {
            case .none(let tool): AppLanguage.current.format("No %@ logs were found in this folder.", tool)
            }
        }
    }

    static let supported: [Provider] = [.opencode, .copilot, .kimi, .antigravity]

    nonisolated(unsafe) private static var stores: [Provider: FolderBookmarks] = [:]
    private static let lock = NSLock()

    private static func bookmarks(_ provider: Provider) -> FolderBookmarks {
        lock.withLock {
            if let known = stores[provider] { return known }
            let made = FolderBookmarks(key: "extraFolders." + provider.rawValue)
            stores[provider] = made
            return made
        }
    }

    /// Every added folder, including those that can't be opened now, so they can be removed.
    static func listed(_ provider: Provider) -> [FolderBookmarks.Folder] { bookmarks(provider).all }

    /// The log folders the scanner reads besides its default ones.
    static func roots(_ provider: Provider) -> [URL] {
        bookmarks(provider).available.flatMap { roots(provider, in: $0) ?? [] }
    }

    /// OpenCode's databases: every `opencode*.db` in its data folder (the channel decides the file name), and in the
    /// folders added for it.
    static func openCodeDatabases() -> [URL] {
        let defaultFolder = OpenCodeScanner.databaseURL.deletingLastPathComponent()
        var seen = Set<String>()
        return ([defaultFolder] + bookmarks(.opencode).available.flatMap { databaseFolders(in: $0) })
            .flatMap(databases).filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
    }

    private static func databases(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { url in
            guard url.lastPathComponent.hasPrefix("opencode"), url.pathExtension == "db",
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true
        }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The folder itself, or an "opencode" folder inside it (what XDG_DATA_HOME points above).
    private static func databaseFolders(in url: URL) -> [URL] {
        if FolderCheck.tooBroad(url) { return [] }
        return [url, url.appendingPathComponent("opencode")].filter {
            (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false && !databases(in: $0).isEmpty
        }
    }

    /// What is read of an added folder, or nil when it holds nothing of that tool.
    static func roots(_ provider: Provider, in url: URL, fresh: Bool = false) -> [URL]? {
        FolderCheck.memo("source." + provider.rawValue, url, fresh: fresh) {
            if provider == .opencode { let found = databaseFolders(in: url); return found.isEmpty ? nil : found }
            if FolderCheck.tooBroad(url) { return nil }
            let inside: [URL]
            let depth: Int
            let matches: (URL) -> Bool
            switch provider {
            case .copilot:
                let state = url.appendingPathComponent("session-state")
                inside = [state]
                depth = 2
                matches = { CopilotScanState.isSessionFile($0, under: state) }
            case .kimi:
                inside = [url.appendingPathComponent("sessions")]
                depth = 5
                matches = { KimiScanState.isWireFile($0, under: inside[0]) }
            case .antigravity:
                inside = [url.appendingPathComponent("brain")]
                    + FolderCheck.subfolders(of: url).filter { $0.lastPathComponent.hasPrefix("antigravity") }
                        .map { $0.appendingPathComponent("brain") }
                depth = 5
                matches = { AntigravityScanState.isTranscript($0) }
            default: return nil
            }
            // A tool's own folder (the one holding its sessions or brain folder), or the log folder itself.
            let found = inside.filter { holds($0, depth: depth) { matches($0) } }
            if !found.isEmpty { return found }
            return holds(url, depth: depth, { candidate in
                switch provider {
                case .copilot: CopilotScanState.isSessionFile(candidate, under: url)
                case .kimi: KimiScanState.isWireFile(candidate, under: url)
                default: AntigravityScanState.isTranscript(candidate)
                }
            }) ? [url] : nil
        }
    }

    /// Whether a log that `matches` lies within `depth` folders. Looks at no more than a few thousand items.
    private static func holds(_ root: URL, depth: Int, _ matches: (URL) -> Bool) -> Bool {
        guard FileManager.default.fileExists(atPath: root.path),
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { return false }
        var seen = 0
        for case let item as URL in walker {
            seen += 1
            if seen > 5_000 { break }
            if walker.level > depth { walker.skipDescendants(); continue }
            if matches(item) { return true }
        }
        return false
    }

    static func isRead(_ provider: Provider, _ url: URL) -> Bool { roots(provider, in: url) != nil }

    static func add(_ url: URL, for provider: Provider) throws {
        let standard = url.standardizedFileURL
        if defaultFolders(provider).contains(where: { $0.standardizedFileURL == standard }) { return }
        guard roots(provider, in: url, fresh: true) != nil else { throw Refusal.none(provider.displayName) }
        try bookmarks(provider).add(url)
    }

    static func remove(_ folder: FolderBookmarks.Folder, for provider: Provider) { bookmarks(provider).remove(folder) }

    /// The tool's own folders, which need no adding.
    static func defaultFolders(_ provider: Provider) -> [URL] {
        switch provider {
        case .opencode: [OpenCodeScanner.databaseURL.deletingLastPathComponent()]
        case .copilot: [CopilotScanState.sessionState, CopilotScanState.sessionState.deletingLastPathComponent()]
        case .kimi: KimiScanState.defaultFolders + KimiScanState.defaultFolders.map { $0.deletingLastPathComponent() }
        case .antigravity: AntigravityScanState.defaultFolders + AntigravityScanState.defaultFolders.map { $0.deletingLastPathComponent() }
        default: []
        }
    }

    @MainActor static func choose(for provider: Provider) throws -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.message = AppLanguage.current.format("Choose the folder that holds %@’s data.", provider.displayName)
        panel.prompt = AppLanguage.current.text("Add")
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        try add(url, for: provider)
        return true
    }
}
