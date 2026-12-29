import XCTest

/// ADR48: a blank sheet beside the text of an EPUB. The text itself has no pen.
final class EpubSheetTests: EpubTestCase {
    private func sheet(_ app: XCUIApplication) -> XCUIElement { app.otherElements["sheet"] }
    private func button(_ app: XCUIApplication) -> XCUIElement { app.buttons["sheet-button"] }
    private func says(_ element: XCUIElement, _ format: String, _ text: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: format, text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 20), .completed, "expected \(text), saw \(element.exists ? "\(element.label) \(element.value ?? "")" : "nothing")", line: line)
    }
    private func strokes(_ app: XCUIApplication, _ n: Int, line: UInt = #line) {
        says(app.staticTexts["margin-title"], "value == %@", n == 1 ? "Handwriting: 1 stroke" : "Handwriting: \(n) strokes", line: line)
    }
    private func write(_ app: XCUIApplication, _ y: Double) {
        let paper = app.textViews["margin-text"]
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: y)).press(forDuration: 0.05, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: y + 0.06)))
    }
    /// Looks down the outer margins of the two open pages until a mark opens its sheet.
    private func tapMark(_ app: XCUIApplication, line: UInt = #line) {
        for x in [0.958, 0.1145] {
            for y in stride(from: 0.16, to: 0.84, by: 0.03) where !(0.42 ... 0.56).contains(y) {
                app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
                if sheet(app).waitForExistence(timeout: 0.4) { return }
            }
        }
        XCTFail("no mark was found", line: line)
    }

    func testASheetStaysWithItsWords() throws {
        try only(phone: false)
        var app = try open("en", "english")
        XCTAssertFalse(app.buttons["Pen"].exists, "the text has no pen")
        XCTAssertFalse(app.otherElements["ink-bar"].exists)
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        says(button(app), "label == %@", "Write on a sheet")
        button(app).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        XCTAssertTrue(sheet(app).otherElements["ink-bar"].waitForExistence(timeout: 5), "the pens lie on the sheet")
        XCTAssertGreaterThan(sheet(app).frame.minX, app.frame.width * 0.5, "beside an English book it is at the right")
        for name in ["Pen", "Marker", "Eraser", "Select strokes", "Undo", "Redo", "Line width", "Done"] {
            let one = sheet(app).buttons[name].firstMatch
            XCTAssertTrue(one.isHittable, name)
            XCTAssertGreaterThanOrEqual(one.frame.minX, sheet(app).frame.minX, name)
            XCTAssertLessThanOrEqual(one.frame.maxX, app.frame.maxX, name)
        }
        write(app, 0.15)
        write(app, 0.3)
        strokes(app, 2)
        rest()
        let here = app.staticTexts["page"].label, sounds = sounds(app)
        write(app, 0.4)
        strokes(app, 3)
        XCTAssertEqual(app.staticTexts["page"].label, here, "writing does not turn the page")
        XCTAssertEqual(self.sounds(app), sounds)
        app.buttons["Undo"].tap()
        strokes(app, 2)
        app.buttons["Done"].tap()
        let text = app.textViews["margin-text"]
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        text.typeText("Why here?")
        keep("s1-sheet-beside")
        let place = app.staticTexts["margin-place"].label
        XCTAssertTrue(place.contains("Chapter 1"), place)

        button(app).tap()
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["ink-bar"].exists)
        XCTAssertFalse(app.buttons["Pen"].exists)
        says(button(app), "label == %@", "Open the sheet")
        rest()
        keep("s2-mark")

        // Another size of type gives other pages. The mark and the sheet stay with the words.
        app.buttons["Appearance"].tap()
        for _ in 0 ..< 3 { app.buttons["Larger text"].tap() }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9)).tap()
        rest()
        says(button(app), "label == %@", "Open the sheet")
        rest()
        keep("s3-mark-larger")
        tapMark(app)
        strokes(app, 2)
        XCTAssertEqual(app.staticTexts["margin-place"].label, place)
        XCTAssertEqual(text.value as? String, "Why here?")
        // Reading on leaves it open, with a way back.
        for _ in 0 ..< 2 { app.buttons["Next page"].tap() }
        XCTAssertTrue(sheet(app).buttons["Go to page"].waitForExistence(timeout: 20))
        sheet(app).buttons["Go to page"].tap()
        XCTAssertTrue(sheet(app).buttons["Go to page"].waitForNonExistence(timeout: 20))
        app.terminate()

        app = try launch("en", [])
        app.buttons["Notes"].firstMatch.tap()
        let note = app.buttons["sheet-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 20))
        rest()
        keep("s4-notebook")
        note.tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 20))
        strokes(app, 2)
        XCTAssertEqual(text.value as? String, "Why here?")
        XCTAssertTrue(sheet(app).buttons["Go to page"].waitForNonExistence(timeout: 90), "the text is open at the words of the sheet")
    }

    func testSeveralSheetsAndRemoval() throws {
        try only(phone: false)
        let app = try open("en", "english")
        button(app).tap()
        write(app, 0.2)
        strokes(app, 1)
        app.buttons["Insert sheet"].tap()
        strokes(app, 0)
        says(app.staticTexts["margin-place"], "label CONTAINS %@", "2 of 2")
        app.buttons["Previous sheet"].tap()
        strokes(app, 1)
        app.buttons["Fold sheet"].tap()
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 5))
        // Picked words get a sheet of their own.
        selectWord(app)
        button(app).tap()
        says(app.staticTexts["margin-place"], "label CONTAINS %@", "3 of 3")
        rest()
        keep("s5-sheet-at-words")
        app.buttons["Remove"].tap()
        app.buttons["Remove the sheet"].tap()
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 5))
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["sheet-note"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "sheet-note").count, 2)
        rest()
        keep("s6-panel")
        app.buttons.matching(identifier: "sheet-note").element(boundBy: 0).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        strokes(app, 1)
        rest()
        keep("s7-from-the-notebook")
        button(app).tap()
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 5))
        // The notes beside the book have the sheets too.
        app.buttons.matching(NSPredicate(format: "label == 'Notes'")).element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["sheet-note"].firstMatch.waitForExistence(timeout: 10))
        rest()
        keep("s12-panel-in-the-book")
        app.buttons.matching(identifier: "sheet-note").element(boundBy: 1).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        strokes(app, 0)
        rest()
        keep("s13-panel-and-sheet")
    }

    func testUprightTheSheetTakesTheLowerHalf() throws {
        try only(phone: false)
        XCUIDevice.shared.orientation = .portrait
        let app = try open("fa", "persian", extra: [:])
        button(app).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        rest()
        let area = sheet(app).frame
        XCTAssertGreaterThan(area.minY, app.frame.height * 0.45)
        XCTAssertGreaterThan(area.width, app.frame.width * 0.8)
        write(app, 0.2)
        rest()
        keep("s8-persian-upright")
        // On its side the same sheet lies at the left of a Persian book.
        XCUIDevice.shared.orientation = .landscapeLeft
        rest()
        rest()
        XCTAssertLessThan(sheet(app).frame.maxX, app.frame.width * 0.6)
        keep("s9-persian-landscape")
    }

    func testAtNight() throws {
        try only(phone: false)
        let bundle = Bundle(for: Self.self)
        let app = try launch(language: "fa", extra: ["FOLIO_TEST_IMPORT": XCTUnwrap(bundle.path(forResource: "persian", ofType: "epub"))], theme: "dark")
        app.buttons["book"].firstMatch.tap()
        page(app, "بخش ۱، صفحهٔ ۱ از", timeout: 90)
        button(app).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        write(app, 0.2)
        write(app, 0.3)
        rest()
        keep("s10-night")
        button(app).tap()
        rest()
        keep("s11-night-mark")
    }

    func testOnAPhone() throws {
        try only(phone: true)
        let app = try open("en", "english")
        XCTAssertFalse(app.buttons["Pen"].exists)
        button(app).tap()
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        XCTAssertGreaterThan(sheet(app).frame.minY, app.frame.height * 0.4, "the text stays in the upper half")
        let text = app.textViews["margin-text"]
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        text.typeText("Typed on the phone")
        rest()
        XCTAssertLessThan(text.frame.minY + 60, app.keyboards.firstMatch.frame.minY, "the words are above the keyboard")
        keep("s20-phone-typing")
        sheet(app).buttons["Pen"].tap()
        let yes = app.alerts.buttons["Draw with a finger"]
        XCTAssertTrue(yes.waitForExistence(timeout: 5), "a finger draws only after the reader agrees")
        yes.tap()
        XCTAssertTrue(sheet(app).otherElements["ink-bar"].waitForExistence(timeout: 5))
        rest()
        write(app, 0.3)
        strokes(app, 1)
        keep("s21-phone-ink")
        // Turning goes on above it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.25)).press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)))
        page(app, "Part 1, page 2 of")
        XCTAssertTrue(sheet(app).buttons["Go to page"].waitForExistence(timeout: 10))
        // On its side there is no height for it. It waits.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 10))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(sheet(app).waitForExistence(timeout: 10))
        strokes(app, 1)
        sheet(app).buttons["More about this sheet"].tap()
        rest()
        keep("s22-phone-menu")
        app.buttons["Advanced tools"].tap()
        XCTAssertTrue(sheet(app).buttons["Text box"].waitForExistence(timeout: 5))
        sheet(app).buttons["More about this sheet"].tap()
        app.buttons["Remove"].tap()
        app.buttons["Remove the sheet"].tap()
        XCTAssertTrue(sheet(app).waitForNonExistence(timeout: 5))
    }
}
