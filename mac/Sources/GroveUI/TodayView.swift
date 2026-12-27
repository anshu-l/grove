import GroveCore
import SwiftUI

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.textScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today").type(26, .semibold).tracking(-0.4).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(icon: "ellipsis", label: "More", size: 15) { model.go(.more) }
                    .padding(.trailing, -6)
            }
            Text(Words.long(model.now.day)).type(13).foregroundStyle(Color.inkMuted)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)

        FittedScroll {
            VStack(alignment: .leading, spacing: 0) {
                if !model.welcomed { Welcome() }
                overdue
                ForEach(model.agenda.timed) { row in
                    if let g = model.agenda.gaps[row.id] { Gap(minutes: g) }
                    today(row)
                }
                if !model.agenda.anytime.isEmpty {
                    if !model.agenda.timed.isEmpty {
                        SectionLabel(text: "Any time").padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
                    }
                    ForEach(model.agenda.anytime) { today($0) }
                }
                if let e = model.agenda.empty, model.welcomed {
                    e == .allDone
                        ? EmptyNote(title: "All done for today", detail: "Anything new can wait here or go to another day.")
                        : EmptyNote(title: "Nothing planned today", detail: "Type or say what you want to get done.")
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 14)
        }
        CaptureBar()
    }

    @ViewBuilder private var overdue: some View {
        let late = model.agenda.overdue
        if !late.isEmpty {
            HStack(spacing: 6) {
                Button { model.overdueOpen.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock").type(12, .medium)
                        Text(heading(late)).type(13, .medium, digits: true)
                        Image(systemName: "chevron.right").type(9, .bold).rotationEffect(.degrees(model.overdueOpen ? 90 : 0))
                    }
                    .foregroundStyle(Color.attentionInk).frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(heading(late)), \(model.overdueOpen ? "shown" : "hidden")")
                Spacer()
                Button("Move to today") { model.moveOverdue() }.buttonStyle(QuietButton()).padding(.trailing, -8)
            }
            .padding(.horizontal, 8)
            if model.overdueOpen {
                ForEach(late) { i in
                    // Say what was missed: a deadline, or only the plan.
                    let missed = Agenda.passed(i.deadline, model.now)
                    let plan = missed ? [] : [TaskRow.Detail(text: "Planned for \(Words.day(i.start!.day, today: model.now.day))")]
                    line(TaskRow(item: i, time: missed ? "due " + model.words.deadline(i.deadline!, now: model.now) : nil,
                                 timeLate: missed, detail: plan + model.detail(i, deadlineShown: missed)), i.id)
                }
            }
            Spacer().frame(height: 10)
        }
    }

    /// A plan that slipped is not a missed deadline, so it is not called overdue.
    private func heading(_ late: [Item]) -> String {
        let missed = late.filter { Agenda.passed($0.deadline, model.now) }.count, plans = late.count - missed
        return [missed > 0 ? "\(missed) overdue" : nil, plans > 0 ? "\(plans) from earlier" : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private func today(_ row: Agenda.Row) -> some View {
        let isNext = row.id == model.agenda.next
        let running = row.id == model.focus?.id
        let time = row.time.map { (row.isDeadline ? "due " : "") + model.words.time($0) }
        let detail = model.detail(row.item, deadlineShown: row.isDeadline, late: row.overdue)
        return Group {
            if isNext || running {
                VStack(alignment: .leading, spacing: 6) {
                    Text(running ? "Now" : "Next").type(12, .medium).foregroundStyle(running ? Color.accentInk : Color.inkMuted)
                        .accessibilityHidden(true)
                    TaskRow(item: row.item, time: time, timeLate: row.overdue, detail: detail, emphasised: true)
                    HStack {
                        Button(running ? "Open timer" : "Start") { model.start(row.id) }
                            .buttonStyle(QuietButton(soft: true))
                            .accessibilityLabel(running ? "Open the timer for \(row.item.title)" : "Start \(row.item.title)")
                        if running { FocusClock() }
                    }
                    .padding(.leading, 18 * scale + 11)
                }
                .padding(.horizontal, 8).padding(.top, 9).padding(.bottom, 10)
                .rowSurface(selected: model.selection == row.id, base: model.solid ? .quietFill : .cardFill)
                .padding(.vertical, 3)
            } else {
                line(TaskRow(item: row.item, time: time, timeLate: row.overdue, detail: detail), row.id)
            }
        }
        .contextMenu { TaskMenu(item: row.item) }
        .id(row.id)
    }

    private func line(_ row: TaskRow, _ id: String) -> some View {
        row.padding(.horizontal, 8).padding(.vertical, row.detail.isEmpty ? 10 : 7)
            .rowSurface(selected: model.selection == id)
            .contextMenu { TaskMenu(item: row.item) }
            .id(id)
    }
}

struct TaskMenu: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var body: some View {
        Button("Open") { model.go(.details(item.id)) }
        if item.done == nil { Button("Start") { model.start(item.id) } }
        if item.done == nil, item.start?.day != model.now.day { Button("Move to today") { model.moveToToday(item.id) } }
        Button(item.high ? "Normal priority" : "High priority") { model.quickEdit(item.id, ["prio": item.high ? 0 : 1], item.high ? "Normal priority" : "High priority") }
        Divider()
        Button("Delete", role: .destructive) { model.go(.details(item.id)); model.delete(item.id) }
    }
}

