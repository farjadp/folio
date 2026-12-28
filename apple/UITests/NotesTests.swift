import XCTest

final class NotesTests: FolioTestCase {
    func testSelectedWordsBecomeANoteThatSurvives() throws {
        var app = try openEnglish()
        selectWord(app)
        XCTAssertTrue(app.buttons["Note"].firstMatch.waitForExistence(timeout: 5))
        keep("10-selection")
        app.buttons["Note"].firstMatch.tap()
        let field = app.descendants(matching: .any)["personal"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("My own thought")
        app.buttons["Save"].tap()
        app.buttons["Bookmark this page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        keep("11-marked-page")
        app.terminate()

        app = try launch(language: "en")
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["My own thought"].waitForExistence(timeout: 10))
        keep("12-notebook")
        app.buttons["Go to page"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")
        XCTAssertTrue(app.buttons["Remove bookmark"].exists)
    }

    private func selectWord(_ app: XCUIApplication) {
        // The first line of the page. The spread is one page wide here, so it lies in the middle.
        for y in [0.30, 0.25, 0.35, 0.2, 0.4] {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).press(forDuration: 1.0)
            if app.buttons["Underline"].waitForExistence(timeout: 2) { return }
        }
    }

    func testInkIsDrawnUndoneAndKept() throws {
        var app = try openEnglish()
        app.buttons["Pen"].tap()
        let undo = app.buttons["Undo"], redo = app.buttons["Redo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(undo.isEnabled)
        func line(_ y: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: y + 0.05)))
        }
        line(0.5)
        XCTAssertTrue(undo.isEnabled)
        expect(app.staticTexts["page"], "Page 1 of 4")
        undo.tap()
        XCTAssertFalse(undo.isEnabled)
        redo.tap()
        app.buttons["Marker"].tap()
        line(0.6)
        keep("13-ink")
        app.terminate()

        app = try launch(language: "en")
        app.buttons["book"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")
        app.buttons["Pen"].tap()
        app.buttons["Eraser"].tap()
        // Only a stroke that came back from storage can be erased, and only then is there something to undo.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.62)))
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
    }
}
