import FolioCore
import Foundation

/// The library as sync sees it. Nothing here runs until the reader connects a server.
extension Library: LibraryStore, FileStore {
    private struct Place {
        var table: String
        var id = "id"
        /// Columns with the book or notebook, and with the sheet or page.
        var owner = "editionId"
        var sheet: String?
    }
    /// A kind without a table waits in syncEntries, complete. To add one, put its table here and raise nothing else.
    private static let places: [SyncType: Place] = [
        .book: Place(table: "books"), .position: Place(table: "positions", id: "editionId"), .bookmark: Place(table: "bookmarks"),
        .annotation: Place(table: "annotations"), .ink: Place(table: "ink"), .sheet: Place(table: "sheets"), .sheetInk: Place(table: "sheetInk", sheet: "sheetId"),
        .sheetItem: Place(table: "sheetItems", sheet: "sheetId"),
        .notebook: Place(table: "notebooks", owner: "id"), .notebookPage: Place(table: "notebookPages", owner: "notebookId"),
        .notebookPlace: Place(table: "notebookPlaces", id: "notebookId", owner: "notebookId"),
        .notebookInk: Place(table: "notebookInk", owner: "notebookId", sheet: "pageId"), .notebookItem: Place(table: "notebookItems", owner: "notebookId", sheet: "pageId"),
    ]
    public nonisolated var kinds: [SyncType] { SyncType.allCases.filter { Self.places[$0] != nil } }
    /// Raise this when a type below learns to read what it refused before, for example a new ink tool. Rows that waited then come in.
    public nonisolated var shapes: String { "1" }

    public nonisolated func canShow(_ type: SyncType, _ data: Doc) -> Bool {
        func reads<T: Decodable>(_: T.Type) -> Bool { (try? JSONDecoder().decode(T.self, from: Data(data.text.utf8))) != nil }
        return switch type {
        case .book: reads(Book.self)
        case .position: reads(ReadingPosition.self)
        case .bookmark: reads(Bookmark.self)
        case .annotation: reads(Annotation.self)
        case .ink: reads(InkStroke.self)
        case .sheet: reads(MarginSheet.self)
        case .sheetInk, .notebookInk: reads(SheetStroke.self)
        case .sheetItem, .notebookItem: reads(SheetItem.self)
        case .notebook: reads(Notebook.self)
        case .notebookPage: reads(NotebookPage.self)
        case .notebookPlace: reads(NotebookPlace.self)
        }
    }

    public func syncState() throws -> SyncState? {
        try database.rows("SELECT value FROM syncMeta WHERE key = 'state'", []).first.map { try JSONDecoder().decode(SyncState.self, from: Data($0[0].utf8)) }
    }
    public func changeCount() -> Int { database.changes - syncChanges }

    public func load(only: Set<SyncType>?) throws -> Snapshot {
        // One actor and one connection, and no await in here: nothing can change between two of these queries.
        var out = Snapshot()
        out.state = try syncState()
        for (type, place) in Self.places where only?.contains(type) ?? true {
            out.rows += try database.rows("SELECT \(place.id), json FROM \(place.table)", []).map { Row(type: type, id: $0[0], data: Doc(text: $0[1])) }
        }
        func doc(_ text: String) -> Doc? { text.isEmpty ? nil : Doc(text: text) }
        let wanted = only.map { "WHERE substr(key, 1, instr(key, '/') - 1) IN (\($0.map { "'\($0.rawValue)'" }.joined(separator: ",")))" } ?? ""
        for row in try database.rows("SELECT key, meta, data, base FROM syncEntries \(wanted)", []) {
            // Never seen in practice. Passing over it could make a row look new; stopping loses nothing.
            guard let entry = Entry(meta: row[1], data: doc(row[2]), base: doc(row[3])) else { throw LibraryError.newerData }
            out.entries[row[0]] = entry
        }
        out.deletions = try database.rows("SELECT key FROM syncDeletions", []).map { $0[0] }
        out.uploaded = Set(try database.rows("SELECT name FROM syncUploaded", []).map { $0[0] })
        return out
    }

