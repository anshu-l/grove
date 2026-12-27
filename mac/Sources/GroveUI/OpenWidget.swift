import AppKit
import GroveCore
import SwiftUI

/// The open widget: three parts with a bar at the bottom, or one page such as Details over all of it.
struct OpenWidget: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let page = model.stage == .widget ? model.path.last : nil
        Group {
            if let page {
                VStack(alignment: .leading, spacing: 0) { Page(route: page) }.id(page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(alignment: .top) { WindowDrag().frame(height: 48) }
                    .overlay(alignment: .bottom) { Toast().padding(.horizontal, 14).padding(.bottom, 16) }
            } else {
                VStack(spacing: 0) {
                    header
                    VStack(spacing: 0) {
                        switch model.tab {
                        case .tasks: TasksTab()
                        case .calendar: CalendarTab()
                        case .mine: MineTab()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .bottom) { Toast().padding(.horizontal, 14).padding(.bottom, 8) }
                    if model.adding { Composer().padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10) }
                    bar
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(model.tab == .tasks ? "Deadlines" : model.tab.rawValue).type(22, .semibold).tracking(-0.3).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).overlay { WindowDrag().accessibilityHidden(true) }.accessibilityAddTraits(.isHeader)
            if let w = model.sync.word { Text(w).type(11).foregroundStyle(Color.inkMuted).padding(.trailing, 4) }
            if model.tab == .mine { gear }
            IconButton(icon: "arrow.down.right.and.arrow.up.left", label: "Make small", size: 12) { model.collapseWidget() }
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.top, 14).padding(.bottom, 6)
        .background { WindowDrag() }
    }

    private var gear: some View {
        Menu {
            Button("Settings") { open(.settings) }
            Button("Lists") { open(.lists) }
            Button("Search") { open(.search) }
            Button(model.sync.paired ? "Pair another phone" : "Pair a phone") { open(.pair) }
            Divider()
            Button("Quit Grove") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape").type(14, .medium).foregroundStyle(Color.ink).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Settings, phone and more").help("Settings, phone and more")
    }
    private func open(_ r: Route) { model.take(.widget); model.go(r) }

    private var bar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { t in BarButton(tab: t, on: model.tab == t) { model.tab = t } }
            Button { model.adding.toggle(); if model.adding { model.take(.widget); model.focusAdd += 1 } } label: {
                Image(systemName: "plus").font(.system(size: 15, weight: .medium)).rotationEffect(.degrees(model.adding ? 45 : 0)).foregroundStyle(Color.onAccentInk)
                    .frame(width: 34, height: 34).background(Color.accentInk, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).padding(.leading, 6).accessibilityLabel(model.adding ? "Close the add field" : "Add a task").help(model.adding ? "Close" : "Add a task")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .overlay(alignment: .top) { Hairline() }
    }

    private struct BarButton: View {
        var tab: Tab, on: Bool, action: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: [.tasks: "checklist", .calendar: "calendar", .mine: "person"][tab]!).type(13, .medium)
                    Text(tab.rawValue).type(13, .medium)
                }
                .foregroundStyle(on ? Color.accentInk : Color.inkMuted).frame(maxWidth: .infinity, minHeight: 34)
                .background(on ? Color.chipFill : over ? Color.quietFill : .clear, in: .soft(10)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 && !Hover.off }.accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

// MARK: Tasks

private struct TasksTab: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        FilterChips(rows: model.rows, history: true).padding(.horizontal, 12).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
        FittedScroll {
            VStack(alignment: .leading, spacing: 0) {
                if !model.welcomed { Welcome() }
                if model.completed { Completed() } else {
                    let shown = model.rows.filter { Deadlines.shows(model.filter, $0, model.now) }
                    DeadlineRows(rows: shown, height: 38, full: true)
                    if shown.isEmpty, model.welcomed { EmptyNote(title: model.empty, detail: "Press + to add a task, or say it.") }
                }
            }
            .padding(.leading, 22).padding(.trailing, 20).padding(.top, 2).padding(.bottom, 14)
            .modifier(FollowPick())
        }
    }
}
private struct FollowPick: ViewModifier {
    @EnvironmentObject var model: AppModel
    func body(content: Content) -> some View { ScrollViewReader { p in content.onChange(of: model.pick) { _, s in if let s { p.scrollTo(s) } } } }
}

