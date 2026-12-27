import AppKit
// Generated wallpapers, so no real photo or desktop is ever used.
struct RNG { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF) } }
enum Backdrop: String, CaseIterable { case dawn, night, white, busy
  func draw(_ c: CGContext, _ s: CGSize) {
    func col(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h>>16&255)/255, green: CGFloat(h>>8&255)/255, blue: CGFloat(h&255)/255, alpha: a) }
    func grad(_ cs: [CGColor], _ y0: CGFloat, _ y1: CGFloat) { c.drawLinearGradient(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cs as CFArray, locations: nil)!, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    func ridge(_ base: CGFloat, _ amp: CGFloat, _ f: CGFloat, _ ph: CGFloat, _ rough: CGFloat, _ top: UInt32, _ bot: UInt32) {
      var r = RNG(s: UInt64(ph*1000)+7); let p = CGMutablePath(); p.move(to: .zero)
      var x: CGFloat = 0; while x <= s.width { let t = x/s.width
        let y = base + amp*(sin(t*f+ph)*0.6 + sin(t*f*2.3+ph*2)*0.28 + sin(t*f*5.1+ph*3)*0.12) + rough*r.next(); p.addLine(to: CGPoint(x: x, y: y*s.height)); x += rough > 0.008 ? 5 : 2 }
      p.addLine(to: CGPoint(x: s.width, y: 0)); p.closeSubpath()
      c.saveGState(); c.addPath(p); c.clip(); grad([col(top), col(bot)], (base+amp)*s.height, (base-amp*2.5)*s.height); c.restoreGState() }
    switch self {
    case .dawn:
      grad([col(0x5F87B8), col(0xA9BFD3), col(0xF1D9BD), col(0xF3B98A)], s.height, s.height*0.42)
      ridge(0.60,0.05,5,0.4,0.003,0x7F9BB8,0xA8B4C0); ridge(0.50,0.06,6,2.1,0.004,0x4F708C,0x7D93A0); ridge(0.40,0.06,7,4.0,0.006,0x3C6157,0x5E7F62); ridge(0.27,0.07,5,1.2,0.012,0x8A8A3C,0x3F5A2E); ridge(0.12,0.06,8,3.3,0.03,0x20382A,0x101F18)
    case .night:
      grad([col(0x070B18), col(0x16233F), col(0x2E3B5E)], s.height, s.height*0.3)
      var r = RNG(s: 9); for _ in 0..<220 { let d = 0.6+1.6*r.next(); c.setFillColor(col(0xFFFFFF, 0.2+0.6*r.next())); c.fillEllipse(in: CGRect(x: r.next()*s.width, y: s.height*(0.45+0.55*r.next()), width: d, height: d)) }
      ridge(0.45,0.06,5,0.9,0.004,0x14203A,0x101A2E); ridge(0.3,0.07,6,2.9,0.01,0x0B1322,0x070C16); ridge(0.13,0.05,8,1.3,0.03,0x04070D,0x020407)
    case .white:
      c.setFillColor(col(0xFFFFFF)); c.fill(CGRect(origin: .zero, size: s)); var r = RNG(s: 4); var y = s.height-24
      while y > 0 { var x: CGFloat = 24; while x < s.width-60 { let w = 14+60*r.next(); c.setFillColor(col(0x222222, 0.85)); c.fill(CGRect(x: x, y: y, width: w, height: 7)); x += w+7 }; y -= 19 }
    case .busy:
      var r = RNG(s: 21); let cs: [UInt32] = [0xE4572E,0x17BEBB,0xFFC914,0x2E282A,0x76B041,0xF6F7EB,0x3F51B5,0x111111,0xFF80AB]
      var y: CGFloat = 0; while y < s.height { var x: CGFloat = 0; let h = 26+70*r.next(); while x < s.width { let w = 26+110*r.next(); c.setFillColor(col(cs[Int(r.next()*8.99)])); c.fill(CGRect(x: x, y: y, width: w+1, height: h+1)); x += w }; y += h }
    }
  }
}
/// The backdrop inside a frame of coloured blocks that nothing else on a screen looks like. The frame proves a grab is ours, then is cut off.
final class BackdropView: NSView {
  static let edge: CGFloat = 16
  var kind = Backdrop.dawn
  static func block(_ i: Int) -> (CGFloat, CGFloat, CGFloat) { i % 2 == 0 ? (0.45, 0.20, 0.80) : (0.15, 0.55, 0.30) }
  override func draw(_ r: NSRect) {
    let c = NSGraphicsContext.current!.cgContext, e = BackdropView.edge, s = bounds.size
    var i = 0, x: CGFloat = 0
    while x < max(s.width, s.height) {
      let (r, g, b) = BackdropView.block(i)
      c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
      for q in [CGRect(x: x, y: 0, width: 32, height: e), CGRect(x: x, y: s.height - e, width: 32, height: e), CGRect(x: 0, y: x, width: e, height: 32), CGRect(x: s.width - e, y: x, width: e, height: 32)] { c.fill(q) }
      i += 1; x += 32
    }
    let inside = bounds.insetBy(dx: e, dy: e)
    c.clip(to: inside); c.translateBy(x: e, y: e)
    kind.draw(c, inside.size)
  }
}
