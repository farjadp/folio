import XCTest

final class ReadingTests: FolioTestCase {
    func testEnglishBookIsAddedReadSearchedAndResumed() throws {
        try only(phone: false)
        var app = try launch(language: "en")
        XCTAssertTrue(app.staticTexts["Bring your first book"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["add"].isEnabled)
        keep("1-empty-en")
        app.terminate()

        app = try launch(language: "en", adding: ["english"])
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        keep("2-library-en")
        book.tap()
        let page = app.staticTexts["page"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        expect(page, "Page 1 of 4")
        app.buttons["Next page"].tap()
        expect(page, "Pages 2–3 of 4")
        keep("3-spread-en")

        app.buttons["Search in the book"].tap()
        let query = app.textFields["query"]
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("sentence of page 4")
        let hit = app.buttons["hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10))
        hit.tap()
        expect(page, "Page 4 of 4")
        keep("4-search-en")

        // Stopped, not closed politely.
        app.terminate()
        app = try launch(language: "en")
        app.buttons["book"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 4 of 4")
    }

    func testPersianBookTurnsFromLeft() throws {
        try only(phone: false)
        let app = try launch(language: "fa", adding: ["persian", "english"])
        let book = app.buttons.matching(identifier: "book").matching(NSPredicate(format: "label CONTAINS %@", "حاشیه‌نویسی")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        keep("5-library-fa")
        book.tap()
        let page = app.staticTexts["page"]
        expect(page, "صفحهٔ ۱ از ۳")
        let next = app.buttons["صفحهٔ بعد"]
        XCTAssertLessThan(next.frame.midX, app.frame.midX, "forward is on the left in a Persian book")
        next.tap()
        expect(page, "صفحه‌های ۲ تا ۳ از ۳")
        keep("6-spread-fa")

        XCUIDevice.shared.orientation = .portrait
        expect(page, "صفحهٔ ۲ از ۳")
        app.swipeRight()
        expect(page, "صفحهٔ ۳ از ۳")
        keep("7-portrait-fa")
        XCUIDevice.shared.orientation = .landscapeLeft
        expect(page, "صفحه‌های ۲ تا ۳ از ۳")
    }
}
