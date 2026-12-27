import GroveCore
import SwiftUI
import UniformTypeIdentifiers

extension Route {
    @MainActor func title(_ m: AppModel) -> String {
        switch self {
        case .today: return "Today"
        case .more: return "More"
        case .search: return "Search"
        case .upcoming: return "Upcoming"
        case .all: return "All tasks"
        case .done: return "Done"
        case .reorder: return "Reorder today"
        case .lists: return "Lists"
        case .settings: return "Settings"
        case .voice: return "Speak"
        case .pair: return "Pair a phone"
        case .list(let id): return m.listName(id) ?? "List"
        case .details: return "Details"
        case .focus: return "Timer"
        }
    }
}

struct MoreView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        PageHeader(title: "More")
        VStack(spacing: 0) {
            ForEach([(Route.search, "magnifyingglass"), (.upcoming, "calendar"), (.all, "list.bullet"), (.done, "checkmark.circle")], id: \.0) { link($0.0, $0.1) }
            Spacer().frame(height: 14)
            ForEach([(Route.reorder, "arrow.up.arrow.down"), (.lists, "folder"), (.settings, "gearshape")], id: \.0) { link($0.0, $0.1) }
        }
        .padding(.horizontal, 12).padding(.top, 14)
        Spacer(minLength: 0)
        SyncLine().padding(.horizontal, 20).padding(.bottom, 16)
    }

    private func link(_ r: Route, _ icon: String) -> some View {
        Button { model.go(r) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).type(13, .medium).foregroundStyle(Color.inkMuted).frame(width: 20)
                Text(r.title(model)).type(14).foregroundStyle(Color.ink)
                Spacer()
                Image(systemName: "chevron.right").type(9, .bold).foregroundStyle(Color.ring)
            }
            .padding(.horizontal, 8).frame(minHeight: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain).rowSurface()
    }
}

struct SyncLine: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let s = model.sync
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: s.keyLost && !s.paired ? "exclamationmark.circle" : !s.paired ? "laptopcomputer" : s.problem != nil ? "exclamationmark.circle" : s.waiting > 0 ? "clock" : "checkmark").type(12, .medium)
            Text(s.text).type(12, digits: true).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if !s.paired { Button(s.keyLost ? "Pair again" : "Pair a phone") { model.go(.pair) }.buttonStyle(QuietButton(size: 12)).padding(.trailing, -8) }
            else if s.problem != nil { Button("Retry") { model.server.refresh() }.buttonStyle(QuietButton(size: 12)).padding(.trailing, -8) }
        }
        .foregroundStyle(s.problem != nil ? Color.attentionInk : Color.inkMuted).frame(minHeight: 28)
    }
}

/// Rows grouped under day headings.
struct DayGroups: View {
    @EnvironmentObject var model: AppModel
    var items: [Item]
    var heading: (Item) -> String
    var time: (Item) -> String?

    var body: some View {
        let groups = items.reduce(into: [(String, [Item])]()) { g, i in
            let h = heading(i)
            if g.last?.0 == h { g[g.count - 1].1.append(i) } else { g.append((h, [i])) }
        }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(groups, id: \.1.first!.id) { h, list in
                if !h.isEmpty { SectionLabel(text: h).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 2) }
                ForEach(list) { ItemLine(item: $0, time: time($0)) }
            }
        }
    }
}

struct ItemLine: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    var time: String?
    var body: some View {
        let late = item.open && Agenda.passed(item.deadline, model.now)
        let d = item.done == nil ? model.detail(item, deadlineShown: item.start == nil, late: late) : []
        TaskRow(item: item, time: time, timeLate: late && item.start == nil, detail: d)
            .padding(.horizontal, 8).padding(.vertical, d.isEmpty ? 10 : 7).rowSurface().contextMenu { TaskMenu(item: item) }
    }
}

extension AppModel {
    func when(_ i: Item) -> String? {
        i.start.map { words.full($0, now: now) } ?? i.deadline.map { "due " + inside(words.full($0, now: now)) }
    }
    /// "Tomorrow" becomes "tomorrow" in the middle of a phrase. Names of days and months keep their capital.
    func inside(_ s: String) -> String {
        ["Today", "Tomorrow", "Yesterday"].contains { s.hasPrefix($0) } ? s.prefix(1).lowercased() + s.dropFirst() : s
    }
    var openSorted: [Item] {
        items.filter(\.open).sorted { a, b in
            let x = min(a.start?.sortKey ?? .max, a.deadline?.sortKey ?? .max), y = min(b.start?.sortKey ?? .max, b.deadline?.sortKey ?? .max)
            return (x, a.created, a.id) < (y, b.created, b.id)
        }
    }
}

