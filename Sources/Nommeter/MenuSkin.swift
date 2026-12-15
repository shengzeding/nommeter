import SwiftUI

enum MenuSkin: String, CaseIterable {
    case system, journal, biscuitJournal, candy, pocket, dusk, letterpress

    case sakura, lagoon, apricot, bluebell, pistachio, rosewood

    case night

    static let preferenceKey = "menuSkin"

    var title: String {
        switch self {
        case .system: "System"
        case .journal: "Desk Journal"
        case .biscuitJournal: "Biscuit Shop Journal"
        case .candy: "Cream Candy"
        case .pocket: "Pixel Pocket"
        case .dusk: "Moon Jelly"
        case .letterpress: "Ink & Paper"
        case .sakura: "Sakura Soda"
        case .lagoon: "Sea Glass"
        case .apricot: "Apricot Picnic"
        case .bluebell: "Bluebell Mist"
        case .pistachio: "Pistachio Milk"
        case .rosewood: "Rosewood Cocoa"
        case .night: "Night"
        }
    }

    func panelTitle(_ background: ClassicBackground) -> String {
        AppLanguage.current.text(self == .system && background != .system ? background.title : title)
    }

    var typeDesign: Font.Design? {
        switch self {
        case .system, .night: nil
        case .journal, .candy, .dusk, .sakura, .lagoon, .apricot, .bluebell, .pistachio, .rosewood: .rounded
        case .pocket: .monospaced
        case .biscuitJournal, .letterpress: .serif
        }
    }

    var cornerRadius: CGFloat {
        switch self {
        case .system: 10
        case .night: 14
        case .biscuitJournal: 8
        case .journal: 16
        case .candy, .sakura, .lagoon, .apricot, .bluebell, .pistachio, .rosewood: 22
        case .pocket, .letterpress: 5
        case .dusk: 19
        }
    }

    /// Night stays dark even when the system is in light mode.
    var forcedScheme: ColorScheme? { self == .night ? .dark : nil }

    func palette(_ scheme: ColorScheme, cloth: Tablecloth? = nil) -> MenuPalette {
        let dark = scheme == .dark
        switch self {
        case .night:
            return MenuPalette(0x11151F, 0x7FD0DD, 0xF2B46E, cardOpacity: 0.09)
        case .system:
            return MenuPalette(background: nil, codex: .teal, claude: .orange, cardOpacity: 0.05)
        case .biscuitJournal:
            return (cloth ?? Tablecloth.current).palette(scheme)
        case .journal:
            return MenuPalette(dark ? 0x25281F : 0xFAF7EB, dark ? 0xA2CEA7 : 0x4E815F,
                               dark ? 0xF0B693 : 0xAD6846, cardOpacity: 0.13)
        case .candy:
            return MenuPalette(dark ? 0x2C2436 : 0xFFF7FC, dark ? 0xC8AAF4 : 0x8966BF,
                               dark ? 0xFFB09C : 0xBE6B56, cardOpacity: 0.13)
        case .pocket:
            return MenuPalette(dark ? 0x202B24 : 0xEAF3E7, dark ? 0x99CEAB : 0x367654,
                               dark ? 0xE9BC79 : 0x93602D, cardOpacity: 0.11)
        case .dusk:
            return MenuPalette(dark ? 0x202039 : 0xF2F0FF, dark ? 0xAEB7FF : 0x626CC1,
                               dark ? 0xF5ACD5 : 0xAF548C, cardOpacity: 0.14)
        case .sakura:
            return MenuPalette(dark ? 0x35252D : 0xFFE8ED, dark ? 0xBC6AA0 : 0x9F4472,
                               dark ? 0xFFAF91 : 0xA65539, cardOpacity: 0.12)
        case .lagoon:
            return MenuPalette(dark ? 0x183330 : 0xDEF4EF, dark ? 0x76DACA : 0x00786E,
                               dark ? 0xF9BF85 : 0x926035, cardOpacity: 0.12)
        case .apricot:
            return MenuPalette(dark ? 0x3A291E : 0xFFE8CB, dark ? 0xECC397 : 0x8F5934,
                               dark ? 0xFDA8AF : 0xAB4355, cardOpacity: 0.12)
        case .bluebell:
            return MenuPalette(dark ? 0x202D46 : 0xE4ECFF, dark ? 0x9DBDF4 : 0x486CA6,
                               dark ? 0xD9A9DE : 0x88518E, cardOpacity: 0.12)
        case .pistachio:
            return MenuPalette(dark ? 0x2C3221 : 0xECF0D4, dark ? 0xC0D690 : 0x557337,
                               dark ? 0xEAAF8A : 0x915C3F, cardOpacity: 0.12)
        case .rosewood:
            return MenuPalette(dark ? 0x352727 : 0xF1E0D9, dark ? 0xDCADBC : 0x76525D,
                               dark ? 0xF1B58F : 0x99603F, cardOpacity: 0.12)
        case .letterpress:
            return MenuPalette(dark ? 0x2B2726 : 0xF8F1E3, dark ? 0x92BFC9 : 0x3B6C79,
                               dark ? 0xEEAA91 : 0x9C4934, cardOpacity: 0.08)
        }
    }
}