struct Gap: View {
    @Environment(\.textScale) private var scale
    var minutes: Int
    var body: some View {
        Text("\(Words.duration(minutes)) free").type(12, digits: true).foregroundStyle(Color.inkMuted)
            .padding(.leading, 18 * scale + 19).padding(.vertical, 5).accessibilityLabel("\(Words.duration(minutes)) free before the next task")
    }
}

struct Welcome: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Type or say what you need to do. The next deadlines stay in view on your desktop.")
                .type(14).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "checkmark.circle").type(15, .medium).frame(width: 20)
                    Text("Grove lives in the menu bar, behind this icon.").type(13)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "keyboard").type(13, .medium).frame(width: 20)
                    Text("\(model.settings.hotKey.label) brings up the widget from any app.").type(13)
                }
                if model.stage == .widget {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "arrow.up.arrow.down").type(12, .medium).frame(width: 20)
                        Text("Drag tasks into your own order. Point at one for its colour and date.").type(13)
                    }
                }
            }
            .foregroundStyle(Color.inkMuted).accessibilityElement(children: .combine)
            HStack(spacing: 4) {
                Button("Start using Grove") { model.welcomed = true; model.typeInstead() }.buttonStyle(QuietButton(soft: true))
                Button("Pair a phone") { model.welcomed = true; model.go(.pair) }.buttonStyle(QuietButton())
            }
        }
        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 24)
    }
}

/// A scroll view that reports how much taller or shorter it would like to be, and fades only where there is more to see.
struct FittedScroll<Content: View>: View {
    /// Also shows a small arrow while there is more below, for long pages that could look finished.
    var cue = false
    @ViewBuilder var content: Content
    @State private var more = false
    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { outer in
                ScrollView(.vertical) {
                    content.background(SlimScroller()).frame(maxWidth: .infinity, alignment: .leading)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: Room.self, value: Room.Need(content: g.size.height, view: outer.size.height))
                                .preference(key: Below.self, value: g.frame(in: .named("scroll")).maxY - outer.size.height)
                        })
                }
                .coordinateSpace(name: "scroll")
                .scrollBounceBehavior(.basedOnSize)
                .onPreferenceChange(Below.self) { d in MainActor.assumeIsolated { if more != (d > 6) { more = d > 6 } } }
                .mask(SoftEnd(on: more))
                .overlay(alignment: .bottom) {
                    if cue, more { Image(systemName: "chevron.compact.down").type(18, .medium).foregroundStyle(Color.inkMuted).padding(.bottom, 3).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .modifier(FollowSelection(proxy: proxy))
            }
        }
    }
}
/// How far the content reaches below the visible part. Views that say nothing must not reset it, so the largest wins.
private struct Below: PreferenceKey {
    static let defaultValue: CGFloat = -.infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
/// Rows fade out over the last few points instead of being cut by what is below.
private struct SoftEnd: View {
    var on: Bool
    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, on ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 22)
        }
    }
}
/// Keeps the thin overlay scroller even if the system is set to always show the wide one, whose white track breaks the glass.
private struct SlimScroller: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() { slim() }
        override func layout() { super.layout(); slim() }
        func slim() {
            guard let s = enclosingScrollView, s.scrollerStyle != .overlay else { return }
            s.scrollerStyle = .overlay
        }
    }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ v: Finder, context: Context) { v.slim() }
}
struct Room: PreferenceKey {
    struct Need: Equatable { var content: CGFloat = 0, view: CGFloat = 0 }
    static let defaultValue = Need()
    static func reduce(value: inout Need, nextValue: () -> Need) {
        let n = nextValue()
        value = Need(content: max(value.content, n.content), view: max(value.view, n.view))
    }
}
private struct FollowSelection: ViewModifier {
    @EnvironmentObject var model: AppModel
    var proxy: ScrollViewProxy
    func body(content: Content) -> some View {
        content.onChange(of: model.selection) { _, s in if let s { proxy.scrollTo(s) } }
    }
}
