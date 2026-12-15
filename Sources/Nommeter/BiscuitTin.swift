import Foundation

enum BiscuitTin {
    enum Show: Int, CaseIterable { case flip, sprinkles, lid, rattle }

    static func draw(percent: Int, weekly: Bool, frame: Int, show: Show = .flip) -> String {
        var art = """
        <defs><linearGradient id="metal" x2="0" y2="1"><stop stop-color="#bbcfc5"/><stop offset=".48" stop-color="#759a91"/><stop offset="1" stop-color="#54786f"/></linearGradient>
        \(BiscuitArtwork.definitions(weekly: weekly))</defs>
        <rect x="2" y="5" width="116" height="55" rx="11" fill="url(#metal)"/>
        <rect x="4" y="6" width="112" height="50" rx="9" fill="#f6e4bf" stroke="#e2efde" stroke-width="1.4"/>
        """
        let last = (percent + 9) / 10 - 1
        for index in 0..<10 {
            let x = 16 + index % 5 * 22
            let y = 20 + index / 5 * 23
            art += "<g transform='translate(\(x) \(y))'><ellipse cy='2' rx='10' ry='9.6' fill='#ffefcf'/><ellipse cy='1' rx='10' ry='9.4' fill='#d6bc93'/>"
            let tenths = min(10, max(0, percent - index * 10))
            if tenths > 0 {
                art += biscuit(tenths: tenths, index: index, frame: frame, last: last, show: show)
            }
            art += "</g>"
        }
        if show == .lid, percent > 0, frame > 0 && frame < 32 {
            // Foreshorten the lid around the hinge on the back rim.
            let sweep = MeterMotion.value(frame, stops: [(8, 1), (12, 0.94), (15, 1), (19, 1), (28, 0)])
            if sweep > 0 {
                art += """
                <g transform="translate(0 5) scale(1 \(sweep))">
                <rect x="2" y="0" width="116" height="53" rx="10" fill="#66978a" stroke="#52776e"/>
                <rect x="6" y="3" width="108" height="46" rx="8" fill="none" stroke="#d6e3c7"/>
                <g transform="translate(60 26)"><path d="\(BiscuitArtwork.bear)" fill="#e7cd96"/>
                <path d="M-4-1v2m8-2v2m-5 2q1 2 2 0" stroke="#866c47" fill="none" stroke-linecap="round"/></g>
                <rect x="54" y="48" width="12" height="3" rx="1.5" fill="#ecd4a5"/></g>
                """
            }
        }
        return art
    }

    private static func biscuit(tenths: Int, index: Int, frame: Int, last: Int, show: Show) -> String {
        var lift = 0.0, tilt = 0.0, turn = 0.0, slide = 0.0
        switch show {
        case .flip where index == last:
            turn = MeterMotion.value(frame, stops: [(4,-12),(12,160),(15,180),(18,180),(25,360),(32,360)])
            lift = MeterMotion.value(frame, stops: [(4,1),(11,-7),(17,-6),(24,0),(27,-2),(32,0)])
            tilt = MeterMotion.value(frame, stops: [(4,-13),(12,9),(21,3),(24,-5),(32,0)])
        case .rattle:
            let beat = max(0, frame - index % 3)
            slide = MeterMotion.value(beat, stops: [(4,-2),(7,2.8),(11,-2),(16,1),(22,0)])
            tilt = slide * (index.isMultiple(of: 2) ? 7 : 5)
            lift = -abs(slide) * 0.8
        case .lid:
            let beat = max(0, frame - 21 - index % 3)
            lift = MeterMotion.value(beat, stops: [(3,-4),(6,0),(9,0)])
        default: break
        }
        let radians = turn * .pi / 180
        let projection = cos(radians)
        let thickness = BiscuitArtwork.thickness + 2.3 * abs(sin(radians))
        let bite = -10 + 2 * tenths
        let clip = tenths == 10 ? "" : "clip-path='url(#cut\(index))'"
        // Clip the baked edge, both faces and the filling in the same local coordinates.
        let shape = "<path d='\(BiscuitArtwork.bear)'/>"
        let front = BiscuitArtwork.face(index: index)
        let back = "<path d='M-5-2l8-2m-7 6 9-2m-7 6 6-1' fill='none' stroke='#b17850' stroke-width='1.15' stroke-linecap='round'/>"
        var art = """
        <defs><clipPath id="cut\(index)"><path d="M-13-12H\(bite)l0 5q-2 1 0 3q-2.3 2-.2 4q-1.8 2 .2 4v9H-13Z"/></clipPath></defs>
        <ellipse cy="5" rx="\(Double(tenths) * 0.83)" cx="\(tenths-10)" ry="3.7" fill="#866747" opacity="\(0.23 + lift * 0.014)"/>
        <g transform="translate(\(slide) \(lift)) rotate(\(tilt))">
        """
        // Offset cross-sections give the edge real thickness even when the face turns edge-on.
        for layer in stride(from: 4, through: 0, by: -1) {
            let depth = Double(layer) * thickness / 4
            let scale = max(0.035, abs(projection)) * (projection < 0 ? -1 : 1)
            let fill = layer > 0 ? BiscuitArtwork.crust : (projection < 0 ? "#d19a66" : "url(#baked)")
            art += "<g transform='translate(0 \(depth)) scale(1 \(scale))'><g \(clip) fill='\(fill)'>\(shape)"
            if layer == 0 { art += projection < 0 ? back : front }
            art += "</g></g>"
        }
        if show == .sprinkles, (1..<32).contains(frame) {
            art += sprinkles(index: index, tenths: tenths, frame: frame, clip: clip)
        }
        return art + "</g>"
    }

    private static func sprinkleStart(_ seed: Int) -> Int {
        1 + Int(MeterMotion.jitter(seed, 1) * 9)
    }

    private static func sprinkles(index: Int, tenths: Int, frame: Int, clip: String) -> String {
        let colors = ["#ec82a2", "#85c3de", "#f0bd51", "#88bda2", "#b99aca"]
        let opacity = 1 - MeterMotion.progress(frame, 24, 32)
        var art = "<defs><clipPath id='icing\(index)'><path d='\(BiscuitArtwork.bear)'/></clipPath></defs>"
        for grain in 0..<3 {
            let seed = index * 3 + grain
            let start = sprinkleStart(seed)
            guard frame >= start else { continue }
            let t = MeterMotion.progress(frame, start, start + 9)
            let targetX = -8.5 + Double(tenths) * 1.7 * MeterMotion.jitter(seed, 2)
            let targetY = -5 + 10 * MeterMotion.jitter(seed, 3)
            let x = targetX + 3 * (1 - t)
            let y = targetY - 22 * (1 - t * t)
            let turn = Double(seed * 47) + (1 - t) * 220
            let mark = "<rect x='-.9' y='-2' width='1.8' height='4' rx='.9' fill='\(colors[seed % colors.count])' opacity='\(opacity)' transform='translate(\(x) \(y)) rotate(\(turn))'/>"
            if t < 1 {
                art += mark
            } else {
                art += "<g \(clip)><g clip-path='url(#icing\(index))'>\(mark)</g></g>"
            }
        }
        return art
    }

}
