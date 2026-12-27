import Foundation

/// A calendar day with no time zone. All date rules use this, so results never depend on where the Mac is.
public struct Day: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// Days since 1970-01-01.
    public var n: Int
    public init(n: Int) { self.n = n }

    public init(_ y: Int, _ m: Int, _ d: Int) {
        let y2 = m <= 2 ? y - 1 : y
        let era = (y2 >= 0 ? y2 : y2 - 399) / 400
        let yoe = y2 - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        n = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
    }

    public init?(_ s: String) {
        let c = Array(s.utf8)
        guard c.count == 10, c[4] == 45, c[7] == 45,
              let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.suffix(2)),
              (1...12).contains(m), d >= 1, d <= Day.length(y, m) else { return nil }
        self.init(y, m, d)
    }

    public var ymd: (y: Int, m: Int, d: Int) {
        let z = n + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp + (mp < 10 ? 3 : -9)
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }

    /// Monday is 1, Sunday is 7.
    public var weekday: Int { ((n + 3) % 7 + 7) % 7 + 1 }
    public var description: String { let p = ymd; return String(format: "%04d-%02d-%02d", p.y, p.m, p.d) }
    public static func < (a: Day, b: Day) -> Bool { a.n < b.n }
    public static func + (a: Day, b: Int) -> Day { Day(n: a.n + b) }
    public static func - (a: Day, b: Int) -> Day { Day(n: a.n - b) }

    public static func length(_ y: Int, _ m: Int) -> Int {
        m == 2 ? ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28) : [4, 6, 9, 11].contains(m) ? 30 : 31
    }

    /// The same day number `months` later, kept inside the month.
    public func adding(months: Int, day: Int? = nil) -> Day {
        let p = ymd
        let i = p.y * 12 + p.m - 1 + months
        let (y, m) = (i / 12, i % 12 + 1)
        return Day(y, m, min(day ?? p.d, Day.length(y, m)))
    }
}

/// `2026-12-28` or `2026-12-28T18:00`. Follows the wall clock when you travel.
public struct Stamp: Hashable, Sendable, CustomStringConvertible {
    public var day: Day
    /// Minutes after midnight, or nil for the whole day.
    public var minute: Int?
    public init(day: Day, minute: Int? = nil) { self.day = day; self.minute = minute }

    public init?(_ s: String) {
        guard let d = Day(String(s.prefix(10))) else { return nil }
        day = d
        if s.count > 10 {
            let t = s.dropFirst(11).split(separator: ":")
            guard s.dropFirst(10).first == "T", t.count >= 2, let h = Int(t[0]), let m = Int(t[1]),
                  (0..<24).contains(h), (0..<60).contains(m) else { return nil }
            minute = h * 60 + m
        }
    }

    public var description: String {
        minute.map { "\(day)T" + String(format: "%02d:%02d", $0 / 60, $0 % 60) } ?? "\(day)"
    }
    /// Whole-day items sort after everything timed on that day.
    public var sortKey: Int { day.n * 1440 + (minute ?? 1439) }
    public var absolute: Int { day.n * 1440 + (minute ?? 0) }

    /// A timed stamp has passed after its minute, a whole-day one after the day.
    public func passed(at now: Stamp) -> Bool {
        minute == nil ? day < now.day : absolute < now.absolute
    }

    public func date(in zone: TimeZone = .current) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = day.ymd
        return c.date(from: DateComponents(year: p.y, month: p.m, day: p.d, hour: (minute ?? 0) / 60, minute: (minute ?? 0) % 60)) ?? Date()
    }

    public init(_ date: Date, in zone: TimeZone = .current) {
        let s = Int(date.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: date)
        let day = Int((Double(s) / 86400).rounded(.down))
        self.init(day: Day(n: day), minute: (s - day * 86400) / 60)
    }
}

/// UTC instants, `2026-12-28T12:12:00Z`.
public enum Instant {
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return f
    }()
    public static func text(_ d: Date) -> String { format.string(from: d) }
    /// Read by hand: history reads thousands of these.
    public static func date(_ s: String?) -> Date? {
        guard let s, s.utf8.count == 20, s.hasSuffix("Z"), let d = Day(String(s.prefix(10))) else { return s.flatMap(format.date(from:)) }
        let t = s.dropFirst(11).dropLast().split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard t.count == 3, (0..<24).contains(t[0]), (0..<60).contains(t[1]), (0..<60).contains(t[2]) else { return nil }
        return Date(timeIntervalSince1970: Double(d.n * 86400 + t[0] * 3600 + t[1] * 60 + t[2]))
    }
}
