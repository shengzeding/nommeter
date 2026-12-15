import SwiftUI

private let metal = Color(red: 0.34, green: 0.52, blue: 0.47)
private let mint = Color(red: 0.78, green: 0.86, blue: 0.77)
private let parchment = Color(red: 1, green: 0.94, blue: 0.80)
private let ink = Color(red: 0.28, green: 0.21, blue: 0.16)

struct BiscuitWidgetView: View {
    let account: WidgetSnapshot.Account?
    let date: Date
    let language: AppLanguage

    private enum Reading {
        case available(Double), awaitingReset, missing

        init(_ window: WidgetSnapshot.Quota?, at date: Date) {
            guard let window, window.used.isFinite else { self = .missing; return }
            if let reset = window.resetsAt, reset <= date { self = .awaitingReset; return }
            self = .available(1 - min(100, max(0, window.used)) / 100)
        }

        func label(_ language: AppLanguage) -> String {
            switch self {
            case .available(let fraction): fraction.formatted(.percent.precision(.fractionLength(0)).locale(language.locale))
            case .awaitingReset: language.text("Refresh due")
            case .missing: "—"
            }
        }
    }

    var body: some View {
        let upper = Reading(account?.session, at: date)
        let lower = Reading(account?.weekly, at: date)
        let title = account?.name ?? language.text("Quota")
        GeometryReader { geo in
            let scale = min(geo.size.width, geo.size.height) / 160
            VStack(spacing: 0) {
                VStack(spacing: 3) {
                    HStack(spacing: 3) {
                        Text(title).font(.system(size: 11, weight: .semibold, design: .serif))
                        if account?.stale == true {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(.orange)
                                .accessibilityLabel(language.text("May be out of date"))
                        }
                    }
                    HStack(spacing: 0) {
                        stamp(language.text("5h stamp"), reading: upper)
                        Rectangle().fill(metal.opacity(0.4)).frame(width: 1, height: 15)
                        stamp(language.text("Weekly"), reading: lower)
                    }
                }
                .padding(.horizontal, 8)
                .frame(width: 144, height: 53)
                .background(parchment, in: RoundedRectangle(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(metal.opacity(0.5), lineWidth: 0.7).padding(3) }
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(metal, lineWidth: 2) }

                HStack(spacing: 68) {
                    ForEach(0..<2) { _ in Capsule().fill(metal.gradient).frame(width: 14, height: 5) }
                }

                VStack(spacing: 3) {
                    shelf(upper, cocoa: false)
                    shelf(lower, cocoa: true)
                }
                .padding(5)
                .background(mint.gradient, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(metal, lineWidth: 1.5) }
                .compositingGroup()
                .shadow(color: metal.opacity(0.8), radius: 0, y: 2)
            }
            .foregroundStyle(ink)
            .frame(width: 160, height: 160)
            .scaleEffect(scale)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(language.format("5-hour quota left: %@, weekly quota left: %@", upper.label(language), lower.label(language))))
    }

    private func stamp(_ title: String, reading: Reading) -> some View {
        HStack(spacing: 3) {
            Text(title).font(.system(size: 9, design: .rounded))
            Text(reading.label(language)).font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity)
    }

    private func shelf(_ reading: Reading, cocoa: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(parchment)
            if case .available(let fraction) = reading {
                HStack(spacing: 2) {
                    ForEach(0..<5) { index in
                        let fill = max(0, min(1, 5 * fraction - Double(index)))
                        ZStack {
                            Ellipse().fill(Color(red: 0.89, green: 0.80, blue: 0.64))
                                .overlay { Ellipse().strokeBorder(ink.opacity(0.10), lineWidth: 0.7) }
                                .frame(width: 22, height: 22)
                            Biscuit(cocoa: cocoa)
                                .mask(alignment: .leading) { Rectangle().frame(width: 24 * fill) }
                        }
                        .frame(width: 24, height: 26)
                    }
                }
            } else {
                Text(language.text("Awaiting quota"))
                    .font(.system(size: 10, design: .rounded)).foregroundStyle(ink.opacity(0.7))
            }
        }
        .frame(width: 134, height: 31)
    }
}

private struct Biscuit: View {
    let cocoa: Bool

    var body: some View {
        Image(nsImage: cocoa ? Self.weekly : Self.session)
            .resizable()
            .frame(width: 24, height: 26)
    }

    private static let session = image(weekly: false)
    private static let weekly = image(weekly: true)

    private static func image(weekly: Bool) -> NSImage {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="-11 -12 22 24" width="96" height="104">
        <defs>\(BiscuitArtwork.definitions(weekly: weekly))</defs>
        <path d="\(BiscuitArtwork.bear)" transform="translate(0 \(BiscuitArtwork.thickness))" fill="\(BiscuitArtwork.crust)"/>
        <path d="\(BiscuitArtwork.bear)" fill="url(#baked)"/>
        \(BiscuitArtwork.face(index: 0))
        </svg>
        """
        return NSImage(data: Data(svg.utf8)) ?? NSImage(size: NSSize(width: 24, height: 26))
    }
}