/// Finished tasks by day, newest first. Clicking the circle brings one back.
private struct Completed: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let list = model.history.prefix(300), today = model.now.day
        let days = list.reduce(into: [(Day, [Deadlines.Done])]()) { g, d in if g.last?.0 == d.at.day { g[g.count - 1].1.append(d) } else { g.append((d.at.day, [d])) } }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(days, id: \.0) { day, done in
                SectionLabel(text: today.n - day.n < 2 ? Words.day(day, today: today) : Words.long(day) + (day.ymd.y == today.ymd.y ? "" : " \(day.ymd.y)")).padding(.top, 12).padding(.bottom, 2)
                ForEach(done) { DoneRow(done: $0) }
            }
        }
        if list.isEmpty { EmptyNote(title: "Nothing completed yet", detail: "Finished tasks are kept here, and in the year under Mine.") }
        else if model.history.count > list.count { Text("Older ones are under Mine, by day.").type(12).foregroundStyle(Color.inkMuted).padding(.top, 12) }
    }
}

/// A finished task with its deadline and whether it was met.
struct DoneRow: View {
    @EnvironmentObject var model: AppModel
    var done: Deadlines.Done
    @State private var over = false
    var body: some View {
        let i = done.item, words = model.words
        let when = i.deadline.map { d in "due " + [d.day == done.at.day ? nil : Words.short(d.day), d.minute.map(words.time) ?? (d.day == done.at.day ? "that day" : nil)].compactMap { $0 }.joined(separator: ", ") }
        HStack(spacing: 10) {
            Tick(done: true, title: i.title, size: 17, hit: 34) { model.toggle(i.id) }
            Button { model.openInWidget(.details(i.id)) } label: {
                HStack(spacing: 8) {
                    Text(i.title).type(14).foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        if let when { Text(when) }
                        if let ok = done.onTime { Text(ok ? "on time" : "late").foregroundStyle(ok ? Color.accentInk : Color.attentionInk) } else { Text("done \(words.time(done.at.minute ?? 0))") }
                    }
                    .type(12, digits: true).foregroundStyle(Color.inkMuted).lineLimit(1).fixedSize()
                }
                .frame(minHeight: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Opens details")
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .background(over ? Color.quietFill : .clear, in: .soft(8))
        .overlay(alignment: .leading) { ColourBar(tint: i.color) }
        .padding(.leading, -10).padding(.trailing, -6)
        .onHover { over = $0 && !Hover.off }
    }
}

// MARK: Calendar

private struct CalendarTab: View {
    @EnvironmentObject var model: AppModel
    @State private var month: Day?

    var body: some View {
        let today = model.now.day, p = model.day.ymd, shown = month ?? Day(p.y, p.m, 1)
        let open = Dictionary(grouping: model.rows.filter { Deadlines.due($0) != nil }) { Deadlines.due($0)!.day }
        // A finished task stays on its due day, or on the day it was finished if it had none.
        let done = Dictionary(grouping: model.history) { Deadlines.due($0.item)?.day ?? $0.at.day }
        let first = shown + (1 - shown.weekday), weeks = (shown.weekday - 1 + Day.length(shown.ymd.y, shown.ymd.m) + 6) / 7
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text(Words.month(shown)).type(15, .medium).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                if model.day != today || shown.ymd.m != today.ymd.m || shown.ymd.y != today.ymd.y { Button("Today") { model.day = today; month = nil }.buttonStyle(QuietButton()) }
                IconButton(icon: "chevron.left", label: "Previous month", size: 12) { month = shown.adding(months: -1, day: 1) }
                IconButton(icon: "chevron.right", label: "Next month", size: 12) { month = shown.adding(months: 1, day: 1) }
            }
            .padding(.leading, 20).padding(.trailing, 14)
            VStack(spacing: 2) {
                HStack(spacing: 2) { ForEach(1...7, id: \.self) { d in Text(Words.shortDay(d)).type(11, .medium).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity) } }.accessibilityHidden(true).padding(.vertical, 4)
                ForEach(0..<weeks, id: \.self) { w in
                    HStack(spacing: 2) { ForEach(0..<7, id: \.self) { d in
                        let x = first + (w * 7 + d)
                        DayCell(day: x, inside: x.ymd.m == shown.ymd.m, today: x == today, on: x == model.day, open: open[x] ?? [], done: done[x]?.count ?? 0) {
                            model.day = x
                            month = nil
                        }
                    } }
                }
            }
            .padding(.horizontal, 14)
            HStack {
                Text(Words.day(model.day, today: today) + (abs(model.day.n - today.n) < 2 ? ", \(Words.short(model.day))" : "")).type(14, .medium).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add on this day") { model.take(.widget); model.adding = true; model.compose.chosen = nil; model.compose.suggested = model.day; model.focusAdd += 1 }.buttonStyle(QuietButton())
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 10)
            FittedScroll {
                VStack(alignment: .leading, spacing: 0) {
                    let a = open[model.day] ?? [], b = done[model.day] ?? []
                    DeadlineRows(rows: a, height: 34, full: true, draggable: false, timeOnly: true)
                    ForEach(b) { DoneRow(done: $0) }
                    if a.isEmpty, b.isEmpty { Text("Nothing on this day").type(13).foregroundStyle(Color.inkMuted).frame(minHeight: 34) }
                }
                .padding(.leading, 22).padding(.trailing, 20).padding(.bottom, 12)
            }
        }
    }
}

