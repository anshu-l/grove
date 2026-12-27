import Foundation
import GroveCore

func json(_ d: Draft, _ spans: [Span]) -> JSON {
    var o: [String: JSON] = ["title": .string(d.title)]
    if let x = d.start { o["start"] = .string(x.description) }
    if let x = d.deadline { o["deadline"] = .string(x.description) }
    if let x = d.duration { o["duration"] = .of(x) }
    if d.high { o["prio"] = 1 }
    if let x = d.list { o["list"] = .string(x) }
    if let x = d.rule { o["repeat"] = x.json }
    o["spans"] = .array(spans.map { s in
        var x: [String: JSON] = ["kind": .string(s.kind.rawValue), "start": .of(s.start), "end": .of(s.end), "text": .string(s.text)]
        if s.guess { x["guess"] = true }
        return .object(x)
    })
    return .object(o)
}
func dropNulls(_ j: JSON) -> JSON { j.object.map { .object($0.filter { !$0.value.isNull }) } ?? j }

/// Fixture tasks are plain values; wrap them as records so the real reader is tested too.
func item(_ t: JSON) -> Item {
    let r = Record(id: t["id"].string ?? "x", type: "task", f: (t.object ?? [:]).filter { $0.key != "id" }.mapValues { Field(v: $0, t: "1") })
    return Item(r)!
}

@MainActor func logicChecks() {
    check(lexiconMatches(try! JSON.parse(Data(contentsOf: folder.appendingPathComponent("words.json")))), "word lists are out of date: run support/lexicon.sh")

    let hlc = fixture("hlc")
    for c in hlc["tick"].array ?? [] {
        var k = Clock(device: c["device"].string!, last: c["last"].string ?? "")
        equal(.string(k.next(c["now"].int!)), c["expect"], "tick: \(c["why"].text)")
    }
    let asc = (hlc["ascending"].array ?? []).compactMap(\.string)
    check(asc == asc.sorted() && asc.count > 3, "stamps sort as text")

    for name in ["parse", "split"] {
        let j = fixture(name)
        for c in j["cases"].array ?? [] {
            let ctx = j["contexts"][c["ctx"].string ?? ""]
            let at = Instant.date(ctx["at"].string)!, zone = TimeZone(identifier: ctx["tz"].string!)!, text = c["text"].string!
            if name == "parse" {
                let ignore = (c["ignore"].array ?? []).map { $0.array![0].int! ..< $0.array![1].int! }
                let p = Understand.parse(text, at: at, zone: zone, ignore: ignore)
                equal(json(p.draft, p.spans), dropNulls(c["expect"]), "parse \(c["ctx"].text) \u{201C}\(text)\u{201D}")
            } else {
                equal(.array(Understand.split(text).map(JSON.string)), c["parts"], "split \u{201C}\(text)\u{201D}")
                if let tasks = c["tasks"].array {
                    equal(.array(Understand.allParsed(text, at: at, zone: zone).map { json($0.draft, $0.spans) }), .array(tasks.map(dropNulls)), "tasks \u{201C}\(text)\u{201D}")
                }
            }
        }
    }

    let merge = fixture("merge")
    for (k, v) in merge.object ?? [:] { print("  merge.\(k): \(v.array?.count ?? 0)") }
    for c in merge["merge"].array ?? [] {
        guard let remote = Record(c["remote"]) else { check(false, "remote"); continue }
        let dirty = Set((c["dirty"].array ?? []).compactMap(\.string))
        let local = Record(c["local"])
        let m: (record: Record, conflicts: [Conflict]) = local.map { Merge.merge($0, remote, dirty: dirty) } ?? (remote, [])
        equal(m.record.json, c["expect"]["record"], "merge \(c["why"].text)")
        equal(.array(m.conflicts.map { ["name": .string($0.field), "v": $0.v, "t": .string($0.t)] }), c["expect"]["conflicts"], "conflicts \(c["why"].text)")
        if let local { check(Merge.merge(remote, local).record.f == m.record.f, "merge order \(c["why"].text)"); check(Merge.merge(m.record, remote).record == m.record, "merge twice \(c["why"].text)") }
    }

    for c in merge["edit"].array ?? [] {
        // The store decides `b` from what the phones have; here `dirty` says it.
        var r = Record(c["record"])!
        let dirty = Set((c["dirty"].array ?? []).compactMap(\.string)), t = c["t"].string!
        for (name, v) in c["changes"].object ?? [:] { r.set(name, v, t, dirty: dirty.contains(name)) }
        equal(r.json, c["expect"], "edit \(c["why"].text)")
    }

    let rep = fixture("repeat")
    let both = rep["bothComplete"]
    if let a = Record(both["a"]), let b = Record(both["b"]) {
        for m in [Merge.merge(a, b), Merge.merge(b, a)] {
            equal(m.record.json, both["expect"], "both complete")
            check(m.conflicts.isEmpty, "both complete, no conflict")
        }
    } else { check(false, "bothComplete missing") }
    for (k, v) in rep.object ?? [:] { print("  repeat.\(k): \(v.array?.count ?? 0)") }
    for c in rep["nextDate"].array ?? [] {
        let d = Repeat(c["rule"])!.next(after: Day(c["anchor"].string!)!, today: Day(c["today"].string!)!)
        equal(.string(d.description), c["expect"], "next \(c["why"].text)")
    }
    for c in rep["createNext"].array ?? [] {
        let stored = Dictionary((c["stored"].array ?? []).compactMap { Record($0) }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let out = Series.create(after: Record(c["task"])!, steps: (c["steps"].array ?? []).compactMap { Record($0) }, today: Day(c["today"].string!)!, t: c["t"].string!, get: { stored[$0] })
        equal(.array(out.map(\.json)), c["expect"], "createNext \(c["why"].text)")
    }
    for c in rep["extraOccurrences"].array ?? [] {
        equal(.array(Series.extras((c["tasks"].array ?? []).compactMap { Record($0) }).map(JSON.string)), c["expect"], "extras \(c["why"].text)")
    }

    let t = fixture("today")
    for (k, v) in t.object ?? [:] { print("  today.\(k): \(v.array?.count ?? 0)") }
    for c in t["today"].array ?? [] {
        let a = Agenda.today((c["tasks"].array ?? []).map(item), now: Stamp(c["now"].string!)!, zone: TimeZone(identifier: c["tz"].string ?? "UTC")!)
        func row(_ r: Agenda.Row) -> JSON {
            ["id": .string(r.id), "time": .of(r.time.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }), "kind": .of(r.time == nil ? nil : r.isDeadline ? "deadline" : "start"), "overdue": .bool(r.overdue)]
        }
        let now = Stamp(c["now"].string!)!
        let got: JSON = ["overdue": .array(a.overdue.map { ["id": .string($0.id), "reason": .string(Agenda.passed($0.deadline, now) ? "deadline" : "start")] }),
                         "timed": .array(a.timed.map(row)), "anyTime": .array(a.anytime.map(row)), "next": .of(a.next),
                         "gaps": .array(a.timed.compactMap { r in a.gaps[r.id].map { ["before": .string(r.id), "minutes": .of($0), "label": .string("\(Words.duration($0)) free")] } }),
                         "empty": .of(a.empty?.rawValue)]
        equal(got, c["expect"], "today \(c["why"].text)")
    }
    for c in t["deadlineLabel"].array ?? [] {
        for (h24, key) in [(false, "h12"), (true, "h24")] {
            equal(.string(Words(h24: h24).deadline(Stamp(c["deadline"].string!)!, now: Stamp(c["now"].string!)!)), c[key], "label \(c.text)")
        }
    }
    for c in t["widget"].array ?? [] {
        let hidden = Set((c["lists"].array ?? []).filter { $0["hidden"].bool == true && $0["deleted"].bool != true }.compactMap { $0["id"].string })
        let now = Stamp(c["now"].string!)!
        let g = Agenda.widget((c["tasks"].array ?? []).map(item), hidden: hidden, now: now, limit: c["limit"].int ?? 5)
        let got: JSON = ["heading": .string(g.heading), "more": .of(g.more), "rows": .array(g.rows.map {
            ["id": .string($0.id), "label": .string(Words(h24: c["h24"].bool ?? false).deadline($0.deadline!, now: now)), "overdue": .bool(Agenda.passed($0.deadline, now))] })]
        equal(got, c["expect"], "widget \(c["why"].text)")
    }
    for c in t["moveToToday"].array ?? [] {
        equal(.string(Agenda.moved(c["start"].string.flatMap(Stamp.init), now: Stamp(c["now"].string!)!).description), c["expect"], "move \(c.text)")
    }
}

