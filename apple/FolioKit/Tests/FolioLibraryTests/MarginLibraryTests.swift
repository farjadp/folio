import FolioCore
import SQLite3
@testable import FolioLibrary
import XCTest

final class MarginLibraryTests: XCTestCase {
    private var root: URL!
    private let time = "2026-12-28T10:00:00.000Z"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func fixture(_ path: String) throws -> URL {
        try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/\(path)")
    }
    private func library(_ name: String = "library") throws -> Library { try Library(root: root.appendingPathComponent(name)) }
    private func add(_ library: Library, _ name: String = "english.pdf") async throws -> Book {
        guard case .added(let book) = try await library.importFile(at: fixture(name)) else { throw LibraryError.unsupported }
        return book
    }
    private func margin(_ book: Book, page: Int = 1, _ text: String = "") -> MarginSheet {
        MarginSheet(
            id: Margin.id(editionId: book.edition.id, page: page), editionId: book.edition.id,
            anchor: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: Margin.page(of: page))), kind: .margin, text: text, createdAt: time, updatedAt: time)
    }
    private func sheet(_ book: Book, _ id: String, ordinal: Int = 1) -> MarginSheet {
        MarginSheet(
            id: id, editionId: book.edition.id, anchor: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: 2)), kind: .sheet, ordinal: ordinal, paper: .ruled,
            createdAt: time, updatedAt: time)
    }
    private func stroke(_ on: MarginSheet, _ id: String) -> SheetStroke {
        SheetStroke(
            id: id, editionId: on.editionId, sheetId: on.id, tool: .pen, color: "#254778", opacity: 0.85, width: 0.004,
            points: [[0.1, 0.1, 0.5], [0.4, 3.2, 0.7]], order: 1, createdAt: time)
    }

    /// The library in the fixture was written by the code of version 0.1.0 (commit 620eb96), not by this code.
    func testALibraryFromVersion010LosesNothing() async throws {
        let folder = root.appendingPathComponent("library")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("files"), withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("folio.sqlite")
        try FileManager.default.copyItem(at: fixture("library-v2/folio.sqlite"), to: file)

        let tables = ["books", "positions"] + Database.perBook
        var before: [String: [[String]]] = [:]
        do {
            let raw = try RawDatabase(file)
            XCTAssertEqual(try raw.rows("PRAGMA user_version"), [["2"]])
            XCTAssertEqual(try raw.rows("SELECT name FROM sqlite_master WHERE name LIKE 'sheet%'"), [])
            for table in tables { before[table] = try raw.rows("SELECT * FROM \(table) ORDER BY 1") }
        }
        XCTAssertEqual(before.mapValues(\.count), ["books": 2, "positions": 2, "bookmarks": 2, "annotations": 6, "ink": 6, "sessions": 2])

        let library = try library()
        let books = try await library.books(), notes = try await library.annotations(), marks = try await library.bookmarks()
        let sessions = try await library.sessions(), places = try await library.positions(), sheets = try await library.sheets()
        XCTAssertEqual([books.count, notes.count, marks.count, sessions.count, places.count, sheets.count], [2, 6, 2, 2, 2, 0])
        for book in books {
            let ink = try await library.ink(of: book.edition.id)
            XCTAssertEqual(ink.count, 3)
            XCTAssertTrue(ink.allSatisfy { $0.opacity == nil })
        }
        // And the new tables work in it.
        let paper = margin(books[0], "after the update")
        try await library.save(paper)
        try await library.changeSheetInk(add: [stroke(paper, "k")], remove: [])

        let raw = try RawDatabase(file)
        XCTAssertEqual(try raw.rows("PRAGMA user_version"), [["\(Database.version)"]])
        XCTAssertEqual(try raw.rows("PRAGMA integrity_check"), [["ok"]])
        for table in tables { XCTAssertEqual(try raw.rows("SELECT * FROM \(table) ORDER BY 1"), before[table], table) }
    }

    func testABackupFromVersion010ComesBackWhole() async throws {
        let library = try library()
        let result = try await library.restore(from: fixture("library-v2/backup.folio"))
        XCTAssertTrue(result == (2, 6, 0))
        let sheets = try await library.sheets(), sessions = try await library.sessions()
        XCTAssertEqual(sheets, [])
        XCTAssertEqual(sessions.count, 2)
        for book in try await library.books() {
            let ink = try await library.ink(of: book.edition.id)
            XCTAssertEqual(ink.count, 3)
        }
    }

    func testMarginsAndSheetsSurviveARestart() async throws {
        let first = try library()
        let book = try await add(first)
        let m = margin(book, "چرا؟"), a = sheet(book, "a"), b = sheet(book, "b", ordinal: 2)
        for s in [m, a, b] { try await first.save(s) }
        try await first.changeSheetInk(add: [stroke(m, "1"), stroke(a, "2")], remove: [])

        let again = try library()
        let sheets = try await again.sheets().sorted(by: MarginSheet.byPlace), ink = try await again.sheetInk(of: book.edition.id), inked = try await again.inkedSheets()
        XCTAssertEqual(sheets, [m, a, b])
        XCTAssertEqual(Set(ink), [stroke(m, "1"), stroke(a, "2")])
        XCTAssertEqual(inked, [m.id, a.id])
        let page = try await again.ink(of: book.edition.id)
        XCTAssertEqual(page, [], "ink beside the book must not be on the page")
    }

    func testRemovingASheetTakesItsInkOnly() async throws {
        let library = try library()
        let book = try await add(library)
        let a = sheet(book, "a"), b = sheet(book, "b")
        for s in [a, b] { try await library.save(s) }
        try await library.changeSheetInk(add: [stroke(a, "1"), stroke(b, "2")], remove: [])
        // Saving a sheet again, for its text or its fold, must not touch its ink.
        var folded = b
        folded.folded = true
        try await library.save(folded)
        try await library.deleteSheet("a")
        var ink = try await library.sheetInk(of: book.edition.id)
        XCTAssertEqual(ink.map(\.id), ["2"])
        try await library.delete(book)
        ink = try await library.sheetInk(of: book.edition.id)
        let sheets = try await library.sheets()
        XCTAssertTrue(ink.isEmpty && sheets.isEmpty)
    }

    func testInkWithoutItsSheetIsRefused() async throws {
        let library = try library()
        let book = try await add(library)
        do {
            try await library.changeSheetInk(add: [stroke(sheet(book, "nowhere"), "1")], remove: [])
            XCTFail("saved")
        } catch {}
        let ink = try await library.sheetInk(of: book.edition.id)
        XCTAssertEqual(ink, [])
    }

    func testBackupCarriesMargins() async throws {
        let one = try library()
        let book = try await add(one)
        let m = margin(book, "text"), a = sheet(book, "a")
        for s in [m, a] { try await one.save(s) }
        try await one.changeSheetInk(add: [stroke(m, "1"), stroke(a, "2")], remove: [])
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        // Lets a script give the same file to version 0.1.0 and to the web code.
        if let copy = ProcessInfo.processInfo.environment["FOLIO_KEEP_MARGINS"] { try FileManager.default.copyItem(atPath: file.path, toPath: copy) }

        let two = try library("two")
        let result = try await two.restore(from: file)
        XCTAssertTrue(result == (1, 2, 0))
        let sheets = try await two.sheets().sorted(by: MarginSheet.byPlace), ink = try await two.sheetInk(of: book.edition.id)
        XCTAssertEqual(sheets, [m, a])
        XCTAssertEqual(Set(ink), [stroke(m, "1"), stroke(a, "2")])
        let second = try await two.restore(from: file)
        XCTAssertTrue(second == (0, 0, 0))
    }

    func testBackupJoinsTheMarginsOfTwoCopiesOfABook() async throws {
        let one = try library(), two = try library("two")
        let theirs = try await add(one), mine = try await add(two)
        XCTAssertNotEqual(theirs.edition.id, mine.edition.id)
        let from = margin(theirs, "theirs"), here = margin(mine, "mine"), far = margin(theirs, page: 3, "only theirs"), extra = sheet(theirs, "a")
        for s in [from, far, extra] { try await one.save(s) }
        try await one.changeSheetInk(add: [stroke(from, "1"), stroke(extra, "2")], remove: [])
        try await two.save(here)
        try await two.changeSheetInk(add: [stroke(here, "3")], remove: [])
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        for _ in 0 ..< 2 { _ = try await two.restore(from: file) }

        let sheets = try await two.sheets().sorted(by: MarginSheet.byPlace), ink = try await two.sheetInk(of: mine.edition.id)
        XCTAssertEqual(sheets.map(\.id), [here.id, "a", Margin.id(editionId: mine.edition.id, page: 3)])
        XCTAssertEqual(sheets.map(\.text), ["mine\n\ntheirs", "", "only theirs"])
        XCTAssertTrue(sheets.allSatisfy { $0.editionId == mine.edition.id && $0.anchor.moved(to: mine.edition.id) == $0.anchor })
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: ink.map { ($0.id, $0.sheetId) }), ["1": here.id, "2": "a", "3": here.id])
    }
}

/// Reads a database without Folio's own code, so nothing is moved to a new version by looking at it.
final class RawDatabase {
    private var db: OpaquePointer?
    init(_ url: URL) throws { guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw LibraryError.unreadable } }
    deinit { sqlite3_close_v2(db) }
    func rows(_ sql: String) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw LibraryError.unreadable }
        defer { sqlite3_finalize(statement) }
        var out: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append((0 ..< sqlite3_column_count(statement)).map { i in sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" })
        }
        return out
    }
}