    private struct ReaderWasFaster: Error {}
    public func commit(_ batch: SyncBatch) throws -> Bool {
        let before = database.changes
        defer { syncChanges += database.changes - before }
        do { try database.transaction { try write(batch) } } catch is ReaderWasFaster { return false }
        return true
    }
    private func write(_ batch: SyncBatch) throws {
        for r in batch.rows {
            guard let place = Self.places[r.type] else { throw LibraryError.unsupported }
            let now = try database.rows("SELECT json FROM \(place.table) WHERE \(place.id) = ?", [r.id]).first?.first
            guard now.map({ n in r.was.map { isSame(n, $0.text) } ?? false }) ?? (r.was == nil) else { throw ReaderWasFaster() }
        }
        // New rows from the book down, then removals from the leaves up. In between, a row that moves to another copy of its book has left the old one.
        let rows = batch.rows.sorted { $0.type.level < $1.type.level }
        for r in rows { if let data = r.data { try write(r.type, r.id, data) } }
        try moveSessions(rows)
        for r in rows.reversed() where r.data == nil {
            let place = Self.places[r.type]!
            if r.type.level < 2 {
                for (type, p) in Self.places where type.root == r.type.root && type.level > r.type.level {
                    if r.type.level == 1 { if let sheet = p.sheet { try refuseIfInside(p.table, sheet, r.id) } } else if r.type == .notebook { try refuseIfInside(p.table, p.owner, r.id) }
                }
            }
            if r.type == .book, let edition = try database.rows("SELECT editionId, sha256, json_extract(json, '$.edition.format') FROM books WHERE id = ?", [r.id]).first {
                for (type, p) in Self.places where type.root == .book && type != .book { try refuseIfInside(p.table, p.owner, edition[0]) }
                // Another device deleted it, not this reader. The file stays as long as the book can come back.
                try database.rows("INSERT OR REPLACE INTO syncMeta VALUES (?, ?)", ["left/\(edition[1]).\(edition[2])", isoStamp(now())])
            }
            try database.rows("DELETE FROM \(place.table) WHERE \(place.id) = ?", [r.id])
        }

        if batch.startOver {
            try database.execute("DELETE FROM syncEntries; DELETE FROM syncDeletions; DELETE FROM syncUploaded;")
        }
        for (key, entry) in batch.entries {
            if let e = entry {
                try database.rows("INSERT OR REPLACE INTO syncEntries (key, meta, data, base) VALUES (?, ?, ?, ?)", [key, e.meta, e.data?.text ?? "", e.base?.text ?? ""])
            } else {
                try database.rows("DELETE FROM syncEntries WHERE key = ?", [key])
            }
        }
        for key in batch.clearDeletions { try database.rows("DELETE FROM syncDeletions WHERE key = ?", [key]) }
        for name in batch.uploaded { try database.rows("INSERT OR IGNORE INTO syncUploaded VALUES (?)", [name]) }
        for name in batch.notUploaded { try database.rows("DELETE FROM syncUploaded WHERE name = ?", [name]) }
        if let state = batch.state {
            try database.rows("INSERT OR REPLACE INTO syncMeta VALUES ('state', ?)", [String(decoding: try JSONEncoder().encode(state), as: UTF8.self)])
        }
    }
    private func write(_ type: SyncType, _ id: String, _ data: Doc) throws {
        let json = data.json, place = Self.places[type]!, edition = type.edition(of: json)
        switch type {
        case .book:
            try database.rows("""
            INSERT INTO books (id, editionId, sha256, json) VALUES (?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET editionId = excluded.editionId, sha256 = excluded.sha256, json = excluded.json
            """, [id, edition, json["edition"]?["sha256"]?.string ?? "", data.text])
        case .position:
            // Without the rule of savePosition that the later one wins: merging has decided.
            try database.rows("INSERT OR REPLACE INTO positions (editionId, updatedAt, json) VALUES (?, ?, ?)", [id, json["updatedAt"]?.string ?? "", data.text])
        case .notebookPlace:
            try database.rows("INSERT OR REPLACE INTO notebookPlaces (notebookId, updatedAt, json) VALUES (?, ?, ?)", [id, json["updatedAt"]?.string ?? "", data.text])
        case .notebook:
            try database.rows("INSERT INTO notebooks (id, json) VALUES (?, ?) ON CONFLICT (id) DO UPDATE SET json = excluded.json", [id, data.text])
        default:
            let columns = [place.owner] + (place.sheet.map { [$0] } ?? []) + ["json"], values = [edition] + (place.sheet == nil ? [] : [type.sheet(of: json) ?? ""]) + [data.text]
            try database.rows("""
            INSERT INTO \(place.table) (id, \(columns.joined(separator: ", "))) VALUES (?\(String(repeating: ", ?", count: columns.count)))
            ON CONFLICT (id) DO UPDATE SET \(columns.map { "\($0) = excluded.\($0)" }.joined(separator: ", "))
            """, [id] + values)
        }
    }
    /// Something written after sync looked would go with its book or sheet, unseen.
    private func refuseIfInside(_ table: String, _ column: String, _ id: String) throws {
        if try !database.rows("SELECT 1 FROM \(table) WHERE \(column) = ? LIMIT 1", [id]).isEmpty { throw ReaderWasFaster() }
    }
    /// Notebooks that were deleted long ago go for good. Only after a complete sync: another device may have brought one back.
    public func removeOldNotebooks() throws -> Bool {
        let old = try oldNotebooks()
        try remove(.notebook, "notebooks", old)
        return !old.isEmpty
    }
    /// Reading time stays on this device, so sync does not know it. When this copy of a book gives way to the other device's copy, it moves along.
    private func moveSessions(_ rows: [RowChange]) throws {
        func edition(_ doc: Doc?) -> (id: String, sha256: String)? {
            guard let e = doc?.json["edition"], let id = e["id"]?.string, let sha = e["sha256"]?.string else { return nil }
            return (id, sha)
        }
        for gone in rows where gone.type == .book && gone.data == nil {
            guard let old = edition(gone.was), let new = rows.lazy.filter({ $0.type == .book && $0.was == nil }).compactMap({ edition($0.data) }).first(where: { $0.sha256 == old.sha256 })
            else { continue }
            try database.rows("UPDATE sessions SET editionId = ?, json = json_set(json, '$.editionId', ?) WHERE editionId = ?", [new.id, new.id, old.id])
        }
    }

