import CryptoKit
import FolioCore
@testable import FolioLibrary
@testable import FolioSync
import XCTest

final class MemorySecrets: SecretStore, @unchecked Sendable {
    var values: [String: Data] = [:]
    var isLocked = false
    func get(_ name: String) throws -> Data? {
        if isLocked { throw RemoteError(.locked) }
        return values[name]
    }
    func set(_ name: String, _ value: Data?) throws {
        if isLocked { throw RemoteError(.locked) }
        values[name] = value
    }
}

/// Speaks to packages/sync/test/host.ts: the real server on this computer, and devices of the TypeScript client beside it.
struct Host {
    let url: String
    @discardableResult
    func ask(_ op: String, _ fields: [String: Any] = [:]) async throws -> Any {
        var request = URLRequest(url: URL(string: "\(url)/control")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: fields.merging(["op": op]) { $1 })
        let answer = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: request).0) as! [String: Any]
        if let error = answer["error"] { throw HostError(what: "\(op): \(error)") }
        return answer["ok"]!
    }
    func text(_ op: String, _ fields: [String: Any] = [:]) async throws -> String { try await ask(op, fields) as! String }
    func log() async throws -> [String] { try await ask("log") as! [String] }
}
func fileHash(_ bytes: Data) -> String { hex(SHA256.hash(data: bytes)) }
struct HostError: Error { var what: String }

/// The whole Swift client with the real library in SQLite against the real server, and against the TypeScript client through it. Run with
/// node packages/sync/test/with-host.mjs swift test --package-path apple/FolioKit --filter ClientTests
final class ClientTests: XCTestCase {
    private var host: Host!
    private static let bytes = Data("%PDF-1.7\n".utf8) + Data((0 ..< filePart + 5).map { UInt8($0 % 251) })

    override func setUp() async throws {
        guard let url = ProcessInfo.processInfo.environment["FOLIO_SYNC_HOST"] else { throw XCTSkip("needs the local server, see with-host.mjs") }
        host = Host(url: url)
        try await host.ask("reset")
    }
    override class func tearDown() { removeTemporaryFolders() }

    private final class Unit: @unchecked Sendable {
        let root: URL, secrets: MemorySecrets
        private(set) var library: Library
        private(set) var sync: FolioSync
        var received: [Arrival] = []
        var clock = Date()
        private let name: String
        init(_ name: String, _ root: URL = temporaryFolder(), _ secrets: MemorySecrets = MemorySecrets()) throws {
            (self.name, self.root, self.secrets) = (name, root, secrets)
            library = try Library(root: root)
            sync = FolioSync(FolioSyncOptions(library: library, files: library, secrets: secrets, deviceName: name) { _, _ in .refused })
            make()
        }
        private func make() {
            let library = library
            var options = FolioSyncOptions(library: library, files: library, secrets: secrets, deviceName: name) { [weak self] file, a in
                self?.received.append(a)
                switch try await library.importFile(at: file, name: a.fileName, address: a.source) {
                case .added: return .added
                case .duplicate: return .alreadyHere
                }
            }
            options.now = { [weak self] in self?.clock ?? Date() }
            sync = FolioSync(options)
        }
        /// The app was closed and starts again.
        func restart() async throws {
            await sync.stop()
            library = try Library(root: root)
            make()
        }
        func run(_ phase: Phase = .idle, _ problem: Problem? = nil, file: StaticString = #filePath, line: UInt = #line) async -> Status {
            let s = await sync.syncNow()
            XCTAssertEqual(s.phase, phase, file: file, line: line)
            XCTAssertEqual(s.problem, problem, file: file, line: line)
            return s
        }
    }
    private func unit(_ name: String = "iPad") throws -> Unit { try Unit(name) }
    private func addBook(_ u: Unit, _ bytes: Data = ClientTests.bytes, _ id: String = "b1") async throws -> Book {
        let sha = fileHash(bytes), edition = Edition(id: "e-\(id)", format: .pdf, fileName: "\(id).pdf", sha256: sha, sizeBytes: bytes.count, importedAt: minute(0))
        try await u.library.put(.book, json(Book(id: id, title: "کتاب \(id)", author: "", direction: .rtl, edition: edition, createdAt: minute(0), updatedAt: minute(0))))
        try bytes.write(to: u.library.file(of: edition))
        return try await u.library.books().first { $0.id == id }!
    }
    /// The owner's first device: it made the setup value that the server holds.
    private func first() async throws -> (Unit, code: String, Book) {
        let u = try unit()
        u.secrets.values["setupCode"] = try JSONEncoder().encode(try await host.text("code"))
        let book = try await addBook(u)
        try await u.library.put(.annotation, makeNote("n1", "e-b1", "a thought"))
        try await u.sync.connect(host.url)
        let s = await u.run()
        XCTAssertFalse(s.filesPending)
        let code = try await u.sync.connectionCode()
        return (u, code!, book)
    }
    private func second(_ code: String, _ name: String = "iPhone") async throws -> Unit {
        let u = try unit(name)
        try await u.sync.connect(code)
        _ = await u.run()
        return u
    }
    private func fails(_ problem: Problem, file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> Void) async {
        do {
            try await work()
            XCTFail("must fail", file: file, line: line)
        } catch { XCTAssertEqual((error as? RemoteError)?.problem, problem, "\(error)", file: file, line: line) }
    }
    private func same(_ a: Unit, _ b: Unit, file: StaticString = #filePath, line: UInt = #line) async throws {
        let (x, y) = (try await a.library.picture(), try await b.library.picture())
        XCTAssertEqual(x, y, file: file, line: line)
        XCTAssertFalse(x.isEmpty, file: file, line: line)
    }