struct UpcomingView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let today = model.now.day
        // A task sits under its plan if that is ahead, otherwise under its deadline.
        let dated = model.openSorted.compactMap { i -> (Item, Stamp, Bool)? in
            if let s = i.start, s.day > today { return (i, s, false) }
            if let d = i.deadline, d.day > today, i.start.map({ $0.day < today }) ?? true { return (i, d, true) }
            return nil
        }.sorted { ($0.1.sortKey, $0.0.id) < ($1.1.sortKey, $1.0.id) }
        let at = Dictionary(uniqueKeysWithValues: dated.map { ($0.0.id, $0) })
        PageHeader(title: "Upcoming", parent: "More")
        FittedScroll {
            VStack {
                DayGroups(items: dated.map(\.0)) { i in
                    let d = at[i.id]!.1.day
                    return d == today + 1 ? "Tomorrow" : Words.long(d)
                } time: { i in at[i.id]!.1.minute.map { (at[i.id]!.2 ? "due " : "") + model.words.time($0) } ?? (at[i.id]!.2 ? "due" : nil) }
                if dated.isEmpty { EmptyNote(title: "Nothing ahead", detail: "Tasks with a later date show up here.") }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
        }
    }
}

struct AllView: View {
    enum When: String, CaseIterable { case any = "Any date", today = "Today", week = "Next 7 days", overdue = "Overdue", none = "No date" }
    @EnvironmentObject var model: AppModel
    @State private var list: String?
    @State private var when = When.any
    @State private var high = false

