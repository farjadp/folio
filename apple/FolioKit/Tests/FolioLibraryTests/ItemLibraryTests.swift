import FolioCore
@testable import FolioLibrary
import ImageIO
import XCTest

/// Text boxes, pictures and stickers on the paper beside the book.
final class ItemLibraryTests: XCTestCase {
    private var root: URL!
    private let time = "2026-12-28T10:00:00.000Z"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func fixture(_ path: String) throws -> URL { try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/\(path)") }
    private func library(_ name: String = "library") throws -> Library { try Library(root: root.appendingPathComponent(name)) }
    private func start(_ library: Library) async throws -> MarginSheet {
        guard case .added(let book) = try await library.importFile(at: fixture("english.pdf")) else { throw LibraryError.unsupported }
        let e = book.edition.id
        let paper = MarginSheet(
            id: Margin.id(editionId: e, page: 1), editionId: e, anchor: .pdf(PdfLocator(editionId: e, pageIndex: 1)), kind: .margin, createdAt: time, updatedAt: time)
        try await library.save(paper)
        return paper
    }
    private func text(_ on: MarginSheet, _ id: String = "t") -> SheetItem {
        SheetItem(
            id: id, editionId: on.editionId, sheetId: on.id, kind: .text, x: 0.5, y: 0.4, w: 0.6, h: 0.1, order: 1, text: "«پژوهش» می‌گوید: چرا ژرف؟ ۱۲۳", font: "hand", size: 0.05,
            color: "#254778", align: .start, createdAt: time, updatedAt: time)
    }
    private func picture(_ on: MarginSheet, _ asset: SheetAsset, _ id: String = "p") -> SheetItem {
        SheetItem(id: id, editionId: on.editionId, sheetId: on.id, kind: .image, x: 0.5, y: 1, w: 0.5, h: 0.3, rotation: 12, order: 2, asset: asset, createdAt: time, updatedAt: time)
    }
    /// A photo as a phone makes it: with a place and the name of a camera.
    private func photo(_ w: Int, _ h: Int, type: String = "public.jpeg", clear: Bool = false, shade: CGFloat = 0.6) throws -> Data {
        let info = clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue))
        context.setFillColor(CGColor(red: shade, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        let out = NSMutableData(), target = try XCTUnwrap(CGImageDestinationCreateWithData(out, type as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 43.7, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera", kCGImagePropertyTIFFModel: "Secret"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:01 10:00:00"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return out as Data
    }
    private func facts(_ url: URL) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// Written by the code of commit 926f615, the first version with a margin.
    func testALibraryFromTheFirstMarginVersionLosesNothing() async throws {
        let folder = root.appendingPathComponent("library"), file = folder.appendingPathComponent("folio.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixture("library-v3/folio.sqlite"), to: file)
        let tables = ["books", "sheets", "sheetInk"]
        var before: [[[String]]] = []
        do {
            let raw = try RawDatabase(file)
            XCTAssertEqual(try raw.rows("PRAGMA user_version"), [["3"]])
            before = try tables.map { try raw.rows("SELECT * FROM \($0) ORDER BY 1") }
        }
        XCTAssertEqual(before.map(\.count), [1, 2, 3])
        let library = try library()
        let sheets = try await library.sheets(), items = try await library.sheetItems()
        XCTAssertEqual(sheets.map(\.text), ["Why? چرا؟", ""])
        XCTAssertEqual(items, [])
        try await library.changeSheetItems(add: [text(sheets[0])], remove: [])
        let raw = try RawDatabase(file)
        XCTAssertEqual(try raw.rows("PRAGMA user_version"), [["\(Database.version)"]])
        XCTAssertEqual(try raw.rows("PRAGMA integrity_check"), [["ok"]])
        XCTAssertEqual(try tables.map { try raw.rows("SELECT * FROM \($0) ORDER BY 1") }, before)
    }

    func testItemsSurviveARestartAndGoWithTheirSheet() async throws {
        let first = try library()
        let paper = try await start(first), asset = try await first.addPicture(photo(400, 200))
        try await first.changeSheetItems(add: [text(paper), picture(paper, asset)], remove: [])
        let again = try library()
        var items = try await again.sheetItems()
        XCTAssertEqual(items, [text(paper), picture(paper, asset)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.file(of: asset).path))
        let used = try await again.inkedSheets()
        XCTAssertEqual(used, [paper.id])

        try await again.deleteSheet(paper.id)
        items = try await again.sheetItems()
        XCTAssertEqual(items, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: again.file(of: asset).path), "kept for Undo until the next start")
        _ = try library()
        XCTAssertFalse(FileManager.default.fileExists(atPath: again.file(of: asset).path))
    }

    func testAPictureIsMadeSmallAndLosesItsMetadata() async throws {
        let library = try library()
        let data = try photo(5000, 3000)
        let asset = try await library.addPicture(data), same = try await library.addPicture(data)
        XCTAssertEqual(asset, same)
        // Turned upright, as the camera meant it.
        XCTAssertEqual(asset.height, 2048)
        XCTAssertEqual(Double(asset.width), 2048 * 0.6, accuracy: 2)
        XCTAssertEqual(asset.type, "image/jpeg")
        let all = try facts(library.file(of: asset))
        XCTAssertNil(all[kCGImagePropertyGPSDictionary])
        XCTAssertNil((all[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
        XCTAssertNil((all[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        let bytes = try Data(contentsOf: library.file(of: asset))
        XCTAssertEqual(bytes.count, asset.sizeBytes)
        XCTAssertNil(bytes.range(of: Data("Secret".utf8)))

        let clear = try await library.addPicture(photo(300, 300, type: "public.png", clear: true))
        XCTAssertEqual([clear.type, "\(clear.width)"], ["image/png", "300"], "a small picture is not enlarged")
    }

    func testAVeryLargePicture() async throws {
        let library = try library()
        // 96 million pixels, more than any iPhone photo of today.
        let asset = try await library.addPicture(photo(12000, 8000))
        XCTAssertEqual(max(asset.width, asset.height), 2048)
        // A small file can claim to be enormous. It is refused before anything is unpacked.
        var bomb = try photo(16, 16, type: "public.png")
        bomb.replaceSubrange(16 ..< 24, with: [0, 1, 0x86, 0xA0, 0, 1, 0x86, 0xA0])
        for bad in [bomb, Data("not a picture".utf8), Data()] {
            do {
                _ = try await library.addPicture(bad)
                XCTFail("accepted")
            } catch let error as LibraryError { XCTAssertTrue([.tooLarge, .unsupported, .corrupt].contains(error)) }
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("library/pictures").path)
        XCTAssertEqual(files, [asset.sha256])
    }

    #if os(macOS)
    /// A real disk that is really full, not a pretended error.
    func testAFullDiskKeepsWhatWasThere() async throws {
        func run(_ arguments: [String]) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        let image = root.appendingPathComponent("disk.dmg").path, disk = root.appendingPathComponent("disk")
        guard try run(["create", "-size", "12m", "-fs", "HFS+", "-volname", "full", image]) == 0, try run(["attach", image, "-nobrowse", "-mountpoint", disk.path]) == 0
        else { throw XCTSkip("no small disk could be made") }
        defer { _ = try? run(["detach", disk.path, "-force"]) }

        let library = try Library(root: disk.appendingPathComponent("library"))
        let paper = try await start(library), asset = try await library.addPicture(photo(400, 200))
        try await library.changeSheetItems(add: [picture(paper, asset)], remove: [])
        let filler = disk.appendingPathComponent("filler")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        for size in [1 << 20, 1 << 12, 512] { while (try? handle.write(contentsOf: Data(count: size))) != nil {} }
        try? handle.close()

        do {
            _ = try await library.addPicture(photo(2000, 2000, shade: 0.9))
            XCTFail("there was room")
        } catch { XCTAssertEqual(error as? LibraryError, .noSpace) }
        let items = try await library.sheetItems()
        XCTAssertEqual(items, [picture(paper, asset)])
        XCTAssertEqual(try Data(contentsOf: library.file(of: asset)).count, asset.sizeBytes)
        try FileManager.default.removeItem(at: filler)
        _ = try await library.addPicture(photo(2000, 2000, shade: 0.9))
    }
    #endif

    func testABackupCarriesItemsAndPictures() async throws {
        let one = try library()
        let paper = try await start(one), asset = try await one.addPicture(photo(400, 200))
        try await one.changeSheetItems(add: [text(paper), picture(paper, asset), picture(paper, asset, "again")], remove: [])
        let file = root.appendingPathComponent("a.folio")
        try await one.backUp(to: file)
        if let copy = ProcessInfo.processInfo.environment["FOLIO_KEEP_ITEMS"] { try FileManager.default.copyItem(atPath: file.path, toPath: copy) }
        XCTAssertEqual(try ZipReader(url: file).names.filter { $0.hasPrefix("pictures/") }, ["pictures/\(asset.sha256)"])

        let two = try library("two")
        for _ in 0 ..< 2 { _ = try await two.restore(from: file) }
        let items = try await two.sheetItems()
        XCTAssertEqual(Set(items), [text(paper), picture(paper, asset), picture(paper, asset, "again")])
        XCTAssertEqual(try Data(contentsOf: two.file(of: asset)), try Data(contentsOf: one.file(of: asset)))

        // On a device that has the same book under another id, the items move to its margin.
        let three = try library("three")
        let mine = try await start(three)
        _ = try await three.restore(from: file)
        let moved = try await three.sheetItems()
        XCTAssertEqual(moved.map(\.sheetId), [mine.id, mine.id, mine.id])
        XCTAssertTrue(moved.allSatisfy { $0.editionId == mine.editionId })
    }

    /// A library of version 0.1.0 with everything that came later: an EPUB with a note, a margin with ink and a picture.
    func testOldAndNewTravelTogether() async throws {
        let first = try library("first")
        _ = try await first.restore(from: fixture("library-v2/backup.folio"))
        let old = try await first.books()[0]
        guard case .added(let epub) = try await first.importFile(at: WebReading.file("persian")) else { return XCTFail("not added") }
        XCTAssertEqual(epub.edition.format, .epub)
        let note = Annotation(
            id: "note", editionId: epub.edition.id, type: .note, locator: .epub(EpubLocator(editionId: epub.edition.id, href: "c1", text: "یک دو سه", range: 3 ..< 5)),
            quote: "دو", color: .sun, place: "فصل ۱", createdAt: time, updatedAt: time)
        try await first.save(note)
        let paper = MarginSheet(
            id: Margin.id(editionId: old.edition.id, page: 1), editionId: old.edition.id, anchor: .pdf(PdfLocator(editionId: old.edition.id, pageIndex: 1)), kind: .margin,
            text: "beside", createdAt: time, updatedAt: time)
        try await first.save(paper)
        try await first.changeSheetInk(add: [SheetStroke(
            id: "s", editionId: paper.editionId, sheetId: paper.id, tool: .pen, color: "#254778", opacity: 1, width: 0.004, points: [[0.1, 0.1, 0.5], [0.2, 0.2, 0.5]], order: 1, createdAt: time
        )], remove: [])
        let asset = try await first.addPicture(photo(400, 200))
        try await first.changeSheetItems(add: [picture(paper, asset)], remove: [])
        let file = root.appendingPathComponent("all.folio")
        try await first.backUp(to: file)

        let second = try library("second")
        _ = try await second.restore(from: file)
        for table in ["books", "sheets", "sheetInk", "sheetItems"] + Database.perBook {
            let a = try RawDatabase(root.appendingPathComponent("first/folio.sqlite")).rows("SELECT * FROM \(table) ORDER BY 1")
            let b = try RawDatabase(root.appendingPathComponent("second/folio.sqlite")).rows("SELECT * FROM \(table) ORDER BY 1")
            XCTAssertFalse(a.isEmpty, table)
            XCTAssertEqual(a.count, b.count, table)
        }
        let notes = try await second.annotations(), books = try await second.books(), items = try await second.sheetItems()
        XCTAssertEqual(notes.first { $0.id == "note" }, note)
        XCTAssertEqual(items, [picture(paper, asset)])
        XCTAssertEqual(books.map(\.edition.format).filter { $0 == .epub }.count, 1)
        for book in books { XCTAssertEqual(try Data(contentsOf: second.file(of: book.edition)), try Data(contentsOf: first.file(of: book.edition))) }
        XCTAssertNoThrow(try EpubBook(url: second.file(of: epub.edition)))
    }

    /// A sheet beside the text of an EPUB has no page number.
    func testASheetWithAnEpubPlaceSurvivesABackup() async throws {
        let one = try library()
        let e = try await start(one).editionId
        let place = try JSONDecoder().decode(Locator.self, from: Data(#"{"v":1,"kind":"epub","editionId":"\#(e)","href":"text/one.xhtml","start":12,"end":40,"progression":0.25,"quote":"a","prefix":"","suffix":""}"#.utf8))
        let sheet = MarginSheet(id: "beside", editionId: e, anchor: place, kind: .sheet, ordinal: 1, text: "سلام", createdAt: time, updatedAt: time)
        try await one.save(sheet)
        try await one.changeSheetItems(add: [text(sheet)], remove: [])
        let again = try library()
        let kept = try await again.sheets()
        XCTAssertEqual(kept.first { $0.id == "beside" }, sheet)
        let file = root.appendingPathComponent("epub.folio")
        try await again.backUp(to: file)

        let two = try library("two")
        _ = try await two.restore(from: file)
        let same = try await two.sheets()
        XCTAssertEqual(same.first { $0.id == "beside" }, sheet)

        // With the same book under another id, the place moves along.
        let three = try library("three")
        let mine = try await start(three).editionId
        _ = try await three.restore(from: file)
        let all = try await three.sheets()
        let moved = try XCTUnwrap(all.first { $0.id == "beside" })
        XCTAssertEqual(moved.editionId, mine)
        guard case .epub(let l) = moved.anchor else { return XCTFail("not an EPUB place") }
        XCTAssertEqual([l.editionId, l.href, "\(l.start)"], [mine, "text/one.xhtml", "12"])
    }

    func testADamagedPictureStopsTheRestoreAndALostOneDoesNot() async throws {
        let one = try library()
        let paper = try await start(one), asset = try await one.addPicture(photo(400, 200))
        try await one.changeSheetItems(add: [picture(paper, asset)], remove: [])
        try Data("something else".utf8).write(to: one.file(of: asset))
        let file = root.appendingPathComponent("bad.folio")
        try await one.backUp(to: file)
        let two = try library("two")
        do {
            _ = try await two.restore(from: file)
            XCTFail("restored")
        } catch { XCTAssertEqual(error as? BackupError, .damaged) }
        let none = try await two.books()
        XCTAssertEqual(none, [])

        try FileManager.default.removeItem(at: one.file(of: asset))
        let lost = root.appendingPathComponent("lost.folio")
        try await one.backUp(to: lost)
        _ = try await two.restore(from: lost)
        let items = try await two.sheetItems()
        XCTAssertEqual(items, [picture(paper, asset)])
    }
}
