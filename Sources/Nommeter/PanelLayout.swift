import Foundation

enum PanelModule: String, CaseIterable {
    case focus, codex, claude, antigravity, summary, trend, activity, models, report

    var usesRange: Bool { self == .summary || self == .trend || self == .models }
    var isUsage: Bool { usesRange || self == .activity }
    var isProvider: Bool { self == .codex || self == .claude || self == .antigravity }
}

struct PanelLayout: Equatable {
    static let key = "menuPanelLayout"
    static let activityKey = "showActivityCalendar"
    static let modelsKey = "showPanelModels"
    var order = PanelModule.allCases
    var hidden: Set<PanelModule> = [.report]
    var activityExpanded = false
    var modelsExpanded = false

    enum Preset: String, CaseIterable {
        case minimal = "Minimal"
        case daily = "Everyday"
        case focus = "Focus"
        case full = "Full"

        var layout: PanelLayout {
            var layout = PanelLayout()
            switch self {
            case .minimal: layout.hidden = [.focus, .summary, .trend, .models, .activity, .report]
            case .daily: layout.hidden = [.focus, .activity, .models, .report]
            case .focus: layout.hidden = [.trend, .activity, .models, .report]
            case .full:
                layout.hidden = []
                layout.activityExpanded = true
                layout.modelsExpanded = true
            }
            return layout
        }
    }

    /// Keep services hidden by the user hidden when switching presets.
    func applying(_ preset: Preset) -> Self {
        var result = preset.layout
        result.hidden.formUnion(hidden.filter(\.isProvider))
        return result
    }

    func revealAfterEditing(_ old: Self) -> PanelModule? {
        let added = old.hidden.subtracting(hidden)
        if added.count == 1 { return added.first }
        if added.count > 1 { return visible.first }
        if old.activityExpanded != activityExpanded { return .activity }
        if old.modelsExpanded != modelsExpanded { return .models }
        for case let .insert(_, module, _) in order.difference(from: old.order) where !hidden.contains(module) {
            return module
        }
        return nil
    }

    init() {}

    /// Store module order and visibility together. Keep the existing account switches authoritative.
    var encoded: String {
        order.map { (hidden.contains($0) && !$0.isProvider ? "-" : "") + $0.rawValue }
            .joined(separator: ",")
    }

    init(encoded: String, codex: Bool, claude: Bool, antigravity: Bool = true, activityExpanded: Bool, modelsExpanded: Bool) {
        var saved: [PanelModule] = []
        for item in encoded.split(separator: ",") {
            let disabled = item.first == "-"
            let name = disabled ? String(item.dropFirst()) : String(item)
            guard let module = PanelModule(rawValue: name), !saved.contains(module) else { continue }
            saved.append(module)
            if disabled { hidden.insert(module) } else { hidden.remove(module) }
        }
        let missing = order.filter { !saved.contains($0) }
        order = saved + missing
        // A layout saved before Antigravity became a module keeps its card where it was: after the other limits.
        if !saved.isEmpty, !saved.contains(.antigravity),
           let at = order.firstIndex(of: .antigravity), let last = order.lastIndex(where: { $0 == .codex || $0 == .claude }), last < at {
            order.remove(at: at)
            order.insert(.antigravity, at: last + 1)
        }
        setVisible(.codex, codex)
        setVisible(.claude, claude)
        setVisible(.antigravity, antigravity)
        self.activityExpanded = activityExpanded
        self.modelsExpanded = modelsExpanded
    }

    static func current(_ defaults: UserDefaults = .standard) -> Self {
        Self(encoded: defaults.string(forKey: key) ?? "",
             codex: defaults.object(forKey: ProviderVisibility.codexKey) as? Bool ?? true,
             claude: defaults.object(forKey: ProviderVisibility.claudeKey) as? Bool ?? true,
             antigravity: defaults.object(forKey: AntigravityLimits.panelVisibleKey) as? Bool ?? true,
             activityExpanded: defaults.bool(forKey: activityKey),
             modelsExpanded: defaults.bool(forKey: modelsKey))
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(encoded, forKey: Self.key)
        defaults.set(!hidden.contains(.codex), forKey: ProviderVisibility.codexKey)
        defaults.set(!hidden.contains(.claude), forKey: ProviderVisibility.claudeKey)
        defaults.set(!hidden.contains(.antigravity), forKey: AntigravityLimits.panelVisibleKey)
        defaults.set(activityExpanded, forKey: Self.activityKey)
        defaults.set(modelsExpanded, forKey: Self.modelsKey)
    }

    mutating func setVisible(_ module: PanelModule, _ visible: Bool) {
        if visible { hidden.remove(module) } else { hidden.insert(module) }
    }

    var visible: [PanelModule] { order.filter { !hidden.contains($0) } }

    /// Adjacent usage rows share their paper backing and a single date control.
    struct Block: Identifiable {
        var modules: [PanelModule]
        var id: PanelModule { modules[0] }
    }

    func blocks(available: Set<PanelModule>) -> [Block] {
        var result: [Block] = []
        for module in visible where available.contains(module) {
            if module.isUsage && result.last?.id.isUsage == true {
                result[result.count - 1].modules.append(module)
            } else {
                result.append(Block(modules: [module]))
            }
        }
        return result
    }
}
