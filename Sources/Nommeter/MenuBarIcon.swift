import AppKit

/// Which glyph the menu bar shows. Stored as a string:
/// "" = default bars, "follow" = match the quota display, otherwise a `QuotaDesign` raw value.
enum MenuBarIconStyle {
    static let key = "menuBarIconStyle"
    static let follow = "follow"
    /// Quota designs that have a menu bar glyph. Any other design shows the default bars.
    static let designs: [QuotaDesign] = [.dial, .moon, .studio, .dots, .train, .cat]

    static func resolve(_ choice: String, quotaDesign: QuotaDesign) -> QuotaDesign {
        let design = choice == follow ? quotaDesign : QuotaDesign(rawValue: choice) ?? .classic
        return designs.contains(design) ? design : .classic
    }

    /// The stored choice, or the default if it names a glyph that no longer exists.
    static func sanitized(_ choice: String) -> String {
        choice == follow || designs.contains(where: { $0.rawValue == choice }) ? choice : ""
    }
}

/// Small monochrome (template) glyphs, one per quota design.
/// `session` / `weekly` are the remaining fractions (0…1), nil when unknown.
enum MenuBarGlyph {
    static func make(_ design: QuotaDesign, session: Double?, weekly: Double?) -> NSImage {
        guard MenuBarIconStyle.designs.contains(design) else { return MeterIcon.make(session: session, weekly: weekly) }
        let s = session.map { min(max($0, 0), 1) }
        let w = weekly.map { min(max($0, 0), 1) }
        let width: CGFloat
        switch design {
        case .dial: width = 16
        case .studio: width = 20
        case .train: width = 26
        default: width = 31
        }
        let img = NSImage(size: NSSize(width: width, height: 16), flipped: false) { _ in
            draw(design, s, w)
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: drawing helpers

    private static let dim = NSColor.black.withAlphaComponent(0.3)
    private static let ink = NSColor.black

    /// Draws `path` dimmed, then the remaining part solid, clipped to `clip`.
    private static func filled(_ path: NSBezierPath, clip: NSRect?) {
        dim.setFill(); path.fill()
        guard let clip else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: clip).addClip()
        ink.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Clip rect that keeps the left `f` of `box`.
    private static func leftToRight(_ box: NSRect, _ f: Double?) -> NSRect? {
        guard let f, f > 0 else { return nil }
        return NSRect(x: box.minX - 1, y: box.minY - 1, width: box.width * f + 1, height: box.height + 2)
    }

    /// Two glyphs side by side: session on the left, weekly on the right.
    private static func pair(_ f1: Double?, _ f2: Double?, cell: CGFloat = 14, gap: CGFloat = 3,
                             _ glyph: (_ origin: CGFloat, _ f: Double?) -> Void) {
        glyph(0, f1)
        glyph(cell + gap, f2)
    }

    private static func draw(_ design: QuotaDesign, _ s: Double?, _ w: Double?) {
        switch design {
        case .dial: dial(s, w)
        case .moon: pair(s, w) { moon(x: $0, $1) }
        case .studio: studio(s, w)
        case .dots: pair(s, w) { dots(x: $0, $1) }
        case .train: train(s, w)
        case .cat: pair(s, w) { cat(x: $0, $1) }
        default: break
        }
    }

    // MARK: glyphs

    /// Concentric rings: outer = session, inner = weekly.
    private static func dial(_ s: Double?, _ w: Double?) {
        func ring(_ r: CGFloat, _ lw: CGFloat, _ f: Double?) {
            let c = NSPoint(x: 8, y: 8)
            let track = NSBezierPath(); track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
            track.lineWidth = lw; dim.setStroke(); track.stroke()
            guard let f, f > 0 else { return }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 360 * f, clockwise: true)
            arc.lineWidth = lw; arc.lineCapStyle = .round; ink.setStroke(); arc.stroke()
        }
        ring(6.6, 2.4, s)
        ring(2.9, 1.8, w)
    }

    private static func moon(x: CGFloat, _ f: Double?) {
        let r: CGFloat = 6.5, c = NSPoint(x: x + 7, y: 8)
        dim.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
        guard let f, f > 0 else { return }
        let lit = NSBezierPath()
        lit.move(to: NSPoint(x: c.x, y: c.y + r))
        lit.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: -90, clockwise: true)
        // Terminator: half an ellipse from the bottom back to the top.
        let rx = abs(2 * f - 1) * r, side: CGFloat = f < 0.5 ? 1 : -1
        for i in 0...16 {
            let t = -Double.pi / 2 + Double.pi * Double(i) / 16
            lit.line(to: NSPoint(x: c.x + side * rx * cos(t), y: c.y + r * sin(t)))
        }
        lit.close()
        ink.setFill(); lit.fill()
    }

