import Foundation
import GroveCore
import Network
import SQLite3

/// Damaged files, odd input and actions on tasks that are gone. None of it may cost a task or stop the app.
@MainActor func safetyChecks() throws {
    func sql(_ file: URL, _ s: String) {
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        check(sqlite3_exec(db, s, nil, nil, nil) == SQLITE_OK, "test setup: \(s)")
        sqlite3_close(db)
    }
    func rows(_ file: URL, _ q: String) -> [String] {
        var db: OpaquePointer?, p: OpaquePointer?, out: [String] = []
        sqlite3_open(file.path, &db)
        sqlite3_prepare_v2(db, q, -1, &p, nil)
        while sqlite3_step(p) == SQLITE_ROW { out.append(String(cString: sqlite3_column_text(p, 0))) }
        sqlite3_finalize(p)
        sqlite3_close(db)
        return out
    }
    let t = "1766800000001-0000-bbbbbbbb"
    func record(_ id: String) -> JSON { ["id": .string(id), "type": "task", "f": ["title": ["v": "Odd", "t": .string(t), "b": ""]]] }

    // One unreadable row.
    var (s, dir): (Store?, URL) = try { let x = try tempStore(); return (x.0, x.1) }()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("grove.sqlite")
    _ = s!.add([Draft(title: "One"), Draft(title: "Two")])
    let good = s!.items.first { $0.title == "Two" }!.id, bad = s!.items.first { $0.title == "One" }!.id
    s = nil
    sql(file, "UPDATE items SET json = '{oops' WHERE id = '\(bad)'")
    s = try? Store(folder: dir)
    check(s?.items.map(\.id) == [good], "one unreadable row is skipped, the rest open")

    // Actions on tasks that no longer exist.
    if let s {
        _ = s.snooze("gone")
        _ = s.reopen("gone")
        _ = s.reorder(["gone"])
        check(s.records["gone"] == nil, "nothing is created for a task that is gone")
        let n = s.items.count
        _ = s.delete(good)
        _ = s.snooze(good)
        check(s.items.count == n - 1 && s.records[good]!["snooze"].isNull, "a deleted task is not snoozed")
    }

    // Ids from outside.
    for id in ["a\u{0}b", "a\nb", "\u{7F}", "a\u{85}", "", String(repeating: "x", count: 301)] {
        check(Record(untrusted: record(id)) == nil, "id refused: \(id.debugDescription.prefix(30))")
    }
    check(Record(untrusted: record("series:2026-12-28/step-1")) != nil, "an ordinary id is accepted")

    // The unreadable row is still in the file, also after the phone brought a good copy.
    s = nil
    s = try Store(folder: dir)
    _ = s!.answer(since: "", records: [Record(untrusted: ["id": .string(bad), "type": "task", "f": ["title": ["v": "One", "t": .string(t), "b": ""]]])!])
    check(s!.item(bad)?.title == "One", "a good copy from the phone replaces it")
    s = nil
    check(rows(file, "SELECT json FROM unreadable") == ["{oops"], "the unreadable text is kept")

    // Backups: one a day, seven kept.
    s = try Store(folder: dir)
    let day = Day("2026-12-20")!
    for i in 0..<10 { s!.backUp(day + i); s!.backUp(day + i) }
    let names = try FileManager.default.contentsOfDirectory(atPath: s!.backupFolder.path).sorted()
    check(names == (3..<10).map { "\(day + $0).json.gz" }, "seven daily backups, got \(names)")
    let epoch = s!.epoch, had = s!.records

    // A damaged file.
    s = nil
    for junk in [Data("this is not a database at all, only some text that is long enough".utf8), Data(repeating: 0xAB, count: 9000)] {
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + end) }
        try junk.write(to: file)
        s = try? Store(folder: dir)
        check(s?.records == had, "a damaged file: the newest backup opens")
        check(s?.notice?.contains("Damaged") == true && s?.epoch != epoch, "it says where the damaged file is, and phones start over")
        s = nil
    }
    let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("Damaged") }
    check(!kept.isEmpty && kept.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0 + "/grove.sqlite").path) }, "the damaged file is kept")
    s = try? Store(folder: dir)
    check(s?.notice == nil && s?.records == had, "the next start is quiet")
    s = nil
    // Damage in the middle: pages overwritten behind an intact header.
    var bytes = try Data(contentsOf: file)
    if bytes.count > 12_000 { bytes.replaceSubrange(4096..<12_000, with: Data(repeating: 0xFF, count: 12_000 - 4096)) }
    try bytes.write(to: file)
    s = try? Store(folder: dir)
    check(s?.records == had, "damage in the middle of the file")
    s = nil

    // A file from a newer Grove is refused and stays as it was.
    sql(file, "PRAGMA wal_checkpoint(TRUNCATE); PRAGMA user_version = 99")
    let was = try Data(contentsOf: file)
    do { _ = try Store(folder: dir); check(false, "a newer file must be refused") } catch { check(error is Store.Newer && error.localizedDescription.contains("newer version"), "a newer file is refused politely") }
    check(try Data(contentsOf: file) == was, "and not changed")

    // Alerts.
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func alert(_ id: String, _ after: Double, _ title: String = "x") -> Alert { Alert(id: id, task: id, at: now.addingTimeInterval(after), title: title, body: "") }
    let have = Dictionary(uniqueKeysWithValues: [alert("due", -0.05), alert("same", 600), alert("done", 600), alert("moved", 600)].map { ($0.id, $0) })
    let c = Alerts.change(from: have, to: [alert("same", 600), alert("moved", 900), alert("new", 60)], now: now)
    check(c.remove == ["done"], "only a future alert that left the plan is taken back, got \(c.remove)")
    check(c.add.map(\.id) == ["moved", "new"], "only what changed is handed over")

    // Network trouble in plain words.
    for e in [NWError.posix(.ENETDOWN), .posix(.EPERM), .posix(.EINVAL), .dns(-65570), .dns(-65563)] {
        let text = SyncServer.plain(e)
        check(text.hasSuffix(".") && !text.contains("error") && !text.contains("65") && text.count > 40, "plain words: \(text)")
    }
    check(SyncServer.plain(.dns(-65570)).contains("System Settings"), "a refusal says where to allow it")
}

