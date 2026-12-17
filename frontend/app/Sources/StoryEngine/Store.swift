import Foundation
import SQLite3

/// A photo's decision at a step: one row of the decisions table.
struct DecisionRow {
    var photoID, step, decision, how, folder, file, scanID, scorer: String
    var ratioUsed, score, median, x: Double
    var setIndex, setSize: Int?; var setTop: Bool?; var ts: Int64
}

struct ReviewRow { var scanID, folder, scorer: String; var ratioUsed: Double; var startedTS: Int64 }

enum StoreError: Error, LocalizedError, CustomStringConvertible {
    case open(String), write(String), busy
    var errorDescription: String? {
        var reason = switch self { case .open(let r), .write(let r): r; case .busy: "the decisions file is busy" }
        if reason.hasSuffix(".") { reason.removeLast() }   // SQLite's own often ends in one
        return "Couldn't save your decisions: \(reason). It retries at the next step."
    }
    var description: String { errorDescription! }
}

/// The decisions store, a SQLite file (system SQLite3): one connection, its inserts prepared once and reused, one transaction
/// per batch. FULLMUTEX keeps the connection itself safe, but a batch is several calls: use a store from one serial queue.
final class DecisionStore {
    /// An embedding's size: 1,024 float32s.
    static let embeddingBytes = 4096
    static let corruptCopy = "Your decisions file was damaged, so a new one was started. The old one is kept beside it."
    /// Set once, when a damaged file was renamed aside at open.
    private(set) var corruptNotice: String?
    /// Checks only: `write` throws `.write("test failure")` inside its transaction after this many decision rows.
    var failAfterRows: Int?
    /// Checks only (`--store-crash-child`): runs inside `write`'s transaction, just before its COMMIT.
    var beforeCommit: (() -> Void)?

    private var db: OpaquePointer?
    private var putDecision: OpaquePointer?, putEmbedding: OpaquePointer?, putReview: OpaquePointer?, dropStep: OpaquePointer?

    private static let schema = """
        CREATE TABLE IF NOT EXISTS decisions(
          photo_id TEXT NOT NULL, step TEXT NOT NULL, decision TEXT NOT NULL, how TEXT NOT NULL,
          folder TEXT NOT NULL, file TEXT NOT NULL, scan_id TEXT NOT NULL, scorer TEXT NOT NULL,
          ratio_used REAL NOT NULL, score REAL NOT NULL, median REAL NOT NULL, x REAL NOT NULL,
          set_index INTEGER, set_size INTEGER, set_top INTEGER, ts INTEGER NOT NULL,
          PRIMARY KEY(photo_id, step)) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS decisions_scorer_step ON decisions(scorer, step);
        CREATE TABLE IF NOT EXISTS embeddings(
          photo_id TEXT NOT NULL, scorer TEXT NOT NULL, vec BLOB NOT NULL,
          PRIMARY KEY(photo_id, scorer)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS reviews(
          scan_id TEXT PRIMARY KEY, folder TEXT NOT NULL, scorer TEXT NOT NULL, ratio_used REAL NOT NULL,
          started_ts INTEGER NOT NULL, finished_ts INTEGER, fitted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
        PRAGMA user_version=1;
        """

