import PDFKit
import XCTest

/// T01 and T10: a file is added, or the reader is told why not. Never nothing.
final class ImportTests: FolioTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func book(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(Bundle(for: Self.self).path(forResource: name, ofType: "pdf"))))
    }
    private func file(_ name: String, _ data: Data) throws -> String {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url.path
    }
    private func locked() throws -> String {
        let path = folder.appendingPathComponent("locked.pdf")
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: book("english"))).write(to: path, withOptions: [.userPasswordOption: "a", .ownerPasswordOption: "a"]))
        return path.path
    }
    private func message(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func testEveryRefusedFileIsNamedWithItsReason() throws {
        let files = try [file("notes.pdf", Data("hello".utf8)), locked(), file("novel.epub", Data([0x50, 0x4B, 3, 4])), file("no extension", book("english"))]
        let app = try launch(language: "en", extra: ["FOLIO_TEST_IMPORT": files.joined(separator: "|")])
        XCTAssertTrue(app.alerts["Some files were not added"].waitForExistence(timeout: 20))
        for (name, reason) in [("notes.pdf", "not a PDF"), ("locked.pdf", "has a password"), ("novel.epub", "damaged")] {
            let line = message(app, containing: name).label
            XCTAssertTrue(line.contains(reason), line)
        }
        XCTAssertTrue(message(app, containing: "Books added: 1").exists)
        keep("60-refused")
        app.alerts.buttons["OK"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "book").count, 1, "the good one is in the library, whatever its name")
    }

    func testASecondResultDoesNotHideTheFirst() throws {
        let app = try launch(language: "en", extra: ["FOLIO_TEST_IMPORT": locked(), "FOLIO_TEST_LATER": file("notes.pdf", Data("hello".utf8))])
        XCTAssertTrue(app.alerts["This file was not added"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.alerts["Some files were not added"].waitForExistence(timeout: 15))
        XCTAssertTrue(message(app, containing: "locked.pdf").label.contains("has a password"))
        XCTAssertTrue(message(app, containing: "notes.pdf").label.contains("not a PDF"))
    }

    func testWithoutALibraryTheReaderIsToldWhy() throws {
        let app = try launch(language: "en", extra: ["FOLIO_TEST_BROKEN": "1", "FOLIO_TEST_LATER": file("later.pdf", book("english"))])
        let alert = app.alerts["Your library could not be opened"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["OK"].tap()
        XCTAssertFalse(app.buttons["add"].isEnabled)
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(alert.waitForExistence(timeout: 25), "a book sent now does not vanish without a word")
    }

    func testAFailedPickerSaysSo() throws {
        let app = try launch(language: "en", extra: ["FOLIO_TEST_PICKER_FAILS": "1"])
        XCTAssertTrue(app.alerts["This file was not added"].waitForExistence(timeout: 20))
        XCTAssertTrue(message(app, containing: "could not be read").exists)
    }

    func testAFileThatIsGoneSaysSo() throws {
        let app = try launch(language: "en", extra: ["FOLIO_TEST_OPEN": folder.appendingPathComponent("gone.pdf").path])
        XCTAssertTrue(app.alerts["This file was not added"].waitForExistence(timeout: 20))
    }

    func testASentBookIsSavedAndOpened() throws {
        let data = try book("persian"), path = try file("کتاب.pdf", data)
        let app = try launch(language: "en", extra: ["FOLIO_TEST_OPEN": path])
        let banner = app.descendants(matching: .any)["banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 20))
        XCTAssertTrue(banner.label.contains("Saved in your library"), banner.label)
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 5), "the book is open")
        keep("61-sent-book")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), data, "the original is as it was")
        app.terminate()

        // The same file again: it is still in the library, and it is not added twice.
        app.launch()
        XCTAssertTrue(app.alerts["You already have this book"].waitForExistence(timeout: 20))
        app.alerts.buttons["Read it"].tap()
        XCTAssertTrue(app.staticTexts["page"].waitForExistence(timeout: 10))
        leave(for: "Library", app)
        XCTAssertTrue(app.buttons["book"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "book").count, 1)
    }

    func testMessagesInPersian() throws {
        let app = try launch(language: "fa", extra: ["FOLIO_TEST_IMPORT": [file("یادداشت.pdf", Data("hello".utf8)), locked()].joined(separator: "|")])
        XCTAssertTrue(app.alerts["بعضی فایل‌ها اضافه نشد"].waitForExistence(timeout: 20))
        keep("62-refused-persian")
    }

    /// With one file a tap is enough. "Open" is only there when files are marked first.
    func testOneTapIsEnoughUnlessSeveralAreWanted() throws {
        let app = try launch(language: "en")
        let add = app.buttons["add"].firstMatch, cancel = app.buttons["Cancel"].firstMatch, open = app.buttons["Open"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        XCTAssertFalse(open.waitForExistence(timeout: 3))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))

        add.press(forDuration: 1.2)
        let several = app.buttons["Add several files"]
        XCTAssertTrue(several.waitForExistence(timeout: 5))
        several.tap()
        // The phone shows "Open" in the place of "Cancel", and only once a file is marked. The simulator has no files to mark.
        if isPhone {
            XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        } else {
            XCTAssertTrue(open.waitForExistence(timeout: 15))
        }
        cancel.tap()
    }
}
