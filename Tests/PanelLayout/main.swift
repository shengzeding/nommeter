import Foundation

// Use an isolated preferences domain so the checks never change the installed app's layout.
let suite = "Nommeter.PanelLayoutTests." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }

precondition(PanelLayout.current(defaults) == PanelLayout())
defaults.set(false, forKey: ProviderVisibility.claudeKey)
defaults.set(true, forKey: PanelLayout.activityKey)
let legacy = PanelLayout.current(defaults)
precondition(legacy.activityExpanded && !legacy.modelsExpanded)
precondition(legacy.hidden == [.claude, .report])

for preset in PanelLayout.Preset.allCases {
    let layout = legacy.applying(preset)
    precondition(!layout.visible.isEmpty && layout.hidden.contains(.claude))
    layout.save(defaults)
    precondition(PanelLayout.current(defaults) == layout)
}

defaults.set("obsolete,report,-models,report,models,-codex", forKey: PanelLayout.key)
let recovered = PanelLayout.current(defaults)
precondition(recovered.order.prefix(2) == [.report, .models])
precondition(recovered.order.count == PanelModule.allCases.count)
precondition(recovered.hidden == [.models, .claude])

var moved = PanelLayout.Preset.full.layout
moved.order = [.activity, .report, .models, .trend, .antigravity, .codex, .summary, .focus, .claude]
moved.save(defaults)
precondition(PanelLayout.current(defaults) == moved)
let all = Set(PanelModule.allCases)
precondition(moved.blocks(available: all).map(\.modules) ==
             [[.activity], [.report], [.models, .trend], [.antigravity], [.codex], [.summary], [.focus], [.claude]])
let available = all.subtracting([.claude, .codex])
precondition(moved.blocks(available: available).map(\.modules) ==
             [[.activity], [.report], [.models, .trend], [.antigravity], [.summary], [.focus]])
// Antigravity is a module of its own: it stays when Codex and Claude are both hidden, and goes when it has no limits.
var onlyAntigravity = moved
onlyAntigravity.setVisible(.codex, false)
onlyAntigravity.setVisible(.claude, false)
precondition(onlyAntigravity.visible.contains(.antigravity) && onlyAntigravity.visible.contains(where: \.isProvider))
onlyAntigravity.save(defaults)
precondition(defaults.bool(forKey: AntigravityLimits.panelVisibleKey) && !defaults.bool(forKey: ProviderVisibility.codexKey))
precondition(PanelLayout.current(defaults) == onlyAntigravity)
var noAntigravity = moved
noAntigravity.setVisible(.antigravity, false)
noAntigravity.save(defaults)
precondition(!defaults.bool(forKey: AntigravityLimits.panelVisibleKey))
precondition(PanelLayout.current(defaults).hidden.contains(.antigravity))
precondition(moved.blocks(available: all.subtracting([.antigravity])).flatMap(\.modules).contains(.antigravity) == false)
// A layout saved before Antigravity became a module keeps its card right after the other limits.
defaults.set("codex,claude", forKey: PanelLayout.key)
defaults.set(true, forKey: AntigravityLimits.panelVisibleKey)
precondition(PanelLayout.current(defaults).order.prefix(3) == [.codex, .claude, .antigravity])
moved.save(defaults)
let minimal = moved.applying(.minimal)
var edited = minimal
edited.setVisible(.report, true)
precondition(edited.revealAfterEditing(minimal) == .report)
precondition(PanelLayout.current(defaults) == moved)

for mask in 0..<(1 << moved.order.count) {
    var draft = moved
    for (i, module) in draft.order.enumerated() {
        draft.setVisible(module, mask & (1 << i) != 0)
    }
    let blocks = draft.blocks(available: available)
    precondition(blocks.flatMap(\.modules) == draft.visible.filter(available.contains))
    precondition(Set(blocks.map(\.id)).count == blocks.count)
    if draft.visible.isEmpty { continue }
    draft.save(defaults)
    precondition(PanelLayout.current(defaults) == draft)
}
print("Panel layout checks passed for legacy settings, presets, reordering, Antigravity as its own module and \(1 << moved.order.count) visibility combinations.")