struct MenuPalette {
    let background: Color?
    let codex: Color
    let claude: Color
    let cardOpacity: Double
    /// The secondary sources. The System skin keeps plain system colours; the painted skins use muted,
    /// dusty tones (plum, slate, honey) so their cards and bars sit quietly beside Codex and Claude.
    let workBuddy: Color
    let antigravity: Color
    let opencode: Color
    let copilot: Color
    let qwen: Color
    let kimi: Color
    let deepSeek: Color
    let gemini: Color
    let cline: Color

    init(background: Color?, codex: Color, claude: Color, cardOpacity: Double) {
        self.background = background
        self.codex = codex
        self.claude = claude
        self.cardOpacity = cardOpacity
        workBuddy = .purple
        antigravity = .blue
        opencode = .green
        copilot = .indigo
        qwen = .cyan
        kimi = .pink
        deepSeek = .blue
        gemini = .indigo
        cline = .mint
    }

    init(_ background: UInt32, _ codex: UInt32, _ claude: UInt32, cardOpacity: Double) {
        self.background = Self.color(background)
        self.codex = Self.color(codex)
        self.claude = Self.color(claude)
        self.cardOpacity = cardOpacity
        let r = (background >> 16) & 0xFF, g = (background >> 8) & 0xFF, b = background & 0xFF
        let dark = (r * 299 + g * 587 + b * 114) / 1000 < 0x80
        workBuddy = Self.color(dark ? 0xC4A3C0 : 0x86607F)
        antigravity = Self.color(dark ? 0xA3B8C8 : 0x5F7889)
        opencode = Self.color(dark ? 0xDCC08A : 0xA07F3C)
        copilot = Self.color(dark ? 0xA9A8D6 : 0x5E5D94)
        qwen = Self.color(dark ? 0x9BC9D4 : 0x477E8C)
        kimi = Self.color(dark ? 0xD8A8B4 : 0x965B6B)
        deepSeek = Self.color(dark ? 0x91B5EA : 0x4164A2)
        gemini = Self.color(dark ? 0xB5A8FD : 0x6951BB)
        cline = Self.color(dark ? 0xA4C8A8 : 0x527F59)
    }

    var providerChartStyles: KeyValuePairs<String, Color> {
        [Provider.codex.rawValue: codex, Provider.claude.rawValue: claude,
         Provider.workBuddy.rawValue: workBuddy, Provider.antigravity.rawValue: antigravity,
         Provider.opencode.rawValue: opencode, Provider.copilot.rawValue: copilot,
         Provider.qwen.rawValue: qwen, Provider.kimi.rawValue: kimi, Provider.deepSeek.rawValue: deepSeek, Provider.gemini.rawValue: gemini, Provider.cline.rawValue: cline]
    }

