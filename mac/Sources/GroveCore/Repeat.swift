import Foundation

public struct Repeat: Hashable, Sendable {
    public enum Every: String, Sendable, CaseIterable { case day, weekday, week, month }
    public var every: Every
    public var n: Int
    /// Monday is 1. Only for weeks.
    public var days: [Int]
    /// Remembered day of the month, so the 31st comes back after a short month.
    public var day: Int?

    public init(_ every: Every, n: Int = 1, days: [Int] = [], day: Int? = nil) {
        self.every = every; self.n = max(1, n); self.days = days; self.day = day
    }

    public init?(_ j: JSON) {
        guard let e = j["every"].string.flatMap(Every.init) else { return nil }
        self.init(e, n: j["n"].int ?? 1, days: (j["days"].array ?? []).compactMap(\.int).filter { (1...7).contains($0) }.sorted(), day: j["day"].int)
    }

    public var json: JSON {
        var o: [String: JSON] = ["every": .string(every.rawValue), "n": .of(n)]
        if !days.isEmpty { o["days"] = .array(days.map { .of($0) }) }
        if let day { o["day"] = .of(day) }
        return .object(o)
    }

    /// The first date the rule gives after `anchor` that is not before `today`.
    public func next(after anchor: Day, today: Day) -> Day {
        func ok(_ d: Day) -> Bool { d > anchor && d >= today }
        switch every {
        case .day:
            let behind = max(0, today.n - anchor.n)
            return anchor + max(1, (behind + n - 1) / n) * n
        case .weekday:
            var d = max(anchor + 1, today)
            while d.weekday > 5 { d = d + 1 }
            return d
        case .week:
            let wanted = days.isEmpty ? [anchor.weekday] : days
            let monday = anchor + (1 - anchor.weekday)
            var w = max(0, (today.n - monday.n) / (7 * n))
            while true {
                for x in wanted where ok(monday + (w * 7 * n + x - 1)) { return monday + (w * 7 * n + x - 1) }
                w += 1
            }
        case .month:
            func index(_ d: Day) -> Int { d.ymd.y * 12 + d.ymd.m - 1 }
            let want = day ?? anchor.ymd.d
            let first = Day(anchor.ymd.y, anchor.ymd.m, 1)
            var k = max(0, (index(today) - index(anchor)) / n)
            while true {
                let d = first.adding(months: k * n, day: want)
                if ok(d) { return d }
                k += 1
            }
        }
    }
}

/// The task that follows a repeating one. Both devices compute the same ids, values and stamps.
public enum Series {
    static let zero = "0000000000000-0000-00000000"
    static let copied = ["title", "notes", "list", "prio", "duration", "repeat", "reminders", "rank"]

    public static func next(_ task: Record, today: Day) -> Record? {
        let template = task["template"].object
        let stamp = task.f["template"]?.t ?? zero
        func from(_ name: String) -> (v: JSON, t: String)? {
            if let v = template?[name] { return (v, stamp) }
            return task.f[name].map { ($0.v, $0.t) }
        }
        let start = from("start")?.v.string.flatMap(Stamp.init), deadline = from("deadline")?.v.string.flatMap(Stamp.init)
        guard let rule = from("repeat").flatMap({ Repeat($0.v) }), let anchor = (start ?? deadline)?.day else { return nil }
        let date = rule.next(after: anchor, today: today)
        let series = task["series"].string ?? task.id
        var out = Record(id: "\(series):\(date)", type: "task")
        func put(_ name: String, _ v: JSON, _ t: String) { if !v.isNull { out.f[name] = Field(v: v, t: t, b: t) } }
        for name in copied { if let x = from(name) { put(name, x.v, x.t) } }
        // Colour carries on but is never part of "only this one": it always comes from the task itself. `order` does not carry.
        if let x = task.f["color"] { put("color", x.v, x.t) }
        let moved = [from("start")?.t, from("deadline")?.t].compactMap { $0 }.max() ?? zero
        for (name, s) in [("start", start), ("deadline", deadline)] {
            if let s { put(name, .string(Stamp(day: s.day + (date.n - anchor.n), minute: s.minute).description), moved) }
        }
        put("series", .string(series), zero)
        put("created", .string("\(date)T00:00:00Z"), zero)
        return out
    }

    /// Records to store when an occurrence is completed or skipped. `t` is the stamp of that completion.
    /// Copied fields keep the stamp they came from, so a late copy never beats a newer edit.
    public static func create(after task: Record, steps: [Record], today: Day, t: String, get: (String) -> Record?) -> [Record] {
        guard let next = next(task, today: today) else { return [] }
        func finish(_ r: Record) -> Record {
            let old = get(r.id)
            var out = old ?? Record(id: r.id, type: r.type)
            for (name, x) in r.f { out.f[name] = out.f[name].map { Merge.newer($0, x) } ?? x }
            out.f["deleted"] = Field(v: false, t: t, b: old?.f["deleted"]?.t ?? "")
            return out
        }
        var out = [finish(next)]
        for s in steps where s["deleted"].bool != true {
            let key = s.id.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? s.id
            var r = Record(id: "\(next.id)/\(key)", type: "step")
            r.f["task"] = Field(v: .string(next.id), t: zero, b: zero)
            for name in ["title", "rank"] { if let x = s.f[name] { r.f[name] = Field(v: x.v, t: x.t, b: x.t) } }
            out.append(finish(r))
        }
        return out
    }

    /// As it was made from the one before. Its place in the list does not count: dragging another task can change that.
    static func untouched(_ r: Record) -> Bool { r.f.allSatisfy { $0.key == "deleted" || $0.key == "order" || $0.value.b == $0.value.t } }

    /// Two devices that finish the same occurrence on different days create different next dates.
    /// These are the earlier open ones nobody has edited. They are hidden, never deleted: the other device may still undo.
    public static func extras(_ records: some Collection<Record>) -> [String] {
        var open: [String: [Record]] = [:]
        for r in records where r.type == "task" && r.id.contains(":") && r["deleted"].bool != true && r["done"].isNull {
            if let s = r["series"].string { open[s, default: []].append(r) }
        }
        return open.values.flatMap { list in
            list.sorted { $0.id < $1.id }.dropLast().filter { $0.f.allSatisfy { $0.key == "deleted" || $0.value.b == $0.value.t } }.map(\.id)
        }.sorted()
    }
}
