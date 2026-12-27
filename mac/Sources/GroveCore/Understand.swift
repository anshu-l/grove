import Foundation

/// A phrase that was understood, in UTF-16 offsets of the typed text.
public struct Span: Hashable, Sendable {
    public enum Kind: String, Sendable { case start, deadline, duration, prio, list, rule = "repeat" }
    public var kind: Kind
    public var start: Int, end: Int
    public var text: String
    /// The hour was not said clearly.
    public var guess: Bool
}

public struct Parsed: Equatable, Sendable {
    public var draft: Draft
    public var spans: [Span]
}

public enum Understand {
    struct Carry { var day: Day; var after: Int? }

    public static func parse(_ text: String, at instant: Date, zone: TimeZone = .current, ignore: [Range<Int>] = []) -> Parsed {
        understand(text, instant, zone, ignore, nil).parsed
    }

    /// Several spoken tasks. A date said once carries on to later tasks that only name a time.
    public static func all(_ text: String, at instant: Date, zone: TimeZone = .current) -> [Draft] { allParsed(text, at: instant, zone: zone).map(\.draft) }

    public static func allParsed(_ text: String, at instant: Date, zone: TimeZone = .current) -> [Parsed] {
        var carry: Carry?
        return split(text).map { part in
            let (p, dated) = understand(part, instant, zone, [], carry)
            if let v = p.draft.start ?? p.draft.deadline, dated || v.day == carry?.day {
                carry = Carry(day: v.day, after: v.minute ?? (dated ? nil : carry?.after))
            }
            return p
        }
    }

    /// Does the text itself name a day, not only a time?
    public static func namesDay(_ text: String, at instant: Date, zone: TimeZone = .current) -> Bool { understand(text, instant, zone, [], nil).dated }

    /// Reads a typed time: "6 pm", "18:30", "9".
    public static func time(_ text: String, at instant: Date) -> Int? {
        let d = understand("at " + text, instant, .current, [], nil).parsed.draft
        return d.start?.minute
    }

    // MARK: Joining

    private struct Group {
        var parts: [Found] = []
        var i = 0, j = 0
        var date: Day?, clock: Clocked?, part: String?, ahead: Int?
        var deadline: Bool?
        var closed = false
        mutating func take(_ x: Found) { date = x.date ?? date; clock = x.clock ?? clock; part = x.part ?? part; ahead = x.ahead ?? ahead }
        func clashes(_ date: Day?, _ clock: Clocked?, _ part: String?, _ ahead: Int?) -> Bool {
            (date != nil && self.date != nil) || (clock != nil && self.clock != nil) || (part != nil && self.part != nil) || (ahead != nil && self.ahead != nil)
        }
    }

    private static func gather(_ items: [Found]) -> (start: Group?, deadline: Group?) {
        var groups: [Group] = []
        var open = false
        for x in items {
            guard x.kind == .when else { open = false; continue }
            if open, let g = groups.last, g.j == x.i, !g.closed, !(x.deadline != nil && x.deadline != g.deadline && x.prefixed),
               !g.clashes(x.date, x.clock, x.part, x.ahead), g.ahead == nil, x.ahead == nil {
                groups[groups.count - 1].take(x)
                groups[groups.count - 1].j = x.j
                groups[groups.count - 1].deadline = x.deadline ?? g.deadline
            } else {
                var g = Group(i: x.i, j: x.j, deadline: x.deadline)
                g.take(x)
                groups.append(g)
                open = true
            }
            groups[groups.count - 1].closed = x.suffixed
        }
        func pick(_ deadline: Bool) -> Group? {
            var out = Group()
            for g in groups where (g.deadline == true) == deadline {
                if out.clashes(g.date, g.clock, g.part, g.ahead) || (!out.parts.isEmpty && (out.ahead != nil || g.ahead != nil)) { continue }
                let f = Found(i: g.i, j: g.j, date: g.date, clock: g.clock, part: g.part, ahead: g.ahead)
                out.take(f)
                out.parts.append(f)
            }
            return out.parts.isEmpty ? nil : out
        }
        return (pick(false), pick(true))
    }

