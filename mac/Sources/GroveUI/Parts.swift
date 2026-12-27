import GroveCore
import SwiftUI

/// The completion circle. Its hit area is larger than it looks.
struct Tick: View {
    var done: Bool
    var title: String
    var size: CGFloat = 18
    var hit: CGFloat = 28
    var action: () -> Void
    @State private var over = false
    @Environment(\.textScale) private var scale

    var body: some View {
        Button(action: action) {
            ZStack {
                if done {
                    Circle().fill(Color.accentInk)
                    Image(systemName: "checkmark").font(.system(size: size * scale * 0.5, weight: .bold)).foregroundStyle(Color.onAccentInk)
                } else {
                    Circle().strokeBorder(over ? Color.accentInk : Color.ring, lineWidth: 1.25)
                    if over { Image(systemName: "checkmark").font(.system(size: size * scale * 0.45, weight: .semibold)).foregroundStyle(Color.accentInk) }
                }
            }
            .frame(width: size * scale, height: size * scale)
            .frame(width: max(hit, size * scale), height: max(hit, size * scale))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 && !Hover.off }
        // Keep the visible circle on the text margin; only the hit area hangs out.
        .padding(.horizontal, -(max(hit, size * scale) - size * scale) / 2)
        .accessibilityLabel(done ? "Mark \(title) as not done" : "Mark \(title) as done")
        .accessibilityAddTraits(done ? .isSelected : [])
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(14, .medium)
            .foregroundStyle(Color.onAccentInk)
            .frame(maxWidth: .infinity).frame(minHeight: 38)
            .background(Color.accentInk.opacity(configuration.isPressed ? 0.85 : 1), in: .soft(10))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(.soft(10))
    }
}

/// Text buttons. `soft` gives a quiet fill, for the few places that need a visible button.
struct QuietButton: ButtonStyle {
    var tint = Color.accentInk
    var soft = false
    var size: CGFloat = 13
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, style: self) }
    private struct Look: View {
        let configuration: Configuration
        let style: QuietButton
        @State private var over = false
        var body: some View {
            configuration.label.type(style.size, .medium)
                .foregroundStyle(style.tint)
                .padding(.horizontal, style.soft ? 12 : 8).frame(minHeight: 28)
                .background(style.soft || over || configuration.isPressed ? (configuration.isPressed || (style.soft && over) ? Color.strongFill : Color.quietFill) : .clear, in: .soft(8))
                .contentShape(.soft(8))
                .onHover { over = $0 && !Hover.off }
        }
    }
}

struct IconButton: View {
    var icon: String, label: String
    var size: CGFloat = 14
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).type(size, .medium).foregroundStyle(Color.ink)
                .frame(width: 28, height: 28)
                .background(over ? Color.quietFill : .clear, in: .soft(8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 && !Hover.off }
        .accessibilityLabel(label).help(label)
    }
}

struct MicButton: View {
    var size: CGFloat = 28
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "mic.fill").font(.system(size: size * 0.43, weight: .medium)).foregroundStyle(Color.onAccentInk)
                .frame(width: size, height: size)
                .background(Color.accentInk.opacity(over ? 0.88 : 1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain).onHover { over = $0 && !Hover.off }
        .accessibilityLabel("Speak tasks").help("Speak tasks")
    }
}

/// Captures turn hover off, so the pointer of whoever is at the Mac leaves no trace in them.
enum Hover { nonisolated(unsafe) static var off = false }

/// Hover and keyboard selection share one quiet fill.
struct RowSurface: ViewModifier {
    var selected = false
    var base = Color.clear
    @State private var over = false
    func body(content: Content) -> some View {
        content.background(selected ? Color.strongFill : over ? Color.quietFill : base, in: .soft(10))
            .overlay { if selected { RoundedRectangle.soft(10).strokeBorder(Color.accentInk.opacity(0.55), lineWidth: 1) } }
            .onHover { over = $0 && !Hover.off }
    }
}
extension View {
    func rowSurface(selected: Bool = false, base: Color = .clear) -> some View { modifier(RowSurface(selected: selected, base: base)) }
}

extension View {
    /// Placeholder text we can keep readable on glass. The system one is too faint.
    func hint(_ text: String, _ empty: Bool, _ size: CGFloat) -> some View {
        overlay(alignment: .leading) { if empty { Text(text).type(size).foregroundStyle(Color.inkMuted).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}

/// The system switch turns grey whenever the panel is not the key window, which reads as "off".
struct SoftSwitch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            Capsule().fill(c.isOn ? Color.accentInk : Color(nsColor: Ink.dynamic(0x17211C, 0xEEF4F0, 0.30, 0.30))).frame(width: 32, height: 19)
                .overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(.white).frame(width: 15, height: 15).padding(2) }
                .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).animation(.easeOut(duration: 0.12), value: c.isOn)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

struct Hairline: View { var body: some View { Rectangle().fill(Color.hair).frame(height: 0.5) } }

struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text).type(12, .medium).foregroundStyle(Color.inkMuted)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// The colour of a task, at the edge of its row.
struct ColourBar: View {
    var tint: Tint?
    var body: some View {
        if let tint { Capsule().fill(Color.tint(tint)).frame(width: 3).padding(.vertical, 5).accessibilityHidden(true) }
    }
}

