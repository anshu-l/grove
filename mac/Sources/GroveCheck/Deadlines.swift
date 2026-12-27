import Foundation
import GroveCore

/// The Deadlines list, dragging, history and colours, against core/fixtures/deadlines.json.
@MainActor func deadlineChecks() throws {
    let f = fixture("deadlines"), now = Stamp(f["now"].string!)!
    func ids(_ x: [Item]) -> JSON { .array(x.map { .string($0.id) }) }
    for c in f["lists"].array ?? [] {
        let why = c["why"].text, rows = Deadlines.list((c["tasks"].array ?? []).map(item), now: now)
        equal(ids(rows), c["list"], "list \(why)")
        for r in rows { if let b = c["buckets"][r.id].string { check(Deadlines.bucket(r, now).rawValue == b, "bucket \(r.id), \(why)") } }
        for name in Deadlines.Filter.allCases where !c[name.rawValue].isNull { equal(ids(rows.filter { Deadlines.shows(name, $0, now) }), c[name.rawValue], "\(name) \(why)") }
    }
    for c in f["moves"].array ?? [] {
        let tasks = (c["tasks"].array ?? []).map(item), why = c["why"].text
        let w = Deadlines.move(Deadlines.list(tasks, now: now), visible: (c["visible"].array ?? []).compactMap(\.string), id: c["id"].string!, to: c["to"].int!)
        equal(.object(w.mapValues(JSON.number)), c["write"], "move \(why)")
        equal(ids(Deadlines.list(tasks.map { var i = $0; i.order = w[i.id] ?? i.order; return i }, now: now)), c["after"], "after \(why)")
    }
    for c in f["history"].array ?? [] {
        let zone = TimeZone(identifier: c["tz"].string!)!, done = Deadlines.completed((c["tasks"].array ?? []).map(item), zone: zone), why = c["why"].text
        equal(.array(done.map { [.string($0.id), .string($0.at.day.description), $0.onTime.map(JSON.bool) ?? .null] }), c["completed"], "completed \(why)")
        let y = Deadlines.heatmap(done, year: c["year"].int!, today: Stamp(c["now"].string!)!.day)
        equal(["days": .object(Dictionary(uniqueKeysWithValues: y.days.map { ($0.key.description, .of($0.value)) })), "months": .array(y.months.map { .of($0) }),
               "total": .of(y.total), "onTime": .of(y.onTime), "late": .of(y.late), "streak": .of(y.streak), "best": .of(y.best)], c["expect"], "heatmap \(why)")
    }
    for l in f["levels"].array ?? [] { check(Deadlines.level(l.array![0].int!) == l.array![1].int!, "level \(l.text)") }
    let carry = f["carry"], next = Series.next(Record(carry["task"])!, today: Day(carry["today"].string!)!)
    check(next?["color"] == carry["expectColor"] && next?.f["order"] == nil, "colour carries on, order does not")

    // In the store: colour is asked about by no one, and dragging survives a restart.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-check-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    var s: Store? = try Store(folder: dir)
    var d = Draft(title: "Gym"); d.deadline = now; d.rule = Repeat(.day); d.color = .blue
    let id = s!.add([d, Draft(title: "One"), Draft(title: "Two")]).ids[0]
    s!.change(id, ["color": "red"], .one)
    check(s!.records[id]!["template"].isNull && s!.item(id)?.color == .red, "a colour is not an \u{201C}only this one\u{201D} change")
    let rows = Deadlines.list(s!.items, now: now)
    let undo = s!.place(Deadlines.move(rows, visible: rows.map(\.id), id: rows[2].id, to: 0))
    s = nil; s = try Store(folder: dir)
    check(Deadlines.list(s!.items, now: now).map(\.id) == [rows[2], rows[0], rows[1]].map(\.id), "the dragged order survives a restart")
    s!.write(undo)
    check(Deadlines.list(s!.items, now: now).map(\.id) == rows.map(\.id), "and can be undone")
    _ = s!.complete(id, now: now.date())
    check(s!.items.first { $0.open && $0.rule != nil }?.color == .red, "the next occurrence has the colour")

    // Reading times quickly must not read them differently.
    let slow = ISO8601DateFormatter()
    for (t, z) in [("2026-03-29T00:59:59Z", "Europe/Berlin"), ("2026-03-29T01:00:00Z", "Europe/Berlin"), ("1969-12-31T23:59:59Z", "Asia/Kolkata"), ("2028-02-29T18:45:00Z", "Asia/Kathmandu"), ("2026-11-01T06:30:00Z", "America/New_York")] {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: z)!
        let want = slow.date(from: t)!, p = c.dateComponents([.year, .month, .day, .hour, .minute], from: want), got = Stamp(want, in: c.timeZone)
        check(Instant.date(t) == want && got == Stamp(day: Day(p.year!, p.month!, p.day!), minute: p.hour! * 60 + p.minute!), "time \(t) \(z)")
    }
    check(Instant.date("2026-13-01T00:00:00Z") == nil && Instant.date("2026-01-01T25:00:00Z") == nil && Instant.date("x") == nil, "nonsense times are refused")
    let w = Words(h24: false)
    for (at, want, full) in [("2026-12-27T17:00", "5 pm", "5 pm"), ("2026-12-27", "Today", "Today"), ("2026-12-28T17:00", "Tomorrow", "Tomorrow, 5 pm"), ("2026-12-30T09:00", "Wed", "Wed, 9 am"),
                             ("2027-01-03", "3 Jan", "3 Jan"), ("2027-01-12", "12 Jan", "12 Jan"), ("2026-12-25T09:00", "25 Dec", "25 Dec"), ("2026-12-26", "Yesterday", "Yesterday"), ("2028-02-01", "1 Feb 2028", "1 Feb 2028")] {
        check(w.due(Stamp(at)!, now: now) == want && w.due(Stamp(at)!, now: now, full: true) == full, "due \(at): \(w.due(Stamp(at)!, now: now)), \(w.due(Stamp(at)!, now: now, full: true))")
    }
}
