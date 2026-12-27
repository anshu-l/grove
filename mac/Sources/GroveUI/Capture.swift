import GroveCore
import SwiftUI

/// The one-line capture field: what was typed, plus what the person corrected with the chips.
struct Capture: Equatable {
    var text = "" { didSet { if text.isEmpty { dropped = []; fixes = [:]; swapped = nil } } }
    /// Phrases a person said are not details. Their words go back into the title.
    var dropped: Set<String> = []
    /// Corrections, each tied to the words it corrects, so typing something new wins again.
    var fixes: [Span.Kind: Fix] = [:]
    var swapped: String?
    /// The widget's add field: a day picked with the buttons, and the day that is being looked at, which only fills a gap.
    var chosen: Stamp?
    var suggested: Day?
    var color: Tint?

    struct Fix: Equatable { var words: String; var value: Value }
    enum Value: Equatable { case when(Stamp), minutes(Int), list(String), rule(Repeat) }

    func parsed(at now: Date) -> Parsed {
        var ignore: [Range<Int>] = []
        var p = Understand.parse(text, at: now)
        while let s = p.spans.first(where: { dropped.contains($0.text) }) {
            ignore.append(s.start..<s.end)
            p = Understand.parse(text, at: now, ignore: ignore)
            if ignore.count > 20 { break }
        }
        for (kind, fix) in fixes where words(p, kind) == fix.words {
            switch fix.value {
            case .when(let s): if kind == .deadline { p.draft.deadline = s } else { p.draft.start = s }
            case .minutes(let m): p.draft.duration = m
            case .list(let l): p.draft.list = l
            case .rule(let r): p.draft.rule = r
            }
        }
        if let w = swapped, w == words(p, .start) + words(p, .deadline) { (p.draft.start, p.draft.deadline) = (p.draft.deadline, p.draft.start) }
        return p
    }

    func words(_ p: Parsed, _ k: Span.Kind) -> String { p.spans.filter { $0.kind == k }.map(\.text).joined(separator: " ") }

    func draft(at now: Date) -> Draft? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let p = parsed(at: now)
        var d = p.draft
        d.color = color
        if let c = chosen { d.due(c) } else if let s = suggested, d.rule == nil, !p.spans.contains(where: { ($0.kind == .start || $0.kind == .deadline) && Understand.namesDay($0.text, at: now) }) { d.due(Stamp(day: s)) }
        return d
    }

    mutating func fix(_ p: Parsed, _ k: Span.Kind, _ v: Value) { fixes[k] = Fix(words: words(p, k), value: v) }
}

private extension Draft {
    /// Moves the task to this day, keeping a time that was typed. A start before the deadline moves as far. Without any date it becomes the deadline.
    mutating func due(_ s: Stamp) {
        if let x = start, let y = deadline { start = Stamp(day: x.day + (s.day.n - y.day.n), minute: x.minute) }
        if deadline != nil { deadline = Stamp(day: s.day, minute: s.minute ?? deadline!.minute) }
        else if start != nil { start = Stamp(day: s.day, minute: s.minute ?? start!.minute) }
        else { deadline = s }
    }
}

struct CaptureBar: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var typing: Bool

    var body: some View {
        let p = model.capture.text.isEmpty ? nil : model.capture.parsed(at: model.clock())
        VStack(alignment: .leading, spacing: 10) {
            if let p, !p.spans.isEmpty { Chips(parsed: p, capture: $model.capture) }
            HStack(spacing: 8) {
                TextField("Add a task", text: $model.capture.text, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain).type(14).hint("Add a task", model.capture.text.isEmpty, 14).foregroundStyle(Color.ink)
                    .focused($typing)
                    .onSubmit { model.addCapture(); typing = true }
                    .accessibilityHint("Type a task with a date, time, priority or #list, then press Return")
                if model.capture.text.isEmpty {
                    MicButton { model.beginVoice() }
                } else {
                    Button { model.addCapture() } label: {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.onAccentInk)
                            .frame(width: 28, height: 28).background(Color.accentInk, in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Add task").help("Add task")
                }
            }
            .padding(.leading, 14).padding(.trailing, 7).frame(minHeight: 42)
            .background(Color.fieldFill, in: .soft(12))
            .overlay(RoundedRectangle.soft(12).strokeBorder(typing ? Color.accentInk.opacity(0.55) : Color.hair, lineWidth: typing ? 1 : 0.5))
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12)
        .onAppear { typing = model.welcomed }
        .onChange(of: model.focusCapture) { typing = true }
    }
}

struct Chips: View {
    @EnvironmentObject var model: AppModel
    var parsed: Parsed
    @Binding var capture: Capture

