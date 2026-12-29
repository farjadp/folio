import XCTest

/// Reading EPUB books, the way a person does it. The books are made by apple/Spikes/epub/make_books.py.
final class EpubReadingTests: FolioTestCase {
    private func launch(_ language: String, _ books: [String], extra: [String: String] = [:]) throws -> XCUIApplication {
        let bundle = Bundle(for: Self.self)
        let paths = try books.map { name in
            let parts = name.split(separator: ".").map(String.init)
            return try XCTUnwrap(bundle.path(forResource: parts[0], ofType: parts.count > 1 ? parts[1] : "epub"))
        }
        return try launch(language: language, extra: ["FOLIO_TEST_IMPORT": paths.joined(separator: "|")].merging(extra) { $1 })
    }
    private func open(_ language: String, _ book: String, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = try launch(language, [book], extra: extra)
        let cover = app.buttons["book"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 20))
        cover.tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 20))
        // The first page needs a web process, which a busy Mac starts slowly. The label has no comma before that.
        let set = expectation(for: NSPredicate(format: "label CONTAINS ',' OR label CONTAINS '،'"), evaluatedWith: app.staticTexts["page"])
        wait(for: [set], timeout: 90)
        return app
    }
    private func page(_ app: XCUIApplication, _ start: String, timeout: TimeInterval = 40, line: UInt = #line) {
        let label = app.staticTexts["page"]
        let match = expectation(for: NSPredicate(format: "label BEGINSWITH %@", start), evaluatedWith: label)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: timeout), .completed, "expected \(start), saw \(label.label)", line: line)
    }
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat, hold: TimeInterval = 0, speed: XCUIGestureVelocity = 700) {
        app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.72))
            .press(forDuration: 0.03, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.66)), withVelocity: speed, thenHoldForDuration: hold)
    }

    func testReadTurnAndComeBack() throws {
        try only(phone: false)
        var app = try open("en", "english")
        page(app, "Part 1, page 1 of")
        rest()
        keep("e1-english-landscape")
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        rest()
        XCTAssertEqual(sounds(app), "1")

        drag(app, from: 0.68, to: 0.58, hold: 0.4)
        rest()
        page(app, "Part 1, page 2 of")
        XCTAssertEqual(sounds(app), "1", "a page that falls back is silent")

        drag(app, from: 0.68, to: 0.3, hold: 0.4)
        rest()
        XCTAssertEqual(sounds(app), "2")
        // On into the next chapter, faster than the paper lands.
        for _ in 0 ..< 5 { app.buttons["Next page"].tap() }
        page(app, "Part 2")
        rest()
        XCTAssertEqual(sounds(app), "7")
        // And back over the border, to the last page of the chapter before.
        while app.staticTexts["page"].label.hasPrefix("Part 2") {
            let was = app.staticTexts["page"].label
            app.buttons["Previous page"].tap()
            let moved = expectation(for: NSPredicate(format: "label != %@", was), evaluatedWith: app.staticTexts["page"])
            wait(for: [moved], timeout: 40)
        }
        rest()
        keep("e2-last-page-of-chapter")
        app.buttons["Next page"].tap()
        page(app, "Part 2, page 1 of")

        // The contents, and the way back.
        app.buttons["Contents"].tap()
        app.buttons["Chapter 5"].firstMatch.tap()
        page(app, "Part 5, page 1 of")
        app.buttons["Back to where you were"].tap()
        page(app, "Part 2, page 1 of")
        app.buttons["Chapter 4"].firstMatch.tap()
        page(app, "Part 4, page 1 of")
        app.buttons["Contents"].tap()
        rest()
        let frames = XCTAttachment(string: app.staticTexts["page"].value as? String ?? "")
        frames.name = "frames"
        frames.lifetime = .keepAlways
        add(frames)

        app.terminate()
        app = try launch("en", [])
        app.buttons["Reading"].tap()
        page(app, "Part 4, page 1 of")

        XCUIDevice.shared.orientation = .portrait
        rest()
        page(app, "Part 4, page 1 of")
        rest()
        keep("e3-english-portrait")
    }

    func testPersianReadsFromTheRight() throws {
        try only(phone: false)
        let app = try open("fa", "persian")
        page(app, "بخش ۱، صفحهٔ ۱ از")
        rest()
        keep("e4-persian-landscape")
        // The left edge leads on.
        drag(app, from: 0.35, to: 0.75)
        page(app, "بخش ۱، صفحهٔ ۲ از")
        rest()
        drag(app, from: 0.75, to: 0.35)
        page(app, "بخش ۱، صفحهٔ ۱ از")
        for _ in 0 ..< 2 {
            drag(app, from: 0.35, to: 0.75)
            page(app, "بخش ۱، صفحهٔ ۲ از")
            drag(app, from: 0.75, to: 0.35)
            page(app, "بخش ۱، صفحهٔ ۱ از")
        }
        app.buttons["ظاهر"].tap()
        app.buttons["شب"].firstMatch.tap()
        rest()
        keep("e5-persian-appearance")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.95)).tap()
        rest()
        keep("e6-persian-night")
        XCUIDevice.shared.orientation = .portrait
        rest()
        rest()
        keep("e7-persian-night-portrait")
    }

    private func at(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    /// The same bars and touches as a PDF has on a small screen.
    func testOnASmallScreen() throws {
        try only(phone: true)
        let app = try open("en", "english")
        page(app, "Part 1, page 1 of")
        rest()
        keep("e60-small")
        XCTAssertFalse(app.buttons["Statistics"].exists, "an open book has the whole screen")
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        rest()
        XCTAssertEqual(sounds(app), "1")
        at(app, 0.95, 0.5).tap()
        page(app, "Part 1, page 3 of")
        rest()
        at(app, 0.05, 0.5).tap()
        page(app, "Part 1, page 2 of")
        rest()
        drag(app, from: 0.8, to: 0.2)
        page(app, "Part 1, page 3 of")
        rest()
        at(app, 0.5, 0.5).tap()
        XCTAssertTrue(app.buttons["Leave focus"].waitForExistence(timeout: 5))
        rest()
        keep("e61-small-focus")
        at(app, 0.5, 0.5).tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 5))
        page(app, "Part 1, page 3 of")

        app.buttons["Contents"].tap()
        app.buttons["Chapter 3"].firstMatch.tap()
        page(app, "Part 3, page 1 of")
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5), "the chapter is on the page, so the sheet goes away")
        app.buttons["Search in the book"].tap()
        let query = app.textFields["query"]
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        query.tap()
        query.typeText("marked sentence of chapter 5")
        let hit = app.buttons["hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 30))
        keep("e62-small-search")
        hit.tap()
        page(app, "Part 5, page 1 of")
        XCTAssertTrue(query.waitForNonExistence(timeout: 5))
        app.buttons["Back to where you were"].tap()
        page(app, "Part 3, page 1 of")
        rest()

        selectWord(app)
        rest()
        keep("e63-small-selection")
        app.buttons["Note"].firstMatch.tap()
        let field = app.descendants(matching: .any)["personal"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("A thought on the phone")
        app.buttons["Save"].tap()
        app.buttons["Notes"].tap()
        XCTAssertTrue(app.staticTexts["A thought on the phone"].waitForExistence(timeout: 10))
        rest()
        keep("e64-small-notes")
        app.buttons["Close"].tap()

        app.buttons["Appearance"].tap()
        XCTAssertTrue(app.buttons["Larger text"].waitForExistence(timeout: 5))
        rest()
        keep("e65-small-appearance")
        app.buttons["Larger text"].tap()
        app.buttons["Close"].tap()
        page(app, "Part 3, page 1 of")
        leave(for: "Notes", app)
        XCTAssertTrue(app.staticTexts["A thought on the phone"].waitForExistence(timeout: 10))
        app.buttons["Go to page"].firstMatch.tap()
        page(app, "Part 3, page 1 of")
    }

    func testPersianOnASmallScreenAndOnItsSide() throws {
        try only(phone: true)
        let app = try open("fa", "persian")
        page(app, "بخش ۱، صفحهٔ ۱ از")
        rest()
        keep("e66-small-persian")
        drag(app, from: 0.2, to: 0.8)
        page(app, "بخش ۱، صفحهٔ ۲ از")
        rest()
        at(app, 0.05, 0.5).tap()
        page(app, "بخش ۱، صفحهٔ ۳ از")
        XCUIDevice.shared.orientation = .landscapeLeft
        rest()
        rest()
        page(app, "بخش ۱")
        keep("e67-low-persian")
        for name in ["فهرست", "یادداشت‌ها", "ظاهر"] {
            app.buttons[name].firstMatch.tap()
            rest()
            keep("e68-low-\(name)")
            app.buttons["بستن"].firstMatch.tap()
            rest()
        }
    }

    private func selectWord(_ app: XCUIApplication, line: UInt = #line) {
        for y in [0.5, 0.45, 0.55, 0.4] {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)).press(forDuration: 1.0)
            if app.buttons["Underline"].waitForExistence(timeout: 6) { return }
        }
        XCTFail("no words were selected", line: line)
    }

    func testNotesBookmarksAndSearch() throws {
        try only(phone: false)
        var app = try open("en", "english")
        selectWord(app)
        rest()
        keep("e10-selection")
        app.buttons["Note"].firstMatch.tap()
        let field = app.descendants(matching: .any)["personal"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("My own thought")
        app.buttons["Save"].tap()
        app.buttons["Bookmark this page"].tap()
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 15))

        app.buttons["Search in the book"].tap()
        let query = app.textFields["query"]
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        query.typeText("marked sentence of chapter 5")
        XCTAssertTrue(app.staticTexts["1 result"].waitForExistence(timeout: 60))
        page(app, "Part 1, page 1 of")
        app.buttons["hit"].firstMatch.tap()
        page(app, "Part 5, page 1 of")
        rest()
        XCTAssertTrue(app.buttons["Bookmark this page"].exists, "the bookmark belongs to another page")
        keep("e11-search")
        app.buttons["Search in the book"].tap()

        app.buttons["Contents"].tap()
        XCTAssertTrue(app.buttons["bookmark-row"].waitForExistence(timeout: 10))
        rest()
        keep("e12-contents")
        app.buttons["bookmark-row"].tap()
        page(app, "Part 1, page 1 of")
        XCTAssertTrue(app.buttons["Remove bookmark"].waitForExistence(timeout: 15))
        app.buttons["Contents"].tap()
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        app.terminate()

        app = try launch("en", [])
        app.buttons["Notes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["My own thought"].waitForExistence(timeout: 20))
        keep("e13-notebook")
        app.buttons["Go to page"].firstMatch.tap()
        page(app, "Part 1, page 1 of", timeout: 90)
        app.buttons["Next page"].tap()
        page(app, "Part 1, page 2 of")
        app.buttons["Statistics"].firstMatch.tap()
        // Two pages lie open, so one turn is two pages. The first run may have saved its own turn before it was stopped.
        let turned = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Pages turned' AND (label CONTAINS '2' OR label CONTAINS '3' OR label CONTAINS '4')")).firstMatch
        let number = app.staticTexts.matching(NSPredicate(format: "label == '2' OR label == '4' OR label == '3'")).firstMatch
        XCTAssertTrue(turned.waitForExistence(timeout: 5) || number.waitForExistence(timeout: 5))
        rest()
        keep("e14-statistics")
    }

    /// XCTest calls links inside a web view not hittable, so this touches the place where they are.
    private func touch(_ app: XCUIApplication, _ element: XCUIElement, off: CGVector = .zero) {
        XCTAssertTrue(element.waitForExistence(timeout: 20))
        let at = element.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: at.midX + off.dx, dy: at.midY + off.dy)).tap()
    }

    func testPictureTableFootnoteAndLinks() throws {
        let app = try open("en", "rich")
        rest()
        keep("e20-rich")
        // Beside the small number, as a finger does.
        touch(app, app.links["1"].firstMatch, off: CGVector(dx: 9, dy: 4))
        XCTAssertTrue(app.staticTexts["footnote"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["footnote"].label, "The first note lives in another file.")
        keep("e21-footnote")
        app.buttons["Close"].firstMatch.tap()
        // On a narrow page the link goes over two lines. Its last letters are then at the left, and its middle is another link.
        let web = app.links["web page"].firstMatch.frame
        touch(app, app.links["web page"].firstMatch, off: web.height > 40 ? CGVector(dx: 12 - web.width / 2, dy: web.height / 4) : .zero)
        XCTAssertTrue(app.alerts.buttons["Stay in the book"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.alerts.staticTexts["https://example.com/ledger"].exists)
        app.alerts.buttons["Stay in the book"].tap()
        XCTAssertEqual(app.state, .runningForeground)
        touch(app, app.links["table in the next chapter"].firstMatch)
        page(app, "Part 2")
        rest()
        keep("e22-table")
        app.buttons["Back to where you were"].tap()
        page(app, "Part 1, page 1 of")
    }

    /// The first place was written by the web reader, see packages/core/fixtures/epub-text-v1.json. The words of the second are not in the book.
    func testANoteFromTheWebAndALostOne() throws {
        try only(phone: false)
        let places = """
        [{"editionId":"","href":"OEBPS/text/c2.xhtml","start":2576,"end":2616,"quote":" with no stamp and three different kinds","prefix":"t kinds of ink. A letter arrived","suffix":" of ink. A letter arrived with n","progression":0.30995066778967634},
         {"editionId":"","href":"OEBPS/text/c0.xhtml","start":40,"end":70,"quote":"Words of an earlier edition","prefix":"before that was gone","suffix":"after that is gone","progression":0.01}]
        """
        let app = try open("en", "english", extra: ["FOLIO_TEST_PLACES": places])
        app.buttons.matching(NSPredicate(format: "label == %@", "Notes")).element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["Note 0"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["lost"].firstMatch.waitForExistence(timeout: 40))
        rest()
        keep("e30-lost")
        app.staticTexts["Note 0"].tap()
        page(app, "Part 3")
        rest()
        keep("e31-web-note")

        app.buttons["Show its place again"].tap()
        page(app, "Part 1, page 1 of")
        rest()
        selectWord(app, place: true)
        app.buttons["Place the note here"].tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.descendants(matching: .any)["lost"].firstMatch)
        wait(for: [gone], timeout: 30)
        XCTAssertTrue(app.staticTexts["Note 1"].exists)
        rest()
        keep("e32-placed-again")
    }
    private func selectWord(_ app: XCUIApplication, place _: Bool) {
        let button = app.buttons["Place the note here"]
        for y in [0.5, 0.45, 0.55, 0.4] {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: y)).press(forDuration: 1.0)
            let on = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: button)
            if XCTWaiter.wait(for: [on], timeout: 6) == .completed { return }
        }
        XCTFail("no words were selected")
    }

    func testTheTypeChangesAndThePlaceStays() throws {
        try only(phone: false)
        let app = try open("en", "english")
        app.buttons["Contents"].tap()
        app.buttons["Chapter 3"].firstMatch.tap()
        page(app, "Part 3, page 1 of")
        app.buttons["Contents"].tap()
        for n in 2 ... 4 {
            app.buttons["Next page"].tap()
            page(app, "Part 3, page \(n) of")
        }
        let before = app.staticTexts["page"].label
        app.buttons["Appearance"].tap()
        for _ in 0 ..< 3 { app.buttons["Larger text"].tap() }
        XCTAssertEqual(app.staticTexts["size"].label, "26")
        app.buttons["Wide"].tap()
        app.buttons["Sepia"].firstMatch.tap()
        let changed = expectation(for: NSPredicate(format: "label != %@ AND label CONTAINS 'page'", before), evaluatedWith: app.staticTexts["page"])
        wait(for: [changed], timeout: 40)
        rest()
        XCTAssertTrue(app.staticTexts["page"].label.hasPrefix("Part 3"))
        keep("e40-larger-sepia")
        for _ in 0 ..< 3 { app.buttons["Smaller text"].tap() }
        app.buttons.matching(NSPredicate(format: "label == %@", "Normal")).element(boundBy: 1).tap()
        page(app, before)
    }

    func testLockedAndBrokenFilesAreExplained() throws {
        for (name, words) in [("drm", "locked by its shop"), ("broken", "damaged")] {
            let app = try launch("en", [name])
            XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 30), name)
            keep("e50-\(name)")
            app.terminate()
        }
    }

    func testAHostileBookOnlyShowsItsWords() throws {
        let app = try open("en", "hostile")
        XCTAssertTrue(app.staticTexts["Text that must stay."].waitForExistence(timeout: 30))
        rest()
        keep("e51-hostile")
        XCTAssertFalse(app.staticTexts["pwned"].exists)
    }
}