    /// The chart colours for the sources a chart actually draws, in the usual order, so its legend lists no others.
    func chartScale(_ present: some Sequence<Provider>) -> (domain: [String], range: [Color]) {
        let used = Set(present)
        let list = Provider.allCases.filter(used.contains)
        return (list.map(\.rawValue), list.map(tint))
    }

    func tint(_ provider: Provider) -> Color {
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

    fileprivate static func color(_ rgb: UInt32) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }
}

private enum MenuSkinKey: EnvironmentKey {
    static let defaultValue = MenuSkin.system
}

extension EnvironmentValues {
    var menuSkin: MenuSkin {
        get { self[MenuSkinKey.self] }
        set { self[MenuSkinKey.self] = newValue }
    }
}

private enum PaperDesignKey: EnvironmentKey {
    static let defaultValue = QuotaDesign.classic
}

extension EnvironmentValues {
    var paperDesign: QuotaDesign {
        get { self[PaperDesignKey.self] }
        set { self[PaperDesignKey.self] = newValue }
    }
}

struct JournalPaper {
    let page: Color
    let tab: Color
    let edge: Color

    init(_ design: QuotaDesign, scheme: ColorScheme) {
        let dark = scheme == .dark
        let colors: (UInt32, UInt32, UInt32)
        switch design {
        case .cookies:
            colors = dark ? (0x342F28, 0x5A4831, 0xD5A867) : (0xFFFCF3, 0xF8E4B9, 0xBB8743)
        case .cat:
            colors = dark ? (0x322D29, 0x554235, 0xC99870) : (0xFAF5ED, 0xE7CBAA, 0xA57650)
        default:
            colors = dark ? (0x2D302C, 0x424C40, 0xA4B29A) : (0xFFFEF8, 0xE4E9D9, 0x879878)
        }
        page = MenuPalette.color(colors.0)
        tab = MenuPalette.color(colors.1)
        edge = MenuPalette.color(colors.2)
    }
}

struct JournalTab: ViewModifier {
    @Environment(\.bakeryCloth) private var cloth
    @Environment(\.menuSkin) private var skin
    @Environment(\.paperDesign) private var design
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if skin == .biscuitJournal {
            let tint = skin.palette(scheme, cloth: cloth).codex
            content
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 5))
        } else if skin == .journal {
            let paper = JournalPaper(design, scheme: scheme)
            let tab = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                             bottomTrailingRadius: 3, topTrailingRadius: 7)
            content
                .padding(.leading, 9).padding(.trailing, 10).padding(.vertical, 3)
                .background(paper.tab)
                .overlay(alignment: .leading) { Rectangle().fill(paper.edge).frame(width: 2) }
                .clipShape(tab)
        } else {
            content
        }
    }
}

extension VerticalAlignment {
    private enum QuotaReading: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
    }

    static let quotaReading = VerticalAlignment(QuotaReading.self)
}

struct SkinMeter: View {
    let tint: Color
    let fraction: Double
    var segmented = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fillWidth = fraction > 0 ? min(width, max(4, width * fraction)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                Capsule().fill(tint).frame(width: fillWidth)
            }
            .mask {
                if segmented {
                    Canvas { context, size in
                        let count = max(1, Int(size.width / 8))
                        let pitch = size.width / CGFloat(count)
                        for cell in 0..<count {
                            let rect = CGRect(x: CGFloat(cell) * pitch, y: 0,
                                              width: max(0, pitch - 2), height: size.height)
                            context.fill(Path(rect), with: .color(.white))
                        }
                    }
                } else {
                    Rectangle()
                }
            }
        }
        .accessibilityHidden(true)
    }
}

