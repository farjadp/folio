import FolioCore
@testable import FolioLibrary
@testable import FolioSync
import XCTest

let start = Date(timeIntervalSince1970: 1_798_444_800) // 2026-12-28T08:00:00Z
func minute(_ n: Double) -> String { isoStamp(start.addingTimeInterval(n * 60)) }

/// Seeded, so a failure can be repeated.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0 ..< 1, using: &self) < p }
}

/// What a test does with a library in the place of the reader.
protocol TestLibrary: LibraryStore {
    func put(_ type: SyncType, _ data: Json) async throws
    func remove(_ type: SyncType, _ id: String) async throws
}
extension TestLibrary {
    func all(_ type: SyncType) async throws -> [Json] { try await load(only: [type]).rows.map(\.data.json).sorted { ($0["id"]?.string ?? "") < ($1["id"]?.string ?? "") } }
    func get(_ type: SyncType, _ id: String) async throws -> Json? { try await load(only: [type]).rows.first { $0.id == id }?.data.json }
    func keys() async throws -> [String] { try await load(only: nil).rows.map { localKey($0.type, $0.id) }.sorted() }
    func entry(_ k: LocalKey) async throws -> Entry? { try await load(only: nil).entries[k] }
    /// Rows only, in a fixed order, to compare two devices.
    func picture() async throws -> String {
        try await load(only: nil).rows.map { "\(localKey($0.type, $0.id)) \($0.data.json.canonical)" }.sorted().joined(separator: "\n")
    }
    func dirty() async throws -> [String] { try await load(only: nil).entries.filter(\.value.dirty).map(\.key) }
}

/// An app with any set of tables, also with notebooks.
final class MemoryLibrary: TestLibrary, @unchecked Sendable {
    let kinds: [SyncType]
    let shapes = "1"
    var content = Snapshot()
    var rows: [LocalKey: Row] = [:]
    private var mark: String?
    init(_ kinds: [SyncType] = SyncType.allCases) { self.kinds = kinds }
    func canShow(_ type: SyncType, _ data: Doc) -> Bool { true }
    func removeOldNotebooks() -> Bool { false }
    func changeCount() -> Int { .random(in: 0 ... .max) }
    func deviceMark() -> String? { mark }
    func setDeviceMark(_ device: String) { mark = device }
    func syncState() -> SyncState? { content.state }
    func load(only: Set<SyncType>?) -> Snapshot {
        var out = content
        out.rows = rows.values.filter { only?.contains($0.type) ?? true }
        return out
    }
    func commit(_ b: SyncBatch) -> Bool {
        for r in b.rows where rows[localKey(r.type, r.id)]?.data.text != r.was?.text { return false }
        for r in b.rows { rows[localKey(r.type, r.id)] = r.data.map { Row(type: r.type, id: r.id, data: $0) } }
        for (k, e) in b.entries { content.entries[k] = e }
        content.deletions.removeAll { b.clearDeletions.contains($0) }
        content.uploaded = content.uploaded.union(b.uploaded).subtracting(b.notUploaded)
        content.state = b.state ?? content.state
        return true
    }
    func put(_ type: SyncType, _ data: Json) {
        let id = (data["id"] ?? data["notebookId"] ?? data["editionId"])!.string!
        rows[localKey(type, id)] = Row(type: type, id: id, data: Doc(data))
    }
    func remove(_ type: SyncType, _ id: String) {
        let gone = rows.removeValue(forKey: localKey(type, id))
        content.deletions.append(localKey(type, id))
        guard type.holdsOthers, let gone else { return }
        rows = rows.filter { _, r in
            type.level == 1 ? !(r.type.paper == type && r.type.sheet(of: r.data.json) == id) : !(r.type.root == type && r.type.edition(of: r.data.json) == type.edition(of: gone.data.json))
        }
    }
}