    // MARK: Connecting

    func testNothingLeavesTheDeviceWithoutAServer() async throws {
        let u = try unit()
        _ = try await addBook(u)
        await u.sync.start()
        await u.sync.changed()
        _ = await u.run(.notConnected)
        let (a, b) = (try await u.sync.prepareServer(), try await u.sync.prepareServer())
        XCTAssertEqual(a, b)
        await u.sync.stop()
        let log = try await host.log()
        XCTAssertEqual(log, [])
        let deletions = try await u.library.load(only: nil).deletions
        XCTAssertEqual(deletions, [])
    }

    func testConnectsWithTheOneCodeAndNoOther() async throws {
        let (d, code, _) = try await first()
        let other = try unit("iPhone")
        await fails(.wrongCode) { try await other.sync.connect("WRONG-WRONG") }
        await fails(.wrongCode) { try await other.sync.connect("\(self.host.url)/#00000-00000-00000-00000-00000") }
        // An address alone is only for the device that set the server up.
        await fails(.wrongCode) { try await other.sync.connect(self.host.url) }
        try await other.sync.connect(code.lowercased())
        _ = await other.run()
        try await same(d, other)
        let again = try await other.sync.connectionCode()
        XCTAssertEqual(again, code)
        let names = try await d.sync.devices().map(\.name)
        XCTAssertEqual(names, ["iPad", "iPhone"])
    }

    func testALostAnswerMakesOneDevice() async throws {
        let (d, code, _) = try await first(), other = try unit("iPhone")
        try await host.ask("fault", ["match": "POST connect", "times": 9, "how": "after"])
        await fails(.offline) { try await other.sync.connect(code) }
        var phase = await other.sync.status.phase
        XCTAssertEqual(phase, .notConnected)
        try await host.ask("heal")
        try await other.restart()
        phase = try await other.sync.connect(code).phase
        XCTAssertEqual(phase, .idle)
        let count = try await d.sync.devices().count
        XCTAssertEqual(count, 2)
    }

    func testAnotherServerNeedsConsentAndGetsEverything() async throws {
        let (d, _, _) = try await first()
        let host2 = Host(url: try await host.text("another"))
        let code2 = Connection.library(url: host2.url, code: try await host2.text("code")).text
        try await d.sync.disconnect()
        let asked = try await d.sync.connect(code2)
        XCTAssertEqual(asked.phase, .otherServer)
        var parts = try await host2.ask("parts") as! [String]
        XCTAssertEqual(parts, [])
        let back = try await d.sync.decideOtherServer(takeOver: false)
        XCTAssertEqual(back.phase, .notConnected)
        try await d.sync.connect(code2, takeOver: true)
        _ = await d.run()
        parts = try await host2.ask("parts") as! [String]
        XCTAssertEqual(parts.count, 2)
        let other = try await second(code2)
        try await same(d, other)
    }

