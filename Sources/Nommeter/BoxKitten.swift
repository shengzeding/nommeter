import AppKit
import ImageIO

enum BoxKitten {
    enum Show: Int, CaseIterable { case snuggle, peek, knead, doze }
    static let frameCount = 68
    private static let parts: [CGImage] = {
        guard let url = Bundle.main.url(forResource: "BoxKitten", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let atlas = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return (0..<32).compactMap { i in
            let size: CGSize
            switch i {
            case 18, 19: size = CGSize(width: 250, height: 142)
            case 20, 21: size = CGSize(width: 65, height: 106)
            default: size = CGSize(width: 208, height: 256)
            }
            return atlas.cropping(to: CGRect(origin: CGPoint(x: i % 8 * 256, y: i / 8 * 256), size: size))
        }
    }()

    static func image(_ fraction: Double, weekly: Bool, frame: Int, show: Show = .snuggle) -> NSImage? {
        guard parts.count == 32 else { return nil }
        let extraDepth = 22
        let width = 256, height = 192 + extraDepth
        guard let ctx = CGContext(data: nil, width: width*2, height: height*2, bitsPerComponent: 8,
                                  bytesPerRow: width*8, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: 2, y: 2)
        ctx.interpolationQuality = .high
        func motion(_ stops: [(Int,Double)]) -> Double { MeterMotion.value(frame, stops: stops) }

        // At a quarter the eyes clear the cardboard; halfway up the chin meets it.
        let visible = 23 + MeterMotion.value(Int((fraction*100).rounded()), stops: [(25,63),(50,85),(100,99)])
        let curious = show == .snuggle ? motion([(4,0),(17,1),(49,1),(65,0)]) : 0
        let snuggle = show == .snuggle ? motion([(20,0),(32,1),(42,0.86),(49,1),(59,0)]) : 0
        let tuck = show == .peek ? motion([(4,0),(17,1),(24,1),(38,0)]) : 0
        let peek = show == .peek ? motion([(22,0),(38,1),(49,1),(65,0)]) : 0
        // Rise onto the lip before shifting weight from paw to paw.
        let knead = show == .knead ? motion([(3,0),(16,1),(52,1),(68,0)]) : 0
        let leftPress = show == .knead ? motion([(16,0),(22,1),(30,0),(36,0),(42,1),(50,0)]) : 0
        let rightPress = show == .knead ? motion([(24,0),(31,1),(39,0),(44,0),(51,1),(58,0)]) : 0
        // Find the edge, nod off against it, then lift the head with a start.
        let settle = show == .doze ? motion([(4,0),(15,1),(55,1),(68,0)]) : 0
        let nod = show == .doze ? motion([(16,0),(26,0.55),(30,0.42),(43,1),(49,1),(54,-0.19),(61,0)]) : 0
        let exposed = visible + max(0,103-visible)*curious - max(0,visible-105)*snuggle
            + (8-visible)*tuck + (108-visible)*peek + (117-visible)*knead
            - 3*(leftPress+rightPress) + (92-visible)*settle - 20*nod
        let earStops: [(Int, Double)]
        let lidStops: [(Int, Double)]
        switch show {
        case .snuggle:
            earStops = [(3,0),(7,5),(12,0),(60,0),(64,3),(68,0)]
            lidStops = [(18,0),(30,8),(45,8),(56,0)]
        case .peek:
            earStops = [(3,0),(8,5),(13,0),(43,0),(48,4),(55,0)]
            lidStops = [(9,0),(16,8),(25,8),(32,0)]
        case .knead:
            earStops = [(3,0),(7,4),(12,0)]
            lidStops = [(18,0),(29,5),(49,5),(58,0)]
        case .doze:
            earStops = [(55,0),(58,5),(64,0)]
            lidStops = [(14,0),(25,6),(30,4),(41,8),(49,8),(53,0)]
        }
        let ear = Int(motion(earStops).rounded())
        let lid = Int(motion(lidStops).rounded())
        let face = ear > 0 ? (weekly ? 26 : 21)+ear : (weekly ? 9 : 0)+lid
        let box = CGRect(x: 14, y: 5, width: 228, height: CGFloat(72 + extraDepth))
        ctx.draw(parts[18], in: box)
        ctx.saveGState()
        // The near lip sits 57/72 of the way up the painted box.
        let rim = box.minY + box.height * (57.0 / 72.0)
        // The kitten fits between the side walls. The floor lies entirely
        // behind the opaque front panel, even when the kitten crouches.
        ctx.clip(to: CGRect(x: 0, y: box.minY + 12, width: CGFloat(width), height: CGFloat(height)))
        ctx.translateBy(x: 131 - 3*snuggle + 9*peek + 3*(rightPress-leftPress), y: rim+exposed-94)
        ctx.rotate(by: 0.35 - 0.06*curious + 0.16*snuggle - 0.54*peek + 0.24*nod - 0.15*knead + 0.08*(leftPress-rightPress))
        ctx.draw(parts[face], in: CGRect(x: -71, y: -72, width: 142, height: 157))
        ctx.restoreGState()
        ctx.draw(parts[19], in: box)
        // Curl the two little felt paws over the front lip as the chest clears it.
        let perch = max(knead, max(0,min(1,(exposed-104)/15)))
        if perch > 0 {
            ctx.saveGState()
            ctx.setAlpha(perch)
            for (x, press) in [(100.0, leftPress), (141.0, rightPress)] {
                ctx.draw(parts[weekly ? 21 : 20], in: CGRect(x: x-2*press, y: rim-7*perch-11*press, width: 23+4*press, height: 24+6*press))
            }
            ctx.restoreGState()
        }
        return ctx.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: width, height: height)) }
    }
}
