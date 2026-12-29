import XCTest

/// F07a, T06: writing beside the book.
final class MarginTests: FolioTestCase {
    /// On a phone the margin always lies over the book. See `MarginOnPhoneTests`.
    override func setUpWithError() throws { try only(phone: false) }

    private func open(language: String = "en", _ name: String = "english", theme: String? = nil) throws -> XCUIApplication {
        let app = try launch(language: language, adding: [name], margin: true, theme: theme)
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        return app
    }
    private func reopen() throws -> XCUIApplication {
        let app = try launch(language: "en", margin: true)
        app.buttons["book"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        return app
    }
    private func title(_ app: XCUIApplication) -> XCUIElement { app.staticTexts["margin-title"] }
    private func place(_ app: XCUIApplication) -> XCUIElement { app.staticTexts["margin-place"] }
    private func strokes(_ app: XCUIApplication, _ n: Int, line: UInt = #line) {
        let text = n == 1 ? "Handwriting: 1 stroke" : "Handwriting: \(n) strokes"
        let match = expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: title(app))
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(text), saw \(title(app).value ?? "")", line: line)
    }
    /// A line on the paper. x and y run from 0 to 1 over what can be seen of it.
    private func write(_ app: XCUIApplication, _ from: (Double, Double), _ to: (Double, Double)) {
        let area = app.otherElements["margin"].frame
        func at(_ p: (Double, Double)) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: area.minX + area.width * p.0, dy: area.minY + area.height * (0.2 + 0.55 * p.1)))
        }
        at(from).press(forDuration: 0.05, thenDragTo: at(to))
    }
    /// Two open pages ask which of them gets the sheet.
    private func insert(_ app: XCUIApplication, _ button: String = "Insert blank sheet", page: Int? = nil) {
        app.buttons[button].firstMatch.tap()
        if let page { app.buttons["Sheet at page \(page)"].tap() }
    }
    private func pageStarts(_ app: XCUIApplication, _ text: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label BEGINSWITH %@", text), evaluatedWith: place(app))
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(text), saw \(place(app).label)", line: line)
    }

    func testInkAndTextBelongToTheOpenPagesAndSurvive() throws {
        var app = try open()
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        pageStarts(app, "Pages 2–3")
        strokes(app, 0)
        app.buttons["Pen"].tap()
        write(app, (0.2, 0.5), (0.8, 0.6))
        write(app, (0.8, 0.7), (0.2, 0.75))
        strokes(app, 2)
        XCTAssertEqual(app.staticTexts["page"].label, "Pages 2–3 of 4", "writing in the margin must not turn the page")
        app.buttons["Undo"].tap()
        strokes(app, 1)
        app.buttons["Redo"].tap()
        strokes(app, 2)
        app.buttons["Done"].tap()
        // Without a tool a finger is not a pen: sideways it does nothing here, and the page stays.
        write(app, (0.8, 0.5), (0.2, 0.5))
        strokes(app, 2)
        XCTAssertEqual(app.staticTexts["page"].label, "Pages 2–3 of 4")
        let text = app.textViews["margin-text"]
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        text.typeText("Why does silence come first?")
        keep("m1-written")
        // On an 11-inch iPad the keyboard lies over the arrows.
        let hide = app.keyboards.buttons["Hide keyboard"].firstMatch
        if hide.exists {
            rest()
            hide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            rest()
        }

        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Page 4 of 4")
        pageStarts(app, "Page 4")
        strokes(app, 0)
        XCTAssertEqual(text.value as? String ?? "", "")
        app.buttons["Previous page"].tap()
        pageStarts(app, "Pages 2–3")
        strokes(app, 2)
        XCTAssertEqual(text.value as? String, "Why does silence come first?")
        app.terminate()

        app = try reopen()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        strokes(app, 2)
        XCTAssertEqual(app.textViews["margin-text"].value as? String, "Why does silence come first?")
        keep("m2-after-restart")

        // The notebook has it, and leads back.
        app.buttons["Previous page"].tap()
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Why does silence come first?"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Margin · Pages 2–3"].exists)
        keep("m3-notebook")
        app.buttons["Go to page"].firstMatch.tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        strokes(app, 2)
    }

    func testTheMarginIsResizedClosedAndRemembered() throws {
        var app = try open()
        let margin = app.otherElements["margin"], edge = app.descendants(matching: .any)["margin-edge"]
        XCTAssertTrue(margin.waitForExistence(timeout: 5))
        XCTAssertEqual(margin.frame.width / app.frame.width, 0.32, accuracy: 0.015, "the share in the design")
        XCTAssertGreaterThan(margin.frame.midX, app.frame.midX)
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")

        let before = margin.frame.width, start = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)))
        XCTAssertEqual(margin.frame.width, before + 110, accuracy: 25)
        expect(app.staticTexts["page"], "Page 2 of 4")
        keep("m4-wide")
        let wide = margin.frame.width
        app.buttons["Close the margin"].tap()
        XCTAssertTrue(margin.waitForNonExistence(timeout: 5))
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        app.terminate()

        app = try reopen()
        XCTAssertFalse(app.otherElements["margin"].exists, "it stays closed")
        app.buttons["Margin"].tap()
        XCTAssertTrue(app.otherElements["margin"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.otherElements["margin"].frame.width, wide, accuracy: 3)
        app.buttons["Move to the left side"].tap()
        XCTAssertLessThan(app.otherElements["margin"].frame.midX, app.frame.midX)
    }

    func testSheetsAreInsertedFoldedAndRemoved() throws {
        var app = try open()
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        app.buttons["Pen"].tap()
        write(app, (0.3, 0.6), (0.7, 0.6))
        strokes(app, 1)
        XCTAssertFalse(hasMark(app))
        insert(app, page: 3)
        expect(title(app), "Inserted sheet")
        pageStarts(app, "Page 3 · 1 of 1")
        strokes(app, 0)
        write(app, (0.2, 0.3), (0.8, 0.35))
        strokes(app, 1)
        app.buttons["Dotted"].tap()
        insert(app, "Insert sheet", page: 3)
        pageStarts(app, "Page 3 · 2 of 2")
        strokes(app, 0)
        app.buttons["Previous sheet"].tap()
        pageStarts(app, "Page 3 · 1 of 2")
        strokes(app, 1)
        keep("m5-sheet")
        app.buttons["Fold sheet"].tap()
        expect(title(app), "Margin notes")
        strokes(app, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "folded-sheet").count, 2)
        XCTAssertTrue(hasMark(app), "the page shows at once that it has a sheet")
        keep("m6-folded")
        app.terminate()

        app = try reopen()
        expect(title(app), "Margin notes")
        // The mark at the corner of page 3 opens its first sheet.
        let area = app.otherElements["margin"].frame
        var opened = false
        for dy in stride(from: 90.0, through: 260, by: 14) where !opened {
            for dx in [24.0, 40, 60] where !opened {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: area.minX - dx, dy: dy)).tap()
                opened = title(app).label == "Inserted sheet"
            }
        }
        XCTAssertTrue(opened, "the mark on the page leads to the sheet")
        pageStarts(app, "Page 3 · 1 of 2")
        strokes(app, 1)

        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove the sheet"].waitForExistence(timeout: 5))
        XCTAssertEqual(title(app).label, "Inserted sheet", "nothing goes before the reader agrees")
        app.buttons["Remove the sheet"].tap()
        expect(title(app), "Margin notes")
        strokes(app, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "folded-sheet").count, 1)
    }

    /// The light side of the turned corner. Nothing else on the screen has its color, and a picture of the screen may lie on its side.
    private func hasMark(_ app: XCUIApplication) -> Bool {
        guard let image = app.screenshot().image.cgImage else { return false }
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func near(_ i: Int, _ value: Int) -> Bool { abs(Int(data[i]) - value) < 5 }
        var found = 0
        for i in stride(from: 0, to: data.count, by: 4) where near(i, 0xD8) && near(i + 1, 0xCB) && near(i + 2, 0xAA) { found += 1 }
        return found > 400
    }

    /// Pictures for the comparison with the design.
    func testLooksInBothLanguagesAndThemes() throws {
        for (language, name, write, next) in [("en", "english", "A reader writes the other half of the book.", "Next page"), ("fa", "persian", "خواننده نیمهٔ دیگر کتاب را می‌نویسد.", "صفحهٔ بعد")] {
            for theme in ["light", "dark"] {
                XCUIDevice.shared.orientation = .landscapeLeft
                let app = try launch(language: language, adding: [name], margin: true, theme: theme)
                app.buttons["book"].firstMatch.tap()
                XCTAssertTrue(app.buttons[next].waitForExistence(timeout: 10))
                if app.staticTexts["page"].label.contains("1") || app.staticTexts["page"].label.contains("۱") { app.buttons[next].tap() }
                let text = app.textViews["margin-text"]
                XCTAssertTrue(text.waitForExistence(timeout: 5))
                if (text.value as? String ?? "").isEmpty {
                    text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
                    text.typeText(write)
                }
                app.buttons[language == "fa" ? "قلم" : "Pen"].firstMatch.tap()
                for i in 0 ..< 3 { self.write(app, (0.15, 0.35 + 0.1 * Double(i)), (0.8, 0.38 + 0.1 * Double(i))) }
                Thread.sleep(forTimeInterval: 1)
                keep("look-\(language)-\(theme)-landscape")
                XCUIDevice.shared.orientation = .portrait
                app.buttons[language == "fa" ? "حاشیه" : "Margin"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 1.5)
                keep("look-\(language)-\(theme)-portrait")
                app.terminate()
            }
        }
    }

    func testStrokesAreSelectedMovedAndDeleted() throws {
        let app = try open()
        app.buttons["Pen"].tap()
        write(app, (0.4, 0.4), (0.6, 0.4))
        write(app, (0.4, 0.9), (0.6, 0.9))
        strokes(app, 2)
        app.buttons["Select strokes"].tap()
        // A tap takes the stroke under it.
        write(app, (0.5, 0.4), (0.501, 0.4))
        XCTAssertTrue(app.buttons["Delete strokes"].waitForExistence(timeout: 5))
        write(app, (0.5, 0.4), (0.55, 0.6))
        keep("m7-moved")
        app.buttons["Delete strokes"].tap()
        strokes(app, 1)
        app.buttons["Undo"].tap()
        strokes(app, 2)
        app.buttons["Undo"].tap()
        strokes(app, 2)
    }

    func testPortraitOpensThePanel() throws {
        let app = try open()
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        XCUIDevice.shared.orientation = .portrait
        expect(app.staticTexts["page"], "Page 2 of 4")
        XCTAssertFalse(app.otherElements["margin"].exists, "the page has the whole width")
        keep("m8-portrait")
        app.buttons["Margin"].tap()
        XCTAssertTrue(app.otherElements["margin"].waitForExistence(timeout: 5))
        // The margin of the printed opening, also when one page is shown.
        pageStarts(app, "Pages 2–3")
        insert(app)
        pageStarts(app, "Page 2 · 1 of 1")
        keep("m9-portrait-sheet")
        app.buttons["Fold sheet"].tap()
        app.buttons["Close the margin"].tap()
        XCTAssertTrue(app.otherElements["margin"].waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.otherElements["margin"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "folded-sheet").count, 1)
    }

    func testPersianBookHasItsMarginAtTheLeft() throws {
        let app = try open(language: "fa", "persian")
        let margin = app.otherElements["margin"]
        XCTAssertTrue(margin.waitForExistence(timeout: 5))
        XCTAssertLessThan(margin.frame.midX, app.frame.midX)
        app.buttons["صفحهٔ بعد"].tap()
        let text = app.textViews["margin-text"]
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        text.typeText("سکوت پیش از شناخت")
        keep("m10-persian")
    }

    func testFramesOfATurnBesideTheMargin() throws {
        let app = try open()
        app.buttons["Pen"].tap()
        for i in 0 ..< 6 { write(app, (0.15, 0.1 + Double(i) * 0.14), (0.85, 0.15 + Double(i) * 0.14)) }
        app.buttons["Done"].tap()
        for name in ["Next page", "Next page", "Previous page", "Previous page"] {
            app.buttons[name].tap()
            Thread.sleep(forTimeInterval: 1.4)
            let frames = XCTAttachment(string: app.staticTexts["page"].value as? String ?? "")
            frames.name = "frames"
            frames.lifetime = .keepAlways
            add(frames)
        }
        strokes(app, 6)
    }
}