    /// VU meter: needle = session, thin bar underneath = weekly.
    private static func studio(_ s: Double?, _ w: Double?) {
        let c = NSPoint(x: 10, y: 4.5), r: CGFloat = 10
        func angle(_ t: Double) -> CGFloat { CGFloat(180 * (0.84 - 0.68 * t)) }
        let scale = NSBezierPath()
        scale.appendArc(withCenter: c, radius: r, startAngle: angle(0), endAngle: angle(1), clockwise: true)
        scale.lineWidth = 1.3; dim.setStroke(); scale.stroke()
        for i in 0...4 {
            let a = angle(Double(i) / 4) * .pi / 180
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: c.x + (r - 2.2) * cos(a), y: c.y + (r - 2.2) * sin(a)))
            tick.line(to: NSPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            tick.lineWidth = 1; dim.setStroke(); tick.stroke()
        }
        if let s {
            let a = angle(s) * .pi / 180
            let needle = NSBezierPath()
            needle.move(to: c); needle.line(to: NSPoint(x: c.x + (r + 0.5) * cos(a), y: c.y + (r + 0.5) * sin(a)))
            needle.lineWidth = 1.7; needle.lineCapStyle = .round; ink.setStroke(); needle.stroke()
        }
        ink.setFill(); NSBezierPath(ovalIn: NSRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2)).fill()
        let box = NSRect(x: 1, y: 0.5, width: 18, height: 2)
        filled(NSBezierPath(roundedRect: box, xRadius: 1, yRadius: 1), clip: leftToRight(box, w))
    }

    /// 5×5 dot matrix, lit row by row from the top left.
    private static func dots(x: CGFloat, _ f: Double?) {
        let lit = f.map { Int(($0 * 25).rounded()) } ?? 0
        for i in 0..<25 {
            let col = CGFloat(i % 5), row = CGFloat(i / 5)
            let rect = NSRect(x: x + 0.5 + col * 2.8, y: 13.2 - row * 2.8, width: 2.2, height: 2.2)
            (i < lit ? ink : dim).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5).fill()
        }
    }

    private static func circle(_ cx: CGFloat, _ cy: CGFloat, _ d: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: cx - d / 2, y: cy - d / 2, width: d, height: d))
    }

    /// Draws `body` (in solid ink) as one faded layer when `on`, so overlapping parts don't stack darker.
    private static func faded(_ on: Bool, _ body: () -> Void) {
        guard on, let cg = NSGraphicsContext.current?.cgContext else { body(); return }
        cg.saveGState(); cg.setAlpha(0.3); cg.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        cg.endTransparencyLayer(); cg.restoreGState()
    }

    /// Cuts holes (eyes, windows…) through whatever is already drawn.
    private static func punch(_ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Two little trains (session on top, weekly below); carriages nearest the engine stay lit.
    private static func train(_ s: Double?, _ w: Double?) {
        func row(base b: CGFloat, _ f: Double?) {
            let cars = 3
            let lit = f.map { Int(($0 * Double(cars)).rounded(.up)) } ?? 0
            faded(f == nil) {
                ink.setFill()
                [NSBezierPath(roundedRect: NSRect(x: 20.6, y: b + 2.1, width: 5, height: 3.2), xRadius: 1.6, yRadius: 1.6),   // boiler
                 NSBezierPath(roundedRect: NSRect(x: 17.4, y: b + 2.1, width: 4, height: 4.9), xRadius: 1.1, yRadius: 1.1),    // cab
                 NSBezierPath(roundedRect: NSRect(x: 22.9, y: b + 4.6, width: 1.7, height: 2.3), xRadius: 0.6, yRadius: 0.6),  // chimney
                 circle(19.0, b + 0.95, 1.9), circle(22.0, b + 0.95, 1.9), circle(24.6, b + 0.95, 1.9)].forEach { $0.fill() }
                punch { NSBezierPath(roundedRect: NSRect(x: 18.2, y: b + 4.2, width: 2.4, height: 1.6), xRadius: 0.5, yRadius: 0.5).fill() }
            }
            for i in 0..<cars {
                let x0 = 11.9 - CGFloat(i) * 5.5
                faded(i >= lit) {
                    ink.setFill()
                    NSBezierPath(roundedRect: NSRect(x: x0, y: b + 2.1, width: 4.9, height: 4.0), xRadius: 1.4, yRadius: 1.4).fill()
                    circle(x0 + 1.25, b + 0.95, 1.9).fill(); circle(x0 + 3.65, b + 0.95, 1.9).fill()
                    punch { NSBezierPath(roundedRect: NSRect(x: x0 + 0.9, y: b + 3.9, width: 3.1, height: 1.3), xRadius: 0.5, yRadius: 0.5).fill() }
                }
            }
        }
        row(base: 8.8, s)
        row(base: 0.6, w)
    }

    /// Kitten peeking out of a box: the more is left, the higher it peeks.
    private static func cat(x: CGFloat, _ f: Double?) {
        faded(f == nil) { kitten(x: x, f) }
    }

    private static func kitten(x: CGFloat, _ f: Double?) {
        let color = ink
        let base = -2.6 + 6.4 * CGFloat(f ?? 0.5)   // bottom of the head
        let cx = x + 7
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: x - 1, y: 4.8, width: 16, height: 12)).addClip()
        color.setFill(); color.setStroke()
        NSBezierPath(ovalIn: NSRect(x: x + 1, y: base, width: 12, height: 8.6)).fill()
        for side in [-1.0, 1.0] as [CGFloat] {
            let ear = NSBezierPath()
            ear.move(to: NSPoint(x: cx + side * 5.6, y: base + 5.4))
            ear.line(to: NSPoint(x: cx + side * 5.0, y: base + 10.4))
            ear.line(to: NSPoint(x: cx + side * 1.4, y: base + 8.2))
            ear.close()
            ear.lineJoinStyle = .round; ear.lineWidth = 1
            ear.fill(); ear.stroke()
        }
        punch {
            circle(cx - 2.6, base + 4.0, 1.8).fill(); circle(cx + 2.6, base + 4.0, 1.8).fill()
            let mouth = NSBezierPath()
            mouth.move(to: NSPoint(x: cx - 1.3, y: base + 2.8))
            mouth.curve(to: NSPoint(x: cx, y: base + 2.7), controlPoint1: NSPoint(x: cx - 1.1, y: base + 2.0),
                        controlPoint2: NSPoint(x: cx - 0.2, y: base + 2.0))
            mouth.curve(to: NSPoint(x: cx + 1.3, y: base + 2.8), controlPoint1: NSPoint(x: cx + 0.2, y: base + 2.0),
                        controlPoint2: NSPoint(x: cx + 1.1, y: base + 2.0))
            mouth.lineWidth = 0.6; mouth.lineCapStyle = .round; mouth.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: x + 0.5, y: 0, width: 13, height: 4.2), xRadius: 0.9, yRadius: 0.9).fill()
        punch { NSBezierPath(rect: NSRect(x: x + 0.5, y: 2.9, width: 13, height: 0.6)).fill() }
    }
}