enum Tablecloth: String, CaseIterable {
    static let key = "biscuitTablecloth"
    case plain, strawberry, matcha, blueberry, taro, vanilla, cocoa, gingham, sage, stripe

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .plain
    }

    var patterned: Bool { self == .gingham || self == .sage || self == .stripe }
    func panelScheme(_ scheme: ColorScheme) -> ColorScheme { self == .cocoa ? .dark : scheme }

    var title: LocalizedStringKey {
        switch self {
        case .plain: "Butter cookie"
        case .strawberry: "Strawberry milk"
        case .matcha: "Matcha latte"
        case .blueberry: "Blueberry cream"
        case .taro: "Taro pudding"
        case .vanilla: "Vanilla milk"
        case .cocoa: "Hot chocolate"
        case .gingham: "Gingham"
        case .sage: "Sage plaid"
        case .stripe: "Blue stripe"
        }
    }

    // Background, primary accent, secondary accent and receipt stock.
    private func tones(_ scheme: ColorScheme) -> (UInt32, UInt32, UInt32, UInt32) {
        let dark = scheme == .dark
        switch self {
        case .plain, .gingham, .sage, .stripe:
            return dark ? (0x302A22, 0xACC49A, 0xDEB184, 0x403329) : (0xF3E9D6, 0x597653, 0x956039, 0xFFF9E8)
        case .strawberry:
            return dark ? (0x38262B, 0xF2A7B6, 0xEBC2A1, 0x493138) : (0xF6E1DF, 0xA24860, 0x794C3B, 0xFFF6F3)
        case .matcha:
            return dark ? (0x283127, 0xB7D599, 0xEDBB8C, 0x364032) : (0xE5EBD9, 0x4E6B40, 0x8B5432, 0xF9FBF1)
        case .blueberry:
            return dark ? (0x232F40, 0xA3C5EB, 0xD8B0D8, 0x303E53) : (0xE1E9F3, 0x41638B, 0x805273, 0xF6FAFF)
        case .taro:
            return dark ? (0x31283C, 0xCFB2E8, 0xF0BAA4, 0x40344E) : (0xECE3F1, 0x73558A, 0x904E42, 0xFCF7FF)
        case .vanilla:
            return dark ? (0x302D29, 0xE4BE8F, 0xB3CCAE, 0x403B34) : (0xFAF7EF, 0x86562F, 0x516B54, 0xFFFEFA)
        case .cocoa:
            return dark ? (0x493831, 0xFFDBA9, 0xF8B5A5, 0x5B463C) : (0xE9DCD3, 0x714638, 0x904B44, 0xFFF7EE)
        }
    }

    func palette(_ scheme: ColorScheme) -> MenuPalette {
        let t = tones(scheme)
        return MenuPalette(t.0, t.1, t.2, cardOpacity: 0.08)
    }
    func paper(_ scheme: ColorScheme) -> Color { MenuPalette.color(tones(scheme).3) }
}

private enum BakeryClothKey: EnvironmentKey {
    static let defaultValue = Tablecloth.plain
}

extension EnvironmentValues {
    var bakeryCloth: Tablecloth {
        get { self[BakeryClothKey.self] }
        set { self[BakeryClothKey.self] = newValue }
    }
}