    /// "compare today and tomorrow": two dates joined by a word are not a plan.
    private static func plainDates(_ items: [Found], _ tk: [Token]) -> [Found] {
        var drop: Set<Int> = []
        for (k, x) in items.enumerated().dropLast() {
            let y = items[k + 1]
            if x.date != nil, y.date != nil, x.j + 1 == y.i, Lexicon.shared.has("joiners", tk[x.j].w) { drop.formUnion([k, k + 1]) }
        }
        return items.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }

    /// Minutes of the day this clock may mean, in order. Over 1440 is after midnight of that night.
    private static func options(_ c: Clocked, _ part: String?) -> (list: [Int], guess: Bool) {
        if c.exact { return ([c.h * 60 + c.m], false) }
        let h = c.h % 12
        switch part {
        case "morning": return ([h * 60 + c.m], false)
        case "afternoon": return ([(h <= 7 ? h + 12 : h) * 60 + c.m], false)
        case "evening": return ([(h + 12) * 60 + c.m], false)
        case "night": return h == 0 && c.m == 0 ? ([1439], false) : ([(h < 6 ? h + 24 : h + 12) * 60 + c.m], false)
        default: return ([h, h + 12].map { $0 * 60 + c.m }.filter { $0 >= 420 && $0 < 1320 }, true)
        }
    }

    // MARK: The whole sentence