/// Grove's folder must stay small. Prints what it measures.
@MainActor func sizeChecks() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("grove-check-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    func size(_ d: URL) -> Int {
        let all = FileManager.default.enumerator(at: d, includingPropertiesForKeys: [.fileSizeKey])!.compactMap { $0 as? URL }
        return all.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    var s: Store? = try Store(folder: dir)
    let day = Day("2026-12-01")!, now = Date(timeIntervalSince1970: 1_796_000_000)
    var ids: [String] = []
    for n in 0..<1000 {
        var d = Draft(title: "Task number \(n) with an ordinary title"); d.deadline = Stamp(day: day + n % 60, minute: 600)
        if n % 3 == 0 { d.color = .red }; if n % 5 == 0 { d.notes = "A line of notes about it." }
        ids += s!.add([d], now: now).ids
    }
    for id in ids.prefix(800) { _ = s!.complete(id, now: now) }
    let wal = (try? FileManager.default.attributesOfItem(atPath: dir.path + "/grove.sqlite-wal")[.size] as? Int) ?? 0
    check(wal < 900_000, "the write-ahead file stays small during 1800 changes, got \(wal)")
    for i in 0..<9 { s!.backUp(day + i) }
    let want = s!.records, open = size(dir), backups = size(s!.backupFolder)
    s!.tidy(); s = nil
    let closed = size(dir)
    print("  1000 tasks: \(closed / 1024) KB in all, \(backups / 1024) KB of it seven backups (\(open / 1024) KB before tidying)")
    check(closed < 2_500_000 && backups < 600_000, "1000 tasks fit in 2.5 MB with seven backups")
    s = try Store(folder: dir)
    let newest = s!.backupFolder.appendingPathComponent("\(day + 8).json.gz")
    let other = try Store(folder: dir.appendingPathComponent("b"))
    check(try other.importJSON(Data(contentsOf: newest)) == want.count && other.records == want, "a compressed backup imports")
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip"); p.arguments = ["-t", newest.path]
    try p.run(); p.waitUntilExit()
    check(p.terminationStatus == 0, "and any other tool can open it")
    var bad = try Data(contentsOf: newest); bad[bad.count / 2] ^= 0xFF
    check((try? other.importJSON(bad)) == nil && other.records == want, "a damaged one is refused")
    s!.eraseAll()
    s = nil
    check(((try? FileManager.default.attributesOfItem(atPath: dir.path + "/grove.sqlite")[.size] as? Int) ?? 0) < 60_000, "erasing gives the space back")
}
