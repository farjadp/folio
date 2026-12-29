import Foundation
import SQLite3

public struct DatabaseError: Error, CustomStringConvertible {
    public let code: Int32
    public let description: String
}

/// A thin layer over the system SQLite. Not thread-safe: only the Library actor uses it.
final class Database {
    /// Raise this and add a step in `migrate` for every change of a stored shape.
    static let version: Int32 = 6
    /// Tables of records that belong to one book and go away with it, made in version 2.
    static let perBook = ["bookmarks", "annotations", "ink", "sessions"]
    private var db: OpaquePointer?

    init(url: URL) throws {
        try check(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil))
        try execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON;")
        try migrate()
    }

    deinit { sqlite3_close_v2(db) }

    private func migrate() throws {
        let found = try Int32(rows("PRAGMA user_version", []).first?.first ?? "0") ?? 0
        guard found <= Self.version else { throw LibraryError.newerData }
        guard found < Self.version else { return }
        try transaction {
            if found < 1 {
                // The record itself is contract JSON; the columns beside it only exist to find it.
                try execute("""
                CREATE TABLE books (id TEXT PRIMARY KEY, editionId TEXT NOT NULL UNIQUE, sha256 TEXT NOT NULL, json TEXT NOT NULL) STRICT;
                CREATE INDEX books_sha ON books (sha256);
                CREATE TABLE positions (
                  editionId TEXT PRIMARY KEY REFERENCES books (editionId) ON DELETE CASCADE,
                  updatedAt TEXT NOT NULL, json TEXT NOT NULL) STRICT;
                """)
            }
            if found < 2 {
                for table in Self.perBook {
                    try execute("""
                    CREATE TABLE \(table) (
                      id TEXT PRIMARY KEY, editionId TEXT NOT NULL REFERENCES books (editionId) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                    CREATE INDEX \(table)_edition ON \(table) (editionId);
                    """)
                }
            }
            if found < 3 {
                // Ink on a sheet has a table of its own, so nothing can take it for ink on a page.
                try execute("""
                CREATE TABLE sheets (
                  id TEXT PRIMARY KEY, editionId TEXT NOT NULL REFERENCES books (editionId) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                CREATE INDEX sheets_edition ON sheets (editionId);
                CREATE TABLE sheetInk (
                  id TEXT PRIMARY KEY, editionId TEXT NOT NULL REFERENCES books (editionId) ON DELETE CASCADE,
                  sheetId TEXT NOT NULL REFERENCES sheets (id) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                CREATE INDEX sheetInk_edition ON sheetInk (editionId);
                CREATE INDEX sheetInk_sheet ON sheetInk (sheetId);
                """)
            }
            if found < 4 {
                try execute("""
                CREATE TABLE sheetItems (
                  id TEXT PRIMARY KEY, editionId TEXT NOT NULL REFERENCES books (editionId) ON DELETE CASCADE,
                  sheetId TEXT NOT NULL REFERENCES sheets (id) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                CREATE INDEX sheetItems_edition ON sheetItems (editionId);
                CREATE INDEX sheetItems_sheet ON sheetItems (sheetId);
                """)
            }
            if found < 5 {
                // Notebooks belong to no book, so none of these tables points at one.
                try execute("""
                CREATE TABLE notebooks (id TEXT PRIMARY KEY, json TEXT NOT NULL) STRICT;
                CREATE TABLE notebookPages (
                  id TEXT PRIMARY KEY, notebookId TEXT NOT NULL REFERENCES notebooks (id) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                CREATE INDEX notebookPages_notebook ON notebookPages (notebookId);
                CREATE TABLE notebookPlaces (
                  notebookId TEXT PRIMARY KEY REFERENCES notebooks (id) ON DELETE CASCADE, updatedAt TEXT NOT NULL, json TEXT NOT NULL) STRICT;
                """)
                for table in ["notebookInk", "notebookItems"] {
                    try execute("""
                    CREATE TABLE \(table) (
                      id TEXT PRIMARY KEY, notebookId TEXT NOT NULL REFERENCES notebooks (id) ON DELETE CASCADE,
                      pageId TEXT NOT NULL REFERENCES notebookPages (id) ON DELETE CASCADE, json TEXT NOT NULL) STRICT;
                    CREATE INDEX \(table)_notebook ON \(table) (notebookId);
                    CREATE INDEX \(table)_page ON \(table) (pageId);
                    """)
                }
            }
            if found < 6 {
                // What sync knows about each row, beside the library. Empty until the reader connects a server. In `data` and `base`, '' means none.
                try execute("""
                CREATE TABLE syncEntries (key TEXT PRIMARY KEY, meta TEXT NOT NULL, data TEXT NOT NULL, base TEXT NOT NULL) STRICT;
                CREATE TABLE syncDeletions (key TEXT PRIMARY KEY) STRICT;
                CREATE TABLE syncUploaded (name TEXT PRIMARY KEY) STRICT;
                CREATE TABLE syncMeta (key TEXT PRIMARY KEY, value TEXT NOT NULL) STRICT;
                """)
            }
            try execute("PRAGMA user_version = \(Self.version)")
        }
    }

    func transaction(_ work: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try work()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Rows changed since the database was opened.
    var changes: Int { Int(sqlite3_total_changes64(db)) }

    func execute(_ sql: String) throws { try check(sqlite3_exec(db, sql, nil, nil, nil)) }

    @discardableResult
    func rows(_ sql: String, _ values: [String]) throws -> [[String]] {
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() { try check(sqlite3_bind_text(statement, Int32(i + 1), value, Int32(value.utf8.count), copy)) }
        var out: [[String]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return out }
            guard code == SQLITE_ROW else { throw failure(code) }
            out.append((0 ..< sqlite3_column_count(statement)).map { i in
                guard let text = sqlite3_column_text(statement, i) else { return "" }
                return String(decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
            })
        }
    }

    private func check(_ code: Int32) throws { if code != SQLITE_OK { throw failure(code) } }
    private func failure(_ code: Int32) -> DatabaseError {
        DatabaseError(code: code, description: db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "SQLite \(code)")
    }
}
