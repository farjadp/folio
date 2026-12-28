import XCTest

final class SettingsTests: FolioTestCase {
    func testAKeyIsCheckedKeptAndUsedOnlyAfterConsent() throws {
        var app = try openEnglish()
        XCTAssertFalse(app.buttons["Ask"].exists, "no AI button before the reader turns it on")
        app.buttons["Settings"].tap()
        let toggle = app.switches["ai"]
        find(toggle, in: app)
        toggle.switches.firstMatch.tap()
        let row = app.buttons["anthropic"]
        find(row, in: app)
        keep("20-settings-ai")
        row.tap()
        enter("bad-key", app)
        expect(app.descendants(matching: .any)["key-message"].firstMatch, "The provider did not accept this key. Make a new one and add it in Settings.")
        app.secureTextFields["key"].tap()
        app.secureTextFields["key"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        enter("fake-key", app)
        expect(app.descendants(matching: .any)["key-message"].firstMatch, "The key works and is saved.")
        keep("21-key")
        app.terminate()

        app = try launch(language: "en")
        app.buttons["book"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Ask"].waitForExistence(timeout: 10), "the key is still there after a restart")
        app.buttons["Ask"].tap()
        app.buttons["Explain"].tap()
        XCTAssertTrue(app.buttons["Send this time"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["answer"].exists, "nothing is sent before the reader agrees")
        keep("22-consent")
        app.buttons["Send this time"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["answer"].firstMatch.waitForExistence(timeout: 10))
        keep("23-answer")
        app.links["[page 4]"].tap()
        expect(app.staticTexts["page"], "Page 4 of 4")
    }

    private func enter(_ key: String, _ app: XCUIApplication) {
        let field = app.secureTextFields["key"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(key)
        app.buttons["Check and save"].tap()
    }

    private func find(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 8 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.height * 0.9) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.35)))
        }
        XCTAssertTrue(element.exists)
    }

    func testThemesFontsAndStatistics() throws {
        var app = try openEnglish()
        sleep(7)
        app.buttons["Next page"].tap()
        app.buttons["Statistics"].tap()
        XCTAssertTrue(app.staticTexts["today"].waitForExistence(timeout: 10))
        keep("30-statistics-en")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Night"].waitForExistence(timeout: 5))
        keep("31-settings-en")
        app.buttons["Night"].tap()
        app.switches["Color the pages of a PDF too"].switches.firstMatch.tap()
        app.buttons["Reading"].tap()
        expect(app.staticTexts["page"], "Pages 2–3 of 4")
        sleep(1)
        keep("32-night-pages")
        app.terminate()

        app = try launch(language: "fa")
        app.buttons["تنظیمات"].tap()
        XCTAssertTrue(app.buttons["شب"].isSelected, "the theme is remembered")
        keep("33-settings-night-fa")
        app.buttons["سپیا"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "کلاسیک")).firstMatch.tap()
        keep("34-settings-sepia-classic-fa")
        app.buttons["آمار"].tap()
        keep("35-statistics-fa")
    }
}