    var body: some View {
        let found = model.openSorted.filter(match)
        PageHeader(title: "All tasks", parent: "More")
        HStack(spacing: 6) {
            filter(model.listName(list) ?? "Any list", list != nil) {
                Button("Any list") { list = nil }
                ForEach(model.lists) { l in Button(l.name) { list = l.id } }
            }
            filter(when.rawValue, when != .any) { ForEach(When.allCases, id: \.self) { w in Button(w.rawValue) { when = w } } }
            filter(high ? "High" : "Any priority", high) { Button("Any priority") { high = false }; Button("High") { high = true } }
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)
        FittedScroll {
            VStack {
                DayGroups(items: found) { _ in "" } time: { model.when($0) }
                if found.isEmpty { EmptyNote(title: "No tasks match", detail: "Try another filter, or add a task from Today.") }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
        }
    }

    private func match(_ i: Item) -> Bool {
        if let list, i.list != list { return false }
        if high, !i.high { return false }
        let today = model.now.day
        let days = [i.start?.day, i.deadline?.day].compactMap { $0 }
        switch when {
        case .any: return true
        case .today: return days.contains(today)
        case .week: return days.contains { $0 >= today && $0 < today + 7 }
        case .overdue: return Agenda.passed(i.deadline, model.now) || (i.deadline == nil && days.contains { $0 < today })
        case .none: return days.isEmpty
        }
    }

    private func filter<M: View>(_ label: String, _ on: Bool, @ViewBuilder _ menu: () -> M) -> some View {
        Menu(content: menu) {
            HStack(spacing: 5) { Text(label).type(12, .medium).lineLimit(1); Image(systemName: "chevron.down").type(8, .bold).opacity(0.7) }
                .foregroundStyle(on ? Color.accentInk : Color.ink).padding(.horizontal, 9).frame(minHeight: 28)
                .background(on ? Color.chipFill : Color.quietFill, in: .soft(8)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct SearchView: View {
    @EnvironmentObject var model: AppModel
    @State private var text = ""
    @FocusState private var typing: Bool
    var body: some View {
        let words = text.lowercased().split(separator: " ")
        let found = words.isEmpty ? [] : model.items.filter { i in
            let hay = [i.title, i.notes, model.listName(i.list) ?? ""].joined(separator: " ").folding(options: .diacriticInsensitive, locale: nil).lowercased()
            return words.allSatisfy { hay.contains($0.folding(options: .diacriticInsensitive, locale: nil)) }
        }.sorted { ($0.done == nil ? 0 : 1, $0.title.lowercased(), $0.id) < ($1.done == nil ? 0 : 1, $1.title.lowercased(), $1.id) }
        PageHeader(title: "Search", parent: "More")
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").type(13, .medium).foregroundStyle(Color.inkMuted)
            TextField("Search", text: $text, prompt: Text(verbatim: "")).textFieldStyle(.plain).type(14).hint("Title, notes or list", text.isEmpty, 14)
                .foregroundStyle(Color.ink).focused($typing)
        }
        .padding(.horizontal, 12).frame(minHeight: 38).background(Color.fieldFill, in: .soft(10))
        .overlay(RoundedRectangle.soft(10).strokeBorder(typing ? Color.accentInk.opacity(0.7) : Color.hair, lineWidth: typing ? 1 : 0.5))
        .padding(.horizontal, 20).padding(.vertical, 12)
        .onAppear { typing = true }
        FittedScroll {
            VStack {
                DayGroups(items: Array(found.prefix(200))) { $0.done == nil ? "" : "Done" } time: { $0.done == nil ? model.when($0) : nil }
                if !words.isEmpty, found.isEmpty { EmptyNote(title: "Nothing found", detail: "Done tasks are searched too.") }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
        }
    }
}

struct DoneView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let done = model.items.filter { $0.done != nil }.sorted { ($0.done!, $0.id) > ($1.done!, $1.id) }.prefix(300)
        PageHeader(title: "Done", parent: "More")
        FittedScroll {
            VStack {
                DayGroups(items: Array(done)) { i in
                    let d = Instant.date(i.done).map { Stamp($0).day } ?? model.now.day
                    return model.now.day.n - d.n < 2 ? Words.day(d, today: model.now.day) : Words.long(d)
                } time: { i in Instant.date(i.done).flatMap { Stamp($0).minute }.map(model.words.time) }
                if done.isEmpty { EmptyNote(title: "Nothing done yet", detail: "Finished tasks are kept here. Click the circle to bring one back.") }
            }
            .padding(.horizontal, 12).padding(.bottom, 16)
        }
    }
}

struct ListsView: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    var body: some View {
        PageHeader(title: "Lists", parent: model.path.count > 1 ? model.path[model.path.count - 2].title(model) : nil)
        FittedScroll {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.lists) { l in
                    HStack(spacing: 8) {
                        Button { model.go(.list(l.id)) } label: {
                            HStack {
                                Text(l.name).type(14).foregroundStyle(Color.ink).lineLimit(1)
                                Spacer()
                                Text("\(model.items.filter { $0.open && $0.list == l.id }.count)").type(13, digits: true).foregroundStyle(Color.inkMuted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if l.hidden { Image(systemName: "eye.slash").type(11, .medium).foregroundStyle(Color.inkMuted).accessibilityLabel("Hidden from the widget") }
                        Image(systemName: "chevron.right").type(9, .bold).foregroundStyle(Color.ring)
                    }
                    .padding(.horizontal, 8).frame(minHeight: 38).rowSurface()
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus").type(12, .medium).foregroundStyle(Color.inkMuted)
                    TextField("New list", text: $name, prompt: Text(verbatim: "")).textFieldStyle(.plain).type(14).hint("New list", name.isEmpty, 14).foregroundStyle(Color.ink).onSubmit {
                        let n = name.trimmingCharacters(in: .whitespaces)
                        if !n.isEmpty { _ = model.store.addList(n) }
                        name = ""
                    }
                }
                .padding(.horizontal, 8).frame(minHeight: 38)
            }
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 16)
        }
    }
}

struct ListView: View {
    @EnvironmentObject var model: AppModel
    var id: String
    @State private var name = ""
    @State private var asking = false
    @FocusState private var typing: Bool
    var body: some View {
        if let l = model.lists.first(where: { $0.id == id }) {
            let open = model.openSorted.filter { $0.list == id }
            PageHeader(title: "", parent: "Lists") {
                Button("Delete list") { asking = true }.buttonStyle(QuietButton(tint: .attentionInk)).padding(.trailing, -8)
            }
            TextField("Name", text: $name).textFieldStyle(.plain).type(24, .semibold).tracking(-0.3).foregroundStyle(Color.ink)
                .padding(.horizontal, 20).padding(.top, 8).onAppear { name = l.name }
                .focused($typing)
                .onChange(of: name) { if typing { model.type(id, "name", name) } }
                .onChange(of: l.name) { if !typing { name = l.name } }
                .onChange(of: typing) { if !typing { model.saveTyping(); if name.trimmingCharacters(in: .whitespaces).isEmpty { name = l.name } } }
                .onSubmit { typing = false }
            HStack {
                Text("Show in widget").type(13).foregroundStyle(Color.ink)
                Spacer()
                Toggle("Show in widget", isOn: Binding(get: { !l.hidden }, set: { model.store.write([.init(id, "list", ["hidden": .bool(!$0)])]) }))
                    .labelsHidden().toggleStyle(SoftSwitch())
            }
            .padding(.horizontal, 20).padding(.top, 10)
            if asking {
                HStack {
                    Text("Delete this list? Its tasks stay.").type(13, .medium).foregroundStyle(Color.ink)
                    Spacer()
                    Button("Cancel") { asking = false }.buttonStyle(QuietButton(tint: .inkMuted, size: 12))
                    Button("Delete") { model.back(); model.offer("List deleted", model.store.deleteList(id)) }.buttonStyle(QuietButton(tint: .attentionInk, soft: true, size: 12))
                }
                .padding(12).background(Color.quietFill, in: .soft(12)).padding(.horizontal, 12).padding(.top, 10)
            }
            FittedScroll {
                VStack {
                    DayGroups(items: open) { _ in "" } time: { model.when($0) }
                    if open.isEmpty { EmptyNote(title: "No open tasks", detail: "Type #\(l.name) when you add a task to put it here.") }
                }
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 16)
            }
        } else { PageHeader(title: "List deleted", parent: "Lists"); Spacer() }
    }
}

/// Drag a row, or use the arrow buttons. Both also work from the keyboard and VoiceOver.
struct ReorderView: View {
    @EnvironmentObject var model: AppModel
    @State private var order: [Item] = []
    @State private var dragged: String?

