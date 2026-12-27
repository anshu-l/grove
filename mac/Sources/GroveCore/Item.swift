import Foundation

public struct Reminder: Hashable, Sendable {
    public enum Anchor: String, Sendable { case start, deadline }
    public var a: Anchor
    /// Minutes before the anchor.
    public var m: Int
    public init(_ a: Anchor, _ m: Int) { self.a = a; self.m = m }
    public var json: JSON { ["a": .string(a.rawValue), "m": .of(m)] }
    public init?(_ j: JSON) {
        guard let a = j["a"].string.flatMap(Anchor.init), let m = j["m"].int else { return nil }
        self.init(a, m)
    }
}

/// A task as the screens see it: a typed reading of a record.
public struct Item: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var list: String?
    public var high: Bool
    public var start: Stamp?
    public var deadline: Stamp?
    public var duration: Int?
    public var rule: Repeat?
    public var reminders: [Reminder]
    public var rank: Double?
    /// Place in the Deadlines list, only after a drag.
    public var order: Double?
    public var color: Tint?
    public var done: String?
    public var snooze: String?
    public var series: String?
    public var created: String
    public var deleted: Bool

    public init?(_ r: Record) {
        guard r.type == "task" else { return nil }
        id = r.id
        title = r["title"].string ?? ""
        notes = r["notes"].string ?? ""
        list = r["list"].string.flatMap { $0.isEmpty ? nil : $0 }
        high = r["prio"].int == 1
        start = r["start"].string.flatMap(Stamp.init)
        deadline = r["deadline"].string.flatMap(Stamp.init)
        duration = r["duration"].int.flatMap { $0 > 0 ? $0 : nil }
        rule = Repeat(r["repeat"])
        reminders = (r["reminders"].array ?? []).compactMap(Reminder.init)
        rank = r["rank"].double
        order = r["order"].double.flatMap { $0.isFinite ? $0 : nil }
        color = r["color"].string.flatMap(Tint.init)
        done = r["done"].string
        snooze = r["snooze"].string
        series = r["series"].string
        created = r["created"].string ?? ""
        deleted = r["deleted"].bool == true
    }

    public var open: Bool { done == nil && !deleted }
}

public struct Step: Identifiable, Equatable, Sendable {
    public var id: String, task: String, title: String, done: Bool, rank: Double
    public init?(_ r: Record) {
        guard r.type == "step", r["deleted"].bool != true, let task = r["task"].string else { return nil }
        id = r.id
        self.task = task
        title = r["title"].string ?? ""
        done = r["done"].bool == true || r["done"].string != nil
        rank = r["rank"].double ?? 0
    }
}

public struct TaskList: Identifiable, Equatable, Sendable {
    public var id: String, name: String, rank: Double, hidden: Bool
    public init?(_ r: Record) {
        guard r.type == "list", r["deleted"].bool != true else { return nil }
        id = r.id
        name = r["name"].string ?? ""
        rank = r["rank"].double ?? 0
        hidden = r["hidden"].bool == true
    }
}
