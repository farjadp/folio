import CryptoKit
import FolioCore
@testable import FolioLibrary
import Network
import XCTest

/// What the web reader finds in the same books. Made by packages/core/fixtures/make-epub-text.mjs.
struct WebReading: Decodable {
    struct Entry: Decodable, Equatable { let label: String; let target: String; let depth: Int }
    struct Place: Decodable { let start: Int; let end: Int; let quote: String; let prefix: String; let suffix: String; let progression: Double }
    struct Chapter: Decodable { let href: String; let about: String?; let text: String?; let length: Int; let sha256: String; let places: [Place] }
    struct Book: Decodable { let name: String; let title: String; let author: String; let language: String; let direction: Direction?; let toc: [Entry]; let chapters: [Chapter] }
    let books: [Book]

    static let root: URL = {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return root
    }()
    static func load() throws -> WebReading { try JSONDecoder().decode(WebReading.self, from: Data(contentsOf: root.appendingPathComponent("packages/core/fixtures/epub-text-v1.json"))) }
    static func file(_ name: String) -> URL { root.appendingPathComponent("apple/UITests/\(name).epub") }
}

final class EpubTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// A small book. Any part can be replaced or added.
    private func make(_ changes: [String: String] = [:], raw: [String: Data] = [:], items: String = "", without: [String] = []) throws -> URL {
        var files: [String: Data] = [
            "mimetype": "application/epub+zip",
            "META-INF/container.xml": #"<container><rootfiles><rootfile full-path="O/b.opf"/></rootfiles></container>"#,
            "O/b.opf": #"<package xmlns:dc="d"><metadata><dc:title>Small</dc:title><dc:language>en</dc:language></metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/>\#(items)</manifest><spine><itemref idref="c"/></spine></package>"#,
            "O/c.xhtml": #"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Hello book.</p></body></html>"#,
        ].merging(changes) { $1 }.mapValues { Data($0.utf8) }.merging(raw) { $1 }
        for name in without { files[name] = nil }
        let url = root.appendingPathComponent(UUID().uuidString + ".epub"), zip = try ZipWriter(url: url)
        for (name, data) in files.sorted(by: { $0.key < $1.key }) { try zip.add(name, data) }
        try zip.finish()
        return url
    }
    private func assertRefused(_ expected: LibraryError, _ url: URL, limits: EpubBook.Limits = .init(), line: UInt = #line) {
        XCTAssertThrowsError(try EpubBook(url: url, limits: limits), line: line) { XCTAssertEqual($0 as? LibraryError, expected, line: line) }
    }

    // MARK: What the book says about itself

    func testBooksDescribeThemselvesAsOnTheWeb() throws {
        for web in try WebReading.load().books {
            let book = try EpubBook(url: WebReading.file(web.name))
            XCTAssertEqual(book.title, web.title)
            XCTAssertEqual(book.author, web.author)
            XCTAssertEqual(book.language, web.language)
            XCTAssertEqual(book.direction, web.direction)
            XCTAssertEqual(book.spine.map(\.href), web.chapters.map(\.href))
            XCTAssertEqual(book.contents.map { .init(label: $0.label, target: $0.href + ($0.fragment.map { "#" + $0 } ?? ""), depth: $0.depth) }, web.toc, web.name)
        }
    }

    func testImportKeepsTheOriginalAndItsFacts() async throws {
        let library = try Library(root: root.appendingPathComponent("library"))
        // The name says nothing about the kind.
        let source = root.appendingPathComponent("persian.pdf"), bytes = try Data(contentsOf: WebReading.file("persian"))
        try bytes.write(to: source)
        guard case .added(let book) = try await library.importFile(at: source) else { return XCTFail("not added") }
        XCTAssertEqual(book.edition.format, .epub)
        XCTAssertEqual(book.direction, .rtl)
        XCTAssertEqual(book.title, try WebReading.load().books.first { $0.name == "persian" }?.title)
        XCTAssertEqual(book.edition.sha256, SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(library.file(of: book.edition).pathExtension, "epub")
        XCTAssertEqual(try Data(contentsOf: library.file(of: book.edition)), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        guard case .duplicate = try await library.importFile(at: WebReading.file("persian")) else { return XCTFail("added twice") }

        guard case .added(let old) = try await library.importFile(at: WebReading.file("old")) else { return XCTFail("not added") }
        XCTAssertTrue(try XCTUnwrap(old.cover).hasPrefix("data:image/jpeg;base64,"), "EPUB 2 names its cover in a meta element")
    }

    func testPlacesInTheWholeBook() throws {
        let book = try EpubBook(url: WebReading.file("english"))
        let last = book.spine.count - 1
        XCTAssertEqual(book.progress(chapter: 0, opening: 0, count: 5), 0)
        XCTAssertEqual(book.progress(chapter: last, opening: 4, count: 5), 1)
        for chapter in 0 ... last {
            let back = book.place(at: book.progress(chapter: chapter, opening: 1, count: 4))
            XCTAssertEqual(back.chapter, chapter)
            XCTAssertEqual(back.fraction, 0.25, accuracy: 1e-9)
        }
        XCTAssertEqual(book.place(at: 1).chapter, last)
        // The contents name the text from their entry on, and the chapters after it that have no entry.
        let nav = #"<nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol><li><a href="a.xhtml">A</a></li><li><a href="a.xhtml#x">B</a></li></ol></nav>"#
        let items = #"<item id="n" href="n.xhtml" properties="nav" media-type="application/xhtml+xml"/><item id="z" href="z.xhtml" media-type="application/xhtml+xml"/><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/><item id="b" href="b.xhtml" media-type="application/xhtml+xml"/>"#
        let page = "<html><body><p>text</p></body></html>"
        let small = try EpubBook(url: make(["O/b.opf": "<package><metadata/><manifest>\(items)</manifest><spine><itemref idref=\"z\"/><itemref idref=\"a\"/><itemref idref=\"b\"/></spine></package>",
                                            "O/n.xhtml": "<html><body>\(nav)</body></html>", "O/z.xhtml": page, "O/a.xhtml": page, "O/b.xhtml": page]))
        XCTAssertEqual(small.fragments(in: 1), ["x"])
        XCTAssertTrue(small.labels(in: 0, anchors: [:]).isEmpty)
        XCTAssertEqual(small.labels(in: 1, anchors: ["x": 40]).map(\.label), ["A", "B"])
        XCTAssertEqual(small.labels(in: 1, anchors: ["x": 40]).map(\.at), [0, 40])
        XCTAssertEqual(small.labels(in: 2, anchors: [:]).map(\.label), ["B"])
    }

    func testDirectionIsGuessedOnlyWhenTheBookIsSilent() throws {
        let persian = #"<html><body class="ltr-names-do-not-count"><p>این کتاب فارسی است و زبانش را نگفته.</p></body></html>"#
        let silent = #"<package><metadata/><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c"/></spine></package>"#
        XCTAssertEqual(try readEpub(at: make(["O/b.opf": silent, "O/c.xhtml": persian])).direction, .rtl)
        XCTAssertEqual(try readEpub(at: make(["O/c.xhtml": persian])).direction, .ltr, "the language decides")
    }

    // MARK: Refused files

    func testLockedBooksAreNamedAsSuch() throws {
        assertRefused(.drm, WebReading.file("drm"))
        for name in ["META-INF/license.lcpl", "META-INF/rights.xml", "META-INF/sinf.xml"] { assertRefused(.drm, try make([name: "<x/>"])) }
        // A password on the archive itself.
        var bytes = try Data(contentsOf: make())
        let central = try XCTUnwrap(bytes.range(of: Data([0x50, 0x4B, 1, 2]))).lowerBound
        bytes[central + 8] |= 1
        let url = root.appendingPathComponent("locked.epub")
        try bytes.write(to: url)
        assertRefused(.drm, url)
    }

    func testBrokenAndForeignFiles() throws {
        assertRefused(.corrupt, WebReading.file("broken"))
        assertRefused(.unsupported, try make(without: ["mimetype", "META-INF/container.xml"]))
        assertRefused(.corrupt, try make(without: ["META-INF/container.xml"]))
        assertRefused(.corrupt, try make(without: ["O/b.opf"]))
        assertRefused(.corrupt, try make(["O/b.opf": "<package><unclosed></package>"]))
        assertRefused(.corrupt, try make(without: ["O/c.xhtml"]))
        XCTAssertNoThrow(try EpubBook(url: make(["O/toc.ncx": "<broken"], items: #"<item id="n" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#)), "a broken table of contents does not block reading")
    }

    func testTooMuchIsRefusedBeforeItIsUnpacked() throws {
        let url = try make(["O/c.xhtml": "<html><body>" + String(repeating: "word ", count: 200) + "</body></html>"])
        for change: (inout EpubBook.Limits) -> Void in [{ $0.entries = 3 }, { $0.entry = 50 }, { $0.total = 300 }, { $0.text = 600 }] {
            var limits = EpubBook.Limits()
            change(&limits)
            assertRefused(.tooLarge, url, limits: limits)
        }
        // A tiny entry that announces 200 MB, and one that announces less than it holds.
        for (size, name) in [(UInt32(200 << 20), "bomb"), (3, "liar")] {
            var bytes = try Data(contentsOf: url)
            let entry = try XCTUnwrap(bytes.range(of: Data("O/c.xhtml".utf8), options: .backwards)).lowerBound - 46
            withUnsafeBytes(of: size.littleEndian) { bytes.replaceSubrange(entry + 24 ..< entry + 28, with: $0) }
            let bad = root.appendingPathComponent(name)
            try bytes.write(to: bad)
            if let book = try? EpubBook(url: bad) { XCTAssertNil(book.text("O/c.xhtml"), name) }
        }
    }

    func testDescriptionsCannotExhaustMemoryOrReadFiles() throws {
        let laughs = "<!DOCTYPE p [" + (1 ..< 30).map { #"<!ENTITY a\#($0) "\#(String(repeating: "&a\($0 - 1);", count: 10))">"# }.joined() + #"<!ENTITY a0 "ha"><!ENTITY f SYSTEM "file:///etc/passwd">]>"#
        let opf = #"<package><metadata><title>T&a29;&f;</title></metadata><manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c"/></spine></package>"#
        if let book = try? EpubBook(url: make(["O/b.opf": laughs + opf])) { XCTAssertLessThan(book.title.count, 40) }
        assertRefused(.corrupt, try make(["O/b.opf": String(repeating: "<a>", count: 100_000) + String(repeating: "</a>", count: 100_000)]))
    }

    // MARK: Files of the book

    func testPathsStayInsideTheArchive() throws {
        XCTAssertEqual(EpubBook.resolve("../img/a%20b.png#x", from: "O/text/c.xhtml"), "O/img/a b.png")
        XCTAssertEqual(EpubBook.resolve("../../../../../etc/passwd", from: "O/text/c.xhtml"), "etc/passwd")
        XCTAssertEqual(EpubBook.resolve("/etc/passwd", from: "O/text/c.xhtml"), "etc/passwd")
        XCTAssertEqual(EpubBook.resolve("%2e%2e/%2e%2e/%2e%2e/x", from: "O/c.xhtml"), "x")
        let book = try EpubBook(url: make(["../../evil.txt": "x"]))
        for name in ["/etc/passwd", "etc/passwd", "../../../../../../etc/passwd", "file:///etc/passwd"] {
            XCTAssertNil(book.resource(name))
            XCTAssertNil(book.text(name))
        }
        XCTAssertNil(book.resource("../../evil.txt"), "it is only a name, and it is no picture")
    }

    func testOnlyPicturesAndFontsAreGivenOut() throws {
        let rich = try EpubBook(url: WebReading.file("rich")), names = try ZipReader(url: WebReading.file("rich")).names
        let kinds = Set(names.compactMap { rich.resource($0)?.type })
        XCTAssertTrue(kinds.contains("image/png"))
        XCTAssertTrue(kinds.isSubset(of: ["image/png", "image/jpeg", "image/svg+xml", "font/ttf"]))
        XCTAssertNil(rich.resource("OEBPS/text/c0.xhtml"))

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13])
        png.append(Data("IHDR".utf8) + Data([0, 1, 0, 0, 0, 1, 0, 0, 8, 6, 0, 0, 0]))
        withUnsafeBytes(of: crc32(png[12...]).bigEndian) { png.append(contentsOf: $0) }
        let encryption = #"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/><CipherData><CipherReference URI="O/f.ttf"/></CipherData></EncryptedData></encryption>"#
        let book = try EpubBook(url: make(["META-INF/encryption.xml": encryption, "O/js.png": "alert(1)"], raw: ["O/huge.png": png, "O/f.ttf": Data([0, 1, 0, 0, 9]), "O/g.ttf": Data([0, 1, 0, 0, 9])]))
        XCTAssertNil(book.resource("O/huge.png"), "65536 by 65536 points in a few bytes")
        XCTAssertNil(book.resource("O/js.png"), "the bytes decide, not the name")
        XCTAssertNil(book.resource("O/f.ttf"), "a scrambled font is not a font")
        XCTAssertEqual(book.resource("O/g.ttf")?.type, "font/ttf")
    }

    // MARK: The page

    @MainActor func testTextAndPlacesAreThoseOfTheWeb() async throws {
        for web in try WebReading.load().books {
            let page = EpubPage(book: try EpubBook(url: WebReading.file(web.name)), isRTL: false)
            for (i, chapter) in web.chapters.enumerated() {
                let text = try await page.text(of: i), about = "\(web.name) \(chapter.about ?? chapter.href)"
                if let expected = chapter.text { XCTAssertEqual(text, expected, about) }
                XCTAssertEqual(text.utf16.count, chapter.length, about)
                XCTAssertEqual(SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined(), chapter.sha256, about)
                for p in chapter.places {
                    // Made on the web, found here.
                    let there = EpubLocator(editionId: "e", href: chapter.href, start: p.start, end: p.end, quote: p.quote, prefix: p.prefix, suffix: p.suffix, progression: p.progression)
                    let found = there.resolved(in: text)
                    XCTAssertEqual([found.start, found.end], [p.start, p.end], about)
                    XCTAssertEqual(found.status, .exact, about)
                    // Made here, the same record, so the web finds it too.
                    XCTAssertEqual(EpubLocator(editionId: "e", href: chapter.href, text: text, range: p.start ..< p.end), there, about)
                }
            }
        }
    }

    /// The bars come and go and the device turns: the paper gets another size, and the pages are cut at once.
    @MainActor func testPlacesSurviveANewSize() async throws {
        let page = EpubPage(book: try EpubBook(url: WebReading.file("english")), isRTL: false), look = EpubLook()
        let tall = CGSize(width: 390, height: 760), low = CGSize(width: 390, height: 480)
        func cut(_ size: CGSize) async throws -> (Int, EpubPage.Place) {
            page.view.frame.size = size
            try await page.restyle(look)
            let to = try await page.opening(at: 2000)
            return (page.openings, try await page.show(opening: to))
        }
        page.view.frame.size = low
        try await page.load(0, look: look, title: "")
        let count = page.openings, first = try await page.show(opening: page.opening(at: 2000))
        for _ in 0 ..< 5 {
            let long = try await cut(tall)
            XCTAssertLessThan(long.0, count)
            let back = try await cut(low)
            XCTAssertEqual(back.0, count)
            XCTAssertEqual(back.1, first)
        }
    }

    @MainActor func testPlacesSurviveNewSettings() async throws {
        for name in ["english", "persian", "rich"] {
            let book = try EpubBook(url: WebReading.file(name)), rtl = book.readingDirection == .rtl
            let page = EpubPage(book: book, isRTL: rtl)
            var look = EpubLook()
            try await page.load(1, look: look, title: "")
            let length = try await page.text(of: 1).utf16.count, range = length / 2 ..< length / 2 + 30
            let first = page.openings
            try await page.select(range)
            let selected = await page.selection(), chosen = try XCTUnwrap(selected)
            for (size, two, margin) in [(30.0, false, 40.0), (14, true, 60), (20, false, 48)] {
                (look.size, look.twoUp, look.margin) = (size, two, margin)
                try await page.restyle(look)
                let place = try await page.show(opening: page.opening(at: chosen.lowerBound))
                XCTAssertLessThanOrEqual(place.start, chosen.lowerBound)
                if place.opening + 1 < place.count {
                    let next = try await page.show(opening: place.opening + 1)
                    XCTAssertGreaterThan(next.start, chosen.lowerBound)
                }
                let again = await page.selection()
                XCTAssertEqual(again, chosen)
            }
            XCTAssertEqual(page.openings, first, "the same settings give the same pages")
        }
    }

    /// A sheet shows as a small mark at the outer edge of its page, beside its line, and a finger finds it there.
    @MainActor func testTheMarkOfASheetLiesBesideItsLine() async throws {
        for name in ["english", "persian"] {
            let book = try EpubBook(url: WebReading.file(name)), rtl = book.readingDirection == .rtl
            let page = EpubPage(book: book, isRTL: rtl)
            for two in [false, true] {
                page.view.frame.size = CGSize(width: two ? 1100 : 600, height: 800)
                var look = EpubLook()
                look.twoUp = two
                try await page.load(1, look: look, title: "")
                let place = try await page.show(opening: 1)
                try await page.setMarks([.init(id: "s", range: place.start ..< place.start + 1, kind: .sheet, color: "#8c7540")])
                var found: [CGPoint] = []
                for x in stride(from: 6.0, to: page.view.bounds.width, by: 12) {
                    for y in stride(from: 40.0, to: 400, by: 24) where await page.hit(CGPoint(x: x, y: y)) == .mark("s") { found.append(CGPoint(x: x, y: y)) }
                }
                XCTAssertFalse(found.isEmpty, "\(name) \(two)")
                // One page: the edge a hand turns. Two pages: the first page's outer edge.
                let atRight = two == rtl
                XCTAssertTrue(found.allSatisfy { atRight ? $0.x > page.view.bounds.width - 60 : $0.x < 60 }, "\(name) \(two) \(found)")
                XCTAssertTrue(found.allSatisfy { $0.y < 120 }, "beside the first line: \(name) \(two) \(found)")
                _ = try await page.show(opening: 0)
                let other = await page.hit(found[found.count / 2])
                XCTAssertNotEqual(other, .mark("s"), "not on another page")
            }
        }
    }

    @MainActor func testAHostileBookReachesNothing() async throws {
        let caller = Caller()
        try await caller.start()
        // The listener works.
        _ = try? await URLSession(configuration: .ephemeral).data(from: URL(string: "http://127.0.0.1:9797/")!)
        let own = caller.count
        XCTAssertGreaterThan(own, 0)

        let page = EpubPage(book: try EpubBook(url: WebReading.file("hostile")), isRTL: false)
        try await page.load(0, look: EpubLook(), title: "Hostile")
        // Taps on its links do nothing either.
        let found = try await page.view.callAsyncJavaScript("""
        const doc = document.querySelector('.book-doc');
        for (const a of doc.querySelectorAll('a, p')) a.click();
        const all = [...doc.querySelectorAll('*')];
        return { keep: doc.textContent.includes('Text that must stay.') && doc.textContent.includes('Last words.'), shown: doc.getBoundingClientRect().height > 0,
          tags: all.filter(e => /^(script|iframe|object|embed|video|audio|form|input|link|meta|base|style|template)$/i.test(e.localName)).length,
          handlers: all.filter(e => [...e.attributes].some(a => /^on|^href$|^src$/.test(a.name) && !/^(folio-book|data:image\\/svg)/.test(a.value))).length,
          remote: document.documentElement.outerHTML.replaceAll(/data-external="[^"]*"/g, '').includes('http://127.0.0.1'),
          fixed: all.filter(e => getComputedStyle(e).position === 'fixed').length, title: document.title }
        """, arguments: [:], in: nil, contentWorld: .world(name: "folio")) as? [String: Any]
        let r = try XCTUnwrap(found)
        XCTAssertEqual(r["keep"] as? Bool, true)
        XCTAssertEqual(r["shown"] as? Bool, true, "its style sheet cannot hide the page")
        XCTAssertEqual(r["tags"] as? Int, 0)
        XCTAssertEqual(r["handlers"] as? Int, 0)
        XCTAssertEqual(r["remote"] as? Bool, false)
        XCTAssertEqual(r["fixed"] as? Int, 0)
        XCTAssertEqual(r["title"] as? String, "")

        // Even markup that slipped through the list could not run or call out: the page itself forbids both.
        _ = try await page.view.callAsyncJavaScript("""
        const d = document.createElement('div');
        d.innerHTML = `<img src="http://127.0.0.1:9797/a" onerror="document.title='pwned'"><iframe src="http://127.0.0.1:9797/b"></iframe><link rel="stylesheet" href="http://127.0.0.1:9797/c"><form id="f" action="http://127.0.0.1:9797/d"></form>`;
        document.body.append(d);
        const s = document.createElement('script'); s.textContent = "document.title='pwned'"; document.body.append(s);
        d.querySelector('form').submit();
        location.href = 'http://127.0.0.1:9797/e';
        await fetch('http://127.0.0.1:9797/f').catch(() => 0);
        """, arguments: [:], in: nil, contentWorld: .world(name: "folio"))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(caller.count, own, "the book reached the network")
        let title = try await page.view.callAsyncJavaScript("return document.title", arguments: [:], in: nil, contentWorld: .world(name: "folio")) as? String
        XCTAssertEqual(title, "")
        XCTAssertEqual(page.view.url?.absoluteString, "folio-book://page/shell.html")
    }

    // MARK: Backup

    func testHalfAnEmojiDoesNotSpoilABackup() throws {
        func mended(_ s: String) throws -> [String] { try JSONDecoder().decode([String].self, from: mendHalfLetters(Data(s.utf8))) }
        XCTAssertThrowsError(try JSONDecoder().decode([String].self, from: Data(#"["a\ud83d"]"#.utf8)))
        XCTAssertEqual(try mended(#"["a\ud83d", "\uDCD6b", "\ud83d\udcd6", "\\ud83d", "\u06a9"]"#), ["a\u{FFFD}", "\u{FFFD}b", "📖", #"\ud83d"#, "ک"])
        // Foundation writes whole letters only, so places made here never have the problem.
        let text = String(repeating: "📖", count: 60), place = EpubLocator(editionId: "e", href: "c", text: text, range: 41 ..< 51)
        XCTAssertEqual(place.quote, String(repeating: "📖", count: 6))
        XCTAssertFalse((place.prefix + place.quote + place.suffix).contains("\u{FFFD}"))
        XCTAssertEqual(place.resolved(in: text).start, place.start)
    }

    func testAnEpubAndItsNotesTravelInABackup() async throws {
        let library = try Library(root: root.appendingPathComponent("a"))
        guard case .added(let book) = try await library.importFile(at: WebReading.file("english")) else { return XCTFail("not added") }
        let place = Locator.epub(EpubLocator(editionId: book.edition.id, href: "OEBPS/text/c1.xhtml", text: "one two three", range: 4 ..< 7))
        try await library.savePosition(ReadingPosition(editionId: book.edition.id, locator: place, progress: 0.3, label: "One", updatedAt: "2026-12-28T10:00:00.000Z"))
        let file = root.appendingPathComponent("x.folio")
        try await library.backUp(to: file)
        let other = try Library(root: root.appendingPathComponent("b"))
        let restored = try await other.restore(from: file)
        XCTAssertEqual(restored.books, 1)
        XCTAssertNoThrow(try EpubBook(url: other.file(of: book.edition)))
        let positions = try await other.positions()
        XCTAssertEqual(positions[book.edition.id]?.locator, place)
    }
}

/// Counts everyone who knocks on the address the hostile book uses.
private final class Caller: @unchecked Sendable {
    private let listener = try! NWListener(using: .tcp, on: 9797)
    private let lock = NSLock()
    private var calls = 0
    var count: Int { lock.withLock { calls } }
    func start() async throws {
        listener.newConnectionHandler = { [weak self] c in
            self?.lock.withLock { self?.calls += 1 }
            c.cancel()
        }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: .global())
        }
    }
    deinit { listener.cancel() }
}
