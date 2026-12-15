import SwiftUI

enum QuotaDesign: String, CaseIterable {
    case classic = "Classic bars"
    case dial = "珠宝表盘 · Jewel Dial"
    case garden = "温室仪表 · Greenhouse"
    case moon = "月相舷窗 · Lunar Port"
    case studio = "录音棚电表 · Studio VU"
    case dots = "街机点阵 · Dot Matrix"
    case cookies = "小熊饼干盒 · Bear Biscuits"
    case butterBag = "Butter Biscuit Bag"
    case train = "山间小火车 · Mountain Railway"
    case cat = "纸箱探头猫 · Box Kitten"

    // Keep the original raw values as stable identifiers for existing preferences.
    var artworkHeight: CGFloat {
        switch self {
        case .garden: 24
        case .butterBag: ButterBag.size.height
        case .cat: 65
        case .moon, .studio, .dots: 42
        default: 64
        }
    }

    var pairedArtworkWidth: CGFloat {
        switch self {
        case .butterBag: ButterBag.size.width
        default: 83
        }
    }

    var interactionLabel: String? {
        switch self {
        case .butterBag: return AppLanguage.current.text("Open the biscuit bag")
        case .cat: return AppLanguage.current.text("Pet the kitten")
        case .train: return AppLanguage.current.text("Play with the train")
        case .cookies: return AppLanguage.current.text("Play with the biscuits")
        case .moon: return AppLanguage.current.text("Look at the night sky")
        case .studio: return AppLanguage.current.text("Tap out a beat")
        case .dots: return AppLanguage.current.text("Play with the pixel bear")
        default: return nil
        }
    }

    /// The English name, which is also the key for its translations. Raw values carry an older
    /// "Chinese · English" form and stay as they are because saved preferences use them.
    var name: String { rawValue.components(separatedBy: " · ").last ?? rawValue }

    var title: String { AppLanguage.current.text(name) }

    static let preferenceKey = "quotaDesign"
    static func migrateRetiredStyles(_ defaults: UserDefaults = .standard) {
        guard let saved = defaults.string(forKey: preferenceKey) else { return }
        switch saved {
        // The Dachshund Walk meter was retired.
        case "小熊饼干（经典） · Bear Biscuits (Classic)", "腊肠犬散步 · Dachshund Walk":
            defaults.set(Self.cookies.rawValue, forKey: preferenceKey)
        case "海玻璃瓶 · Sea Glass", "孔版花房 · Bloom Press", "和菓子折扇 · Folding Fan", "绒线小铺 · Yarn Shop":
            defaults.set(Self.classic.rawValue, forKey: preferenceKey)
        default: break
        }
    }

    static let concentricKey = "concentricQuotaDials"
}

