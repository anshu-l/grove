import GroveCore
import SwiftUI

struct DetailsView: View {
    @EnvironmentObject var model: AppModel
    var id: String
    @State private var title = ""
    @State private var notes = ""
    @State private var step = ""
    @State private var open: Section?
    @State private var more = false
    @FocusState private var field: Field?
    enum Field { case title, notes, step }
    enum Section { case when, duration, deadline, list, reminder, rule }

    var body: some View {
        if let i = model.item(id) { page(i) } else { gone }
    }

    private var gone: some View {
        VStack { PageHeader(title: ""); EmptyNote(title: "This task is gone", detail: "It was deleted here or on your other device."); Spacer() }
    }

    private func page(_ i: Item) -> some View {
        VStack(spacing: 0) {
            PageHeader(title: "")
            FittedScroll {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 11) {
                        Tick(done: i.done != nil, title: i.title, size: 20) { model.toggle(id) }
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 7 }
                        TextField("Title", text: $title, axis: .vertical).textFieldStyle(.plain).type(20, .semibold).tracking(-0.2)
                            .foregroundStyle(i.done == nil ? Color.ink : Color.inkMuted).focused($field, equals: .title).lineLimit(1...4)
                            .onSubmit { field = nil }
                    }
                    .padding(.horizontal, 8)
                    conflict("title")
                    TextField("Notes", text: $notes, prompt: Text(verbatim: ""), axis: .vertical).textFieldStyle(.plain).type(13).hint("Notes", notes.isEmpty, 13)
                        .foregroundStyle(Color.ink).focused($field, equals: .notes).lineLimit(1...8).padding(.leading, 39).padding(.trailing, 8).padding(.top, 6).padding(.bottom, 12)
                    conflict("notes")

                    scopeBar
                    row("When", i.start.map { model.words.full($0, now: model.now) } ?? "Any time", .when)
                    if open == .when { StampEditor(value: i.start, clear: "Any time") { model.edit(id, ["start": .of($0?.description)]) } }
                    conflict("start")
                    row("Duration", i.duration.map(Words.duration) ?? "None", .duration)
                    if open == .duration { durations(i) }
                    row("Deadline", i.deadline.map { model.words.full($0, now: model.now) } ?? "None", .deadline, late: Agenda.passed(i.deadline, model.now) && i.done == nil)
                    if open == .deadline { StampEditor(value: i.deadline, clear: "No deadline") { model.edit(id, ["deadline": .of($0?.description)]) } }
                    conflict("deadline")
                    row("List", model.listName(i.list) ?? "None", .list)
                    if open == .list { listPicker(i) }
                    HStack {
                        Text("Colour").type(14).foregroundStyle(Color.ink)
                        Spacer(minLength: 12)
                        Swatches(tint: Binding(get: { i.color }, set: { model.edit(id, ["color": .of($0?.rawValue)]) })).padding(.trailing, -5)
                    }
                    .padding(.horizontal, 8).frame(minHeight: 38)
                    options(i)
                    steps
                    Button("Delete task") { model.delete(id) }.buttonStyle(QuietButton(tint: .attentionInk)).padding(.top, 14)
                }
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 24)
            }
            if i.done == nil {
                HStack(spacing: 8) {
                    Button(model.focus?.id == id ? "Open timer" : "Start") { model.start(id) }.buttonStyle(PrimaryButton())
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 16)
            }
        }
        .onAppear { title = i.title; notes = i.notes; more = i.high || !i.reminders.isEmpty || i.rule != nil }
        // Follow edits from the other device unless this field is being typed in.
        .onChange(of: i.title) { if field != .title { title = i.title } }
        .onChange(of: i.notes) { if field != .notes { notes = i.notes } }
        .onChange(of: field) {
            model.saveTyping()
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = i.title }
            step = ""
        }
        .onChange(of: title) { if field == .title { model.type(id, "title", title) } }
        .onChange(of: notes) { if field == .notes { model.type(id, "notes", notes) } }
        .onChange(of: step) { if field == .step { model.type(id, "step", step) } }
    }

    private func toggle(_ s: Section) { open = open == s ? nil : s }

    private func row(_ name: String, _ value: String, _ s: Section, late: Bool = false) -> some View {
        Button { toggle(s) } label: {
            HStack(spacing: 8) {
                Text(name).type(14).foregroundStyle(Color.ink)
                Spacer(minLength: 12)
                if late { Image(systemName: "clock").type(11, .medium).foregroundStyle(Color.attentionInk).accessibilityLabel("Overdue") }
                Text(value).type(13, digits: true).foregroundStyle(late ? Color.attentionInk : Color.inkMuted).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.right").type(9, .bold).foregroundStyle(Color.ring).rotationEffect(.degrees(open == s ? 90 : 0))
            }
            .padding(.horizontal, 8).frame(minHeight: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain).rowSurface()
        .accessibilityLabel("\(name), \(value)").accessibilityHint(open == s ? "Closes the choices" : "Shows the choices")
    }

    @ViewBuilder private func conflict(_ name: String) -> some View {
        if let c = model.store.conflicts[id]?.first(where: { $0.field == name }) {
            let said = c.v.string.map { s in ["start", "deadline"].contains(name) ? Stamp(s).map { model.words.full($0, now: model.now) } ?? s : s } ?? "nothing"
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Also changed on your other device: \(said)").type(12).foregroundStyle(Color.inkMuted).lineLimit(3)
                Spacer(minLength: 4)
                Button("Use this") {
                    model.edit(id, [name: c.v])
                    if name == "title" { title = c.v.string ?? title }
                    if name == "notes" { notes = c.v.string ?? "" }
                }.buttonStyle(QuietButton(size: 12))
                IconButton(icon: "xmark", label: "Keep the current value", size: 10) { model.store.dismissConflict(id, name) }
            }
            .padding(.leading, 8).padding(.bottom, 6)
        }
    }

    @ViewBuilder private var scopeBar: some View {
        if model.pendingEdit?.id == id {
            Ask(text: "This task repeats. Change", first: "Only this one", second: "This and future",
                one: { model.resolveEdit(.one) }, two: { model.resolveEdit(.future) }) { model.pendingEdit = nil; reset() }
        } else if model.pendingDelete == id {
            Ask(text: "This task repeats. Delete", first: "Only this one", second: "This and future",
                one: { model.delete(id, .one) }, two: { model.delete(id, .future) }) { model.pendingDelete = nil }
        }
    }
    private func reset() { if let i = model.item(id) { title = i.title; notes = i.notes } }

    private func choice(_ label: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(label).type(12, .medium, digits: true).foregroundStyle(on ? Color.onAccentInk : Color.ink)
                .padding(.horizontal, 10).frame(minHeight: 28).background(on ? Color.accentInk : Color.quietFill, in: .soft(8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func durations(_ i: Item) -> some View {
        Flow(spacing: 6) {
            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { m in choice(Words.duration(m), i.duration == m) { model.edit(id, ["duration": .of(m)]) } }
            choice("None", i.duration == nil) { model.edit(id, ["duration": nil]) }
        }
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
    }

    private func listPicker(_ i: Item) -> some View {
        Flow(spacing: 6) {
            ForEach(model.lists) { l in choice(l.name, i.list == l.id) { model.edit(id, ["list": .string(l.id)]) } }
            choice("None", i.list == nil) { model.edit(id, ["list": nil]) }
            Button("New list") { model.go(.lists) }.buttonStyle(QuietButton(size: 12))
        }
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
    }

    @ViewBuilder private func options(_ i: Item) -> some View {
        if !more {
            Button("More options") { more = true }.buttonStyle(QuietButton()).padding(.top, 4)
        } else {
            HStack {
                Text("High priority").type(14).foregroundStyle(Color.ink)
                Spacer()
                Toggle("High priority", isOn: Binding(get: { i.high }, set: { model.edit(id, ["prio": $0 ? 1 : 0]) }))
                    .labelsHidden().toggleStyle(SoftSwitch())
            }
            .padding(.horizontal, 8).frame(minHeight: 38)
            row("Reminder", i.reminders.isEmpty ? "None" : i.reminders.map(Alerts.describe).joined(separator: ", "), .reminder)
            if open == .reminder { ReminderEditor(item: i) }
            row("Repeat", i.rule.map(Words.rule) ?? "Never", .rule)
            if open == .rule { rules(i) }
        }
    }

    private func rules(_ i: Item) -> some View {
        let day = (i.start ?? i.deadline)?.day ?? model.now.day
        let all: [(String, Repeat?)] = [("Never", nil), ("Every day", Repeat(.day)), ("Weekdays", Repeat(.weekday)),
                                        ("Every \(Words.shortDay(day.weekday))", Repeat(.week, days: [day.weekday])),
                                        ("Every 2 weeks", Repeat(.week, n: 2, days: [day.weekday])), ("Monthly on \(day.ymd.d)", Repeat(.month, day: day.ymd.d))]
        return Flow(spacing: 6) {
            ForEach(all, id: \.0) { name, r in
                choice(name, i.rule == r) {
                    var set: [String: JSON] = ["repeat": r?.json ?? .null]
                    // A repeat needs a date to count from.
                    if r != nil, i.start == nil, i.deadline == nil { set["start"] = .string(day.description) }
                    model.edit(id, set)
                }
            }
        }
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Steps").padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 2)
            StepList(task: id)
            HStack(spacing: 11) {
                Image(systemName: "plus").type(12, .medium).foregroundStyle(Color.inkMuted).frame(width: 18)
                TextField("Add a step", text: $step, prompt: Text(verbatim: "")).textFieldStyle(.plain).type(14).hint("Add a step", step.isEmpty, 14)
                    .foregroundStyle(Color.ink).focused($field, equals: .step).onSubmit { addStep(); field = .step }
            }
            .padding(.horizontal, 8).frame(minHeight: 34)
        }
    }
    private func addStep() {
        model.saveTyping()
        step = ""
    }
}

struct StepList: View {
    @EnvironmentObject var model: AppModel
    var task: String
    var body: some View {
        ForEach(model.store.steps(task)) { s in
            StepRow(step: s).padding(.horizontal, 8).frame(minHeight: 34).rowSurface()
        }
    }
}

struct StepRow: View {
    @EnvironmentObject var model: AppModel
    var step: Step
    @State private var over = false
    var body: some View {
        HStack(spacing: 11) {
            Tick(done: step.done, title: step.title) { model.store.write([.init(step.id, "step", ["done": .bool(!step.done)])]) }
            Text(step.title).type(14).foregroundStyle(step.done ? Color.inkMuted : Color.ink).strikethrough(step.done, color: .inkMuted).lineLimit(2)
            Spacer(minLength: 0)
            IconButton(icon: "xmark", label: "Delete step \(step.title)", size: 10) {
                model.offer("Step deleted", model.store.write([.init(step.id, "step", ["deleted": true])]))
            }
            .opacity(over ? 1 : 0)
        }
        .onHover { over = $0 && !Hover.off }
    }
}

/// A short question inside the page, instead of a dialog that covers it.
struct Ask: View {
    var text: String, first: String, second: String
    var one: () -> Void, two: () -> Void, cancel: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).type(13, .medium).foregroundStyle(Color.ink)
            HStack(spacing: 6) {
                Button(first, action: one).buttonStyle(QuietButton(soft: true, size: 12))
                Button(second, action: two).buttonStyle(QuietButton(soft: true, size: 12))
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(QuietButton(tint: .inkMuted, size: 12))
            }
        }
        .padding(12).background(Color.quietFill, in: .soft(12)).padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }
}

