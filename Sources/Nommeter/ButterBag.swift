import AppKit
import ImageIO

enum ButterBag {
    static let size = CGSize(width: 54, height: 72)

    private static let parts: (body: CGImage, cuff: CGImage, biscuit: CGImage, edge: CGImage)? = {
        guard let url = Bundle.main.url(forResource: "ButterBag", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let body = sheet.cropping(to: CGRect(x: 64, y: 104, width: 312, height: 336)),
              let cuff = sheet.cropping(to: CGRect(x: 64, y: 12, width: 312, height: 92)),
              let biscuit = sheet.cropping(to: CGRect(x: 533, y: 127, width: 259, height: 191)),
              let edge = sheet.cropping(to: CGRect(x: 550, y: 350, width: 196, height: 70))
        else { return nil }
        return (body, cuff, biscuit, edge)
    }()

    static func image(percent: Int, weekly: Bool, frame: Int) -> NSImage? {
        guard let parts else { return nil }
        guard let c = CGContext(data: nil, width: Int(size.width)*3, height: Int(size.height)*3, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        // Work in the source painting's coordinates, with y increasing downwards.
        c.translateBy(x: -32, y: 197)
        c.scaleBy(x: 0.224, y: -0.224)
        func paint(_ sprite: CGImage, _ rect: CGRect) {
            c.saveGState()
            c.translateBy(x: rect.minX, y: rect.maxY)
            c.scaleBy(x: 1, y: -1)
            c.draw(sprite, in: CGRect(origin: .zero, size: rect.size))
            c.restoreGState()
        }
        let open = MeterMotion.value(frame, stops: [(2,0),(8,1),(23,1),(31,0)])
        let lift = MeterMotion.value(frame, stops: [(5,0),(13,1),(16,0.96),(21,0.96),(28,0)])
        let tilt = MeterMotion.value(frame, stops: [(10,0),(16,-0.08),(21,-0.08),(27,0)])
        let cuffHeight = 104 + 80 * open
        paint(parts.body, CGRect(x: 128, y: 208, width: 624, height: 672))
        paint(parts.cuff, CGRect(x: 128, y: 208-cuffHeight, width: 624, height: cuffHeight))

        let amount = min(100, max(0, percent))
        let count = (amount+19)/20
        func paintBiscuit(_ index: Int) {
            let last = index == count-1
            let rise = last ? lift : 0
            // Sink the entire stack at partial levels. Even the thinnest
            // remainder grows continuously, and the top face stays centered.
            let missingLayer = Double(count*20-amount)/20
            let floor = 809.0 - Double(index)*108 + missingLayer*108
            let width = 232 + 65*rise
            let height = 126 + 92*rise
            c.saveGState()
            c.translateBy(x: 457-15*rise, y: floor + (146-floor)*rise)
            c.rotate(by: last ? tilt : 0)
            let bounds = CGRect(x: -width/2, y: -height, width: width, height: height)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            if last {
                paint(parts.biscuit, bounds)
            } else {
                // The broad baked edge faces the window. Only the cookie at
                // the top of the stack is tipped up enough to show its face.
                let edge = CGPath(roundedRect: bounds, cornerWidth: 44, cornerHeight: 28, transform: nil)
                c.addPath(edge)
                c.clip()
                paint(parts.edge, bounds)
            }
            if weekly {
                c.setBlendMode(.sourceAtop)
                c.setFillColor(NSColor(srgbRed: 0.49, green: 0.22, blue: 0.09, alpha: 0.28).cgColor)
                c.fill(bounds)
            }
            c.endTransparencyLayer()
            c.restoreGState()
        }

        // The window and the open mouth are two views of the same travelling biscuit.
        let window = CGRect(x: 341, y: 229, width: 236, height: 578)
        c.saveGState()
        c.addPath(CGPath(roundedRect: window, cornerWidth: 36, cornerHeight: 36, transform: nil))
        c.clip()
        for i in 0..<count { paintBiscuit(i) }
        c.restoreGState()

        if count > 0 && lift > 0 {
            c.saveGState()
            let lip = 208 - cuffHeight
            c.move(to: CGPoint(x: 212, y: -170))
            c.addLine(to: CGPoint(x: 212, y: lip + cuffHeight*0.22))
            c.addQuadCurve(to: CGPoint(x: 678, y: lip + cuffHeight*0.22),
                           control: CGPoint(x: 445, y: lip + cuffHeight*0.78))
            c.addLine(to: CGPoint(x: 678, y: -170))
            c.closePath()
            c.clip()
            paintBiscuit(count-1)
            c.restoreGState()
        }
        return c.makeImage().map { NSImage(cgImage: $0, size: size) }
    }
}
