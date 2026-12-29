import XCTest
@testable import FolioCore

/// The same cases the TypeScript tests read. If one side changes, the other fails.
private struct Contract: Decodable {
    struct Rotated: Decodable { let point: [Double]; let rotation: Int; let display: [Double] }
    struct Search: Decodable { let text: String; let query: String; let start: Int; let end: Int }
    struct Anchor: Decodable {
        struct Expected: Decodable { let start: Int; let status: String }
        let text: String, start: Int, end: Int, quote: String, prefix: String, suffix: String, progression: Double
        let expect: Expected
    }
    struct Plain: Decodable { let text: String; let expect: String }
    struct Title: Decodable { let title: String; let file: String; let expect: String }
    struct Markdown: Decodable { let book: Book; let notes: [Annotation]; let expect: String }
    let rotation: [Rotated], search: [Search], anchor: [Anchor], title: [Title], plain: [Plain], markdown: Markdown

    static func load() throws -> Contract {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try JSONDecoder().decode(Contract.self, from: Data(contentsOf: root.appendingPathComponent("packages/core/fixtures/contract-v1.json")))
    }
}

final class ContractTests: XCTestCase {
    func testRotation() throws {
        let cases = try Contract.load().rotation
        XCTAssertEqual(cases.count, 4)
        for c in cases {
            let r = Rotation(degrees: c.rotation)
            let shown = NormPoint(c.point[0], c.point[1]).toDisplay(r)
            XCTAssertEqual(shown.x, c.display[0], accuracy: 1e-10)
            XCTAssertEqual(shown.y, c.display[1], accuracy: 1e-10)
            let back = shown.fromDisplay(r)
            XCTAssertEqual(back.x, c.point[0], accuracy: 1e-10)
            XCTAssertEqual(back.y, c.point[1], accuracy: 1e-10)
        }
    }

    func testSearch() throws {
        let cases = try Contract.load().search
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let hit = try XCTUnwrap(searchText(c.text, c.query).first, c.query)
            XCTAssertEqual([hit.start, hit.end], [c.start, c.end], c.query)
        }
    }

    func testAnchor() throws {
        let cases = try Contract.load().anchor
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let r = resolveTextAnchor(in: c.text, start: c.start, end: c.end, quote: c.quote, prefix: c.prefix, suffix: c.suffix, progression: c.progression)
            XCTAssertEqual(r.start, c.expect.start, c.text)
            XCTAssertEqual(r.status.rawValue, c.expect.status, c.text)
        }
    }

    func testPlainLetters() throws {
        for c in try Contract.load().plain { XCTAssertEqual(plainArabic(c.text), c.expect) }
    }

    func testBookTitles() throws {
        for c in try Contract.load().title { XCTAssertEqual(bookTitle(c.title, fileName: c.file), c.expect) }
    }

    func testMarkdownIsTheSameAsOnTheWeb() throws {
        let c = try Contract.load().markdown
        XCTAssertEqual(notesToMarkdown(c.book, c.notes), c.expect)
    }

    func testFileNames() {
        XCTAssertEqual(safeFileName("a/b: \u{202E}c?"), "a b c")
        XCTAssertEqual(safeFileName("می\u{200C}خواهم"), "می\u{200C}خواهم")
        XCTAssertEqual(safeFileName("..."), "folio")
    }

    func testLocatorJSONMatchesTheContract() throws {
        let json = #"{"v":1,"kind":"pdf","editionId":"e","pageIndex":12,"rects":[[0.1,0.2,0.4,0.05]],"quote":"x"}"#
        let locator = try JSONDecoder().decode(Locator.self, from: Data(json.utf8))
        XCTAssertEqual(locator, .pdf(PdfLocator(editionId: "e", pageIndex: 12, rects: [[0.1, 0.2, 0.4, 0.05]], quote: "x")))
        let again = try JSONSerialization.jsonObject(with: JSONEncoder().encode(locator)) as? NSDictionary
        XCTAssertEqual(again, try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
        XCTAssertThrowsError(try JSONDecoder().decode(Locator.self, from: Data(json.replacingOccurrences(of: "\"v\":1", with: "\"v\":2").utf8)))
    }

    func testDirection() {
        XCTAssertEqual(guessDirection("نقد کتاب Being and Time از هایدگر، فیلسوف آلمانی قرن بیستم"), .rtl)
        XCTAssertEqual(guessDirection("The word کتاب means book in Persian"), .ltr)
        XCTAssertEqual(guessDirection("123"), .ltr)
    }

    /// The same cases as in core.test.ts.
    func testPdfDirection() {
        let cases: [(sample: String, title: String, fileName: String, expected: Direction)] = [
            ("", "تاریخ یک شهر", "scan0001.pdf", .rtl),
            ("", "", "تاریخ یک شهر.pdf", .rtl),
            ("", "Untitled scan by Some Scanner 2000", "تاریخ شهر.pdf", .rtl),
            ("- 1 -", "تاریخ یک شهر", "scan.pdf", .rtl),
            ("www.example.com www.example.com www.example.com www.example.com www.example.com ", "", "تاریخ.pdf", .rtl),
            ("تاریخ", "History", "history.pdf", .rtl),
            ("- 1 -", "A History", "a history.pdf", .ltr),
            ("", "", "tarikh_shahr.pdf", .ltr),
            ("Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. ", "کتاب", "کتاب.pdf", .ltr),
        ]
        for c in cases { XCTAssertEqual(guessPdfDirection(sample: c.sample, title: c.title, fileName: c.fileName), c.expected, "\(c)") }
    }

    func testSpreads() {
        // Cover alone, then 1-2, 3-4.
        XCTAssertEqual(Spread.next(after: 0, count: 5, twoUp: true), 1)
        XCTAssertEqual(Spread.next(after: 2, count: 5, twoUp: true), 3)
        XCTAssertNil(Spread.next(after: 4, count: 5, twoUp: true))
        XCTAssertEqual(Spread.previous(before: 4, twoUp: true), 1)
        XCTAssertEqual(Spread.previous(before: 2, twoUp: true), 0)
        XCTAssertNil(Spread.previous(before: 0, twoUp: true))
        XCTAssertEqual(Spread.pages(at: 2, count: 5, twoUp: true), 1 ... 2)
        XCTAssertEqual(Spread.pages(at: 3, count: 4, twoUp: true), 3 ... 3)
        XCTAssertEqual(Spread.next(after: 1, count: 5, twoUp: false), 2)
        XCTAssertNil(Spread.next(after: 0, count: 1, twoUp: true))
    }
}