    /// Rows that wait beside the library may be nowhere else. But what the reader deleted must not appear on the new server.
    func testWhatThisAppCannotShowGoesAlongToAnotherServer() async throws {
        let (d, code, _) = try await first()
        _ = try await ts("connect", ["code": code])
        try await tsPut(.notebook, makeNotebook("nb"))
        try await tsPut(.notebookPage, makePage("p1", "nb", "words in a notebook", at: minute(1)))
        try await tsPut(.ink, makeStroke("future", "e-b1").with("tool", .string("brush")))
        try await tsPut(.book, makeBook("b2", sha256: String(repeating: "cd", count: 32)))
        try await tsPut(.ink, makeStroke("gone", "e-b2").with("tool", .string("brush")))
        try await tsSync()
        _ = await d.run()
        let host2 = Host(url: try await host.text("another"))
        let code2 = Connection.library(url: host2.url, code: try await host2.text("code")).text
        try await d.sync.disconnect()
        try await d.library.remove(.book, "b2") // Not sent anywhere yet.
        try await d.sync.connect(code2, takeOver: true)
        try await d.restart() // The app may be closed right here.
        _ = await d.run()
        _ = try await host2.ask("connect", ["name": "web", "code": code2])
        _ = try await host2.ask("sync", ["name": "web"])
        let there = (try await host2.ask("rows", ["name": "web"]) as! [[String: Any]]).map { $0["key"] as! String }.sorted()
        XCTAssertEqual(there, ["annotation/n1", "book/b1", "ink/future", "notebook/nb", "notebookPage/p1"])
        let waiting = try await d.library.load(only: nil).entries.keys.filter { $0 == "ink/gone" }
        XCTAssertEqual(waiting, [])
    }
    func testReturningToAnEarlierServerKeepsWhatWasWrittenElsewhere() async throws {
        let (d, code, _) = try await first()
        try await d.library.put(.annotation, makeNote("n2", "e-b1", "same everywhere"))
        for text in ["second", "third"] {
            try await d.library.put(.annotation, makeNote("n1", "e-b1", text, at: 1))
            _ = await d.run()
        }
        let old = try await d.library.syncState()!.device
        let host2 = Host(url: try await host.text("another"))
        try await d.sync.disconnect()
        try await d.sync.connect(Connection.library(url: host2.url, code: try await host2.text("code")).text, takeOver: true)
        let new = try await d.library.syncState()!.device
        XCTAssertNotEqual(new, old)
        try await d.library.put(.annotation, makeNote("n1", "e-b1", "written at the other server", at: 5))
        _ = await d.run()
        try await d.sync.disconnect()
        try await d.sync.connect(code, takeOver: true)
        _ = await d.run()
        let texts = try await d.library.annotations().map(\.personalText).sorted(), books = try await d.library.books().count
        XCTAssertEqual(texts, ["same everywhere", "third", "written at the other server"])
        XCTAssertEqual(books, 1)
        let phone = try await second(code)
        try await same(d, phone)
    }

    // MARK: Devices and codes