    var body: some View {
        Flow(spacing: 6) {
            // A day picked with the buttons replaces the one in the words.
            ForEach(Array(parsed.spans.filter { capture.chosen == nil || ($0.kind != .start && $0.kind != .deadline) }.enumerated()), id: \.offset) { _, s in
                Menu { choices(s) } label: {
                    HStack(spacing: 5) {
                        Text(label(s)).type(12, .medium, digits: true)
                        Image(systemName: "chevron.down").type(8, .bold).opacity(0.7)
                    }
                    .foregroundStyle(Color.accentInk).lineLimit(1)
                    .padding(.horizontal, 9).frame(minHeight: 26).background(Color.chipFill, in: .soft(8)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("\(name(s)): \(label(s))\(s.guess ? ", suggested" : "")")
                .accessibilityHint("Change or remove")
            }
        }
    }

    private var swappedKinds: Bool { capture.swapped != nil && capture.swapped == capture.words(parsed, .start) + capture.words(parsed, .deadline) }
    private func isDeadline(_ s: Span) -> Bool { (s.kind == .deadline) != swappedKinds }
    private func stamp(_ s: Span) -> Stamp? { isDeadline(s) ? parsed.draft.deadline : parsed.draft.start }
    /// Does this phrase on its own name a time, a day, or both?
    private func parts(_ s: Span) -> (day: Bool, time: Bool) {
        let d = Understand.parse(s.text, at: model.clock()).draft
        guard let x = d.start ?? d.deadline else { return (true, true) }
        let named = Understand.namesDay(s.text, at: model.clock())
        return (named || x.minute == nil, x.minute != nil)
    }

    private func name(_ s: Span) -> String {
        switch s.kind {
        case .start, .deadline: return isDeadline(s) ? "Deadline" : "Planned"
        case .duration: return "Duration"
        case .prio: return "Priority"
        case .list: return "List"
        case .rule: return "Repeat"
        }
    }

    private func label(_ s: Span) -> String {
        let today = model.now.day
        switch s.kind {
        case .start, .deadline:
            guard let x = stamp(s) else { return s.text }
            let has = parts(s)
            let siblings = parsed.spans.filter { $0.kind == s.kind }
            let dayElsewhere = siblings.contains { $0 != s && parts($0).day }
            let day = has.day || (!dayElsewhere && x.day != today) ? Words.day(x.day, today: today) : nil
            let time = has.time ? x.minute.map(model.words.time) : nil
            let text = [day, time].compactMap { $0 }.joined(separator: ", ")
            let first = siblings.first == s
            return (isDeadline(s) && first ? "Due " + model.inside(text) : text) + (s.guess ? "?" : "")
        case .duration: return parsed.draft.duration.map(Words.duration) ?? s.text
        case .prio: return "High"
        case .list:
            let name = parsed.draft.list ?? s.text
            return model.lists.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.name ?? name
        case .rule: return parsed.draft.rule.map(Words.rule) ?? s.text
        }
    }

    @ViewBuilder private func choices(_ s: Span) -> some View {
        let today = model.now.day
        switch s.kind {
        case .start, .deadline:
            if let x = stamp(s) {
                let has = parts(s)
                if has.day {
                    ForEach([today, today + 1, today + (8 - today.weekday)], id: \.self) { d in
                        Button(Words.day(d, today: today)) { put(s, Stamp(day: d, minute: x.minute)) }
                    }
                }
                if has.time, let m = x.minute {
                    Button("Change to \(model.words.time((m + 720) % 1440))") { put(s, Stamp(day: x.day, minute: (m + 720) % 1440)) }
                    if m >= 30 { Button("30 min earlier") { put(s, Stamp(day: x.day, minute: m - 30)) } }
                    if m < 1410 { Button("30 min later") { put(s, Stamp(day: x.day, minute: m + 30)) } }
                }
                if parsed.draft.start == nil || parsed.draft.deadline == nil {
                    Button(isDeadline(s) ? "Plan for then instead" : "Make it the deadline") {
                        capture.swapped = swappedKinds ? nil : capture.words(parsed, .start) + capture.words(parsed, .deadline)
                    }
                }
            }
        case .duration:
            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { m in Button(Words.duration(m)) { capture.fix(parsed, .duration, .minutes(m)) } }
        case .prio: EmptyView()
        case .list:
            ForEach(model.lists) { l in Button(l.name) { capture.fix(parsed, .list, .list(l.name)) } }
        case .rule:
            ForEach([Repeat(.day), Repeat(.weekday), Repeat(.week, days: [(parsed.draft.start ?? parsed.draft.deadline)?.day.weekday ?? today.weekday])], id: \.self) { r in
                Button(Words.rule(r)) { capture.fix(parsed, .rule, .rule(r)) }
            }
        }
        Divider()
        Button("Remove, keep \u{201C}\(s.text)\u{201D} in the title") { capture.dropped.insert(s.text) }
    }

    private func put(_ s: Span, _ v: Stamp) { capture.fix(parsed, s.kind, .when(v)) }
}

/// Left-aligned wrapping rows.
struct Flow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(subviews, bounds.width).points) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func place(_ s: Subviews, _ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, points: [CGPoint] = [], w: CGFloat = 0
        for v in s {
            let z = v.sizeThatFits(.unspecified)
            if x > 0, x + z.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += z.width + spacing
            line = max(line, z.height)
            w = max(w, x - spacing)
        }
        return (points, CGSize(width: w, height: y + line))
    }
}
