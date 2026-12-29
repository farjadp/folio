import XCTest

/// Opens the generated EPUB books.
class EpubTestCase: FolioTestCase {
    func launch(_ language: String, _ books: [String], extra: [String: String] = [:]) throws -> XCUIApplication {
        let bundle = Bundle(for: Self.self)
        let paths = try books.map { name in
            let parts = name.split(separator: ".").map(String.init)
            return try XCTUnwrap(bundle.path(forResource: parts[0], ofType: parts.count > 1 ? parts[1] : "epub"))
        }
        return try launch(language: language, extra: ["FOLIO_TEST_IMPORT": paths.joined(separator: "|")].merging(extra) { $1 })
    }
    func open(_ language: String, _ book: String, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language, [book], extra: extra)
        let cover = app.buttons["book"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 20))
        cover.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 20))
        // The first page needs a web process, which a busy Mac starts slowly. The label has no comma before that.
        let set = expectation(for: NSPredicate(format: "label CONTAINS ',' OR label CONTAINS '،'"), evaluatedWith: app.staticTexts["page"])
        wait(for: [set], timeout: 90)
        return app
    }
    func page(_ app: XCUIApplication, _ start: String, timeout: TimeInterval = 40, line: UInt = #line) {
        let label = app.staticTexts["page"]
        let match = expectation(for: NSPredicate(format: "label BEGINSWITH %@", start), evaluatedWith: label)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: timeout), .completed, "expected \(start), saw \(label.label)", line: line)
    }
    func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, hold: TimeInterval = 0, speed: XCUIGestureVelocity = 700) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.72))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.66)), withVelocity: speed, thenHoldForDuration: hold)
    }

    func selectWord(_ app: XCUIApplication, line: UInt = #line) {
        for y in [0.5, 0.45, 0.55, 0.4] {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)).press(forDuration: 1.0)
            if app.buttons["Underline"].waitForExistence(timeout: 6) { return }
        }
        XCTFail("no words were selected", line: line)
    }
}
