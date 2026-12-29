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
        tapWhenStill(app.buttons["Save"])
        app.buttons["Bookmark this page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 5))
        keep("11-marked-page")
        XCTAssertTrue(wordShowsThroughMark(app), "the highlight must not hide the word")
        app.terminate()

        app = try launch(language: "en")
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["My own thought"].waitForExistence(timeout: 10))
        keep("12-notebook")
        app.buttons["Go to page"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")
        XCTAssertTrue(app.buttons["Remove bookmark"].exists)
    }

    /// Finds the gold of the highlight on the screen and looks for dark letters inside it.
    private func wordShowsThroughMark(_ app: XCUIApplication) -> Bool {
        guard let image = app.screenshot().image.cgImage else { return false }
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func isMark(_ i: Int) -> Bool { data[i] > 235 && (205 ... 235).contains(data[i + 1]) && (140 ... 190).contains(data[i + 2]) }
        var gold = 0, dark = 0
        for y in 0 ..< h {
            let row = (0 ..< w).filter { isMark((y * w + $0) * 4) }
            guard let first = row.first, let last = row.last, row.count > 8 else { continue }
            gold += row.count
            dark += (first ... last).count { x in (0 ..< 3).allSatisfy { data[(y * w + x) * 4 + $0] < 90 } }
        }
        // The shortest word of the line, "of", on the smallest screen still has more than this.
        return gold > 250 && dark > 25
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
        takePen(app)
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
        takePen(app)
        app.buttons["Eraser"].tap()
        // Only a stroke that came back from storage can be erased, and only then is there something to undo.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.62)))
        XCTAssertTrue(app.buttons["Undo"].isEnabled)
    }
}
