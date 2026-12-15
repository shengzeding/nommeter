import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A system-wide shortcut that opens the menu panel. Registered with the Carbon hot key API, which needs no
/// Accessibility permission and sees only this one key combination, not other typing.
@MainActor
final class PanelShortcut: ObservableObject {
    static let shared = PanelShortcut()
    private static let key = "panelShortcut"   // "keyCode,carbonModifiers,label"

    struct Combo: Equatable {
        var keyCode: UInt32
        var modifiers: UInt32   // Carbon modifier flags
        var label: String       // "⌥⌘U"
    }

    @Published private(set) var combo: Combo?
    @Published private(set) var failed = false
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    private init() {
        let parts = (UserDefaults.standard.string(forKey: Self.key) ?? "").split(separator: ",", maxSplits: 2).map(String.init)
        if parts.count == 3, let code = UInt32(parts[0]), let mods = UInt32(parts[1]) {
            combo = Combo(keyCode: code, modifiers: mods, label: parts[2])
        }
    }

    func start() {
        installHandler()
        register()
    }

    /// Switches to a new shortcut (nil removes it). One that can't be registered leaves the old one in place.
    func set(_ new: Combo?) {
        let old = hotKey
        hotKey = nil
        if let old { UnregisterEventHotKey(old) }
        if let new, let ref = Self.register(new) {
            hotKey = ref
            combo = new
            failed = false
            UserDefaults.standard.set("\(new.keyCode),\(new.modifiers),\(new.label)", forKey: Self.key)
        } else if new == nil {
            combo = nil
            failed = false
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            register()   // put the old one back
            failed = true
        }
    }

    private func register() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = combo.flatMap(Self.register)
        // A saved shortcut another app took meanwhile shows as taken, not as working.
        failed = combo != nil && hotKey == nil
    }

    private static func register(_ combo: Combo) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4149_5553), id: 1)   // "AIUS"
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { PanelShortcut.openPanel() }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// Clicks the app's menu bar item, which opens (or closes) the panel.
    static func openPanel() {
        for window in NSApp.windows where window.className.contains("StatusBarWindow") {
            if let button = findButton(in: window.contentView) {
                button.performClick(nil)
                return
            }
        }
    }

    private static func findButton(in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, view.className.contains("StatusBarButton") { return button }
        for sub in view.subviews { if let found = findButton(in: sub) { return found } }
        return nil
    }

    /// ⌘ or ⇧⌘ with these keys are the everyday shortcuts of every app (copy, paste, quit, close, settings…);
    /// taking one system-wide would break it everywhere.
    static func isReserved(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags == .command || flags == [.command, .shift] else { return false }
        let common: Set<Int> = [kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_A, kVK_ANSI_S, kVK_ANSI_Q, kVK_ANSI_W,
                                kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_F, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_T, kVK_ANSI_R,
                                kVK_ANSI_Comma, kVK_Tab, kVK_Space, kVK_ANSI_Grave]
        return common.contains(Int(event.keyCode))
    }

    /// A combo from a key press, if it has ⌘, ⌃ or ⌥ (so plain typing can't become the shortcut).
    static func combo(from event: NSEvent) -> Combo? {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        var mods: UInt32 = 0
        var label = ""
        if flags.contains(.control) { mods |= UInt32(controlKey); label += "⌃" }
        if flags.contains(.option) { mods |= UInt32(optionKey); label += "⌥" }
        if flags.contains(.shift) { mods |= UInt32(shiftKey); label += "⇧" }
        if flags.contains(.command) { mods |= UInt32(cmdKey); label += "⌘" }
        let key: String
        switch Int(event.keyCode) {
        case kVK_Space: key = "Space"
        case kVK_Return: key = "↩"
        default: key = (event.charactersIgnoringModifiers ?? "").uppercased()
        }
        guard !key.isEmpty, key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return Combo(keyCode: UInt32(event.keyCode), modifiers: mods, label: label + key)
    }
}

/// Settings row: shows the shortcut, records a new one, or clears it.
struct PanelShortcutRow: View {
    @ObservedObject private var shortcut = PanelShortcut.shared
    @State private var recording = false
    @State private var monitor: Any?
    @State private var reserved = false

    var body: some View {
        LabeledContent {
            HStack {
                Button(recording ? AppLanguage.current.text("Press keys…")
                                 : shortcut.combo?.label ?? AppLanguage.current.text("Record shortcut")) {
                    recording ? stop() : record()
                }
                if shortcut.combo != nil && !recording {
                    Button { shortcut.set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Remove the shortcut")
                }
            }
        } label: {
            Text("Open the panel")
            if reserved {
                Text("Every app uses that shortcut. Add ⌃ or ⌥, or pick another key.").foregroundStyle(.red)
            } else if shortcut.failed {
                Text("That shortcut is taken by another app. Try another.").foregroundStyle(.red)
            } else {
                Text("Works from any app. Press Esc to cancel recording.")
            }
        }
        .onDisappear { stop() }
    }

    private func record() {
        recording = true
        reserved = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) { stop(); return nil }
            if PanelShortcut.isReserved(event) {
                reserved = true
            } else if let combo = PanelShortcut.combo(from: event) {
                reserved = false
                shortcut.set(combo)
                stop()
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
