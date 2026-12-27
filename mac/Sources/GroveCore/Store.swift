import Foundation

/// All records on this Mac. Every change is saved together with its place in the sync order, then the screen updates.
@MainActor
public final class Store {
    public private(set) var records: [String: Record] = [:]
    public private(set) var conflicts: [String: [Conflict]] = [:]
    /// Raised after every committed change, local or remote.
    public var onChange: () -> Void = {}
    /// Raised when a waiting phone has something new to fetch.
    public var onNews: () -> Void = {}
    /// The last write that failed, in words a person can act on.
    public private(set) var problem: String?
    /// Something about opening that the person should know, once.
    public private(set) var notice: String?
    private let folder: URL

    public struct Newer: LocalizedError {
        public var errorDescription: String? { "These tasks were saved by a newer version of Grove. Nothing was changed. Install the newest Grove to open them." }
    }

    /// `seq`: when this record last changed here. `known`: per field, the stamp the other side is known to have.
    private struct Side { var seq = 0; var known: [String: String] = [:] }
    private var side: [String: Side] = [:]
    /// Counts stored changes. A phone that has seen `epoch:seq` has everything up to there.
    public private(set) var seq = 0
    public private(set) var epoch = ""
    private let db: Database
    private var clock: Clock
    public var nowMs: () -> Int = { Int(Date().timeIntervalSince1970 * 1000) }

    /// `device` and `epoch` are only for checks; normally they are made once and remembered.
    public init(folder: URL, device wanted: String? = nil, epoch wantedEpoch: String? = nil) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent("grove.sqlite")
        var aside: URL?
        do { db = try Database(path: file.path) } catch let e as Database.Failure where e.damaged {
            aside = try Store.setAside(file)
            db = try Database(path: file.path)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try db.run("CREATE TABLE IF NOT EXISTS items(id TEXT PRIMARY KEY, json TEXT NOT NULL, seq INTEGER NOT NULL, known TEXT NOT NULL)")
        try db.run("CREATE TABLE IF NOT EXISTS conflicts(id TEXT, field TEXT, v TEXT, t TEXT, PRIMARY KEY(id, field))")
        try db.run("CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY, v TEXT)")
        try db.run("CREATE TABLE IF NOT EXISTS unreadable(id TEXT, json TEXT, found TEXT, PRIMARY KEY(id, json))")
        let meta = try db.run("SELECT k, v FROM meta")
        let known = Dictionary(meta.compactMap { r in r[0].string.map { ($0, r[1].string ?? "") } }, uniquingKeysWith: { $1 })
        let device = known["device"] ?? wanted ?? String(format: "%08x", UInt32.random(in: 0 ... .max))
        clock = Clock(device: device, last: known["clock"] ?? "")
        if known["device"] == nil { try db.run("INSERT INTO meta VALUES('device', ?)", [.string(device)]) }
        epoch = known["epoch"] ?? wantedEpoch ?? Store.newEpoch()
        if known["epoch"] == nil { try db.run("INSERT INTO meta VALUES('epoch', ?)", [.string(epoch)]) }
        for r in try db.run("SELECT id, json, seq, known FROM items") {
            seq = max(seq, r[2].int ?? 0)
            guard let id = r[0].string, let j = r[1].string, let rec = (try? JSON.parse(Data(j.utf8))).flatMap(Record.init(untrusted:)), rec.id == id else {
                // Kept as it is, in case a person or a later version can read it. The phone may still bring a good copy.
                try db.run("INSERT OR IGNORE INTO unreadable VALUES(?, ?, ?)", [r[0], .string(r[1].string ?? r[1].text), .string(Instant.text(Date()))])
                continue
            }
            records[id] = rec
            let known = (try? JSON.parse(Data((r[3].string ?? "{}").utf8)))?.object ?? [:]
            side[id] = Side(seq: r[2].int ?? 0, known: known.compactMapValues(\.string))
        }
        for r in try db.run("SELECT id, field, v, t FROM conflicts") {
            guard let id = r[0].string, let f = r[1].string, let v = r[2].string else { continue }
            conflicts[id, default: []].append(Conflict(field: f, v: (try? JSON.parse(Data(v.utf8))) ?? .null, t: r[3].string ?? ""))
        }
        if let aside { recover(aside) }
        db.tidy()
    }