/// The real one, changed only through the calls that the app uses. Only a book is put in without its file.
extension Library: TestLibrary {
    func put(_ type: SyncType, _ data: Json) throws {
        func read<T: Decodable>(_: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: Data(data.canonical.utf8)) }
        switch type {
        case .book:
            let book = try read(Book.self)
            let isHere = try books().contains { $0.id == book.id }
            try database.rows(isHere ? "UPDATE books SET json = ?4 WHERE id = ?1" : "INSERT INTO books (id, editionId, sha256, json) VALUES (?1, ?2, ?3, ?4)",
                              [book.id, book.edition.id, book.edition.sha256, data.canonical])
        case .position: try savePosition(read(ReadingPosition.self))
        case .bookmark: try save(read(Bookmark.self))
        case .annotation: try save(read(Annotation.self))
        case .ink: try changeInk(add: [read(InkStroke.self)], remove: [])
        case .sheet: try save(read(MarginSheet.self))
        case .sheetInk: try changeSheetInk(add: [read(SheetStroke.self)], remove: [])
        case .sheetItem: try changeSheetItems(add: [read(SheetItem.self)], remove: [])
        case .notebook: try save(notebooks: [read(Notebook.self)])
        case .notebookPage: try save(pages: [read(NotebookPage.self)])
        case .notebookPlace: try save(read(NotebookPlace.self))
        case .notebookInk: try changeNotebookInk(add: [read(SheetStroke.self)], remove: [])
        case .notebookItem: try changeNotebookItems(add: [read(SheetItem.self)], remove: [])
        }
    }
    func remove(_ type: SyncType, _ id: String) throws {
        switch type {
        case .book: if let book = try books().first(where: { $0.id == id }) { try delete(book) }
        case .bookmark: try deleteBookmark(id)
        case .annotation: try deleteAnnotation(id)
        case .ink: try changeInk(add: [], remove: [id])
        case .sheet: try deleteSheet(id)
        case .sheetInk: try changeSheetInk(add: [], remove: [id])
        case .sheetItem: try changeSheetItems(add: [], remove: [id])
        case .notebook: try deleteNotebook(id)
        case .notebookPage: try deleteNotebookPage(id)
        case .notebookInk: try changeNotebookInk(add: [], remove: [id])
        case .notebookItem: try changeNotebookItems(add: [], remove: [id])
        default: throw LibraryError.unsupported
        }
    }
}

struct Crash: Error {}
/// Stops the app around a commit: before it, or right after it was written.
final class CrashingStore: LibraryStore, @unchecked Sendable {
    let inner: any LibraryStore
    var beforeCommit: ((SyncBatch) async throws -> Void)?
    var afterCommit: ((SyncBatch) throws -> Void)?
    init(_ inner: any LibraryStore) { self.inner = inner }
    var kinds: [SyncType] { inner.kinds }
    var shapes: String { inner.shapes }
    func canShow(_ type: SyncType, _ data: Doc) -> Bool { inner.canShow(type, data) }
    func syncState() async throws -> SyncState? { try await inner.syncState() }
    func load(only: Set<SyncType>?) async throws -> Snapshot { try await inner.load(only: only) }
    func removeOldNotebooks() async throws -> Bool { try await inner.removeOldNotebooks() }
    func changeCount() async -> Int { await inner.changeCount() }
    func deviceMark() -> String? { inner.deviceMark() }
    func setDeviceMark(_ device: String) throws { try inner.setDeviceMark(device) }
    func commit(_ batch: SyncBatch) async throws -> Bool {
        try await beforeCommit?(batch)
        let done = try await inner.commit(batch)
        try afterCommit?(batch)
        return done
    }
}

/// Records only, for the engine's tests. Everything else is tested on the real server.
final class MemoryServer: RecordRemote, @unchecked Sendable {
    let library = UUID().uuidString
    var version = 0
    var records: [String: (version: Int, body: String)] = [:]
    var pageSize = 500
    /// Throw to fail before or after a request took effect.
    var before: ((String) throws -> Void)?
    var after: ((String) throws -> Void)?
    var requests: [String] = []
    var info: LibraryInfo { LibraryInfo(library: library, keyId: "", wrappedKey: "", version: version, fileBytes: 0, files: true) }

