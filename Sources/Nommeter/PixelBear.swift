import Foundation

enum PixelBear {
    enum Reaction: Int, CaseIterable { case wink, laugh, love, nap, nom }

    // Keep the original 50-cell meter at rest. Only the click animation uses a finer grid.
    static func screen(percent: Int, frame: Int, reaction: Int) -> String {
        let lit = (percent + 1) / 2
        let wipe = min(1, Double(min(frame, 32 - frame)) / 6)
        var svg = "<rect x='2' y='1' width='116' height='60' rx='6' fill='#263029'/>"
        if wipe < 1 {
            for i in 0..<50 {
                let x = 12 + i % 10 * 10
                guard Double(x) >= 120 * wipe else { continue }
                let color = i < lit ? "#b5ed91" : "#415443"
                svg += "<rect x='\(x)' y='\(7 + i / 10 * 10)' width='7' height='7' rx='1' fill='\(color)'/>"
            }
        }
        guard wipe > 0 else { return svg }
        let mood = Reaction(rawValue: reaction) ?? .wink
        let beat = (frame / 5).isMultiple(of: 2)
        let blink = (13...17).contains(frame)
        let bob = mood == .laugh && beat ? -1 : 0

        func stamp(_ rows: [String], x: Int, y: Int) {
            for (row, line) in rows.enumerated() {
                for (column, pixel) in line.enumerated() where pixel != "." {
                    let left = 3 + 4 * (x + column)
                    guard Double(left) < 120 * wipe else { continue }
                    let color: String
                    switch pixel {
                    case "o": color = "#ffca79"
                    case "w": color = "#fff2bb"
                    case "p": color = "#ff8685"
                    case "h": color = "#fd516e"
                    case "c": color = "#d68b4b"
                    case "g": color = "#b5ed91"
                    default: color = "#263029"
                    }
                    svg += "<rect x='\(left)' y='\(4 + 4 * (y + row))' width='3.65' height='3.65' rx='.6' fill='\(color)'/>"
                }
            }
        }

        stamp([
            ".ooo.......ooo.",
            "opppo.ooo.opppo",
            "opooooooooooopo",
            ".ooooooooooooo.",
            ".ooooooooooooo.",
            "ooooooooooooooo",
            "ooooooooooooooo",
            "oppooowwwoooppo",
            "ooooow###wooooo",
            ".ooowww#wwwooo.",
            "..ooo##w##ooo..",
            "....ooooooo...."
        ], x: 7, y: 1 + bob)

        let dot = [".#.", ".#."]
        let closed = ["...", "###"]
        let smile = [".#.", "#.#"]
        let heart = ["h.h", "hhh", ".h."]
        let eyes: [String]
        switch mood {
        case .wink: eyes = dot
        case .laugh: eyes = smile
        case .love: eyes = heart
        case .nap: eyes = closed
        case .nom: eyes = beat ? smile : dot
        }
        stamp(eyes, x: 10, y: 6 + bob)
        stamp(mood == .wink && blink ? closed : eyes, x: 16, y: 6 + bob)
        let star = [".g.", "ggg", ".g."]
        switch mood {
        case .wink, .laugh:
            stamp(star, x: 2, y: beat ? 4 : 5)
            stamp(star, x: 24, y: beat ? 7 : 6)
            if mood == .laugh { stamp(["w###w", "w#p#w"], x: 12, y: 10 + bob) }
        case .love:
            stamp(heart, x: 2, y: beat ? 5 : 6)
            stamp(heart, x: 24, y: beat ? 4 : 3)
        case .nap:
            stamp(["ggggg", "...g.", "..g..", ".g...", "ggggg"], x: 23, y: beat ? 1 : 2)
            stamp(["wwwww", "ww#ww"], x: 12, y: 10)
        case .nom:
            let cookie = beat ? ["..cc.", "..c#c", ".cccc", "cc#cc", ".ccc."] : [".ccc.", "c#ccc", "ccc#c", "cc#cc", ".ccc."]
            stamp(cookie, x: beat ? 18 : 22, y: 8)
            stamp(beat ? ["w###w", "wwpww"] : ["ww#ww", "##w##"], x: 12, y: 10)
        }
        return svg
    }
}