    /// Keeps the folder small. Called when Grove quits or the Mac wakes.
    public func tidy() { db.tidy() }

    // MARK: Safety net

    private static func setAside(_ file: URL) throws -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        let name = "Damaged \(f.string(from: Date()))"
        var to = file.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true), n = 2
        while FileManager.default.fileExists(atPath: to.path) { to = file.deletingLastPathComponent().appendingPathComponent("\(name) \(n)", isDirectory: true); n += 1 }
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for end in ["", "-wal", "-shm"] {
            let part = URL(fileURLWithPath: file.path + end)
            if FileManager.default.fileExists(atPath: part.path) { try FileManager.default.moveItem(at: part, to: to.appendingPathComponent(part.lastPathComponent)) }
        }
        return to
    }

    /// Fills the fresh file from the newest backup that can be read. The new epoch makes every phone exchange everything again.
    private func recover(_ aside: URL) {
        var text = "Grove could not read its task file, so it started a new one. The damaged file was kept in \(aside.path)."
        for b in backups.reversed() {
            if let d = try? Data(contentsOf: b), (try? importJSON(d)) != nil {
                text = "Grove could not read its task file, so it opened the backup of \(Store.day(b)!). The damaged file was kept in \(aside.path)."
                break
            }
        }
        notice = text + " If you have paired a phone, it brings back what it has."
    }

    public var backupFolder: URL { folder.appendingPathComponent("Backups", isDirectory: true) }
    /// Oldest first.
    private var backups: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: backupFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { Store.day($0) != nil }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// `2026-12-27.json.gz`, or `.json` as version 1.0 wrote them.
    private static func day(_ u: URL) -> Day? {
        let name = u.lastPathComponent
        return name.hasSuffix(".json") || name.hasSuffix(".json.gz") ? Day(String(name.prefix(while: { $0 != "." }))) : nil
    }
    private var backedUp: (at: TimeInterval, seq: Int)?
    /// One export a day on this Mac, the last seven kept. Settings, Import reads them.
    public func backUp(_ day: Day) {
        let file = backupFolder.appendingPathComponent("\(day).json.gz")
        guard !records.isEmpty else { return }
        let up = ProcessInfo.processInfo.systemUptime
        if FileManager.default.fileExists(atPath: file.path) {
            // Today's copy is brought up to date at most once an hour.
            guard let last = backedUp else { backedUp = (up, seq); return }
            guard last.seq != seq, up - last.at > 3600 else { return }
        }
        backedUp = (up, seq)
        try? FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let packed = try? Gzip.pack(exportJSON(pretty: false)), (try? packed.write(to: file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        db.tidy()
        for old in backups.dropLast(7) { try? FileManager.default.removeItem(at: old) }
    }

    public var device: String { clock.device }

    // MARK: Settings kept beside the tasks

    public func meta(_ k: String) -> String? { (try? db.run("SELECT v FROM meta WHERE k = ?", [.string(k)]))?.first?.first?.string }
    public func setMeta(_ k: String, _ v: String?) {
        guarded { v == nil ? try db.run("DELETE FROM meta WHERE k = ?", [.string(k)]) : try db.run("INSERT OR REPLACE INTO meta VALUES(?, ?)", [.string(k), .of(v)]) }
    }

    @discardableResult
    private func guarded(_ body: () throws -> Void) -> Bool {
        do { try body(); problem = nil; return true } catch { problem = "Could not save: \(error.localizedDescription)"; return false }
    }

    // MARK: Writing

    public struct Change {
        public var id: String, type: String, set: [String: JSON]
        public init(_ id: String, _ type: String = "task", _ set: [String: JSON]) { self.id = id; self.type = type; self.set = set }
    }

    /// Collects one user action. Everything in it is saved in one transaction, or not at all.
    @MainActor
    public final class Edit {
        fileprivate unowned let store: Store
        fileprivate var touched: Set<String> = []
        fileprivate var undo: [Change] = []
        /// One stamp for the whole action, so both devices settle all of it the same way.
        public private(set) lazy var stamp: String = store.clock.next(store.nowMs())
        fileprivate init(_ s: Store, _ given: String?) { store = s; if let given { s.clock.see(given); stamp = given } }

        /// Write plain values. Values that are already there are left alone.
        public func set(_ id: String, _ type: String = "task", _ values: [String: JSON]) {
            let old = store.records[id]
            var r = old ?? Record(id: id, type: type)
            var back: [String: JSON] = [:]
            for (name, v) in values where old == nil || r[name] != v {
                back[name] = r[name]
                r.set(name, v, stamp, dirty: old?.f[name].map { $0.t != store.side[id]?.known[name] } ?? false)
                store.conflicts[id]?.removeAll { $0.field == name }
            }
            guard old == nil || !back.isEmpty else { return }
            // A record cannot be un-made, only marked deleted, so an undone add stays gone on both devices.
            finish(r, undo: old == nil ? ["deleted": true] : back)
        }

        /// Store a record whose stamps were computed elsewhere (the next occurrence of a repeat).
        public func put(_ r: Record) {
            let was = store.records[r.id]
            guard was != r else { return }
            finish(r, undo: ["deleted": .bool(was.map { $0["deleted"].bool == true } ?? true)])
        }

        private func finish(_ r: Record, undo back: [String: JSON]) {
            store.records[r.id] = r
            store.seq += 1
            store.side[r.id, default: Side()].seq = store.seq
            touched.insert(r.id)
            undo.insert(Change(r.id, r.type, back), at: 0)
        }
    }

    /// Returns the changes that put everything back, for Undo. Empty if nothing changed or saving failed.
    @discardableResult
    public func edit(stamp: String? = nil, _ body: (Edit) -> Void) -> [Change] {
        let before = saved
        let e = Edit(self, stamp)
        body(e)
        guard !e.touched.isEmpty else { return [] }
        guard save(e.touched) else { saved = before; onChange(); return [] }
        onChange()
        onNews()
        return e.undo
    }

    @discardableResult
    public func write(_ changes: [Change]) -> [Change] {
        edit { e in for c in changes { e.set(c.id, c.type, c.set) } }
    }

    private var saved: ([String: Record], [String: Side], [String: [Conflict]], Clock, Int, String) {
        get { (records, side, conflicts, clock, seq, epoch) }
        set { (records, side, conflicts, clock, seq, epoch) = newValue }
    }
    static func newEpoch() -> String { String(UUID().uuidString.lowercased().prefix(8)) }

    private func save(_ ids: Set<String>) -> Bool {
        guarded {
            try db.transaction {
                for id in ids {
                    guard let r = records[id], let s = side[id] else { continue }
                    try db.run("INSERT OR REPLACE INTO items VALUES(?, ?, ?, ?)",
                               [.string(id), .string(r.json.text), .of(s.seq), .string(JSON.object(s.known.mapValues(JSON.string)).text)])
                    try db.run("DELETE FROM conflicts WHERE id = ?", [.string(id)])
                    for c in conflicts[id] ?? [] {
                        try db.run("INSERT INTO conflicts VALUES(?, ?, ?, ?)", [.string(id), .string(c.field), .string(c.v.text), .string(c.t)])
                    }
                }
                try db.run("INSERT OR REPLACE INTO meta VALUES('clock', ?)", [.string(clock.last)])
                try db.run("INSERT OR REPLACE INTO meta VALUES('epoch', ?)", [.string(epoch)])
            }
        }
    }

    public func dismissConflict(_ id: String, _ field: String) {
        conflicts[id]?.removeAll { $0.field == field }
        _ = save([id])
        onChange()
    }

    // MARK: Sync side. The rules are in core/fixtures/README.md, sync.json.

    public struct Reply: Sendable { public var records: [Record]; public var cursor: String; public var more: Bool; public var changed: Bool }
    public static let page = 200, pageBytes = 1_000_000

    /// Where a phone is in this store, or 0 when it must get everything.
    public func position(_ since: String) -> Int {
        guard let c = since.lastIndex(of: ":"), since[..<c] == epoch, since.utf8.count < 40, let n = Int(since[since.index(after: c)...]), n >= 0 else { return 0 }
        return n
    }
    /// Nothing to say, so the call may be held.
    public func quiet(_ since: String) -> Bool { since.hasPrefix(epoch + ":") && position(since) == seq }
    /// Records changed after this place.
    public func waiting(after since: String) -> Int { let n = position(since); return side.values.reduce(0) { $0 + ($1.seq > n ? 1 : 0) } }

    /// Merge what a phone sent and collect what it lacks, in one transaction. Nil if it could not be saved.
    public func answer(since: String, records incoming: [Record], nextEpoch: String? = nil) -> Reply? {
        let before = saved
        var touched: Set<String> = [], changed = false
        if since.hasPrefix(epoch + ":"), position(since) > seq { epoch = nextEpoch ?? Store.newEpoch() } // this store went back in time
        let from = position(since)
        var got: [String: Record] = [:]
        for r in incoming.prefix(Store.page) {
            got[r.id] = r
            if take(r) { changed = true }
            touched.insert(r.id)
        }
        let waiting = side.filter { $0.value.seq > from }.sorted { $0.value.seq < $1.value.seq }
        var out: [Record] = [], last = from, count = 0, bytes = 0
        for (id, s) in waiting {
            guard let r = records[id], count < Store.page else { break }
            let size = r.json.data().count + 1
            if count > 0, bytes + size > Store.pageBytes { break }
            (bytes, count, last) = (bytes + size, count + 1, s.seq)
            if got[id] == r { continue } // no echo
            out.append(r)
            side[id]!.known = r.f.mapValues(\.t)
            touched.insert(id)
        }
        let more = count < waiting.count
        guard touched.isEmpty && before.5 == epoch || save(touched) else { saved = before; return nil }
        if changed { onChange() }
        return Reply(records: out, cursor: "\(epoch):\(more ? last : seq)", more: more, changed: changed)
    }

    /// Merge one record from the other side. True if anything stored changed.
    private func take(_ theirs: Record) -> Bool {
        var s = side[theirs.id] ?? Side()
        let ours = records[theirs.id]
        var merged = theirs, notes: [Conflict] = conflicts[theirs.id] ?? []
        if let ours {
            let m = Merge.merge(ours, theirs, dirty: Set(ours.f.filter { s.known[$0.key] != $0.value.t }.keys))
            merged = m.record
            for c in m.conflicts { notes.removeAll { $0.field == c.field }; notes.append(c) }
        }
        for (name, x) in theirs.f { s.known[name] = x.t; clock.see(x.t) }
        notes.removeAll { $0.v == merged[$0.field] }
        conflicts[theirs.id] = notes.isEmpty ? nil : notes
        let changed = merged != ours
        if changed { records[theirs.id] = merged; seq += 1; s.seq = seq }
        side[theirs.id] = s
        return changed
    }

    /// Removes every task on this Mac. The caller must also end the pairing, or a phone would bring them back.
    public func eraseAll() {
        guard guarded({ try db.transaction { try db.run("DELETE FROM items"); try db.run("DELETE FROM conflicts") } }) else { return onChange() }
        (records, side, conflicts, seq, epoch) = ([:], [:], [:], 0, Store.newEpoch())
        setMeta("epoch", epoch)
        db.tidy(shrink: true)
        onChange()
    }

    // MARK: Moving data

    public func exportJSON(pretty: Bool = true) -> Data {
        JSON.object(["app": "grove", "version": 1, "records": .array(records.values.sorted { $0.id < $1.id }.map(\.json))]).data(pretty: pretty)
    }

    /// Merges an export or a backup into what is here. Returns the number of records read.
    public func importJSON(_ data: Data) throws -> Int {
        guard let list = try JSON.parse(Gzip.unpack(data))["records"].array else { throw CocoaError(.fileReadCorruptFile) }
        let recs = list.compactMap(Record.init(untrusted:))
        guard recs.count == list.count else { throw CocoaError(.fileReadCorruptFile) }
        let before = saved
        var touched: Set<String> = []
        for r in recs {
            for x in r.f.values { clock.see(x.t) }
            let merged = records[r.id].map { Merge.merge($0, r).record } ?? r
            if merged == records[r.id] { continue }
            records[r.id] = merged
            seq += 1
            side[r.id, default: Side()].seq = seq
            touched.insert(r.id)
        }
        guard save(touched) else { saved = before; throw CocoaError(.fileWriteUnknown) }
        onChange()
        onNews()
        return recs.count
    }
}
