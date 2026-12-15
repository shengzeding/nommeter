import SwiftUI

struct BakeUsage: Codable, Equatable {
    var replies = 0
    var tokens = 0
    var cost = 0.0
    var unpriced = false
}

struct BakeReceipt: Codable, Equatable {
    let bake: FocusBake
    var codex = BakeUsage()
    var claude = BakeUsage()
    var workBuddy: BakeUsage?
    var antigravity: BakeUsage?
    var opencode: BakeUsage?
    var copilot: BakeUsage?
    var qwen: BakeUsage?
    var kimi: BakeUsage?
    var deepSeek: BakeUsage?
    var gemini: BakeUsage?
    var cline: BakeUsage?

    func usage(_ provider: Provider) -> BakeUsage? {
        switch provider {
        case .codex: codex
        case .claude: claude
        case .workBuddy: workBuddy
        case .antigravity: antigravity
        case .opencode: opencode
        case .copilot: copilot
        case .qwen: qwen
        case .kimi: kimi
        case .deepSeek: deepSeek
        case .gemini: gemini
        case .cline: cline
        }
    }

    init(bake: FocusBake, entries: [UsageEntry], prices: [String: Price]) {
        self.bake = bake
        for entry in entries where entry.date >= bake.start && entry.date < bake.end {
            var line = usage(entry.provider) ?? BakeUsage()
            line.replies += entry.replyCount
            line.tokens += entry.totalTokens
            if let cost = Pricing.cost(entry, table: prices) {
                line.cost += cost
            } else if !ModelBreakdown.neverPriced(entry) {
                line.unpriced = true
            }
            switch entry.provider {
            case .codex: codex = line
            case .claude: claude = line
            case .workBuddy: workBuddy = line
            case .antigravity: antigravity = line
            case .opencode: opencode = line
            case .copilot: copilot = line
            case .qwen: qwen = line
            case .kimi: kimi = line
            case .deepSeek: deepSeek = line
            case .gemini: gemini = line
            case .cline: cline = line
            }
        }
    }

    /// Whether this count should replace the saved one. A recount normally wins (late logs, new prices, a reply
    /// that finished after the end). But when history no longer reaches back to the bake's start (cleared,
    /// with its logs gone), the receipt keeps what it counted instead of dropping toward zero.
    func replaces(_ saved: BakeReceipt?, historyCoversBake: Bool) -> Bool {
        guard let saved, saved.bake == bake else { return true }
        if historyCoversBake { return self != saved }
        let counts = { (r: BakeReceipt) in
            let lines = Provider.allCases.compactMap(r.usage)
            return (lines.reduce(0) { $0 + $1.replies }, lines.reduce(0) { $0 + $1.tokens })
        }
        let (replies, tokens) = counts(self), (savedReplies, savedTokens) = counts(saved)
        if replies != savedReplies || tokens != savedTokens { return replies >= savedReplies && tokens >= savedTokens }
        return self != saved
    }
}

extension MenuSkin {
    static var currentFocusSkin: MenuSkin {
        MenuSkin(rawValue: UserDefaults.standard.string(forKey: preferenceKey) ?? "") ?? .system
    }

    var usesPomodoro: Bool { self == .system }
    var focusTitle: String { AppLanguage.current.text(usesPomodoro ? "Pomodoro" : "Focus oven") }

    func startTitle(_ minutes: Int) -> String {
        AppLanguage.current.format(usesPomodoro ? "Start %ld min" : "Bake for %ld min", minutes)
    }
}

struct FocusMenuRow: View {
    @Environment(\.menuSkin) private var skin
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            Button {
                FocusPanel.show(model: model)
            } label: {
                Label(skin.focusTitle, systemImage: skin.usesPomodoro ? "timer" : "oven")
            }.buttonStyle(.plain)
            Spacer()
            OvenOptionsButton()
            if let bake = model.bake, Date() < bake.end {
                Text(timerInterval: bake.start...bake.end, countsDown: true, showsHours: false)
                    .monospacedDigit().fixedSize()
                Button(AppLanguage.current.text(skin.usesPomodoro ? "Show timer" : "View oven")) { FocusPanel.show(model: model) }
            } else if model.bake != nil {
                Button(AppLanguage.current.text(skin.usesPomodoro ? "View summary" : "View bake receipt")) { FocusPanel.show(model: model, receipt: true) }
            } else {
                Button(skin.startTitle(model.bakeMinutes)) {
                    model.startBake()
                    FocusPanel.show(model: model)
                }
            }
        }.font(.callout)
    }
}

