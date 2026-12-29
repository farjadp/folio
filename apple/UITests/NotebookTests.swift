import XCTest

/// Notebooks that belong to no book. See ADR50.
final class NotebookTests: FolioTestCase {
    private func start(_ language: String = "en", theme: String? = nil, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language: language, extra: extra, theme: theme)
        let tab = app.buttons["shelf-notebooks"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        return app
    }
    private func make(_ app: XCUIApplication, _ title: String) {
        let button = app.buttons["new-notebook"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        let name = app.textFields["notebook-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(title)
        tapWhenStill(app.buttons["save-notebook"])
        XCTAssertTrue(app.staticTexts["notebook-page"].waitForExistence(timeout: 8))
    }
    private func paper(_ app: XCUIApplication) -> XCUIElement { app.textViews["margin-text"] }
    private func type(_ app: XCUIApplication, _ text: String) {
        paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        paper(app).typeText(text)
    }
    private func reads(_ element: XCUIElement, _ text: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(text), saw \(element.value ?? "")", line: line)
    }
    private func shelf(_ app: XCUIApplication, _ titles: [String], line: UInt = #line) {
        let all = app.buttons.matching(identifier: "notebook")
        let match = expectation(for: NSPredicate { _, _ in
            all.count == titles.count && zip(all.allElementsBoundByIndex, titles).allSatisfy { $0.label.contains($1) }
        }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(titles), saw \(all.allElementsBoundByIndex.map(\.label))", line: line)
    }
    private func addPage(_ app: XCUIApplication, _ place: String) {
        app.buttons["add-page"].tap()
        let choice = app.buttons[place]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
    }
    private func draw(_ app: XCUIApplication, _ from: CGVector, _ to: CGVector) {
        paper(app).coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: paper(app).coordinate(withNormalizedOffset: to), withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    private func hold(_ element: XCUIElement, _ choice: String, in app: XCUIApplication) {
        element.press(forDuration: 1.1)
        let button = app.buttons[choice].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), choice)
        button.tap()
    }

    func testWritingIsThereAfterTheAppWasKilled() throws {
        var app = try start()
        make(app, "Greek myths")
        expect(app.staticTexts["notebook-page"], "Page 1 of 1")
        type(app, "Orpheus looked back")
        app.textFields["page-title"].tap()
        app.textFields["page-title"].typeText("Orpheus")
        addPage(app, "After this page")
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        reads(paper(app), "")
        type(app, "Second page")
        takePen(app)
        draw(app, CGVector(dx: 0.2, dy: 0.4), CGVector(dx: 0.7, dy: 0.5))
        reads(app.staticTexts["notebook-page"], "Handwriting: 1 stroke")
        keep("notebook-en")
        // No goodbye: the process just ends.
        Thread.sleep(forTimeInterval: 1)
        app.terminate()

        app = try start()
        shelf(app, ["Greek myths, 2 pages"])
        keep("notebook-shelf-en")
        app.buttons["notebook"].firstMatch.tap()
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        reads(paper(app), "Second page")
        reads(app.staticTexts["notebook-page"], "Handwriting: 1 stroke")
        app.buttons["Previous page"].tap()
        expect(app.staticTexts["notebook-page"], "Page 1 of 2")
        reads(paper(app), "Orpheus looked back")
        reads(app.textFields["page-title"], "Orpheus")
        // Books and notes know nothing of it.
        app.buttons["close-notebook"].tap()
        app.buttons["shelf-books"].tap()
        XCTAssertTrue(app.staticTexts["Bring your first book"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["book"].exists)
    }

    func testPagesAreInsertedMovedPutAwayAndFoundAgain() throws {
        let app = try start()
        make(app, "Class")
        type(app, "one")
        addPage(app, "At the end")
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        type(app, "three")
        addPage(app, "Before this page")
        expect(app.staticTexts["notebook-page"], "Page 2 of 3")
        reads(paper(app), "")
        type(app, "two")

        app.buttons["All pages"].tap()
        let previews = app.buttons.matching(identifier: "page-preview")
        XCTAssertTrue(previews.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(previews.count, 3)
        keep("notebook-previews-en")
        hold(previews.element(boundBy: 2), "Move earlier", in: app)
        Thread.sleep(forTimeInterval: 1)
        previews.element(boundBy: 1).tap()
        expect(app.staticTexts["notebook-page"], "Page 2 of 3")
        reads(paper(app), "three")

        app.buttons["notebook-more"].tap()
        app.buttons["Put this page away"].tap()
        expect(app.staticTexts["notebook-page"], "Page 1 of 2")
        app.buttons["All pages"].tap()
        XCTAssertTrue(app.staticTexts["Put away"].waitForExistence(timeout: 5))
        app.buttons["Bring back"].tap()
        XCTAssertTrue(app.staticTexts["Put away"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(previews.count, 3)
        previews.element(boundBy: 1).tap()
        expect(app.staticTexts["notebook-page"], "Page 2 of 3")
        reads(paper(app), "three")
    }

    func testTheShelfIsArrangedAndADeletedNotebookComesBack() throws {
        var app = try start()
        for name in ["Alpha", "Beta", "Gamma"] {
            make(app, name)
            app.buttons["close-notebook"].tap()
        }
        shelf(app, ["Gamma", "Beta", "Alpha"])
        app.buttons["notebook-sort"].tap()
        app.buttons["My order"].tap()
        shelf(app, ["Alpha", "Beta", "Gamma"])
        hold(app.buttons.matching(identifier: "notebook").element(boundBy: 2), "Move earlier", in: app)
        shelf(app, ["Alpha", "Gamma", "Beta"])

        let first = app.buttons["notebook"].firstMatch
        hold(first, "Name and cover", in: app)
        let name = app.textFields["notebook-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" two")
        app.buttons["Terracotta"].tap()
        tapWhenStill(app.buttons["save-notebook"])
        shelf(app, ["Alpha two", "Gamma", "Beta"])

        hold(first, "Move to the archive", in: app)
        shelf(app, ["Gamma", "Beta"])
        app.buttons["Archive"].tap()
        shelf(app, ["Alpha two"])
        app.buttons["On the shelf"].tap()

        hold(first, "Delete", in: app)
        XCTAssertTrue(app.staticTexts["Delete this notebook?"].waitForExistence(timeout: 5))
        shelf(app, ["Gamma", "Beta"])
        app.buttons["Delete"].firstMatch.tap()
        shelf(app, ["Beta"])
        app.buttons["undo-delete"].tap()
        shelf(app, ["Gamma", "Beta"])

        hold(first, "Delete", in: app)
        XCTAssertTrue(app.staticTexts["Delete this notebook?"].waitForExistence(timeout: 5))
        app.buttons["Delete"].firstMatch.tap()
        shelf(app, ["Beta"])
        Thread.sleep(forTimeInterval: 1)
        app.terminate()

        app = try start()
        shelf(app, ["Beta"])
        app.buttons["Recently deleted"].tap()
        shelf(app, ["Gamma"])
        app.buttons["notebook"].firstMatch.tap()
        app.buttons["On the shelf"].tap()
        shelf(app, ["Gamma", "Beta"])
    }

    func testPersianNotebookRunsFromTheRightAndIsSearched() throws {
        let app = try start("fa")
        make(app, "دفتر زبان")
        // Before typing: the keyboard on the screen covers this switch, here as beside a book.
        app.buttons["advanced"].tap()
        type(app, "می‌خواهم کتاب بخوانم")
        app.buttons["کادر متن"].firstMatch.tap()
        let words = app.textViews["item-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.typeText("آفتابگردان")
        app.buttons["پایان ویرایش مورد"].firstMatch.tap()
        // The next page lies on the left.
        let next = app.buttons["صفحهٔ تازه در آخر"]
        XCTAssertLessThan(next.frame.midX, app.frame.midX)
        next.tap()
        reads(paper(app), "")
        keep("notebook-fa")
        app.buttons["close-notebook"].tap()

        let search = app.textFields["notebook-search"]
        search.tap()
        // Arabic letters and a space for the half space, as on an older keyboard.
        search.typeText("ميخواهم كتاب")
        let hit = app.buttons["notebook-hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "افتاب")
        XCTAssertTrue(hit.waitForExistence(timeout: 8))
        keep("notebook-search-fa")
        hit.tap()
        reads(paper(app), "می‌خواهم کتاب بخوانم")
    }

    func testAFingerTurnsThePageAndAnEarlyReleaseDoesNot() throws {
        let app = try start()
        make(app, "Turning")
        type(app, "first")
        addPage(app, "After this page")
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        let left = paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)), right = paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        left.press(forDuration: 0.05, thenDragTo: paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.4)
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        left.press(forDuration: 0.05, thenDragTo: right)
        expect(app.staticTexts["notebook-page"], "Page 1 of 2")
        reads(paper(app), "first")
        right.press(forDuration: 0.05, thenDragTo: left)
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        reads(paper(app), "")
    }

    /// A busy app gets the touches late. It must still know that the finger rested.
    func testABusyAppStillKnowsThatTheFingerRested() throws {
        let app = try start(extra: ["FOLIO_TEST_STALL": "1"])
        make(app, "Busy")
        addPage(app, "After this page")
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
        let left = paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        left.press(forDuration: 0.05, thenDragTo: paper(app).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.4)
        rest()
        expect(app.staticTexts["notebook-page"], "Page 2 of 2")
    }

    func testPicturesOfNightAndPdf() throws {
        let app = try start(theme: "dark", extra: ["FOLIO_TEST_REDUCE_MOTION": "1"])
        make(app, "Night")
        type(app, "Written at night\nسلام، شب بخیر")
        keep("notebook-dark")
        app.buttons["notebook-more"].tap()
        app.buttons["Send as PDF"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20) || app.navigationBars["UIActivityContentView"].waitForExistence(timeout: 5))
        keep("notebook-share")
    }
}
