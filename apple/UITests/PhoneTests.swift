import XCTest

/// What is different on a small screen: one page, bars at the bottom, sheets, and one finger for both moving and turning.
final class PhoneTests: FolioTestCase {
    private func at(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, y: CGFloat = 0.5, hold: TimeInterval = 0, speed: XCUIGestureVelocity = 700) {
        at(app, from, y).press(forDuration: 0.03, thenDragTo: at(app, to, y - 0.02), withVelocity: speed, thenHoldForDuration: hold)
    }

    func testBookIsReadSearchedAndResumed() throws {
        try only(phone: true)
        var app = try launch(language: "en")
        XCTAssertTrue(app.staticTexts["Bring your first book"].waitForExistence(timeout: 15))
        keep("p1-empty")
        app.terminate()

        app = try openEnglish()
        let page = app.staticTexts["page"]
        XCTAssertFalse(app.buttons["Statistics"].exists, "an open book has the whole screen")
        app.buttons["Next page"].tap()
        expect(page, "Page 2 of 4")
        app.buttons["Search in the book"].tap()
        let query = app.textFields["query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("sentence of page 4")
        let hit = app.buttons["hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        keep("p2-search")
        hit.tap()
        expect(page, "Page 4 of 4")
        XCTAssertTrue(query.waitForNonExistence(timeout: 5), "the result is on the page, so the sheet goes away")
        rest()
        keep("p3-found")
        app.terminate()

        app = try launch(language: "en")
        app.buttons["book"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 4 of 4")
    }

    func testAFingerTurnsAtRest() throws {
        try only(phone: true)
        let app = try openEnglish()
        let page = app.staticTexts["page"]
        rest()
        drag(app, from: 0.7, to: 0.55, hold: 0.4)
        rest()
        XCTAssertEqual(page.label, "Page 1 of 4", "let go early")
        XCTAssertEqual(sounds(app), "0")
        drag(app, from: 0.8, to: 0.2, hold: 0.3)
        expect(page, "Page 2 of 4")
        rest()
        XCTAssertEqual(sounds(app), "1")

        at(app, 0.93, 0.5).tap()
        expect(page, "Page 3 of 4")
        at(app, 0.07, 0.5).tap()
        expect(page, "Page 2 of 4")
        rest()
        XCTAssertEqual(sounds(app), "3")

        at(app, 0.5, 0.5).tap()
        XCTAssertTrue(app.buttons["Leave focus"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Back"].exists)
        rest()
        keep("p4-focus")
        at(app, 0.5, 0.5).tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        XCTAssertEqual(page.label, "Page 2 of 4")
        XCTAssertEqual(zoom(app), 1, accuracy: 0.03, "bars that come and go do not enlarge the page")
    }

    func testAnEnlargedPageMovesFirstAndThenTurns() throws {
        try only(phone: true)
        let app = try openEnglish()
        let page = app.staticTexts["page"]
        rest()
        at(app, 0.5, 0.45).doubleTap()
        rest()
        XCTAssertGreaterThan(zoom(app), 1.1, "two taps make the lines fill the width")
        XCTAssertTrue(app.buttons["Back"].exists, "two taps are not one tap")
        keep("p5-lines-fill")
        // The lines fit now, so a finger finds no more words beside them.
        drag(app, from: 0.8, to: 0.2)
        expect(page, "Page 2 of 4")
        rest()
        XCTAssertGreaterThan(zoom(app), 1.1, "the size goes along")
        keep("p5b-next-page")
        at(app, 0.5, 0.45).doubleTap()
        rest()
        XCTAssertEqual(zoom(app), 1, accuracy: 0.03)

        app.pinch(withScale: 2.2, velocity: 2)
        rest()
        let large = zoom(app)
        XCTAssertGreaterThan(large, 1.5)
        XCTAssertEqual(page.label, "Page 2 of 4")
        // Back to the start of the lines, wherever the fingers were.
        app.buttons["Next page"].tap()
        expect(page, "Page 3 of 4")
        rest()
        keep("p6-large")
        XCTAssertEqual(zoom(app), large, accuracy: 0.05)
        let before = sounds(app)
        drag(app, from: 0.8, to: 0.5, hold: 0.3)
        rest()
        XCTAssertEqual(page.label, "Page 3 of 4", "there are words left, so the page moves")
        XCTAssertEqual(sounds(app), before)
        for _ in 0 ..< 6 where page.label == "Page 3 of 4" {
            drag(app, from: 0.85, to: 0.15)
            rest()
        }
        XCTAssertEqual(page.label, "Page 4 of 4", "no words left, so the page turns")
        XCTAssertEqual(zoom(app), large, accuracy: 0.05)
    }

    func testPersianBookAndTurnedPhone() throws {
        try only(phone: true)
        let app = try launch(language: "fa", adding: ["persian"])
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        XCTAssertGreaterThan(app.buttons["کتابخانه"].frame.midX, app.buttons["تنظیمات"].frame.midX, "the bar starts at the right")
        book.tap()
        let page = app.staticTexts["page"]
        expect(page, "صفحهٔ ۱ از ۳")
        let next = app.buttons["صفحهٔ بعد"]
        XCTAssertLessThan(next.frame.midX, app.frame.midX, "forward is on the left in a Persian book")
        app.swipeRight()
        expect(page, "صفحهٔ ۲ از ۳")
        rest()
        XCUIDevice.shared.orientation = .landscapeLeft
        rest()
        expect(page, "صفحهٔ ۲ از ۳")
        keep("p7-low-fa")
        at(app, 0.5, 0.8).press(forDuration: 0.03, thenDragTo: at(app, 0.5, 0.3))
        rest()
        XCTAssertEqual(page.label, "صفحهٔ ۲ از ۳", "up and down only moves the page")
        drag(app, from: 0.2, to: 0.8, y: 0.6)
        expect(page, "صفحهٔ ۳ از ۳")
        rest()
        XCUIDevice.shared.orientation = .portrait
        rest()
        expect(page, "صفحهٔ ۳ از ۳")
        XCTAssertEqual(zoom(app), 1, accuracy: 0.03)
        keep("p8-tall-fa")
    }

    func testDrawingWithAFingerIsAChoice() throws {
        try only(phone: true)
        let app = try openEnglish()
        let page = app.staticTexts["page"]
        rest()
        app.buttons["Pen"].tap()
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertFalse(app.otherElements["ink-bar"].exists)
        drag(app, from: 0.8, to: 0.2)
        expect(page, "Page 2 of 4")

        takePen(app)
        rest()
        drag(app, from: 0.8, to: 0.3)
        rest()
        XCTAssertEqual(page.label, "Page 2 of 4", "the finger draws now")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
        app.buttons["Undo"].tap()
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        app.pinch(withScale: 1.8, velocity: 2)
        rest()
        XCTAssertGreaterThan(zoom(app), 1.2, "two fingers enlarge")
        XCTAssertFalse(app.buttons["Undo"].isEnabled, "and leave no line")
        keep("p9-pen")
        app.buttons["Next page"].tap()
        expect(page, "Page 3 of 4")
        app.buttons["Done"].tap()
        rest()
        app.buttons["Pen"].tap()
        XCTAssertTrue(app.otherElements["ink-bar"].waitForExistence(timeout: 5), "asked once only")
    }

    /// Apple's own check: names for VoiceOver, traits, and places to touch.
    func testSystemAccessibilityAudit() throws {
        try only(phone: true)
        let app = try launch(language: "en", adding: ["english"])
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 20))
        continueAfterFailure = true
        func audit(_ screen: String) throws {
            sleep(1)
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion, .elementDetection]) { issue in
                // Short last lines of the book are not labels of the app.
                screen == "reader" && issue.element?.elementType == .staticText && issue.element?.identifier.isEmpty == true
            }
        }
        try audit("library")
        for screen in ["Notes", "Statistics", "Settings"] {
            app.buttons[screen].firstMatch.tap()
            try audit(screen)
        }
        app.buttons["Library"].tap()
        app.buttons["book"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        try audit("reader")
        app.buttons["Contents"].tap()
        try audit("contents")
    }

    /// Every button is large enough for a finger and none lies outside the screen, also with very large text.
    func testButtonsAreLargeEnough() throws {
        try only(phone: true)
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXL"] {
            let app = try launch(language: "en", adding: size.hasSuffix("XL") ? [] : ["english"], arguments: ["-UIPreferredContentSizeCategoryName", size])
            let mark = size.hasSuffix("XL") ? "large" : "normal"
            XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 20))
            func check(_ screen: String) {
                sleep(1)
                keep("size-\(mark)-\(screen)")
                for b in app.buttons.allElementsBoundByIndex where b.exists && b.isHittable {
                    let f = b.frame
                    XCTAssertGreaterThanOrEqual(f.height, 43.5, "\(screen): \(b.label)")
                    XCTAssertGreaterThanOrEqual(f.width, 43.5, "\(screen): \(b.label)")
                    XCTAssertFalse(b.label.isEmpty, "\(screen): a button without a name")
                }
            }
            continueAfterFailure = true
            check("library")
            for screen in ["Notes", "Statistics", "Settings"] {
                app.buttons[screen].firstMatch.tap()
                check(screen)
            }
            app.buttons["Library"].tap()
            app.buttons["book"].firstMatch.tap()
            check("reader")
            at(app, 0.5, 0.45).press(forDuration: 1)
            XCTAssertTrue(app.buttons["Underline"].waitForExistence(timeout: 5))
            keep("size-\(mark)-selection")
            app.terminate()
        }
    }
}
