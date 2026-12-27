import Foundation

public struct Field: Equatable, Sendable {
    public var v: JSON
    public var t: String
    public var b: String
    public init(v: JSON, t: String, b: String = "") { self.v = v; self.t = t; self.b = b }
}

public struct Record: Equatable, Sendable {
    public var id: String
    public var type: String
    public var f: [String: Field]

    public init(id: String, type: String, f: [String: Field] = [:]) { self.id = id; self.type = type; self.f = f }

    public init?(_ j: JSON) {
        guard let id = j["id"].string, !id.isEmpty, let type = j["type"].string, let raw = j["f"].object else { return nil }
        self.id = id
        self.type = type
        f = [:]
        for (name, x) in raw {
            guard let t = x["t"].string else { continue }
            f[name] = Field(v: x["v"], t: t, b: x["b"].string ?? "")
        }
    }

    /// Stricter reading for records that arrive from outside: every stamp must be a real one.
    public init?(untrusted j: JSON) {
        guard let raw = j["f"].object, raw.count <= 64, let id = j["id"].string, (1...300).contains(id.utf16.count),
              !id.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }), (j["type"].string?.utf16.count ?? 0) <= 100,
              raw.values.allSatisfy({ $0["t"].string.map(Clock.valid) == true && ($0["b"].string.map { $0.isEmpty || Clock.valid($0) } == true) }) else { return nil }
        self.init(j)
    }

    public var json: JSON {
        ["id": .string(id), "type": .string(type),
         "f": .object(f.mapValues { ["v": $0.v, "t": .string($0.t), "b": .string($0.b)] })]
    }

    public subscript(_ name: String) -> JSON { f[name]?.v ?? .null }

    /// A local write. Several edits before the other device has seen one keep the first `b`.
    public mutating func set(_ name: String, _ v: JSON, _ t: String, dirty: Bool) {
        let old = f[name]
        f[name] = Field(v: v, t: t, b: old.map { dirty ? $0.b : $0.t } ?? "")
    }
}

/// The value that lost a real disagreement. It stays on this device until someone looks at it.
public struct Conflict: Equatable, Sendable {
    public var field: String
    public var v: JSON
    public var t: String
    public init(field: String, v: JSON, t: String) { self.field = field; self.v = v; self.t = t }
}

public enum Merge {
    public static let watched: Set<String> = ["title", "notes", "start", "deadline"]

    /// The later write wins. If two writes share a stamp but differ, every device picks the same one.
    public static func newer(_ a: Field, _ b: Field) -> Field {
        if a.t != b.t { return a.t > b.t ? a : b }
        if a.v != b.v {
            let x = plain(a.v).unicodeScalars, y = plain(b.v).unicodeScalars
            return x.lexicographicallyPrecedes(y) ? b : a
        }
        return a.b >= b.b ? a : b
    }
    private static func plain(_ v: JSON) -> String { v.isNull ? "" : v.string ?? v.text }

    /// `dirty`: names of our fields the other side is not known to have. A losing value is reported when the
    /// winner was written without having seen it.
    public static func merge(_ ours: Record, _ theirs: Record, dirty: Set<String> = []) -> (record: Record, conflicts: [Conflict]) {
        var out = ours
        var conflicts: [Conflict] = []
        for (name, b) in theirs.f {
            guard let a = ours.f[name] else { out.f[name] = b; continue }
            let win = newer(a, b)
            let oursLost = win != a
            let lose = oursLost ? a : b
            out.f[name] = win
            guard watched.contains(name), a.v != b.v, a.t.suffix(8) != b.t.suffix(8) else { continue } // one author knew its own earlier edit
            // A copy made for the next occurrence was not typed, so it says nothing about the edits it replaces.
            let unseen = win.b == win.t ? lose.b != lose.t : win.b < lose.t
            if unseen || (oursLost && dirty.contains(name) && a.b != b.t && b.b != a.t) {
                conflicts.append(Conflict(field: name, v: lose.v, t: lose.t))
            }
        }
        return (out, conflicts.sorted { $0.field < $1.field })
    }
}

/// Hybrid logical clock: `1735389720000-0000-a1b2c3d4`, compared as text.
public struct Clock: Sendable {
    public let device: String
    public private(set) var last: String
    public init(device: String, last: String = "") { self.device = device; self.last = last }

    /// 13 digits, 4 hex, 8 hex. Stamps past the year 2200 are refused: one of them would freeze every clock.
    public static func valid(_ s: String) -> Bool {
        let u = Array(s.utf8)
        func hex(_ r: Range<Int>) -> Bool { u[r].allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
        return u.count == 27 && u[13] == 45 && u[18] == 45 && u[0..<13].allSatisfy { (48...57).contains($0) } && u[0] < 56 && hex(14..<18) && hex(19..<27)
    }

    static func parts(_ s: String) -> (ms: Int, n: Int)? {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count >= 3, let ms = Int(p[0]), let n = Int(p[1], radix: 16) else { return nil }
        return (ms, n)
    }

    static func format(_ ms: Int, _ n: Int, _ device: String) -> String {
        String(format: "%013ld-%04x-", ms, n) + device
    }

    public mutating func next(_ nowMs: Int) -> String {
        let l = Clock.parts(last) ?? (0, 0)
        if nowMs > l.ms { last = Clock.format(nowMs, 0, device) }
        else if l.n < 0xFFFF { last = Clock.format(l.ms, l.n + 1, device) }
        else { last = Clock.format(l.ms + 1, 0, device) }
        return last
    }

    /// Remember a time seen from the other device, so our next write is later than it.
    public mutating func see(_ t: String) {
        guard let p = Clock.parts(t) else { return }
        let l = Clock.parts(last) ?? (0, -1)
        if (p.ms, p.n) > (l.ms, l.n) { last = Clock.format(p.ms, p.n, device) }
    }
}