struct IllustratedMeter: View {
    let design: QuotaDesign
    let percent: Int
    let weekly: Bool
    @Environment(\.colorScheme) private var scheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.menuSkin) private var skin
    @State private var lastReading: Int?
    @State private var filling: Int?
    @State private var taps = 0
    @State private var pose = 0
    @State private var face = 0

    var body: some View {
        Group {
            // With Reduce Motion the reactions don't play, so the meter isn't offered as a button.
            if !reduceMotion, let action = design.interactionLabel, design != .cookies || percent > 0 {
                Button {
                    if let count = Self.showCount(design) {
                        // Random show, never the same one twice in a row.
                        face = taps == 0 ? Int.random(in: 0..<count) : (face + Int.random(in: 1..<count)) % count
                    }
                    taps += 1
                } label: {
                    artwork
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(action)
                .accessibilityLabel(action)
                .task(id: taps) { await playReaction() }
                .onDisappear {
                    taps = 0
                    pose = 0
                }
            } else {
                artwork.accessibilityHidden(true)
            }
        }
        .task(id: design == .cookies && skin == .biscuitJournal && !reduceMotion ? percent : -1) {
            guard design == .cookies, skin == .biscuitJournal, !reduceMotion else {
                lastReading = nil
                filling = nil
                return
            }
            await refill()
        }
        .onDisappear { lastReading = nil; filling = nil }
    }

    // Refill the illustration one biscuit at a time. The number stays current.
    @MainActor private func refill() async {
        let previous = lastReading
        lastReading = percent
        filling = nil
        guard let previous, previous < percent, pose == 0 else { return }
        for step in stride(from: (previous / 10 + 1) * 10, to: min(100, percent), by: 10) {
            guard pose == 0, !Task.isCancelled else { break }
            filling = step
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
        }
        filling = nil
    }

    private var artwork: some View {
        let value = min(100, max(0, filling ?? percent))
        return Group {
            if let image = Self.image(design, percent: value, weekly: weekly, dark: scheme == .dark, pose: pose, showIndex: face) {
                Image(nsImage: image).resizable().scaledToFit()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: design.artworkHeight)
    }

    @MainActor private func playReaction() async {
        guard taps > 0, !Task.isCancelled else { return }
        pose = 0
        guard !reduceMotion else { return }
        let frames: Int
        switch design {
        case .cat: frames = BoxKitten.frameCount
        case .train: frames = SteamTrain.frameCount(show: face)
        default: frames = MeterMotion.frameCount
        }
        for frame in 1...frames {
            pose = frame
            // The original reactions keep their pace; the newer shows run a little longer.
            do { try await Task.sleep(for: .milliseconds(design == .dots ? 55 : (design == .cat ? 32 : (design == .cookies || face != 0 ? 45 : 32)))) }
            catch { return }
        }
        pose = 0
    }

    /// Rendered meters and animation frames. Kitten and butter bag frames are large bitmaps (close to
    /// 1 MB each), so the cache is bounded by memory as well as by count, and keeps a moving frame of these
    /// only when it was slow to draw: the kitten's and the bag's are quicker to draw again.
    private static let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 192
        cache.totalCostLimit = 64 << 20
        return cache
    }()

    private static func bitmap(_ image: NSImage, _ key: NSString, pose: Int, since start: Date) -> NSImage {
        if pose == 0 || Date().timeIntervalSince(start) > 0.012 { store(image, key) }
        return image
    }

    private static func store(_ image: NSImage, _ key: NSString) {
        let pixels = image.representations.map { $0.pixelsWide * $0.pixelsHigh }.max() ?? 0
        // Vector images report no pixels. Their size is 3x the meter's (see the svg below); count them at the
        // 2x they are drawn at.
        let cost = (pixels > 0 ? pixels : Int(image.size.width * 2 / 3) * Int(image.size.height * 2 / 3)) * 4
        images.setObject(image, forKey: key, cost: cost)
    }

    /// Designs whose click reaction is picked at random from several shows.
    static func showCount(_ design: QuotaDesign) -> Int? {
        switch design {
        case .cat: BoxKitten.Show.allCases.count
        case .cookies: BiscuitTin.Show.allCases.count
        case .dots: PixelBear.Reaction.allCases.count
        case .train: SteamTrain.Show.allCases.count
        case .moon: 2
        default: nil
        }
    }

    static func image(_ design: QuotaDesign, percent: Int, weekly: Bool, dark: Bool, pose: Int = 0, showIndex: Int = 0) -> NSImage? {
        let face = pose > 0 ? showCount(design).map { showIndex % $0 } ?? 0 : 0
        let key = "\(design.rawValue)/\(percent)/\(weekly)/\(dark)/\(pose)/\(face)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        let started = Date()
        let fraction = Double(percent) / 100
        let track = dark ? "#514f58" : "#dfd9d9"
        var box = "0 0 120 62"
        let canvasWidth = 120
        var canvasHeight = 62
        var art: String
        switch design {
        case .classic, .dial: return nil
        case .butterBag:
            guard let bag = ButterBag.image(percent: percent, weekly: weekly, frame: pose) else { return nil }
            return bitmap(bag, key, pose: pose, since: started)
        case .cat:
            guard let cat = BoxKitten.image(fraction, weekly: weekly, frame: pose, show: BoxKitten.Show(rawValue: face) ?? .snuggle) else { return nil }
            return bitmap(cat, key, pose: pose, since: started)
        case .train: art = SteamTrain.draw(fraction, weekly: weekly, frame: pose, show: SteamTrain.Show(rawValue: face) ?? .depart)
        case .cookies:
            art = BiscuitTin.draw(percent: percent, weekly: weekly, frame: pose,
                                  show: BiscuitTin.Show(rawValue: face) ?? .flip)
        case .garden:
            box = "0 0 120 23"
            canvasHeight = 23
            let fill = weekly ? "#9aaf79" : "#699572"
            art = """
            <defs><pattern id="veins" width="8" height="8" patternUnits="userSpaceOnUse"><path d="M0 8l8-8" stroke="#eff8dd" opacity=".45" stroke-width="2"/></pattern><clipPath id="bed"><rect x="1" y="5" width="118" height="13" rx="6"/></clipPath></defs>
            <g clip-path="url(#bed)"><rect width="120" height="20" fill="\(track)"/><rect x="1" width="\(118*fraction)" height="20" fill="\(fill)"/><rect x="1" width="\(118*fraction)" height="20" fill="url(#veins)"/></g>
            """
        case .moon:
            art = QuotaArtwork.moon(fraction, percent: percent, frame: pose, show: face)
        case .studio:
            let pulse = MeterMotion.value(pose, stops: [(4, 0.93), (9, -0.64), (13, 0.7), (19, -0.38), (23, 0.25), (32, 0)])
            let needle = fraction + pulse * (pulse > 0 ? 1 - fraction : fraction)
            func point(_ radius: Double, _ t: Double) -> String {
                let angle = Double.pi * (0.84 - 0.68 * t)
                return "\(60 + radius * cos(angle)) \(55 - radius * sin(angle))"
            }
            let ticks = (0...12).map { i in
                let t = Double(i) / 12
                return "<path d='M\(point(43,t)) L\(point(i % 3 == 0 ? 49 : 46,t))' stroke='#57483a'/>"
            }.joined()
            art = "<rect x='2' y='2' width='116' height='58' rx='7' fill='#efdfbb'/>" + ticks + "<path d='M60 55L\(point(41,needle))' stroke='#ad4732' stroke-width='2.4'/><circle cx='60' cy='55' r='3' fill='#4b3c32'/>"
        case .dots:
            art = PixelBear.screen(percent: percent, frame: pose, reaction: face)
        }
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='\(box)' width='\(canvasWidth * 3)' height='\(canvasHeight * 3)'>\(art)</svg>"
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        store(image, key)
        return image
    }

}

