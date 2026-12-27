import AppKit
import GroveCore
import SwiftUI

/// The colours of SPEC section 2, resolved for light or dark by the system.
enum Ink {
    static func dynamic(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark, da) : hex(light, la) }
    }
    static func hex(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
    }
    static let text = dynamic(0x17211C, 0xEEF4F0)
    /// Muted, accent and attention are a step darker (or lighter) than the page tokens: the glass behind them is not a fixed colour,
    /// and they must keep 4.5:1 over any wallpaper. `GroveShots <folder> contrast` measures it.
    static let muted = dynamic(0x3F4D46, 0xBECAC3)
    static let accent = dynamic(0x175A47, 0x84D6B4)
    static let onAccent = dynamic(0xFFFFFF, 0x0E1A15)
    static let attention = dynamic(0x8A3208, 0xF8B796)
    static let surface = dynamic(0xFFFFFF, 0x1C2521)
    static let line = dynamic(0xDDE3DE, 0x2E3A34)
    /// Quiet fills and dividers on glass: ink at low strength, so they take on whatever is behind.
    static let fill = dynamic(0x17211C, 0xEEF4F0, 0.055, 0.075)
    static let fillStrong = dynamic(0x17211C, 0xEEF4F0, 0.085, 0.11)
    static let field = dynamic(0xFFFFFF, 0xEEF4F0, 0.55, 0.08)
    /// The Next card: a little more light, never a grey patch.
    static let card = dynamic(0xFFFFFF, 0xEEF4F0, 0.42, 0.07)
    static let hair = dynamic(0x17211C, 0xEEF4F0, 0.10, 0.12)
    static let chip = dynamic(0x1A6650, 0x6FC3A0, 0.12, 0.18)
    static let ring = dynamic(0x17211C, 0xEEF4F0, 0.55, 0.60)
    /// A row that is being dragged: almost solid, so the rows under it do not show through its text.
    static let lifted = dynamic(0xFFFFFF, 0x26312C, 0.94, 0.96)
    static func tint(_ t: Tint) -> NSColor {
        switch t {
        case .red: return dynamic(0xC9412F, 0xF0796A)
        case .orange: return dynamic(0xD98A1F, 0xF0B45E)
        case .blue: return dynamic(0x3A73C2, 0x82B1F2)
        case .green: return dynamic(0x3E9A5F, 0x86D39B)
        }
    }
}

extension Color {
    static let ink = Color(nsColor: Ink.text)
    static let inkMuted = Color(nsColor: Ink.muted)
    static let accentInk = Color(nsColor: Ink.accent)
    static let onAccentInk = Color(nsColor: Ink.onAccent)
    static let attentionInk = Color(nsColor: Ink.attention)
    static let quietFill = Color(nsColor: Ink.fill)
    static let strongFill = Color(nsColor: Ink.fillStrong)
    static let fieldFill = Color(nsColor: Ink.field)
    static let cardFill = Color(nsColor: Ink.card)
    static let hair = Color(nsColor: Ink.hair)
    static let chipFill = Color(nsColor: Ink.chip)
    static let ring = Color(nsColor: Ink.ring)
    static let lifted = Color(nsColor: Ink.lifted)
    static func tint(_ t: Tint) -> Color { Color(nsColor: Ink.tint(t)) }
}

private struct TextScale: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues { var textScale: CGFloat { get { self[TextScale.self] } set { self[TextScale.self] = newValue } } }

/// macOS has no system text size for third-party apps, so Grove has its own setting and scales with it.
private struct Scaled: ViewModifier {
    @Environment(\.textScale) private var scale
    var size: CGFloat, weight: Font.Weight, digits: Bool
    func body(content: Content) -> some View {
        let f = Font.system(size: (size * scale * 2).rounded() / 2, weight: weight)
        content.font(digits ? f.monospacedDigit() : f)
    }
}

extension View {
    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, digits: Bool = false) -> some View {
        modifier(Scaled(size: size, weight: weight, digits: digits))
    }
}

extension Shape where Self == RoundedRectangle {
    static func soft(_ r: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: r, style: .continuous) }
}
