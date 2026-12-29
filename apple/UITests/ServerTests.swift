import XCTest

/// The pages for the reader's own server and what sync does on the screen, on the real server of this computer. A device named "web" is the
/// TypeScript client. Without the server they are skipped.
final class ServerTests: FolioTestCase {
    private let then = "2026-01-01T00:00:00.000Z"

    override func setUp() {
        super.setUp()
        if host != nil { _ = try? ask("reset") }
    }
    private func needsHost() throws { try XCTSkipIf(host == nil, "needs the local server, see with-host.mjs") }

    /// A library that the web client has put on the server: one real book with a note. Returns the connection code.
    private func library(file: Bool = true) throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "english", withExtension: "pdf")), bytes = try Data(contentsOf: url)
        let base64 = bytes.base64EncodedString(), sha = try XCTUnwrap(ask("hash", ["base64": base64]) as? String)
        if file { try ask("putFile", ["name": "web", "base64": base64]) }
        try put("book", [
            "id": "b1", "title": "Shared book", "author": "Someone", "direction": "ltr", "status": "reading", "favorite": false, "createdAt": then, "updatedAt": then,
            "edition": ["id": "e1", "format": "pdf", "fileName": "english.pdf", "sha256": sha, "sizeBytes": bytes.count, "importedAt": then] as [String: Any],
        ])
        try put("annotation", note("n1", "Thought on the web", at: then))
        try ask("connect", ["name": "web", "code": "\(try XCTUnwrap(host))/#\(try XCTUnwrap(ask("code") as? String))"])
        try ask("sync", ["name": "web"])
        return try XCTUnwrap(ask("connectionCode", ["name": "web"]) as? String)
    }
    private func put(_ type: String, _ data: [String: Any]) throws { try ask("put", ["name": "web", "type": type, "data": data]) }
    private func note(_ id: String, _ text: String, at: String) -> [String: Any] {
        ["id": id, "editionId": "e1", "type": "note", "locator": place, "quote": "words of the author", "personalText": text, "color": "sun", "place": "Page 1", "forReview": false, "revision": 1, "createdAt": then, "updatedAt": at]
    }
    private var place: [String: Any] { ["v": 1, "kind": "pdf", "editionId": "e1", "pageIndex": 0] }
    private var now: String { Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)) }

    private func state(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["state"].firstMatch }
    /// The state is above what was looked at last, and a list keeps only the rows on the screen.
    private func isInSync(_ app: XCUIApplication) -> Bool {
        if !state(app).exists, app.navigationBars["Your own server"].exists { app.swipeDown() }
        return state(app).exists && state(app).label.contains("Everything is in sync")
    }
    private func connected(_ code: String, language: String = "en", extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language: language, extra: extra)
        openServerPage(app)
        enter(code: code, app)
        XCTAssertTrue(state(app).waitForExistence(timeout: 20))
        return app
    }
    /// It comes with the first answer of the server, and stands under the state.
    private func problem(_ app: XCUIApplication) -> XCUIElement {
        let problem = app.descendants(matching: .any)["problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 30))
        return problem
    }
    private func message(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["server-message"].firstMatch }

    // MARK: Connecting

    func testANewServerIsSetUpAndItsCodeIsKept() throws {
        try needsHost()
        let app = try launch(language: "en", adding: ["english"])
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 20))
        openServerPage(app)
        keep("s01-not-connected")
        find(app.buttons["Set up a new server"], in: app)
        app.buttons["Set up a new server"].tap()
        let secret = app.descendants(matching: .any)["secret"].firstMatch
        XCTAssertTrue(secret.waitForExistence(timeout: 5))
        let value = try XCTUnwrap(secret.value as? String)
        XCTAssertEqual(value.count, 64)
        keep("s02-set-up")

        let address = app.textFields["address"]
        find(address, in: app)
        address.tap()
        address.typeText(try XCTUnwrap(host))
        // On an iPad lying down the keyboard covers the button.
        app.typeText("\n")
        expect(message(app), "OWNER on the server does not fit this device. Copy the value again and enter it in Cloudflare.")
        try ask("owner", ["value": value])
        find(app.buttons["Done, connect"], in: app)
        app.buttons["Done, connect"].tap()

        let end = app.textFields["code-end"]
        XCTAssertTrue(app.staticTexts["Keep your connection code"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.images["qr"].exists || app.descendants(matching: .any)["qr"].exists)
        let code = try XCTUnwrap(app.descendants(matching: .any)["secret"].firstMatch.value as? String)
        XCTAssertTrue(code.hasPrefix(try XCTUnwrap(host) + "/#"))
        keep("s03-keep-code")
        find(end, in: app)
        end.tap()
        end.typeText("ZZZZZ\n")
        XCTAssertTrue(app.descendants(matching: .any)["code-wrong"].waitForExistence(timeout: 5))
        end.tap()
        end.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + code.suffix(5).lowercased() + "\n")
        XCTAssertTrue(app.staticTexts["Keep your connection code"].waitForNonExistence(timeout: 5))
        until("in sync") { isInSync(app) }
        keep("s04-connected")

        // The web client opens the same library with that code, with the file of the book.
        try ask("connect", ["name": "web", "code": code])
        let books = try rows("web", "book")
        XCTAssertEqual(books.count, 1)
        XCTAssertNotNil(try ask("download", ["name": "web", "id": try XCTUnwrap(books[0]["id"])]) as? String)
    }

    func testACodeBringsTheLibraryAndEditsGoBothWays() throws {
        try needsHost()
        let app = try connected(try library())
        until("in sync") { isInSync(app) }
        leave(for: "Library", app)
        let book = app.buttons["book"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        XCTAssertTrue(book.label.contains("Not downloaded yet"))
        keep("s10-not-downloaded")
        book.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")

        // While the book is open: a note there, ink here.
        takePen(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: 0.55)))
        try until("ink on the web") { try rows("web", "ink").count == 1 }
        try put("ink", ["id": "i9", "editionId": "e1", "pageIndex": 0, "tool": "pen", "color": "#8F4C38", "width": 0.01, "points": [[0.2, 0.7, 0.5], [0.8, 0.7, 0.5]], "order": 5, "createdAt": then])
        try put("annotation", note("n1", "Changed on the web", at: now))
        try ask("sync", ["name": "web"])
        // The next round is up to five minutes away. Coming back to the app starts one.
        XCUIDevice.shared.press(.home)
        app.activate()
        expect(app.staticTexts["page"], "Page 1 of 4")
        Thread.sleep(forTimeInterval: 5)
        keep("s11-ink-from-both")
        app.buttons["Done"].firstMatch.tap()
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["Changed on the web"].waitForExistence(timeout: 20))

        // An open form holds what comes from outside, and its Save is the last word.
        app.buttons["note"].firstMatch.tap()
        let field = app.descendants(matching: .any)["personal"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(" and here")
        app.buttons["Save"].tap()
        try until("the note on the web") { try (rows("web", "annotation").first?["personalText"] as? String)?.contains("and here") == true }

        // Deleted there.
        try ask("remove", ["name": "web", "type": "annotation", "id": "n1"])
        try ask("sync", ["name": "web"])
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForNonExistence(timeout: 30))
    }

    /// Page 3 is the second page of an open pair on an iPad, so the pair begins one page earlier. That is no reading.
    func testOpeningABookDoesNotMoveThePlaceOfAnotherDevice() throws {
        try needsHost()
        let code = try library()
        try put("position", ["editionId": "e1", "locator": ["v": 1, "kind": "pdf", "editionId": "e1", "pageIndex": 2], "progress": 0.66, "label": "Page 3 of 4", "updatedAt": then])
        try ask("sync", ["name": "web"])
        let app = try connected(code)
        until("in sync") { isInSync(app) }
        leave(for: "Library", app)
        app.buttons["book"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 20))
        rest()
        XCTAssertFalse(app.staticTexts["page"].label.hasPrefix("Page 1 "), app.staticTexts["page"].label)
        // The bookmark is made later than a place saved by opening would be, so both would arrive together.
        app.buttons["Bookmark this page"].firstMatch.tap()
        try until("the bookmark on the web") {
            try ask("sync", ["name": "web"])
            return try rows("web", "bookmark").count == 1
        }
        XCTAssertEqual(try rows("web", "position").first?["updatedAt"] as? String, then)
    }

    func testTheCodeCanBeScanned() throws {
        try needsHost()
        let app = try launch(language: "en", extra: ["FOLIO_TEST_SCAN": try library()])
        openServerPage(app)
        app.buttons["Scan the QR code"].tap()
        until("in sync") { isInSync(app) }
    }

    func testWithoutACameraTheCodeIsTyped() throws {
        try needsHost()
        let app = try launch(language: "en")
        openServerPage(app)
        app.buttons["Scan the QR code"].tap()
        XCTAssertTrue(app.staticTexts["camera-message"].waitForExistence(timeout: 10))
        keep("s12-no-camera")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Scan the QR code"].waitForExistence(timeout: 5))
    }

    func testWrongCodesAndALostConnectionAreExplained() throws {
        try needsHost()
        let code = try library(), app = try launch(language: "en")
        openServerPage(app)
        enter(code: "hello", app)
        expect(message(app), "This is not a connection code. It begins with the address of the server and ends with five groups of five characters.")
        app.terminate()

        app.launch()
        openServerPage(app)
        let last = code.last == "7" ? "8" : "7"
        enter(code: code.dropLast() + last, app)
        expect(message(app), "This code does not fit the server. It may have been changed; get the new one from a connected device.")
        keep("s13-wrong-code")
        app.terminate()

        try ask("fault", ["match": "", "times": 50])
        app.launch()
        openServerPage(app)
        enter(code: code, app)
        expect(message(app), "The server could not be reached. Your changes stay here until the connection is back.")
        try ask("heal")
        app.buttons["connect"].tap()
        until("in sync") { isInSync(app) }
    }

    func testAnotherLibraryOnTheServerIsErasedOnlyAfterTwoQuestions() throws {
        try needsHost()
        _ = try library()
        let app = try launch(language: "en", adding: ["persian"])
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 20))
        openServerPage(app)
        find(app.buttons["Set up a new server"], in: app)
        app.buttons["Set up a new server"].tap()
        let secret = app.descendants(matching: .any)["secret"].firstMatch
        XCTAssertTrue(secret.waitForExistence(timeout: 5))
        try ask("ownerInUse", ["value": try XCTUnwrap(secret.value as? String)])
        let address = app.textFields["address"]
        find(address, in: app)
        address.tap()
        address.typeText(try XCTUnwrap(host))
        app.typeText("\n")
        let first = app.buttons["Erase it and start again"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        keep("s14-in-use")
        first.tap()
        let second = app.alerts.buttons["Erase it"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        keep("s15-in-use-sure")
        second.tap()
        XCTAssertTrue(app.staticTexts["Keep your connection code"].waitForExistence(timeout: 20))
    }

    // MARK: Troubles

    func testAServerWithoutFilesSyncsNotesAndSaysSo() throws {
        try needsHost()
        try ask("reset", ["files": false])
        let code = try library(file: false), app = try launch(language: "en")
        openServerPage(app)
        enter(code: code, app)
        let problem = problem(app)
        XCTAssertTrue(problem.label.contains("R2 is off"), problem.label)
        keep("s20-no-files")
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["Thought on the web"].waitForExistence(timeout: 10))
        app.buttons["Library"].firstMatch.tap()
        app.buttons["book"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["fetch-problem"].waitForExistence(timeout: 10))
        keep("s21-file-not-there")
        app.buttons["Go to the library"].tap()
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 5))
    }

    func testAFullServerKeepsTheNotesHere() throws {
        try needsHost()
        let app = try connected(try library())
        until("in sync") { isInSync(app) }
        try ask("fault", ["match": "POST push", "times": 50, "how": "full"])
        leave(for: "Notes", app)
        app.buttons["note"].firstMatch.tap()
        app.switches["Keep for review"].switches.firstMatch.tap()
        app.buttons["Save"].tap()
        openServerPage(app)
        let problem = problem(app)
        XCTAssertTrue(problem.label.contains("The server is full"), problem.label)
        XCTAssertFalse(app.descendants(matching: .any)["to-send"].firstMatch.label.contains("Nothing"))
        keep("s22-full")
        try ask("heal")
        app.buttons["Sync now"].tap()
        until("in sync") { isInSync(app) }
        XCTAssertEqual(try rows("web", "annotation").first?["forReview"] as? Bool, true)
    }

    func testARemovedDeviceKeepsItsLibrary() throws {
        try needsHost()
        let app = try connected(try library())
        until("in sync") { isInSync(app) }
        let all = try XCTUnwrap(ask("devices", ["name": "web"]) as? [[String: Any]])
        try ask("removeDevice", ["name": "web", "id": try XCTUnwrap(all.first { $0["me"] as? Bool != true }?["id"])])
        app.buttons["Sync now"].tap()
        expect(message(app), "This device is no longer connected: it was removed on another device, or the server was emptied. The library here is safe.")
        keep("s23-removed")
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["Thought on the web"].waitForExistence(timeout: 10))
    }

    // MARK: Devices and leaving

    func testDevicesCodesAndTheExtension() throws {
        try needsHost()
        let app = try connected(try library())
        until("in sync") { isInSync(app) }
        find(app.buttons["Show the connection code"], in: app)
        XCTAssertTrue(app.staticTexts["This device"].exists)
        keep("s30-devices")
        app.buttons["Show the connection code"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["qr"].firstMatch.waitForExistence(timeout: 10))
        find(app.descendants(matching: .any)["secret"].firstMatch, in: app)
        keep("s31-code")
        find(app.buttons["Close"], in: app)
        app.buttons["Close"].tap()

        find(app.buttons["Add a browser extension"], in: app)
        app.buttons["Add a browser extension"].tap()
        let secret = app.descendants(matching: .any)["secret"].firstMatch
        XCTAssertTrue(secret.waitForExistence(timeout: 10))
        let add = try XCTUnwrap(secret.value as? String)
        XCTAssertTrue(add.contains("#add."))
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "persian", withExtension: "pdf"))
        try ask("offer", ["code": add, "base64": try Data(contentsOf: url).base64EncodedString(), "title": "From the browser", "source": "https://example.org/a.pdf"])
        try ask("offer", ["code": add, "base64": Data("%PDF-1.7 but no more than that".utf8).base64EncodedString(), "title": "Not a book"])
        find(app.buttons["Close"], in: app)
        app.buttons["Close"].tap()
        for _ in 0 ..< 6 where !app.buttons["Sync now"].isHittable { app.swipeDown() }
        app.buttons["Sync now"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 20), "the file that is no book is refused, with its reason")
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Not a book'")).firstMatch.exists)
        keep("s32-refused")
        app.alerts.buttons.firstMatch.tap()
        until("two books on the web", within: 60) { (try? rows("web", "book").count) == 2 }

        // The web device goes.
        let remove = app.buttons["Remove"].firstMatch
        find(remove, in: app)
        remove.tap()
        XCTAssertTrue(app.buttons["Remove this device"].waitForExistence(timeout: 5))
        keep("s33-remove-device")
        app.buttons["Remove this device"].firstMatch.tap()
        expect(message(app), "Device removed. If it was lost or stolen, change the connection code too.")

        find(app.buttons["Change the connection code"], in: app)
        app.buttons["Change the connection code"].tap()
        XCTAssertTrue(app.buttons["Make a new code"].waitForExistence(timeout: 5))
        app.buttons["Make a new code"].tap()
        XCTAssertTrue(app.staticTexts["Keep your connection code"].waitForExistence(timeout: 15))
        leave(for: "Library", app)
        until("two books here") { app.buttons.matching(identifier: "book").count == 2 }
    }

    func testDisconnectAndDeleteLeaveTheLibraryHere() throws {
        try needsHost()
        let code = try library(), app = try connected(code)
        until("in sync") { isInSync(app) }
        find(app.buttons["Disconnect"], in: app)
        app.buttons["Disconnect"].tap()
        keep("s40-disconnect")
        app.buttons.matching(identifier: "Disconnect").allElementsBoundByIndex.last!.tap()
        expect(message(app), "Disconnected. Your library is still here.")

        enter(code: code, app)
        until("in sync again") { isInSync(app) }
        let erase = app.buttons["Delete everything on my server"]
        find(erase, in: app)
        erase.tap()
        XCTAssertTrue(app.buttons["Delete everything"].waitForExistence(timeout: 5))
        app.buttons["Delete everything"].firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["Delete it all from the server"].waitForExistence(timeout: 5))
        keep("s41-delete-sure")
        app.alerts.buttons["Delete it all from the server"].tap()
        expect(message(app), "The server is empty. The library on this device is untouched.")
        XCTAssertEqual(try XCTUnwrap(ask("parts") as? [String]).count, 0)
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["Thought on the web"].waitForExistence(timeout: 10))
    }

    func testThePagesInPersian() throws {
        try needsHost()
        let code = try library(), app = try launch(language: "fa")
        openServerPage(app)
        keep("s50-fa-not-connected")
        enter(code: code, app)
        until("in sync") { state(app).exists && state(app).label.contains("همه چیز همگام است") }
        keep("s51-fa-connected")
        find(app.buttons["نشان دادن کد اتصال"], in: app)
        keep("s52-fa-devices")
        app.buttons["نشان دادن کد اتصال"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["qr"].firstMatch.waitForExistence(timeout: 10))
        keep("s53-fa-code")
        find(app.buttons["پاک کردن همه چیز از سرورم"], in: app)
        keep("s54-fa-leave")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["server"].waitForExistence(timeout: 5))
        keep("s55-fa-settings")
    }
}
