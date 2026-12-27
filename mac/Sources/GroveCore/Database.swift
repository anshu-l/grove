import Foundation
import SQLite3

/// The few SQLite calls Grove needs.
final class Database {
    private var db: OpaquePointer?
    private var cache: [String: OpaquePointer] = [:]

    struct Failure: LocalizedError {
        let errorDescription: String?
        /// The file itself is broken, as opposed to a full disk, a lock or a missing permission.
        var damaged = false
    }
    /// Raised by one when an older Grove could no longer understand the file.
    static let format = 1

    init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(db, 3000)
        // Looked at before anything is written, so a newer file stays exactly as it was.
        guard (try run("PRAGMA user_version").first?.first?.int ?? 0) <= Database.format else { throw Store.Newer() }
        let state = try run("PRAGMA quick_check(1)").first?.first?.string
        guard state == "ok" else { throw Failure(errorDescription: state, damaged: true) }
        try run("PRAGMA user_version = \(Database.format)")
        try run("PRAGMA journal_mode=WAL")
        try run("PRAGMA synchronous=NORMAL")
        // The write-ahead file is folded in after about 400 KB and cut back, so it never grows large.
        try run("PRAGMA wal_autocheckpoint=100")
        try run("PRAGMA journal_size_limit=409600")
    }

    deinit {
        cache.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(db)
    }

    private func failure() -> Failure {
        let code = sqlite3_errcode(db)
        return Failure(errorDescription: db.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open the task file", damaged: code == SQLITE_CORRUPT || code == SQLITE_NOTADB)
    }

    @discardableResult
    func run(_ sql: String, _ args: [JSON] = []) throws -> [[JSON]] {
        let s: OpaquePointer
        if let c = cache[sql] { s = c } else {
            var p: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &p, nil) == SQLITE_OK, let p else { throw failure() }
            cache[sql] = p
            s = p
        }
        defer { sqlite3_reset(s); sqlite3_clear_bindings(s) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .null: sqlite3_bind_null(s, n)
            case .number(let d): d == d.rounded() ? sqlite3_bind_int64(s, n, Int64(d)) : sqlite3_bind_double(s, n, d)
            default: sqlite3_bind_text(s, n, a.string ?? a.text, -1, transient)
            }
        }
        var rows: [[JSON]] = []
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(s)).map { c in
                    switch sqlite3_column_type(s, c) {
                    case SQLITE_NULL: return .null
                    case SQLITE_INTEGER: return .number(Double(sqlite3_column_int64(s, c)))
                    case SQLITE_FLOAT: return .number(sqlite3_column_double(s, c))
                    default: return .string(String(cString: sqlite3_column_text(s, c)))
                    }
                })
            case SQLITE_DONE: return rows
            default: throw failure()
            }
        }
    }

    /// Folds the write-ahead file into the main one. `shrink` also gives back the space of erased rows.
    func tidy(shrink: Bool = false) {
        if shrink { _ = try? run("VACUUM") }
        _ = try? run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") } catch { _ = try? run("ROLLBACK"); throw error }
    }
}