@MainActor
enum FocusPanel {
    private static var panel: NSPanel?

    static func show(model: AppModel, receipt: Bool = false) {
        let window = panel ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 178, height: 210),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if panel == nil {
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.center()
            window.setFrameAutosaveName("FocusOven")
            panel = window
        }
        window.setContentSize(NSSize(width: 178, height: MenuSkin.currentFocusSkin.usesPomodoro ? 210 : 232))
        window.title = MenuSkin.currentFocusSkin.focusTitle
        window.contentView = NSHostingView(rootView: FloatingOven(openReceipt: receipt).environmentObject(model))
        window.orderFrontRegardless()
    }

    static func updateTitle() {
        panel?.setContentSize(NSSize(width: 178, height: MenuSkin.currentFocusSkin.usesPomodoro ? 210 : 232))
        panel?.title = MenuSkin.currentFocusSkin.focusTitle
    }

    static func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }
}

private struct OvenDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

private struct FloatingOven: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    @State private var showingReceipt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var celebrating = false
    let openReceipt: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { tick in
            VStack(spacing: 2) {
                Group {
                    if skin.usesPomodoro {
                        TimelineView(.animation(minimumInterval: 1, paused: (model.bake?.end ?? .distantPast) <= Date())) { frame in
                            PomodoroDial(bake: model.bake, minutes: model.bakeMinutes, date: max(frame.date, Date()))
                        }
                        .frame(width: 142, height: 142)
                        .frame(width: 164, height: 164)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !celebrating)) { frame in
                            let elapsed = frame.date.timeIntervalSince(model.bake?.end ?? frame.date)
                            let t = min(1, max(0, elapsed / 2.4))
                            FocusOvenArt(bake: model.bake, date: max(tick.date, Date()), idleMinutes: model.bakeMinutes)
                                .frame(width: 172, height: 195)
                                .rotationEffect(.degrees(celebrating ? 4 * sin(elapsed * 24) * max(0, 1 - elapsed) : 0))
                                .overlay(alignment: .top) {
                                    if celebrating {
                                        Image(systemName: "wind").rotationEffect(.degrees(-90))
                                            .font(.title).foregroundStyle(.white).shadow(radius: 2)
                                            .offset(y: 26 - 26 * t).opacity(sin(.pi * t))
                                    }
                                }
                                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                        }
                    }
                }
                    .overlay { OvenDragArea() }
                    .overlay(alignment: .topLeading) { OvenOptionsButton() }
                    .overlay(alignment: .topTrailing) {
                        Button { FocusPanel.hide() } label: {
                            Image(systemName: "xmark").font(.caption.bold())
                                .frame(width: 22, height: 22).background(.regularMaterial, in: Circle())
                        }.buttonStyle(.plain).help(AppLanguage.current.text(skin.usesPomodoro ? "Hide timer" : "Hide oven"))
                    }
                Group {
                    if let bake = model.bake {
                        if Date() < bake.end {
                            Button(AppLanguage.current.text(skin.usesPomodoro ? "Cancel focus" : "Cancel bake")) { model.cancelBake() }
                        } else {
                            Button(AppLanguage.current.text(skin.usesPomodoro ? "View summary" : "View bake receipt")) { showingReceipt = true }
                                .popover(isPresented: $showingReceipt) { receipt(bake) }
                        }
                    } else {
                        Button(skin.startTitle(model.bakeMinutes)) { model.startBake() }
                    }
                }
                .buttonStyle(.plain).font(.callout.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
            }
        }
        .frame(width: 178, height: skin.usesPomodoro ? 210 : 232)
        .background {
            if skin.usesPomodoro {
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.primary.opacity(0.12)) }
            }
        }
        .environment(\.locale, language.locale)
        .environment(\.menuSkin, skin)
        .onChange(of: skin) { FocusPanel.updateTitle() }
        .onAppear { if openReceipt { showingReceipt = true } }
        .task(id: model.finishedBake) {
            celebrating = false
            guard let bake = model.bake, model.finishedBake == bake.start, !reduceMotion,
                  Date().timeIntervalSince(bake.end) < 2.4 else { return }
            celebrating = true
            try? await Task.sleep(for: .seconds(2.4))
            celebrating = false
        }
    }

    private static let shopkeeperTray = Bundle.main.url(forResource: "ShopkeeperTray", withExtension: "webp").flatMap(NSImage.init(contentsOf:))

    private func receipt(_ bake: FocusBake) -> some View {
        VStack(spacing: 12) {
            if !skin.usesPomodoro, let shopkeeper = Self.shopkeeperTray {
                Image(nsImage: shopkeeper).resizable().scaledToFit()
                    .frame(height: 84)
                    .accessibilityHidden(true)
            }
            Text(AppLanguage.current.text(skin.usesPomodoro ? "Focus complete" : "Fresh from the oven")).font(.headline)
            HStack {
                Text(bake.start, style: .time)
                Text(verbatim: "–")
                Text(bake.end, style: .time)
            }.font(.caption).foregroundStyle(.secondary)
            if let receipt = model.bakeReceipt, receipt.bake == bake {
                Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 5) {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Text("Replies")
                        Text("Tokens")
                        if !hideCosts { Text("API equivalent") }
                    }.font(.caption).foregroundStyle(.secondary)
                    ForEach(Provider.allCases, id: \.self) { provider in
                        if let line = receipt.usage(provider) {
                            GridRow {
                                Text(provider.rawValue).gridColumnAlignment(.leading)
                                Text(verbatim: String(line.replies))
                                Text(verbatim: Fmt.tokens(line.tokens)).help(String(line.tokens))
                                if !hideCosts { Text(verbatim: Fmt.usd(line.cost)) }
                            }
                        }
                    }
                }.monospacedDigit()
                if !hideCosts && Provider.allCases.compactMap(receipt.usage).contains(where: \.unpriced) {
                    Text("Cost excludes models without a price.").font(.caption).foregroundStyle(.secondary)
                }
                Button(skin.startTitle(model.bakeMinutes)) {
                    showingReceipt = false
                    model.startBake()
                }
            } else {
                ProgressView("Reading local logs…").controlSize(.small)
            }
        }.padding()
    }
}

