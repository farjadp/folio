import XCTest

/// The margin on a small screen: a panel over the book, with a pen for the finger.
final class MarginOnPhoneTests: FolioTestCase {
    override func setUpWithError() throws { try only(phone: true) }

    private func open(_ language: String = "en", _ name: String = "english", new: Bool = true, theme: String? = nil) throws -> XCUIApplication {
        let app = try launch(language: language, adding: new ? [name] : [], margin: true, theme: theme)
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        return app
    }
    private func margin(_ app: XCUIApplication) -> XCUIElement { app.otherElements["margin"] }
    private func strokes(_ app: XCUIApplication, _ n: Int, line: UInt = #line) {
        let title = app.staticTexts["margin-title"]
        let match = expectation(for: NSPredicate(format: "value == %@", n == 1 ? "Handwriting: 1 stroke" : "Handwriting: \(n) strokes"), evaluatedWith: title)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "saw \(title.value ?? "")", line: line)
    }
    private func write(_ app: XCUIApplication, _ y: Double) {
        let paper = app.textViews["margin-text"]
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: y)).press(forDuration: 0.05, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: y + 0.05)))
    }

    func testWritingBesideThePage() throws {
        var app = try open()
        XCTAssertFalse(margin(app).exists, "the page comes first")
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Page 2 of 4")
        app.buttons["Margin"].tap()
        XCTAssertTrue(margin(app).waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(margin(app).frame.minX, 0)
        XCTAssertLessThanOrEqual(margin(app).frame.maxX, app.frame.maxX)
        let text = app.textViews["margin-text"]
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        text.typeText("Why does silence come first?")
        keep("p1-margin-typing")
        margin(app).buttons["Pen"].tap()
        let yes = app.alerts.buttons["Draw with a finger"]
        XCTAssertTrue(yes.waitForExistence(timeout: 5), "a finger draws only after the reader agrees")
        yes.tap()
        XCTAssertTrue(margin(app).otherElements["ink-bar"].waitForExistence(timeout: 5))
        write(app, 0.3)
        write(app, 0.45)
        strokes(app, 2)
        // A short tap is a dot.
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        strokes(app, 3)
        app.buttons["Undo"].firstMatch.tap()
        strokes(app, 2)
        for name in ["Pen", "Marker", "Eraser", "Select strokes", "Undo", "Redo", "Line width", "Done"] {
            let button = margin(app).buttons[name].firstMatch
            XCTAssertTrue(button.isHittable, name)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, name)
        }
        keep("p2-margin-ink")
        margin(app).buttons["Line width"].tap()
        XCTAssertTrue(app.sliders["Opacity"].waitForExistence(timeout: 5))
        keep("p3-line")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        margin(app).buttons["Select strokes"].tap()
        keep("p4-lasso")
        margin(app).buttons["Done"].tap()
        app.buttons["Close the margin"].tap()
        XCTAssertTrue(margin(app).waitForNonExistence(timeout: 5))
        expect(app.staticTexts["page"], "Page 2 of 4")
        app.terminate()

        app = try open(new: false)
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["Why does silence come first?"].waitForExistence(timeout: 8))
        keep("p5-notebook")
        app.buttons["Go to page"].firstMatch.tap()
        XCTAssertTrue(margin(app).waitForExistence(timeout: 8), "the way back opens the margin")
        strokes(app, 2)
    }

    func testSheetsAndAdvancedToolsFit() throws {
        let app = try open()
        app.buttons["Margin"].tap()
        app.buttons["Insert blank sheet"].tap()
        expect(app.staticTexts["margin-title"], "Inserted sheet")
        app.buttons["advanced"].tap()
        app.buttons["Sticker"].tap()
        app.buttons["💡"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["item-sticker"].firstMatch.waitForExistence(timeout: 5))
        for name in ["Finish the item", "Duplicate", "Delete the item", "Fold sheet", "Remove", "Insert sheet"] {
            let button = margin(app).buttons[name].firstMatch
            XCTAssertTrue(button.isHittable, name)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX, name)
        }
        keep("p6-sheet-advanced")
        app.buttons["Finish the item"].tap()
        app.buttons["Text box"].tap()
        let words = app.textViews["item-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.typeText("A box")
        keep("p7-box")
        app.buttons["Finish the item"].tap()
        app.buttons["Fold sheet"].tap()
        app.buttons["Close the margin"].tap()
        // The mark at the outer corner of the page opens the sheet and does not turn the page.
        let page = app.staticTexts["page"].label
        app.buttons["Notes"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Inserted sheet'")).firstMatch.tap()
        XCTAssertTrue(margin(app).waitForExistence(timeout: 8), "the notes panel steps aside for the sheet")
        expect(app.staticTexts["margin-title"], "Inserted sheet")
        XCTAssertEqual(app.staticTexts["page"].label, page)
    }

    func testOnItsSideAndInPersian() throws {
        let app = try open("fa", "persian")
        app.buttons["حاشیه"].tap()
        XCTAssertTrue(margin(app).waitForExistence(timeout: 5))
        XCTAssertLessThan(margin(app).frame.minX, 1, "at the left of a Persian book")
        app.buttons["برگهٔ سفید اضافه کن"].tap()
        XCTAssertTrue(app.buttons["تا کن"].waitForExistence(timeout: 5))
        keep("p8-fa")
        // A phone on its side is too low for it, and says so.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(margin(app).waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["حاشیه"].exists)
        app.buttons["یادداشت‌ها"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'برگهٔ اضافه'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["گوشی را عمودی بگیر"].waitForExistence(timeout: 8))
        keep("p9-fa-low")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(margin(app).waitForExistence(timeout: 8), "it waited for the height")
    }
}
