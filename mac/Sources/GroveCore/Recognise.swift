import Foundation

// A port of core/src/parse.js, function by function. core/fixtures/README.md holds the rules.

struct Token {
    /// a..<b is the chunk, s..<e the word without outer punctuation, in UTF-16 units.
    var a: Int, b: Int, s: Int, e: Int
    /// The folded word, or nil when the person said it is not a detail.
    var w: String?
    var tail: String
}

enum Fold {
    private static let bases = Array("कखगजडढफय".unicodeScalars)
    static func fold(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.lowercased().unicodeScalars {
            switch c.value {
            case 0x0966...0x096F: out.append(Unicode.Scalar(c.value - 0x0966 + 48)!)
            case 0x0958...0x095F: out.append(bases[Int(c.value) - 0x0958])
            case 0x093C: break
            case 0x0901: out.append("\u{0902}")
            case 0x2019: out.append("'")
            default: out.append(c)
            }
        }
        return String(out)
    }

    static func isSpace(_ c: UInt16) -> Bool {
        switch c {
        case 9...13, 32, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }
    static func wordy(_ s: String) -> Bool { s.unicodeScalars.contains(where: letterOrDigit) }
    static func letterOrDigit(_ c: Unicode.Scalar) -> Bool {
        switch c.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: return true
        default: return false
        }
    }

    private static let openers = Set("(\"'[{\u{201C}\u{2018}".utf16), closers = Set(".,;:!?)\"'\u{2019}\u{201D}]}\u{0964}\u{2026}".utf16)
    private static let range = try! NSRegularExpression(
        pattern: "^([(\"']*\\d{1,2}(?:[:.]\\d{2})?(?:am|pm)?)([-\u{2013}])(\\d{1,2}(?:[:.]\\d{2})?(?:am|pm)?[.,;:!?)\"']*)$", options: .caseInsensitive)

    static func tokenize(_ text: String) -> [Token] {
        let u = Array(text.utf16)
        var chunks: [Range<Int>] = []
        var i = 0
        while i < u.count {
            if isSpace(u[i]) { i += 1; continue }
            var j = i
            while j < u.count, !isSpace(u[j]) { j += 1 }
            let raw = String(decoding: u[i..<j], as: UTF16.self)
            // "3-4pm" is three words: 3, -, 4pm
            if j - i <= 24, let m = range.firstMatch(in: raw, range: NSRange(location: 0, length: j - i)) {
                for g in 1...3 { let r = m.range(at: g); chunks.append(i + r.location ..< i + r.location + r.length) }
            } else { chunks.append(i..<j) }
            i = j
        }
        return chunks.map { r in
            if u[r].allSatisfy({ $0 == 33 }) { return Token(a: r.lowerBound, b: r.upperBound, s: r.lowerBound, e: r.upperBound, w: "!", tail: "") }
            var s = r.lowerBound, e = r.upperBound
            while s < e, openers.contains(u[s]) { s += 1 }
            while e > s, closers.contains(u[e - 1]) { e -= 1 }
            return Token(a: r.lowerBound, b: r.upperBound, s: s, e: e, w: fold(String(decoding: u[s..<e], as: UTF16.self)),
                         tail: String(decoding: u[e..<r.upperBound], as: UTF16.self))
        }
    }
}

struct Clocked { var h: Int, m: Int, exact: Bool; var to: (h: Int, m: Int, exact: Bool)? }

/// One recognised detail covering tokens i..<j.
struct Found {
    enum Kind { case when, duration, prio, list, rule }
    var kind = Kind.when
    var i = 0, j = 0
    var date: Day?
    var clock: Clocked?
    var part: String?
    /// Minutes from now.
    var ahead: Int?
    var deadline: Bool?
    var prefixed = false, suffixed = false
    var min = 0
    var rule: Repeat?
}

