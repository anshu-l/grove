import Foundation

private func rank(_ a: Double?, _ b: Double?) -> Int { let x = a ?? .infinity, y = b ?? .infinity; return x == y ? 0 : x < y ? -1 : 1 }
private func text(_ a: String?, _ b: String?) -> Int { let x = a ?? "~", y = b ?? "~"; return x == y ? 0 : x < y ? -1 : 1 }
private func before(_ steps: Int...) -> Bool { (steps.first { $0 != 0 } ?? 0) < 0 }
private func tie(_ a: Item, _ b: Item) -> Int {
    if a.high != b.high { return a.high ? -1 : 1 }
    let c = text(a.created.isEmpty ? nil : a.created, b.created.isEmpty ? nil : b.created)
    return c != 0 ? c : text(a.id, b.id)
}
private extension Stamp {
    /// A whole day ends at 24:00.
    var end: Int { day.n * 1440 + (minute ?? 1440) }
}

/// What Today shows, in order.
public struct Agenda: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var item: Item
        /// Minutes after midnight, nil for "any time".
        public var time: Int?
        public var isDeadline: Bool
        public var overdue: Bool
        public var id: String { item.id }
    }
    public enum Empty: String, Sendable { case nothing, allDone }

    public var overdue: [Item] = []
    public var timed: [Row] = []
    public var anytime: [Row] = []
    public var next: String?
    /// Free minutes before a row, by task id.
    public var gaps: [String: Int] = [:]
    public var empty: Empty?
    public init() {}

    /// Everything in reading order, for the arrow keys.
    public var order: [String] { overdue.map(\.id) + timed.map(\.id) + anytime.map(\.id) }

    /// A deadline with a time passes after that minute; a date passes when the day is over.
    public static func passed(_ s: Stamp?, _ now: Stamp) -> Bool { s?.passed(at: now) ?? false }

    public static func today(_ items: [Item], now: Stamp, zone: TimeZone = .current) -> Agenda {
        var a = Agenda()
        let at = now.minute ?? 0
        func on(_ s: Stamp?) -> Bool { s?.day == now.day }
        var late: [(Item, Stamp)] = []
        for i in items where i.open {
            let past = passed(i.deadline, now)
            if on(i.start) || on(i.deadline) {
                let plan = on(i.start) ? i.start?.minute : nil
                let time = plan ?? (on(i.deadline) ? i.deadline?.minute : nil)
                let row = Row(item: i, time: time, isDeadline: time != nil && plan == nil, overdue: past)
                if time == nil { a.anytime.append(row) } else { a.timed.append(row) }
            } else if past { late.append((i, i.deadline!)) }
            else if let s = i.start, s.day < now.day { late.append((i, s)) }
        }
        a.overdue = late.sorted { before($0.1.end - $1.1.end, tie($0.0, $1.0)) }.map(\.0)
        a.timed.sort { before($0.time! - $1.time!, rank($0.item.rank, $1.item.rank), tie($0.item, $1.item)) }
        a.anytime.sort { before(rank($0.item.rank, $1.item.rank), tie($0.item, $1.item)) }

        // A start blocks its duration, 30 minutes if not given. A deadline blocks nothing.
        func end(_ r: Row) -> Int { r.time! + (r.isDeadline ? 0 : r.item.duration ?? 30) }
        a.next = (a.timed.first { $0.isDeadline ? $0.time! >= at : end($0) > at } ?? a.anytime.first ?? a.timed.last)?.id
        var busy = 0
        for (n, r) in a.timed.enumerated() {
            if n > 0 {
                let free = Int((Double(r.time! - max(busy, at)) / 5).rounded(.down)) * 5
                if free >= 30 { a.gaps[r.id] = free }
            }
            busy = max(busy, end(r))
        }
        if a.overdue.isEmpty, a.timed.isEmpty, a.anytime.isEmpty {
            let done = items.contains { !$0.deleted && Instant.date($0.done).map { Stamp($0, in: zone).day == now.day } == true }
            a.empty = done ? .allDone : .nothing
        }
        return a
    }

    public struct Glance: Equatable, Sendable {
        public var heading = "Deadlines"
        public var rows: [Item] = []
        public var more = 0
        public init() {}
    }

    /// Widget rows: open tasks with a deadline, earliest first.
    public static func widget(_ items: [Item], hidden: Set<String>, now: Stamp, limit: Int = 5) -> Glance {
        let due = items.filter { $0.open && $0.deadline != nil && !($0.list.map(hidden.contains) ?? false) }
            .sorted { before($0.deadline!.end - $1.deadline!.end, tie($0, $1)) }
        var g = Glance()
        g.rows = Array(due.prefix(limit))
        g.more = due.count - g.rows.count
        if !g.rows.isEmpty, g.rows.allSatisfy({ $0.deadline!.day == now.day }) { g.heading = "Due today" }
        return g
    }

    /// New `start` for "Move to today". The deadline is never touched.
    public static func moved(_ start: Stamp?, now: Stamp) -> Stamp {
        guard let start else { return Stamp(day: now.day) }
        if start.day == now.day { return start }
        let ahead = start.minute.flatMap { $0 > (now.minute ?? 0) ? $0 : nil }
        return Stamp(day: now.day, minute: ahead)
    }
}

