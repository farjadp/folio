import XCTest

class FolioTestCase: XCTestCase {
    let library = UUID().uuidString

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    func launch(language: String, adding names: [String] = [], extra: [String: String] = [:], margin: Bool = false, theme: String? = nil) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "fa" ? "fa_IR" : "en_CA"]
        let bundle = Bundle(for: Self.self)
        let paths = try names.map { try XCTUnwrap(bundle.path(forResource: $0, ofType: "pdf")) }
        app.launchEnvironment = ["FOLIO_TEST_LIBRARY": library, "FOLIO_TEST_IMPORT": paths.joined(separator: "|"), "FOLIO_TEST_AI": "1"].merging(extra) { $1 }
        // Tests that touch the book at fixed places were written for a book that has the whole width.
        if !margin { app.launchEnvironment["FOLIO_TEST_NO_MARGIN"] = "1" }
        if let theme { app.launchArguments += ["-theme", theme] }
        app.launch()
        return app
    }

    func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Taps once, when the button lies still. The simulator may change its keyboard after typing, and then a sheet moves.
    func tapWhenStill(_ button: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 5), line: line)
        var last = CGRect.null, since = Date.now
        let end = Date.now + 10
        while Date.now < end {
            let now = button.frame
            if now != last || !button.isEnabled { (last, since) = (now, .now) } else if Date.now.timeIntervalSince(since) > 1 { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        button.tap()
    }

    func expect(_ element: XCUIElement, _ label: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 8), .completed, "expected \(label), saw \(element.label)", line: line)
    }

    func openEnglish(extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language: "en", adding: ["english"], extra: extra)
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        book.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")
        return app
    }

    func find(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 8 where !(element.exists && element.isHittable && element.frame.maxY < app.frame.height * 0.9) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.35)))
        }
        XCTAssertTrue(element.exists)
    }
}