    private static func understand(_ text: String, _ instant: Date, _ zone: TimeZone, _ ignore: [Range<Int>], _ carry: Carry?) -> (parsed: Parsed, dated: Bool) {
        let now = Stamp(instant, in: zone), today = now.day, nowMin = now.minute!
        var tk = Fold.tokenize(text)
        for k in tk.indices where ignore.contains(where: { tk[k].s < $0.upperBound && $0.lowerBound < tk[k].e }) { tk[k].w = nil }
        let items = plainDates(Recogniser(tk, today).find(), tk)
        var (S, D) = gather(items)
        let rep = items.first { $0.kind == .rule }
        if let part = rep?.part { // "every morning"
            if S == nil, D == nil { S = Group() }
            if S != nil, S!.part == nil { S!.part = part }
        }
        var duration = items.first { $0.kind == .duration }?.min

        func stamp(_ d: Day, _ min: Int) -> Stamp { Stamp(day: d + min / 1440, minute: min % 1440) }
        func onRule(_ from: Day) -> Day {
            guard let r = rep?.rule else { return from }
            var d = from
            while true {
                let ok = r.every == .weekday ? d.weekday <= 5 : r.every == .week && !r.days.isEmpty ? r.days.contains(d.weekday)
                    : r.every == .month && r.day != nil ? d.adding(months: 0, day: r.day) == d : true
                if ok { return d }
                d = d + 1
            }
        }

        func settle(_ g: Group, _ base: Carry?, _ repeats: Bool) -> (v: Stamp, guess: Bool)? {
            if let m = g.ahead { return (Stamp(instant.addingTimeInterval(Double(m) * 60), in: zone), false) }
            var opt: (list: [Int], guess: Bool)?, soft = false
            if var c = g.clock {
                if let to = c.to, to.exact, !c.exact { // "3 to 4 pm": the last such hour before the end
                    let h = c.h % 12
                    if let m = [h + 12, h].map({ $0 * 60 + c.m }).first(where: { $0 < to.h * 60 + to.m }) { c.h = m / 60; c.exact = true }
                }
                opt = options(c, g.part)
            } else if let p = g.part { opt = ([Lexicon.shared.num("daypartDefaults", p)!], true); soft = true }
            if repeats {
                var d = onRule(g.date ?? today)
                guard let opt else { return (Stamp(day: d), false) }
                var min = d == today ? opt.list.first { $0 > nowMin } : opt.list.first
                if min == nil, g.date != nil { min = opt.list.last }
                if min == nil { d = onRule(today + 1); min = opt.list.first }
                return min.map { (stamp(d, $0), opt.guess) }
            }
            guard let opt else { return g.date.map { (Stamp(day: $0), false) } }
            if let d = g.date ?? base?.day {
                let after = d == today ? max(nowMin, base?.after ?? -1) : g.date != nil ? -1 : base?.after ?? -1
                guard let min = opt.list.first(where: { $0 > after }) ?? opt.list.last else { return nil }
                if soft, d == today, min <= nowMin { return (Stamp(day: d), false) }
                return (stamp(d, min), opt.guess)
            }
            if let min = opt.list.first(where: { $0 > nowMin }) { return (stamp(today, min), opt.guess) }
            if soft, g.part == "evening" || g.part == "night" { return (Stamp(day: today), false) }
            return opt.list.first.map { (stamp(today + 1, $0), opt.guess) }
        }

        var s: (v: Stamp, guess: Bool)?, d: (v: Stamp, guess: Bool)?
        if let S { s = settle(S, carry, rep != nil) } else if rep != nil, D == nil { s = (Stamp(day: onRule(today)), false) }
        if let D {
            let bare = D.date == nil && D.ahead == nil
            if bare, let x = s { d = settle(D, Carry(day: x.v.day, after: x.v.minute), false) } else { d = settle(D, carry, rep != nil && s == nil) }
            if bare, let x = s, x.v.minute == nil { s = nil } // "tomorrow by 6pm" is one deadline
        }
        if let from = s?.v.minute, let to = S?.clock?.to {
            let end = (to.exact ? [to.h] : [to.h % 12, to.h % 12 + 12]).map { $0 * 60 + to.m }.first { $0 > from }
            if let end { duration = duration ?? end - from }
        }

        let u = Array(text.utf16)
        func slice(_ a: Int, _ b: Int) -> String { String(decoding: u[a..<b], as: UTF16.self) }
        var spans: [Span] = [], gone: Set<Int> = []
        func take(_ kind: Span.Kind, _ x: Found, _ guess: Bool) {
            let a = tk[x.i].s, b = tk[x.j - 1].e
            spans.append(Span(kind: kind, start: a, end: b, text: slice(a, b), guess: guess))
            gone.formUnion(x.i..<x.j)
        }
        for p in S?.parts ?? [] { take(s != nil ? .start : .deadline, p, s?.guess == true && (p.clock != nil || p.part != nil)) }
        for p in D?.parts ?? [] { take(.deadline, p, d?.guess == true && (p.clock != nil || p.part != nil)) }
        for x in items {
            switch x.kind {
            case .when: break
            case .rule: take(.rule, x, x.part != nil && (s ?? d)?.guess == true)
            case .duration: take(.duration, x, false)
            case .prio: take(.prio, x, false)
            case .list: take(.list, x, false)
            }
        }
        spans.sort { $0.start < $1.start }

        let whole = Fold.collapse(text)
        let kept = tk.indices.filter { !gone.contains($0) }
        var rest = ""
        for (n, k) in kept.enumerated() { rest += (n > 0 && tk[kept[n - 1]].b < tk[k].a ? " " : "") + slice(tk[k].a, tk[k].b) }
        let clean = Fold.trimTitle(rest)

        var out = Draft(title: !spans.isEmpty && Fold.wordy(clean) ? clean : whole)
        out.start = s?.v
        out.deadline = d?.v
        out.guess = s?.guess == true || d?.guess == true
        out.duration = duration.flatMap { $0 > 0 ? $0 : nil }
        out.high = items.contains { $0.kind == .prio }
        if let l = items.first(where: { $0.kind == .list }) { out.list = slice(tk[l.i].s + 1, tk[l.i].e) }
        if var r = rep?.rule {
            let anchor = (s ?? d)?.v.day ?? today
            if r.every == .week, r.days.isEmpty { r.days = [anchor.weekday] }
            if r.every == .month { r.day = r.day ?? anchor.ymd.d }
            out.rule = r
        }
        return (Parsed(draft: out, spans: spans), S?.date != nil || D?.date != nil)
    }

    // MARK: Splitting speech into tasks

    private struct Look {
        var words: [String], timed: Bool, english: Bool, hindi: Bool
        init(_ tk: some Collection<Token>) {
            let L = Lexicon.shared, tk = Array(tk)
            let items = Recogniser(tk, Day(2026, 1, 1)).find()
            let used = Set(items.flatMap { Array($0.i..<$0.j) })
            words = tk.indices.filter { !used.contains($0) }.compactMap { tk[$0].w }.filter { !$0.isEmpty }
            while L.has("fillers", words.first) { words.removeFirst() }
            while L.has("hai", words.last) { words.removeLast() }
            timed = !words.isEmpty && items.contains { $0.kind == .when }
            english = words.count >= 2 && L.has("verbs", words.first)
            hindi = words.count >= 2 && L.has("hindiVerbs", words.last)
        }
    }

