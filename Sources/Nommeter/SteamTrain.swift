import Foundation

/// The Mountain Railway meter: a little tank engine whose place along the line shows the quota left.
/// The body outlines were drawn as cubic Béziers in Cairo and exported as SVG path data. Wheels,
/// rods, body, chimney and steam are separate layers, so each part can react in its own time.
enum SteamTrain {
    enum Show: Int, CaseIterable {
        case depart   // whistle, wheel slip, chuff off to the right, come round and brake into place
        case whistle  // a jolt and a big burst of steam
        case rattle   // rock over the points
        case bird     // a bird lands on the roof, sings, flies off
    }

    static func frameCount(show: Int) -> Int {
        show == Show.depart.rawValue ? 64 : MeterMotion.frameCount
    }

    /// Engine-local outlines (x to the right, rail top at y = 3), traced in Cairo.
    private enum Part {
        static let cab = "M-21.4-4.6L-21.4-18.2C-19.2-20.9-11.2-20.9-9-18.2L-9-4.6Z"
        static let roof = "M-23.2-17.9C-20.6-22.5-9.8-22.5-7.2-17.9C-7.2-17-7.6-16.7-8-16.9C-10.6-20.6-19.8-20.6-22.4-16.9C-22.8-16.7-23.2-17-23.2-17.9Z"
        static let window = "M-17.2-17L-14.8-17C-13.59-17-12.6-16.02-12.6-14.8L-12.6-12.4C-12.6-12.07-12.87-11.8-13.2-11.8L-18.8-11.8C-19.13-11.8-19.4-12.07-19.4-12.4L-19.4-14.8C-19.4-16.02-18.41-17-17.2-17Z"
        static let boiler = "M-9.4-13.6L5.4-13.6L5.4-6L-9.4-6Z"
        static let smokebox = "M5-14.1L9.4-14.1C11.3-14.1 12.1-12.3 12.1-10.05C12.1-7.8 11.3-6 9.4-6L5-6Z"
        static let chimney = "M6-13.9C6.5-15.6 6.7-17.3 6.4-18.6C5.6-19.3 5-19.8 4.9-20.6L11.1-20.6C11-19.8 10.4-19.3 9.6-18.6C9.3-17.3 9.5-15.6 10-13.9Z"
        static let chimneyCap = "M5.1-21.7L10.9-21.7C11.18-21.7 11.4-21.48 11.4-21.2L11.4-20.7C11.4-20.54 11.27-20.4 11.1-20.4L4.9-20.4C4.73-20.4 4.6-20.54 4.6-20.7L4.6-21.2C4.6-21.48 4.82-21.7 5.1-21.7Z"
        static let dome = "M-6.4-13.3C-6.4-15.6-5.2-17-3.6-17C-2-17-0.8-15.6-0.8-13.3Z"
        static let whistle = "M-8.55-15.4L-7.85-15.4L-7.85-13.4L-8.55-13.4ZM-8.3-16.9L-8.1-16.9C-7.66-16.9-7.3-16.54-7.3-16.1L-7.3-15.3L-9.1-15.3L-9.1-16.1C-9.1-16.54-8.74-16.9-8.3-16.9Z"
        static let footplate = "M-21.8-6.4L10.2-6.4C10.42-6.4 10.6-6.22 10.6-6L10.6-5C10.6-4.78 10.42-4.6 10.2-4.6L-21.8-4.6C-22.02-4.6-22.2-4.78-22.2-5L-22.2-6C-22.2-6.22-22.02-6.4-21.8-6.4Z"
        static let cylinder = "M3.2-4.8L7.2-4.8C7.97-4.8 8.6-4.17 8.6-3.4L8.6-1.8C8.6-1.03 7.97-0.4 7.2-0.4L3.2-0.4C2.65-0.4 2.2-0.85 2.2-1.4L2.2-3.8C2.2-4.35 2.65-4.8 3.2-4.8Z"
        static let pilot = "M10.6-7L12.1-7C12.38-7 12.6-6.78 12.6-6.5L12.6-4.5C12.6-4.34 12.46-4.2 12.3-4.2L10.5-4.2C10.34-4.2 10.2-4.34 10.2-4.5L10.2-6.6C10.2-6.82 10.38-7 10.6-7ZM9.6-4.4L12.2-4.4C13.2-2 14 0.6 14.9 2.5L9.6 2.5Z"
    }

