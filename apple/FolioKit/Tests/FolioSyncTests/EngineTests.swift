import FolioCore
@testable import FolioLibrary
@testable import FolioSync
import XCTest

/// The cases of packages/sync/src/engine.test.ts, with the iPad's real library in SQLite on one side at least.
final class EngineTests: XCTestCase {
    private let keys = LibraryKeys(keyId: String(repeating: "a", count: 16), raw: randomBytes(32))
    private var server = MemoryServer()
    private var clock = start.addingTimeInterval(6000)
    private let margin = "margin~e-b1~0"

    override class func tearDown() { removeTemporaryFolders() }

    private final class Unit {
        let library: any TestLibrary
        let store: CrashingStore
        let sync: () async throws -> Report
        init(_ library: any TestLibrary, _ store: CrashingStore, _ sync: @escaping () async throws -> Report) { (self.library, self.store, self.sync) = (library, store, sync) }
        func texts() async throws -> [String] { try await library.all(.annotation).map { $0["personalText"]!.string! }.sorted() }
        func ids(_ type: SyncType) async throws -> [String] { try await library.all(type).map { $0["id"]!.string! } }
        func words(_ type: SyncType) async throws -> [String] { try await library.all(type).map { $0["text"]?.string ?? "" }.sorted() }
    }
    private func unit(_ name: String, _ library: (any TestLibrary)? = nil) async throws -> Unit {
        let library = try library ?? Library(root: temporaryFolder()), store = CrashingStore(library)
        var batch = SyncBatch()
        batch.state = SyncState(server: "s", library: server.library, device: name)
        _ = try await library.commit(batch)
        return Unit(library, store) { [unowned self] in
            let now = clock
            return try await SyncEngine(store: store, remote: server, now: { now }).sync(server.info, keys)
        }
    }
    private func settle(_ units: Unit..., file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0 ..< 3 { for u in units { _ = try await u.sync() } }
        let first = try await units[0].library.picture()
        for u in units {
            let (picture, dirty) = (try await u.library.picture(), try await u.library.dirty())
            XCTAssertEqual(picture, first, file: file, line: line)
            XCTAssertEqual(dirty, [], file: file, line: line)
        }
    }
    /// Two devices that both have book b1 with one note.
    private func pair() async throws -> (Unit, Unit) {
        let ipad = try await unit("ipad"), web = try await unit("web", MemoryLibrary(Self.shown))
        try await ipad.library.put(.book, makeBook("b1"))
        try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "first"))
        try await settle(ipad, web)
        return (ipad, web)
    }
    private static let shown = SyncType.allCases.filter { $0.root == .book }
    private func fails(_ u: Unit, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await u.sync()
            XCTFail("should have failed \(message)", file: file, line: line)
        } catch {}
    }

    func testCarriesALibraryToANewDeviceInAnyOrder() async throws {
        let (ipad, web) = try await pair()
        try await ipad.library.put(.book, makeBook("b1", title: "New title"))
        try await settle(ipad, web)
        server.pageSize = 1
        let phone = try await unit("phone")
        let report = try await phone.sync()
        XCTAssertEqual(report, Report(pulled: 2))
        let (a, b) = (try await phone.library.picture(), try await ipad.library.picture())
        XCTAssertEqual(a, b)
    }

    func testJoinsOfflineWorkOfBoth() async throws {
        let (ipad, web) = try await pair()
        try await ipad.library.put(.annotation, makeNote("n2", "e-b1", "from the iPad"))
        try await web.library.put(.annotation, makeNote("n3", "e-b1", "from the web"))
        for i in 0 ..< 3 {
            try await ipad.library.put(.ink, makeStroke("i\(i)", "e-b1", order: i))
            try await web.library.put(.ink, makeStroke("w\(i)", "e-b1", order: i))
        }
        for page in 1 ... 40 { try await ipad.library.put(.position, makePosition("e-b1", page, at: Double(page))) }
        try await web.library.put(.position, makePosition("e-b1", 7, at: 90))
        try await settle(ipad, web)
        let (texts, ink, label) = (try await ipad.texts(), try await ipad.ids(.ink).count, try await ipad.library.get(.position, "e-b1")?["label"]?.string)
        XCTAssertEqual(texts, ["first", "from the iPad", "from the web"])
        XCTAssertEqual(ink, 6)
        XCTAssertEqual(label, "7")
    }

    func testKeepsBothVersionsOfANote() async throws {
        let (ipad, web) = try await pair()
        try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "iPad version", at: 5))
        try await web.library.put(.annotation, makeNote("n1", "e-b1", "web version", at: 9))
        try await settle(ipad, web)
        let copy = try await ipad.library.get(.annotation, "n1~ipad~2")
        XCTAssertEqual(copy?["conflictOf"]?.string, "n1")
        var texts = try await ipad.texts()
        XCTAssertEqual(texts, ["iPad version", "web version"])
        try await ipad.library.remove(.annotation, "n1~ipad~2")
        try await settle(ipad, web)
        texts = try await web.texts()
        XCTAssertEqual(texts, ["web version"])
    }

    func testJoinsFieldsOfABookAndKeepsFieldsOfANewerFolio() async throws {
        let (ipad, web) = try await pair()
        let extra = makeBook("b1", at: 5).with("shelf", .string("top")).with("favorite", .bool(true))
        try await web.library.put(.book, extra)
        try await web.library.put(.annotation, makeNote("n1", "e-b1", "first", at: 1).with("mood", .array([.number(1.5)])))
        try await settle(ipad, web)
        // The reader changes other things on the iPad, whose code knows neither field.
        let ipadLibrary = ipad.library as! Library
        var book = try await ipadLibrary.books()[0], note = try await ipadLibrary.annotations()[0]
        (book.title, note.personalText) = ("Renamed", "edited")
        _ = try await ipadLibrary.update(book)
        try await ipadLibrary.save(note)
        try await settle(ipad, web)
        let (b, n) = (try await web.library.get(.book, "b1"), try await web.library.get(.annotation, "n1"))
        XCTAssertEqual(b?["title"]?.string, "Renamed")
        XCTAssertEqual(b?["shelf"]?.string, "top")
        XCTAssertEqual(n?["personalText"]?.string, "edited")
        XCTAssertEqual(n?["mood"]?.canonical, "[1.5]")
    }

    func testOneBookOfTheSameFileWithTheNotesOfBoth() async throws {
        for ipadFirst in [true, false] {
            server = MemoryServer()
            let ipad = try await unit("ipad"), web = try await unit("web", MemoryLibrary(Self.shown))
            for (u, id) in [(ipad, "b1"), (web, "b2")] {
                try await u.library.put(.book, makeBook(id))
                try await u.library.put(.annotation, makeNote("n-\(id)", "e-\(id)", "note of \(id)"))
                try await u.library.put(.sheet, makeSheet("margin~e-\(id)~0", "e-\(id)", "margin of \(id)"))
                try await u.library.put(.sheetInk, makeSheetStroke("k-\(id)", "e-\(id)", "margin~e-\(id)~0"))
                try await u.library.put(.position, makePosition("e-\(id)", id == "b1" ? 3 : 8, at: id == "b1" ? 1 : 2))
            }
            let real = ipad.library as! Library
            try await real.save(ReadingSession(id: "t1", editionId: "e-b1", startAt: minute(0), activeSeconds: 60))
            if ipadFirst { try await settle(ipad, web) } else { try await settle(web, ipad) }
            let (books, notes, strokes, words) = (try await ipad.ids(.book), try await ipad.texts(), try await ipad.ids(.sheetInk), try await ipad.words(.sheet))
            XCTAssertEqual(books, [ipadFirst ? "b1" : "b2"])
            XCTAssertEqual(notes, ["note of b1", "note of b2"])
            XCTAssertEqual(strokes, ["k-b1", "k-b2"])
            // In one margin, or in a margin and a sheet beside it when the other margin arrives after the book.
            for id in ["b1", "b2"] { XCTAssertTrue(words.joined().contains("margin of \(id)")) }
            // Reading time never leaves the iPad, but it stays with the book.
            let sessions = try await real.sessions()
            XCTAssertEqual(sessions.map(\.editionId), [ipadFirst ? "e-b1" : "e-b2"])
        }
    }

    func testDeletes() async throws {
        let (ipad, web) = try await pair()
        try await ipad.library.remove(.annotation, "n1")
        try await settle(ipad, web)
        var texts = try await web.texts()
        XCTAssertEqual(texts, [])
        // Against an edit, the words win.
        try await ipad.library.put(.annotation, makeNote("n2", "e-b1", "second"))
        try await settle(ipad, web)
        try await ipad.library.remove(.annotation, "n2")
        try await web.library.put(.annotation, makeNote("n2", "e-b1", "still thinking", at: 9))
        try await settle(ipad, web)
        texts = try await ipad.texts()
        XCTAssertEqual(texts, ["still thinking"])
        // A whole book, deleted on the web.
        try await web.library.remove(.book, "b1")
        try await settle(web, ipad)
        let left = try await ipad.library.keys()
        XCTAssertEqual(left, [])
    }

    func testABookReturnsForWhatTheDeletingDeviceHadNotSeen() async throws {
        for ipadDeletes in [true, false] {
            for deleterFirst in [true, false] {
                server = MemoryServer()
                let (ipad, web) = try await pair()
                try await ipad.library.put(.sheet, makeSheet(margin, "e-b1", "sheet"))
                try await ipad.library.put(.sheetInk, makeSheetStroke("k1", "e-b1", margin))
                try await settle(ipad, web)
                let (deleter, writer) = ipadDeletes ? (ipad, web) : (web, ipad)
                try await deleter.library.remove(.book, "b1")
                try await writer.library.put(.annotation, makeNote("n9", "e-b1", "unseen", at: 9))
                _ = try await (deleterFirst ? deleter : writer).sync()
                try await settle(ipad, web)
                let found = try await ipad.library.keys()
                XCTAssertEqual(found, ["annotation/n1", "annotation/n9", "book/b1", "sheet/\(margin)", "sheetInk/k1"])
            }
        }
    }

    func testForgetsDetailsAfterThirtyDaysAndKeepsTheFileUntilThen() async throws {
        let folder = temporaryFolder(), files = folder.appendingPathComponent("files")
        var ipad = try await unit("ipad", Library(root: folder, now: { start }))
        let web = try await unit("web", MemoryLibrary(Self.shown))
        try await ipad.library.put(.book, makeBook("b1"))
        let file = files.appendingPathComponent(String(repeating: "ab", count: 32) + ".pdf")
        try Data("original".utf8).write(to: file)
        try await settle(ipad, web)
        try await web.library.remove(.book, "b1")
        try await settle(web, ipad)
        let data = try await ipad.library.entry("book/b1")?.data
        XCTAssertNotNil(data)
        _ = try Library(root: folder, now: { start.addingTimeInterval(20 * day) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        clock += 31 * day
        try await settle(web, ipad)
        let later = try await ipad.library.entry("book/b1")?.data
        XCTAssertNil(later)
        ipad = web
        _ = try Library(root: folder, now: { start.addingTimeInterval(32 * day) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testALostAnswerAndAFurtherEdit() async throws {
        let (ipad, web) = try await pair()
        try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "second", at: 5))
        server.after = { if $0 == "push" { throw RemoteError(.offline) } }
        await fails(ipad)
        server.after = nil
        _ = try await web.sync()
        try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "third", at: 6))
        try await settle(ipad, web)
        let texts = try await web.texts()
        XCTAssertEqual(texts, ["third"])
    }

    func testNeverWritesOverWhatTheReaderDoesMeanwhile() async throws {
        let (ipad, web) = try await pair()
        try await web.library.put(.annotation, makeNote("n1", "e-b1", "web version", at: 9))
        _ = try await web.sync()
        var once = true
        ipad.store.beforeCommit = { batch in
            guard once, !batch.rows.isEmpty else { return }
            once = false
            try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "typed at that moment", at: 9))
        }
        try await settle(ipad, web)
        XCTAssertFalse(once)
        var texts = try await web.texts()
        XCTAssertEqual(texts, ["typed at that moment", "web version"])
        // The web deletes the book, and at the moment it is to go here, the reader writes a new note in it.
        try await web.library.remove(.book, "b1")
        _ = try await web.sync()
        once = true
        ipad.store.beforeCommit = { batch in
            guard once, batch.rows.contains(where: { $0.type == .book && $0.data == nil }) else { return }
            once = false
            try await ipad.library.put(.annotation, makeNote("n5", "e-b1", "a last word", at: 10))
        }
        try await settle(ipad, web)
        XCTAssertFalse(once)
        texts = try await web.texts()
        XCTAssertTrue(texts.contains("a last word"))
    }

    func testRowsThatThisAppCannotShowWaitAndTravelOn() async throws {
        let ipad = try await unit("ipad"), other = try await unit("other", MemoryLibrary())
        // Strokes with a tool of the future, in a book and in a notebook.
        try await other.library.put(.book, makeBook("b1"))
        try await other.library.put(.ink, makeStroke("s1", "e-b1").with("tool", .string("brush")))
        try await other.library.put(.ink, makeStroke("s2", "e-b1"))
        try await other.library.put(.notebook, makeNotebook("nb"))
        try await other.library.put(.notebookPage, makePage("p1", "nb", "words", at: minute(0)))
        try await other.library.put(.notebookInk, makeSheetStroke("s3", "nb", "p1").with("tool", .string("brush")))
        for _ in 0 ..< 2 { for u in [other, ipad] { _ = try await u.sync() } }
        var found = try await ipad.library.keys()
        XCTAssertEqual(found, ["book/b1", "ink/s2", "notebook/nb", "notebookPage/p1"])
        let waits = try await ipad.library.entry("notebookInk/s3")?.data?.json["tool"]?.string
        XCTAssertEqual(waits, "brush")
        // Another server: what waited here goes there too.
        server = MemoryServer()
        var batch = SyncBatch()
        batch.startOver = true
        let snapshot = try await ipad.library.load(only: nil)
        batch.entries = waitingRows(snapshot, snapshot.state!, ipad.library, keys, "ipad again")
        batch.state = SyncState(server: "t", library: "", device: "ipad again")
        _ = try await ipad.library.commit(batch)
        _ = try await ipad.sync()
        let third = try await unit("third", MemoryLibrary())
        _ = try await third.sync()
        found = try await third.library.keys()
        XCTAssertEqual(found, ["book/b1", "ink/s1", "ink/s2", "notebook/nb", "notebookInk/s3", "notebookPage/p1"])
    }

    func testRecordsOfANewerFolioAreNeverOverwritten() async throws {
        let (ipad, web) = try await pair()
        for (type, id, body) in [("annotation", "n1", #"{"v":2,"type":"annotation","id":"n1"}"#), ("card", "c1", #"{"v":1,"type":"card","id":"c1"}"#)] {
            let name = keys.name(ofRecord: type, id)
            server.version += 1
            server.records[name] = (server.version, try keys.seal(body, as: name))
        }
        server.version += 1
        server.records[String(repeating: "f", count: 64)] = (server.version, "1.x.y")
        let name = keys.name(ofRecord: "annotation", "n1"), body = server.records[name]!.body
        try await ipad.library.put(.annotation, makeNote("n1", "e-b1", "edited in the old app", at: 9))
        var report = try await ipad.sync()
        XCTAssertEqual([report.unread, report.pending], [3, 1])
        XCTAssertEqual(server.records[name]?.body, body)
        // The update: this reader differs from the one that gave up.
        server.records[name] = nil
        var batch = SyncBatch()
        batch.state = try await ipad.library.syncState()
        batch.state!.reader = "older app"
        _ = try await ipad.library.commit(batch)
        report = try await ipad.sync()
        XCTAssertEqual([report.unread, report.pending], [2, 0])
        _ = try await web.sync()
        let texts = try await web.texts()
        XCTAssertEqual(texts, ["edited in the old app"])
    }

    /// An app from before version 2 set such a record aside, and moved past it.
    func testAnUpdatedAppReadsWhatWasSealedInANewerWay() async throws {
        let (ipad, web) = try await pair(), long = String(repeating: "a long thought ", count: 20)
        try await web.library.put(.annotation, makeNote("n1", "e-b1", long, at: 5))
        _ = try await web.sync()
        let name = keys.name(ofRecord: "annotation", "n1"), r = server.records[name]!
        XCTAssertTrue(r.body.hasPrefix("2."))
        var batch = SyncBatch(), state = try await ipad.library.syncState()!
        XCTAssertTrue(state.reader.hasPrefix("1.2:"))
        (state.unread, state.cursor, state.reader) = ([name: r.version], r.version, "1:" + state.reader.dropFirst(4))
        batch.state = state
        _ = try await ipad.library.commit(batch)
        try await ipad.library.put(.annotation, makeNote("n2", "e-b1", "written meanwhile", at: 6))
        let report = try await ipad.sync()
        XCTAssertEqual([report.unread, report.pending], [0, 0])
        _ = try await web.sync()
        let texts = try await web.texts(), mine = try await ipad.texts()
        XCTAssertEqual(texts.sorted(), [long, "written meanwhile"])
        XCTAssertEqual(mine.sorted(), texts.sorted())
    }

    func testAServerFromAnOldBackup() async throws {
        let (ipad, web) = try await pair()
        let old = (server.records, server.version)
        try await ipad.library.put(.annotation, makeNote("n2", "e-b1", "written after the backup"))
        try await settle(ipad, web)
        (server.records, server.version) = old
        try await settle(ipad, web)
        let texts = try await web.texts()
        XCTAssertEqual(texts, ["first", "written after the backup"])
    }

    /// Three devices: the iPad's library, one with everything, and one more iPad. Requests fail and the app stops around any commit.
    func testRandomWorkLosesNoWordAndNoStroke() async throws {
        for seed in 1 ... 80 {
            var random = Seeded(seed)
            server = MemoryServer()
            server.pageSize = 3
            let units = [try await unit("A"), try await unit("B", MemoryLibrary()), try await unit("C")]
            for (id, sha) in [("b1", "ab"), ("b2", "cd")] { try await units[0].library.put(.book, makeBook(id, sha256: String(repeating: sha, count: 32))) }
            // Words that nobody has read and then replaced or deleted.
            var alive: Set<String> = []
            func forget(_ u: Unit, _ inside: (Json) -> Bool) async throws {
                for type in [SyncType.annotation, .sheetInk, .sheetItem, .sheet] {
                    for row in try await u.library.all(type) where inside(row) { alive.remove(word(row)) }
                }
            }
            for step in 0 ..< 50 {
                clock += Double.random(in: -30 ... 70, using: &random)
                let u = units.randomElement(using: &random)!, action = Double.random(in: 0 ..< 1, using: &random), at = Double(step)
                let books = try await u.library.all(.book), notes = try await u.library.all(.annotation), sheets = try await u.library.all(.sheet)
                if action < 0.3, let book = books.randomElement(using: &random) {
                    let old = random.chance(0.5) ? notes.randomElement(using: &random) : nil
                    if let old { alive.remove(word(old)) }
                    try await u.library.put(.annotation, old?.with("personalText", .string("w\(step)")) ?? makeNote("n\(step)", book["edition"]!["id"]!.string!, "w\(step)"))
                    alive.insert("w\(step)")
                } else if action < 0.5, let book = books.randomElement(using: &random) {
                    let edition = book["edition"]!["id"]!.string!, id = ["margin~\(edition)~0", "s1~\(edition)", "s2~\(edition)"].randomElement(using: &random)!
                    if !sheets.contains(where: { $0["id"]?.string == id }) { try await u.library.put(.sheet, makeSheet(id, edition, "", at: at)) }
                    if random.chance(0.5) {
                        try await u.library.put(.sheetInk, makeSheetStroke("k\(step)", edition, id))
                    } else {
                        try await u.library.put(.sheetItem, makeItem("k\(step)", edition, id, "box"))
                    }
                    alive.insert("k\(step)")
                } else if action < 0.55, let note = notes.randomElement(using: &random) {
                    alive.remove(word(note))
                    try await u.library.remove(.annotation, note["id"]!.string!)
                } else if action < 0.59, let sheet = sheets.randomElement(using: &random) {
                    try await forget(u) { $0["sheetId"]?.string == sheet["id"]?.string }
                    try await u.library.remove(.sheet, sheet["id"]!.string!)
                } else if action < 0.61, let book = books.randomElement(using: &random) {
                    try await forget(u) { $0["editionId"]?.string == book["edition"]?["id"]?.string }
                    try await u.library.remove(.book, book["id"]!.string!)
                } else {
                    var dice = random
                    let fail: (Any) throws -> Void = { _ in if dice.chance(0.08) { throw RemoteError(.offline) } }
                    (server.before, server.after) = (fail, fail)
                    u.store.beforeCommit = { _ in if dice.chance(0.05) { throw Crash() } }
                    u.store.afterCommit = { _ in if dice.chance(0.05) { throw Crash() } }
                    do { _ = try await u.sync() } catch { XCTAssertTrue(error is RemoteError || error is Crash, "seed \(seed): \(error)") }
                    (server.before, server.after, u.store.beforeCommit, u.store.afterCommit) = (nil, nil, nil, nil)
                    random = dice
                }
            }
            for _ in 0 ..< 4 { for u in units { _ = try await u.sync() } }
            let pictures = [try await units[0].library.picture(), try await units[1].library.picture(), try await units[2].library.picture()]
            XCTAssertEqual(pictures[0], pictures[1], "seed \(seed)")
            XCTAssertEqual(pictures[0], pictures[2], "seed \(seed)")
            var left: Set<String> = []
            for type in [SyncType.annotation, .sheetInk, .sheetItem] { left.formUnion(try await units[0].library.all(type).map(word)) }
            XCTAssertEqual(alive.subtracting(left), [], "lost, seed \(seed)")
            for u in units {
                let dirty = try await u.library.dirty()
                XCTAssertEqual(dirty, [], "seed \(seed)")
            }
            if testRun!.totalFailureCount > 0 { return }
        }
    }
    private func word(_ row: Json) -> String { row["personalText"]?.string ?? row["id"]?.string ?? "" }

    /// Notebooks on two iPads and in one more app that has them, with the web reader in between that only keeps them.
    func testNotebooksStayWholeOnEveryDevice() async throws {
        var kept = 0
        for seed in 1 ... 60 {
            var random = Seeded(seed)
            server = MemoryServer()
            server.pageSize = 3
            let units = [try await unit("A"), try await unit("B", MemoryLibrary()), try await unit("C"), try await unit("D", MemoryLibrary(Self.shown))]
            // Made where unknown fields can be written. The iPads get it by sync.
            try await units[1].library.put(.notebook, makeNotebook("n1").with("future", .string("field")))
            for u in units { _ = try await u.sync() }
            func text(_ u: Unit) async throws -> Set<String> {
                let all = try await u.library.all(.notebookPage) + u.library.all(.notebookItem)
                let ink = try await u.library.all(.notebookInk).map { $0["id"]!.string! }
                return Set(all.flatMap { ($0["text"]?.string ?? "").split(separator: " ").map(String.init) } + ink)
            }
            var alive: Set<String> = []
            for step in 0 ..< 50 {
                clock += 1
                let u = units.randomElement(using: &random)!, action = Double.random(in: 0 ..< 1, using: &random), now = Json.string(isoStamp(clock))
                let pages = try await u.library.all(.notebookPage), book = try await u.library.get(.notebook, "n1")
                if action < 0.3, let book {
                    if pages.count < 2 {
                        try await u.library.put(.notebookPage, makePage("p\(step)", "n1", "w\(step)", at: isoStamp(clock)))
                    } else if random.chance(0.5), let p = pages.randomElement(using: &random) {
                        try await u.library.put(.notebookPage, p.with("text", .string("\(p["text"]!.string!) w\(step)")).with("updatedAt", now))
                    } else if random.chance(0.5) {
                        try await u.library.put(.notebookInk, makeSheetStroke("w\(step)", "n1", pages[0]["id"]!.string!))
                        try await u.library.put(.notebookPlace, json(NotebookPlace(notebookId: "n1", pageId: pages[0]["id"]!.string!, updatedAt: isoStamp(clock))))
                    } else {
                        try await u.library.put(.notebookItem, makeItem("t\(step)", "n1", pages[0]["id"]!.string!, "w\(step)").with("updatedAt", now))
                    }
                    _ = book
                    alive.formUnion(try await text(u))
                } else if action < 0.42, let book {
                    try await u.library.put(.notebook, book.with("deletedAt", book["deletedAt"] == nil ? now : nil).with("updatedAt", now))
                } else if action < 0.47, let book, book["deletedAt"] != nil {
                    alive.subtract(try await text(u))
                    try await u.library.remove(.notebook, "n1")
                } else {
                    var dice = random
                    let fail: (Any) throws -> Void = { _ in if dice.chance(0.12) { throw RemoteError(.offline) } }
                    (server.before, server.after) = (fail, fail)
                    u.store.beforeCommit = { _ in if dice.chance(0.05) { throw Crash() } }
                    u.store.afterCommit = { _ in if dice.chance(0.05) { throw Crash() } }
                    do { _ = try await u.sync() } catch { XCTAssertTrue(error is RemoteError || error is Crash, "seed \(seed): \(error)") }
                    (server.before, server.after, u.store.beforeCommit, u.store.afterCommit) = (nil, nil, nil, nil)
                    random = dice
                }
            }
            for _ in 0 ..< 5 { for u in units { _ = try await u.sync() } }
            let (a, b, left) = (try await units[0].library.picture(), try await units[1].library.picture(), try await text(units[0]))
            let (c, book) = (try await units[2].library.picture(), try await units[2].library.get(.notebook, "n1"))
            XCTAssertEqual(a, b, "seed \(seed)")
            XCTAssertEqual(a, c, "seed \(seed)")
            if let book {
                kept += 1
                XCTAssertEqual(book["future"]?.string, "field", "seed \(seed)")
            }
            XCTAssertEqual(alive.subtracting(left), [], "lost, seed \(seed)")
            if testRun!.totalFailureCount > 0 { return }
        }
        XCTAssertGreaterThan(kept, 10, "too few runs that end with a notebook")
    }
}
