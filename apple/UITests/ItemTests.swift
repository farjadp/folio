import XCTest

/// Text boxes, pictures and stickers beside the book, in advanced mode. See ADR44.
final class ItemTests: FolioTestCase {
    /// On a phone the margin always lies over the book. See `MarginOnPhoneTests`.
    override func setUpWithError() throws { try only(phone: false) }

    private func open(_ language: String = "en", _ name: String = "english", new: Bool = true, theme: String? = nil, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language: language, adding: new ? [name] : [], extra: extra, margin: true, theme: theme)
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        return app
    }
    private func item(_ app: XCUIApplication, _ kind: String) -> XCUIElement { app.descendants(matching: .any)["item-\(kind)"].firstMatch }
    private func count(_ app: XCUIApplication, _ kind: String, _ n: Int, line: UInt = #line) {
        let all = app.descendants(matching: .any).matching(identifier: "item-\(kind)")
        let match = expectation(for: NSPredicate { _, _ in all.count == n }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(n) \(kind), saw \(all.count)", line: line)
    }
    private func value(_ element: XCUIElement, _ text: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(text), saw \(element.value ?? "")", line: line)
    }
    private func write(_ app: XCUIApplication, _ text: String, button: String = "Text box") {
        app.buttons[button].firstMatch.tap()
        let words = app.textViews["item-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.typeText(text)
    }
    private func drag(_ element: XCUIElement, _ dx: Double, _ dy: Double) {
        let from = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    private func paste(_ size: CGSize, _ app: XCUIApplication) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.42, green: 0.55, blue: 0.5, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.93, green: 0.85, blue: 0.66, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.55, y: size.height * 0.15, width: size.width * 0.25, height: size.width * 0.25))
        }
        app.buttons["Picture"].tap()
        let button = app.buttons["Paste"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    func testSwitchingHidesNothingAndIsRemembered() throws {
        var app = try open()
        XCTAssertFalse(app.buttons["Text box"].exists, "simple mode stays calm")
        app.buttons["advanced"].tap()
        write(app, "A box of my own")
        app.buttons["Finish the item"].tap()
        value(item(app, "text"), "A box of my own")
        app.terminate()

        app = try open(new: false)
        XCTAssertTrue(app.buttons["Text box"].waitForExistence(timeout: 5), "the choice is remembered")
        value(item(app, "text"), "A box of my own")
        app.buttons["advanced"].tap()
        XCTAssertFalse(app.buttons["Text box"].exists)
        value(item(app, "text"), "A box of my own")
        // In simple mode the item lies still, and a tap on the paper types as before.
        let before = item(app, "text").frame
        drag(item(app, "text"), 0, 60)
        XCTAssertFalse(app.buttons["Finish the item"].exists)
        XCTAssertEqual(item(app, "text").frame.width, before.width, accuracy: 1)
        app.textViews["margin-text"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        app.textViews["margin-text"].typeText("Plain words")
        XCTAssertEqual(app.textViews["margin-text"].value as? String, "Plain words")
        app.buttons["advanced"].tap()
        value(item(app, "text"), "A box of my own")
        XCTAssertEqual(app.textViews["margin-text"].value as? String, "Plain words")
    }

    func testAnItemIsMovedSizedTurnedCopiedAndTakenBack() throws {
        var app = try open()
        app.buttons["advanced"].tap()
        app.buttons["Sticker"].tap()
        app.buttons["💡"].tap()
        let sticker = item(app, "sticker")
        value(sticker, "💡")
        let start = sticker.frame
        drag(sticker, -50, 120)
        XCTAssertEqual(sticker.frame.midY, start.midY + 120, accuracy: 25)
        XCTAssertEqual(sticker.frame.midX, start.midX - 50, accuracy: 25)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertEqual(sticker.frame.midY, start.midY, accuracy: 3)
        app.buttons["Redo"].firstMatch.tap()
        XCTAssertEqual(sticker.frame.midY, start.midY + 120, accuracy: 25)

        drag(app.images["item-resize"].firstMatch, 40, 40)
        XCTAssertGreaterThan(sticker.frame.width, start.width + 30)
        let large = sticker.frame
        drag(app.images["item-turn"].firstMatch, 60, 40)
        XCTAssertGreaterThan(sticker.frame.width, large.width + 8, "a turned square needs more room")
        keep("i1-turned")
        app.buttons["Duplicate"].tap()
        count(app, "sticker", 2)
        app.buttons["Order"].tap()
        app.buttons["Send to back"].tap()
        app.buttons["Delete the item"].tap()
        count(app, "sticker", 1)
        app.buttons["Undo"].firstMatch.tap()
        count(app, "sticker", 2)
        app.terminate()

        app = try open(new: false)
        count(app, "sticker", 2)
        // A box with its first words is one step.
        write(app, "Once")
        app.buttons["Finish the item"].tap()
        count(app, "text", 1)
        app.buttons["Undo"].firstMatch.tap()
        count(app, "text", 0)
        // An empty box leaves nothing behind.
        app.buttons["Text box"].tap()
        XCTAssertTrue(app.textViews["item-words"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Finish the item"].tap()
        count(app, "text", 0)
    }

    func testAPictureIsPastedAndGoesIntoTheNotebook() throws {
        var app = try open()
        app.buttons["Next page"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        app.buttons["advanced"].tap()
        paste(CGSize(width: 6000, height: 4000), app)
        XCTAssertTrue(item(app, "image").waitForExistence(timeout: 30))
        let frame = item(app, "image").frame
        XCTAssertEqual(frame.width / frame.height, 1.5, accuracy: 0.05)
        app.buttons["Finish the item"].tap()
        // The Pencil's ink lies over it.
        app.buttons["Pen"].tap()
        let at = item(app, "image")
        at.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).press(forDuration: 0.05, thenDragTo: at.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
        value(app.staticTexts["margin-title"], "Handwriting: 1 stroke")
        app.buttons["Undo"].firstMatch.tap()
        value(app.staticTexts["margin-title"], "Handwriting: 0 strokes")
        app.buttons["Undo"].firstMatch.tap()
        count(app, "image", 0)
        app.buttons["Redo"].firstMatch.tap()
        app.buttons["Redo"].firstMatch.tap()
        count(app, "image", 1)
        value(app.staticTexts["margin-title"], "Handwriting: 1 stroke")
        keep("i2-picture-under-ink")
        app.buttons["Next page"].tap()
        count(app, "image", 0)
        app.terminate()

        app = try open(new: false)
        app.buttons["Previous page"].tap()
        count(app, "image", 1)
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Margin · Pages 2–3"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["sheet-note"].firstMatch.label.contains("Picture"))
        keep("i3-notebook")
    }

    func testPersianBox() throws {
        let words = "می‌گوید: چرا ژرف، پیچ و گچ؟ ۱۲۳۴۵۶۷۸۹۰ iPad"
        for theme in ["light", "dark"] {
            let app = try open("fa", "persian", new: theme == "light", theme: theme)
            if theme == "light" {
                app.buttons["advanced"].tap()
                write(app, words, button: "کادر متن")
                keep("i4-typing-fa")
                app.buttons["بزرگ‌تر"].tap()
                app.buttons["بزرگ‌تر"].tap()
                XCTAssertTrue(app.textViews["item-words"].firstMatch.exists, "a larger letter does not end the typing")
                app.buttons["فونت"].firstMatch.tap()
                keep("i5-fonts-fa")
                app.buttons["فونت کتاب"].tap()
                keep("i6-book-font-fa")
                app.buttons["فونت"].firstMatch.tap()
                // An app without the font file does not offer it.
                let hand = app.buttons["دست‌خط"], book = app.buttons["فونت کتاب"]
                XCTAssertTrue(book.waitForExistence(timeout: 5))
                (hand.exists ? hand : book).tap()
                app.buttons["پایان ویرایش مورد"].tap()
                app.buttons["برچسب"].tap()
                keep("i7-stickers-fa")
                app.buttons["پرچم شیر و خورشید"].tap()
                value(item(app, "sticker"), "پرچم شیر و خورشید")
                app.buttons["پایان ویرایش مورد"].tap()
            }
            value(item(app, "text"), words)
            keep("i8-fa-\(theme)")
            if theme == "dark" {
                // In portrait the margin opens over the book, with the same tools.
                XCUIDevice.shared.orientation = .portrait
                app.buttons["حاشیه"].firstMatch.tap()
                XCTAssertTrue(app.buttons["کادر متن"].waitForExistence(timeout: 8))
                value(item(app, "text"), words)
                item(app, "text").tap()
                XCTAssertTrue(app.buttons["پایان ویرایش مورد"].waitForExistence(timeout: 5))
                keep("i12-portrait-fa")
            }
            app.terminate()
        }
    }

    /// Every action has a name for VoiceOver, and large text of the iPad breaks nothing.
    func testOwnWordsByHandAndPlain() throws {
        let mixed = "Read slowly, think twice. آهسته بخوان، دوباره فکر کن ۱۲۳"
        let app = try open()
        app.textViews["margin-text"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        app.textViews["margin-text"].typeText("Read slowly, think twice.\nآهسته بخوان، می‌پرسم چرا گچ ژرف ۱۲۳\n\(mixed)")
        keep("i9-margin-hand")
        app.buttons["Appearance"].tap()
        XCTAssertTrue(app.buttons["One page at a time"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["One page at a time"].isEnabled)
        let choice = app.buttons["My words in handwriting"]
        guard choice.waitForExistence(timeout: 3) else {
            // An app without the font file has no such choice.
            XCTAssertFalse(app.buttons["Handwriting font"].exists)
            return keep("i9-no-font")
        }
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
        keep("i10-margin-plain")
        XCTAssertTrue((app.textViews["margin-text"].value as? String ?? "").hasPrefix("Read slowly"))
        app.buttons["Appearance"].tap()
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
    }

    func testLargeTextKeepsTheWords() throws {
        let words = "Slow words, آهسته"
        var open = try self.open()
        open.textViews["margin-text"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        open.textViews["margin-text"].typeText(words)
        // Typed words are saved half a second after the last letter.
        sleep(1)
        open.terminate()
        open = XCUIApplication()
        open.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_CA", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        open.launchEnvironment = ["FOLIO_TEST_LIBRARY": library]
        open.launch()
        open.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(open.staticTexts[words].waitForExistence(timeout: 8), "VoiceOver reads the words, not their look")
        keep("i11-large-text")
    }
}