    private static let wheelRadius = 4.4
    private static let axleY = -1.4
    private static let rearAxle = -14.2, frontAxle = -3.6
    private static let chimneyTop = (x: 8.0, y: -21.7)
    private static let whistleTop = (x: -8.2, y: -17.0)
    private static let roofTop = (x: -15.2, y: -21.4)
    private static let ink = "#25332f", iron = "#34423e", brass = "#d8aa68", glass = "#f4efd8"

    /// Resting place on the line: further along means more quota left.
    private static func rest(_ fraction: Double) -> Double { 24 + fraction * 76 }

    // MARK: Departure timing

    /// The line wraps: off the right edge at x = 150, back on from the left at x = -30.
    private static let loop = 180.0
    private static func wrap(_ x: Double) -> Double { x > 150 ? x - loop : x }

    /// Distance run by the end of each departure frame. The engine creeps while its wheels slip,
    /// pulls away, cruises off the right edge, comes round from the left and brakes steadily.
    private static let run: [Double] = {
        let speed = (0..<64).map { f -> Double in
            let t = Double(f)
            switch f {
            case ..<6: return 0
            case ..<9: return 0.08
            case ..<22: let u = (t - 8) / 14; return u * u * (3 - 2 * u)
            case ..<36: return 1
            case ..<50: return (50 - t) / 14
            default: return 0
            }
        }
        let total = speed.reduce(0, +)
        var covered = 0.0
        return [0] + speed.map { covered += $0 / total * loop; return covered }
    }()

    /// Extra spin while the wheels slip, chosen so the wheels end on the same angle they started.
    private static let slip: Double = {
        let rolled = loop / wheelRadius, turn = 2 * Double.pi
        return (rolled / turn).rounded(.up) * turn - rolled + turn
    }()

    private static func wheelAngle(_ f: Int) -> Double {
        run[f] / wheelRadius + MeterMotion.value(f, stops: [(4, 0), (10, slip)])
    }

    /// One chuff per half turn of the driving wheels: quick while slipping, spaced out while braking.
    private static let chuffs: [Int] = {
        var frames: [Int] = [], count = 0
        for f in 1...64 {
            let half = Int(wheelAngle(f) / .pi)
            if half > count { frames.append(f); count = half }
        }
        return frames
    }()

    // MARK: Drawing

