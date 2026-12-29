import FolioCore
@testable import FolioLibrary
import ImageIO
import XCTest

/// Notebooks that belong to no book.
final class NotebookLibraryTests: XCTestCase {
    private var root: URL!
    private let time = "2026-12-28T10:00:00.000Z", later = "2026-12-28T11:00:00.000Z"
    private let tables = ["notebooks", "notebookPages", "notebookPlaces", "notebookInk", "notebookItems"]
    private let older = ["books", "positions", "bookmarks", "annotations", "ink", "sessions", "sheets", "sheetInk", "sheetItems"]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func fixture(_ path: String) throws -> URL { try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/\(path)") }
    private func library(_ name: String = "library") throws -> Library { try Library(root: root.appendingPathComponent(name)) }
    private func notebook(_ id: String = "n", _ title: String = "دفتر زبان", order: Double = 1) -> Notebook {
        Notebook(id: id, title: title, cover: .sage, direction: .rtl, order: order, createdAt: time, updatedAt: time)
    }
    private func page(_ id: String, _ order: Double, in notebook: String = "n", text: String = "") -> NotebookPage {
        NotebookPage(id: id, notebookId: notebook, order: order, text: text, createdAt: time, updatedAt: time)
    }
    private func stroke(_ id: String, on page: NotebookPage) -> SheetStroke {
        SheetStroke(id: id, editionId: page.notebookId, sheetId: page.id, tool: .pen, color: "#254778", width: 0.003, points: [[0.1, 0.1, 0.5], [0.4, 1.2, 0.7]], order: 1, createdAt: time)
    }
    private func item(_ id: String, on page: NotebookPage, _ asset: SheetAsset? = nil) -> SheetItem {
        SheetItem(
            id: id, editionId: page.notebookId, sheetId: page.id, kind: asset == nil ? .text : .image, x: 0.5, y: 0.4, w: 0.6, h: 0.1, order: 1,
            text: asset == nil ? "می‌روم" : nil, font: "hand", size: 0.03, asset: asset, createdAt: time, updatedAt: time)
    }
    private func picture(_ shade: CGFloat = 0.6) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: shade, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        let out = NSMutableData(), target = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return out as Data
    }
    /// A notebook with two pages, ink, a text box, a picture and a place.
    @discardableResult private func fill(_ library: Library) async throws -> SheetAsset {
        let a = page("a", 1, text: "می‌روم, to go"), b = page("b", 2)
        try await library.save(notebooks: [notebook()], pages: [a, b])
        try await library.changeNotebookInk(add: [stroke("k", on: a), stroke("m", on: b)], remove: [])
        let asset = try await library.addPicture(picture())
        try await library.changeNotebookItems(add: [item("t", on: a), item("p", on: b, asset)], remove: [])
        try await library.save(NotebookPlace(notebookId: "n", pageId: "b", updatedAt: later))
        return asset
    }
    private func dump(_ file: URL, _ tables: [String]) throws -> [String: [[String]]] {
        let raw = try RawDatabase(file)
        return try Dictionary(uniqueKeysWithValues: tables.map { ($0, try raw.rows("SELECT * FROM \($0) ORDER BY 1")) })
    }
    /// The fields of a record have no order of their own.
    private func dump(_ name: String = "library") throws -> [String: [[String]]] {
        try dump(root.appendingPathComponent("\(name)/folio.sqlite"), tables).mapValues { rows in
            try rows.map { $0.dropLast() + [String(decoding: try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: Data($0.last!.utf8)), options: .sortedKeys), as: UTF8.self)] }
        }
    }

    // MARK: Migration

    /// Every version that was ever written. 2 is Folio 0.1.0, 3 and 4 come from the margins; each file was made by the code of its time.
    func testEveryOlderLibraryMovesToThisVersionAndLosesNothing() async throws {
        for version in 2 ... 4 {
            let name = "v\(version)", folder = root.appendingPathComponent(name), file = folder.appendingPathComponent("folio.sqlite")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: fixture("library-v\(version)/folio.sqlite"), to: file)
            if version == 4 { try FileManager.default.copyItem(at: fixture("library-v4/pictures"), to: folder.appendingPathComponent("pictures")) }
            let has = older.filter { ($0 != "sheets" && $0 != "sheetInk" || version > 2) && ($0 != "sheetItems" || version > 3) }
            XCTAssertEqual(try RawDatabase(file).rows("PRAGMA user_version"), [["\(version)"]])
            let before = try dump(file, has)
            XCTAssertFalse(before["books"]!.isEmpty)

            let library = try library(name)
            let none = try await library.notebooks()
            XCTAssertEqual(none, [])
            try await fill(library)
            XCTAssertEqual(try RawDatabase(file).rows("PRAGMA user_version"), [["6"]])
            XCTAssertEqual(try RawDatabase(file).rows("PRAGMA integrity_check"), [["ok"]])
            XCTAssertEqual(try RawDatabase(file).rows("PRAGMA foreign_key_check"), [])
            XCTAssertEqual(try dump(file, has), before, name)
            for asset in try await library.sheetItems().compactMap(\.asset) { XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(of: asset).path)) }
        }
    }

    /// Version 5 had the notebooks and no server yet.
    func testVersionFiveKeepsItsNotebooks() async throws {
        try await fill(library())
        let file = root.appendingPathComponent("library/folio.sqlite"), before = try dump()
        do {
            let old = try Database(url: file)
            for table in ["syncEntries", "syncDeletions", "syncUploaded", "syncMeta"] { try old.execute("DROP TABLE \(table)") }
            try old.execute("PRAGMA user_version = 5")
        }
        let pages = try await library().notebookPages()
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(try RawDatabase(file).rows("PRAGMA user_version"), [["6"]])
        XCTAssertEqual(try RawDatabase(file).rows("PRAGMA integrity_check"), [["ok"]])
        XCTAssertEqual(try dump(), before)
    }

    func testABackupOfVersionFourComesBackWhole() async throws {
        let library = try library()
        let result = try await library.restore(from: fixture("library-v4/backup.folio"))
        XCTAssertTrue(result == (1, 1, 0))
        let items = try await library.sheetItems(), notebooks = try await library.notebooks()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(notebooks, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(of: try XCTUnwrap(items.compactMap(\.asset).first)).path))
    }

    // MARK: Storage

    func testNotebooksSurviveARestartAndAreNoBooks() async throws {
        let asset = try await fill(library())
        let library = try library()
        let notebooks = try await library.notebooks(), pages = try await library.notebookPages(), places = try await library.notebookPlaces()
        let ink = try await library.notebookInk(of: "n"), items = try await library.notebookItems()
        XCTAssertEqual(notebooks, [notebook()])
        XCTAssertEqual(pages, [page("a", 1, text: "می‌روم, to go"), page("b", 2)])
        XCTAssertEqual(places.map(\.pageId), ["b"])
        XCTAssertEqual(ink.map(\.id), ["k", "m"])
        XCTAssertEqual(Set(items.map(\.id)), ["t", "p"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(of: asset).path), "a picture in a notebook is in use")

        let books = try await library.books(), sheets = try await library.sheets(), sheetItems = try await library.sheetItems(), inked = try await library.inkedSheets()
        XCTAssertTrue(books.isEmpty && sheets.isEmpty && sheetItems.isEmpty && inked.isEmpty)
    }

    func testDeletingForGoodTakesOnlyWhatBelongsToIt() async throws {
        let library = try library()
        try await fill(library)
        let other = page("x", 1, in: "o")
        try await library.save(notebooks: [notebook("o", "Myth")], pages: [other])
        try await library.changeNotebookInk(add: [stroke("z", on: other)], remove: [])
        try await library.deleteNotebookPage("a")
        XCTAssertEqual(try dump().mapValues(\.count), ["notebooks": 2, "notebookPages": 2, "notebookPlaces": 1, "notebookInk": 2, "notebookItems": 1])
        try await library.deleteNotebook("n")
        XCTAssertEqual(try dump().mapValues(\.count), ["notebooks": 1, "notebookPages": 1, "notebookPlaces": 0, "notebookInk": 1, "notebookItems": 0])
    }

    /// A deleted notebook waits thirty days.
    func testADeletedNotebookWaitsBeforeItGoes() async throws {
        let first = try library()
        let asset = try await fill(first)
        var gone = notebook()
        gone.deletedAt = "2026-12-28T10:00:00.000Z"
        try await first.save(notebooks: [gone, notebook("o", "Other")])
        let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T10:00:00Z"))
        func open(after days: Double) throws -> Library { try Library(root: root.appendingPathComponent("library"), now: { day.addingTimeInterval(days * 86400) }) }
        var left = try await open(after: 29.9).notebooks()
        XCTAssertEqual(left.map(\.id), ["n", "o"])
        let library = try open(after: 30.1)
        left = try await library.notebooks()
        XCTAssertEqual(left.map(\.id), ["o"])
        XCTAssertEqual(try dump().mapValues(\.count), ["notebooks": 1, "notebookPages": 0, "notebookPlaces": 0, "notebookInk": 0, "notebookItems": 0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.file(of: asset).path))
    }

    func testAnOlderPlaceDoesNotReplaceANewerOne() async throws {
        let library = try library()
        try await fill(library)
        try await library.save(NotebookPlace(notebookId: "n", pageId: "a", updatedAt: time))
        let places = try await library.notebookPlaces()
        XCTAssertEqual(places.map(\.pageId), ["b"])
    }

    // MARK: Crash

    func testAStepThatFailsHalfwayChangesNothing() async throws {
        let library = try library()
        try await fill(library)
        let before = try dump()
        var renamed = notebook()
        renamed.title = "half"
        let steps: [() async throws -> Void] = [
            { try await library.save(notebooks: [renamed], pages: [self.page("c", 3), self.page("lost", 1, in: "nowhere")]) },
            { try await library.changeNotebookInk(add: [self.stroke("new", on: self.page("a", 1)), self.stroke("lost", on: self.page("nowhere", 1))], remove: ["k"]) },
            { try await library.changeNotebookItems(add: [self.item("lost", on: self.page("nowhere", 1))], remove: ["t", "p"]) },
        ]
        for step in steps {
            do {
                try await step()
                XCTFail("saved")
            } catch {}
        }
        XCTAssertEqual(try dump(), before)
    }

    /// The app is killed: the files stay as they are at that moment, with the write-ahead log beside the database.
    func testWritingSurvivesAKilledApp() async throws {
        let library = try library()
        try await fill(library)
        try await library.save(pages: [page("a", 1, text: "the last words")])
        let from = root.appendingPathComponent("library"), copy = root.appendingPathComponent("killed")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in ["folio.sqlite", "folio.sqlite-wal", "pictures"] { try FileManager.default.copyItem(at: from.appendingPathComponent(name), to: copy.appendingPathComponent(name)) }
        let log = copy.appendingPathComponent("folio.sqlite-wal")
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int)
        XCTAssertGreaterThan(size, 0, "nothing was waiting in the log, so this test says nothing")

        // Killed in the middle of writing the last change: the log ends too early.
        let torn = root.appendingPathComponent("torn")
        try FileManager.default.copyItem(at: copy, to: torn)
        let handle = try FileHandle(forWritingTo: torn.appendingPathComponent("folio.sqlite-wal"))
        try handle.truncate(atOffset: UInt64(size - 100))
        try handle.close()

        let after = try self.library("killed")
        let pages = try await after.notebookPages(), ink = try await after.notebookInk(of: "n")
        XCTAssertEqual(pages.map(\.text), ["the last words", ""])
        XCTAssertEqual(ink.count, 2)

        let before = try self.library("torn")
        let earlier = try await before.notebookPages(), items = try await before.notebookItems()
        XCTAssertEqual(earlier.map(\.text), ["می‌روم, to go", ""], "only the change that was cut off is missing")
        XCTAssertEqual(items.count, 2)
        for name in ["killed", "torn"] { XCTAssertEqual(try RawDatabase(root.appendingPathComponent("\(name)/folio.sqlite")).rows("PRAGMA integrity_check"), [["ok"]]) }
    }

    // MARK: Backup

    func testABackupCarriesNotebooksThereAndBack() async throws {
        let one = try library()
        _ = try await one.importFile(at: fixture("english.pdf"))
        let asset = try await fill(one)
        var gone = notebook("g", "Gone", order: 2)
        gone.deletedAt = time
        try await one.save(notebooks: [gone])
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        // Lets a script give the same file to older code.
        if let copy = ProcessInfo.processInfo.environment["FOLIO_KEEP_NOTEBOOKS"] { try FileManager.default.copyItem(atPath: file.path, toPath: copy) }
        XCTAssertEqual(try ZipReader(url: file).names.filter { $0.hasPrefix("pictures/") }, ["pictures/\(asset.sha256)"])

        let two = try library("two")
        let result = try await two.restore(from: file)
        XCTAssertTrue(result == (1, 0, 2))
        let all = try dump()
        XCTAssertEqual(try dump("two"), all)
        XCTAssertEqual(try Data(contentsOf: two.file(of: asset)), try Data(contentsOf: one.file(of: asset)))
        let books = try await two.books(), same = try await one.books()
        XCTAssertEqual(books, same, "a notebook is never a book")
        let second = try await two.restore(from: file)
        XCTAssertTrue(second == (0, 0, 0))
        XCTAssertEqual(try dump("two"), all)
    }

    func testARestoreKeepsWhatIsNewerHere() async throws {
        let one = try library(), two = try library("two")
        try await fill(one)
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        _ = try await two.restore(from: file)
        var renamed = notebook(), written = page("a", 1, text: "newer")
        renamed.title = "New name"
        renamed.updatedAt = later
        written.updatedAt = later
        try await two.save(notebooks: [renamed], pages: [written, page("c", 3)])
        try await two.save(NotebookPlace(notebookId: "n", pageId: "c", updatedAt: "2026-12-29T10:00:00.000Z"))
        // Deleted for good after the backup: the backup is there to bring it back.
        try await two.deleteNotebookPage("b")
        _ = try await two.restore(from: file)
        let titles = try await two.notebooks().map(\.title), pages = try await two.notebookPages().sorted(by: NotebookPage.byOrder), places = try await two.notebookPlaces()
        let ink = try await two.notebookInk(of: "n")
        XCTAssertEqual(titles, ["New name"])
        XCTAssertEqual(pages.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(pages[0].text, "newer")
        XCTAssertEqual(places.map(\.pageId), ["c"])
        XCTAssertEqual(ink.map(\.id), ["k", "m"])
    }

    func testABackupWithBrokenNotebooksChangesNothing() async throws {
        let one = try library()
        let asset = try await fill(one)
        try Data("something else".utf8).write(to: one.file(of: asset))
        let file = root.appendingPathComponent("bad.folio")
        try await one.backUp(to: file)
        let two = try library("two")
        do {
            _ = try await two.restore(from: file)
            XCTFail("restored")
        } catch { XCTAssertEqual(error as? BackupError, .damaged) }
        XCTAssertTrue(try dump("two").values.allSatisfy(\.isEmpty))

        // Pointers that lead nowhere, and a name that would leave the folder.
        let manifest = BackupManifest(format: BackupManifest.format, version: 1, exportedAt: "", dataSha256: "", files: [])
        var good = LibraryData(books: [], positions: [], bookmarks: [], annotations: [], ink: [])
        XCTAssertTrue(good.isWhole(manifest))
        try await one.addNotebooks(to: &good)
        XCTAssertTrue(good.isWhole(manifest))
        let changes: [(inout LibraryData) -> Void] = [
            { $0.notebooks = nil }, { $0.notebookPages = nil }, { $0.notebookInk?[0].sheetId = "nowhere" }, { $0.notebookInk?[0].editionId = "nowhere" },
            { $0.notebookPlaces?[0].notebookId = "nowhere" }, { $0.notebookItems?[0].sheetId = "nowhere" },
            { $0.notebookItems?[1].asset?.sha256 = "../../folio.sqlite" }, { $0.notebookItems?[1].asset = nil },
        ]
        for (i, change) in changes.enumerated() {
            var bad = good
            change(&bad)
            XCTAssertFalse(bad.isWhole(manifest), "\(i)")
        }
    }
}