enum OvenAlerts {
    static let identifier = "focusBake.finished"
    static let notificationKey = "focusBake.notify"
    static let soundKey = "focusBake.sound"
    static var soundEnabled: Bool { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true }
    private static let bell = Bundle.main.url(forResource: "OvenBell", withExtension: "wav")
        .flatMap { NSSound(contentsOf: $0, byReference: false) }
    static func ring() {
        bell?.stop()
        bell?.play()
    }
}

struct OvenAlertControls: View {
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @ObservedObject private var notifier = Notifier.shared
    @AppStorage(OvenAlerts.soundKey) private var sound = true
    @AppStorage(OvenAlerts.notificationKey) private var notify = false

    var body: some View {
        HStack {
            Toggle(AppLanguage.current.text(skin.usesPomodoro ? "Timer chime" : "Oven chime"), isOn: $sound)
            Spacer()
            Button { OvenAlerts.ring() } label: { Image(systemName: "speaker.wave.2") }
                .help("Preview chime")
        }
        Toggle(AppLanguage.current.text(skin.usesPomodoro ? "Notify when the timer ends" : "Notify when ready"), isOn: Binding(get: { notify }, set: { enabled in
            notify = enabled
            if enabled {
                notifier.requestPermission { _ in notifier.syncOven() }
            } else {
                notifier.syncOven()
            }
        }))
        if notify && notifier.permission == .denied {
            Button("Open System Settings") { notifier.openSystemSettings() }
        }
    }
}

private struct OvenPresetStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let olive = Color(red: 0.33, green: 0.39, blue: 0.19)
        let sage = Color(red: 0.81, green: 0.86, blue: 0.63)
        let fill = selected ? (dark ? sage : olive) : Color.primary.opacity(dark ? 0.12 : 0.055)
        let ink = selected ? (dark ? Color(red: 0.17, green: 0.20, blue: 0.09) : .white) : Color.primary
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.system(.body, design: .rounded, weight: selected ? .bold : .medium))
            .monospacedDigit()
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(ink.opacity(0.15), lineWidth: 1) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