    static func draw(_ fraction: Double, weekly: Bool, frame: Int, show: Show) -> String {
        let rest = rest(fraction)
        var x = rest, lift = 0.0, rock = 0.0
        var pitch = 0.0, squash = 1.0, bob = 0.0, stretch = 1.0, angle = 0.0, lurch = 0.0
        var wisp = 1.0                    // the little resting puff over the chimney
        var local = "", overlay = ""      // engine-local extras / world-space steam on top

        /// Puffs rising from the chimney, carried along with the engine (the original shows).
        func clouds(_ delays: [Int], span: Double, grow: Double, rise: Double, drift: Double) -> String {
            delays.map { delay in
                let age = min(1, max(0, Double(frame - delay) / span))
                return cloud(chimneyTop.x - 1 - drift * age, chimneyTop.y - 1 - rise * age, r: 1.8 + grow * 0.9 * age, opacity: sin(.pi * age))
            }.joined()
        }

        switch show {
        case .depart where frame > 0:
            let f = min(frame, 64)
            x = wrap(rest + run[f])
            angle = wheelAngle(f)
            // Rear back while gathering steam and pulling away; nose dips on the hard stop, then settles.
            pitch = MeterMotion.value(f, stops: [(3, 0), (6, -2.2), (9, -1.2), (14, -2.6), (24, 0), (40, 0), (46, 1.4),
                                                 (50, 4), (53, -1.8), (56, 0.8), (59, -0.2), (62, 0)])
            lurch = MeterMotion.value(f, stops: [(48, 0), (51, 1.1), (54, -0.5), (57, 0.2), (60, 0)])
            squash = 1 + MeterMotion.value(f, stops: [(2, 0), (4, -0.05), (7, 0.02), (9, 0), (49, 0), (51, -0.06), (54, 0.03), (57, 0)])
            wisp = 1 - MeterMotion.value(f, stops: [(3, 1), (56, 1), (64, 0)])
            if let last = chuffs.last(where: { $0 <= f }) {
                let beat = f - last
                bob = beat == 1 ? 0.55 : (beat == 2 ? 0.2 : 0)
                stretch = beat == 0 ? 1.24 : (beat == 1 ? 1.1 : 1)
            }
            // Where the engine stood when steam left it; steam stays there, so it trails behind.
            func origin(_ start: Int) -> Double { wrap(rest + run[start]) }
            // Whistle first.
            local = toot(MeterMotion.value(f, stops: [(1, 1), (6, 1), (9, 0)]))
            // Cylinder cocks blow forward while the wheels slip, and sigh once the engine has stopped.
            for (start, count, life, reach, size) in [(3, 3, 8.0, 7.0, 1.8), (50, 3, 10.0, 12.0, 2.8)] {
                for k in 0..<count {
                    let s = start + k * 2
                    let age = Double(f - s) / life
                    guard age >= 0, age < 1 else { continue }
                    let lx = 8.8, room = min(reach, 112 - origin(s) - lx)
                    overlay += cloud(origin(s) + lx + 1 + room * age, 45 - 1.4 - 2.4 * age,
                                     r: size * (0.55 + 0.75 * age), opacity: 0.95 * sin(.pi * age), flat: 0.62)
                }
            }
            // A chuff of smoke for every half turn, then one slow breath after the stop.
            for (k, start) in (chuffs + [52]).enumerated() {
                let life = 12.0
                let age = Double(f - start) / life
                guard age >= 0, age < 1 else { continue }
                let rise = 1 - (1 - age) * (1 - age)
                overlay += cloud(origin(start) + chimneyTop.x - 4 * age + (MeterMotion.jitter(k, 4) - 0.5) * 2,
                                 45 + chimneyTop.y - 1.5 - 13 * rise,
                                 r: (start == 52 ? 2.2 : 1.6) + 3.4 * sqrt(age), opacity: min(1, age * 6) * (1 - age))
            }
        case .whistle where frame > 0:
            lift = MeterMotion.value(frame, stops: [(2, -2.5), (4, 0), (6, -1.5), (8, 0)])
            x += MeterMotion.value(frame, stops: [(2, 1.2), (5, 0)])
            wisp = 1 - MeterMotion.value(frame, stops: [(2, 1), (26, 1), (32, 0)])
            local = clouds([1, 3, 5, 8], span: 18, grow: 8, rise: 18, drift: 20)
            local += toot(MeterMotion.value(frame, stops: [(2, 1), (12, 1), (16, 0)]))
        case .rattle where frame > 0:
            rock = MeterMotion.value(frame, stops: [(3, -6), (6, 0), (9, 5), (12, 0), (16, -4), (19, 0), (22, 3), (25, 0)])
            lift = -abs(rock) * 0.3
            local = clouds([0, 6, 12, 18], span: 14, grow: 4, rise: 14, drift: 10)
            local += [(6, frontAxle), (12, rearAxle), (19, frontAxle), (25, rearAxle)].map { start, wx -> String in
                let age = Double(frame - start) / 6
                guard age > 0, age < 1 else { return "" }
                return "<g fill='#d9cfb8' opacity='\(n(1 - age))'><circle cx='\(n(wx - 3 - 2 * age))' cy='2.4' r='\(n(1 + 2 * age))'/><circle cx='\(n(wx + 3 + 2 * age))' cy='2.4' r='\(n(1 + 2 * age))'/></g>"
            }.joined()
        case .bird where frame > 0:
            let roof = (rest + roofTop.x, 45 + roofTop.y - 5.6)
            if frame <= 11 {
                let p = MeterMotion.curve(Double(frame) / 11, (128, -2), (rest + 26, -8), roof)
                overlay = ShowParts.bird(x: p.0, y: p.1, flap: cos(Double(frame) * 1.8), facing: -1)
            } else if frame <= 22 {
                let hop = MeterMotion.value(frame, stops: [(12, 0), (14, -3), (16, 0), (18, -3), (20, 0)])
                overlay = ShowParts.bird(x: roof.0, y: roof.1 + hop, flap: 0, facing: frame < 17 ? -1 : 1)
                overlay += [(14, 0.0), (17, 5.0)].map { start, dx -> String in
                    let age = Double(frame - start) / 6
                    guard age > 0, age < 1 else { return "" }
                    return ShowParts.note(x: roof.0 + 4 + dx + 3 * age, y: roof.1 - 6 - 8 * age, color: "#5f93c0", opacity: sin(.pi * age))
                }.joined()
            } else {
                let p = MeterMotion.curve(Double(frame - 22) / 10, roof, (roof.0 - 20, 4), (-14, -6))
                overlay = ShowParts.bird(x: p.0, y: p.1, flap: cos(Double(frame) * 1.8), facing: -1)
            }
            local = clouds([23], span: 9, grow: 4, rise: 10, drift: 8)
        default:
            break
        }

        local = cloud(chimneyTop.x - 1.4, chimneyTop.y - 3.4, r: 1.6, opacity: 0.85 * wisp)
            + cloud(chimneyTop.x - 4.2, chimneyTop.y - 7.4, r: 2.2, opacity: 0.6 * wisp) + local

        let hub = weekly ? "#a45a3a" : "#3b5f53"
        var engine = shadow() + wheel(rearAxle, angle, face: hub) + wheel(frontAxle, angle, face: hub) + rods(angle)
            + "<g transform='rotate(\(n(pitch)) \(n(pitch >= 0 ? frontAxle + 4 : rearAxle)) 3) translate(\(n(lurch)) \(n(bob - 1.4))) scale(1 \(n(squash))) translate(0 1.4)'>"
            + body(weekly: weekly, stretch: stretch) + "</g>" + local
        if rock != 0 {
            engine = "<g transform='rotate(\(n(rock)) \(n(rock < 0 ? rearAxle : frontAxle)) 3)'>" + engine + "</g>"
        }
        return scenery + "<g transform='translate(\(n(x)) \(n(45 + lift)))'>" + engine + "</g>" + overlay
    }

