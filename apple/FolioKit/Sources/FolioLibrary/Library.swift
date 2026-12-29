import CryptoKit
import FolioCore
import Foundation

public enum LibraryError: Error, Equatable, Sendable {
    case unsupported, corrupt, password, drm, tooLarge, noSpace, unreadable
    /// The data was written by a newer Folio. It is left alone.
    case newerData
}

public enum ImportResult: Sendable {
    case added(Book)
    case duplicate(Book)
}

/// Books on this device. Original files are copied in once, byte for byte, and never written to again.
public actor Library {
    let root: URL
    let database: Database
    let now: @Sendable () -> Date
    /// How many of the changes in the database sync made itself.
    var syncChanges = 0
    private var files: URL { root.appendingPathComponent("files", isDirectory: true) }
    private var incoming: URL { root.appendingPathComponent("incoming", isDirectory: true) }

    public init(root: URL, now: @escaping @Sendable () -> Date = { Date() }) throws {
        self.root = root
        self.now = now
        let files = root.appendingPathComponent("files", isDirectory: true)
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        // Whatever is here belongs to an import that never finished. The person still has their own file.
        try? FileManager.default.removeItem(at: incoming)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        database = try Database(url: root.appendingPathComponent("folio.sqlite"))
        // Notebooks deleted long ago go now, with their pages. While a server is connected they wait for `removeOldNotebooks`.
        if try database.rows("SELECT 1 FROM syncMeta WHERE key = 'state' AND json_extract(value, '$.on')", []).isEmpty {
            try database.rows("DELETE FROM notebooks WHERE json_extract(json, '$.deletedAt') < ?", [Self.limit(now())])
        }
        // Pictures of removed items stay until the next start, because Undo may bring an item back.
        let pictures = root.appendingPathComponent("pictures", isDirectory: true)
        if let found = try? FileManager.default.contentsOfDirectory(atPath: pictures.path), !found.isEmpty,
           let used = try? database.rows("""
           SELECT json_extract(json, '$.asset.sha256') FROM sheetItems UNION SELECT json_extract(json, '$.asset.sha256') FROM notebookItems
           UNION SELECT json_extract(data, '$.asset.sha256') FROM syncEntries WHERE data <> ''
           """, []).map({ $0[0] }) {
            for name in Set(found).subtracting(used) { try? FileManager.default.removeItem(at: pictures.appendingPathComponent(name)) }
        }
        try? Self.removeLeftFiles(database, files, now())
    }

    /// What was deleted before this has waited long enough.
    private static func limit(_ now: Date) -> String { isoStamp(now.addingTimeInterval(-Double(Notebook.keptDays) * 86400)) }
    func oldNotebooks() throws -> [String] { try database.rows("SELECT id FROM notebooks WHERE json_extract(json, '$.deletedAt') < ?", [Self.limit(now())]).map { $0[0] } }

    public nonisolated func file(of edition: Edition) -> URL {
        root.appendingPathComponent("files", isDirectory: true).appendingPathComponent("\(edition.sha256).\(edition.format.rawValue)")
    }

    // MARK: Import

    /// Copies, checks and records a book. Nothing appears in the library until every step has succeeded.
    /// `name` and `address` come from the browser extension: the name to show, and where the book was found.
    public func importFile(
        at source: URL, name: String? = nil, address: String? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> ImportResult {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let temporary = incoming.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let (hash, size) = try await Self.copy(source, to: temporary, progress: progress)
        if let book = try books(sha256: hash).first {
            // A book that came from the server without its file, or whose file was lost.
            if !FileManager.default.fileExists(atPath: file(of: book.edition).path) { try FileManager.default.moveItem(at: temporary, to: file(of: book.edition)) }
            return .duplicate(book)
        }
        // Looks at the bytes, not at the name.
        let format: BookFormat = try Self.isArchive(temporary) ? .epub : .pdf
        let name = name ?? source.lastPathComponent
        let meta = try format == .epub ? readEpub(at: temporary) : readPdf(at: temporary, fileName: name)
        try Task.checkCancellation()

        let at = stamp()
        let edition = Edition(id: UUID().uuidString.lowercased(), format: format, fileName: name, sha256: hash, sizeBytes: size, importedAt: at)
        let book = Book(
            id: UUID().uuidString.lowercased(), title: bookTitle(meta.title, fileName: name),
            author: meta.author, direction: meta.direction, cover: meta.cover, edition: edition, source: address, createdAt: at, updatedAt: at
        )
        // The file first, the record second: a stop in between leaves an unused file, never a book without its file.
        let target = file(of: edition)
        if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.moveItem(at: temporary, to: target) }
        try database.rows("INSERT INTO books (id, editionId, sha256, json) VALUES (?, ?, ?, ?)", [book.id, edition.id, hash, plain(book)])
        return .added(book)
    }

    /// Runs outside the actor: a file that still has to be downloaded may take minutes, and notes must be saved meanwhile.
    private static func copy(_ source: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> (hash: String, size: Int) {
        let stop = Stop()
        // Apple allows cancel() from any thread.
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { done in
                DispatchQueue.global(qos: .userInitiated).async {
                    var result: Result<(hash: String, size: Int), Error> = .failure(LibraryError.unreadable)
                    var blocked: NSError?
                    // Files in iCloud Drive or another app may still be on their way; the coordinator waits for them.
                    coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &blocked) { url in
                        result = Result { try stream(url, to: target, stop: stop, progress: progress) }
                    }
                    if stop.isSet { result = .failure(CancellationError()) } else if blocked != nil { result = .failure(LibraryError.unreadable) }
                    done.resume(with: result)
                }
            }
        } onCancel: {
            stop.set()
            coordinator.cancel()
        }
    }

    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    private static func stream(_ source: URL, to target: URL, stop: Stop, progress: (Double) -> Void) throws -> (String, Int) {
        guard let input = try? FileHandle(forReadingFrom: source) else { throw LibraryError.unreadable }
        defer { try? input.close() }
        let expected = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        FileManager.default.createFile(atPath: target.path, contents: nil)
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var hash = SHA256()
        var size = 0
        do {
            while true {
                let next: Data?
                // The other app or its storage may go away half way.
                do { next = try input.read(upToCount: 1 << 20) } catch { throw LibraryError.unreadable }
                guard let chunk = next, !chunk.isEmpty else { break }
                if stop.isSet { throw CancellationError() }
                if size == 0 { try checkKind(chunk) }
                hash.update(data: chunk)
                try output.write(contentsOf: chunk)
                size += chunk.count
                if expected > 0 { progress(min(1, Double(size) / Double(expected))) }
            }
            try output.synchronize()
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw LibraryError.noSpace
        }
        guard size > 0 else { throw LibraryError.corrupt }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), size)
    }

    /// Looks at the bytes, not at the name.
    private static func checkKind(_ head: Data) throws {
        if head.prefix(1024).range(of: Data("%PDF-".utf8)) != nil { return }
        guard head.starts(with: [0x50, 0x4B, 3, 4]) else { throw LibraryError.unsupported }
    }
    /// An EPUB is a ZIP archive. Whether it really is a book is checked when it is read.
    private static func isArchive(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: 4) == Data([0x50, 0x4B, 3, 4])
    }

    // MARK: Records

    public func books() throws -> [Book] { try decode(database.rows("SELECT json FROM books ORDER BY rowid DESC", [])) }
    private func books(sha256: String) throws -> [Book] { try decode(database.rows("SELECT json FROM books WHERE sha256 = ?", [sha256])) }

    public func positions() throws -> [String: ReadingPosition] {
        let all: [ReadingPosition] = try decode(database.rows("SELECT json FROM positions", []))
        return Dictionary(all.map { ($0.editionId, $0) }, uniquingKeysWith: { $1 })
    }

    public func savePosition(_ position: ReadingPosition) throws {
        // Two quick page turns may arrive out of order. The later one wins.
        try database.rows("""
        INSERT INTO positions (editionId, updatedAt, json) VALUES (?, ?, ?)
        ON CONFLICT (editionId) DO UPDATE SET updatedAt = excluded.updatedAt, json = excluded.json WHERE excluded.updatedAt >= updatedAt
        """, [position.editionId, position.updatedAt, text(of: position, over: "SELECT json FROM positions WHERE editionId = ?", position.editionId)])
    }

    // MARK: Changes to a book

    /// Title, author, direction, status, favorite. The file and its identity never change.
    public func update(_ book: Book) throws -> Book {
        guard let old = try books().first(where: { $0.id == book.id }) else { throw LibraryError.unreadable }
        var new = book
        new.edition = old.edition
        new.createdAt = old.createdAt
        new.updatedAt = stamp()
        try database.rows("UPDATE books SET json = ? WHERE id = ?", [text(of: new, over: "SELECT json FROM books WHERE id = ?", new.id), new.id])
        return new
    }

    /// The cover in the book's own file, as it was when the book was added.
    public func originalCover(of book: Book) throws -> String? {
        let file = file(of: book.edition)
        return try book.edition.format == .epub ? readEpub(at: file).cover : readPdf(at: file, fileName: book.edition.fileName).cover
    }

    /// Removes the book, everything written in it and, when no other copy uses it, its file.
    public func delete(_ book: Book) throws {
        try remove(.book, "books", [book.id])
        // The record first: a stop in between leaves an unused file, never a book without its file.
        if try books(sha256: book.edition.sha256).isEmpty { try? FileManager.default.removeItem(at: file(of: book.edition)) }
    }

    // MARK: Notes, bookmarks, ink, sessions

    public func bookmarks() throws -> [Bookmark] { try all("bookmarks") }
    public func annotations() throws -> [Annotation] { try all("annotations") }
    public func sessions() throws -> [ReadingSession] { try all("sessions") }
    public func ink(of editionId: String) throws -> [InkStroke] {
        let strokes: [InkStroke] = try decode(database.rows("SELECT json FROM ink WHERE editionId = ?", [editionId]))
        return strokes.sorted { ($0.pageIndex, $0.order) < ($1.pageIndex, $1.order) }
    }

    public func save(_ bookmark: Bookmark) throws { try put("bookmarks", bookmark.id, bookmark.editionId, bookmark) }
    public func save(_ annotation: Annotation) throws { try put("annotations", annotation.id, annotation.editionId, annotation) }
    public func save(_ session: ReadingSession) throws { try put("sessions", session.id, session.editionId, session) }
    public func deleteBookmark(_ id: String) throws { try remove(.bookmark, "bookmarks", [id]) }
    public func deleteAnnotation(_ id: String) throws { try remove(.annotation, "annotations", [id]) }
    public func deleteSessions() throws { try database.execute("DELETE FROM sessions") }

    /// One transaction, so a changed stroke is never lost between the old one and the new one.
    public func changeInk(add: [InkStroke], remove: [String]) throws {
        try database.transaction {
            try removeRows(.ink, "ink", remove)
            for stroke in add { try put("ink", stroke.id, stroke.editionId, stroke) }
        }
    }

    // MARK: Margins and inserted sheets

    public func sheets() throws -> [MarginSheet] { try all("sheets") }
    public func sheetInk(of editionId: String) throws -> [SheetStroke] {
        let strokes: [SheetStroke] = try decode(database.rows("SELECT json FROM sheetInk WHERE editionId = ?", [editionId]))
        return strokes.sorted { ($0.sheetId, $0.order) < ($1.sheetId, $1.order) }
    }
    public func sheetInk(on sheetId: String) throws -> [SheetStroke] {
        let strokes: [SheetStroke] = try decode(database.rows("SELECT json FROM sheetInk WHERE sheetId = ?", [sheetId]))
        return strokes.sorted { $0.order < $1.order }
    }
    /// Sheets with at least one stroke or placed item, so an empty one need not be listed.
    public func inkedSheets() throws -> Set<String> { Set(try database.rows("SELECT sheetId FROM sheetInk UNION SELECT sheetId FROM sheetItems", []).map { $0[0] }) }
    public func save(_ sheet: MarginSheet) throws { try put("sheets", sheet.id, sheet.editionId, sheet) }
    /// Its ink and what was placed on it go with it.
    public func deleteSheet(_ id: String) throws { try remove(.sheet, "sheets", [id]) }

    public func changeSheetInk(add: [SheetStroke], remove: [String]) throws {
        try database.transaction {
            try removeRows(.sheetInk, "sheetInk", remove)
            for stroke in add { try put(stroke) }
        }
    }
    private func put(_ stroke: SheetStroke) throws {
        try database.rows("""
        INSERT INTO sheetInk (id, editionId, sheetId, json) VALUES (?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET editionId = excluded.editionId, sheetId = excluded.sheetId, json = excluded.json
        """, [stroke.id, stroke.editionId, stroke.sheetId, text(of: stroke, over: "SELECT json FROM sheetInk WHERE id = ?", stroke.id)])
    }

    // MARK: Things placed on a sheet

    public func sheetItems() throws -> [SheetItem] { try all("sheetItems") }
    public func changeSheetItems(add: [SheetItem], remove: [String]) throws {
        try database.transaction {
            try removeRows(.sheetItem, "sheetItems", remove)
            for item in add { try put(item) }
        }
    }
    private func put(_ item: SheetItem) throws {
        try database.rows("""
        INSERT INTO sheetItems (id, editionId, sheetId, json) VALUES (?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET editionId = excluded.editionId, sheetId = excluded.sheetId, json = excluded.json
        """, [item.id, item.editionId, item.sheetId, text(of: item, over: "SELECT json FROM sheetItems WHERE id = ?", item.id)])
    }

    public nonisolated func file(of asset: SheetAsset) -> URL { root.appendingPathComponent("pictures", isDirectory: true).appendingPathComponent(asset.sha256) }

    /// Keeps a smaller copy without place, camera or any other metadata. The same picture is kept once.
    public func addPicture(_ data: Data) throws -> SheetAsset {
        let (bytes, type, width, height) = try Picture.reduce(data)
        let asset = SheetAsset(sha256: sha256(bytes), type: type, width: width, height: height, sizeBytes: bytes.count)
        let target = file(of: asset)
        guard !FileManager.default.fileExists(atPath: target.path) else { return asset }
        let temporary = temporaryFile(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try bytes.write(to: temporary)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace { throw LibraryError.noSpace }
        return asset
    }

    func all<T: Decodable>(_ table: String) throws -> [T] { try decode(database.rows("SELECT json FROM \(table) ORDER BY rowid", [])) }
    private func put(_ table: String, _ id: String, _ editionId: String, _ value: some Codable) throws {
        try database.rows("""
        INSERT INTO \(table) (id, editionId, json) VALUES (?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET editionId = excluded.editionId, json = excluded.json
        """, [id, editionId, text(of: value, over: "SELECT json FROM \(table) WHERE id = ?", id)])
    }

    /// The reader's own delete. A connected server hears of it only from the note made in the same transaction: a row that is merely gone
    /// counts as lost and comes back. Whatever goes with a book or a sheet needs no note of its own.
    func remove(_ type: SyncType, _ table: String, _ ids: [String]) throws { try database.transaction { try removeRows(type, table, ids) } }
    func removeRows(_ type: SyncType, _ table: String, _ ids: [String]) throws {
        for id in ids {
            try database.rows("DELETE FROM \(table) WHERE id = ?", [id])
            try database.rows("INSERT OR IGNORE INTO syncDeletions SELECT ? WHERE EXISTS (SELECT 1 FROM syncMeta WHERE key = 'state')", [localKey(type, id)])
        }
    }

    /// A row as it is stored. Fields that this version does not know, written by a newer Folio on another device, stay in it.
    func text<T: Codable>(of value: T, over query: String, _ id: String) throws -> String {
        let new = try Json(parsing: JSONEncoder().encode(value))
        guard let row = try database.rows(query, [id]).first?.first, let old = try? Json(parsing: row), let known = try? JSONDecoder().decode(T.self, from: Data(row.utf8)),
              let read = try? Json(parsing: JSONEncoder().encode(known)), case .object(var out) = new, let before = old.fields
        else { return new.canonical }
        for (key, was) in before {
            // Not changed now, so it stays exactly as it came, with all that lies inside.
            let isUnchanged = switch (new[key], read[key]) {
            case (nil, nil): true
            case (let a?, let b?): isSame(a.canonical, b.canonical)
            default: false
            }
            if isUnchanged { out[key] = was }
        }
        return Json.object(out).canonical
    }
    func plain(_ value: some Encodable) throws -> String { try Json(parsing: JSONEncoder().encode(value)).canonical }

    // MARK: Backup

    /// Writes one .folio file, the same format as the web app. Books are copied as they are, without compression.
    /// Every book must be on this device; see `missingFiles`.
    public func backUp(to target: URL) throws {
        let absent = try missingFiles().count
        guard absent == 0 else { throw BackupError.missingFiles(absent) }
        var data = LibraryData(
            books: try books(), positions: Array(try positions().values), bookmarks: try bookmarks(), annotations: try annotations(),
            ink: try all("ink"), sessions: try sessions(), sheets: try sheets(), sheetInk: try all("sheetInk"), sheetItems: try sheetItems()
        )
        try addNotebooks(to: &data)
        let json = try JSONEncoder().encode(data)
        let editions = Dictionary(data.books.map { ($0.edition.sha256, $0.edition) }, uniquingKeysWith: { a, _ in a }).values.sorted { $0.sha256 < $1.sha256 }
        let manifest = BackupManifest(
            format: BackupManifest.format, version: BackupManifest.version, exportedAt: stamp(), dataSha256: sha256(json),
            files: editions.map { .init(sha256: $0.sha256, sizeBytes: $0.sizeBytes) }
        )
        do {
            let zip = try ZipWriter(url: target)
            try zip.add("manifest.json", JSONEncoder().encode(manifest))
            try zip.add("data.json", json)
            for edition in editions { try zip.add("books/\(edition.sha256)", Data(contentsOf: file(of: edition), options: .alwaysMapped)) }
            for asset in Dictionary(data.pictures.map { ($0.sha256, $0) }, uniquingKeysWith: { a, _ in a }).values.sorted(by: { $0.sha256 < $1.sha256 }) {
                // A lost picture must not stand in the way of saving everything else.
                if let bytes = try? Data(contentsOf: file(of: asset), options: .alwaysMapped) { try zip.add("pictures/\(asset.sha256)", bytes) }
            }
            try zip.finish()
        } catch {
            try? FileManager.default.removeItem(at: target)
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace { throw LibraryError.noSpace }
            throw error
        }
    }

    /// Everything is checked before anything is written; a damaged backup changes nothing.
    /// What is already here stays, unless the backup has a newer version of the same record.
    public func restore(from source: URL) throws -> (books: Int, notes: Int, notebooks: Int) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let zip = try? ZipReader(url: source), let head = try? zip.data("manifest.json", limit: 64 << 20),
              let manifest = try? JSONDecoder().decode(BackupManifest.self, from: head), manifest.format == BackupManifest.format
        else { throw BackupError.notFolio }
        guard manifest.version <= BackupManifest.version else { throw BackupError.newerVersion }
        guard let json = try? zip.data("data.json", limit: 1 << 30), sha256(json) == manifest.dataSha256,
              let incoming = try? JSONDecoder().decode(LibraryData.self, from: mendHalfLetters(json)), incoming.isWhole(manifest)
        else { throw BackupError.damaged }

        var staged: [(from: URL, to: URL)] = []
        defer { for file in staged { try? FileManager.default.removeItem(at: file.from) } }
        let formats = Dictionary(incoming.books.map { ($0.edition.sha256, $0.edition) }, uniquingKeysWith: { a, _ in a })
        for entry in manifest.files {
            // The name becomes a path, so it must be nothing but a checksum.
            guard entry.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil else { throw BackupError.damaged }
            guard let edition = formats[entry.sha256] else { continue }
            guard let bytes = try? zip.data("books/\(entry.sha256)", limit: Int.max), sha256(bytes) == entry.sha256 else { throw BackupError.damaged }
            let target = file(of: edition)
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            let temporary = temporaryFile(UUID().uuidString)
            do { try bytes.write(to: temporary) } catch let error as CocoaError where error.code == .fileWriteOutOfSpace { throw LibraryError.noSpace }
            staged.append((temporary, target))
        }

        for asset in incoming.pictures where !FileManager.default.fileExists(atPath: file(of: asset).path) {
            guard zip.has("pictures/\(asset.sha256)") else { continue }
            guard let bytes = try? zip.data("pictures/\(asset.sha256)", limit: 64 << 20), sha256(bytes) == asset.sha256 else { throw BackupError.damaged }
            let temporary = temporaryFile(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: file(of: asset).deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: temporary)
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace { throw LibraryError.noSpace }
            if !staged.contains(where: { $0.to == file(of: asset) }) { staged.append((temporary, file(of: asset))) }
        }

        let merged = try merge(incoming)
        for file in staged { try FileManager.default.moveItem(at: file.from, to: file.to) }
        staged = []
        var notebooks = 0
        try database.transaction {
            for book in merged.books {
                try database.rows("INSERT INTO books (id, editionId, sha256, json) VALUES (?, ?, ?, ?)", [book.id, book.edition.id, book.edition.sha256, plain(book)])
            }
            for position in merged.positions { try savePosition(position) }
            for r in merged.bookmarks { try save(r) }
            for r in merged.annotations { try save(r) }
            for r in merged.ink { try put("ink", r.id, r.editionId, r) }
            for r in merged.sessions ?? [] { try save(r) }
            for r in merged.sheets ?? [] { try save(r) }
            for r in merged.sheetInk ?? [] { try put(r) }
            for r in merged.sheetItems ?? [] { try put(r) }
            notebooks = try restoreNotebooks(from: incoming)
        }
        return (merged.books.count, merged.annotations.count + (merged.sheets?.count ?? 0), notebooks)
    }

    private func temporaryFile(_ name: String) -> URL { incoming.appendingPathComponent(name) }

    /// Same rules as merge() in apps/web/src/books.ts.
    private func merge(_ data: LibraryData) throws -> LibraryData {
        let here = try books()
        // The same file imported on two devices has two ids. Its notes move to the copy already here.
        var editions: [String: String] = [:]
        var taken = Set(data.books.map(\.edition.id))
        let fresh = data.books.filter { book in
            if here.contains(where: { $0.edition.id == book.edition.id || $0.id == book.id }) { return false }
            guard let mine = here.first(where: { $0.edition.sha256 == book.edition.sha256 && !taken.contains($0.edition.id) }) else { return true }
            taken.insert(mine.edition.id)
            editions[book.edition.id] = mine.edition.id
            return false
        }
        func home(_ id: String) -> String { editions[id] ?? id }
        func newer<T: Identifiable>(_ rows: [T], than mine: [T], _ stamp: (T) -> String) -> [T] where T.ID == String {
            let known = Dictionary(mine.map { ($0.id, stamp($0)) }, uniquingKeysWith: { a, _ in a })
            return rows.filter { row in known[row.id].map { stamp(row) > $0 } ?? true }
        }
        var out = data
        out.books = fresh
        out.positions = data.positions.map { p in
            var p = p
            p.editionId = home(p.editionId)
            p.locator = p.locator.moved(to: p.editionId)
            return p
        }
        out.bookmarks = newer(data.bookmarks, than: try bookmarks()) { $0.createdAt }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            r.locator = r.locator.moved(to: r.editionId)
            return r
        }
        out.annotations = newer(data.annotations, than: try annotations()) { $0.updatedAt }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            r.locator = r.locator.moved(to: r.editionId)
            return r
        }
        out.ink = newer(data.ink, than: try all("ink")) { $0.updatedAt ?? "" }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            return r
        }
        out.sessions = newer(data.sessions ?? [], than: try sessions()) { $0.endAt ?? "" }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            return r
        }
        // A margin is named after its edition, so in another copy of the book it gets another name.
        var papers: [String: String] = [:]
        let mine = Dictionary(try sheets().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        out.sheets = (data.sheets ?? []).compactMap { sheet in
            var sheet = sheet
            let isMoved = editions[sheet.editionId] != nil
            sheet.editionId = home(sheet.editionId)
            sheet.anchor = sheet.anchor.moved(to: sheet.editionId)
            if isMoved, sheet.kind == .margin {
                let id = Margin.id(editionId: sheet.editionId, page: sheet.page)
                papers[sheet.id] = id
                sheet.id = id
            }
            guard let known = mine[sheet.id] else { return sheet }
            guard isMoved, sheet.kind == .margin else { return sheet.updatedAt > known.updatedAt ? sheet : nil }
            // Two margins that never knew each other. Neither text may go.
            var both = known
            both.text = Margin.join(known.text, sheet.text)
            guard both.text != known.text else { return nil }
            both.updatedAt = max(known.updatedAt, sheet.updatedAt)
            return both
        }
        out.sheetInk = newer(data.sheetInk ?? [], than: try all("sheetInk")) { $0.updatedAt ?? "" }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            r.sheetId = papers[r.sheetId] ?? r.sheetId
            return r
        }
        out.sheetItems = newer(data.sheetItems ?? [], than: try sheetItems()) { $0.updatedAt }.map { r in
            var r = r
            r.editionId = home(r.editionId)
            r.sheetId = papers[r.sheetId] ?? r.sheetId
            return r
        }
        return out
    }

    /// Size of the library on this device, in bytes.
    public func size() -> Int {
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
        return (all?.allObjects as? [URL] ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func stamp() -> String { isoStamp(now()) }

    /// Books that came from the server without their file.
    public func missingFiles() throws -> [Edition] { try books().map(\.edition).filter { !FileManager.default.fileExists(atPath: file(of: $0).path) } }
    func decode<T: Decodable>(_ rows: [[String]]) throws -> [T] {
        try rows.map { try JSONDecoder().decode(T.self, from: Data($0[0].utf8)) }
    }
}
