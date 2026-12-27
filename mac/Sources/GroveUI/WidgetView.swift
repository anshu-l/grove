import AppKit
import GroveCore
import SwiftUI

/// Told by the window how large the open widget may be, and tells the window how large the resting one is.
@MainActor final class WidgetSize: ObservableObject {
    @Published var full = CGSize(width: 520, height: 660)
    var rest: (CGSize) -> Void = { _ in }
}

/// The desktop widget: small while it rests, everything Grove can do when it is open.
struct WidgetView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var size: WidgetSize
    static func scale(_ m: AppModel) -> CGFloat { max(1, 1 + (m.settings.textScale - 1) * 0.6) }

    var body: some View {
        Group {
            if model.expanded { OpenWidget().frame(width: size.full.width, height: size.full.height) } else {
                RestingWidget().fixedSize().background(GeometryReader { g in
                    Color.clear.onAppear { size.rest(g.size) }.onChange(of: g.size) { _, s in size.rest(s) }
                })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.textScale, model.settings.textScale).tint(.accentInk)
    }
}

// MARK: Resting

struct RestingWidget: View {
    @EnvironmentObject var model: AppModel
    static let width: CGFloat = 344

    var body: some View {
        let large = model.settings.widgetLarge, limit = large ? 8 : 5
        let hidden = model.store.hiddenLists
        let all = model.rows.filter { !($0.list.map(hidden.contains) ?? false) }
        let shown = all.filter { Deadlines.shows(model.filter, $0, model.now) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("Deadlines").type(15, .semibold).foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .overlay { WindowDrag { model.take(.widget); model.showWidget() }.accessibilityHidden(true) }
                    .accessibilityAddTraits(.isButton).accessibilityHint("Opens the widget").accessibilityAction { model.take(.widget); model.showWidget() }
                if let w = model.sync.word { Text(w).type(11).foregroundStyle(Color.inkMuted).padding(.trailing, 4) }
                IconButton(icon: model.adding ? "xmark" : "plus", label: model.adding ? "Close the add field" : "Add a task", size: 14) {
                    model.take(.widget); model.adding.toggle(); if model.adding { model.focusAdd += 1 }
                }
                // The add field has its own.
                if !model.adding { MicButton(size: 26) { model.take(.widget); model.beginVoice() } }
            }
            .padding(.bottom, 4)
            if model.adding { Composer().padding(.bottom, 8) }
            if !model.rows.isEmpty { FilterChips(rows: all).padding(.leading, -8).padding(.bottom, 4) }
            if shown.isEmpty { Text(model.empty).type(13).foregroundStyle(Color.inkMuted).frame(minHeight: 30) }
            DeadlineRows(rows: Array(shown.prefix(limit)), height: large ? 32 : 30)
            footer(shown.count - limit)
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.top, 11).padding(.bottom, 8)
        .frame(width: RestingWidget.width * WidgetView.scale(model), alignment: .leading)
        .contextMenu {
            Button("Open") { model.take(.widget); model.showWidget() }
            Button(large ? "Compact size" : "Large size") { model.settings.widgetLarge.toggle() }
            Button("Hide widget, \(model.settings.hotKey.label) brings it back") { model.settings.widgetShown = false }
        }
    }

    /// One quiet line at the bottom. Undo and problems use it too, so nothing jumps or covers a row.
    @ViewBuilder private func footer(_ more: Int) -> some View {
        if let m = model.message {
            HStack(alignment: .top, spacing: 4) {
                Text(m).type(12).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                Spacer(minLength: 0)
                Button("OK") { model.message = nil }.buttonStyle(QuietButton(size: 12))
            }
        } else if let u = model.undo {
            HStack(spacing: 0) {
                Text(u.text).type(12).foregroundStyle(Color.inkMuted).lineLimit(1)
                Spacer(minLength: 6)
                if u.future != nil { Button("Future ones too") { model.applyToFuture() }.buttonStyle(QuietButton(size: 12)) }
                Button("Undo") { model.undoLast() }.buttonStyle(QuietButton(size: 12))
            }
            .frame(minHeight: 28)
        } else {
            Button(more > 0 ? "+\(more) more" : "Open") { model.take(.widget); model.tab = .tasks; model.showWidget() }
                .buttonStyle(QuietButton(tint: .inkMuted, size: 12)).padding(.leading, -8).frame(minHeight: 28)
                .accessibilityLabel(more > 0 ? "\(more) more, open the widget" : "Open the widget")
        }
    }
}

