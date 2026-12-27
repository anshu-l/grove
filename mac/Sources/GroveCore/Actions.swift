import Foundation

/// What a person can do to their tasks. Each returns the changes for Undo.
@MainActor
public extension Store {
    typealias Undo = [Change]
    enum Scope: Sendable { case one, future }

    /// Every task that exists for the person. Doubles of a repeat stay stored but are not shown.
    var items: [Item] {
        let doubles = Set(Series.extras(records.values))
        return records.values.compactMap(Item.init).filter { !$0.deleted && !doubles.contains($0.id) }
    }
    var lists: [TaskList] { records.values.compactMap(TaskList.init).sorted { ($0.rank, $0.id) < ($1.rank, $1.id) } }
    var hiddenLists: Set<String> { Set(lists.filter(\.hidden).map(\.id)) }
    func item(_ id: String) -> Item? { records[id].flatMap(Item.init) }

    func stepRecords(_ task: String) -> [Record] {
        records.values.filter { $0.type == "step" && $0["task"].string == task && $0["deleted"].bool != true }
            .sorted { ($0["rank"].double ?? 0, $0.id) < ($1["rank"].double ?? 0, $1.id) }
    }
    func steps(_ task: String) -> [Step] { stepRecords(task).compactMap(Step.init) }

    static func newID() -> String { UUID().uuidString.lowercased() }

    /// Adds tasks together. `list` may name a list that does not exist yet.
    @discardableResult
    func add(_ drafts: [Draft], now: Date = Date()) -> (ids: [String], undo: Undo) {
        var ids: [String] = []
        let undo = edit { e in
            for d in drafts {
                var f: [String: JSON] = ["title": .string(d.title), "created": .string(Instant.text(now))]
                if let x = d.start { f["start"] = .string(x.description) }
                if let x = d.deadline { f["deadline"] = .string(x.description) }
                if let x = d.duration { f["duration"] = .of(x) }
                if d.high { f["prio"] = 1 }
                if let x = d.color { f["color"] = .string(x.rawValue) }
                if let x = d.rule { f["repeat"] = x.json }
                if let x = d.notes, !x.isEmpty { f["notes"] = .string(x) }
                if let name = d.list { f["list"] = .string(listID(named: name, in: e)) }
                let id = Store.newID()
                if d.rule != nil { f["series"] = .string(id) }
                e.set(id, "task", f)
                ids.append(id)
            }
        }
        return (undo.isEmpty ? [] : ids, undo)
    }

    private func listID(named name: String, in e: Edit) -> String {
        if let l = lists.first(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return l.id }
        let id = Store.newID()
        e.set(id, "list", ["name": .string(name), "rank": .number((lists.map(\.rank).max() ?? 0) + 1)])
        return id
    }

    func complete(_ id: String, now: Date = Date()) -> Undo {
        guard let r = records[id] else { return [] }
        return edit { e in
            e.set(id, "task", ["done": .string(Instant.text(now)), "snooze": nil])
            follow(r, now, e)
        }
    }

    /// A repeating task takes back the next one that finishing it made, as Undo does, unless somebody has changed that one.
    func reopen(_ id: String) -> Undo {
        guard let r = records[id] else { return [] }
        return edit { e in
            e.set(id, "task", ["done": nil])
            guard let done = Instant.date(r["done"].string), let next = Series.next(r, today: Stamp(done).day)?.id, let n = records[next],
                  n["done"].isNull, n["deleted"].bool != true else { return }
            let steps = stepRecords(next)
            guard ([n] + steps).allSatisfy(Series.untouched) else { return }
            for x in [n] + steps { e.set(x.id, x.type, ["deleted": true]) }
        }
    }

    private func follow(_ r: Record, _ now: Date, _ e: Edit) {
        for x in Series.create(after: r, steps: stepRecords(r.id), today: Stamp(now).day, t: e.stamp, get: { self.records[$0] }) { e.put(x) }
    }