/// Short, unambiguous wording for dates and times.
public struct Words: Sendable {
    public var h24: Bool
    public init(h24: Bool) { self.h24 = h24 }
    static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let longDays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let longMonths = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    public func time(_ m: Int) -> String {
        if h24 { return String(format: "%02d:%02d", m / 60, m % 60) }
        let h = m / 60
        return "\(h % 12 == 0 ? 12 : h % 12)" + (m % 60 == 0 ? "" : String(format: ":%02d", m % 60)) + (h < 12 ? " am" : " pm")
    }

    public static func duration(_ min: Int) -> String {
        [min / 60 > 0 ? "\(min / 60) h" : nil, min % 60 > 0 ? "\(min % 60) min" : nil].compactMap { $0 }.joined(separator: " ")
    }

    public static func weekday(_ n: Int) -> String { longDays[n - 1] }
    public static func shortDay(_ n: Int) -> String { days[n - 1] }
    public static func short(_ d: Day) -> String { "\(d.ymd.d) \(months[d.ymd.m - 1])" }
    public static func long(_ d: Day) -> String { "\(longDays[d.weekday - 1]), \(d.ymd.d) \(longMonths[d.ymd.m - 1])" }
    public static func month(_ d: Day) -> String { "\(longMonths[d.ymd.m - 1]) \(d.ymd.y)" }

    /// Widget wording: bare time today, weekday within a week, date otherwise.
    public func deadline(_ s: Stamp, now: Stamp) -> String {
        let ahead = s.day.n - now.day.n
        if ahead < 0 || ahead >= 7 { return Words.short(s.day) }
        let t = s.minute.map(time)
        if ahead == 0 { return t ?? "Today" }
        return Words.days[s.day.weekday - 1] + (t.map { " " + $0 } ?? "")
    }

    /// "Today, 6 pm", "Tomorrow", "Tue 29 Dec, 9 am".
    public func full(_ s: Stamp, now: Stamp) -> String {
        [Words.day(s.day, today: now.day), s.minute.map(time)].compactMap { $0 }.joined(separator: ", ")
    }

    public static func day(_ d: Day, today: Day) -> String {
        switch d.n - today.n {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            let y = d.ymd.y == today.ymd.y || abs(d.n - today.n) < 180 ? "" : " \(d.ymd.y)"
            return "\(days[d.weekday - 1]) \(short(d))\(y)"
        }
    }

    public static func rule(_ r: Repeat) -> String {
        func every(_ unit: String) -> String { r.n == 1 ? "Every \(unit)" : "Every \(r.n) \(unit)s" }
        switch r.every {
        case .day: return every("day")
        case .weekday: return "Weekdays"
        case .week: return every("week") + (r.days.isEmpty ? "" : " on " + r.days.map { days[$0 - 1] }.joined(separator: ", "))
        case .month: return every("month") + (r.day.map { " on \($0)" } ?? "")
        }
    }
}