    private static func twoTasks(_ left: some Collection<Token>, _ right: some Collection<Token>) -> Bool {
        let L = Lexicon.shared, l = Look(left), r = Look(right)
        if r.words.count == 2, r.english, L.has("pronouns", r.words[1]) { return false } // "send it"
        if r.english, L.has("nounVerbs", r.words[0]), l.english, L.has("shoppingVerbs", l.words[0]), !L.has("determiners", r.words[1]) { return false }
        if l.english || l.hindi { return r.english || r.hindi || (l.timed && r.timed) }
        return l.timed && (r.english || r.timed)
    }

    public static func split(_ text: String) -> [String] {
        enum Cut { case start, soft, stop, end }
        let L = Lexicon.shared
        var out: [String] = []
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            let u = Array(line.utf16), all = Fold.tokenize(line)
            let items = Recogniser(all, Day(2026, 1, 1)).find()
            func inside(_ i: Int) -> Bool { items.contains { $0.i < i && i < $0.j } } // never cut "every mon, wed and fri"
            var from = 0, kind = Cut.start
            var pieces: [(r: Range<Int>, kind: Cut)] = []
            func close(_ to: Int, _ next: Int, _ nextKind: Cut) {
                if to > from { pieces.append((from..<to, kind)); kind = nextKind } else if nextKind == .stop { kind = .stop }
                from = next
            }
            for i in all.indices {
                let t = all[i], after = i + 1 < all.count ? all[i + 1].w : nil
                let word = L.has("splitWords", t.w) && !((t.w == "phir" && after == "se") || (t.w == "फिर" && after == "से"))
                if word, !inside(i), i > 0, i < all.count - 1 { close(i, i + 1, .soft); continue }
                if inside(i + 1) || i == all.count - 1 { continue }
                let single = t.w.map { $0.unicodeScalars.count == 1 && $0.unicodeScalars.first!.properties.isAlphabetic } ?? false
                let stop = t.tail.contains { ".\u{0964};?!".contains($0) } && !(t.tail == "." && (L.has("abbreviations", t.w) || single))
                if stop { close(i + 1, i + 1, .stop) } else if t.tail.contains(",") { close(i + 1, i + 1, .soft) }
            }
            close(all.count, all.count, .end)

            var parts: [Range<Int>] = []
            for p in pieces {
                guard let last = parts.last else { parts.append(p.r); continue }
                let cut = p.kind == .stop ? !Look(all[p.r]).words.isEmpty && !Look(all[last]).words.isEmpty : twoTasks(all[last], all[p.r])
                if cut { parts.append(p.r) } else { parts[parts.count - 1] = last.lowerBound..<p.r.upperBound }
            }
            for p in parts { out.append(Fold.trimPart(String(decoding: u[all[p.lowerBound].a..<all[p.upperBound - 1].b], as: UTF16.self))) }
        }
        return out.filter(Fold.wordy)
    }
}

extension Fold {
    static func collapse(_ s: String) -> String {
        s.utf16.split(whereSeparator: isSpace).map { String(decoding: Array($0), as: UTF16.self) }.joined(separator: " ")
    }
    private static func trim(_ s: String, _ ok: (Unicode.Scalar) -> Bool, front: Bool = true, back: Bool = true) -> String {
        var v = Substring(s).unicodeScalars
        if front { while let c = v.first, ok(c) { v.removeFirst() } }
        if back { while let c = v.last, ok(c) { v.removeLast() } }
        return String(String.UnicodeScalarView(v))
    }
    private static func space(_ c: Unicode.Scalar) -> Bool { c.value <= 0xFFFF && isSpace(UInt16(c.value)) }
    static func trimTitle(_ s: String) -> String {
        var t = trim(s) { space($0) || ",;:-\u{2013}\u{2014}".unicodeScalars.contains($0) }
        let v = Array(t.unicodeScalars)
        if let l = v.last, l == "." || l == "\u{0964}", v.count == 1 || v[v.count - 2] != "." { t.unicodeScalars.removeLast() }
        return trim(t, space)
    }
    static func trimPart(_ s: String) -> String {
        let a = trim(s, { space($0) || ",;".unicodeScalars.contains($0) }, back: false)
        return trim(a, { space($0) || ",;.\u{0964}".unicodeScalars.contains($0) }, front: false)
    }
}
