import XCTest

final class CoverTests: FolioTestCase {
    private func addKey() throws {
        let app = try launch(language: "en")
        app.buttons["Settings"].firstMatch.tap()
        let toggle = app.switches["ai"]
        find(toggle, in: app)
        toggle.switches.firstMatch.tap()
        find(app.buttons["openai"], in: app)
        app.buttons["openai"].tap()
        let key = app.secureTextFields["key"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("fake-key")
        app.buttons["Check and save"].tap()
        expect(app.descendants(matching: .any)["key-message"].firstMatch, "The key works and is saved.")
        app.terminate()
    }

    func testSeveralBooksGetTheirCoversOneAfterAnother() throws {
        try launch(language: "en", adding: ["english", "persian"]).terminate()
        try addKey()
        let app = try launch(language: "fa")
        let all = app.buttons["draw-covers"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        let use = app.buttons["use-cover"], draw = app.buttons["draw"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        keep("77-queue-first")
        find(draw, in: app)
        draw.tap()
        // The second button is "always".
        app.alerts.buttons.element(boundBy: 1).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use)], timeout: 20), .completed)
        keep("78-queue-drawn")
        use.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: use)], timeout: 10), .completed, "the second book begins without a drawing")
        find(draw, in: app)
        draw.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use)], timeout: 20), .completed)
        keep("79-queue-second")
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 10))
        XCTAssertFalse(all.exists, "every book has its cover")
        keep("80-queue-shelf")
    }

    /// The drawing comes from inside the app: no key, no connection, no cost.
    func testACoverIsDrawnSeenKeptAndTakenBack() throws {
        var app = try launch(language: "en", adding: ["english"])
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Draw a cover"].exists, "nothing about drawing before there is a key")
        app.terminate()

        try addKey()

        app = try launch(language: "en")
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.press(forDuration: 1.2)
        app.buttons["Draw a cover"].tap()
        let use = app.buttons["use-cover"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        XCTAssertFalse(use.isEnabled, "there is no drawing yet")
        let title = app.textFields["cover-title"]
        find(title, in: app)
        title.tap()
        title.typeText(" II\n")
        keep("70-cover-before")
        let draw = app.buttons["draw"]
        find(draw, in: app)
        draw.tap()
        XCTAssertTrue(app.buttons["Send this time"].waitForExistence(timeout: 5))
        XCTAssertFalse(use.isEnabled, "nothing is sent before the reader agrees")
        keep("71-cover-consent")
        app.buttons["Send this time"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use)], timeout: 20), .completed)
        keep("72-cover-drawn")
        for look in ["Night", "Color"] {
            app.segmentedControls.buttons[look].tap()
            XCTAssertTrue(use.isEnabled, "another look needs no new drawing")
            keep("74-cover-\(look)")
        }
        app.segmentedControls.buttons["Landscape"].tap()
        XCTAssertFalse(use.isEnabled, "a landscape is another drawing")
        app.segmentedControls.buttons["Night"].tap()
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 10))
        XCTAssertTrue(book.label.contains(" II"), book.label)
        keep("73-cover-on-the-shelf")

        app.terminate()
        app = try launch(language: "en")
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        XCTAssertTrue(book.label.contains(" II"), "kept after a restart")
        book.press(forDuration: 1.2)
        app.buttons["Bring back the first cover"].tap()
        XCTAssertTrue(app.buttons["Bring back the first cover"].waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        book.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Draw a cover"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Bring back the first cover"].exists)

        // A Persian title, and the one look that is a wide scene.
        app.buttons["Draw a cover"].tap()
        let title2 = app.textFields["cover-title"]
        XCTAssertTrue(title2.waitForExistence(timeout: 5))
        title2.tap()
        title2.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "گلستان\n")
        app.textFields["cover-author"].tap()
        app.textFields["cover-author"].typeText("سعدی\n")
        app.buttons["Language of the book, English"].firstMatch.tap()
        app.buttons["فارسی"].firstMatch.tap()
        app.segmentedControls.buttons["Landscape"].tap()
        find(app.buttons["draw"], in: app)
        app.buttons["draw"].tap()
        app.buttons["Always send when I ask"].tap()
        let use2 = app.buttons["use-cover"]
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use2)], timeout: 20), .completed)
        keep("75-cover-persian-landscape")
        app.segmentedControls.buttons["Night"].tap()
        find(app.buttons["draw"], in: app) // A phone has scrolled back up to the finished cover.
        app.buttons["draw"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: use2)], timeout: 20), .completed, "asked once, then sent without asking")
        keep("76-cover-persian-night")
    }
}
