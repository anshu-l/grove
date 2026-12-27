import AppKit
// Draws the app icon: a quiet tick ring on deep green. Usage: icon <folder.iconset>
let folder = CommandLine.arguments[1]
func srgb(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = points * scale, k = CGFloat(n) / 1024
    let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: k, y: k)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: CGColor(gray: 0, alpha: 0.28))
    c.addPath(tile); c.setFillColor(srgb(0x1A6650)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [srgb(0x237A60), srgb(0x124A3A)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    c.setStrokeColor(srgb(0xF6F5F0)); c.setLineCap(.round); c.setLineJoin(.round)
    let heavy: CGFloat = n <= 32 ? 72 : 52
    c.setLineWidth(heavy)
    // The ring stays open where the tick leaves it.
    c.addArc(center: CGPoint(x: 512, y: 512), radius: 232, startAngle: 0.14, endAngle: 1.22, clockwise: true)
    c.strokePath()
    c.move(to: CGPoint(x: 408, y: 520)); c.addLine(to: CGPoint(x: 490, y: 438)); c.addLine(to: CGPoint(x: 706, y: 668))
    c.strokePath()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: folder + "/" + name))
}
