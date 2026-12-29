import CoreText
import FolioCore
@testable import FolioLibrary
import PDFKit
import XCTest

final class LibraryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "pdf"))
    }
    private func library() throws -> Library { try Library(root: root.appendingPathComponent("library")) }
    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
    private func add(_ library: Library, _ url: URL) async throws -> Book {
        guard case .added(let book) = try await library.importFile(at: url) else { throw XCTSkip("expected a new book") }
        return book
    }
    private func assertImportFails(_ expected: LibraryError, _ url: URL, line: UInt = #line) async throws {
        let library = try library()
        do {
            _ = try await library.importFile(at: url)
            XCTFail("imported", line: line)
        } catch { XCTAssertEqual(error as? LibraryError, expected, line: line) }
        let books = try await library.books()
        XCTAssertTrue(books.isEmpty, line: line)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("library/files").path), [], line: line)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("library/incoming").path), [], line: line)
    }

    func testImportKeepsTheOriginalByteForByte() async throws {
        let source = try fixture("english")
        let before = try Data(contentsOf: source)
        let library = try library()
        let book = try await add(library, source)
        XCTAssertEqual(book.title, "Margins")
        XCTAssertEqual(book.direction, .ltr)
        XCTAssertTrue(try XCTUnwrap(book.cover).hasPrefix("data:image/jpeg;base64,"))
        XCTAssertEqual(try Data(contentsOf: library.file(of: book.edition)), before)
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertEqual(book.edition.sizeBytes, before.count)

        // Still there for the next launch.
        let books = try await self.library().books()
        XCTAssertEqual(books, [book])
    }

    func testPersianBookOpensRightToLeft() async throws {
        let book = try await add(try library(), try fixture("persian"))
        XCTAssertEqual(book.direction, .rtl)
        XCTAssertEqual(book.title, "حاشیه‌نویسی")
    }

    func testScannedBookHasNoTextButImports() async throws {
        let library = try library()
        let book = try await add(library, try fixture("scanned"))
        XCTAssertNotNil(book.cover)
        let hits = try await PdfSearch(url: library.file(of: book.edition)).find("scanned")
        XCTAssertEqual(hits, [])
    }

    /// Pages without words, like a scan. `stray` is the little text a scanner or a website leaves on each page.
    private func scan(_ name: String, title: String? = nil, stray: String? = nil) throws -> URL {
        let url = root.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let info = title.map { [kCGPDFContextTitle: $0] as CFDictionary }
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, info))
        for page in 0 ..< 5 {
            context.beginPDFPage(nil)
            // Makes every file a different book.
            context.fill(CGRect(x: 20, y: 20, width: 100 + name.unicodeScalars.reduce(page) { $0 + Int($1.value) % 97 }, height: 30))
            if let stray {
                context.textPosition = CGPoint(x: 40, y: 300)
                let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: stray, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    func testAScanTakesItsDirectionFromItsNames() async throws {
        let library = try library()
        func direction(_ url: URL) async throws -> Direction { try await add(library, url).direction }

        let titled = try await direction(scan("scan0001.pdf", title: "تاریخ یک شهر"))
        XCTAssertEqual(titled, .rtl, "Persian title")
        let named = try await direction(scan("تاریخ یک شهر.pdf"))
        XCTAssertEqual(named, .rtl, "Persian file name, no title")
        let scanner = try await direction(scan("تاریخ شهر.pdf", title: "Untitled scan by Some Scanner 2000"))
        XCTAssertEqual(scanner, .rtl, "Persian file name behind a scanner's title")
        let digits = try await direction(scan("scan0002.pdf", title: "تاریخ یک شهر", stray: "- 1"))
        XCTAssertEqual(digits, .rtl, "Characters without a letter")
        let mark = try await direction(scan("تاریخ.pdf", stray: "www.example.com"))
        XCTAssertEqual(mark, .rtl, "A website's mark on every page")

        let english = try await direction(scan("a history.pdf", title: "A History", stray: "- 1"))
        XCTAssertEqual(english, .ltr, "English scan")
        let latin = try await direction(scan("tarikh_shahr.pdf"))
        XCTAssertEqual(latin, .ltr, "A Latin name says nothing; the reader corrects it in the details")
    }

    func testTheTextOfABookCountsMoreThanItsName() async throws {
        let url = root.appendingPathComponent("کتاب انگلیسی.pdf")
        try FileManager.default.copyItem(at: fixture("english"), to: url)
        let book = try await add(try library(), url)
        XCTAssertEqual(book.direction, .ltr)
    }

    func testSameFileIsNotAddedTwice() async throws {
        let library = try library()
        let first = try await add(library, try fixture("english"))
        let copy = try write(Data(contentsOf: fixture("english")), "other name.pdf")
        guard case .duplicate(let found) = try await library.importFile(at: copy) else { return XCTFail("added twice") }
        XCTAssertEqual(found, first)
        let count = try await library.books().count
        XCTAssertEqual(count, 1)
    }

    func testBadFilesAreRefusedAndLeaveNothingBehind() async throws {
        try await assertImportFails(.unsupported, write(Data("hello".utf8), "a.pdf"))
        try await assertImportFails(.corrupt, write(Data(), "empty.pdf"))
        try await assertImportFails(.corrupt, write(Data("%PDF-1.7\nnothing else".utf8), "broken.pdf"))
        try await assertImportFails(.corrupt, write(Data([0x50, 0x4B, 3, 4]), "book.epub"))
        try await assertImportFails(.unreadable, root.appendingPathComponent("missing.pdf"))
        let locked = root.appendingPathComponent("locked.pdf")
        let document = try XCTUnwrap(PDFDocument(url: fixture("english")))
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "secret"]))
        try await assertImportFails(.password, locked)
    }

    func testTheBytesDecideNotTheName() async throws {
        let library = try library()
        let data = try Data(contentsOf: fixture("english"))
        for (i, name) in ["no extension", "book.bin", "UPPER.PDF", "کتاب حاشیه‌نویسی.pdf"].enumerated() {
            let book = try await add(library, write(data + Data("\n%\(i)\n".utf8), name))
            XCTAssertEqual(book.edition.fileName, name)
        }
        // Locked against changes only. Anyone may read it.
        let document = try XCTUnwrap(PDFDocument(data: data))
        let locked = root.appendingPathComponent("owner.pdf")
        XCTAssertTrue(document.write(to: locked, withOptions: [.ownerPasswordOption: "secret"]))
        _ = try await add(library, locked)
    }

    func testAWaitingImportCanBeCancelledAndBlocksNothing() async throws {
        let library = try library()
        let book = try await add(library, try fixture("english"))
        let source = try write(Data(contentsOf: fixture("persian")), "slow.pdf")
        // Someone else is still writing the file, as while it is being downloaded.
        let held = DispatchSemaphore(value: 0), free = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            NSFileCoordinator().coordinate(writingItemAt: source, options: .forReplacing, error: nil) { _ in
                held.signal()
                free.wait()
            }
        }
        await withCheckedContinuation { go in DispatchQueue.global().async { held.wait(); go.resume() } }
        defer { free.signal() }
        let waiting = Task { try await library.importFile(at: source) }
        try await Task.sleep(for: .milliseconds(300))

        // The library still answers and saves.
        let position = ReadingPosition(editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: 2)), progress: 0.5, label: "", updatedAt: isoStamp(Date()))
        try await library.savePosition(position)
        let saved = try await library.positions()
        XCTAssertEqual(saved[book.edition.id], position)

        waiting.cancel()
        do {
            _ = try await waiting.value
            XCTFail("not cancelled")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        let count = try await library.books().count
        XCTAssertEqual(count, 1)
    }

    func testOnlyCopiesMadeForFolioAreDeleted() throws {
        let box = root.appendingPathComponent("Documents/Inbox", isDirectory: true), dropped = root.appendingPathComponent("tmp/dropped", isDirectory: true)
        let own = dropped.appendingPathComponent("1", isDirectory: true), other = root.appendingPathComponent("Documents/Inbox 2", isDirectory: true)
        for folder in [box, own, other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let inbox = Inbox(folders: [box, dropped])
        let sent = try write(Data("a".utf8), "Documents/Inbox/کتاب.pdf"), drop = try write(Data("a".utf8), "tmp/dropped/1/b.pdf")
        let original = try write(Data("a".utf8), "original.pdf"), near = try write(Data("a".utf8), "Documents/Inbox 2/c.pdf")
        for file in [sent, drop, original, near, box.appendingPathComponent("../../original.pdf"), box, dropped] { inbox.remove(file) }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        XCTAssertFalse(exists(sent))
        XCTAssertFalse(exists(own), "the folder of a dropped file goes too")
        XCTAssertTrue(exists(original) && exists(near) && exists(box) && exists(dropped))

        // The app was stopped before this one was saved.
        let left = try write(Data("a".utf8), "Documents/Inbox/left.pdf")
        XCTAssertEqual(inbox.removeLeftovers(), 0, "it may have just arrived")
        XCTAssertTrue(exists(left))
        XCTAssertEqual(inbox.removeLeftovers(now: Date() + 120), 1)
        XCTAssertFalse(exists(left))
    }

    func testCancelledAndInterruptedImportsLeaveNoBook() async throws {
        let library = try library()
        let source = try fixture("english")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await library.importFile(at: source)
        }
        do {
            try await task.value
            XCTFail("not cancelled")
        } catch { XCTAssertTrue(error is CancellationError) }

        // As if the app had been stopped half way through a copy.
        let half = root.appendingPathComponent("library/incoming/half.pdf")
        try Data("%PDF-".utf8).write(to: half)
        let books = try await self.library().books()
        XCTAssertEqual(books, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: half.path))
    }

    func testPositionSurvivesAndTheLatestWins() async throws {
        let library = try library()
        let book = try await add(library, try fixture("english"))
        func position(_ page: Int, _ at: TimeInterval) -> ReadingPosition {
            ReadingPosition(
                editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)), progress: 0.5, label: "",
                updatedAt: isoStamp(Date(timeIntervalSince1970: at))
            )
        }
        try await library.savePosition(position(1, 100))
        try await library.savePosition(position(3, 100.5))
        try await library.savePosition(position(2, 100.2))
        let saved = try await self.library().positions()[book.edition.id]
        XCTAssertEqual(saved, position(3, 100.5))
        XCTAssertEqual(saved?.updatedAt, "1970-01-01T00:01:40.500Z")
    }

    func testDataFromANewerFolioIsLeftAlone() throws {
        let folder = root.appendingPathComponent("library")
        _ = try Library(root: folder)
        do { try Database(url: folder.appendingPathComponent("folio.sqlite")).execute("PRAGMA user_version = 99") }
        XCTAssertThrowsError(try Library(root: folder)) { XCTAssertEqual($0 as? LibraryError, .newerData) }
    }

    // MARK: Notes, backup

    private func note(_ book: Book, _ id: String = "n", text: String = "mine", at: String = "2026-01-01T00:00:00.000Z") -> Annotation {
        Annotation(
            id: id, editionId: book.edition.id, type: .note, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: 1, rects: [[0.1, 0.2, 0.3, 0.04]], quote: "q")),
            quote: "q", personalText: text, color: .sage, place: "Page 2", createdAt: at, updatedAt: at
        )
    }
    private func stroke(_ book: Book, _ id: String, order: Int) -> InkStroke {
        InkStroke(id: id, editionId: book.edition.id, pageIndex: 0, tool: .pen, color: "#192d42", width: 0.0035, points: [[0.1, 0.1, 0.5]], order: order, createdAt: "2026-01-01T00:00:00.000Z")
    }
    private func shared(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("packages/core/fixtures/\(name)")
    }

    func testALibraryFromTheFirstVersionKeepsItsBooks() async throws {
        let folder = root.appendingPathComponent("library")
        let book = try await add(try library(), try fixture("english"))
        do {
            let old = try Database(url: folder.appendingPathComponent("folio.sqlite"))
            for table in ["syncEntries", "syncDeletions", "syncUploaded", "syncMeta", "notebookItems", "notebookInk", "notebookPlaces", "notebookPages", "notebooks", "sheetItems", "sheetInk", "sheets"] + Database.perBook { try old.execute("DROP TABLE \(table)") }
            try old.execute("PRAGMA user_version = 1")
        }
        let library = try library()
        let books = try await library.books()
        XCTAssertEqual(books, [book])
        try await library.save(note(book))
        let notes = try await library.annotations()
        XCTAssertEqual(notes, [note(book)])
    }

    func testNotesInkAndSessionsSurviveARestart() async throws {
        let first = try library()
        let book = try await add(first, try fixture("english"))
        let mark = Bookmark(id: "b", editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: 2)), label: "Page 3", createdAt: "2026-01-01T00:00:00.000Z")
        try await first.save(mark)
        try await first.save(note(book))
        try await first.save(note(book, text: "changed", at: "2026-01-02T00:00:00.000Z"))
        try await first.changeInk(add: [stroke(book, "2", order: 2), stroke(book, "1", order: 1)], remove: [])
        try await first.changeInk(add: [stroke(book, "3", order: 3)], remove: ["2"])
        try await first.save(ReadingSession(id: "s", editionId: book.edition.id, startAt: "2026-01-01T00:00:00.000Z", activeSeconds: 12))

        let again = try library()
        let bookmarks = try await again.bookmarks(), notes = try await again.annotations(), ink = try await again.ink(of: book.edition.id)
        XCTAssertEqual(bookmarks, [mark])
        XCTAssertEqual(notes.map(\.personalText), ["changed"])
        XCTAssertEqual(ink.map(\.id), ["1", "3"])
        try await again.deleteSessions()
        try await again.deleteAnnotation("n")
        try await again.deleteBookmark("b")
        let left = try await (again.sessions().count, again.annotations().count, again.bookmarks().count)
        XCTAssertTrue(left == (0, 0, 0))
    }

    func testDetailsChangeButTheFileDoesNot() async throws {
        let library = try library()
        var book = try await add(library, try fixture("english"))
        let edition = book.edition
        book.title = "Mine"
        book.status = .finished
        book.direction = .rtl
        book.edition.sha256 = "0"
        let saved = try await library.update(book)
        XCTAssertEqual(saved.edition, edition)
        let books = try await self.library().books()
        XCTAssertEqual(books, [saved])
        XCTAssertEqual([books[0].title, books[0].status.rawValue], ["Mine", "finished"])
    }

    func testDeletingABookRemovesAllOfIt() async throws {
        let library = try library()
        let book = try await add(library, try fixture("english"))
        let other = try await add(library, try fixture("persian"))
        try await library.save(note(book))
        try await library.save(note(other, "o"))
        try await library.changeInk(add: [stroke(book, "1", order: 1)], remove: [])
        try await library.delete(book)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.file(of: book.edition).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(of: other.edition).path))
        let notes = try await library.annotations(), ink = try await library.ink(of: book.edition.id), books = try await library.books()
        XCTAssertEqual(notes.map(\.id), ["o"])
        XCTAssertEqual(ink, [])
        XCTAssertEqual(books, [other])
    }

    func testBackupBringsEverythingToAnEmptyDevice() async throws {
        let library = try library()
        let book = try await add(library, try fixture("english"))
        try await library.save(note(book))
        try await library.changeInk(add: [stroke(book, "1", order: 1)], remove: [])
        try await library.save(ReadingSession(id: "s", editionId: book.edition.id, startAt: "2026-01-01T00:00:00.000Z", activeSeconds: 12))
        let file = root.appendingPathComponent("a.folio")
        try await library.backUp(to: file)
        // Lets a script give the same file to the web code.
        if let copy = ProcessInfo.processInfo.environment["FOLIO_KEEP_BACKUP"] { try FileManager.default.copyItem(atPath: file.path, toPath: copy) }

        let empty = try Library(root: root.appendingPathComponent("other"))
        let result = try await empty.restore(from: file)
        XCTAssertTrue(result == (1, 1, 0))
        let books = try await empty.books(), notes = try await empty.annotations(), ink = try await empty.ink(of: book.edition.id), sessions = try await empty.sessions()
        XCTAssertEqual(books, [book])
        XCTAssertEqual(notes, [note(book)])
        XCTAssertEqual(ink.count, 1)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(try Data(contentsOf: empty.file(of: book.edition)), try Data(contentsOf: fixture("english")))
        // A second time adds nothing.
        let second = try await empty.restore(from: file)
        XCTAssertTrue(second == (0, 0, 0))
    }

    func testBackupMovesNotesToTheCopyAlreadyHere() async throws {
        let one = try library(), two = try Library(root: root.appendingPathComponent("two"))
        let book = try await add(one, try fixture("english")), mine = try await add(two, try fixture("english"))
        XCTAssertNotEqual(book.edition.id, mine.edition.id)
        try await one.save(note(book, text: "from the other iPad"))
        try await two.save(note(mine, "local"))
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        _ = try await two.restore(from: file)
        let books = try await two.books(), notes = try await two.annotations()
        XCTAssertEqual(books, [mine])
        XCTAssertEqual(Set(notes.map(\.id)), ["n", "local"])
        XCTAssertTrue(notes.allSatisfy { $0.editionId == mine.edition.id && $0.locator.moved(to: mine.edition.id) == $0.locator })
    }

    func testReadsABackupFromTheWebApp() async throws {
        let library = try library()
        _ = try await library.restore(from: shared("backup-v1.folio"))
        let books = try await library.books(), notes = try await library.annotations(), marks = try await library.bookmarks()
        XCTAssertEqual(books.map(\.author), ["نویسندهٔ نمونه"])
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(marks.count, 1)
        let ink = try await library.ink(of: books[0].edition.id), place = try await library.positions()
        XCTAssertEqual(ink.first?.points, [[0.1, 0.1, 0.5], [0.2, 0.15, 0.6]])
        XCTAssertEqual(place[books[0].edition.id]?.progress, 0.5)
    }

    func testADamagedBackupChangesNothing() async throws {
        let library = try library()
        let whole = try Data(contentsOf: shared("backup-v1.folio"))
        func refuse(_ data: Data, _ expected: BackupError, line: UInt = #line) async throws {
            let url = try write(data, "\(UUID().uuidString).folio")
            do {
                _ = try await library.restore(from: url)
                XCTFail("restored", line: line)
            } catch { XCTAssertEqual(error as? BackupError, expected, line: line) }
            let books = try await library.books()
            XCTAssertEqual(books, [], line: line)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("library/files").path), [], line: line)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("library/incoming").path), [], line: line)
        }
        try await refuse(Data("hello".utf8), .notFolio)
        try await refuse(whole.prefix(whole.count / 2), .notFolio)
        var book = whole
        let at = try XCTUnwrap(book.range(of: Data("not a real book".utf8)))
        book[at.lowerBound] = 0x58
        try await refuse(book, .damaged)
        var newer = whole
        newer.replaceSubrange(try XCTUnwrap(newer.range(of: Data("\"version\": 1".utf8))), with: Data("\"version\": 9".utf8))
        // The checksum of the entry no longer fits either, so it is refused before its version is believed.
        try await refuse(newer, .notFolio)
    }

    // MARK: Spike S01, PDF part

    /// What PDFKit makes of Persian text decides whether search, selection and quotes can be trusted.
    func testPdfKitReadsPersianInReadingOrder() async throws {
        let document = try XCTUnwrap(PDFDocument(url: fixture("persian")))
        let page = try XCTUnwrap(document.page(at: 0))
        print("S01 Persian page text:", (page.string ?? "").prefix(300).debugDescription)
        let search = PdfSearch(url: try fixture("persian"))
        for query in ["کتاب خواندن فقط", "پرسشی تازه", "نویسنده و خواننده", "اطلاعات"] {
            let hits = try await search.find(query)
            XCTAssertEqual(Set(hits.map(\.pageIndex)), [0, 1, 2], query)
        }
        let found = try await search.find("پرسشی")
        let hit = try XCTUnwrap(found.first)
        let selected = page.selection(for: NSRange(location: hit.hit.start, length: hit.hit.end - hit.hit.start))
        XCTAssertEqual(selected?.string.map { NormalizedText($0).units }, NormalizedText("پرسشی").units)
    }

    /// PDFs drawn by Core Text lose the zero-width non-joiner and swap paired marks when PDFKit reads them back.
    func testSearchSurvivesWhatCoreTextPdfsLose() async throws {
        let lines = ["کتاب Folio در سال 2026 منتشر شد.", "می‌خواهم «اطلاعات» را (دقیق) بخوانم."]
        let url = root.appendingPathComponent("mixed.pdf")
        var box = CGRect(x: 0, y: 0, width: 420, height: 200)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Geeza Pro" as CFString, 18, nil)
        for (i, text) in lines.enumerated() {
            var direction = CTWritingDirection.rightToLeft
            let style = withUnsafePointer(to: &direction) { value in
                var setting = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: value)
                return CTParagraphStyleCreate(&setting, 1)
            }
            let attributes = [kCTFontAttributeName: font, kCTParagraphStyleAttributeName: style] as CFDictionary
            let string = try XCTUnwrap(CFAttributedStringCreate(nil, text as CFString, attributes))
            context.textPosition = CGPoint(x: 20, y: 140 - 60 * CGFloat(i))
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        context.endPDFPage()
        context.closePDF()

        let search = PdfSearch(url: url)
        for query in ["کتاب Folio در سال 2026", "می‌خواهم", "«اطلاعات»", "(دقیق)"] {
            let hits = try await search.find(query)
            XCTAssertEqual(hits.count, 1, query)
        }
    }
}
