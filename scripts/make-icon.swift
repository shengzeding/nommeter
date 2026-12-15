// Compose the app icon from the same bear sprite as ButterBag and FocusOvenArt.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let sourceURL = URL(fileURLWithPath: "Resources/ButterBag.webp")
guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
      let atlas = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let biscuit = atlas.cropping(to: CGRect(x: 533, y: 127, width: 259, height: 191)) else {
    fatalError("Cannot load the butter biscuit from \(sourceURL.path)")
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func icon(_ size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    // Quartz shadow geometry is expressed in device pixels.
    let scale = CGFloat(size) / 1024
    func shadow(_ y: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        ctx.setShadow(offset: CGSize(width: 0, height: -y * scale), blur: blur * scale,
                      color: CGColor(srgbRed: 0.39, green: 0.15, blue: 0.04, alpha: alpha))
    }
    ctx.saveGState()
    shadow(11, 24, 0.32)
    ctx.addPath(shape)
    ctx.setFillColor(CGColor(srgbRed: 0.91, green: 0.57, blue: 0.34, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(shape)
    ctx.clip()
    let cream = CGColor(srgbRed: 1, green: 0.96, blue: 0.84, alpha: 1)
    let peach = CGColor(srgbRed: 1, green: 0.76, blue: 0.58, alpha: 1)
    let glaze = CGGradient(colorsSpace: space, colors: [cream, peach] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(glaze, start: CGPoint(x: 405, y: 924), end: CGPoint(x: 619, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.addPath(shape)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.99, blue: 0.92, alpha: 0.6))
    ctx.setLineWidth(9)
    ctx.strokePath()

    let width: CGFloat = 698
    let height = width * CGFloat(biscuit.height) / CGFloat(biscuit.width)
    ctx.interpolationQuality = .high
    shadow(21, 30, 0.34)
    ctx.draw(biscuit, in: CGRect(x: 512 - width / 2, y: 518 - height / 2, width: width, height: height))
    return ctx.makeImage()!
}

for base in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let suffix = scale == 2 ? "@2x" : ""
        let url = dir.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { fatalError("Could not create \(url.lastPathComponent)") }
        CGImageDestinationAddImage(output, icon(base * scale), nil)
        guard CGImageDestinationFinalize(output) else { fatalError("Could not write \(url.path)") }
    }
}
