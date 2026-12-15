import SwiftUI

struct SkinFittingRoom: View {
    @State var skin: MenuSkin
    @State var design: QuotaDesign
    @State var concentric: Bool
    let apply: (MenuSkin, QuotaDesign, Bool) -> Void

    @State private var classicBackground = ClassicBackground(rawValue: UserDefaults.standard.string(forKey: ClassicBackground.key) ?? "") ?? .system
    @State private var cloth = Tablecloth(rawValue: UserDefaults.standard.string(forKey: Tablecloth.key) ?? "") ?? .plain
    @State private var remaining = 72.0
    @State private var sampleDate = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var previewScheme: ColorScheme { skin == .biscuitJournal ? cloth.panelScheme(scheme) : (skin.forcedScheme ?? scheme) }
    private var palette: MenuPalette { skin.palette(previewScheme, cloth: cloth) }
    private var accent: Color { scheme == .dark ? Color(red: 0.71, green: 0.83, blue: 0.56) : Color(red: 0.31, green: 0.43, blue: 0.21) }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Skin fitting room").font(.title2.bold())
                Spacer()
                HStack {
                    Text("Live preview").font(.headline)
                    Spacer()
                    Text(verbatim: skin.panelTitle(classicBackground) + " · " + design.title)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(width: 340)
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 10) {
                    ScrollView {
                        options.padding(.trailing, 10).padding(.vertical, 3)
                    }.id(showingAll)
                    Divider()
                    Button {
                        showingAll.toggle()
                    } label: {
                        HStack {
                            if showingAll {
                                Label("Back to recommendations", systemImage: "arrow.left")
                            } else {
                                Label("View all options", systemImage: "slider.horizontal.3")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(accent).font(.headline)
                    .padding(.trailing, 10)
                }.frame(minWidth: 314, maxWidth: 420)
                Divider()
                VStack(spacing: 10) {
                    if let hint = previewHint {
                        Label(hint, systemImage: "hand.tap.fill")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                    }
                    preview
                    sampleControl
                }.frame(width: 340)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply style") {
                    if skin == .biscuitJournal {
                        UserDefaults.standard.set(cloth.rawValue, forKey: Tablecloth.key)
                    } else if skin == .system {
                        UserDefaults.standard.set(classicBackground.rawValue, forKey: ClassicBackground.key)
                    }
                    apply(skin, design, concentric)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var previewHint: String? {
        guard !reduceMotion, let action = design.interactionLabel,
              design != .cookies || remaining > 0 else { return nil }
        return AppLanguage.current.format("Click the illustration · %@", action)
    }

    @State private var showingAll = false
    static let shopMeters: [QuotaDesign] = [.cookies, .butterBag, .dots, .cat]
    static let classicMeters: [QuotaDesign] = [.classic, .dial, .garden, .moon]
    private var shop: Bool {
        skin == .biscuitJournal || Self.shopMeters.contains(design)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showingAll {
                Text("All options").font(.headline)
                Picker("Menu panel skin", selection: $skin) {
                    ForEach(MenuSkin.allCases, id: \.self) { item in
                        Text(AppLanguage.current.text(item.title)).tag(item)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Picker("Quota display", selection: $design) {
                    ForEach(QuotaDesign.allCases, id: \.self) { item in
                        HStack {
                            Text(item.title)
                            if !reduceMotion && item.interactionLabel != nil { Image(systemName: "hand.tap") }
                        }.tag(item)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                dialLayout
            } else {
                HStack(spacing: 10) {
                    collectionButton(true)
                    collectionButton(false).frame(width: 113)
                }
                featuredPanel
                Text("Recommended meters").font(.headline)
                if shop {
                    HStack(spacing: 8) {
                        ForEach(Self.shopMeters.prefix(2), id: \.self) { meterTile($0, large: true) }
                    }
                    HStack(spacing: 8) {
                        ForEach(Self.shopMeters.dropFirst(2), id: \.self) { meterTile($0, large: false) }
                    }
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 10) {
                        ForEach(Self.classicMeters, id: \.self) { meterTile($0, large: true) }
                    }
                    dialLayout
                }
            }
            if skin == .biscuitJournal {
                BakeryBackgroundPicker(selection: $cloth)
            } else if skin == .system {
                Text("Background color").font(.headline)
                HStack(spacing: 8) {
                    ForEach(ClassicBackground.allCases, id: \.self) { color in
                        choice(selected: classicBackground == color, action: { classicBackground = color }) {
                            VStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(color.color(scheme) ?? Color(nsColor: .windowBackgroundColor))
                                    .frame(height: 26)
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09)))
                                Text(AppLanguage.current.text(color.title)).font(.caption.weight(.medium))
                            }
                            .padding(5)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var dialLayout: some View {
        if design == .dial {
            Picker("Dial layout", selection: $concentric) {
                Text("Side by side").tag(false)
                Text("Concentric").tag(true)
            }.pickerStyle(.segmented)
        }
    }

    private func collectionButton(_ bakery: Bool) -> some View {
        let target: MenuSkin = bakery ? .biscuitJournal : .system
        let meter: QuotaDesign = bakery ? .cookies : .classic
        return choice(selected: shop == bakery, checkmark: false, action: {
            if shop != bakery || skin != target || !(bakery ? Self.shopMeters : Self.classicMeters).contains(design) {
                skin = target
                design = meter
            }
        }) {
            HStack(spacing: 7) {
                if bakery {
                    Image(systemName: "storefront.fill")
                    Text("Biscuit Shop")
                    Text("Top pick").font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .foregroundStyle(.white)
                        .background(Color(red: 0.62, green: 0.27, blue: 0.08), in: Capsule())
                } else {
                    Label("Classic", systemImage: "slider.horizontal.3")
                }
            }
            .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 43)
        }
    }

    private var featuredPanel: some View {
        let target: MenuSkin = shop ? .biscuitJournal : .system
        let colors = target.palette(scheme, cloth: cloth)
        let backdrop = shop ? colors.background : classicBackground.color(scheme)
        return choice(selected: skin == target, action: {
            skin = target
            let meters = shop ? Self.shopMeters : Self.classicMeters
            if !meters.contains(design) { design = meters[0] }
        }) {
            HStack(spacing: 14) {
                Text(target.panelTitle(classicBackground))
                    .font(.system(size: 18, weight: .bold, design: shop ? .serif : .default))
                Spacer(minLength: 0)
                if shop {
                    VStack(spacing: 5) {
                        Text(verbatim: "NOMMETER").font(.system(size: 9, weight: .bold, design: .monospaced))
                        Divider()
                        ForEach(0..<3, id: \.self) { index in
                            HStack {
                                Capsule().frame(width: index == 1 ? 20 : 28, height: 2)
                                Spacer()
                                Capsule().frame(width: 10, height: 2)
                            }.opacity(0.5)
                        }
                        BearImprint().frame(width: 16, height: 12)
                    }
                    .padding(7).frame(width: 72)
                    .foregroundStyle(Color(red: 0.40, green: 0.25, blue: 0.14))
                    .background(Color(red: 1, green: 0.985, blue: 0.92))
                    .shadow(color: .black.opacity(0.17), radius: 3, y: 2)
                    .rotationEffect(.degrees(7))
                    .accessibilityHidden(true)
                } else {
                    MeterThumbnail(design: .classic, scheme: scheme, palette: colors)
                        .frame(width: 82, height: 36).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(backdrop ?? Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func meterTile(_ item: QuotaDesign, large: Bool) -> some View {
        let target: MenuSkin = shop ? .biscuitJournal : .system
        // Another skin the user picked (Sakura, Night…) stays: a meter tile only changes the meter then.
        let ownSkin = skin != .biscuitJournal && skin != .system
        return choice(selected: design == item && (skin == target || ownSkin), action: {
            if !ownSkin { skin = target }
            design = item
        }) {
            VStack(spacing: 6) {
                MeterThumbnail(design: item, scheme: scheme, palette: target.palette(scheme, cloth: cloth))
                    .frame(width: large ? 100 : 80, height: large ? 51 : 40)
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    Text(item.title).lineLimit(1).minimumScaleFactor(0.75)
                    if !reduceMotion, let action = item.interactionLabel {
                        Image(systemName: "hand.tap.fill").foregroundStyle(accent)
                            .accessibilityLabel(action)
                    }
                }.font(.callout)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: large ? 94 : 84)
        }.help(reduceMotion ? item.title : item.interactionLabel ?? item.title)
    }

    private func choice<Content: View>(selected: Bool, checkmark: Bool = true, action: @escaping () -> Void,
                                       @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return Button(action: action) {
            content()
                .background(selected ? accent.opacity(0.09) : Color.primary.opacity(0.035), in: shape)
                .overlay { shape.strokeBorder(selected ? accent : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 1) }
                .overlay(alignment: .topTrailing) {
                    if selected && checkmark {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold))
                            .symbolRenderingMode(.palette).foregroundStyle(scheme == .dark ? Color.black : .white, accent)
                            .padding(2)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var preview: some View {
        ScrollView {
            VStack(spacing: 10) {
                card("Codex · " + AccountNames.codex("plus"), provider: .codex)
                card("Claude", provider: .claude, scale: 0.6)
                if skin == .biscuitJournal {
                    BiscuitReceipt(summary: Self.sampleReceipt, date: sampleDate, range: .today,
                                   period: AppLanguage.current.text("Today"))
                }
                card("Codex · " + AccountNames.codex("edu"), provider: .codex, scale: 0.25)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(width: 340)
        }
        .frame(width: 340)
        .fontDesign(skin.typeDesign)
        .background {
            if skin == .biscuitJournal {
                BiscuitTablecloth(style: cloth)
            } else if skin == .system {
                classicBackground.color(scheme) ?? Color(nsColor: .windowBackgroundColor)
            } else {
                palette.background ?? Color(nsColor: .windowBackgroundColor)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: skin.cornerRadius))
        .overlay { RoundedRectangle(cornerRadius: skin.cornerRadius).strokeBorder(.primary.opacity(0.1)) }
        .environment(\.bakeryCloth, cloth)
        .environment(\.menuSkin, skin)
        .environment(\.paperDesign, design)
        .environment(\.colorScheme, previewScheme)
    }

    private var sampleControl: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Sample quota left")
                Spacer()
                Text(verbatim: "\(Int(remaining))%").monospacedDigit().bold()
            }
            if skin == .biscuitJournal {
                CrumbSlider(value: $remaining, tint: accent)
            } else {
                Slider(value: Binding(get: { remaining }, set: { remaining = $0.rounded() }), in: 0...100)
                    .frame(height: 30)
                    .accessibilityLabel(Text("Sample quota left"))
                    .accessibilityValue("\(Int(remaining))%")
            }
        }.padding(.horizontal, 6)
    }

    private static let sampleReceipt = CostSummary(
        byProvider: [.codex: Bucket(cost: 12.84, tokens: 2_840_000), .claude: Bucket(cost: 3.60, tokens: 360_000)],
        byCodexAccount: ["plus": Bucket(cost: 8.24, tokens: 1_840_000), "edu": Bucket(cost: 4.60, tokens: 1_000_000)]
    )

    private func card(_ title: String, provider: Provider, scale: Double = 1) -> some View {
        let windows = [
            LimitWindow(usedPercent: 100 - (remaining * scale).rounded(), resetsAt: sampleDate.addingTimeInterval(8280), windowMinutes: 300),
            LimitWindow(usedPercent: 100 - (remaining * scale * 0.48).rounded(), resetsAt: sampleDate.addingTimeInterval(331200), windowMinutes: 10080)
        ]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    ProviderMark(tool: provider == .claude ? .claude : .codex)
                    Text(title).font(.subheadline.weight(.semibold))
                }.modifier(JournalTab())
                Spacer()
            }
            QuotaWindowDisplay(windows: windows, tint: provider == .codex ? palette.codex : palette.claude,
                              design: design, concentric: concentric)
        }
        .modifier(CardBackground(provider: provider))
    }
}

struct MeterThumbnail: View {
    let design: QuotaDesign
    let scheme: ColorScheme
    let palette: MenuPalette

    var body: some View {
        switch design {
        case .classic:
            VStack(spacing: 5) {
                bar(palette.codex, fraction: 0.78)
                bar(palette.claude, fraction: 0.52)
            }.padding(.horizontal, 4)
        case .dial:
            HStack(spacing: 5) {
                ring(palette.codex, fraction: 0.78)
                ring(palette.claude, fraction: 0.52)
            }.padding(3)
        default:
            if let image = IllustratedMeter.image(design, percent: 76, weekly: false, dark: scheme == .dark) {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
    }

    private func bar(_ tint: Color, fraction: CGFloat) -> some View {
        GeometryReader { geo in
            Capsule().fill(tint.opacity(0.15))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: geo.size.width * fraction)
                }
        }.frame(height: 5)
    }

    private func ring(_ tint: Color, fraction: CGFloat) -> some View {
        Circle().stroke(tint.opacity(0.15), lineWidth: 4)
            .overlay {
                Circle().trim(from: 0, to: fraction).stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
    }
}
