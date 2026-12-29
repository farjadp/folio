import XCTest

/// Two apps, an iPad and an iPhone, at the same time on one server of this computer. This program runs once on each; they wait for each other
/// through notes that they leave at the host. Run with packages/sync/test/pair.sh. Alone it is skipped.
final class PairTests: FolioTestCase {
    private let then = "2026-01-01T00:00:00.000Z"
    private var app: XCUIApplication!

    private func leave(_ name: String, _ value: String = "yes") throws { try ask("leave", ["name": name, "value": value]) }
    @discardableResult
    private func wait(_ name: String, line: UInt = #line) throws -> String {
        var value: String?
        try until("the other app: \(name)", within: 150, line: line) { value = try ask("read", ["name": name]) as? String; return value != nil }
        return try XCTUnwrap(value, line: line)
    }
    /// Both have come this far.
    private func meet(_ name: String, line: UInt = #line) throws {
        try leave("\(name) \(isPhone)")
        try wait("\(name) \(!isPhone)", line: line)
    }
    private func syncNow() {
        if !app.navigationBars["Your own server"].exists { openServerPage(app) }
        let button = app.buttons["Sync now"]
        for _ in 0 ..< 4 where !(button.exists && button.isHittable) { app.swipeDown() }
        button.tap()
    }
    private func inSync(line: UInt = #line) {
        let state = app.descendants(matching: .any)["state"].firstMatch
        until("in sync", line: line) { state.exists && state.label.contains("Everything is in sync") }
    }
    private func note(_ id: String, _ text: String) -> [String: Any] {
        ["id": id, "editionId": "e1", "type": "note", "locator": place, "quote": "", "personalText": text, "color": "sun", "place": "Page 1", "forReview": false, "revision": 1, "createdAt": then, "updatedAt": then]
    }
    private var place: [String: Any] { ["v": 1, "kind": "pdf", "editionId": "e1", "pageIndex": 0] }
    private func edit(_ old: String, adding text: String) {
        app.staticTexts[old].firstMatch.tap()
        let field = app.descendants(matching: .any)["personal"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
        app.buttons["Save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }
    /// Every note on the screen, as text.
    private func notes() -> [String] {
        app.buttons.matching(identifier: "note").allElementsBoundByIndex.map(\.label).sorted()
    }

    func testTwoAppsShowTheSameLibrary() throws {
        try XCTSkipIf(host == nil || ProcessInfo.processInfo.environment["FOLIO_PAIR"] == nil, "needs a second simulator, see pair.sh")
        // The library of the web client: a book, two notes, a sheet with words and a picture on it.
        if !isPhone {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "english", withExtension: "pdf")), bytes = try Data(contentsOf: url)
            let sha = try XCTUnwrap(ask("hash", ["base64": bytes.base64EncodedString()]) as? String)
            try ask("putFile", ["name": "web", "base64": bytes.base64EncodedString()])
            func put(_ type: String, _ data: [String: Any]) throws { try ask("put", ["name": "web", "type": type, "data": data]) }
            try put("book", [
                "id": "b1", "title": "Shared book", "author": "", "direction": "ltr", "status": "reading", "favorite": false, "createdAt": then, "updatedAt": then,
                "edition": ["id": "e1", "format": "pdf", "fileName": "english.pdf", "sha256": sha, "sizeBytes": bytes.count, "importedAt": then] as [String: Any],
            ])
            try put("annotation", note("n1", "First thought"))
            try put("annotation", note("n2", "Second thought"))
            let picture = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 60), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).pngData { $0.cgContext.setFillColor(UIColor.brown.cgColor); $0.fill(CGRect(x: 0, y: 0, width: 90, height: 60)) }
            let pictureSha = try XCTUnwrap(ask("hash", ["base64": picture.base64EncodedString()]) as? String)
            try ask("putFile", ["name": "web", "base64": picture.base64EncodedString(), "picture": true])
            try put("sheet", ["id": "margin~e1~0", "editionId": "e1", "anchor": place, "kind": "margin", "ordinal": 0, "paperStyle": "plain", "text": "Words in the margin", "folded": false, "createdAt": then, "updatedAt": then])
            try put("sheetItem", [
                "id": "p1", "editionId": "e1", "sheetId": "margin~e1~0", "kind": "image", "x": 0.5, "y": 0.5, "w": 0.5, "h": 0.33, "rotation": 0, "order": 0, "createdAt": then, "updatedAt": then,
                "asset": ["sha256": pictureSha, "type": "image/png", "width": 90, "height": 60, "sizeBytes": picture.count] as [String: Any],
            ])
            try ask("connect", ["name": "web", "code": "\(try XCTUnwrap(host))/#\(try XCTUnwrap(ask("code") as? String))"])
            try ask("sync", ["name": "web"])
            try leave("connection", try XCTUnwrap(ask("connectionCode", ["name": "web"]) as? String))
        }