extension AppModel {
    var empty: String {
        switch filter {
        case .all: return "Nothing to do"
        case .today: return "Nothing due today"
        case .tomorrow: return "Nothing due tomorrow"
        case .week: return "Nothing due next week"
        }
    }
}

// MARK: Shared parts

struct Chip: View {
    var label: String
    var count: Int?
    var on: Bool
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(label).type(12, .medium).foregroundStyle(on ? Color.accentInk : Color.inkMuted)
                if let count, count > 0 { Text("\(count)").type(12, digits: true).foregroundStyle(on ? Color.accentInk : Color.inkMuted) }
            }
            .lineLimit(1).fixedSize().padding(.horizontal, 8).frame(minHeight: 26)
            .background(on ? Color.chipFill : over ? Color.quietFill : .clear, in: .soft(8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 && !Hover.off }
        .accessibilityLabel(count.map { "\(label), \($0)" } ?? label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct FilterChips: View {
    @EnvironmentObject var model: AppModel
    var rows: [Item]
    /// Only the open widget has room for the history.
    var history = false
    static let names: [Deadlines.Filter: String] = [.all: "All", .today: "Today", .tomorrow: "Tomorrow", .week: "Next week"]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Deadlines.Filter.allCases, id: \.self) { f in
                Chip(label: FilterChips.names[f]!, count: rows.filter { Deadlines.shows(f, $0, model.now) }.count, on: model.filter == f && !(history && model.completed)) {
                    model.filter = f; model.completed = false
                }
            }
            if history { Chip(label: "Completed", on: model.completed) { model.completed = true } }
        }
    }
}

/// Rows that can be dragged up and down. The row follows the pointer, the others make room, and the window stays where it is.
struct DeadlineRows: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.textScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    var rows: [Item]
    var height: CGFloat
    var full = false
    var draggable = true
    /// Under a day heading the date would only repeat it.
    var timeOnly = false
    @State private var drag: Drag?
    @State private var landed: Drag?
    @State private var scroller = EdgeScroller()

    struct Drag: Equatable { var id: String, y: CGFloat = 0, scrolled: CGFloat = 0 }

    var body: some View {
        let h = (height * scale).rounded()
        let from = drag.flatMap { d in rows.firstIndex { $0.id == d.id } }
        let to = from.map { target($0, h) }
        let list = ForEach(Array(rows.enumerated()), id: \.element.id) { n, i in
            let mine = drag?.id == i.id
            DeadlineRow(item: i, height: h, full: full, timeOnly: timeOnly, lifted: mine, selected: model.pick == i.id && full)
                .offset(y: mine ? drag!.y + drag!.scrolled : landed?.id == i.id ? landed!.y : shift(n, from, to, h))
                .animation(mine || still || drag == nil ? nil : .easeOut(duration: 0.14), value: to)
                .zIndex(mine ? 2 : landed?.id == i.id ? 1 : 0)
                .highPriorityGesture(gesture(i.id, h), including: draggable ? .all : .subviews)
                .accessibilityAction(named: "Move up") { model.move(i.id, to: n - 1, visible: rows.map(\.id)) }
                .accessibilityAction(named: "Move down") { model.move(i.id, to: n + 1, visible: rows.map(\.id)) }
                .id(i.id)
        }
        Group { if rows.count > 150 { LazyVStack(spacing: 0) { list } } else { VStack(spacing: 0) { list } } }
            .background(EdgeScroller.Anchor(scroller: scroller))
    }

    private func target(_ from: Int, _ h: CGFloat) -> Int {
        guard let d = drag else { return from }
        return min(max(from + Int(((d.y + d.scrolled) / h).rounded()), 0), rows.count - 1)
    }
    private func shift(_ n: Int, _ from: Int?, _ to: Int?, _ h: CGFloat) -> CGFloat {
        guard let from, let to else { return 0 }
        return n > from && n <= to ? -h : n < from && n >= to ? h : 0
    }

    private func gesture(_ id: String, _ h: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { g in
                if drag?.id != id { drag = Drag(id: id); landed = nil }
                drag!.y = g.translation.height
                scroller.follow { drag?.scrolled += $0 }
            }
            .onEnded { _ in
                scroller.stop()
                guard let d = drag, let from = rows.firstIndex(where: { $0.id == id }) else { drag = nil; return }
                let to = target(from, h)
                var now = Transaction(); now.disablesAnimations = true
                withTransaction(now) {
                    landed = Drag(id: id, y: d.y + d.scrolled - CGFloat(to - from) * h)
                    drag = nil
                    model.move(id, to: to, visible: rows.map(\.id))
                }
                // The last few points to its place.
                DispatchQueue.main.async { withAnimation(still ? nil : .easeOut(duration: 0.12)) { landed?.y = 0 } }
            }
    }
}

