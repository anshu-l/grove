import Foundation

/// The four colours a task can have. Red and orange say something, blue and green are the person's own.
public enum Tint: String, CaseIterable, Sendable {
    case red, orange, blue, green
    public var name: String { ["red": "Red, urgent", "orange": "Orange, important", "blue": "Blue", "green": "Green"][rawValue]! }
}

/// The Deadlines list, its filters, hand-made order, history and yearly heatmap. Mirrors core/src/deadlines.js.
public enum Deadlines {
    public enum Bucket: String, Sendable { case none, overdue, earlier, today, tomorrow, week, later }
    public enum Filter: String, CaseIterable, Sendable { case all, today, tomorrow, week }

    public static func due(_ i: Item) -> Stamp? { i.deadline ?? i.start }

    public static func bucket(_ i: Item, _ now: Stamp) -> Bucket {
        guard let due = due(i) else { return .none }
        if Agenda.passed(i.deadline, now) { return .overdue }
        let d = due.day.n - now.day.n
        return d < 0 ? .earlier : d == 0 ? .today : d == 1 ? .tomorrow : d <= 7 ? .week : .later
    }

    public static func shows(_ f: Filter, _ i: Item, _ now: Stamp) -> Bool {
        let b = bucket(i, now)
        switch f {
        case .all: return true
        case .today: return b == .overdue || b == .earlier || b == .today
        case .tomorrow: return b == .tomorrow
        case .week: return b == .week
        }
    }

    /// A date without a time is due at the end of that day; no date sorts last.
    private static func when(_ i: Item) -> Int { due(i)?.end ?? .max }

    /// Open tasks. Ones the person has dragged keep their order; the others slot in before the first later due date.
    public static func list(_ items: [Item], now: Stamp) -> [Item] {
        let open = items.filter(\.open)
        var out = open.filter { $0.order != nil }.sorted { $0.order! != $1.order! ? $0.order! < $1.order! : tie($0, $1) < 0 }
        for i in open.filter({ $0.order == nil }).sorted(by: { when($0) != when($1) ? when($0) < when($1) : tie($0, $1) < 0 }) {
            out.insert(i, at: out.firstIndex { when($0) > when(i) } ?? out.count)
        }
        return out
    }

    private static let step = 1024.0
    /// Drag `id` to position `to` of the rows on screen (`visible`, a part of `rows`). Returns the `order` values to write,
    /// usually only the one of the dragged task.
    public static func move(_ rows: [Item], visible: [String], id: String, to: Int) -> [String: Double] {
        let rest = visible.filter { $0 != id }
        guard let last = rest.last, visible.firstIndex(of: id) != to, rows.contains(where: { $0.id == id }) else { return [:] }
        var all = rows.map(\.id).filter { $0 != id }
        guard let at = to < rest.count ? all.firstIndex(of: rest[max(0, to)]) : all.firstIndex(of: last).map({ $0 + 1 }) else { return [:] }
        all.insert(id, at: at)
        let value = Dictionary(rows.map { ($0.id, $0.order) }, uniquingKeysWith: { a, _ in a })
        let others = all.filter { $0 != id }.map { value[$0]! }
        if others.indices.allSatisfy({ i in others[i] != nil && (i == 0 || others[i]! > others[i - 1]!) }) {
            let before = at > 0 ? value[all[at - 1]]! : nil, after = at + 1 < all.count ? value[all[at + 1]]! : nil
            let mid = before == nil ? after! - step : after == nil ? before! + step : (before! + after!) / 2
            if before.map({ mid > $0 }) ?? true, after.map({ mid < $0 }) ?? true { return [id: mid] }
        }
        var out: [String: Double] = [:]
        for (i, x) in all.enumerated() where value[x]! != Double(i + 1) * step { out[x] = Double(i + 1) * step }
        return out
    }

    public struct Done: Equatable, Identifiable, Sendable {
        public var item: Item
        /// The local day and minute it was finished.
        public var at: Stamp
        /// Nil without a deadline.
        public var onTime: Bool?
        public var id: String { item.id }
    }

    /// Finished tasks, newest first.
    public static func completed(_ items: [Item], zone: TimeZone = .current) -> [Done] {
        items.compactMap { i -> (Done, String)? in
            guard !i.deleted, let t = i.done, let d = Instant.date(t) else { return nil }
            let at = Stamp(d, in: zone)
            return (Done(item: i, at: at, onTime: i.deadline.map { !Agenda.passed($0, at) }), t)
        }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }.map(\.0)
    }

    /// 0 none, 1 one, 2 two, 3 three or four, 4 five or more.
    public static func level(_ n: Int) -> Int { n >= 5 ? 4 : n >= 3 ? 3 : n }

    public struct Year: Equatable, Sendable {
        public var days: [Day: Int] = [:]
        public var months = Array(repeating: 0, count: 12)
        public var total = 0, onTime = 0, late = 0, streak = 0, best = 0
        public init() {}
    }

    public static func heatmap(_ done: [Done], year: Int, today: Day) -> Year {
        var y = Year()
        for c in done where c.at.day.ymd.y == year {
            y.days[c.at.day, default: 0] += 1
            y.months[c.at.day.ymd.m - 1] += 1
            y.total += 1
            if let ok = c.onTime { if ok { y.onTime += 1 } else { y.late += 1 } }
        }
        let worked = Set(done.map(\.at.day.n))
        var run = 0, last = Int.min
        for n in worked.sorted() { run = last != .min && n == last + 1 ? run + 1 : 1; last = n; y.best = max(y.best, run) }
        var d = worked.contains(today.n) ? today.n : today.n - 1
        while worked.contains(d) { y.streak += 1; d -= 1 }
        return y
    }
}

public extension Words {
    /// The Deadlines list: "5 pm", "Tomorrow", "Wed", "12 Jan". `full` adds the time to other days too.
    func due(_ s: Stamp, now: Stamp, full: Bool = false) -> String {
        let ahead = s.day.n - now.day.n, t = s.minute.map(time)
        if ahead == 0 { return t ?? "Today" }
        let day = ahead == 1 ? "Tomorrow" : ahead == -1 ? "Yesterday" : ahead > 1 && ahead < 7 ? Words.shortDay(s.day.weekday)
            : Words.short(s.day) + (s.day.ymd.y == now.day.ymd.y || abs(ahead) < 180 ? "" : " \(s.day.ymd.y)")
        return full && ahead > 0 ? day + (t.map { ", " + $0 } ?? "") : day
    }
}