    /// Opens (creating its folder and file if missing). A file SQLite reports damaged is renamed aside with its -wal and
    /// -shm, and a fresh one started; any other open failure throws and moves nothing.
    init(url: URL, busyMillis: Int32 = 5000) throws(StoreError) {
        do { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        catch { throw .open(error.localizedDescription) }
        try open(url, busyMillis)
        let q = query("PRAGMA quick_check", limit: 1)
        if q.rows.first?.first != "ok" {
            let code = q.rc & 0xff
            guard code == SQLITE_ROW || code == SQLITE_CORRUPT || code == SQLITE_NOTADB else { throw fail(q.rc, StoreError.open) }
            try setAside(url)
            try open(url, busyMillis)
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL", StoreError.open)
        try transaction(StoreError.open) { () throws(StoreError) in try exec(Self.schema, StoreError.open) }
        putDecision = try prepare("""
            INSERT OR REPLACE INTO decisions(photo_id, step, decision, how, folder, file, scan_id, scorer, ratio_used, score,
              median, x, set_index, set_size, set_top, ts) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """)
        putEmbedding = try prepare("INSERT OR IGNORE INTO embeddings(photo_id, scorer, vec) VALUES(?,?,?)")
        putReview = try prepare("INSERT OR IGNORE INTO reviews(scan_id, folder, scorer, ratio_used, started_ts) VALUES(?,?,?,?,?)")
        dropStep = try prepare("DELETE FROM decisions WHERE step=? AND scan_id=? AND file NOT IN (SELECT value FROM json_each(?))")
    }

    deinit {
        for st in [putDecision, putEmbedding, putReview, dropStep] { sqlite3_finalize(st) }
        sqlite3_close_v2(db)
    }

    /// One transaction: decisions replace their (photo_id, step), embeddings already stored are kept. All or nothing.
    /// `replacing`: first delete that scan's rows of that step (a full leave-forward save), in the same transaction, except
    /// the rows of `keepFiles` (files it couldn't read, so their earlier rows stay).
    func write(decisions: [DecisionRow], embeddings: [(photoID: String, scorer: String, vec: Data)],
               replacing: (step: String, scanID: String, keepFiles: [String])? = nil) throws(StoreError) {
        // a wrong-size vec stored once would block the real one for good (insert-or-ignore), so the whole batch is refused
        if let e = embeddings.first(where: { $0.vec.count != Self.embeddingBytes }) {
            throw .write("an embedding of \(e.vec.count) bytes, not \(Self.embeddingBytes)")
        }
        // one JSON array for json_each, so a name with a quote, a comma or any unicode is matched whole
        let keep: String
        do { keep = String(decoding: try JSONEncoder().encode(replacing?.keepFiles ?? []), as: UTF8.self) }
        catch { throw .write(error.localizedDescription) }
        try transaction { () throws(StoreError) in
            if let r = replacing { try run(dropStep, [r.step, r.scanID, keep]) }
            for (n, d) in decisions.enumerated() {
                try run(putDecision, [d.photoID, d.step, d.decision, d.how, d.folder, d.file, d.scanID, d.scorer, d.ratioUsed,
                                      d.score, d.median, d.x, d.setIndex, d.setSize, d.setTop.map { $0 ? 1 : 0 }, d.ts])
                if n + 1 == failAfterRows { throw .write("test failure") }
            }
            for e in embeddings { try run(putEmbedding, [e.photoID, e.scorer, e.vec]) }
            beforeCommit?()
        }
    }

    /// A review's row, once: a scan already started keeps its first row.
    func startReview(_ r: ReviewRow) throws(StoreError) {
        try run(putReview, [r.scanID, r.folder, r.scorer, r.ratioUsed, r.startedTS])
    }

    /// Checks only: the first column of the first row (nil for none or NULL).
    func scalar(_ sql: String) -> String? { query(sql, limit: 1).rows.first?.first ?? nil }

    /// Checks only: every row, each column as text ("NULL" for NULL).
    func rows(_ sql: String) -> [[String]] { query(sql).rows.map { $0.map { $0 ?? "NULL" } } }

    // MARK: SQLite

    private func open(_ url: URL, _ busyMillis: Int32) throws(StoreError) {
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK else { throw fail(rc, StoreError.open) }
        sqlite3_busy_timeout(db, busyMillis)
    }

    /// Closes, and renames the damaged file (and its -wal and -shm) to `<name>.corrupt-<yyyyMMdd-HHmmss>.sqlite`.
    private func setAside(_ url: URL) throws(StoreError) {
        sqlite3_close_v2(db)
        db = nil
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let to = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).corrupt-\(f.string(from: Date())).sqlite")
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: url.path + suffix) {
            do { try FileManager.default.moveItem(atPath: url.path + suffix, toPath: to.path + suffix) }
            catch { throw .open("the damaged decisions file couldn't be set aside (\(error.localizedDescription))") }
        }
        corruptNotice = Self.corruptCopy
    }

    private func transaction(_ kind: (String) -> StoreError = StoreError.write, _ body: () throws(StoreError) -> Void) throws(StoreError) {
        try exec("BEGIN IMMEDIATE", kind)
        do throws(StoreError) {
            try body()
            try exec("COMMIT", kind)
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private func exec(_ sql: String, _ kind: (String) -> StoreError = StoreError.write) throws(StoreError) {
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        if rc != SQLITE_OK { throw fail(rc, kind) }
    }

    private func prepare(_ sql: String) throws(StoreError) -> OpaquePointer? {
        var st: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &st, nil)
        if rc != SQLITE_OK { throw fail(rc, StoreError.open) }
        return st
    }

    /// Binds `values` in order (String, Double, Int, Int64, Data; nil is NULL), steps once, and resets for the next use.
    private func run(_ st: OpaquePointer?, _ values: [Any?]) throws(StoreError) {
        defer { sqlite3_reset(st) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in values.enumerated() {
            let at = Int32(i + 1)
            switch v {
            case let s as String: sqlite3_bind_text(st, at, s, -1, transient)
            case let x as Double: sqlite3_bind_double(st, at, x)
            case let n as Int64: sqlite3_bind_int64(st, at, n)
            case let n as Int: sqlite3_bind_int64(st, at, Int64(n))
            case let d as Data: _ = d.withUnsafeBytes { sqlite3_bind_blob(st, at, $0.baseAddress, Int32($0.count), transient) }
            default: sqlite3_bind_null(st, at)
            }
        }
        let rc = sqlite3_step(st)
        if rc != SQLITE_DONE { throw fail(rc) }
    }

    private func query(_ sql: String, limit: Int = .max) -> (rc: Int32, rows: [[String?]]) {
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        var rc = sqlite3_prepare_v2(db, sql, -1, &st, nil)
        var out: [[String?]] = []
        while rc == SQLITE_OK || rc == SQLITE_ROW, out.count < limit {
            rc = sqlite3_step(st)
            guard rc == SQLITE_ROW else { break }
            out.append((0..<sqlite3_column_count(st)).map { sqlite3_column_text(st, $0).map { String(cString: $0) } })
        }
        return (rc, out)
    }

    private func fail(_ rc: Int32, _ kind: (String) -> StoreError = StoreError.write) -> StoreError {
        rc & 0xff == SQLITE_BUSY ? .busy : kind(String(cString: sqlite3_errmsg(db)))
    }
}