struct ReminderEditor: View {
    @EnvironmentObject var model: AppModel
    var item: Item
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.start == nil, item.deadline == nil {
                Text("Set When or Deadline first, so the reminder has something to count from.").type(12).foregroundStyle(Color.inkMuted)
            } else {
                Flow(spacing: 6) {
                    ForEach(options, id: \.self) { r in
                        let on = item.reminders.contains(r)
                        Button { set(r, !on) } label: {
                            Text(Alerts.describe(r)).type(12, .medium, digits: true).foregroundStyle(on ? Color.onAccentInk : Color.ink)
                                .padding(.horizontal, 10).frame(minHeight: 28).background(on ? Color.accentInk : Color.quietFill, in: .soft(8)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            if let note { Text(note).type(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true) }
            else if !model.alertsOn { Text("Your phone rings. This Mac stays quiet unless you turn on Reminders in Settings.").type(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
    }

    private var options: [Reminder] {
        var all = item.start != nil ? [0, 10, 60].map { Reminder(.start, $0) } : []
        if item.deadline != nil { all += [10, 60, 1440].map { Reminder(.deadline, $0) } }
        return all + item.reminders.filter { !all.contains($0) }
    }

    private func set(_ r: Reminder, _ on: Bool) {
        let next = item.reminders.filter { $0 != r } + (on ? [r] : [])
        model.edit(item.id, ["reminders": next.isEmpty ? .null : .array(next.map(\.json))])
        guard on, model.alertsOn else { return }
        // First use: this is the moment to ask, when the reason is clear.
        switch model.alerts.permission {
        case .unset: model.alerts.ask { if !$0 { note = "Notifications are off for Grove. You can allow them in System Settings, Notifications." } }
        case .off: note = "Notifications are off for Grove. You can allow them in System Settings, Notifications."
        default: break
        }
    }
}

/// Month grid plus an optional time. Used for When and Deadline.
struct StampEditor: View {
    @EnvironmentObject var model: AppModel
    var value: Stamp?
    var clear: String
    var change: (Stamp?) -> Void
    @State private var month: Day?
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        let today = model.now.day
        let shown = month ?? { let p = (value?.day ?? today).ymd; return Day(p.y, p.m, 1) }()
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                quick("Today", today)
                quick("Tomorrow", today + 1)
                Spacer(minLength: 0)
                if value != nil { Button(clear) { change(nil); typed = "" }.buttonStyle(QuietButton(size: 12)) }
            }
            HStack {
                Text(Words.month(shown)).type(13, .medium).foregroundStyle(Color.ink)
                Spacer()
                IconButton(icon: "chevron.left", label: "Previous month", size: 11) { month = shown.adding(months: -1, day: 1) }
                IconButton(icon: "chevron.right", label: "Next month", size: 11) { month = shown.adding(months: 1, day: 1) }
            }
            let first = shown + (1 - shown.weekday)
            let weeks = (shown.weekday - 1 + Day.length(shown.ymd.y, shown.ymd.m) + 6) / 7
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(1...7, id: \.self) { d in Text(String(Words.shortDay(d).prefix(1))).type(11, .medium).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity) }
                }
                .accessibilityHidden(true)
                ForEach(0..<weeks, id: \.self) { w in
                    HStack(spacing: 0) { ForEach(0..<7, id: \.self) { d in cell(first + (w * 7 + d), shown, today) } }
                }
            }
            HStack(spacing: 8) {
                Text("Time").type(13).foregroundStyle(Color.ink)
                TextField("Time", text: $typed, prompt: Text(verbatim: "")).textFieldStyle(.plain).type(13, digits: true).hint("Whole day", typed.isEmpty, 13)
                    .foregroundStyle(Color.ink).multilineTextAlignment(.trailing).focused($typing).onSubmit(readTime)
                    .padding(.horizontal, 8).frame(width: 96, height: 28).background(Color.fieldFill, in: .soft(8))
                    .overlay(RoundedRectangle.soft(8).strokeBorder(typing ? Color.accentInk.opacity(0.7) : Color.hair, lineWidth: typing ? 1 : 0.5))
                    .accessibilityHint("For example 6 pm or 18:30")
                Spacer(minLength: 0)
                if value?.minute != nil { Button("Whole day") { value.map { change(Stamp(day: $0.day)) } }.buttonStyle(QuietButton(size: 12)) }
            }
        }
        .padding(12).background(Color.quietFill, in: .soft(12)).padding(.vertical, 4)
        .onAppear { typed = value?.minute.map(model.words.time) ?? "" }
        .onChange(of: value) { typed = value?.minute.map(model.words.time) ?? ""; month = nil }
        .onChange(of: typing) { _, on in if !on { readTime() } }
    }

    private func quick(_ name: String, _ d: Day) -> some View {
        Button(name) { change(Stamp(day: d, minute: value?.minute)) }.buttonStyle(QuietButton(soft: true, size: 12))
    }

    private func cell(_ d: Day, _ shown: Day, _ today: Day) -> some View {
        let on = value?.day == d, inside = d.ymd.m == shown.ymd.m
        return Button { change(Stamp(day: d, minute: value?.minute)) } label: {
            Text("\(d.ymd.d)").type(12, on || d == today ? .semibold : .regular, digits: true)
                .foregroundStyle(on ? Color.onAccentInk : d == today ? Color.accentInk : Color.ink)
                .frame(width: 28, height: 28).background(on ? Color.accentInk : .clear, in: Circle())
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(inside ? 1 : 0.45)
        .accessibilityLabel(Words.long(d)).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func readTime() {
        let t = typed.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { if let v = value, v.minute != nil { change(Stamp(day: v.day)) }; return }
        guard let m = Understand.time(t, at: model.clock()) else { typed = value?.minute.map(model.words.time) ?? ""; return }
        typed = model.words.time(m)
        if value?.minute != m { change(Stamp(day: value?.day ?? model.now.day, minute: m)) }
    }
}