    func push(_ library: String, _ changes: [Change]) async throws -> [PushResult] {
        requests.append("push")
        try before?("push")
        guard library == self.library else { throw RemoteError(.libraryChanged) }
        let out = changes.map { c in
            let old = records[c.key]
            if let old, old.body == c.body { return PushResult(key: c.key, ok: true, version: old.version) }
            if (old?.version ?? 0) != c.base { return PushResult(key: c.key, ok: false, version: old?.version ?? 0) }
            version += 1
            records[c.key] = (version, c.body)
            return PushResult(key: c.key, ok: true, version: version)
        }
        try after?("push")
        return out
    }
    func pull(_ library: String, after from: Int) async throws -> Page {
        requests.append("pull \(from)")
        try before?("pull")
        guard library == self.library else { throw RemoteError(.libraryChanged) }
        let items = records.filter { $1.version > from }.sorted { $0.value.version < $1.value.version }
        let page = Page(items: items.prefix(pageSize).map { .init(key: $0.key, version: $0.value.version, body: $0.value.body) }, version: version, more: items.count > pageSize)
        try after?("pull")
        return page
    }
}

// MARK: Rows

func json(_ value: some Encodable) -> Json { try! Json(parsing: JSONEncoder().encode(value)) }
func place(_ edition: String, _ page: Int = 0) -> Locator { .pdf(PdfLocator(editionId: edition, pageIndex: page)) }
func makeBook(_ id: String, title: String? = nil, sha256: String = String(repeating: "ab", count: 32), at: Double = 0) -> Json {
    json(Book(id: id, title: title ?? "Book \(id)", author: "", direction: .rtl,
              edition: Edition(id: "e-\(id)", format: .pdf, fileName: "\(id).pdf", sha256: sha256, sizeBytes: 10, importedAt: minute(0)), createdAt: minute(0), updatedAt: minute(at)))
}
func makeNote(_ id: String, _ edition: String, _ text: String, at: Double = 0) -> Json {
    json(Annotation(id: id, editionId: edition, type: .note, locator: place(edition), quote: "", personalText: text, color: .sun, place: "1", createdAt: minute(0), updatedAt: minute(at)))
}
func makeStroke(_ id: String, _ edition: String, order: Int = 0) -> Json {
    json(InkStroke(id: id, editionId: edition, pageIndex: 0, tool: .pen, color: "#192D42", width: 0.004, points: [[0.1, 0.2, 0.5], [0.2, 0.2, 0.5]], order: order, createdAt: minute(0)))
}
func makeSheet(_ id: String, _ edition: String, _ text: String, at: Double = 0) -> Json {
    json(MarginSheet(id: id, editionId: edition, anchor: place(edition), kind: id.hasPrefix("margin~") ? .margin : .sheet, text: text, createdAt: minute(0), updatedAt: minute(at)))
}
func makeSheetStroke(_ id: String, _ edition: String, _ sheet: String) -> Json {
    json(SheetStroke(id: id, editionId: edition, sheetId: sheet, tool: .pen, color: "#192D42", width: 0.004, points: [[0.1, 0.2, 0.5]], order: 0, createdAt: minute(0), updatedAt: minute(0)))
}
func makeItem(_ id: String, _ edition: String, _ sheet: String, _ text: String, at: Double = 0) -> Json {
    json(SheetItem(id: id, editionId: edition, sheetId: sheet, kind: .text, x: 0.5, y: 0.25, w: 0.5, h: 0.125, order: 0, text: text, createdAt: minute(0), updatedAt: minute(at)))
}
func makePosition(_ edition: String, _ page: Int, at: Double) -> Json {
    json(ReadingPosition(editionId: edition, locator: place(edition, page), progress: Double(page) / 100, label: String(page), updatedAt: minute(at)))
}
func makeNotebook(_ id: String) -> Json {
    try! Json(parsing: #"{"id":"\#(id)","title":"\#(id)","cover":"navy","paperStyle":"ruled","direction":"rtl","order":1,"archived":false,"createdAt":"\#(minute(0))","updatedAt":"\#(minute(0))"}"#)
}
func makePage(_ id: String, _ notebook: String, _ text: String, at: String) -> Json {
    try! Json(parsing: #"{"id":"\#(id)","notebookId":"\#(notebook)","order":1,"paperStyle":"ruled","text":"\#(text)","folded":false,"createdAt":"\#(at)","updatedAt":"\#(at)"}"#)
}

func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("folio-sync-tests/\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
func removeTemporaryFolders() { try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("folio-sync-tests")) }