    func testARemovedDeviceStopsAndKeepsItsLibrary() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        let before = try await other.library.picture()
        let id = try await d.sync.devices().first { !$0.isThisOne }!.id
        try await d.sync.removeDevice(id)
        try await other.library.put(.annotation, makeNote("n2", "e-b1", "written afterwards"))
        _ = await other.run(.notConnected, .notConnected)
        XCTAssertNil(other.secrets.values["connection"])
        let after = try await other.library.picture()
        XCTAssertTrue(after.count > before.count)
        // With the code it comes back, and what was written in between goes along.
        try await other.sync.connect(code)
        _ = await other.run()
        _ = await d.run()
        try await same(d, other)
    }

    func testTheCodeChangesEvenWhenTheAnswerIsLost() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        let new = try await d.sync.changeCode()
        XCTAssertNotEqual(new, code)
        let third = try unit("third")
        await fails(.wrongCode) { try await third.sync.connect(code) }
        _ = await other.run()
        let unknown = try await other.sync.connectionCode()
        XCTAssertNil(unknown)
        try await host.ask("fault", ["match": "POST code", "times": 9, "how": "after"])
        await fails(.offline) { _ = try await d.sync.changeCode() }
        try await host.ask("heal")
        let right = try await d.sync.connectionCode()
        try await third.sync.connect(right!)
        _ = await third.run()
        try await same(d, third)
    }

    func testLeavesAndComesBackAndLosesNothingOfTheTimeBetween() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        try await host.ask("fault", ["match": "", "times": 99])
        try await other.sync.disconnect() // Also without a connection.
        try await host.ask("heal")
        _ = await other.run(.notConnected)
        try await other.library.put(.annotation, makeNote("n2", "e-b1", "offline"))
        try await other.library.remove(.annotation, "n1")
        try await d.library.put(.annotation, makeNote("n3", "e-b1", "meanwhile"))
        _ = await d.run()
        try await other.sync.connect(code)
        for u in [other, d] { _ = await u.run() }
        try await same(d, other)
        let ids = try await d.library.annotations().map(\.id).sorted()
        XCTAssertEqual(ids, ["n2", "n3"])
    }

    func testErasingLeavesNothingThereAndEverythingHere() async throws {
        let (d, code, book) = try await first(), other = try await second(code)
        let before = try await d.library.picture()
        try await d.sync.eraseServer()
        let parts = try await host.ask("parts") as! [String], all = try await host.text("everything")
        XCTAssertEqual(parts, [])
        XCTAssertFalse(all.contains("wrapped"), all)
        _ = await other.run(.notConnected, .notConnected)
        let after = try await d.library.picture()
        XCTAssertEqual(after, before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: d.library.file(of: book.edition).path))
        try await d.sync.connect(code)
        _ = await d.run()
        try await other.sync.connect(code)
        _ = await other.run()
        try await same(d, other)
    }

    /// A library that came from a backup of the device, or was copied to a new one, must not repeat the name under which it edits.
    func testARestoredLibraryEditsUnderANewName() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        let old = try await d.library.syncState()!.device
        // The backup: the database without the mark and without the Keychain.
        let copy = temporaryFolder().appendingPathComponent("library")
        try FileManager.default.copyItem(at: d.root, to: copy)
        try FileManager.default.removeItem(at: copy.appendingPathComponent("device"))
        try await d.library.put(.annotation, makeNote("n1", "e-b1", "after the backup", at: 5))
        _ = await d.run()
        let restored = try Unit("restored", copy)
        try await restored.library.put(.annotation, makeNote("n1", "e-b1", "in the restored one", at: 6))
        try await restored.sync.connect(code)
        let new = try await restored.library.syncState()!.device
        XCTAssertNotEqual(new, old)
        for u in [restored, d, other, restored] { _ = await u.run() }
        try await same(d, restored)
        try await same(d, other)
        let texts = try await other.library.annotations().map(\.personalText).sorted()
        XCTAssertEqual(texts, ["after the backup", "in the restored one"])
    }

    func testALockedKeychainIsNotADisconnect() async throws {
        let (d, _, _) = try await first()
        d.secrets.isLocked = true
        let s = await d.sync.refresh()
        XCTAssertEqual([s.phase.rawValue, s.problem?.rawValue], ["waiting", "locked"])
        d.secrets.isLocked = false
        _ = await d.run()
    }

    // MARK: Trouble

    func testAFullServerAndALostConnectionLoseNothing() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        for problem in ["full", "dayLimit", "busy", "offline"] {
            try await d.library.put(.annotation, makeNote("n-\(problem)", "e-b1", problem))
            try await host.ask("fault", ["match": "POST push", "times": 9, "how": problem == "offline" ? "after" : problem])
            let s = await d.run(.waiting, Problem(rawValue: problem)!)
            XCTAssertNotNil(s.retryAt)
            XCTAssertEqual(s.pending, 1, "the reader sees that something waits")
            try await host.ask("heal")
            _ = await d.run()
        }
        _ = await other.run()
        try await same(d, other)
        let count = try await other.library.annotations().count
        XCTAssertEqual(count, 5)
    }

    func testNotesFlowWithoutAPlaceForFiles() async throws {
        for (options, problem) in [(["files": false] as [String: Any], Problem.noFiles), (["vars": ["MAX_FILE_GB": "0.001"]], .filesFull)] {
            let host2 = Host(url: try await host.text("another", options)), d = try unit()
            let code = Connection.library(url: host2.url, code: try await host2.text("code")).text
            let book = try await addBook(d)
            try await d.sync.connect(code)
            let s = await d.run(.idle, problem)
            XCTAssertTrue(s.filesPending)
            let other = try unit("iPhone")
            try await other.sync.connect(code)
            _ = await other.sync.syncNow()
            try await same(d, other)
            await fails(problem == .noFiles ? .noFiles : .notUploaded) { try await other.sync.download(book.edition) }
        }
    }

    // MARK: Files

    func testABookArrivesOnDemandAndExactlyAndGoesOnAfterACut() async throws {
        let (d, code, book) = try await first(), other = try await second(code)
        let target = other.library.file(of: book.edition)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let missing = try await other.library.missingFiles().count
        XCTAssertEqual(missing, 1)
        let name = (try await host.ask("parts") as! [String])[0].split(separator: "/")[1]
        _ = try await host.log()
        try await host.ask("fault", ["match": "GET files/\(name)/1", "times": 99])
        await fails(.offline) { try await other.sync.download(book.edition) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try await host.ask("heal")
        _ = try await host.log()
        try await other.sync.download(book.edition)
        let log = try await host.log()
        XCTAssertEqual(log, ["GET files/\(name)/1"]) // The first part was kept.
        XCTAssertEqual(try Data(contentsOf: target), Self.bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.root.appendingPathComponent("incoming").path), [])
        _ = d
    }

    func testADamagedFileIsRefused() async throws {
        let (_, code, book) = try await first(), other = try await second(code)
        let parts = try await host.ask("parts") as! [String]
        try await host.ask("damage", ["name": parts.first { $0.hasSuffix("/1") }!])
        do {
            try await other.sync.download(book.edition)
            XCTFail("must fail")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.library.file(of: book.edition).path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.root.appendingPathComponent("incoming").path), [])
    }

    func testAnUploadGoesOnWithTheMissingPart() async throws {
        let u = try unit()
        u.secrets.values["setupCode"] = try JSONEncoder().encode(try await host.text("code"))
        _ = try await addBook(u)
        try await u.sync.connect(host.url)
        // The second part is cut. The app is closed and starts again.
        try await host.ask("fault", ["match": "PUT files/", "times": 1, "how": "busy"])
        _ = await u.run(.waiting, .busy)
        try await u.restart()
        _ = await u.run()
        let parts = try await host.ask("parts") as! [String]
        XCTAssertEqual(parts.count, 2)
    }

    func testPicturesComeByThemselves() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let asset = SheetAsset(sha256: fileHash(png), type: "image/png", width: 1, height: 1, sizeBytes: png.count)
        let file = d.library.file(of: asset)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: file)
        try await d.library.put(.sheet, makeSheet("s1", "e-b1", "sheet"))
        try await d.library.put(.sheetItem, json(SheetItem(id: "i1", editionId: "e-b1", sheetId: "s1", kind: .image, x: 0.1, y: 0.1, w: 0.5, h: 0.5, order: 0, asset: asset, createdAt: minute(0), updatedAt: minute(0))))
        // One that is only in a notebook.
        let gif = Data("GIF89a only in a notebook".utf8), second = SheetAsset(sha256: fileHash(gif), type: "image/gif", width: 1, height: 1, sizeBytes: gif.count)
        try gif.write(to: d.library.file(of: second))
        try await d.library.put(.notebook, makeNotebook("nb"))
        try await d.library.put(.notebookPage, makePage("p1", "nb", "", at: minute(0)))
        try await d.library.put(.notebookItem, json(SheetItem(id: "i2", editionId: "nb", sheetId: "p1", kind: .image, x: 0.1, y: 0.1, w: 0.5, h: 0.5, order: 0, asset: second, createdAt: minute(0), updatedAt: minute(0))))
        for u in [d, other] { _ = await u.run() }
        try await same(d, other)
        XCTAssertEqual(try Data(contentsOf: other.library.file(of: asset)), png)
        XCTAssertEqual(try Data(contentsOf: other.library.file(of: second)), gif)
        try await other.restart()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.library.file(of: second).path), "a picture in a notebook is in use")
    }

    /// The thirty days end while a server is connected: the notebook goes on every device and does not come back, unless one of them had brought it back.
    func testAnOldDeletedNotebookGoesEverywhereOnlyAfterACompleteSync() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        for id in ["old", "back"] {
            try await d.library.put(.notebook, makeNotebook(id).with("deletedAt", .string(isoStamp(Date().addingTimeInterval(-31 * 86400)))))
            try await d.library.put(.notebookPage, makePage("p-\(id)", id, "words", at: minute(1)))
        }
        for u in [d, other] { _ = await u.run() }
        // Not at the start.
        try await d.restart()
        var here = try await d.library.notebooks().map(\.id).sorted()
        XCTAssertEqual(here, ["back", "old"])
        try await other.library.put(.notebook, makeNotebook("back").with("updatedAt", .string(isoStamp(Date()))))
        _ = await other.run()
        for _ in 0 ..< 2 { for u in [d, other] { _ = await u.run() } }
        here = try await d.library.notebooks().map(\.id)
        let page = try await d.library.get(.notebookPage, "p-back")?["text"]?.string
        XCTAssertEqual(here, ["back"])
        XCTAssertEqual(page, "words")
        try await same(d, other)
        let third = try await second(code, "new iPad")
        try await same(d, third)
    }

    // MARK: Books from the extension

    func testABookFromTheExtensionArrivesOnce() async throws {
        let (d, code, _) = try await first(), other = try await second(code), ext = try await d.sync.addExtension("Chrome")
        let pdf = try Data(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../FolioLibraryTests/Fixtures/english.pdf").standardized)
        let source = "https://me:pw@example.org/a/book.pdf?token=abc#p2"
        // A web page that calls itself a book is thrown away by the import, not kept for ever.
        for (bytes, title) in [(pdf, "از وب"), (Data("%PDF-1.7 but nothing in it".utf8), "broken")] {
            let said = try await host.text("offer", ["code": ext, "base64": bytes.base64EncodedString(), "title": title, "source": source])
            XCTAssertEqual(said, "sent")
        }
        let refusing = d.received.count
        var s = await d.sync.syncNow()
        XCTAssertEqual(d.received.count, refusing + 2)
        XCTAssertEqual(s.arrivalsWaiting, 1) // This test's import throws; the app itself refuses it, see AppModel.
        let books = try await d.library.books(), arrived = try XCTUnwrap(books.first { $0.source != nil })
        XCTAssertEqual(arrived.source, "https://example.org/a/book.pdf")
        XCTAssertEqual(try Data(contentsOf: d.library.file(of: arrived.edition)), pdf)
        s = await other.sync.syncNow()
        XCTAssertTrue(other.received.allSatisfy { $0.title == "broken" })
        try await same(d, other)
        let kinds = try await d.sync.devices().map(\.isExtension)
        XCTAssertEqual(kinds, [false, false, true])
    }

    // MARK: With the TypeScript client

    private func ts(_ op: String, _ fields: [String: Any] = [:]) async throws -> Any { try await host.ask(op, fields.merging(["name": "web"]) { $1 }) }
    private func tsPut(_ type: SyncType, _ data: Json) async throws {
        _ = try await ts("put", ["type": type.rawValue, "data": try JSONSerialization.jsonObject(with: Data(data.canonical.utf8))])
    }
    private func tsSync(file: StaticString = #filePath, line: UInt = #line) async throws {
        let s = try await ts("sync") as! [String: Any]
        XCTAssertEqual(s["phase"] as? String, "idle", "\(s)", file: file, line: line)
    }
    private func tsPicture() async throws -> String {
        try (try await ts("rows") as! [[String: Any]]).map { row in
            "\(row["key"]!) \(try Json(parsing: JSONSerialization.data(withJSONObject: row["data"]!)).canonical)"
        }.sorted().joined(separator: "\n")
    }
    private func agree(_ u: Unit, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0 ..< 2 {
            _ = await u.run(file: file, line: line)
            try await tsSync(file: file, line: line)
        }
        _ = await u.run(file: file, line: line)
        let (a, b) = (try await u.library.picture(), try await tsPicture())
        XCTAssertEqual(a, b, file: file, line: line)
    }

    func testSwiftAndTypeScriptShareOneLibrary() async throws {
        let (d, code, book) = try await first()
        _ = try await ts("connect", ["code": code])
        try await tsSync()
        let hash = try await ts("download", ["id": "b1"]) as! String
        XCTAssertEqual(hash, book.edition.sha256)

        // Every kind of row from both sides, then edits of the same things while apart.
        try await d.library.put(.sheet, makeSheet("margin~e-b1~0", "e-b1", "حاشیه‌ی من"))
        try await d.library.put(.sheetInk, makeSheetStroke("k1", "e-b1", "margin~e-b1~0"))
        try await d.library.put(.ink, makeStroke("s1", "e-b1"))
        try await d.library.put(.position, makePosition("e-b1", 3, at: 1))
        try await tsPut(.bookmark, json(Bookmark(id: "m1", editionId: "e-b1", locator: place("e-b1"), label: "p. 1 — é 👩‍👩‍👧", createdAt: minute(0))))
        try await tsPut(.ink, makeStroke("s2", "e-b1", order: 1))
        try await tsPut(.position, makePosition("e-b1", 9, at: 2))
        try await agree(d)
        try await tsPut(.sheetItem, makeItem("t1", "e-b1", "margin~e-b1~0", "box"))
        try await tsPut(.annotation, makeNote("n1", "e-b1", "from the web", at: 5))
        try await d.library.put(.annotation, makeNote("n1", "e-b1", "from the iPad", at: 6))
        try await d.library.remove(.ink, "s2")
        _ = try await ts("remove", ["type": "bookmark", "id": "m1"])
        try await agree(d)
        let texts = try await d.library.annotations().map(\.personalText).sorted(), ink = try await d.library.all(.ink).map { $0["id"]!.string! }, marks = try await d.library.bookmarks().count
        XCTAssertEqual(texts, ["from the iPad", "from the web"])
        XCTAssertEqual(ink, ["s1"])
        XCTAssertEqual(marks, 0)

        // Delete against edit, one way and the other.
        try await d.library.remove(.annotation, "n1")
        try await tsPut(.annotation, makeNote("n1", "e-b1", "still thinking", at: 9))
        try await agree(d)
        var kept = try await d.library.get(.annotation, "n1")
        XCTAssertEqual(kept?["personalText"]?.string, "still thinking")
        _ = try await ts("remove", ["type": "annotation", "id": "n1"])
        try await d.library.put(.annotation, makeNote("n1", "e-b1", "and here", at: 10))
        try await agree(d)
        kept = try await d.library.get(.annotation, "n1")
        XCTAssertEqual(kept?["personalText"]?.string, "and here")

        // A drawn cover, both ways, with a field that neither app knows.
        var drawn = try await d.library.books()[0]
        (drawn.coverStyle, drawn.cover) = (.night, "data:image/jpeg;base64," + String(repeating: "QUJD", count: 20000))
        _ = try await d.library.update(drawn)
        try await agree(d)
        let sent = try await d.library.get(.book, "b1")!
        try await tsPut(.book, sent.with("coverStyle", .string("horizon")).with("future", .string("field")).with("updatedAt", .string(isoStamp(Date().addingTimeInterval(60)))))
        try await agree(d)
        drawn = try await d.library.books()[0]
        XCTAssertEqual(drawn.coverStyle, .horizon)
        drawn.favorite = true
        _ = try await d.library.update(drawn)
        try await agree(d)
        let covered = try await d.library.get(.book, "b1")
        XCTAssertEqual([covered?["coverStyle"]?.string, covered?["future"]?.string, covered?["cover"]?.string], ["horizon", "field", drawn.cover])

        // A notebook made here, another made there, and both written in on the other side.
        try await d.library.put(.notebook, makeNotebook("mine"))
        try await d.library.put(.notebookPage, makePage("p1", "mine", "دفترچه", at: minute(1)))
        try await d.library.put(.notebookInk, makeSheetStroke("k2", "mine", "p1"))
        try await d.library.put(.notebookItem, makeItem("t2", "mine", "p1", "box"))
        try await d.library.put(.notebookPlace, json(NotebookPlace(notebookId: "mine", pageId: "p1", updatedAt: minute(1))))
        try await tsPut(.notebook, makeNotebook("theirs").with("future", .string("field")))
        try await tsPut(.notebookPage, makePage("p2", "theirs", "from there", at: minute(1)))
        try await tsPut(.notebookInk, makeSheetStroke("k3", "theirs", "p2"))
        try await agree(d)
        try await tsPut(.notebookPage, makePage("p1", "mine", "دفترچه‌ی ما", at: minute(20)))
        var theirs = try await d.library.notebooks().first { $0.id == "theirs" }!
        (theirs.title, theirs.updatedAt) = ("Renamed", minute(20))
        try await d.library.save(notebooks: [theirs])
        try await agree(d)
        let page = try await d.library.get(.notebookPage, "p1"), renamed = try await d.library.get(.notebook, "theirs"), strokes = try await d.library.all(.notebookInk).count
        XCTAssertEqual([page?["text"]?.string, renamed?["title"]?.string, renamed?["future"]?.string], ["دفترچه‌ی ما", "Renamed", "field"])
        XCTAssertEqual(strokes, 2)
        _ = try await ts("remove", ["type": "notebook", "id": "mine"])
        try await d.library.remove(.notebook, "theirs")
        try await agree(d)
        let shown = try await d.library.keys()
        XCTAssertFalse(shown.contains { $0.hasPrefix("notebook") })

        // The book goes on the web, and here a new word is written in it: it stays, with everything.
        _ = try await ts("remove", ["type": "book", "id": "b1"])
        try await d.library.put(.annotation, makeNote("n9", "e-b1", "unseen", at: 11))
        try await agree(d)
        let books = try await d.library.books().count
        XCTAssertEqual(books, 1)
        _ = try await ts("remove", ["type": "book", "id": "b1"])
        try await agree(d)
        let left = try await d.library.keys()
        XCTAssertEqual(left, [])
    }

    func testTypeScriptStartsAndSwiftFollows() async throws {
        let code = Connection.library(url: host.url, code: try await host.text("code")).text, pdf = Data("%PDF-1.7 made on the web".utf8)
        _ = try await ts("connect", ["code": code])
        try await tsPut(.book, makeBook("w1", sha256: fileHash(pdf)).with("edition", json(Edition(id: "e-w1", format: .pdf, fileName: "w.pdf", sha256: fileHash(pdf), sizeBytes: pdf.count, importedAt: minute(0)))))
        _ = try await ts("putFile", ["base64": pdf.base64EncodedString()])
        try await tsPut(.annotation, makeNote("n1", "e-w1", "web"))
        try await tsSync()
        let d = try await second(code, "iPad"), book = try await d.library.books()[0]
        try await d.sync.download(book.edition)
        XCTAssertEqual(try Data(contentsOf: d.library.file(of: book.edition)), pdf)
        try await agree(d)
        // The other's code after a change, and a device that the web removes.
        let new = try await ts("changeCode") as! String
        let phone = try await second(new)
        try await same(d, phone)
        let devices = try await ts("devices") as! [[String: Any]]
        XCTAssertEqual(devices.compactMap { $0["name"] as? String }.sorted(), ["iPad", "iPhone", "web"])
        _ = try await ts("removeDevice", ["id": devices.first { $0["name"] as? String == "iPhone" }!["id"]!])
        _ = await phone.run(.notConnected, .notConnected)
    }

    func testRandomWorkOfSwiftAndTypeScriptEndsTheSame() async throws {
        for seed in 1 ... 6 {
            try await host.ask("reset")
            var random = Seeded(seed), alive: Set<String> = []
            let (d, code, _) = try await first()
            _ = try await ts("connect", ["code": code])
            try await agree(d)
            for step in 0 ..< 40 {
                let here = random.chance(0.5), id = "n\(Int.random(in: 0 ..< 6, using: &random))", action = Double.random(in: 0 ..< 1, using: &random)
                let mine = here ? try await d.library.get(.annotation, id) : try (try await ts("rows") as! [[String: Any]]).first { $0["key"] as? String == "annotation/\(id)" }
                    .map { try Json(parsing: JSONSerialization.data(withJSONObject: $0["data"]!)) }
                if action < 0.5 {
                    if let old = mine?["personalText"]?.string { alive.remove(old) }
                    let note = (mine ?? makeNote(id, "e-b1", "")).with("personalText", .string("w\(step)")).with("updatedAt", .string(minute(Double(step))))
                    if here { try await d.library.put(.annotation, note) } else { try await tsPut(.annotation, note) }
                    alive.insert("w\(step)")
                } else if action < 0.6, let mine {
                    alive.remove(mine["personalText"]!.string!)
                    if here { try await d.library.remove(.annotation, id) } else { _ = try await ts("remove", ["type": "annotation", "id": id]) }
                } else {
                    let hurt = random.chance(0.3)
                    if hurt { try await host.ask("fault", ["match": random.chance(0.5) ? "POST push" : "GET pull", "times": 3, "how": random.chance(0.5) ? "after" : "before"]) }
                    if here { _ = await d.sync.syncNow() } else { _ = try await ts("sync") }
                    if hurt { try await host.ask("heal") }
                }
            }
            try await agree(d)
            let texts = Set(try await d.library.annotations().map(\.personalText))
            XCTAssertEqual(alive.subtracting(texts), [], "lost, seed \(seed)")
        }
    }

    /// Libraries that an earlier build's own app wrote, one per folder in FOLIO_OLD_LIBRARIES. Give it copies: they are opened, which migrates them.
    func testLibrariesOfAnEarlierBuildOpenAndConnect() async throws {
        guard let path = ProcessInfo.processInfo.environment["FOLIO_OLD_LIBRARIES"] else { throw XCTSkip("needs a folder with libraries of an earlier build") }
        let folders = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        XCTAssertFalse(folders.isEmpty)
        for folder in folders {
            try await host.ask("reset")
            let old = try Unit("iPad", folder), before = try await old.library.picture(), name = folder.lastPathComponent
            old.secrets.values["setupCode"] = try JSONEncoder().encode(try await host.text("code"))
            try await old.sync.connect(host.url)
            let status = await old.run()
            XCTAssertFalse(status.filesPending, name)
            let code = try await old.sync.connectionCode(), new = try await second(code!)
            _ = await old.run()
            let kept = try await old.library.picture()
            XCTAssertEqual(kept, before, "\(name): connecting changed something")
            try await same(old, new)
            for book in try await new.library.books() {
                try await new.sync.download(book.edition)
                XCTAssertEqual(try fileHash(Data(contentsOf: new.library.file(of: book.edition))), book.edition.sha256, name)
            }
        }
    }

    // MARK: What the server and the disk see

    func testNoSecretInTheServerTheDatabaseOrAnError() async throws {
        let (d, code, book) = try await first()
        let ext = try await d.sync.addExtension("Chrome at home")
        let seen = try await host.text("everything")
        for word in ["a thought", "کتاب", "b1.pdf", "iPad", "Chrome", "annotation", book.edition.sha256, String(code.split(separator: "#")[1]), String(ext.split(separator: ".").last!)] {
            XCTAssertFalse(seen.contains(word), word)
        }
        let saved = try JSONSerialization.jsonObject(with: d.secrets.values["connection"]!) as! [String: Any]
        let token = saved["token"] as! String, raw = Data(base64Encoded: saved["key"] as! String)!, plainCode = saved["code"] as! String
        XCTAssertFalse(seen.contains(token))
        let backup = d.root.appendingPathComponent("test.folio")
        try await d.library.backUp(to: backup)
        for name in try FileManager.default.subpathsOfDirectory(atPath: d.root.path) {
            guard let data = try? Data(contentsOf: d.root.appendingPathComponent(name)) else { continue }
            for secret in [Data(token.utf8), raw, Data(hex(raw).utf8), Data(raw.base64EncodedString().utf8), Data(plainCode.utf8), Data(code.utf8)] {
                XCTAssertNil(data.range(of: secret), name)
            }
        }
        let error = RemoteError(.busy, "503"), text = "\(error) \(String(reflecting: error)) \(error.localizedDescription)"
        XCTAssertFalse(text.contains(token))
    }

    func testAsksOnceAndRestsWhenNothingChanged() async throws {
        let (d, _, _) = try await first()
        _ = await d.run()
        _ = try await host.log()
        _ = await d.run()
        let log = try await host.log()
        XCTAssertEqual(log, ["GET library", "GET arrivals"])
    }

    func testSendsByItselfAfterTheReaderStops() async throws {
        let (d, code, _) = try await first(), other = try await second(code)
        await d.sync.start()
        try await Task.sleep(for: .seconds(1))
        _ = try await host.log()
        for i in 0 ..< 5 {
            try await d.library.put(.position, makePosition("e-b1", i, at: Double(i)))
            await d.sync.changed()
        }
        try await Task.sleep(for: .seconds(4))
        await d.sync.stop()
        let pushes = try await host.log().filter { $0.hasPrefix("POST push") }.count
        XCTAssertEqual(pushes, 1)
        _ = await other.run()
        try await same(d, other)
    }
}
