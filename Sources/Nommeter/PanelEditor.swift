import SwiftUI

private extension PanelModule {
    func title(_ skin: MenuSkin) -> String {
        let language = AppLanguage.current
        switch self {
        case .focus: return skin.focusTitle
        case .codex: return language.text("Codex limits")
        case .claude: return language.text("Claude limits")
        case .antigravity: return language.text("Antigravity limits")
        case .summary: return language.text(skin == .biscuitJournal ? "Usage receipt" : "Usage summary")
        case .trend: return language.text("Usage trend")
        case .activity: return language.text("Activity calendar")
        case .models: return language.text("By model")
        case .report: return language.text("This week’s report")
        }
    }

    var symbol: String {
        switch self {
        case .focus: "timer"
        case .codex: "terminal"
        case .claude: "text.bubble"
        case .antigravity: "sparkles"
        case .summary: "receipt"
        case .trend: "chart.bar"
        case .activity: "calendar"
        case .models: "square.stack.3d.up"
        case .report: "doc.text"
        }
    }
}

struct PanelEditor: View {
    @AppStorage(MenuSkin.preferenceKey) private var skin = MenuSkin.system
    @AppStorage(AppLanguage.key) private var language = AppLanguage.system
    @AppStorage(ProviderVisibility.codexKey) private var showCodex = true
    @AppStorage(ProviderVisibility.claudeKey) private var showClaude = true
    @AppStorage(AntigravityLimits.panelVisibleKey) private var showAntigravity = true
    @State private var draft = PanelLayout.current()
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 22) {
                Text("Customize panel").font(.title2.bold())
                Spacer()
                Text("Live preview").font(.headline).frame(width: 340, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        ForEach(PanelLayout.Preset.allCases, id: \.self) { preset in
                            let option = draft.applying(preset)
                            let selected = draft == option
                            Button { draft = option } label: {
                                Text(AppLanguage.current.text(preset.rawValue))
                                    .fontWeight(selected ? .semibold : .regular)
                                    .frame(maxWidth: .infinity, minHeight: 26)
                                    .background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.055),
                                                in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(selected ? Color.accentColor.opacity(0.65) : .clear))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    Text("Drag to reorder. Turn off a module to hide it.")
                        .font(.callout).foregroundStyle(.secondary)
                    List {
                        ForEach(draft.order, id: \.self) { module in row(module) }
                            .onMove { draft.order.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .listStyle(.plain)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)))
                    if draft.visible.isEmpty {
                        Text("Choose at least one module.").foregroundStyle(.red).font(.callout)
                    } else {
                        Text("Account switches also update Dashboard → Accounts. Widgets stay unchanged.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity)
                Divider()
                GeometryReader { proxy in
                    ScrollViewReader { scroll in
                        MenuContent(preview: draft, previewHeight: proxy.size.height)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
                            .onChange(of: draft) { old, new in
                                // Reveal an edit even when its row starts below the fold.
                                if let target = new.revealAfterEditing(old) {
                                    scroll.scrollTo(target)
                                }
                            }
                    }
                }.frame(width: 340)
            }
            Divider()
            HStack {
                Button("Restore defaults") { draft = PanelLayout() }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Apply layout") {
                    draft.save()
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.visible.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 730, minHeight: 430)
        .environment(\.locale, language.locale)
        .onChange(of: showCodex) { _, value in draft.setVisible(.codex, value) }
        .onChange(of: showClaude) { _, value in draft.setVisible(.claude, value) }
        .onChange(of: showAntigravity) { _, value in draft.setVisible(.antigravity, value) }
    }

    private func row(_ module: PanelModule) -> some View {
        let name = module.title(skin)
        let visible = !draft.hidden.contains(module)
        let index = draft.order.firstIndex(of: module) ?? 0
        return HStack(spacing: 9) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
            Image(systemName: module.symbol).frame(width: 18)
            Text(verbatim: name).lineLimit(1).minimumScaleFactor(0.82)
            if module == .activity || module == .models {
                let expanded = module == .activity ? $draft.activityExpanded : $draft.modelsExpanded
                Button { expanded.wrappedValue.toggle() } label: {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.caption).frame(width: 16, height: 20)
                }
                .buttonStyle(.borderless)
                .disabled(!visible)
                .help(Text(expanded.wrappedValue ? "Collapse" : "Expand"))
            }
            Spacer(minLength: 2)
            Button { draft.order.swapAt(index, index - 1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(index == 0).help("Move up")
            Button { draft.order.swapAt(index, index + 1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(index == draft.order.count - 1).help("Move down")
            Toggle("", isOn: Binding(get: { !draft.hidden.contains(module) },
                                     set: { draft.setVisible(module, $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(AppLanguage.current.format("Show %@", name))
        }
        .foregroundStyle(visible ? .primary : .secondary)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}
