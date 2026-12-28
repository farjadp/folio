import XCTest

/// T03: a turn counts once, and only when the paper really goes over.
final class TurnTests: FolioTestCase {
    /// Moves a finger across the book. x runs from 0 to 1 over the whole screen.
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, hold: TimeInterval = 0, speed: XCUIGestureVelocity = 700) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.72))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.66)), withVelocity: speed, thenHoldForDuration: hold)
    }
    private func sounds(_ app: XCUIApplication) -> String { (app.staticTexts["page"].value as? String ?? "").components(separatedBy: " ")[0] }
    /// The page number has settled for longer than a turn takes.
    private func rest() { Thread.sleep(forTimeInterval: 1.2) }

    func testPaperFallsBackOrGoesOverOnce() throws {
        let app = try openEnglish()
        let page = app.staticTexts["page"]
        rest()

        drag(app, from: 0.68, to: 0.58, hold: 0.4)
        rest()
        XCTAssertEqual(page.label, "Page 1 of 4", "let go early")
        XCTAssertEqual(sounds(app), "0", "a page that falls back is silent")

        drag(app, from: 0.68, to: 0.3, hold: 0.4)
        expect(page, "Pages 2–3 of 4")
        rest()
        XCTAssertEqual(page.label, "Pages 2–3 of 4")
        XCTAssertEqual(sounds(app), "1")
        keep("t1-turned")

        // A quick flick is enough.
        drag(app, from: 0.35, to: 0.5, speed: 2500)
        expect(page, "Page 1 of 4")
        rest()
        XCTAssertEqual(sounds(app), "2")

        // There is nothing before the cover.
        drag(app, from: 0.4, to: 0.8)
        rest()
        XCTAssertEqual(page.label, "Page 1 of 4")
        XCTAssertEqual(sounds(app), "2")

        // The next page before the last one has landed.
        let next = app.buttons["Next page"]
        next.tap()
        next.tap()
        expect(page, "Page 4 of 4")
        rest()
        XCTAssertEqual(sounds(app), "4")
        keep("t2-last")
        let frames = XCTAttachment(string: page.value as? String ?? "")
        frames.name = "frames"
        frames.lifetime = .keepAlways
        add(frames)

        // A slider jump and a turned iPad are not turns.
        XCUIDevice.shared.orientation = .portrait
        rest()
        XCTAssertEqual(page.label, "Page 4 of 4")
        XCTAssertEqual(sounds(app), "4")
        drag(app, from: 0.3, to: 0.8, hold: 0.3)
        expect(page, "Page 3 of 4")
        rest()
        XCTAssertEqual(sounds(app), "5")
    }

    func testAPenWritesAndDoesNotTurn() throws {
        let app = try openEnglish()
        app.buttons["Pen"].tap()
        XCTAssertTrue(app.otherElements["ink-bar"].waitForExistence(timeout: 5))
        drag(app, from: 0.66, to: 0.42)
        rest()
        XCTAssertEqual(app.staticTexts["page"].label, "Page 1 of 4")
        XCTAssertEqual(sounds(app), "0")
        // The ink goes over with its page.
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        XCTAssertEqual(sounds(app), "1")
    }

    func testReduceMotionTurnsWithoutTheSheet() throws {
        let app = try openEnglish(extra: ["FOLIO_TEST_REDUCE_MOTION": "1"])
        app.swipeLeft()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Page 4 of 4")
        rest()
        XCTAssertEqual(app.staticTexts["page"].value as? String, "2 | ", "sounded twice, and no sheet was drawn")
    }
}
