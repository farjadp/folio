import XCTest
@testable import FolioCore

/// The same cases as notebooks.test.ts.
private struct Fixture: Decodable {
    struct Between: Decodable { let before: Double?; let after: Double?; let expect: Double? }
    let between: [Between], sorted: [String]
    let notebooks: [Notebook], notebookPages: [NotebookPage], notebookPlaces: [NotebookPlace], notebookInk: [SheetStroke], notebookItems: [SheetItem]
}

final class NotebooksTests: XCTestCase {
    private func data() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("packages/core/fixtures/notebooks-v1.json"))
    }

    func testOrder() throws {
        let f = try JSONDecoder().decode(Fixture.self, from: data())
        XCTAssertFalse(f.between.isEmpty)
        for c in f.between { XCTAssertEqual(Order.between(c.before, c.after), c.expect) }
        XCTAssertEqual(f.notebookPages.reversed().sorted(by: NotebookPage.byOrder).map(\.id), f.sorted)
    }

    func testRecordsKeepEveryField() throws {
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data()) as? [String: Any])
        let f = try JSONDecoder().decode(Fixture.self, from: data())
        func same(_ value: some Encodable, _ key: String) throws {
            XCTAssertEqual(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSArray, raw[key] as? NSArray, key)
        }
        try same(f.notebooks, "notebooks")
        try same(f.notebookPages, "notebookPages")
        try same(f.notebookPlaces, "notebookPlaces")
        try same(f.notebookInk, "notebookInk")
        try same(f.notebookItems, "notebookItems")
        // From a later Folio: shown as the plain choice, and the name stays.
        XCTAssertEqual(f.notebooks[1].colour, .navy)
        XCTAssertEqual(f.notebooks[1].cover, "a colour of tomorrow")
        XCTAssertEqual(f.notebooks[1].paper, .plain)
        XCTAssertEqual(f.notebooks[1].paperStyle, "squared")
    }

    private func page(_ id: String, _ order: Double) -> NotebookPage { NotebookPage(id: id, notebookId: "n", order: order, createdAt: "", updatedAt: "") }
    private func after(_ changed: [NotebookPage], _ row: [NotebookPage]) -> [String] {
        var all = Dictionary(uniqueKeysWithValues: row.map { ($0.id, $0) })
        for c in changed { all[c.id] = c }
        return all.values.sorted(by: NotebookPage.byOrder).map(\.id)
    }

    func testMovingAPageChangesOneRecord() {
        let row = [page("a", 1), page("b", 2), page("c", 3)]
        for (index, expect) in [(0, ["c", "a", "b"]), (1, ["a", "c", "b"]), (2, ["a", "b", "c"]), (99, ["a", "b", "c"]), (-1, ["c", "a", "b"])] {
            let changed = Order.place(row[2], at: index, in: row)
            XCTAssertEqual(changed.count, 1)
            XCTAssertEqual(after(changed, row), expect)
        }
        XCTAssertEqual(after(Order.place(page("new", 0), at: 1, in: row), row), ["a", "new", "b", "c"])
        XCTAssertEqual(Order.place(page("new", 7), at: 0, in: []).map(\.order), [1])
    }

    func testARowWithNoRoomIsNumberedAgain() {
        // Two devices gave two pages the same place.
        let row = [page("a", 1), page("b", 1), page("c", 5)]
        let changed = Order.place(page("new", 0), at: 1, in: row)
        XCTAssertEqual(after(changed, row), ["a", "new", "b", "c"])
        XCTAssertEqual(Set(changed.map(\.id)), ["new", "b", "c"], "a already has its number")
        // Again and again at the same place.
        var pages = [page("first", 1), page("last", 2)]
        for i in 0 ..< 200 {
            for c in Order.place(page("p\(i)", 0), at: 1, in: pages) {
                if let at = pages.firstIndex(where: { $0.id == c.id }) { pages[at] = c } else { pages.append(c) }
            }
            pages.sort(by: NotebookPage.byOrder)
        }
        XCTAssertEqual(pages.map(\.id), ["first"] + (0 ..< 200).reversed().map { "p\($0)" } + ["last"])
    }
}