@MainActor func storeChecks() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-check-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let now = Date(timeIntervalSince1970: 1_766_800_000)
    var s: Store? = try Store(folder: dir)
    var d = Draft(title: "Water plants"); d.start = Stamp("2025-12-27T09:00"); d.rule = Repeat(.day); d.list = "Home"; d.notes = "Balcony \u{1F33F}"
    let (ids, _) = s!.add([d], now: now)
    _ = s!.addStep(ids[0], "Fill can")
    check(s!.items.count == 1 && s!.lists.first?.name == "Home", "add with a new list")
    let undo = s!.complete(ids[0], now: now)
    let next = s!.items.filter(\.open)
    check(next.count == 1 && next[0].id.hasPrefix(ids[0] + ":") && s!.steps(next[0].id).count == 1, "completing a repeat makes the next one with its steps")
    s!.write(undo)
    check(s!.items.filter(\.open).map(\.id) == ids, "undo restores the task and removes the next one")
    s!.change(ids[0], ["title": "Water roses", "start": "2025-12-27T19:00"], .one)
    _ = s!.complete(ids[0], now: now)
    check(s!.items.first(where: \.open)?.title == "Water plants" && s!.items.first(where: \.open)?.start?.minute == 540, "only this one: the next goes back to the original")
    let current = s!.items.first(where: \.open)!.id
    _ = s!.delete(current, .one, now: now)
    check(s!.items.filter(\.open).count == 1 && s!.items.first(where: \.open)!.id != current, "skipping one keeps the series")
    _ = s!.delete(s!.items.first(where: \.open)!.id, .future, now: now)
    check(s!.items.filter(\.open).isEmpty, "deleting this and future ends it")
    let before = s!.records
    s = nil
    s = try Store(folder: dir)
    check(s!.records == before, "everything survives a restart")
    let file = s!.exportJSON()
    check(!String(decoding: file, as: UTF8.self).contains("secret"), "export holds no secret")
    let other = try Store(folder: dir.appendingPathComponent("b"))
    check(try other.importJSON(file) == before.count && other.records == before, "export and import")
    check((try? other.importJSON(Data("{\"records\":[1]}".utf8))) == nil && (try? other.importJSON(Data("x".utf8))) == nil, "a broken file is refused")
}