    /// Deleting one occurrence of a repeat leaves the next one in place.
    func delete(_ id: String, _ scope: Scope = .future, now: Date = Date()) -> Undo {
        guard let r = records[id] else { return [] }
        return edit { e in
            e.set(id, r.type, ["deleted": true])
            if scope == .one { return follow(r, now, e) }
            // The rest of a series goes too, hidden doubles included.
            guard let series = r["series"].string else { return }
            for x in records.values where x.id != id && x["series"].string == series && x["done"].isNull && x["deleted"].bool != true { e.set(x.id, x.type, ["deleted": true]) }
        }
    }

    static let templated = ["title", "notes", "list", "prio", "start", "deadline", "duration", "reminders", "repeat", "rank"]

    /// Colour and place in the list belong to one task and are never asked about.
    nonisolated static let untemplated: Set<String> = ["color", "order"]

    /// `.one` keeps the original values aside, so the next occurrence goes back to them.
    @discardableResult
    func change(_ id: String, _ set: [String: JSON], _ scope: Scope = .future) -> Undo {
        guard let r = records[id] else { return [] }
        return edit { $0.set(id, r.type, scoped(r, set, scope)) }
    }

    private func scoped(_ r: Record, _ set: [String: JSON], _ scope: Scope) -> [String: JSON] {
        var set = set
        if set.keys.allSatisfy(Store.untemplated.contains) { return set }
        // With originals kept aside the series goes on, even if this one no longer repeats.
        if Repeat(r["repeat"]) != nil || r["template"].object != nil {
            var kept = r["template"].object
            if scope == .one, kept == nil {
                kept = Dictionary(uniqueKeysWithValues: Store.templated.map { ($0, r[$0]) })
            } else if scope == .future, kept != nil {
                for name in Store.templated { if let v = set[name] { kept![name] = v } }
            }
            if let kept, r["template"].object != kept { set["template"] = .object(kept) }
        }
        if let v = set["repeat"], !v.isNull, r["series"].isNull { set["series"] = .string(r.id) }
        // A new time replaces a snooze, so the old alert cannot fire.
        if set["start"] != nil || set["deadline"] != nil, !r["snooze"].isNull { set["snooze"] = .null }
        return set
    }

    /// Changes the plan only. A real deadline is never postponed.
    func moveToToday(_ ids: [String], now: Date = Date()) -> Undo {
        edit { e in
            for id in ids {
                guard let i = item(id), let r = records[id] else { continue }
                e.set(id, "task", scoped(r, ["start": .string(Agenda.moved(i.start, now: Stamp(now)).description)], .one))
            }
        }
    }

    /// Saves a hand-made order. Only the ranks that must change are written.
    @discardableResult
    func reorder(_ ids: [String]) -> Undo {
        edit { e in for (n, id) in ids.enumerated() { if let r = records[id] { e.set(id, r.type, ["rank": .of(n + 1)]) } } }
    }

    /// Saves a drag in the Deadlines list.
    @discardableResult
    func place(_ order: [String: Double]) -> Undo { edit { e in for (id, n) in order { if let r = records[id] { e.set(id, r.type, ["order": .number(n)]) } } } }

    func addStep(_ task: String, _ title: String) -> Undo {
        edit { $0.set(Store.newID(), "step", ["task": .string(task), "title": .string(title), "rank": .number((steps(task).last?.rank ?? 0) + 1)]) }
    }

    func addList(_ name: String) -> Undo { edit { _ = listID(named: name, in: $0) } }

    /// Tasks keep existing when their list goes.
    func deleteList(_ id: String) -> Undo {
        edit { e in
            for i in items where i.list == id { e.set(i.id, "task", ["list": nil]) }
            e.set(id, "list", ["deleted": true])
        }
    }

    func snooze(_ id: String, minutes: Int = 10, now: Date = Date()) -> Undo {
        guard let i = item(id), i.open else { return [] }
        return edit { $0.set(id, "task", ["snooze": .string(Instant.text(now.addingTimeInterval(Double(minutes) * 60)))]) }
    }
}

/// A task that is not saved yet.
public struct Draft: Equatable, Sendable {
    public var title: String
    public var notes: String?
    public var start: Stamp?
    public var deadline: Stamp?
    public var duration: Int?
    public var high = false
    public var list: String?
    public var color: Tint?
    public var rule: Repeat?
    /// The hour was a guess (no am or pm was said).
    public var guess = false
    public init(title: String) { self.title = title }
}