struct BakeryBackgroundPicker: View {
    @Binding var selection: Tablecloth
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("Background color").font(.headline)
                Spacer()
                Text(selection.title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(Tablecloth.allCases.filter { !$0.patterned }, id: \.self) { style in
                    swatch(style, shape: Circle()).frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 12) {
                Text("Tablecloth").font(.subheadline.weight(.semibold))
                ForEach(Tablecloth.allCases.filter(\.patterned), id: \.self) { style in
                    swatch(style, shape: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
    }

    private func swatch<S: InsettableShape>(_ style: Tablecloth, shape: S) -> some View {
        let selected = style == selection
        let ink = style.palette(style.panelScheme(scheme)).codex
        return Button { selection = style } label: {
            BiscuitTablecloth(style: style)
                .frame(maxWidth: style.patterned ? .infinity : 32, maxHeight: .infinity)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.14)))
                .padding(3)
                .overlay(shape.strokeBorder(selected ? Color.primary.opacity(0.78) : .clear, lineWidth: 1.5))
                .overlay {
                    if selected {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(ink)
                            .frame(width: 19, height: 19)
                            .background(style.paper(style.panelScheme(scheme)), in: Circle())
                    }
                }
                .frame(height: 38)
                .contentShape(shape)
        }
        .buttonStyle(.plain).help(Text(style.title)).accessibilityLabel(Text(style.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Draw the cloth once behind the scrolling pages, so the weave stays put.
struct BiscuitTablecloth: View {
    let style: Tablecloth
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if !style.patterned {
            style.palette(style.panelScheme(scheme)).background
        } else {
            Canvas { context, size in
                let dark = scheme == .dark
                let bounds = CGRect(origin: .zero, size: size)
                let base = MenuPalette.color(dark ? 0x403933 : 0xFFF8E9)
                context.fill(Path(bounds), with: .color(base))

                // Overlay warp and weft so intersections pick up more dye.
                func bands(_ dye: UInt32, _ opacity: Double, every step: CGFloat,
                           width: CGFloat, offset: CGFloat = 0, verticalOnly: Bool = false) {
                    let ink = GraphicsContext.Shading.color(MenuPalette.color(dye).opacity(opacity))
                    var warp = Path()
                    for x in stride(from: offset, to: size.width, by: step) {
                        warp.addRect(CGRect(x: x, y: 0, width: width, height: size.height))
                    }
                    context.fill(warp, with: ink)
                    if verticalOnly { return }
                    var weft = Path()
                    for y in stride(from: offset, to: size.height, by: step) {
                        weft.addRect(CGRect(x: 0, y: y, width: size.width, height: width))
                    }
                    context.fill(weft, with: ink)
                }

                switch style {
                case .plain, .strawberry, .matcha, .blueberry, .taro, .vanilla, .cocoa: break
                case .gingham:
                    bands(dark ? 0xC75B50 : 0xB82428, 0.26, every: 20, width: 10)
                case .sage:
                    let green: UInt32 = dark ? 0x93AD87 : 0x426B50
                    bands(green, 0.16, every: 32, width: 12)
                    bands(green, 0.3, every: 32, width: 1, offset: 2)
                    bands(green, 0.3, every: 32, width: 1, offset: 9)
                    bands(dark ? 0xFFD593 : 0xB17226, 0.32, every: 32, width: 1, offset: 21)
                case .stripe:
                    let blue: UInt32 = dark ? 0x90BBDD : 0x214F78
                    bands(blue, 0.46, every: 16, width: 4, offset: 4, verticalOnly: true)
                    bands(blue, 0.62, every: 16, width: 1, offset: 2, verticalOnly: true)
                    bands(blue, 0.62, every: 16, width: 1, offset: 9, verticalOnly: true)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A background only. The system panel keeps its typography, meters and Pomodoro timer.
enum ClassicBackground: String, CaseIterable {
    static let key = "classicBackground"
    case system, oat, mint, mist, lilac

    var title: String {
        switch self {
        case .system: "System"
        case .oat: "Oat"
        case .mint: "Mint"
        case .mist: "Mist blue"
        case .lilac: "Lilac"
        }
    }

    func color(_ scheme: ColorScheme) -> Color? {
        let dark = scheme == .dark
        switch self {
        case .system: return nil
        case .oat: return MenuPalette.color(dark ? 0x322C26 : 0xFAF2E4)
        case .mint: return MenuPalette.color(dark ? 0x20332D : 0xE3F3EA)
        case .mist: return MenuPalette.color(dark ? 0x202E42 : 0xE4EFFB)
        case .lilac: return MenuPalette.color(dark ? 0x30293E : 0xF0E9FA)
        }
    }
}