    /// Sound lines fanning up and right from the whistle, clear of the roof (engine-local).
    private static func toot(_ opacity: Double) -> String {
        guard opacity > 0.01 else { return "" }
        let lines = [-95.0, -60.0, -25.0].map { degrees -> String in
            let a = degrees * .pi / 180
            return "M\(n(whistleTop.x + 3 * cos(a))) \(n(whistleTop.y - 1 + 3 * sin(a)))l\(n(2.6 * cos(a))) \(n(2.6 * sin(a)))"
        }.joined()
        return "<path d='\(lines)' stroke='#6c7a74' stroke-width='1' stroke-linecap='round' fill='none' opacity='\(n(opacity))'/>"
    }

    private static let scenery = """
        <path d="M2 43Q17 38 29 22Q36 14 41 24L53 37Q61 33 68 18Q74 6 82 19L101 39Q109 33 118 36V48H2Z" fill="#b7d7cc"/>
        <path d="M4 49Q32 28 51 39T117 34V50H4Z" fill="#9abdb1"/>
        <path d="M6 49h108" stroke="#766e61" stroke-width="2"/>
        """ + stride(from: 8, through: 113, by: 7).map { "<path d=\"M\($0) 50v3\" stroke=\"#998f7d\" stroke-width=\"2\"/>" }.joined()

    private static func shadow() -> String {
        "<ellipse cx='-4' cy='3.6' rx='19' ry='1.5' fill='#3d4c46' opacity='.22'/>"
    }

    private static func body(weekly: Bool, stretch: Double) -> String {
        let paint = weekly ? "#cd754e" : "#4f7a6b"
        let shade = weekly ? "#a45a3a" : "#3b5f53"
        let shine = weekly ? "#e69a72" : "#77a292"
        let accent = weekly ? "#4f7a6b" : "#c45a42"
        let line = "stroke='\(ink)' stroke-width='.7' stroke-linejoin='round'"
        // The chimney stretches up and slims a little on each chuff.
        let chimney = "<g transform='translate(8 -13.9) scale(\(n(1 - (stretch - 1) * 0.4)) \(n(stretch))) translate(-8 13.9)'>"
            + "<path d='\(Part.chimney)' fill='\(iron)' \(line)/><path d='\(Part.chimneyCap)' fill='\(brass)' \(line)/></g>"
        return """
        <path d='\(Part.cylinder)' fill='\(shade)' \(line)/>
        <path d='\(Part.pilot)' fill='\(accent)' \(line)/>
        <path d='M11-3.6L11.6 2.2M12.6-3.6L13.4 2.2' stroke='\(ink)' stroke-width='.5' opacity='.6'/>
        <path d='\(Part.footplate)' fill='\(iron)' \(line)/>
        \(chimney)
        <path d='\(Part.boiler)' fill='\(paint)' \(line)/>
        <path d='M-8.4-12.3H4.4' stroke='\(shine)' stroke-width='1.1' stroke-linecap='round'/>
        <path d='M-5.9-13.3V-6.3M1.9-13.3V-6.3' stroke='\(brass)' stroke-width='.8'/>
        <path d='\(Part.smokebox)' fill='\(iron)' \(line)/>
        <circle cx='11.2' cy='-10.05' r='.55' fill='\(brass)'/>
        <path d='\(Part.dome)' fill='\(brass)' \(line)/>
        <path d='\(Part.whistle)' fill='\(brass)' stroke='\(ink)' stroke-width='.4'/>
        <path d='\(Part.cab)' fill='\(paint)' \(line)/>
        <path d='\(Part.window)' fill='\(glass)' \(line)/>
        <path d='M-20-9.6H-10.4' stroke='\(brass)' stroke-width='.6' opacity='.9'/>
        <path d='\(Part.roof)' fill='\(shade)' \(line)/>
        """
    }