/// Scrolls a long list while a row is held near its edge.
@MainActor final class EdgeScroller {
    fileprivate weak var view: NSView?
    private var timer: Timer?
    private var moved: (CGFloat) -> Void = { _ in }

    func follow(_ moved: @escaping (CGFloat) -> Void) {
        self.moved = moved
        guard timer == nil, view?.enclosingScrollView != nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func stop() { timer?.invalidate(); timer = nil }

    private func step() {
        guard let s = view?.enclosingScrollView, let doc = s.documentView, let w = s.window else { return stop() }
        // Also ends when the view went away in the middle of a drag.
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return stop() }
        let p = s.convert(w.mouseLocationOutsideOfEventStream, from: nil), top = s.isFlipped ? p.y : s.bounds.height - p.y, edge: CGFloat = 26
        let speed: CGFloat = top < edge ? -min(8, (edge - top) / 3) : top > s.bounds.height - edge ? min(8, (top - s.bounds.height + edge) / 3) : 0
        guard speed != 0 else { return }
        let was = s.contentView.bounds.origin.y, now = min(max(was + speed, 0), max(0, doc.frame.height - s.contentView.bounds.height))
        guard now != was else { return }
        s.contentView.scroll(to: NSPoint(x: 0, y: now))
        s.reflectScrolledClipView(s.contentView)
        moved(now - was)
    }

    struct Anchor: NSViewRepresentable {
        var scroller: EdgeScroller
        func makeNSView(context: Context) -> NSView { let v = NSView(); scroller.view = v; return v }
        func updateNSView(_ v: NSView, context: Context) { scroller.view = v }
    }
}

struct DeadlineRow: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var height: CGFloat
    var full = false
    var timeOnly = false
    var lifted = false
    var selected = false
    @State private var over = false

    var body: some View {
        let late = item.open && Deadlines.bucket(item, model.now) == .overdue
        let due = Deadlines.due(item).flatMap { timeOnly ? $0.minute.map(model.words.time) : model.words.due($0, now: model.now, full: full) }
        HStack(spacing: 10) {
            Tick(done: item.done != nil, title: item.title, size: full ? 17 : 15, hit: height) { model.toggle(item.id) }
            Button { model.openInWidget(.details(item.id)) } label: {
                HStack(spacing: 8) {
                    Text(item.title).type(full ? 14 : 13).foregroundStyle(item.done == nil ? Color.ink : Color.inkMuted).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if full, !small.isEmpty { DetailLine(detail: small).fixedSize() }
                    if let due {
                        HStack(spacing: 4) {
                            if late { Image(systemName: "clock").type(10, .semibold) }
                            Text(due).type(full ? 13 : 12.5, digits: true)
                        }
                        .foregroundStyle(late ? Color.attentionInk : Color.inkMuted).lineLimit(1).fixedSize()
                    }
                }
                .frame(height: height).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([item.title, item.color?.name, late ? "overdue" : nil, due.map { "due \($0)" }].compactMap { $0 }.joined(separator: ", ")).accessibilityHint("Opens details")
            if over, !lifted {
                Menu { RowMenu(item: item) } label: {
                    Image(systemName: "ellipsis").type(12, .medium).foregroundStyle(Color.inkMuted).frame(width: 22, height: 24).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.leading, -4).accessibilityLabel("Colour, date and more for \(item.title)").help("Colour, date and more")
            }
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .background { if lifted { RoundedRectangle.soft(8).fill(Color.lifted).shadow(color: .black.opacity(0.22), radius: 7, y: 2) } else { RoundedRectangle.soft(8).fill(selected ? Color.strongFill : over ? Color.quietFill : .clear) } }
        .overlay { if selected { RoundedRectangle.soft(8).strokeBorder(Color.accentInk.opacity(0.55), lineWidth: 1) } }
        .overlay(alignment: .leading) { ColourBar(tint: item.color) }
        .padding(.leading, -10).padding(.trailing, -6)
        .onHover { over = $0 && !Hover.off }
        .contextMenu { RowMenu(item: item) }
    }

    /// What the open widget has room for.
    private var small: [TaskRow.Detail] { model.detail(item, deadlineShown: true).filter { !$0.text.hasSuffix("steps") || $0.attention } }
}

struct RowMenu: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var body: some View {
        Button("Open") { model.openInWidget(.details(item.id)) }
        Menu("Colour") {
            ForEach(Tint.allCases, id: \.self) { t in
                Toggle(isOn: Binding(get: { item.color == t }, set: { _ in model.paint(item.id, t) })) { Label { Text(t.name) } icon: { Image(nsImage: RowMenu.dot(t)) } }
            }
            Divider()
            Toggle("None", isOn: Binding(get: { item.color == nil }, set: { _ in model.paint(item.id, nil) }))
        }
        if item.done == nil {
            Menu("When") {
                ForEach([("Today", 0), ("Tomorrow", 1), ("Next week", 7)], id: \.1) { n, d in Button(n) { model.setDue(item.id, model.now.day + d) } }
                Button("Pick a date") { model.openInWidget(.details(item.id)) }
                if Deadlines.due(item) != nil { Divider(); Button("No date") { model.setDue(item.id, nil) } }
            }
            Button("Move to the top") { model.moveToTop(item.id) }
        }
        Divider()
        Button("Delete", role: .destructive) { if item.rule != nil { model.openInWidget(.details(item.id)) }; model.delete(item.id) }
    }
    /// Menus draw symbols in one colour, so the dots are pictures.
    private static func dot(_ t: Tint) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in Ink.tint(t).setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true }
    }
}
extension AppModel {
    func moveToTop(_ id: String) {
        let shown = rows.filter { Deadlines.shows(filter, $0, now) }.map(\.id)
        move(id, to: 0, visible: shown.contains(id) ? shown : rows.map(\.id))
    }
}

