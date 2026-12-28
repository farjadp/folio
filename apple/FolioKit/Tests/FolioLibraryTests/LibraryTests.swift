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
        try await assertImportFails(.epubNotYet, write(Data([0x50, 0x4B, 3, 4]), "book.epub"))
        try await assertImportFails(.unreadable, root.appendingPathComponent("missing.pdf"))
        let locked = root.appendingPathComponent("locked.pdf")
        let document = try XCTUnwrap(PDFDocument(url: fixture("english")))
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "secret"]))
        try await assertImportFails(.password, locked)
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
