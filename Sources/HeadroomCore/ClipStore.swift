import Foundation
import SQLite3

/// The clipboard history, in one SQLite file that only the user can read.
/// The program that saves copies and the window that shows them can have it open at the same time.
public final class ClipStore {
    public static let folder = SupportFolder.url.appending(path: "clipboard")

    /// The oldest clips go once any of these is reached.
    public struct Limits: Sendable {
        public var count = 1000
        public var days = 90
        public var bytes = 200_000_000
        public init() {}
    }

    public struct Failure: Error, CustomStringConvertible { public let description: String }

    private let db: OpaquePointer
    private let limits: Limits

    public init(folder: URL = ClipStore.folder, limits: Limits = Limits()) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.appending(path: "history.db").path
        if !files.fileExists(atPath: path) { files.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        var opened: OpaquePointer?
        guard sqlite3_open_v2(path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let opened else {
            sqlite3_close(opened)
            throw Failure(description: "cannot open \(path)")
        }
        db = opened
        self.limits = limits
        sqlite3_busy_timeout(db, 2000)
        // Deleted clips are overwritten with zeros, and the file gets smaller.
        try run("PRAGMA auto_vacuum = FULL")
        try run("PRAGMA secure_delete = ON")
        try run("PRAGMA foreign_keys = ON")
        try run("""
            CREATE TABLE IF NOT EXISTS clips (
              id INTEGER PRIMARY KEY AUTOINCREMENT, kind INTEGER NOT NULL, title TEXT NOT NULL, plain TEXT NOT NULL,
              app TEXT, date REAL NOT NULL, bytes INTEGER NOT NULL, fingerprint BLOB NOT NULL UNIQUE)
            """)
        try run("CREATE INDEX IF NOT EXISTS clips_by_date ON clips (date)")
        try run("""
            CREATE TABLE IF NOT EXISTS parts (
              clip INTEGER NOT NULL REFERENCES clips (id) ON DELETE CASCADE, item INTEGER NOT NULL, type TEXT NOT NULL, data BLOB NOT NULL)
            """)
        try run("CREATE INDEX IF NOT EXISTS parts_by_clip ON parts (clip)")
    }

    deinit { sqlite3_close(db) }

    /// The same content again moves to the top instead of being listed twice.
    public func add(_ content: ClipContent, app: String?, date: Date = Date()) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try run("DELETE FROM clips WHERE fingerprint = ?", content.fingerprint)
            try run(
                "INSERT INTO clips (kind, title, plain, app, date, bytes, fingerprint) VALUES (?, ?, ?, ?, ?, ?, ?)",
                content.kind.rawValue, content.title, content.plain, app, date.timeIntervalSince1970, content.bytes, content.fingerprint)
            let id = Int(sqlite3_last_insert_rowid(db))
            for (index, item) in content.items.enumerated() {
                for (type, data) in item { try run("INSERT INTO parts VALUES (?, ?, ?, ?)", id, index, type, data) }
            }
            try prune(now: date)
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func prune(now: Date) throws {
        try run("DELETE FROM clips WHERE date < ?", now.timeIntervalSince1970 - Double(limits.days) * 86400)
        try run("""
            DELETE FROM clips WHERE id IN (SELECT id FROM (
              SELECT id, row_number() OVER newest AS place, sum(bytes) OVER newest AS total FROM clips WINDOW newest AS (ORDER BY date DESC, id DESC)
            ) WHERE place > ? OR total > ?)
            """, limits.count, limits.bytes)
    }

    /// The newest first. Every word of the search must be in the text or the title.
    public func clips(matching search: String = "", limit: Int = 200) throws -> [Clip] {
        let words: [String] = search.split(whereSeparator: \.isWhitespace).map { word in
            "%" + String(word).replacing("\\", with: "\\\\").replacing("%", with: "\\%").replacing("_", with: "\\_") + "%"
        }
        let filter = words.map { _ in "(plain LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\')" }.joined(separator: " AND ")
        var values: [Any?] = []
        for word in words { values += [word, word] }
        values.append(limit)
        var found: [Clip] = []
        try run(
            "SELECT id, kind, title, app, date, bytes FROM clips WHERE \(filter.isEmpty ? "1" : filter) ORDER BY date DESC, id DESC LIMIT ?",
            values: values
        ) { row in
            found.append(Clip(
                id: sqlite3_column_int64(row, 0), kind: Clip.Kind(rawValue: Int(sqlite3_column_int(row, 1))) ?? .text,
                title: Self.text(row, 2) ?? "", app: Self.text(row, 3),
                date: Date(timeIntervalSince1970: sqlite3_column_double(row, 4)), bytes: Int(sqlite3_column_int64(row, 5))))
        }
        return found
    }

    /// `limit` keeps a preview of a very long text fast.
    public func plainText(of id: Int64, limit: Int = .max) throws -> String {
        var text = ""
        try run("SELECT substr(plain, 1, ?) FROM clips WHERE id = ?", values: [limit, Int(id)]) { text = Self.text($0, 0) ?? "" }
        return text
    }

    public func items(of id: Int64) throws -> [ClipContent.Item] {
        var items: [Int: ClipContent.Item] = [:]
        try run("SELECT item, type, data FROM parts WHERE clip = ?", values: [Int(id)]) { row in
            guard let type = Self.text(row, 1) else { return }
            let data = sqlite3_column_blob(row, 2).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(row, 2))) }
            items[Int(sqlite3_column_int(row, 0)), default: [:]][type] = data ?? Data()
        }
        return items.sorted { $0.key < $1.key }.map(\.value)
    }

    public func moveToTop(_ id: Int64, date: Date = Date()) throws { try run("UPDATE clips SET date = ? WHERE id = ?", date.timeIntervalSince1970, Int(id)) }
    public func delete(_ id: Int64) throws { try run("DELETE FROM clips WHERE id = ?", Int(id)) }
    public func deleteAll() throws { try run("DELETE FROM clips") }

    // MARK: SQLite

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    private func run(_ sql: String, _ values: Any?...) throws { try run(sql, values: values) { _ in } }

    private func run(_ sql: String, values: [Any?], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure }
        defer { sqlite3_finalize(statement) }
        // SQLite makes its own copy of what it gets.
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let place = Int32(offset + 1)
            let result: Int32
            switch value {
            case let value as Int: result = sqlite3_bind_int64(statement, place, Int64(value))
            case let value as Double: result = sqlite3_bind_double(statement, place, value)
            case let value as String: result = sqlite3_bind_text(statement, place, value, -1, copy)
            case let value as Data:
                result = value.withUnsafeBytes { bytes in
                    bytes.isEmpty ? sqlite3_bind_zeroblob(statement, place, 0) : sqlite3_bind_blob(statement, place, bytes.baseAddress, Int32(bytes.count), copy)
                }
            case nil: result = sqlite3_bind_null(statement, place)
            default: preconditionFailure("cannot store \(type(of: value))")
            }
            guard result == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    private var failure: Failure { Failure(description: String(cString: sqlite3_errmsg(db))) }
}
