import XCTest

/// Walks through every screen and photographs it, on whatever device it runs.
final class TourTests: FolioTestCase {
    private func tour(_ language: String, _ orientation: UIDeviceOrientation, _ mark: String) throws {
        let fa = language == "fa"
        func t(_ en: String, _ persian: String) -> String { fa ? persian : en }
        XCUIDevice.shared.orientation = orientation
        let app = try launch(language: language, adding: ["persian", "english"])
        let book = app.buttons.matching(identifier: "book").firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 20))
        sleep(2)
        keep("\(mark)-library")
        for (name, en, persian) in [("notes", "Notes", "یادداشت‌ها"), ("statistics", "Statistics", "آمار"), ("settings", "Settings", "تنظیمات")] {
            let b = app.buttons[t(en, persian)].firstMatch
            if b.exists { b.tap(); sleep(1) }
            keep("\(mark)-\(name)")
        }
        app.buttons[t("Library", "کتابخانه")].firstMatch.tap()
        app.buttons.matching(identifier: "book").firstMatch.tap()
        sleep(2)
        keep("\(mark)-reader")
        for (name, en, persian) in [("contents", "Contents", "فهرست"), ("search", "Search in the book", "جستجو در کتاب"), ("notes", "Notes", "یادداشت‌ها")] {
            // On an iPad the rail has Notes too. The one of the book comes last.
            let open = try XCTUnwrap(app.buttons.matching(identifier: t(en, persian)).allElementsBoundByIndex.last)
            open.tap()
            sleep(1)
            keep("\(mark)-reader-\(name)")
            let close = app.buttons[t("Close", "بستن")]
            if close.exists { close.tap() } else { open.tap() }
            sleep(1)
        }
        app.buttons[t("Pen", "قلم")].firstMatch.tap()
        let finger = app.alerts.buttons[t("Draw with a finger", "نوشتن با انگشت")]
        if finger.waitForExistence(timeout: 2) {
            keep("\(mark)-reader-pen-question")
            finger.tap()
            sleep(1)
        }
        keep("\(mark)-reader-pen")
        app.buttons[t("Done", "تمام")].firstMatch.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 1)
        sleep(1)
        keep("\(mark)-reader-selection")
    }

    func testPortraitEn() throws { try tour("en", .portrait, "p-en") }
    func testLandscapeEn() throws { try tour("en", .landscapeLeft, "l-en") }
    func testPortraitFa() throws { try tour("fa", .portrait, "p-fa") }
    func testLandscapeFa() throws { try tour("fa", .landscapeLeft, "l-fa") }
}
