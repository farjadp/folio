import XCTest

/// Reading EPUB books, the way a person does it. The books are made by apple/Spikes/epub/make_books.py.
final class EpubReadingTests: FolioTestCase {
    private func launch(_ language: String, _ books: [String], extra: [String: String] = [:]) throws -> XCUIApplication {
        let bundle = Bundle(for: Self.self)
        let paths = try books.map { name in
            let parts = name.split(separator: ".").map(String.init)
            return try XCTUnwrap(bundle.path(forResource: parts[0], ofType: parts.count > 1 ? parts[1] : "epub"))
        }
        return try launch(language: language, extra: ["FOLIO_TEST_IMPORT": paths.joined(separator: "|")].merging(extra) { $1 })
    }
    private func open(_ language: String, _ book: String, extra: [String: String] = [:]) throws -> XCUIApplication {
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
    private func page(_ app: XCUIApplication, _ start: String, timeout: TimeInterval = 40, line: UInt = #line) {
        let label = app.staticTexts["page"]
        let match = expectation(for: NSPredicate(format: "label BEGINSWITH %@", start), evaluatedWith: label)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: timeout), .completed, "expected \(start), saw \(label.label)", line: line)
    }
    private func sounds(_ app: XCUIApplication) -> String { (app.staticTexts["page"].value as? String ?? "").components(separatedBy: " ")[0] }
    private func rest() { Thread.sleep(forTimeInterval: 1.2) }
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, hold: TimeInterval = 0, speed: XCUIGestureVelocity = 700) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.72))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.66)), withVelocity: speed, thenHoldForDuration: hold)
    }

    func testReadTurnAndComeBack() throws {
        var app = try open("en", "english")
        page(app, "Part 1, page 1 of")
        rest()
        keep("e1-english-landscape")
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        rest()
        XCTAssertEqual(sounds(app), "1")

        drag(app, from: 0.68, to: 0.58, hold: 0.4)
        rest()
        page(app, "Part 1, page 2 of")
        XCTAssertEqual(sounds(app), "1", "a page that falls back is silent")

        drag(app, from: 0.68, to: 0.3, hold: 0.4)
        rest()
        XCTAssertEqual(sounds(app), "2")
        // On into the next chapter, faster than the paper lands.
        for _ in 0 ..< 5 { app.buttons["Next page"].tap() }
        page(app, "Part 2")
        rest()
        XCTAssertEqual(sounds(app), "7")
        // And back over the border, to the last page of the chapter before.
        while app.staticTexts["page"].label.hasPrefix("Part 2") {
            let was = app.staticTexts["page"].label
            app.buttons["Previous page"].tap()
            let moved = expectation(for: NSPredicate(format: "label != %@", was), evaluatedWith: app.staticTexts["page"])
            wait(for: [moved], timeout: 40)
        }
        rest()
        keep("e2-last-page-of-chapter")
        app.buttons["Next page"].tap()
        page(app, "Part 2, page 1 of")

        // The contents, and the way back.
        app.buttons["Contents"].tap()
        app.buttons["Chapter 5"].firstMatch.tap()
        page(app, "Part 5, page 1 of")
        app.buttons["Back to where you were"].tap()
        page(app, "Part 2, page 1 of")
        app.buttons["Chapter 4"].firstMatch.tap()
        page(app, "Part 4, page 1 of")
        app.buttons["Contents"].tap()
        rest()
        let frames = XCTAttachment(string: app.staticTexts["page"].value as? String ?? "")
        frames.name = "frames"
        frames.lifetime = .keepAlways
        add(frames)

        app.terminate()
        app = try launch("en", [])
        app.buttons["Reading"].tap()
        page(app, "Part 4, page 1 of")

        XCUIDevice.shared.orientation = .portrait
        rest()
        page(app, "Part 4, page 1 of")
        rest()
        keep("e3-english-portrait")
    }

    func testPersianReadsFromTheRight() throws {
        let app = try open("fa", "persian")
        page(app, "بخش ۱، صفحهٔ ۱ از")
        rest()
        keep("e4-persian-landscape")
        // The left edge leads on.
        drag(app, from: 0.35, to: 0.75)
        page(app, "بخش ۱، صفحهٔ ۲ از")
        rest()
        drag(app, from: 0.75, to: 0.35)
        page(app, "بخش ۱، صفحهٔ ۱ از")
        for _ in 0 ..< 2 {
            drag(app, from: 0.35, to: 0.75)
            page(app, "بخش ۱، صفحهٔ ۲ از")
            drag(app, from: 0.75, to: 0.35)
            page(app, "بخش ۱، صفحهٔ ۱ از")
        }
        app.buttons["ظاهر"].tap()
        app.buttons["شب"].firstMatch.tap()
        rest()
        keep("e5-persian-appearance")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.02)).tap()
        rest()
        keep("e6-persian-night")
        XCUIDevice.shared.orientation = .portrait
        rest()
        rest()
        keep("e7-persian-night-portrait")
    }
}
