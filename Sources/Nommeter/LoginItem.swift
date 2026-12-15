import ServiceManagement

/// "Open at login" through macOS's own Login Items (System Settings > General > Login Items).
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static var isEnabled: Bool { status == .enabled }

    static var statusText: String {
        switch status {
        case .enabled: return "enabled"
        case .notRegistered: return "off"
        case .requiresApproval: return "needs approval in System Settings > General > Login Items"
        case .notFound: return "not found (run the installed copy in ~/Applications)"
        @unknown default: return "unknown"
        }
    }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