struct QuotaWindows: View {
    let windows: [LimitWindow]
    let tint: Color
    @AppStorage(QuotaDesign.preferenceKey) private var design = QuotaDesign.classic
    @AppStorage(QuotaDesign.concentricKey) private var concentric = false

    var body: some View {
        QuotaWindowDisplay(windows: windows, tint: tint, design: design, concentric: concentric)
    }
}

struct QuotaWindowDisplay: View {
    let windows: [LimitWindow]
    let tint: Color
    let design: QuotaDesign
    let concentric: Bool
    @Environment(\.menuSkin) private var skin
    @State private var selectedWindow = 0

    var body: some View {
        if design == .classic && skin != .journal {
            ForEach(windows.indices, id: \.self) { i in UsageBar(window: windows[i], tint: tint) }
        } else if design == .train {
            if !windows.isEmpty { illustratedWindows }
        } else {
            ForEach(Array(stride(from: 0, to: windows.count, by: 2)), id: \.self) { first in
                let indices = first..<min(first + 2, windows.count)
                if design == .dial && concentric {
                    HStack(spacing: 12) {
                        ZStack {
                            ForEach(indices, id: \.self) { i in
                                let inner = i != first
                                ring(percent(windows[i]), tint: inner ? .pink : tint)
                                    .padding(inner ? 9 : 0)
                            }
                        }
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(indices, id: \.self) { i in
                                let window = windows[i]
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Circle().fill(i == first ? tint : Color.pink)
                                            .frame(width: 6, height: 6)
                                        Text(title(window)).font(.caption.weight(.medium))
                                        reading(percent(window))
                                        Spacer(minLength: 2)
                                        reset(window)
                                    }
                                    QuotaPaceNote(pace: window.pace())
                                }.accessibilityElement(children: .combine)
                            }
                        }
                    }
                } else {
                    HStack(alignment: skin == .journal ? .quotaReading : .top, spacing: 8) {
                        ForEach(indices, id: \.self) { i in
                            switch design {
                            case .classic:
                                UsageBar(window: windows[i], tint: tint, compact: true)
                            case .cookies, .garden, .dial:
                                column(windows[i], single: windows.count == 1)
                            default:
                                illustratedCell(windows[i], single: windows.count == 1)
                                    .padding(.leading, design == .butterBag && i == first ? 5 : 0)
                            }
                        }
                        if indices.count == 1 && windows.count > 1 {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity).frame(height: 0)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.top, design == .butterBag && first == 0 ? -4 : 0)
                }
            }
        }
    }

    private func percent(_ window: LimitWindow) -> Int {
        Int((100 - min(100, max(0, window.effectiveUsed()))).rounded())
    }

    private func ring(_ percent: Int, tint: Color) -> some View {
        ZStack {
            Circle().stroke(tint.opacity(0.20), lineWidth: 4)
            if percent > 0 {
                Circle().trim(from: 0, to: Double(percent) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }.padding(2)
    }

    private func title(_ window: LimitWindow) -> String {
        window.displayLabel ?? (window.windowMinutes == 300 ? AppLanguage.current.text("5h") : Fmt.windowName(window.windowMinutes))
    }

    private func reading(_ remaining: Int) -> some View {
        Text(AppLanguage.current.format("%ld%% left", remaining)).font(.callout.weight(.semibold).monospacedDigit())
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(remaining <= 10 ? Color.red : Color.primary)
            .alignmentGuide(.quotaReading) { $0[.firstTextBaseline] }
    }

    private func reset(_ window: LimitWindow) -> some View {
        Text(Fmt.countdown(to: window.resetsAt)).font(.caption2).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var illustratedWindows: some View {
        let active = windows.indices.contains(selectedWindow) ? selectedWindow : 0
        let window = windows[active]
        return HStack(spacing: 8) {
            IllustratedMeter(design: design, percent: percent(window), weekly: window.windowMinutes >= 10080)
                .id("\(design.rawValue)/\(active)")
                .frame(width: 128)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(windows.indices, id: \.self) { i in
                    let item = windows[i]
                    Button {
                        selectedWindow = i
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(title(item)).font(.caption.weight(.medium)).fixedSize()
                                    Spacer(minLength: 0)
                                    reset(item).fixedSize()
                                    reading(percent(item)).fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text(title(item)).font(.caption.weight(.medium))
                                        Spacer(minLength: 0)
                                        reading(percent(item)).fixedSize()
                                    }
                                    reset(item)
                                }
                            }
                            QuotaPaceNote(pace: item.pace())
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(i == active ? tint.opacity(0.10) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == active ? .isSelected : [])
                    .help("Show this quota in the illustration")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func illustratedCell(_ window: LimitWindow, single: Bool) -> some View {
        let remaining = percent(window)
        let artwork = IllustratedMeter(design: design, percent: remaining, weekly: window.windowMinutes >= 10080)
            .id(design)
            .frame(width: design.pairedArtworkWidth)
        let value = VStack(alignment: .leading, spacing: 1) {
            Text(title(window)).font(.caption.weight(.medium))
            reading(remaining)
        }
        .accessibilityElement(children: .combine)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                artwork
                VStack(alignment: .leading, spacing: 2) {
                    value
                    if single {
                        reset(window)
                        QuotaPaceNote(pace: window.pace())
                    }
                }
            }
            if !single {
                reset(window)
                QuotaPaceNote(pace: window.pace())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func column(_ window: LimitWindow, single: Bool) -> some View {
        let remaining = percent(window)
        let label = title(window)
        let artwork = IllustratedMeter(design: design, percent: remaining, weekly: window.windowMinutes >= 10080)
            .id(design)
        let details = VStack(spacing: 3) {
            if design == .dial {
                HStack(spacing: 6) {
                    ring(remaining, tint: tint).frame(width: 44, height: 44).overlay {
                        VStack(spacing: 0) {
                            Text("\(remaining)%").font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(remaining <= 10 ? Color.red : Color.primary)
                                .alignmentGuide(.quotaReading) { $0[.firstTextBaseline] }
                            Text("left").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.caption.weight(.medium))
                        reset(window)
                    }.multilineTextAlignment(.leading)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 4) {
                    Text(label).font(.caption.weight(.medium))
                    reading(remaining)
                }
                reset(window)
            }
            QuotaPaceNote(pace: window.pace())
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        let layout = single && design != .dial ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 3))
        return layout {
            if design != .dial { artwork }
            details
        }
        .frame(maxWidth: .infinity)
    }
}