private struct DayCell: View {
    var day: Day, inside: Bool, today: Bool, on: Bool
    var open: [Item], done: Int
    var action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text("\(day.ymd.d)").type(13, on || today ? .semibold : .regular, digits: true).foregroundStyle(on ? Color.onAccentInk : today ? Color.accentInk : Color.ink)
                HStack(spacing: 3) {
                    if open.count > 3 { Text("\(open.count)").type(10, .semibold, digits: true).foregroundStyle(on ? Color.onAccentInk : Color.accentInk) }
                    else {
                        ForEach(open) { i in Circle().fill(on ? Color.onAccentInk : i.color.map(Color.tint) ?? .accentInk).frame(width: 5, height: 5) }
                        if done > 0, open.count < 3 { Circle().strokeBorder(on ? Color.onAccentInk : Color.ring, lineWidth: 1).frame(width: 5, height: 5) }
                    }
                }
                .frame(height: 8)
            }
            .frame(maxWidth: .infinity, minHeight: 39)
            .background(on ? Color.accentInk : over ? Color.quietFill : .clear, in: .soft(9)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(inside || on ? 1 : 0.45).onHover { over = $0 && !Hover.off }
        .accessibilityLabel("\(Words.long(day))\(today ? ", today" : ""), \(open.count) open\(done > 0 ? ", \(done) done" : "")").accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: Mine

private struct MineTab: View {
    @EnvironmentObject var model: AppModel
    @State private var year: Int?
    @State private var over: Day?

    var body: some View {
        let today = model.now.day, shown = year ?? model.heatDay.ymd.y
        let y = Deadlines.heatmap(model.history, year: shown, today: today)
        let this = model.history.filter { $0.at.day.ymd.y == today.ymd.y && $0.at.day.ymd.m == today.ymd.m }.count
        let first = min(model.history.last?.at.day.ymd.y ?? today.ymd.y, today.ymd.y)
        FittedScroll {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    box("Done this month", "\(this)", nil)
                    box("Current streak", days(y.streak), y.best > 0 ? "Best \(days(y.best))" : nil)
                }
                HStack(spacing: 2) {
                    Text(verbatim: "\(shown)").type(15, .medium, digits: true).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Text(total(y)).type(12, digits: true).foregroundStyle(Color.inkMuted).padding(.leading, 8)
                    Spacer()
                    IconButton(icon: "chevron.left", label: "Previous year", size: 12) { year = shown - 1 }.disabled(shown <= first).opacity(shown <= first ? 0.3 : 1)
                    IconButton(icon: "chevron.right", label: "Next year", size: 12) { year = shown + 1 }.disabled(shown >= today.ymd.y).opacity(shown >= today.ymd.y ? 0.3 : 1)
                }
                .padding(.top, 18).padding(.bottom, 4).padding(.trailing, -6)
                Heatmap(year: shown, days: y.days, today: today, day: $model.heatDay, over: $over)
                HStack(spacing: 4) {
                    Text(over.map { "\(Words.day($0, today: today)): \(y.days[$0] ?? 0) done" } ?? "Click a day to see what was done").type(11, digits: true).foregroundStyle(Color.inkMuted)
                    Spacer()
                    Text("Less").type(11).foregroundStyle(Color.inkMuted)
                    ForEach(0..<5, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Heatmap.colour($0)).frame(width: 9, height: 9) }
                    Text("More").type(11).foregroundStyle(Color.inkMuted)
                }
                .padding(.top, 8).accessibilityHidden(true)
                SectionLabel(text: Words.long(model.heatDay) + (model.heatDay.ymd.y == today.ymd.y ? "" : " \(model.heatDay.ymd.y)")).padding(.top, 18).padding(.bottom, 2)
                let list = model.history.filter { $0.at.day == model.heatDay }
                ForEach(list) { DoneRow(done: $0) }
                if list.isEmpty { Text("Nothing completed on this day").type(13).foregroundStyle(Color.inkMuted).frame(minHeight: 34) }
                SectionLabel(text: "By month").padding(.top, 18).padding(.bottom, 8)
                Months(counts: y.months, now: shown == today.ymd.y ? today.ymd.m : nil)
            }
            .padding(.leading, 20).padding(.trailing, 20).padding(.top, 6).padding(.bottom, 18)
        }
        .onChange(of: model.heatDay) { year = nil }
    }

    private func days(_ n: Int) -> String { "\(n) day\(n == 1 ? "" : "s")" }
    private func total(_ y: Deadlines.Year) -> String {
        [y.total == 0 ? "Nothing done yet" : "\(y.total) done", y.onTime > 0 ? "\(y.onTime) on time" : nil, y.late > 0 ? "\(y.late) late" : nil].compactMap { $0 }.joined(separator: ", ")
    }
    private func box(_ name: String, _ value: String, _ small: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).type(12).foregroundStyle(Color.inkMuted)
            HStack(alignment: .firstTextBaseline) {
                Text(value).type(22, .semibold, digits: true).foregroundStyle(Color.ink)
                Spacer(minLength: 4)
                if let small { Text(small).type(12, digits: true).foregroundStyle(Color.inkMuted) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
        .background(model.solid ? Color.quietFill : Color.cardFill, in: .soft(12)).accessibilityElement(children: .combine)
    }
}

