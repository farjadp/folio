import XCTest

final class ShelfTests: FolioTestCase {
    func testDetailsFocusBackupAndRemoval() throws {
        let app = try openEnglish()
        app.buttons["Focus"].tap()
        XCTAssertTrue(app.buttons["Leave focus"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Library"].exists, "focus hides the rail")
        keep("40-focus")
        app.buttons["Leave focus"].tap()
        XCTAssertTrue(app.buttons["Library"].waitForExistence(timeout: 5))

        app.buttons["Library"].tap()
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Details"].waitForExistence(timeout: 5))
        keep("41-book-menu")
        app.buttons["Details"].tap()
        let title = app.textFields["title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("X")
        keep("42-details")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'MarginsX'")).firstMatch.waitForExistence(timeout: 5))

        app.buttons["Settings"].tap()
        let backup = app.buttons["Make a backup"]
        find(backup, in: app)
        backup.tap()
        // The system's own sheet for choosing where to put the file.
        let sheet = app.buttons.matching(NSPredicate(format: "label IN {'Move', 'Save', 'Export'}")).firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        keep("43-backup")
        app.buttons["Cancel"].firstMatch.tap()

        app.buttons["Library"].tap()
        book.press(forDuration: 1.2)
        app.buttons["Remove"].firstMatch.tap()
        keep("44-remove")
        app.buttons.matching(identifier: "Remove").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.staticTexts["Bring your first book"].waitForExistence(timeout: 5))
    }
}