struct FocusSettingsSections: View {
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(CostDisplay.hideKey) private var hideCosts = false
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let timer = skin.usesPomodoro
        Section(skin.focusTitle) {
            HStack(spacing: 14) {
                Group {
                    if timer {
                        PomodoroDial(bake: nil, minutes: model.bakeMinutes, date: Date())
                    } else {
                        FocusOvenArt(bake: nil, date: Date(), idleMinutes: model.bakeMinutes, reservesShopkeeperSpace: false)
                    }
                }
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(AppLanguage.current.text(timer ? "Floating timer" : "Floating oven")).font(.headline)
                    Text(AppLanguage.current.text(hideCosts
                        ? (timer ? "See replies and tokens when a session ends."
                                 : "Your receipt shows replies and tokens for each bake.")
                        : (timer ? "See replies, tokens and estimated cost when a session ends."
                                 : "Your receipt shows replies, tokens and estimated cost for each bake.")))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(AppLanguage.current.text(timer ? "Show timer" : "View oven")) {
                    FocusPanel.show(model: model)
                }.fixedSize()
            }.padding(.vertical, 5)
            FocusDurationPicker(title: "Default duration (minutes)")
                .padding(.vertical, 4)
        }
        Section("End of session") { OvenAlertControls() }
            .onAppear { Notifier.shared.updatePermission() }
    }
}

private struct OvenOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if (model.bake?.end ?? .distantPast) <= Date() {
                FocusDurationPicker(title: "Minutes")
                Divider()
            }
            OvenAlertControls()
        }
        .padding(16).frame(width: 240)
        .onAppear { Notifier.shared.updatePermission() }
    }
}

private struct FocusDurationPicker: View {
    let title: LocalizedStringKey
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var model: AppModel
    @State private var selection = 25
    @State private var sliding = false
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title).font(.headline).fixedSize()
                Spacer()
                Text(verbatim: String(selection)).monospacedDigit()
                Stepper(title, value: $selection, in: FocusBake.range)
                    .labelsHidden().fixedSize().accessibilityValue(String(selection))
            }
            HStack {
                ForEach(FocusBake.presets, id: \.self) { minutes in
                    Button { selection = minutes } label: {
                        Text(verbatim: String(minutes))
                    }
                    .buttonStyle(OvenPresetStyle(selected: selection == minutes))
                    .accessibilityLabel(AppLanguage.current.format("%ld min", minutes))
                    .accessibilityAddTraits(selection == minutes ? .isSelected : [])
                }
            }
            let duration = Binding<Double>(get: { Double(selection) }, set: { selection = Int($0) })
            if skin == .biscuitJournal {
                CrumbSlider(value: duration, tint: skin.palette(scheme).codex, range: 1...90,
                            label: "Minutes", onEditingChanged: editingChanged)
            } else {
                Slider(value: duration, in: 1...90, step: 1, onEditingChanged: editingChanged)
                    .labelsHidden().accessibilityLabel("Minutes")
            }
        }
        .onAppear { selection = model.bakeMinutes }
        .onChange(of: model.bakeMinutes) { if !sliding { selection = model.bakeMinutes } }
        .onChange(of: selection) { if !sliding { commitDuration() } }
        .onDisappear { if sliding { commitDuration() } }
    }

    private func editingChanged(_ active: Bool) {
        sliding = active
        if !active { commitDuration() }
    }

    private func commitDuration() {
        if model.bakeMinutes != selection { model.bakeMinutes = selection }
    }
}

private struct OvenOptionsButton: View {
    @Environment(\.menuSkin) private var skin
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "slider.horizontal.3").font(.callout.weight(.semibold))
                .frame(width: 23, height: 23).background(.regularMaterial, in: Circle())
        }
        .buttonStyle(.plain).help(AppLanguage.current.text(skin.usesPomodoro ? "Timer settings" : "Oven settings"))
        .popover(isPresented: $open) { OvenOptions() }
    }
}