/// Four colours and none. The names show on hover and are read by VoiceOver.
struct Swatches: View {
    @Binding var tint: Tint?
    var size: CGFloat = 16
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tint.allCases, id: \.self) { t in one(t, t.name) }
            one(nil, "No colour")
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Colour")
    }
    private func one(_ t: Tint?, _ name: String) -> some View {
        Button { tint = t } label: {
            ZStack {
                if let t { Circle().fill(Color.tint(t)) } else { Circle().strokeBorder(Color.ring, lineWidth: 1.25).overlay { Capsule().fill(Color.ring).frame(width: size - 4, height: 1.25).rotationEffect(.degrees(-45)) } }
            }
            .frame(width: size, height: size)
            .overlay { if tint == t { Circle().strokeBorder(Color.ink.opacity(0.75), lineWidth: 1.5).padding(-3.5) } }
            .frame(width: size + 10, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(tint == t ? .isSelected : [])
    }
}

/// Back, title and one optional action.
struct PageHeader<Trailing: View>: View {
    @EnvironmentObject var model: AppModel
    var title: String
    var parent: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { model.back() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").type(12, .semibold)
                        Text(parent ?? model.parentTitle).type(13)
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 28).padding(.trailing, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Back to \(parent ?? model.parentTitle)")
                Spacer()
                trailing
            }
            if !title.isEmpty {
                Text(title).type(24, .semibold).tracking(-0.3).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.horizontal, 20).padding(.top, 14)
    }
}
extension PageHeader where Trailing == EmptyView {
    init(title: String, parent: String? = nil) { self.init(title: title, parent: parent) { EmptyView() } }
}

struct EmptyNote: View {
    var title: String, detail: String
    var body: some View {
        VStack(spacing: 4) {
            Text(title).type(15, .medium).foregroundStyle(Color.ink)
            Text(detail).type(13).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

/// One task line, used on every page. Times never truncate, titles do.
struct TaskRow: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var time: String?
    var timeLate = false
    var detail: [Detail] = []
    var emphasised = false
    var tickOff: (() -> Void)?

    struct Detail: Hashable { var text: String; var icon: String?; var attention = false }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Tick(done: item.done != nil, title: item.title) { (tickOff ?? { model.toggle(item.id) })() }
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            Button { model.go(.details(item.id)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.title).type(14, emphasised ? .semibold : .regular)
                            .foregroundStyle(item.done == nil ? Color.ink : Color.inkMuted)
                            .strikethrough(item.done != nil, color: .inkMuted).lineLimit(emphasised ? 2 : 1)
                        Spacer(minLength: 0)
                        if let time {
                            Text(time).type(13, digits: true).foregroundStyle(timeLate ? Color.attentionInk : Color.inkMuted).lineLimit(1).fixedSize()
                        }
                    }
                    if !detail.isEmpty { DetailLine(detail: detail) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken)
            .accessibilityHint("Opens details")
        }
        .overlay(alignment: .leading) { ColourBar(tint: item.color).offset(x: -8) }
    }

    private var spoken: String { ([item.title] + [item.color?.name].compactMap { $0 } + [time].compactMap { $0 } + detail.map(\.text)).joined(separator: ", ") }
}

struct DetailLine: View {
    var detail: [TaskRow.Detail]
    var body: some View {
        detail.enumerated().reduce(Text("")) { t, d in
            let sep = d.offset == 0 ? Text("") : Text("  \u{00B7}  ").foregroundColor(.inkMuted)
            let icon = d.element.icon.map { Text(Image(systemName: $0)) + Text(" ") } ?? Text("")
            return t + sep + (icon + Text(d.element.text)).foregroundColor(d.element.attention ? .attentionInk : .inkMuted)
        }
        .type(12, digits: true).lineLimit(1)
    }
}

extension AppModel {
    /// The small line under a title: only what the row does not already say.
    func detail(_ i: Item, deadlineShown: Bool = false, list: Bool = true, late: Bool = false) -> [TaskRow.Detail] {
        var d: [TaskRow.Detail] = []
        if late { d.append(.init(text: "Overdue", icon: "clock", attention: true)) }
        if i.high { d.append(.init(text: "High", icon: "exclamationmark", attention: true)) }
        if let m = i.duration { d.append(.init(text: Words.duration(m))) }
        if !deadlineShown, let x = i.deadline {
            d.append(.init(text: "due " + (x.day == now.day ? x.minute.map(words.time) ?? "today" : words.deadline(x, now: now))))
        }
        if let c = stepCounts[i.id], c.all > 0 { d.append(.init(text: "\(c.done) of \(c.all) steps")) }
        if i.rule != nil { d.append(.init(text: "Repeats", icon: "repeat")) }
        if list, let l = listName(i.list) { d.append(.init(text: l)) }
        return d
    }
}