    var body: some View {
        PageHeader(title: "Reorder today", parent: "More") { Button("Done") { model.path = [] }.buttonStyle(QuietButton()).padding(.trailing, -8) }
        Text("Timed tasks stay at their time. Drag the rest into the order you want.").type(12).foregroundStyle(Color.inkMuted)
            .padding(.horizontal, 20).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
        FittedScroll {
            VStack(spacing: 0) {
                ForEach(Array(order.enumerated()), id: \.element.id) { n, i in
                    HStack(spacing: 8) {
                        Text(i.title).type(14).foregroundStyle(Color.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        IconButton(icon: "chevron.up", label: "Move \(i.title) up", size: 11) { move(n, n - 1) }.disabled(n == 0).opacity(n == 0 ? 0.3 : 1)
                        IconButton(icon: "chevron.down", label: "Move \(i.title) down", size: 11) { move(n, n + 1) }.disabled(n == order.count - 1).opacity(n == order.count - 1 ? 0.3 : 1)
                        Image(systemName: "line.3.horizontal").type(13, .medium).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8).frame(minHeight: 40).contentShape(Rectangle())
                    .rowSurface(selected: dragged == i.id)
                    .onDrag { dragged = i.id; return NSItemProvider(object: i.id as NSString) }
                    .onDrop(of: [.text], delegate: Drop(target: i.id, order: $order, dragged: $dragged) { save() })
                }
                if order.isEmpty { EmptyNote(title: "Nothing to reorder", detail: "Tasks for today without a time can be put in any order.") }
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 16)
        }
        .onAppear { order = model.agenda.anytime.map(\.item) }
    }

    private func move(_ a: Int, _ b: Int) {
        guard order.indices.contains(b) else { return }
        order.swapAt(a, b)
        save()
    }
    private func save() { model.offer("Order saved", model.store.reorder(order.map(\.id))) }

    struct Drop: DropDelegate {
        var target: String
        @Binding var order: [Item]
        @Binding var dragged: String?
        var done: () -> Void
        func dropEntered(info: DropInfo) {
            guard let d = dragged, d != target, let a = order.firstIndex(where: { $0.id == d }), let b = order.firstIndex(where: { $0.id == target }) else { return }
            order.move(fromOffsets: [a], toOffset: b > a ? b + 1 : b)
        }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool { dragged = nil; done(); return true }
    }
}
