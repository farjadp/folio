import XCTest
@testable import FolioCore

/// The same cases as margins.test.ts.
private struct Fixture: Decodable {
    struct Page: Decodable { let page: Int; let margin: Int; let id: String }
    struct Join: Decodable { let mine: String; let other: String; let expect: String }
    let page: [Page], join: [Join], sheets: [MarginSheet], sheetInk: [SheetStroke]
}

final class MarginsTests: XCTestCase {
    private func data(_ name: String = "margins-v1") throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("packages/core/fixtures/\(name).json"))
    }

    func testPagesNamesAndJoinedTexts() throws {
        let f = try JSONDecoder().decode(Fixture.self, from: data())
        XCTAssertFalse(f.page.isEmpty)
        for c in f.page {
            XCTAssertEqual(Margin.page(of: c.page), c.margin)
            XCTAssertEqual(Margin.id(editionId: "e1", page: c.page), c.id)
        }
        for c in f.join {
            XCTAssertEqual(Margin.join(c.mine, c.other), c.expect)
            XCTAssertEqual(Margin.join(c.expect, c.other), c.expect, "repeating must add nothing")
        }
    }

    func testRecordsKeepEveryField() throws {
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data()) as? [String: Any])
        let f = try JSONDecoder().decode(Fixture.self, from: data())
        let sheets = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f.sheets)) as? NSArray
        let ink = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f.sheetInk)) as? NSArray
        XCTAssertEqual(sheets, raw["sheets"] as? NSArray)
        XCTAssertEqual(ink, raw["sheetInk"] as? NSArray)
        // A style from later is shown plain, and its name stays.
        XCTAssertEqual(f.sheets[2].paper, .plain)
        XCTAssertEqual(f.sheets[2].paperStyle, "grid")
    }

    func testItemsKeepEveryFieldAndKindsFromLater() throws {
        struct Placed: Codable { let sheets: [MarginSheet], sheetItems: [SheetItem] }
        let file = try data("items-v1"), raw = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? NSDictionary)
        let placed = try JSONDecoder().decode(Placed.self, from: file)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: JSONEncoder().encode(placed)) as? NSDictionary, raw)
        XCTAssertNil(SheetItem.Kind(rawValue: placed.sheetItems[3].kind))
        XCTAssertEqual(placed.sheetItems.sorted(by: SheetItem.byOrder).map(\.id), ["p1", "t1", "s1", "u1"])
        var turned = placed.sheetItems[1]
        turned.rotation = 90
        XCTAssertEqual(turned.bottom, turned.y + turned.w / 2, accuracy: 1e-9)
    }

    func testOldCodeCannotTakeSheetInkForPageInk() throws {
        let f = try JSONDecoder().decode(Fixture.self, from: data())
        for stroke in f.sheetInk { XCTAssertThrowsError(try JSONDecoder().decode(InkStroke.self, from: JSONEncoder().encode(stroke))) }
    }

    func testRoomBesideTheBook() throws {
        // iPad Pro 11 in landscape without the navigation: the design's 32% of the window.
        let wide = try XCTUnwrap(MarginLayout.width(room: 1122, height: 834, share: MarginLayout.share))
        XCTAssertEqual(wide / 1210, 0.32, accuracy: 0.01)
        XCTAssertTrue(MarginLayout.showsTwoPages(width: 1122 - wide, height: 700, besideMargin: true))
        XCTAssertTrue(MarginLayout.showsTwoPages(width: 850, height: 890, besideMargin: true), "iPad Pro 13")
        XCTAssertFalse(MarginLayout.showsTwoPages(width: 631, height: 674, besideMargin: true), "a wide margin leaves room for one readable page")
        XCTAssertNil(MarginLayout.width(room: 746, height: 1210, share: MarginLayout.share), "portrait")
        XCTAssertNil(MarginLayout.width(room: 650, height: 600, share: MarginLayout.share), "too narrow")
        for share in [-1, 0, 0.2, 0.5, 1, 9.0] {
            let w = try XCTUnwrap(MarginLayout.width(room: 1122, height: 834, share: share))
            XCTAssertGreaterThanOrEqual(w, MarginLayout.least)
            XCTAssertGreaterThanOrEqual(1122 - w, MarginLayout.book)
        }
    }

    func testLasso() {
        let loop = [[0.0, 0.0], [1, 0], [1, 1], [0, 1]]
        XCTAssertTrue(isInside(0.5, 0.5, of: loop))
        XCTAssertFalse(isInside(1.5, 0.5, of: loop))
        XCTAssertFalse(isInside(0.5, 0.5, of: [[0, 0], [1, 1]]))
    }

    /// An EPUB has no pages: its sheets follow the text of each chapter.
    func testSheetsOfAnEpubLieInTheOrderOfTheText() {
        func sheet(_ id: String, _ href: String, _ start: Int, _ ordinal: Int) -> MarginSheet {
            let place = EpubLocator(editionId: "e", href: href, start: start, end: start + 4, quote: "word", prefix: "", suffix: "", progression: 0)
            return MarginSheet(id: id, editionId: "e", anchor: .epub(place), kind: .sheet, ordinal: ordinal, createdAt: "2026-12-28T0\(ordinal):00:00.000Z", updatedAt: "")
        }
        let all = [sheet("e", "c10.xhtml", 1, 5), sheet("d", "c2.xhtml", 3, 1), sheet("b", "c1.xhtml", 90, 2), sheet("a", "c1.xhtml", 5, 4), sheet("c", "c1.xhtml", 90, 3)]
        XCTAssertEqual(all.sorted(by: MarginSheet.byPlace).map(\.id), ["a", "b", "c", "d", "e"])
        XCTAssertTrue(all[2].isBeside(all[4]), "two sheets at one place")
        XCTAssertFalse(all[2].isBeside(all[3]), "not every sheet of the book")
    }
}