// MARK: Adding

struct Composer: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var typing: Bool
    @State private var picking = false

    var body: some View {
        let c = model.compose, p = c.text.isEmpty ? nil : c.parsed(at: model.clock())
        let draft = c.draft(at: model.clock()), day = draft.map { ($0.deadline ?? $0.start)?.day } ?? c.chosen?.day ?? c.suggested
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Add a task", text: $model.compose.text, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain).type(14).hint("Add a task", c.text.isEmpty, 14).foregroundStyle(Color.ink).focused($typing)
                    .onSubmit { model.addCompose(); picking = false; typing = true }
                    .accessibilityHint("Type a task with a date, time, priority or #list, then press Return")
                if c.text.isEmpty { MicButton(size: 26) { model.take(.widget); model.beginVoice() } } else {
                    Button { model.addCompose(); picking = false; typing = true } label: {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.onAccentInk).frame(width: 26, height: 26).background(Color.accentInk, in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Add task").help("Add task")
                }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(minHeight: 38).background(Color.fieldFill, in: .soft(11))
            .overlay(RoundedRectangle.soft(11).strokeBorder(typing ? Color.accentInk.opacity(0.55) : Color.hair, lineWidth: typing ? 1 : 0.5))
            if let p, !p.spans.isEmpty { Chips(parsed: p, capture: $model.compose) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { days(day); Spacer(minLength: 8); swatches }
                VStack(alignment: .leading, spacing: 4) { days(day); swatches }
            }
            if picking {
                StampEditor(value: c.chosen ?? draft.flatMap { $0.deadline ?? $0.start }, clear: "No date") { model.compose.chosen = $0; model.compose.suggested = nil; if $0 == nil { picking = false } }
            }
        }
        .onAppear { typing = true }
        .onChange(of: model.focusAdd) { typing = true }
    }

    private var swatches: some View { Swatches(tint: $model.compose.color, size: 14).padding(.leading, -5) }
    private func days(_ day: Day?) -> some View {
        let today = model.now.day, c = model.compose, quick = [("Today", today), ("Tomorrow", today + 1), ("Next week", today + 7)]
        let other = day.flatMap { d in quick.contains { $0.1 == d } ? nil : d }
        return HStack(spacing: 2) {
            ForEach(quick, id: \.0) { n, d in
                Chip(label: n, on: day == d) {
                    let off = day == d && (model.compose.chosen?.day == d || model.compose.suggested == d)
                    model.compose.chosen = off ? nil : Stamp(day: d, minute: model.compose.chosen?.minute)
                    if off { model.compose.suggested = nil }
                }
            }
            Button { picking.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").type(12, .medium)
                    if let other, c.chosen != nil || c.text.isEmpty { Text(Words.day(other, today: today)).type(12, .medium, digits: true) }
                }
                .foregroundStyle(other != nil || picking ? Color.accentInk : Color.inkMuted).padding(.horizontal, 8).frame(minHeight: 26)
                .background(other != nil || picking ? Color.chipFill : .clear, in: .soft(8)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Pick a date").help("Pick a date and time")
        }
        .fixedSize()
    }
}