    /// Driving wheel: tyre, spokes, a counterweight opposite the crank pin, brass hub.
    private static func wheel(_ cx: Double, _ angle: Double, face: String) -> String {
        let r = wheelRadius, y = axleY, inner = r - 1
        let spokes = (0..<6).map { k -> String in
            let a = angle + Double(k) * .pi / 3
            return "M\(n(cx)) \(n(y))l\(n((r - 1.1) * cos(a))) \(n((r - 1.1) * sin(a)))"
        }.joined()
        let weight = angle + .pi
        return """
        <circle cx='\(n(cx))' cy='\(n(y))' r='\(n(r))' fill='\(ink)'/><circle cx='\(n(cx))' cy='\(n(y))' r='\(n(r - 0.95))' fill='\(face)'/>
        <path d='\(spokes)' stroke='\(ink)' stroke-width='.45' opacity='.55'/>
        <path d='M\(n(cx + inner * cos(weight - 0.9))) \(n(y + inner * sin(weight - 0.9)))A\(n(inner)) \(n(inner)) 0 0 1 \(n(cx + inner * cos(weight + 0.9))) \(n(y + inner * sin(weight + 0.9)))Z' fill='\(ink)'/>
        <circle cx='\(n(cx))' cy='\(n(y))' r='.95' fill='\(brass)'/>
        """
    }

    /// Coupling rod between the crank pins, main rod back to the crosshead in the cylinder.
    private static func rods(_ angle: Double) -> String {
        let crank = 2.0, crossY = -2.6, length = 8.2
        let (rx, fx) = (rearAxle + crank * cos(angle), frontAxle + crank * cos(angle))
        let py = axleY + crank * sin(angle)
        let cross = fx + (length * length - (py - crossY) * (py - crossY)).squareRoot()
        return """
        <g stroke-linecap='round'><path d='M\(n(cross)) \(crossY)H8' stroke='#9aa7a1' stroke-width='.8'/>
        <path d='M\(n(rx)) \(n(py))L\(n(fx)) \(n(py))' stroke='\(brass)' stroke-width='1.3'/>
        <path d='M\(n(fx)) \(n(py))L\(n(cross)) \(crossY)' stroke='\(brass)' stroke-width='1'/>
        <circle cx='\(n(fx))' cy='\(n(py))' r='.6' fill='\(ink)'/></g>
        """
    }

    /// A soft three-lobed cloud. The outline sits under the fill so the lobes merge into one shape.
    private static func cloud(_ x: Double, _ y: Double, r: Double, opacity: Double, flat: Double = 1) -> String {
        guard opacity > 0.01 else { return "" }
        let lobes = [(-0.62, 0.2, 0.62), (0.0, -0.22, 0.8), (0.6, 0.16, 0.58)]
        func layer(_ grow: Double, _ fill: String) -> String {
            "<g fill='\(fill)'>" + lobes.map { dx, dy, size in
                "<ellipse cx='\(n(x + dx * r))' cy='\(n(y + dy * r * flat))' rx='\(n(size * r + grow))' ry='\(n(size * r * flat + grow))'/>"
            }.joined() + "</g>"
        }
        return "<g opacity='\(n(min(1, opacity)))'>" + layer(0.65, "#a7b5ad") + layer(0, "#fffbf1") + "</g>"
    }

    private static func n(_ v: Double) -> String { String(format: "%.2f", v) }
}
