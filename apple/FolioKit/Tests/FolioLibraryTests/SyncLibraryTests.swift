import FolioCore
@testable import FolioLibrary
import XCTest

/// What sync needs from the database: a safe way up from every earlier version, and deletes that are never forgotten.
final class SyncLibraryTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("folio-sync-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    private func fixture(_ name: String) -> URL { Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent(name) }
    private let tables = ["books", "positions", "bookmarks", "annotations", "ink", "sessions", "sheets", "sheetInk", "sheetItems"]

    private func contents(_ database: Database) throws -> [String] {
        try tables.flatMap { t in
            try database.rows("SELECT count(*) FROM sqlite_master WHERE name = ?", [t]) == [["1"]] ? database.rows("SELECT json FROM \(t) ORDER BY rowid", []).map { "\(t) \($0[0])" } : []
        }
    }
    private func connect(_ library: Library) async throws {
        var batch = SyncBatch()
        batch.state = SyncState(server: "s", library: "l", device: "d")
        let done = try await library.commit(batch)
        XCTAssertTrue(done)
    }

    func testEveryEarlierVersionComesUpWithoutAChange() async throws {
        for version in 2 ... 4 {
            let folder = root.appendingPathComponent("v\(version)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("folio.sqlite")
            try FileManager.default.copyItem(at: fixture("library-v\(version)/folio.sqlite"), to: file)
            // Read by a connection that knows nothing of versions.
            let before = try raw(file, "SELECT group_concat(json, char(10)) FROM books") + raw(file, "SELECT group_concat(json, char(10)) FROM annotations")
            XCTAssertEqual(try raw(file, "PRAGMA user_version"), "\(version)")
            let library = try Library(root: folder)
            XCTAssertEqual(try raw(file, "PRAGMA user_version"), "6")
            XCTAssertEqual(try raw(file, "SELECT group_concat(json, char(10)) FROM books") + raw(file, "SELECT group_concat(json, char(10)) FROM annotations"), before)
            let (books, state, snapshot) = (try await library.books(), try await library.syncState(), try await library.load(only: nil))
            XCTAssertFalse(books.isEmpty)
            XCTAssertNil(state)
            XCTAssertTrue(snapshot.entries.isEmpty)
            XCTAssertGreaterThanOrEqual(snapshot.rows.count, books.count)
            for row in snapshot.rows { XCTAssertTrue(library.canShow(row.type, row.data), "\(row.type)") }
        }
    }
    func testTheFirstVersionAndAStopInTheMiddle() throws {
        let file = root.appendingPathComponent("folio.sqlite")
        // Version 1 as Database made it.
        _ = try raw(file, """
        CREATE TABLE books (id TEXT PRIMARY KEY, editionId TEXT NOT NULL UNIQUE, sha256 TEXT NOT NULL, json TEXT NOT NULL) STRICT; CREATE INDEX books_sha ON books (sha256);
        CREATE TABLE positions (editionId TEXT PRIMARY KEY REFERENCES books (editionId) ON DELETE CASCADE, updatedAt TEXT NOT NULL, json TEXT NOT NULL) STRICT;
        INSERT INTO books VALUES ('b', 'e', 's', '{}'); PRAGMA user_version = 1;
        CREATE TABLE syncMeta (x TEXT) STRICT;
        """)
        // Something is in the way of the last step: nothing at all may have happened.
        XCTAssertThrowsError(try Database(url: file))
        XCTAssertEqual(try raw(file, "PRAGMA user_version"), "1")
        XCTAssertEqual(try raw(file, "SELECT count(*) FROM sqlite_master WHERE name = 'annotations'"), "0")
        _ = try raw(file, "DROP TABLE syncMeta")
        XCTAssertEqual(try contents(Database(url: file)), ["books {}"])
        XCTAssertEqual(try raw(file, "PRAGMA user_version"), "6")
    }
    /// Version 5 had notebooks. Their tables stay untouched.
    func testALibraryWithNotebooksGoesOnToo() throws {
        let file = root.appendingPathComponent("folio.sqlite")
        try FileManager.default.copyItem(at: fixture("library-v4/folio.sqlite"), to: file)
        _ = try raw(file, "CREATE TABLE notebooks (id TEXT PRIMARY KEY, json TEXT NOT NULL) STRICT; INSERT INTO notebooks VALUES ('n', '{}'); PRAGMA user_version = 5")
        XCTAssertEqual(try Database(url: file).rows("SELECT id FROM notebooks", []), [["n"]])
        XCTAssertEqual(try raw(file, "PRAGMA user_version"), "6")
    }

    func testDeletesAreNotedOnlyWithAServerAndTogetherWithTheDelete() async throws {
        let file = root.appendingPathComponent("folio.sqlite")
        try FileManager.default.copyItem(at: fixture("library-v2/folio.sqlite"), to: file)
        let library = try Library(root: root)
        let notes = try await library.annotations(), marks = try await library.bookmarks()
        if let mark = marks.first { try await library.deleteBookmark(mark.id) }
        var noted = try await library.load(only: nil).deletions
        XCTAssertEqual(noted, [])
        try await connect(library)
        let note = try XCTUnwrap(notes.first)
        // The note about the delete cannot be written: then the row must stay as well.
        _ = try raw(file, "CREATE TRIGGER full BEFORE INSERT ON syncDeletions BEGIN SELECT RAISE(ABORT, 'full'); END")
        do {
            try await library.deleteAnnotation(note.id)
            XCTFail("must fail")
        } catch {}
        var left = try await library.annotations()
        XCTAssertEqual(left.count, notes.count)
        _ = try raw(file, "DROP TRIGGER full")
        try await library.deleteAnnotation(note.id)
        let books = try await library.books(), at = isoStamp(Date()), edition = books[0].edition
        let sheet = MarginSheet(id: "s", editionId: edition.id, anchor: note.locator, kind: .sheet, text: "x", createdAt: at, updatedAt: at)
        try await library.save(sheet)
        try await library.deleteSheet(sheet.id)
        try await library.delete(books[0])
        left = try await library.annotations()
        noted = try await library.load(only: nil).deletions
        XCTAssertEqual(Set(noted), ["annotation/\(note.id)", "sheet/\(sheet.id)", "book/\(books[0].id)"])
    }

    private func notebook(_ library: Library, deletedAt: String? = nil) async throws {
        let at = "2026-12-28T10:00:00.000Z", page = NotebookPage(id: "p", notebookId: "n", order: 1, text: "words", createdAt: at, updatedAt: at)
        try await library.save(notebooks: [Notebook(id: "n", title: "N", direction: .rtl, order: 1, deletedAt: deletedAt, createdAt: at, updatedAt: at)], pages: [page])
        try await library.changeNotebookInk(add: [SheetStroke(id: "k", editionId: "n", sheetId: "p", tool: .pen, color: "#000000", width: 0.003, points: [[0.1, 0.1, 0.5]], order: 1, createdAt: at)], remove: [])
        try await library.changeNotebookItems(add: [SheetItem(id: "t", editionId: "n", sheetId: "p", kind: .text, x: 0, y: 0, w: 0.5, h: 0.1, order: 0, text: "x", createdAt: at, updatedAt: at)], remove: [])
        try await library.save(NotebookPlace(notebookId: "n", pageId: "p", updatedAt: at))
    }
    func testDeletesInNotebooksAreNotedAndOnlyRealOnes() async throws {
        let library = try Library(root: root)
        try await connect(library)
        try await notebook(library)
        // Into the bin and put away: nothing is deleted yet.
        try await notebook(library, deletedAt: "2026-12-28T11:00:00.000Z")
        var noted = try await library.load(only: nil).deletions
        XCTAssertEqual(noted, [])
        try await library.changeNotebookInk(add: [], remove: ["k"])
        try await library.changeNotebookItems(add: [], remove: ["t"])
        try await library.deleteNotebookPage("p")
        try await library.deleteNotebook("n")
        noted = try await library.load(only: nil).deletions
        XCTAssertEqual(Set(noted), ["notebookInk/k", "notebookItem/t", "notebookPage/p", "notebook/n"])
    }
    func testSyncNeverTakesAPageOrANotebookWithSomethingItHasNotSeen() async throws {
        let library = try Library(root: root)
        try await connect(library)
        try await notebook(library)
        let rows = try await library.load(only: nil).rows
        XCTAssertEqual(rows.count, 5)
        for row in rows { XCTAssertTrue(library.canShow(row.type, row.data), "\(row.type)") }
        func without(_ gone: [Row]) -> SyncBatch {
            var batch = SyncBatch()
            batch.rows = gone.map { RowChange(type: $0.type, id: $0.id, data: nil, was: $0.data) }
            return batch
        }
        for kept in rows where kept.type.level == 2 {
            let done = try await library.commit(without(rows.filter { $0.type != kept.type }))
            XCTAssertFalse(done, "\(kept.type)")
        }
        let page = try await library.commit(without(rows.filter { $0.type == .notebookPage })), all = try await library.commit(without(rows)), left = try await library.load(only: nil).rows
        XCTAssertFalse(page)
        XCTAssertTrue(all)
        XCTAssertTrue(left.isEmpty)
        // And back again, as they come from another device.
        var batch = SyncBatch()
        batch.rows = rows.shuffled().map { RowChange(type: $0.type, id: $0.id, data: $0.data, was: nil) }
        let again = try await library.commit(batch), back = try await library.load(only: nil).rows
        XCTAssertTrue(again)
        XCTAssertEqual(Set(back.map { "\($0.type) \($0.data.text)" }), Set(rows.map { "\($0.type) \($0.data.text)" }))
    }
    /// An older Folio must not cut off what a newer one wrote, in notebooks as little as in books.
    func testNotebooksKeepFieldsOfANewerFolio() async throws {
        let library = try Library(root: root)
        try await connect(library)
        try await notebook(library)
        let before = try await library.load(only: nil).rows
        var batch = SyncBatch()
        batch.rows = before.map { RowChange(type: $0.type, id: $0.id, data: Doc($0.data.json.with("future", .string("field"))), was: $0.data) }
        let done = try await library.commit(batch)
        XCTAssertTrue(done)
        try await notebook(library, deletedAt: "2026-12-28T11:00:00.000Z")
        for row in try await library.load(only: nil).rows { XCTAssertEqual(row.data.json["future"]?.string, "field", "\(row.type)") }
    }
    func testAnOldDeletedNotebookWaitsForSyncWhileAServerIsConnected() async throws {
        let first = try Library(root: root)
        try await connect(first)
        try await notebook(first, deletedAt: "2026-12-28T11:00:00.000Z")
        let later = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-02-01T10:00:00Z"))
        let library = try Library(root: root, now: { later })
        var left = try await library.notebooks().count
        XCTAssertEqual(left, 1)
        let went = try await library.removeOldNotebooks(), again = try await library.removeOldNotebooks(), noted = try await library.load(only: nil).deletions
        left = try await library.notebooks().count
        XCTAssertEqual([went, again], [true, false])
        XCTAssertEqual(noted, ["notebook/n"])
        XCTAssertEqual(left, 0)
        // Sync is turned off: then the start does it, as without a server.
        try await notebook(library, deletedAt: "2026-12-28T11:00:00.000Z")
        var batch = SyncBatch()
        batch.state = SyncState(server: "s", library: "l", device: "d")
        batch.state!.on = false
        _ = try await library.commit(batch)
        left = try await Library(root: root, now: { later }).notebooks().count
        XCTAssertEqual(left, 0)
    }

    func testARefusedCommitWritesNothing() async throws {
        try FileManager.default.copyItem(at: fixture("library-v2/folio.sqlite"), to: root.appendingPathComponent("folio.sqlite"))
        let library = try Library(root: root)
        try await connect(library)
        let before = try await library.load(only: nil), row = try XCTUnwrap(before.rows.first { $0.type == .annotation }), book = try XCTUnwrap(before.rows.first { $0.type == .book })
        for bad in [
            RowChange(type: .annotation, id: row.id, data: nil, was: Doc(text: "{}")), RowChange(type: .annotation, id: "other", data: row.data, was: row.data),
            RowChange(type: .annotation, id: row.id, data: row.data, was: nil), RowChange(type: .book, id: book.id, data: nil, was: book.data),
        ] {
            var batch = SyncBatch()
            batch.rows = [bad]
            batch.uploaded = ["x"]
            let done = try await library.commit(batch), after = try await library.load(only: nil)
            XCTAssertFalse(done)
            XCTAssertEqual(after.rows.count, before.rows.count)
            XCTAssertTrue(after.uploaded.isEmpty)
        }
    }

    func testChangesOfSyncAreNotThoseOfTheReader() async throws {
        try FileManager.default.copyItem(at: fixture("library-v2/folio.sqlite"), to: root.appendingPathComponent("folio.sqlite"))
        let library = try Library(root: root), count = await library.changeCount()
        try await connect(library)
        let same = await library.changeCount()
        XCTAssertEqual(same, count)
        let notes = try await library.annotations()
        try await library.save(notes[0])
        let more = await library.changeCount()
        XCTAssertGreaterThan(more, count)
    }

    func testABookWithoutItsFileStopsABackupAndComesBackByImport() async throws {
        let library = try Library(root: root)
        guard case .added(let book) = try await library.importFile(at: fixture("english.pdf"), name: "From the web.pdf", address: "https://example.org/a.pdf") else { return XCTFail() }
        XCTAssertEqual([book.source, book.edition.fileName], ["https://example.org/a.pdf", "From the web.pdf"])
        try FileManager.default.removeItem(at: library.file(of: book.edition))
        let missing = try await library.missingFiles()
        XCTAssertEqual(missing, [book.edition])
        let target = root.appendingPathComponent("b.folio")
        do {
            try await library.backUp(to: target)
            XCTFail("must fail")
        } catch { XCTAssertEqual(error as? BackupError, .missingFiles(1)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        guard case .duplicate = try await library.importFile(at: fixture("english.pdf")) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: library.file(of: book.edition)), try Data(contentsOf: fixture("english.pdf")))
        try await library.backUp(to: target)
    }

    private func raw(_ file: URL, _ sql: String) throws -> String {
        let task = Process(), out = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        task.arguments = [file.path, sql]
        task.standardOutput = out
        try task.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
