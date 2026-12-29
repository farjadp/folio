import XCTest

class FolioTestCase: XCTestCase {
    let library = UUID().uuidString

    /// The same suite runs on both. An iPad reads on its side with two pages open, an iPhone upright with one.
    let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = isPhone ? .portrait : .landscapeLeft
    }

    func only(phone: Bool) throws { try XCTSkipIf(isPhone != phone, phone ? "for the iPhone layout" : "for the iPad layout") }

    /// Goes from an open book to a screen. On a phone the bar with the screens is away while a book is open.
    func leave(for screen: String, _ app: XCUIApplication) {
        let back = app.buttons["Back"]
        if isPhone, back.exists { back.tap() }
        XCTAssertTrue(app.buttons[screen].firstMatch.waitForExistence(timeout: 5))
        app.buttons[screen].firstMatch.tap()
    }

    func takePen(_ app: XCUIApplication) {
        app.buttons["Pen"].tap()
        let yes = app.alerts.buttons["Draw with a finger"]
        if isPhone, yes.waitForExistence(timeout: 2) { yes.tap() }
        XCTAssertTrue(app.otherElements["ink-bar"].waitForExistence(timeout: 5))
    }

    /// How often the page sounded, and on a phone how much it is enlarged.
    func sounds(_ app: XCUIApplication) -> String { (app.staticTexts["page"].value as? String ?? "").components(separatedBy: " ")[0] }
    func zoom(_ app: XCUIApplication) -> Double { Double((app.staticTexts["page"].value as? String ?? "").components(separatedBy: "zoom ").last ?? "") ?? 0 }
    /// The page number has settled for longer than a turn takes.
    func rest() { Thread.sleep(forTimeInterval: 1.2) }

    func launch(
        language: String, adding names: [String] = [], extra: [String: String] = [:], arguments: [String] = [], margin: Bool = false, theme: String? = nil
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "fa" ? "fa_IR" : "en_CA"] + arguments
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

    /// Turns the device and goes on when the window has its new shape.
    func turn(to orientation: UIDeviceOrientation, _ app: XCUIApplication, line: UInt = #line) {
        XCUIDevice.shared.orientation = orientation
        let turned = expectation(for: NSPredicate { _, _ in (app.windows.firstMatch.frame.height > app.windows.firstMatch.frame.width) == orientation.isPortrait }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [turned], timeout: 15), .completed, "the window did not turn", line: line)
    }

    func expect(_ element: XCUIElement, _ label: String, line: UInt = #line) {
        let match = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 20), .completed, "expected \(label), saw \(element.label)", line: line)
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

    // MARK: The reader's own server

    /// packages/sync/test/host.ts: the real server on this computer, and devices of the web app's client beside it. Run with
    /// node packages/sync/test/with-host.mjs xcodebuild test …
    var host: String? { ProcessInfo.processInfo.environment["FOLIO_SYNC_HOST"] }

    @discardableResult
    func ask(_ op: String, _ fields: [String: Any] = [:], line: UInt = #line) throws -> Any {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "\(try XCTUnwrap(host))/control")))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: fields.merging(["op": op]) { $1 })
        var data: Data?
        let done = expectation(description: op)
        URLSession.shared.dataTask(with: request) { got, _, _ in data = got; done.fulfill() }.resume()
        wait(for: [done], timeout: 60)
        let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
        XCTAssertNil(answer["error"], op, line: line)
        return answer["ok"] ?? NSNull()
    }

    /// Asks until it is so. The app syncs by itself, a few seconds after a change.
    func until(_ what: String, within seconds: Double = 40, line: UInt = #line, _ isSo: () throws -> Bool) rethrows {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if try isSo() { return }
            Thread.sleep(forTimeInterval: 0.7)
        }
        XCTFail("never: \(what)", line: line)
    }

    /// The rows of a device of the web client, after it has synced.
    func rows(_ name: String, _ kind: String) throws -> [[String: Any]] {
        try ask("sync", ["name": name])
        return try XCTUnwrap(ask("rows", ["name": name]) as? [[String: Any]]).filter { ($0["key"] as? String)?.hasPrefix(kind + "/") == true }.compactMap { $0["data"] as? [String: Any] }
    }

    func openServerPage(_ app: XCUIApplication) {
        leave(for: isPersian(app) ? "تنظیمات" : "Settings", app)
        let row = app.buttons["server"]
        find(row, in: app)
        row.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
    }
    func isPersian(_ app: XCUIApplication) -> Bool { app.launchArguments.contains("(fa)") }

    func enter(code: String, _ app: XCUIApplication) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'code' AND (elementType == %d OR elementType == %d)", XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let old = field.value as? String, !old.isEmpty, !old.contains("XXXXX") {
            field.press(forDuration: 1.2)
            if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        }
        field.typeText(code)
        app.buttons["connect"].tap()
    }
}