/// One year: weekdays down, weeks across, months along the bottom. Drawn in one go, because 366 buttons are slow.
struct Heatmap: View {
    var year: Int
    var days: [Day: Int]
    var today: Day
    @Binding var day: Day
    @Binding var over: Day?
    @Environment(\.textScale) private var scale

    static func colour(_ level: Int) -> Color { level == 0 ? .strongFill : Color.accentInk.opacity([0, 0.30, 0.52, 0.76, 1][level]) }

    private struct Grid {
        var start: Day, end: Day, first: Day, columns: Int, pitch: CGFloat, left: CGFloat
        init(_ year: Int, _ width: CGFloat, _ left: CGFloat) {
            start = Day(year, 1, 1); end = Day(year, 12, 31); first = start + (1 - start.weekday)
            columns = (end.n - first.n) / 7 + 1
            self.left = left
            pitch = (width - left) / CGFloat(columns)
        }
        func rect(_ d: Day) -> CGRect {
            let n = d.n - first.n, gap = max(1, pitch * 0.17)
            return CGRect(x: left + CGFloat(n / 7) * pitch, y: CGFloat(n % 7) * pitch, width: pitch - gap, height: pitch - gap)
        }
        func day(_ p: CGPoint) -> Day? {
            guard p.x >= left, p.y >= 0, p.y < pitch * 7 else { return nil }
            let d = first + (Int((p.x - left) / pitch) * 7 + Int(p.y / pitch))
            return d >= start && d <= end ? d : nil
        }
    }

