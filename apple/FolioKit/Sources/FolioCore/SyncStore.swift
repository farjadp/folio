import Foundation

// The Swift side of packages/sync/src/store.ts: what sync keeps about the library, and what a library must be able to do.

/// "annotation/<id>". Names a row on this device; the server sees Entry.name.
public typealias LocalKey = String
public func localKey(_ type: SyncType, _ id: String) -> LocalKey { "\(type.rawValue)/\(id)" }

/// The JSON of one row, kept as text and read only when needed: most rows did not change since the last sync.
public struct Doc: Sendable {
    public let text: String
    public init(text: String) { self.text = text }
    public init(_ json: Json) { text = json.canonical }
    public var json: Json { (try? Json(parsing: text)) ?? .null }
}

public struct Row: Sendable {
    public var type: SyncType
    public var id: String
    public var data: Doc
    public init(type: SyncType, id: String, data: Doc) { (self.type, self.id, self.data) = (type, id, data) }
}

/// What sync knows about one row. Lives beside the library, in the same database.
public struct Entry: Sendable {
    public var type: SyncType
    public var id: String
    /// Name on the server.
    public var name: String
    /// Its book, by edition, or its notebook.
    public var edition: String
    /// The sheet or notebook page it lies on.
    public var sheet: String?
    public var clock: Clock
    public var rev: Int
    public var at: String
    public var by: String
    public var deleted = false
    public var within: Within?
    /// Server version this row was last equal to or made from. 0: the server does not have it.
    public var version = 0
    /// Has something the server does not.
    public var dirty = false
    /// This revision may have reached the server, so a further edit needs a new one.
    public var sent = false
    /// Fingerprint of the row when sync last looked. A different one now means the reader edited it.
    public var print = ""
    /// A row that waits for its book, notebook, sheet or page, or for an app that can show it. In a deleted entry, what may
    /// still come back: details of a book, notebook, sheet or page, or a row that went `within` one of them.
    public var data: Doc?
    /// Books, notebooks, sheets and pages only: the last version shared with the server.
    public var base: Doc?

    public init(type: SyncType, id: String, name: String, edition: String, sheet: String?, clock: Clock, rev: Int, at: String, by: String) {
        self.type = type
        self.id = id
        self.name = name
        self.edition = edition
        self.sheet = sheet
        self.clock = clock
        self.rev = rev
        self.at = at
        self.by = by
    }

    /// Everything but `data` and `base`, as one line of JSON.
    public var meta: String {
        var out: [String: Json] = [
            "type": .string(type.rawValue), "id": .string(id), "name": .string(name), "edition": .string(edition), "clock": .object(clock.mapValues { .number(Double($0)) }),
            "rev": .number(Double(rev)), "at": .string(at), "by": .string(by), "deleted": .bool(deleted), "version": .number(Double(version)), "dirty": .bool(dirty),
            "sent": .bool(sent), "print": .string(print),
        ]
        if let sheet { out["sheet"] = .string(sheet) }
        if let within { out["within"] = within.json }
        return Json.object(out).canonical
    }
    public init?(meta: String, data: Doc?, base: Doc?) {
        func isTrue(_ j: Json?) -> Bool { if case .bool(true)? = j { true } else { false } }
        guard let m = try? Json(parsing: meta), let type = m["type"]?.string.flatMap(SyncType.init), let id = m["id"]?.string, let name = m["name"]?.string,
              let edition = m["edition"]?.string, let clock = m["clock"]?.fields, let rev = m["rev"]?.count, let at = m["at"]?.string, let by = m["by"]?.string
        else { return nil }
        self.init(type: type, id: id, name: name, edition: edition, sheet: m["sheet"]?.string, clock: clock.compactMapValues(\.count), rev: rev, at: at, by: by)
        deleted = isTrue(m["deleted"])
        within = Within(m["within"])
        version = m["version"]?.count ?? 0
        dirty = isTrue(m["dirty"])
        sent = isTrue(m["sent"])
        print = m["print"]?.string ?? ""
        self.data = data
        self.base = base
    }
}