    // MARK: Files

    public nonisolated func incomingFile(_ name: String) -> URL { root.appendingPathComponent("incoming", isDirectory: true).appendingPathComponent(name) }
    public func keep(_ file: URL, at target: URL) throws {
        // The same bytes: files are named after their checksum.
        if FileManager.default.fileExists(atPath: target.path) { return try FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: target)
    }
    /// Files of books that another device deleted, after the time in which those can come back.
    static func removeLeftFiles(_ database: Database, _ files: URL, _ now: Date) throws {
        for row in try database.rows("SELECT key, value FROM syncMeta WHERE key LIKE 'left/%'", []) {
            guard let at = parseStamp(row[1]), now.timeIntervalSince(at) > 31 * 86_400 else { continue }
            let name = String(row[0].dropFirst(5)), sha256 = String(name.prefix { $0 != "." })
            let isUsed = try !database.rows("""
            SELECT 1 FROM books WHERE sha256 = ?1 UNION SELECT 1 FROM syncEntries WHERE data <> '' AND json_extract(data, '$.edition.sha256') = ?1
            """, [sha256]).isEmpty
            if !isUsed { try? FileManager.default.removeItem(at: files.appendingPathComponent(name)) }
            try database.rows("DELETE FROM syncMeta WHERE key = ?", [row[0]])
        }
    }

    // MARK: This device

    /// Says that this database was not copied from another device or brought back from a backup: both would repeat the name under which it edits.
    private nonisolated var markFile: URL { root.appendingPathComponent("device") }
    public nonisolated func deviceMark() -> String? { try? String(contentsOf: markFile, encoding: .utf8) }
    public nonisolated func setDeviceMark(_ device: String) throws {
        try device.write(to: markFile, atomically: true, encoding: .utf8)
        var file = markFile, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }
}
