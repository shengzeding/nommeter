import AppKit

enum MeterMotion {
    static let frameCount = 32

    // Each stop is a drawn pose; ease between successive poses.
    static func value(_ frame: Int, stops: [(Int, Double)]) -> Double {
        var previous = (0, 0.0)
        for (end, target) in stops {
            if frame <= end {
                let t = Double(frame - previous.0) / Double(end - previous.0)
                return previous.1 + (target - previous.1) * t * t * (3 - 2 * t)
            }
            previous = (end, target)
        }
        return previous.1
    }

    /// 0…1 progress of `frame` between `start` and `end`, clamped.
    static func progress(_ frame: Int, _ start: Int, _ end: Int) -> Double {
        min(1, max(0, Double(frame - start) / Double(end - start)))
    }

    /// Point on a quadratic Bézier curve.
    static func curve(_ t: Double, _ a: (Double, Double), _ c: (Double, Double), _ b: (Double, Double)) -> (Double, Double) {
        let u = 1 - t
        return (u * u * a.0 + 2 * u * t * c.0 + t * t * b.0, u * u * a.1 + 2 * u * t * c.1 + t * t * b.1)
    }

    /// Stable pseudo-random 0…1, so every frame of a show draws the same scatter.
    static func jitter(_ k: Int, _ salt: Int) -> Double {
        let v = sin(Double(k) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

/// Small props shared by several click shows.
enum ShowParts {
    /// `flap` 0…1: 1 = wings fully open.
    static func butterfly(x: Double, y: Double, flap: Double, scale: Double = 1) -> String {
        let open = 0.25 + 0.75 * max(0, min(1, flap))
        return """
        <g transform="translate(\(x) \(y)) scale(\(scale))">
        <g transform="scale(\(open) 1)"><ellipse cx="-4" cy="-2.5" rx="4" ry="3.2" fill="#f6c453"/><ellipse cx="4" cy="-2.5" rx="4" ry="3.2" fill="#f6c453"/>
        <ellipse cx="-3" cy="2.2" rx="2.8" ry="2.3" fill="#ef8f6b"/><ellipse cx="3" cy="2.2" rx="2.8" ry="2.3" fill="#ef8f6b"/></g>
        <rect x="-.7" y="-4" width="1.4" height="8" rx=".7" fill="#4a3a35"/>
        <path d="M-.3-4q-1.5-2.5-2.6-2.8M.3-4q1.5-2.5 2.6-2.8" stroke="#4a3a35" stroke-width=".6" fill="none" stroke-linecap="round"/></g>
        """
    }

    static func heart(x: Double, y: Double, scale: Double, color: String, opacity: Double = 1) -> String {
        "<path d='M0 4C-4.6 1-5.6-3-2.9-4.3-1.5-5-.4-4.3 0-3.3.4-4.3 1.5-5 2.9-4.3 5.6-3 4.6 1 0 4Z' fill='\(color)' opacity='\(opacity)' transform='translate(\(x) \(y)) scale(\(scale))'/>"
    }

    static func sparkle(x: Double, y: Double, scale: Double, color: String = "#fff6cf") -> String {
        "<path d='M0-4L1-1 4 0 1 1 0 4-1 1-4 0-1-1Z' fill='\(color)' transform='translate(\(x) \(y)) scale(\(scale))'/>"
    }

    /// Little round bird; `facing` 1 = right, -1 = left. `flap` -1…1 raises the wing.
    static func bird(x: Double, y: Double, flap: Double, facing: Double) -> String {
        """
        <g transform="translate(\(x) \(y)) scale(\(facing) 1)">
        <path d="M-1 3.6v2.4m2.4-2.4v2.4" stroke="#d08a3b" stroke-width=".8" stroke-linecap="round"/>
        <path d="M-4.6 0l-3 -1.6 .6 3Z" fill="#5f93c0"/>
        <ellipse rx="5" ry="4" fill="#7fb2dc"/><ellipse cx="1.4" cy="1.6" rx="2.6" ry="1.8" fill="#fff4e3"/>
        <circle cx="3.4" cy="-2.6" r="2.9" fill="#7fb2dc"/>
        <path d="M6 -3.2l2.8 1-2.8 1Z" fill="#f0a04b"/><circle cx="4.2" cy="-3.3" r=".75" fill="#273238"/>
        <ellipse cx="-1" cy="-.4" rx="3.4" ry="2" fill="#5f93c0" transform="rotate(\(-45 * flap) 1 -1)"/></g>
        """
    }

    static func note(x: Double, y: Double, color: String, opacity: Double) -> String {
        """
        <g transform="translate(\(x) \(y))" fill="\(color)" opacity="\(opacity)"><ellipse rx="1.9" ry="1.4" transform="rotate(-20)"/>
        <rect x="1.1" y="-7" width=".9" height="7"/><path d="M2 -7q3 1 2.6 3.8" stroke="\(color)" stroke-width=".9" fill="none"/></g>
        """
    }
}

// Vector artwork from the selected previews. Geometry is driven by the remaining fraction.
// `show` picks the click reaction: 0 is the original one, the others are extra shows picked at random.
enum QuotaArtwork {
    static func cat(_ fraction: Double, weekly: Bool, frame: Int = 0, show: Int = 0) -> String {
        let resting = (1 - fraction) * 38
        let fur = weekly ? "#d2c4ce" : "#ffcf9b"
        var shift = 0.0, tilt = 0.0, eyeShift = 0.0, yawn = 0.0, blush = 1.0
        var eyes = "open"
        var pawOpacity = 1.0
        var leftPaw = (x: 0.0, y: 0.0), rightPaw = (x: 0.0, y: 0.0)
        var extra = ""
        switch show {
        case 1: // stretch and yawn
            let up = -min(resting, 14)
            shift = MeterMotion.value(frame, stops: [(6, up), (22, up), (30, 0)])
            tilt = MeterMotion.value(frame, stops: [(7, -6), (20, -6), (27, 3), (32, 0)])
            let reach = MeterMotion.value(frame, stops: [(3, 0), (10, 1), (19, 1), (26, 0)])
            leftPaw = (-7 * reach, -15 * reach)
            rightPaw = (7 * reach, -15 * reach)
            yawn = MeterMotion.value(frame, stops: [(7, 0), (12, 1), (18, 1), (23, 0)])
            if (9...22).contains(frame) { eyes = "sleepy" }
        case 2: // duck into the box, peep, pop out
            let hidden = 52 - resting, peep = 14 - resting, out = -resting - 3
            shift = MeterMotion.value(frame, stops: [(6, hidden), (11, hidden), (17, peep), (24, peep), (27, out), (29, out), (32, 0)])
            eyeShift = MeterMotion.value(frame, stops: [(17, 0), (19, -3), (21, -3), (23, 3), (24, 3), (26, 0)])
            if (26...30).contains(frame) { eyes = "happy" }
            pawOpacity = 1 - MeterMotion.value(frame, stops: [(4, 1), (24, 1), (27, 0)])
        case 3: // a butterfly drifts past and gets a swipe
            let p = Double(frame) / 32
            let bx = 150 - 145 * p, by = 12 + 8 * sin(p * .pi * 3)
            let hold = MeterMotion.value(frame, stops: [(4, 1), (27, 1), (32, 0)])
            shift = -resting * 0.7 * hold
            tilt = max(-10, min(10, (73 - bx) * 0.14)) * hold
            eyeShift = max(-3, min(3, (bx - 73) * 0.07)) * hold
            let swipe = MeterMotion.value(frame, stops: [(14, 0), (18, 1), (22, 0)])
            leftPaw = (-4 * swipe, -24 * swipe)
            if frame > 0 && frame < 32 {
                extra = ShowParts.butterfly(x: bx, y: by, flap: 0.5 + 0.5 * cos(Double(frame) * 1.7), scale: 1.6)
            }
        case 4: // affection: happy eyes, nuzzle, hearts
            let hold = MeterMotion.value(frame, stops: [(5, 1), (26, 1), (32, 0)])
            shift = -resting * 0.6 * hold
            tilt = MeterMotion.value(frame, stops: [(5, 9), (11, -9), (17, 9), (23, -4), (28, 0)])
            if (3...27).contains(frame) { eyes = "happy" }
            blush = 1 + 0.6 * hold
            extra = [(0, 3, 1.0), (1, 10, 0.7), (2, 15, 0.55)].map { k, delay, size -> String in
                let age = Double(frame - delay) / 15
                guard age > 0, age < 1 else { return "" }
                return ShowParts.heart(x: 108 + Double(k) * 9 + 3 * sin(age * 7), y: 26 - 26 * age,
                                       scale: 1.4 * size * min(1, age * 4), color: "#ef8796",
                                       opacity: age < 0.7 ? 1 : (1 - age) / 0.3)
            }.joined()
        default: // peek out and blink
            shift = MeterMotion.value(frame, stops: [(5, 17), (11, -resting - 3), (19, -resting - 3), (25, 4), (32, 0)])
            tilt = MeterMotion.value(frame, stops: [(5, -6), (12, 11), (19, 8), (26, -4), (32, 0)])
            if (16...18).contains(frame) { eyes = "sleepy" }
        }
        let eyeArt: String
        switch eyes {
        case "sleepy":
            eyeArt = ##"<path d="M54 36q4 4 8 0m22 0q4 4 8 0" fill="none" stroke="#483332" stroke-width="1.5" stroke-linecap="round"/>"##
        case "happy":
            eyeArt = ##"<path d="M54 37q4-5 8 0m22 0q4-5 8 0" fill="none" stroke="#483332" stroke-width="1.6" stroke-linecap="round"/>"##
        default:
            eyeArt = """
            <ellipse cx="\(58 + eyeShift)" cy="36" rx="3.4" ry="4.1" fill="#483332"/>
            <ellipse cx="\(57 + eyeShift)" cy="34.6" rx="1.2" ry="1.2" fill="#fff9ec"/>
            <ellipse cx="\(88 + eyeShift)" cy="36" rx="3.4" ry="4.1" fill="#483332"/>
            <ellipse cx="\(87 + eyeShift)" cy="34.6" rx="1.2" ry="1.2" fill="#fff9ec"/>
            """
        }
        let mouth = yawn > 0.05
            ? "<ellipse cx='73' cy='\(47 + 1.5 * yawn)' rx='\(2.5 + 1.5 * yawn)' ry='\(4.6 * yawn)' fill='#9c5458'/><ellipse cx='73' cy='\(47 + 4.4 * yawn)' rx='\(1.8 * yawn)' ry='\(1.3 * yawn)' fill='#f2a0a4'/>"
            : ##"<path d="M73 44q-2 5-5 1m5-1q2 5 5 1" fill="none" stroke="#835f56" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"/>"##
        // A raised paw gets a short, chubby foreleg that comes up out of the box;
        // it is drawn behind the box front, so it never looks like a stick poking out.
        func arm(_ x: Double, _ offset: (x: Double, y: Double)) -> String {
            guard offset.y < -1 else { return "" }
            let d = "M\(x + offset.x * 0.2) 74Q\(x + offset.x * 0.35) 62 \(x + offset.x) \(57 + offset.y)"
            return "<path d='\(d)' fill='none' stroke='#835f56' stroke-width='14.4' stroke-linecap='round'/>"
                + "<path d='\(d)' fill='none' stroke='\(fur)' stroke-width='11.6' stroke-linecap='round'/>"
        }
        func paw(_ x: Double, _ offset: (x: Double, y: Double)) -> String {
            """
            <g transform="translate(\(offset.x) \(offset.y))" opacity="\(pawOpacity)">
            <ellipse cx="\(x)" cy="56" rx="7" ry="4.8" fill="#835f56"/>
            <ellipse cx="\(x)" cy="55" rx="6.6" ry="4.6" fill="#fff0df"/>
            <path d="M\(x - 2) 55v2m3-2v2" fill="none" stroke="#cca894" stroke-width="0.9" stroke-linecap="round" stroke-linejoin="round"/>
            </g>
            """
        }
        return """
        <ellipse cx="74" cy="84" rx="39" ry="3" fill="#e1cfc5"/>
        <path d="M32 55l9-7h62l10 7-8 8H39Z" fill="#af816a" stroke="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <defs>
        <clipPath id="box">
        <rect width="148" height="57"/>
        </clipPath>
        </defs>
        <g clip-path="url(#box)">
        <g transform="translate(0 \(resting + shift)) rotate(\(tilt) 73 43)">
        <path d="M49 50q-4-6-4-18Q41 13 46 8q4-3 17 10 11-4 21 0Q99 4 102 9q3 6-1 23 5 9 0 17-9 12-28 12-18 0-24-11Z" fill="\(fur)" stroke="#835f56" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <path d="M48 13l2 13 9-6Zm49 0-9 8 9 5Z" fill="#efaaac" stroke="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <path d="M65 18l3 7 2-8m4 0 2 7 3-7" fill="\(weekly ? "#ab94a8" : "#db9a67")" stroke="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <ellipse cx="73" cy="47" rx="17" ry="10" fill="#fff0df"/>
        <ellipse cx="51" cy="41" rx="\(5 * blush)" ry="\(2.7 * blush)" fill="#eeaaa2"/>
        <ellipse cx="96" cy="41" rx="\(5 * blush)" ry="\(2.7 * blush)" fill="#eeaaa2"/>
        \(eyeArt)
        <path d="M70 41q3-2 6 0l-3 3Z" fill="#996465" stroke="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        \(mouth)
        <path d="M52 41l-10-2m10 5-8 2m50-5 9-2m-9 5 8 2" fill="none" stroke="#835f56" stroke-width="1" stroke-linecap="round" stroke-linejoin="round"/>
        </g>
        </g>
        \(arm(47, leftPaw))
        \(arm(97, rightPaw))
        <path d="M33 55h79l-5 27q-29 4-70 0Z" fill="#dfad91" stroke="#835f56" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <path d="M33 55h39l-5 8-38-3Zm39 0h40l4 6-39 2Z" fill="#f2c6aa" stroke="#835f56" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        <path d="M66 64h13v18H66Z" fill="#f6d4ba" stroke="none" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>
        \(paw(47, leftPaw))
        \(paw(97, rightPaw))
        \(extra)
        """
    }

    static func moon(_ fraction: Double, percent: Int, frame: Int = 0, show: Int = 0) -> String {
        let bend = max(0.001, abs(2 * fraction - 1) * 24)
        let phase = percent == 0 ? "" : "<path d='M60 7A24 24 0 0 1 60 55A\(bend) 24 0 0 \(fraction > 0.5 ? 1 : 0) 60 7Z' fill='#ead09c'/>"
        let art = "<rect x='3' y='2' width='114' height='58' rx='17' fill='#23324a'/><circle cx='60' cy='31' r='24' fill='#40516b'/>" + phase + "<path d='M22 16v6m-3-3h6m67 21v6m-3-3h6' stroke='#e4c990'/>"
        guard frame > 0 && frame < 32 else { return art }
        if show == 1 { // stars twinkle one after another
            let spots: [(Double, Double, Int)] = [(16, 12, 0), (34, 48, 3), (96, 11, 6), (106, 28, 9), (88, 50, 12), (40, 9, 15), (12, 36, 18), (101, 46, 21)]
            return art + spots.map { x, y, delay -> String in
                let t = Double(frame - delay) / 9
                guard t > 0, t < 1 else { return "" }
                return ShowParts.sparkle(x: x, y: y, scale: 1.6 * sin(.pi * t), color: "#fff3c4")
            }.joined()
        }
        // Shooting star.
        let t = Double(frame) / 32
        return art + """
        <g transform="translate(\(13 + 93 * t) \(8 + 31 * t))" opacity="\(sin(.pi * t))">
        <path d="M-18 -7L0 -2L4 1Z" fill="#e8c894"/>
        <path d="M0 -4L1.3 -1.2L5 0L1.3 1.2L0 4L-1.3 1.2L-5 0L-1.3 -1.2Z" fill="#fff7cd"/></g>
        """
    }
}
