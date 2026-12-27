import Foundation

/// One alert to hand to the system.
public struct Alert: Equatable, Sendable {
    public var id: String
    public var task: String
    public var at: Date
    public var title: String
    public var body: String
    public init(id: String, task: String, at: Date, title: String, body: String) { self.id = id; self.task = task; self.at = at; self.title = title; self.body = body }
}

public struct Quiet: Equatable, Sendable {
    public var from: Int, to: Int
    public init(from: Int, to: Int) { self.from = from; self.to = to }
    func contains(_ m: Int) -> Bool { from <= to ? (from..<to).contains(m) : m >= from || m < to }
}

public enum Alerts {
    /// What to take back from the system and what to hand to it. An alert whose minute has come is left alone: the system may be
    /// about to show it, and taking it back would silence it.
    public static func change(from have: [String: Alert], to plan: [Alert], now: Date) -> (remove: [String], add: [Alert]) {
        let want = Set(plan.map(\.id))
        return (have.values.filter { !want.contains($0.id) && $0.at > now }.map(\.id).sorted(), plan.filter { have[$0.id] != $0 })
    }

    /// Everything that should still ring, soonest first.
    public static func plan(_ items: [Item], now: Date, words: Words, quiet: Quiet? = nil, limit: Int = 48, zone: TimeZone = .current) -> [Alert] {
        var out: [Alert] = []
        for i in items where i.open {
            if let at = Instant.date(i.snooze), at > now {
                out.append(Alert(id: "\(i.id)#snooze", task: i.id, at: at, title: i.title, body: "Snoozed reminder"))
            }
            for r in Set(i.reminders) {
                guard let s = r.a == .start ? i.start : i.deadline else { continue }
                // A whole-day date rings at 9 in the morning.
                let whole = s.minute == nil
                let at = Stamp(day: s.day, minute: s.minute ?? 540).date(in: zone).addingTimeInterval(Double(-r.m * 60))
                guard at > now else { continue }
                let what = r.a == .start ? "Starts" : "Due"
                let when = whole ? Words.day(s.day, today: Stamp(at, in: zone).day).lowercased() : words.time(s.minute!)
                out.append(Alert(id: "\(i.id)#\(r.a.rawValue)-\(r.m)", task: i.id, at: at, title: i.title,
                                 body: whole ? "\(what) \(when)" : "\(what) at \(when)" + (r.m > 0 ? ", in \(Words.duration(r.m))" : "")))
            }
        }
        if let quiet {
            // Quiet hours hold an alert back until they end.
            out = out.map { a in
                let s = Stamp(a.at, in: zone)
                guard quiet.contains(s.minute!) else { return a }
                var b = a
                b.at = Stamp(day: s.minute! < quiet.to ? s.day : s.day + 1, minute: quiet.to).date(in: zone)
                return b
            }
        }
        return Array(out.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.prefix(limit))
    }

    public static func describe(_ r: Reminder) -> String {
        let a = r.a == .start ? "start" : "deadline"
        if r.m == 0 { return "At \(a)" }
        return (r.m % 1440 == 0 ? "\(r.m / 1440) day\(r.m == 1440 ? "" : "s")" : Words.duration(r.m)) + " before \(a)"
    }
}