public struct SyncState: Codable, Equatable, Sendable {
    public var on = true
    /// Which server this library belongs to. It outlives erasing the server, but not a new owner.
    public var server: String
    public var library: String
    /// Random, made on this device, never copied to another.
    public var device: String
    public var cursor = 0
    /// Records on the server this version of the app cannot read: name to version. They are never overwritten.
    public var unread: [String: Int] = [:]
    /// What this app could read when it filled `unread`.
    public var reader = ""
    public var lastSyncedAt: String?
    public init(server: String, library: String, device: String) { (self.server, self.library, self.device) = (server, library, device) }
}

public struct RowChange: Sendable {
    public var type: SyncType
    public var id: String
    /// nil removes the row.
    public var data: Doc?
    /// What sync saw there. When the row differs now, the reader was faster and nothing may be written.
    public var was: Doc?
    public init(type: SyncType, id: String, data: Doc?, was: Doc?) { (self.type, self.id, self.data, self.was) = (type, id, data, was) }
}

public struct SyncBatch: Sendable {
    /// Another server: clears all entries, deletions and the uploaded list first, then writes `entries`.
    public var startOver = false
    public var state: SyncState?
    public var entries: [(key: LocalKey, entry: Entry?)] = []
    public var rows: [RowChange] = []
    public var clearDeletions: [LocalKey] = []
    /// Names of files whose upload finished.
    public var uploaded: [String] = []
    /// Names that the server no longer has.
    public var notUploaded: [String] = []
    public init() {}
    public var isEmpty: Bool {
        !startOver && state == nil && entries.isEmpty && rows.isEmpty && clearDeletions.isEmpty && uploaded.isEmpty && notUploaded.isEmpty
    }
}

public struct Snapshot: Sendable {
    public var state: SyncState?
    public var entries: [LocalKey: Entry] = [:]
    public var rows: [Row] = []
    /// Rows the reader deleted, written by the app in the same transaction as the delete. For a book, a notebook, a sheet or a page, that
    /// alone is enough. A row that is only missing counts as lost and is fetched again; it is never deleted elsewhere.
    public var deletions: [LocalKey] = []
    public var uploaded: Set<String> = []
    public init() {}
}

/// The library as sync needs it.
public protocol LibraryStore: Sendable {
    /// Kinds this app has a place for. Others are kept beside the library, complete, until it has one.
    var kinds: [SyncType] { get }
    /// Changes when this app learns to show rows of a known kind that it could not show before.
    var shapes: String { get }
    /// Whether the app can read this row. If not, it waits beside the library too.
    func canShow(_ type: SyncType, _ data: Doc) -> Bool
    /// Only the state, without reading the library.
    func syncState() async throws -> SyncState?
    /// One consistent read. `only` limits rows and entries to some kinds.
    func load(only: Set<SyncType>?) async throws -> Snapshot
    /// All or nothing, durable, in one transaction. False, and nothing written, when a row differs from `was`, or when something that sync
    /// has not seen would go with a book or a sheet.
    func commit(_ batch: SyncBatch) async throws -> Bool
    /// Removes for good, as the reader's own delete, the notebooks whose time among the deleted ones is over. Call only after a complete sync.
    /// True when there was one.
    func removeOldNotebooks() async throws -> Bool
    /// Grows with every change that the reader makes, but not with those of `commit`.
    func changeCount() async -> Int
    /// The device name last given with `setDeviceMark`, unless the library was copied here from another device or came back from a backup.
    func deviceMark() -> String?
    func setDeviceMark(_ device: String) throws
}

/// Book files and pictures, by SHA-256.
public protocol FileStore: Sendable {
    func file(of edition: Edition) -> URL
    func file(of asset: SheetAsset) -> URL
    /// A place for a file on its way. The same name gives the same place until the app starts again.
    func incomingFile(_ name: String) -> URL
    /// Moves a checked file to where it belongs.
    func keep(_ file: URL, at target: URL) async throws
}
