import SwiftUI
import ImageIO

struct FocusOvenArt: View {
    let bake: FocusBake?
    let date: Date
    var idleMinutes = 25
    var reservesShopkeeperSpace = true

    static let oven = Bundle.main.url(forResource: "FocusOven", withExtension: "webp").flatMap(NSImage.init(contentsOf:))
    private static let shopkeeper = Bundle.main.url(forResource: "ShopkeeperPerched", withExtension: "webp").flatMap(NSImage.init(contentsOf:))
    private static let cookie: NSImage? = {
        guard let url = Bundle.main.url(forResource: "ButterBag", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let atlas = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let face = atlas.cropping(to: CGRect(x: 533, y: 127, width: 259, height: 191))
        else { return nil }
        return NSImage(cgImage: face, size: NSSize(width: 259, height: 191))
    }()

    var body: some View {
        GeometryReader { proxy in
            let companion = bake == nil ? nil : Self.shopkeeper
            // The enamel artwork ends at 92% of the square. Use its transparent
            // bottom margin as part of the space for the bear above the roof.
            let top: CGFloat = reservesShopkeeperSpace ? -0.19 : 0
            let bottom: CGFloat = reservesShopkeeperSpace ? 0.94 : 1
            let side = min(proxy.size.width, proxy.size.height / (bottom - top))
            ZStack(alignment: .topLeading) {
                if let oven = Self.oven {
                    Image(nsImage: oven).resizable().frame(width: side, height: side)
                }
                if let companion {
                    Image(nsImage: companion).resizable().scaledToFit()
                        .frame(width: side * 0.36, height: side * 0.30, alignment: .bottom)
                        .shadow(color: .black.opacity(0.16), radius: side * 0.004, y: side * 0.006)
                        .position(x: side * 0.67, y: side * 0.002)
                        .accessibilityHidden(true)
                }
                if let bake, let cookie = Self.cookie {
                    let progress = bake.progress(at: date)
                    let mini = bake.biscuit == .mini
                    let sandwich = bake.biscuit == .sandwich
                    // The tray floor runs from y = 0.46 to 0.555. Anchor every
                    // biscuit to the same spot and stack the filling upwards.
                    let width = side * (mini ? 0.19 : 0.255)
                    let height = width * 0.46
                    let face = Image(nsImage: cookie).resizable()
                        .frame(width: width, height: height)
                    ZStack {
                        Ellipse()
                            .fill(Color(red: 0.38, green: 0.17, blue: 0.04).opacity(0.38))
                            .frame(width: width * 0.99, height: height * 0.83)
                            .blur(radius: side * 0.007)
                            .offset(y: side * 0.013)
                        ZStack {
                            if !sandwich {
                                face.brightness(-0.18).offset(y: side * 0.006)
                            } else {
                                face.brightness(-0.30)
                                face.colorMultiply(.yellow).brightness(0.48).offset(y: -side * 0.013)
                            }
                            face.colorMultiply(bake.biscuit == .cocoa ? Color(red: 0.67, green: 0.50, blue: 0.42) : .white)
                                .offset(y: sandwich ? -side * 0.026 : 0)
                        }
                        .saturation(0.25 + 0.95 * progress)
                        .brightness(0.24 * (1-progress))
                    }
                    .position(x: side * 0.50, y: side * 0.485)
                }
                Group {
                    if let bake, date < bake.end {
                        Text(timerInterval: bake.start...bake.end, countsDown: true, showsHours: false)
                    } else {
                        Text(verbatim: bake == nil ? String(format: "%02d:00", idleMinutes) : "00:00")
                    }
                }
                .font(.system(size: side*0.068, weight: .medium, design: .monospaced))
                .monospacedDigit().foregroundStyle(Color(red: 1, green: 0.91, blue: 0.68))
                .multilineTextAlignment(.center).frame(width: side*0.215)
                .position(x: side*0.50, y: side*0.753)
            }
            .frame(width: side, height: side)
            .position(x: proxy.size.width/2, y: proxy.size.height/2 + (1 - top - bottom) * side/2)
        }
    }
}