        // 1. Both connect and show the same.
        app = try launch(language: "en", margin: true)
        openServerPage(app)
        enter(code: try wait("connection"), app)
        inSync()
        keep("p1-connected")
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["First thought"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Second thought"].exists)
        try meet("connected")

        // 2. The connection is lost. Both change the same note, the iPad deletes the other one while the iPhone writes in it.
        if !isPhone { try ask("fault", ["match": "", "times": 100_000]) ; try leave("offline") } else { try wait("offline") }
        edit("First thought", adding: isPhone ? " from the phone" : " from the iPad")
        if isPhone {
            edit("Second thought", adding: " kept")
        } else {
            app.staticTexts["Second thought"].tap()
            find(app.buttons["Delete this note"], in: app)
            app.buttons["Delete this note"].tap()
            XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
            app.buttons["Delete"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["Second thought"].waitForNonExistence(timeout: 5))
        }
        syncNow()
        let problem = app.descendants(matching: .any)["problem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 30))
        XCTAssertTrue(problem.label.contains("could not be reached"), problem.label)
        keep("p2-offline")
        try meet("edited")

        // 3. It is back. Nobody's words are lost, and what was written in counts more than its deletion.
        if !isPhone { try ask("heal"); try leave("online") } else { try wait("online") }
        for round in 1 ... 2 {
            syncNow()
            inSync()
            try meet("round \(round)")
        }
        leave(for: "Notes", app)
        until("both texts and the kept note") {
            let all = notes().joined(separator: "|")
            return all.contains("from the phone") && all.contains("from the iPad") && all.contains("Second thought") && all.contains("kept")
        }
        keep("p3-notes")

        // 4. Margin, picture and ink.
        app.buttons["Library"].firstMatch.tap()
        app.buttons["book"].firstMatch.tap()
        expect(app.staticTexts["page"], "Page 1 of 4")
        if !app.textViews["margin-text"].waitForExistence(timeout: 5) { app.buttons["Margin"].tap() }
        XCTAssertTrue(app.textViews["margin-text"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["margin-text"].value as? String, "Words in the margin")
        XCTAssertTrue(app.descendants(matching: .any)["item-image"].firstMatch.waitForExistence(timeout: 20))
        keep("p4-margin")
        if !isPhone {
            takePen(app)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.27, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.58)))
            try until("ink on the server") { try !rows("web", "ink").isEmpty }
            try leave("ink")
        } else {
            try wait("ink")
            XCUIDevice.shared.press(.home)
            app.activate()
            Thread.sleep(forTimeInterval: 8)
            if app.buttons["Close the margin"].exists { app.buttons["Close the margin"].tap() }
        }
        keep("p5-ink")
        try meet("drawn")

        // 5. The same library, word for word.
        app.buttons["Done"].firstMatch.exists ? app.buttons["Done"].firstMatch.tap() : ()
        syncNow()
        inSync()
        leave(for: "Notes", app)
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForExistence(timeout: 10))
        try leave("notes \(isPhone)", notes().joined(separator: "\n"))
        XCTAssertEqual(notes().joined(separator: "\n"), try wait("notes \(!isPhone)"))
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 5))
        keep("p6-library")
        try leave("books \(isPhone)", app.buttons["book"].firstMatch.label)
        XCTAssertEqual(app.buttons["book"].firstMatch.label, try wait("books \(!isPhone)"))
        try meet("end")
    }
}