struct Recogniser {
    let tk: [Token]
    let today: Day
    private let L = Lexicon.shared
    private var n: Int { tk.count }
    init(_ tk: [Token], _ today: Day) { self.tk = tk; self.today = today }

    private func w(_ i: Int) -> String? { tk.indices.contains(i) ? tk[i].w : nil }

    // MARK: Small readers

    private func digits(_ s: some StringProtocol, _ max: Int) -> Int? {
        let u = s.utf8
        guard !u.isEmpty, u.count <= max, u.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(s)
    }
    private func int(_ i: Int, words: Bool = true, hindi: Bool = false) -> Int? {
        guard let x = w(i) else { return nil }
        return digits(x, 2) ?? (words ? L.num("numbers", x) : nil) ?? (hindi ? L.num("hindiNumbers", x) : nil)
    }
    /// `12`, `1.5`: up to 3 digits and 2 decimals.
    private func decimal(_ s: some StringProtocol) -> Double? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false)
        guard p.count <= 2, digits(p[0], 3) != nil, p.count == 1 || digits(p[1], 2) != nil else { return nil }
        return Double(s)
    }
    private func leading(_ s: String, while ok: (Character) -> Bool) -> (Substring, Substring) {
        let k = s.firstIndex { !ok($0) } ?? s.endIndex
        return (s[..<k], s[k...])
    }

    // MARK: Lengths of time

    private func done(_ j: Int, _ min: Double) -> (j: Int, min: Int)? {
        let m = Int((min + 0.5).rounded(.down))
        return (1...1440).contains(m) ? (j, m) : nil
    }

    private func length(_ i: Int) -> (j: Int, min: Int)? {
        guard let x = w(i) else { return nil }
        var min: Double, j: Int, unit: String
        let (num, rest) = leading(x) { $0.isASCII && ($0.isNumber || $0 == ".") }
        if ["m", "min", "mins", "minute", "minutes", "h", "hr", "hrs", "hour", "hours"].contains(rest), let q = decimal(num) {
            unit = L.name("units", String(rest))!
            min = q * (unit == "hour" ? 60 : 1)
            j = i + 1
        } else if rest.first == "h", let h = digits(num, 2), let m = digits(rest.dropFirst().last == "m" ? rest.dropFirst().dropLast() : rest.dropFirst(), 2) {
            return done(i + 1, Double(h * 60 + m))
        } else if x == "half" {
            j = i + 1
            if w(j) == "an" { j += 1 }
            return L.name("units", w(j)) == "hour" ? done(j + 1, 30) : nil
        } else {
            guard let y = w(i + 1), let u = L.name("units", y), u == "min" || u == "hour" else { return nil }
            unit = u
            if y.count == 1, x.first.map({ !($0.isASCII && $0.isNumber) }) ?? true { return nil }
            let hour = unit == "hour"
            let q: Double? = decimal(x) ?? (x == "a" || x == "an" ? 1 : hour && L.has("half", x) ? 0.5 : hour && L.has("oneAndHalf", x) ? 1.5
                : hour && L.has("twoAndHalf", x) ? 2.5 : int(i, hindi: true).map(Double.init))
            guard let q else { return nil }
            min = q * (hour ? 60 : 1)
            j = i + 2
        }
        if unit == "hour", (min / 60).rounded() == min / 60, let y = w(j) { // "1 hour 30 min", "1h 30m"
            let (d, r) = leading(y) { $0.isASCII && $0.isNumber }
            if ["m", "min", "mins", "minutes"].contains(r), let a = digits(d, 2), a < 60 { return done(j + 1, min + Double(a)) }
            if let a = digits(y, 2), a < 60, L.name("units", w(j + 1)) == "min" { return done(j + 2, min + Double(a)) }
        }
        return done(j, min)
    }

    /// "in 3 days", "3 din baad", "in 2 hours"
    private func relative(_ i: Int) -> Found? {
        let lead = w(i) == "in" || w(i) == "after"
        let k = lead ? i + 1 : i
        if let len = length(k) {
            if lead { return Found(j: len.j, ahead: len.min) }
            return L.has("later", w(len.j)) ? Found(j: len.j + 1, ahead: len.min) : nil
        }
        guard let q = w(k) == "a" || w(k) == "an" ? 1 : int(k, hindi: true), q > 0, let unit = L.name("units", w(k + 1)) else { return nil }
        var j = k + 2
        if !lead { guard L.has("later", w(j)) else { return nil }; j += 1 }
        switch unit {
        case "day": return Found(j: j, date: today + q)
        case "week": return Found(j: j, date: today + q * 7)
        case "month": return Found(j: j, date: today.adding(months: q))
        default: return nil
        }
    }

    // MARK: Dates

    private func real(_ y: Int, _ m: Int, _ d: Int) -> Day? { (1...12).contains(m) && d >= 1 && d <= Day.length(y, m) ? Day(y, m, d) : nil }
    private func dayMonth(_ d: Int, _ m: Int, _ y: Int?) -> Day? {
        if let y { return real(y < 100 ? 2000 + y : y, m, d) }
        return (0..<9).lazy.compactMap { real(today.ymd.y + $0, m, d) }.first { $0 >= today }
    }
    private func nextDayOfMonth(_ day: Int) -> Day? {
        guard (1...31).contains(day) else { return nil }
        return (0..<24).lazy.map { today.adding(months: $0, day: day) }.first { $0.ymd.d == day && $0 >= today }
    }
    private func ordinal(_ i: Int) -> Int? {
        guard let x = w(i), ["st", "nd", "rd", "th"].contains(x.suffix(2)) else { return nil }
        return digits(x.dropLast(2), 2)
    }
    private func plainDay(_ i: Int) -> Int? { ordinal(i) ?? w(i).flatMap { digits($0, 2) } }
    private func year(_ i: Int) -> Int? { w(i).flatMap { $0.count == 4 && $0.hasPrefix("20") ? digits($0, 4) : nil } }
    private func coming(_ d: Int) -> Day { let k = (d - today.weekday + 7) % 7; return today + (k == 0 ? 7 : k) }

    private func date(_ i: Int, _ lead: Bool, _ before: Bool) -> (j: Int, date: Day)? {
        guard let x = w(i), !x.isEmpty else { return nil }
        if x == "day", w(i + 1) == "after" {
            if w(i + 2) == "tomorrow" { return (i + 3, today + 2) }
            return i + 2 >= n || whenAhead(i + 2) ? (i + 2, today + 2) : nil
        }
        if let d = L.num("relativeDays", x) { return (i + 1, today + d) }
        if L.has("nextWords", x), let d = L.num("weekdays", w(i + 1)) { return (i + 2, today + (7 - today.weekday + d)) }
        if L.has("thisWords", x), let d = L.num("weekdays", w(i + 1)) { return (i + 2, coming(d)) }
        if let d = L.num("weekdays", x), !(L.has("riskyWeekdays", x) && !lead && !before && !whenAhead(i + 1)) { return (i + 1, coming(d)) }
        let iso = x.split(separator: "-", omittingEmptySubsequences: false)
        if iso.count == 3, iso[0].count == 4, iso[0].hasPrefix("20"), iso[1].count == 2, iso[2].count == 2,
           let y = digits(iso[0], 4), let m = digits(iso[1], 2), let d = digits(iso[2], 2) { return real(y, m, d).map { (i + 1, $0) } }
        let sl = x.split(separator: "/", omittingEmptySubsequences: false)
        if sl.count == 2 || sl.count == 3, let d = digits(sl[0], 2), let m = digits(sl[1], 2),
           sl.count == 2 || (sl[2].count == 2 && digits(sl[2], 2) != nil) || (sl[2].count == 4 && sl[2].hasPrefix("20") && digits(sl[2], 4) != nil) {
            if !lead, ["1/2", "1/3", "2/3", "1/4", "3/4", "24/7"].contains(x) { return nil }
            return dayMonth(d, m, sl.count == 3 ? Int(sl[2]) : nil).map { (i + 1, $0) }
        }
        if let p = plainDay(i) {
            let k = w(i + 1) == "of" ? i + 2 : i + 1
            if let m = L.num("months", w(k)) { return dayMonth(p, m, year(k + 1)).map { (k + 1 + (year(k + 1) != nil ? 1 : 0), $0) } }
            if L.has("tarikh", w(i + 1)) { return nextDayOfMonth(p).map { (i + 2, $0) } }
            if lead, let o = ordinal(i), !L.has("notHourNext", w(i + 1)) { return nextDayOfMonth(o).map { (i + 1, $0) } }
            return nil
        }
        if let m = L.num("months", x), let p = plainDay(i + 1) { return dayMonth(p, m, year(i + 2)).map { (i + 2 + (year(i + 2) != nil ? 1 : 0), $0) } }
        return nil
    }

    // MARK: Clock times

    private typealias Hit = (j: Int, c: Clocked)

    /// `lead`: 2 after at/by/@/due/deadline, 1 after other prefixes, 0 none.
    private func clock(_ i: Int, _ lead: Int, _ before: Bool) -> Hit? {
        guard let x = w(i), !x.isEmpty else { return nil }
        func mk(_ j: Int, _ h: Int, _ m: Int, _ exact: Bool) -> Hit? {
            guard m <= 59 else { return nil }
            if !exact, let ap = L.name("ampm", w(j)), (1...12).contains(h) { return (j + 1, Clocked(h: h % 12 + (ap == "pm" ? 12 : 0), m: m, exact: true)) }
            guard h <= 23 else { return nil }
            return (j, Clocked(h: h, m: m, exact: exact || h == 0 || h > 12))
        }
        // 6pm, 6:30pm, 6.30, 18:00
        let (hd, r0) = leading(x) { $0.isASCII && $0.isNumber }
        if let h = digits(hd, 2) {
            var rest = r0, m: Int?, sep: Character?
            if let c = rest.first, c == ":" || c == ".", rest.count >= 3, let v = digits(rest.dropFirst().prefix(2), 2), digits(rest.dropFirst().prefix(1), 1) != nil, digits(rest.dropFirst(2).prefix(1), 1) != nil {
                m = v; sep = c; rest = rest.dropFirst(3)
            }
            if ["am", "pm", "a.m", "p.m"].contains(rest) { return (1...12).contains(h) ? mk(i + 1, h % 12 + (rest.first == "p" ? 12 : 0), m ?? 0, true) : nil }
            if rest.isEmpty, let m, let sep {
                let baje = L.has("baje", w(i + 1))
                if sep == ".", !baje, lead == 0, L.name("ampm", w(i + 1)) == nil { return nil }
                return mk(i + (baje ? 2 : 1), h, m, hd.count == 2 && hd.first == "0")
            }
        }
        if x == "noon" || x == "midnight" {
            if lead == 0, !before, i + 1 < n, date(i + 1, false, false) == nil { return nil }
            return x == "noon" ? (i + 1, Clocked(h: 12, m: 0, exact: true)) : (i + 1, Clocked(h: 23, m: 59, exact: true))
        }
        if x == "half" || x == "quarter", w(i + 1) == "past" || (x == "quarter" && w(i + 1) == "to") {
            guard let h = int(i + 2), h > 0, h <= 12 else { return nil }
            let back = w(i + 1) == "to"
            return mk(i + 3, back ? (h == 1 ? 12 : h - 1) : h, x == "half" ? 30 : back ? 45 : 15, false)
        }
        // Hindi: 6 baje, saade 6 baje, dedh baje
        func baje(_ k: Int) -> Bool { L.has("baje", w(k)) }
        if L.has("oneAndHalf", x), baje(i + 1) { return mk(i + 2, 1, 30, false) }
        if L.has("twoAndHalf", x), baje(i + 1) { return mk(i + 2, 2, 30, false) }
        let plus = L.has("plusHalf", x) ? 30 : L.has("plusQuarter", x) ? 15 : L.has("minusQuarter", x) ? -15 : 0
        if plus != 0 {
            guard let h = int(i + 1, hindi: true), h > 0, h <= 12, baje(i + 2) else { return nil }
            return plus > 0 ? mk(i + 3, h, plus, false) : mk(i + 3, h == 1 ? 12 : h - 1, 45, false)
        }
        if let h = int(i, hindi: true), baje(i + 1) || w(i + 1) == "o'clock" { return mk(i + 2, h, 0, false) }
        guard let h = int(i) else { return nil }
        if L.name("ampm", w(i + 1)) != nil { return (1...12).contains(h) ? mk(i + 1, h, 0, false) : nil }
        if let mw = L.num("minuteWords", w(i + 1)), lead > 0 || L.name("ampm", w(i + 2)) != nil { return mk(i + 2, h, mw, false) }
        if lead == 0 || h < 1 || h > 23 || L.has("notHourNext", w(i + 1)) || L.name("units", w(i + 1)) != nil { return nil }
        if lead == 1, i + 1 < n, tk[i].tail.isEmpty, !whenAhead(i + 1) { return nil }
        return mk(i + 1, h, 0, false)
    }

    /// "3 to 4 pm", "3-4pm", "5 se 6 baje": one of the two ends must be a clear time.
    private func range(_ i: Int) -> Hit? {
        var a = clock(i, 0, false)
        let clear = a != nil
        if a == nil {
            guard let h = int(i, hindi: true), h > 0, h <= 12 else { return nil }
            a = (i + 1, Clocked(h: h, m: 0, exact: false))
        }
        guard let a, let link = w(a.j), ["to", "-", "\u{2013}"].contains(link) || L.has("se", link) else { return nil }
        var b = clock(a.j + 1, 0, false)
        if b == nil, clear, let h = int(a.j + 1), (1...12).contains(h), L.name("units", w(a.j + 2)) == nil, !L.has("notHourNext", w(a.j + 2)) {
            b = (a.j + 2, Clocked(h: h, m: 0, exact: false))
        }
        guard let b else { return nil }
        return (b.j, Clocked(h: a.c.h, m: a.c.m, exact: a.c.exact, to: (b.c.h, b.c.m, b.c.exact)))
    }

    private func whenAhead(_ i: Int) -> Bool {
        guard i < n else { return false }
        if w(i) == "at" || w(i) == "@" { return clock(i + 1, 2, false) != nil }
        return L.name("dayparts", w(i)) != nil || w(i) == "tonight" || clock(i, 0, false) != nil || L.has("deadlineSuffix", w(i))
            || (!L.has("riskyWeekdays", w(i)) && date(i, false, false) != nil)
    }

    // MARK: One date, time or part of the day, with the words around it

    private func when(_ i: Int, _ prev: Found?) -> Found? {
        let before = prev?.j == i
        var k = i, role: Bool?, lead = 0, any = false
        if L.has("deadlinePrefix", w(k)) || L.has("startPrefix", w(k)) {
            let word = w(k)
            role = L.has("deadlinePrefix", word) ? true : word == "from" || word == "starting" ? false : nil
            lead = L.has("openHourPrefix", word) ? 2 : word == "on" || word == "for" ? 0 : 1
            any = true
            k += 1
            while L.has("afterPrefix", w(k)) { if L.has("openHourPrefix", w(k)) { lead = 2 }; k += 1 }
        } else if w(k) == "the", w(k + 1) == "day", w(k + 2) == "after" { k += 1 }
        var hit = relative(w(i) == "after" ? i : k)
        if hit == nil, let r = range(k) { hit = Found(j: r.j, clock: r.c) }
        if hit == nil, let d = date(k, any, before && prev?.clock != nil) { hit = Found(j: d.j, date: d.date) }
        if hit == nil, let c = clock(k, lead, before) { hit = Found(j: c.j, clock: c.c) }
        if hit == nil, w(k) == "tonight" { hit = Found(j: k + 1, date: today, part: "night") }
        if hit == nil { hit = daypart(k, any, before) }
        guard var hit else { return nil }
        var j = hit.j
        let plain = role
        if L.has("deadlineSuffix", w(j)) { role = true; j += 1 }
        else if L.has("se", w(j)) { j += 1; if L.has("before", w(j)) { role = true; j += 1 } }
        else if L.has("ke", w(j)), L.has("liye", w(j + 1)) { j += 2 }
        else if L.has("particles", w(j)) { j += 1; if L.has("deadlineSuffix", w(j)) { role = true; j += 1 } }
        if hit.clock?.to != nil { role = plain } // "6 se 8 baje tak" is a range, not a deadline
        hit.i = i
        hit.j = j
        hit.deadline = role
        hit.prefixed = plain != nil
        hit.suffixed = role != plain
        return hit
    }

    private func daypart(_ k: Int, _ any: Bool, _ before: Bool) -> Found? {
        if w(k) == "this", let p = L.name("dayparts", w(k + 1)) { return Found(j: k + 2, date: today, part: p) }
        if w(k) == "in", w(k + 1) == "the", let p = L.name("dayparts", w(k + 2)) { return Found(j: k + 3, part: p) }
        guard let part = L.name("dayparts", w(k)) else { return nil }
        var a = k + 1
        let particle = L.has("particles", w(a)) && !["ka", "ke", "ki", "का", "के", "की"].contains(w(a)!)
        if particle { a += 1 }
        let follows = w(a) == "at" || w(a) == "@" ? clock(a + 1, 2, true) : clock(a, 0, true)
        return any || before || particle || follows != nil || L.has("deadlineSuffix", w(a)) ? Found(j: k + 1, part: part) : nil
    }

    // MARK: Repeats

    private func days(_ i: Int) -> (j: Int, days: [Int])? { // "mon, wed and fri"
        var list: Set<Int> = [], j = i
        while let d = L.num("weekdays", w(j)) {
            list.insert(d)
            j += 1
            if L.num("weekdays", w(j)) != nil { continue }
            if L.has("and", w(j)), L.num("weekdays", w(j + 1)) != nil { j += 1 }
        }
        return list.isEmpty ? nil : (j, list.sorted())
    }

    private func onTail(_ hit: Found) -> Found { // "every month on 1", "weekly on monday"
        var j = hit.j, out = hit
        if w(j) == "on" { j += 1; if w(j) == "the" { j += 1 } }
        if hit.rule!.every == .month, let day = plainDay(j), (1...31).contains(day), j > hit.j || L.has("tarikh", w(j + 1)) {
            out.j = j + 1 + (L.has("tarikh", w(j + 1)) ? 1 : 0)
            out.rule!.day = day
        } else if hit.rule!.every == .week, j > hit.j, let d = days(j) {
            out.j = d.j
            out.rule!.days = d.days
        }
        return out
    }

    private func rule(_ i: Int) -> Found? {
        var hit: Found?
        if L.has("dailyWords", w(i)) { hit = Found(j: i + 1, rule: Repeat(.day)) }
        else if w(i) == "on", w(i + 1) == "weekdays" { hit = Found(j: i + 2, rule: Repeat(.weekday)) }
        else if L.has("every", w(i)) {
            var k = i + 1, q = 1
            if w(k) == "other" { q = 2; k += 1 }
            else if let v = int(k, hindi: true), v > 0, L.name("units", w(k + 1)) != nil { q = v; k += 1 }
            let unit = L.name("units", w(k)).flatMap { ["day", "week", "month"].contains($0) ? Repeat.Every(rawValue: $0) : nil }
            if let unit { hit = onTail(Found(j: k + 1, rule: Repeat(unit, n: q))) }
            else if L.has("dailyWords", w(k)) { hit = Found(j: k + 1, rule: Repeat(.day)) }
            else if w(k) == "weekday" || w(k) == "weekdays" { hit = Found(j: k + 1, rule: Repeat(.weekday)) }
            else if let list = days(k) { hit = Found(j: list.j, rule: Repeat(.week, n: q, days: list.days)) }
            else if q == 1, let p = L.name("dayparts", w(k)) { hit = Found(j: k + 1, part: p, rule: Repeat(.day)) }
        }
        if let h = hit, L.has("particles", w(h.j)) { hit!.j += 1 }
        hit?.kind = .rule
        hit?.i = i
        return hit
    }

    // MARK: The two passes

    func find() -> [Found] {
        var items: [Found] = []
        var used = [Bool](repeating: false, count: n)
        func add(_ x: Found) { items.append(x); for k in x.i..<min(x.j, n) { used[k] = true } }
        func once(_ k: Found.Kind) -> Bool { !items.contains { $0.kind == k } }
        var prev: Found?
        var i = 0
        while i < n {
            var item: Found?
            if let x = w(i), !x.isEmpty {
                if x == "!" { item = Found(kind: .prio, i: i, j: i + 1) }
                else if x.first == "#", x.dropFirst().contains(where: { !($0.isASCII && $0.isNumber) }), once(.list) { item = Found(kind: .list, i: i, j: i + 1) }
                if item == nil, once(.rule) { item = rule(i) }
                if item == nil { item = when(i, prev) }
                if item == nil, once(.duration), !L.has("every", w(i - 1)), let len = length(i + (x == "for" ? 1 : 0)),
                   !["before", "early", "late"].contains(w(len.j) ?? ""), !L.has("before", w(len.j)) {
                    var j = len.j
                    if L.has("ke", w(j)), L.has("liye", w(j + 1)) { j += 2 } else if L.has("deadlineSuffix", w(j)) { j += 1 }
                    item = Found(kind: .duration, i: i, j: j, min: len.min)
                }
                if item == nil, L.priorityPhrases.contains(where: { $0[0] == x && $0[1] == w(i + 1) }) { item = Found(kind: .prio, i: i, j: i + 2) }
            }
            if let item { add(item); i = item.j; prev = item.kind == .when || item.kind == .rule ? item : nil } else { i += 1; prev = nil }
        }

        // Words that only count in the right place.
        func free(_ a: Int, _ b: Int) -> Bool { a >= b || !(a..<b).contains { !used[$0] && w($0) != "" } }
        var again = true
        while again {
            again = false
            for i in 0..<n {
                guard !used[i], let x = w(i), !x.isEmpty else { continue }
                var j = i + 1
                let touching = (i > 0 && used[i - 1]) || (j < n && used[j])
                if let (every, q) = L.quietRepeats[x], once(.rule) {
                    let hit = onTail(Found(kind: .rule, i: i, j: j, rule: Repeat(Repeat.Every(rawValue: every)!, n: q)))
                    if free(hit.j, n) || touching || hit.j > j { add(hit); again = true }
                } else if L.has("priority", x), !L.has("not", w(i - 1)) {
                    if L.has("hai", w(j)), free(j + 1, n) { j += 1 }
                    if free(0, i) || free(j, n) || touching { add(Found(kind: .prio, i: i, j: j)); again = true }
                } else if x == "high", !L.has("not", w(i - 1)) {
                    if free(j, n) || used[j] || (!tk[i].tail.isEmpty && free(0, i)) { add(Found(kind: .prio, i: i, j: j)); again = true }
                }
            }
        }
        return items.sorted { $0.i < $1.i }
    }
}
