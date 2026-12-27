import AppKit
import SwiftUI

/// One pane of glass: live blur, one even tint, one inner hairline, one soft shadow. Nothing else.
///
/// The window is larger than the pane by `margin` on every side so the shadow can be drawn here. The system
/// window shadow is off: it adds its own dark outline and bright rim, which is what makes panels look bevelled.
public final class GlassView: NSView {
    public struct Look {
        public var material: NSVisualEffectView.Material
        public var light: CGFloat, dark: CGFloat
        public static var standard = Look(material: .popover, light: 0.62, dark: 0.60)
    }

    public static let margin: CGFloat = 44
    private let radius: CGFloat
    private let blur = NSVisualEffectView()
    private let shade = CALayer(), shadeCut = CAShapeLayer()
    private let tint = CAShapeLayer()
    private let rim = CAGradientLayer(), rimLine = CAShapeLayer()
    private let drawing = NSView(), clip = NSView()
    public let content: NSView
    public var look = Look.standard { didSet { restyle() } }
    private var watch: NSObjectProtocol?

    public init(content: NSView, radius: CGFloat) {
        self.content = content
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(shade)
        shade.mask = shadeCut
        shadeCut.fillRule = .evenOdd
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.maskImage = GlassView.mask(radius)
        drawing.wantsLayer = true
        drawing.layer?.addSublayer(tint)
        drawing.layer?.addSublayer(rim)
        rim.mask = rimLine
        rimLine.fillColor = nil
        rimLine.strokeColor = .black
        // Pages may be larger than the pane while it grows, and must not show in the shadow margin.
        clip.wantsLayer = true
        clip.layer?.cornerRadius = radius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.masksToBounds = true
        clip.addSubview(content)
        for v in [blur, drawing, clip] { addSubview(v) }
        watch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restyle() }
            }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { watch.map(NSWorkspace.shared.notificationCenter.removeObserver) }

    /// The visible pane, inside the shadow margin.
    public var pane: NSRect { bounds.insetBy(dx: GlassView.margin, dy: GlassView.margin) }

    private static func path(_ r: NSRect, _ radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath
    }

    /// Stretchable mask with continuous corners. The blur itself is cut, so no square shows at the corners.
    private static func mask(_ radius: CGFloat) -> NSImage {
        let cap = ceil(radius * 1.6)
        let image = NSImage(size: NSSize(width: cap * 2 + 2, height: cap * 2 + 2), flipped: false) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.addPath(path(r, radius))
            c.setFillColor(.black)
            c.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }

    public override func layout() {
        super.layout()
        let p = pane
        blur.frame = p
        clip.frame = p
        content.frame = clip.bounds
        drawing.frame = p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inside = NSRect(origin: .zero, size: p.size)
        shade.frame = bounds
        shade.shadowPath = GlassView.path(p, radius)
        let cut = CGMutablePath()
        cut.addRect(bounds)
        cut.addPath(GlassView.path(p, radius))
        shadeCut.frame = bounds
        shadeCut.path = cut
        tint.frame = inside
        tint.path = GlassView.path(inside, radius)
        rim.frame = inside
        rimLine.frame = inside
        rimLine.lineWidth = solid ? 1 : 0.5
        let half = rimLine.lineWidth / 2
        rimLine.path = GlassView.path(inside.insetBy(dx: half, dy: half), radius - half)
        CATransaction.commit()
    }

    var onSolid: (Bool) -> Void = { _ in } { didSet { onSolid(solid) } }
    private var solid: Bool {
        let w = NSWorkspace.shared
        return forceSolid || w.accessibilityDisplayShouldReduceTransparency || w.accessibilityDisplayShouldIncreaseContrast
    }
    /// Lets the capture tool show the Reduce Transparency look without changing system settings.
    public var forceSolid = false { didSet { restyle() } }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let scale = window?.backingScaleFactor ?? 2
        for l in [shade, shadeCut, tint, rim, rimLine] { l.contentsScale = scale }
        restyle()
    }

    private func restyle() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blur.isHidden = solid
        onSolid(solid)
        blur.material = look.material
        tint.fillColor = (solid ? Ink.hex(dark ? 0x1C2521 : 0xFFFFFF)
            : dark ? Ink.hex(0x0F1714, look.dark) : Ink.hex(0xFFFFFF, look.light)).cgColor
        func white(_ a: CGFloat) -> CGColor { CGColor(gray: 1, alpha: a) }
        let edge = Ink.hex(dark ? 0x8FA096 : 0x6B7A72).cgColor
        rim.colors = solid ? [edge, edge] : dark ? [white(0.30), white(0.13), white(0.10)] : [white(0.95), white(0.60), white(0.50)]
        // Brighter only along the top edge, then level.
        rim.locations = solid ? [0, 1] : [0, 0.12, 1]
        rim.startPoint = CGPoint(x: 0.5, y: 1)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        shade.shadowColor = .black
        shade.shadowOpacity = dark ? 0.34 : 0.20
        shade.shadowRadius = 17
        shade.shadowOffset = CGSize(width: 0, height: -7)
        CATransaction.commit()
        needsLayout = true
    }

    /// Clicks in the shadow belong to whatever is behind.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        return pane.contains(p) ? super.hitTest(point) : nil
    }
}

/// Drags the window. With `click`, pressing without moving is a click.
struct WindowDrag: NSViewRepresentable {
    var click: (() -> Void)?
    final class Handle: NSView {
        var click: (() -> Void)?
        private var down: NSEvent?
        override func mouseDown(with event: NSEvent) { down = event }
        override func mouseDragged(with event: NSEvent) {
            guard let d = down, hypot(event.locationInWindow.x - d.locationInWindow.x, event.locationInWindow.y - d.locationInWindow.y) > 3 else { return }
            down = nil
            (window as? GlassPanel)?.dragged = true
            window?.performDrag(with: d)
        }
        override func mouseUp(with event: NSEvent) { if down != nil { down = nil; click?() } }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.click = click }
}