    var body: some View {
        GeometryReader { g in
            let grid = Grid(year, g.size.width, 28 * scale)
            Canvas { c, _ in
                func text(_ s: String, _ p: CGPoint, _ a: UnitPoint) { c.draw(Text(s).font(.system(size: 10 * scale)).foregroundColor(.inkMuted), at: p, anchor: a) }
                for (n, r) in [("Mon", 0), ("Wed", 2), ("Fri", 4)] { text(n, CGPoint(x: 0, y: (CGFloat(r) + 0.42) * grid.pitch), .leading) }
                for m in 1...12 { text(Words.short(Day(year, m, 1)).split(separator: " ").last.map(String.init) ?? "", CGPoint(x: grid.rect(Day(year, m, 1) + 6).minX, y: grid.pitch * 7 + 4), .topLeading) }
                var d = grid.start
                while d <= grid.end {
                    let r = grid.rect(d), box = Path(roundedRect: r, cornerRadius: r.width * 0.24)
                    c.fill(box, with: .color(d > today ? Heatmap.colour(0).opacity(0.45) : Heatmap.colour(Deadlines.level(days[d] ?? 0))))
                    if d == day { c.stroke(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: r.width * 0.3), with: .color(.ink), lineWidth: 1.5) }
                    d = d + 1
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { p in if let d = grid.day(p), d <= today { day = d } }
            .onContinuousHover { h in
                var d: Day?
                if case .active(let p) = h, !Hover.off { d = grid.day(p).flatMap { $0 <= today ? $0 : nil } }
                if d != over { over = d }
            }
        }
        .modifier(HeatHeight())
        .accessibilityElement().accessibilityLabel("Tasks done in \(year), by day").accessibilityValue("\(Words.long(day)), \(days[day] ?? 0) done")
        .accessibilityAdjustableAction { a in let d = day + (a == .increment ? 1 : -1); if d <= today { day = d } }
    }
}
/// Seven rows of squares as wide as the page allows, plus the month names.
private struct HeatHeight: ViewModifier {
    @Environment(\.textScale) private var scale
    @State private var width: CGFloat = 480
    func body(content: Content) -> some View {
        content.frame(height: (width - 28 * scale) / 53 * 7 + 18 * scale)
            .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w } })
    }
}

private struct Months: View {
    var counts: [Int]
    var now: Int?
    var body: some View {
        let top = max(counts.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<12, id: \.self) { m in
                VStack(spacing: 4) {
                    Text(counts[m] > 0 ? "\(counts[m])" : " ").type(11, digits: true).foregroundStyle(Color.ink)
                    RoundedRectangle(cornerRadius: 3).fill(counts[m] > 0 ? Color.accentInk.opacity(0.76) : Color.strongFill).frame(height: max(3, 40 * CGFloat(counts[m]) / CGFloat(top)))
                    Text(Words.short(Day(2026, m + 1, 1)).split(separator: " ").last.map(String.init) ?? "").type(11, now == m + 1 ? .semibold : .regular).foregroundStyle(now == m + 1 ? Color.accentInk : Color.inkMuted)
                }
                .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(Words.month(Day(2026, m + 1, 1)).split(separator: " ")[0]), \(counts[m]) done")
            }
        }
    }
}
