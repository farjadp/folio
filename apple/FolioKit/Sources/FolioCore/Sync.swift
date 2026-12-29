import Foundation

// The Swift side of packages/core/src/sync.ts: sync contract, version 1. The order of the steps and the names are the same there, so
// that a change is easy to carry over. Shared cases: packages/core/fixtures/sync-v1.json. Reasons: docs/13-ACCOUNT-SYNC.md.

public let syncVersion = 1

/// Kinds of records that this code can merge. Whether the app has a table for one is a different question: see LibraryStore.kinds.
public enum SyncType: String, CaseIterable, Sendable {
    case book, position, bookmark, annotation, ink, sheet, sheetInk, sheetItem
    case notebook, notebookPage, notebookPlace, notebookInk, notebookItem

    /// Everything lives in a book or in a notebook.
    public var root: SyncType { rawValue.hasPrefix("notebook") ? .notebook : .book }
    /// The paper that ink and items lie on.
    public var paper: SyncType { root == .notebook ? .notebookPage : .sheet }
    /// Others live inside these. Deleted, they keep their details for a while, in case something unseen inside needs them back.
    public var holdsOthers: Bool { self == root || self == paper }
    public var isOnPaper: Bool { self == .sheetInk || self == .notebookInk || isItem }
    /// Text boxes, pictures and stickers.
    public var isItem: Bool { self == .sheetItem || self == .notebookItem }
    /// Where the reader is. Alone it brings nothing back.
    public var isPlace: Bool { self == .position || self == .notebookPlace }
    /// 0 a book or notebook, 1 a sheet or page, 2 the rest.
    public var level: Int { self == root ? 0 : self == paper ? 1 : 2 }
    var isByField: Bool { self == .book || self == .notebook || self == .notebookPage }

    /// The sheet or notebook page that a row lies on.
    public func sheet(of data: Json) -> String? { isOnPaper ? data["sheetId"]?.string : nil }
    /// The picture that a row shows. Its file travels apart from the records and can arrive later.
    public func asset(of data: Json) -> Json? { isItem ? data["asset"] : nil }
    /// The book, by its edition, or the notebook that a row belongs to.
    public func edition(of data: Json) -> String {
        let id = switch self {
        case .book: data["edition"]?["id"]
        case .notebook: data["id"]
        case .notebookPage, .notebookPlace: data["notebookId"]
        default: data["editionId"]
        }
        return id?.string ?? ""
    }
}

/// How many revisions of a record each device has made. Shows whether one version was made knowing the other.
public typealias Clock = [String: Int]

/// The delete that took a record along: `count` is the revision of that delete by the same author.
public struct Within: Equatable, Sendable {
    public var type: SyncType?
    /// As it came, so a kind from a newer Folio is kept.
    public var typeName: String
    public var id: String
    public var count: Int
    public init(type: SyncType, id: String, count: Int) { (self.type, typeName, self.id, self.count) = (type, type.rawValue, id, count) }
    init(typeName: String, id: String, count: Int) { (type, self.typeName, self.id, self.count) = (SyncType(rawValue: typeName), typeName, id, count) }

    public init?(_ json: Json?) {
        guard let type = json?["type"]?.string, let id = json?["id"]?.string, let count = json?["count"]?.count else { return nil }
        self.init(typeName: type, id: id, count: count)
    }
    public var json: Json { .object(["type": .string(typeName), "id": .string(id), "count": .number(Double(count))]) }
}

public struct SyncRecord: Sendable {
    public var type: SyncType
    public var id: String
    public var clock: Clock
    /// Logical revision: one more than the highest revision its author had seen.
    public var rev: Int
    /// Time of the edit, UTC with milliseconds. Decides only between concurrent versions of equal revision.
    public var at: String
    /// Device that made the edit.
    public var by: String
    public var deleted = false
    public var within: Within?
    /// nil in a tombstone, except that what holds others keeps its details until they are purged.
    public var data: Json?

    public init(type: SyncType, id: String, clock: Clock, rev: Int, at: String, by: String, deleted: Bool = false, within: Within? = nil, data: Json?) {
        self.type = type
        self.id = id
        self.clock = clock
        self.rev = rev
        self.at = at
        self.by = by
        self.deleted = deleted
        self.within = within
        self.data = data
    }

    public var json: Json {
        var out: [String: Json] = [
            "v": .number(Double(syncVersion)), "type": .string(type.rawValue), "id": .string(id), "clock": .object(clock.mapValues { .number(Double($0)) }),
            "rev": .number(Double(rev)), "at": .string(at), "by": .string(by), "data": data ?? .null,
        ]
        if deleted { out["deleted"] = .bool(true) }
        if let within { out["within"] = within.json }
        return .object(out)
    }
    public var canonical: String { json.canonical }

    /// What the reader would notice. Bookkeeping fields may differ between two equal edits.
    fileprivate var content: String {
        Json.array([.bool(deleted), (data ?? .object([:])).with("updatedAt", nil).with("revision", nil)]).canonical
    }
}

public enum SyncProblem: String, Error, Sendable {
    /// Leave the record alone and ask for an update.
    case newerVersion
    case damaged
}

// MARK: Clocks and edits

public enum ClockOrder: String, Sendable { case same, before, after, concurrent }
public func compareClocks(_ a: Clock, _ b: Clock) -> ClockOrder {
    var ahead = false, behind = false
    for device in Set(a.keys).union(b.keys) {
        let x = a[device] ?? 0, y = b[device] ?? 0
        if x > y { ahead = true }
        if x < y { behind = true }
    }
    return ahead ? (behind ? .concurrent : .after) : behind ? .before : .same
}

/// The next version of a record, made on this device. `data` nil deletes it.
public func editRecord(_ previous: SyncRecord?, _ type: SyncType, _ id: String, _ data: Json?, device: String, at: String) -> SyncRecord {
    var clock = previous?.clock ?? [:]
    clock[device, default: 0] += 1
    return SyncRecord(type: type, id: id, clock: clock, rev: (previous?.rev ?? 0) + 1, at: at, by: device, deleted: data == nil, data: data ?? (type.holdsOthers ? previous?.data : nil))
}

/// True when a comes later or both are equal. A total order, so every device picks the same version.
private func isLater(_ a: SyncRecord, _ b: SyncRecord) -> Bool {
    if a.rev != b.rev { return a.rev > b.rev }
    for (x, y) in [(a.at, b.at), (a.by, b.by), (a.canonical, b.canonical)] where !isSame(x, y) { return comesBefore(y, x) }
    return true
}

// MARK: Merging

public struct Merged: Sendable {
    public var record: SyncRecord
    /// New records that hold the versions that did not win. Their ids are the same on every device.
    public var copies: [SyncRecord] = []
}

public func conflictId(_ id: String, _ device: String, _ count: Int) -> String { "\(id)~\(device)~\(count)" }

private func conflictCopy(_ lost: SyncRecord) -> SyncRecord {
    let id = conflictId(lost.id, lost.by, lost.clock[lost.by] ?? 0)
    var data = (lost.data ?? .object([:])).with("id", .string(id))
    if lost.type == .sheet {
        // Folded and no margin, so no page of a book ever has two margins.
        data = data.with("kind", .string("sheet")).with("folded", .bool(true))
    } else if lost.type == .notebookPage {
        data = data.with("folded", .bool(false))
    } else if lost.type.isItem {
        data = data.with("y", .number((lost.data?["y"]?.number ?? 0) + (lost.data?["h"]?.number ?? 0)))
    } else {
        data = data.with("conflictOf", .string(lost.id))
    }
    var copy = lost
    copy.id = id
    copy.clock = [lost.by: 1]
    copy.rev = 1
    copy.data = data
    return copy
}

/// As String.trim() in JavaScript. Foundation's set of white space is another one.
func trimmed(_ s: String) -> String {
    func isSpace(_ u: UnicodeScalar) -> Bool {
        switch u.value {
        case 0x09 ... 0x0D, 0x20, 0xA0, 0xFEFF, 0x2028, 0x2029: true
        default: u.properties.generalCategory == .spaceSeparator
        }
    }
    let all = s.unicodeScalars
    guard let from = all.firstIndex(where: { !isSpace($0) }), let to = all.lastIndex(where: { !isSpace($0) }) else { return "" }
    return String(all[from ... to])
}

/// What the reader wrote on a sheet or in a text box. The emoji of a sticker does not count.
private func words(_ r: SyncRecord) -> String {
    guard r.type == .sheet || (r.type.isItem && r.data?["kind"]?.string == "text") else { return "" }
    return trimmed(r.data?["text"]?.string ?? "")
}
/// The reader's words on a notebook page.
private let typedFields = ["title", "text"]
private func typed(_ data: Json?, _ field: String) -> String { trimmed(data?[field]?.string ?? "") }

private func needsCopy(_ winner: SyncRecord, _ loser: SyncRecord, _ base: Json?) -> Bool {
    if winner.type == .notebookPage {
        return typedFields.contains { f in
            let lost = typed(loser.data, f)
            return !lost.isEmpty && !isSame(lost, typed(winner.data, f)) && !isSame(lost, typed(base, f))
        }
    }
    if winner.type == .sheet || winner.type.isItem { return !words(loser).isEmpty && !isSame(words(loser), words(winner)) }
    return winner.type == .annotation || winner.type == .bookmark
}

private func isEqual(_ a: Json?, _ b: Json?) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case (let a?, let b?): isSame(a.canonical, b.canonical)
    // In TypeScript a missing field reads as null here.
    case (let a?, nil), (nil, let a?): if case .null = a { true } else { false }
    }
}
/// A side that left a field as it was gives way. Where both changed it, the later edit wins.
private func mergeFields(_ winner: Json, _ loser: Json, _ base: Json) -> Json {
    let w = winner.fields ?? [:], l = loser.fields ?? [:]
    var out: [String: Json] = [:]
    for key in Set(w.keys).union(l.keys) { out[key] = isEqual(w[key], base[key]) ? l[key] : w[key] }
    let a = w["updatedAt"]?.string ?? "", b = l["updatedAt"]?.string ?? ""
    out["updatedAt"] = comesBefore(b, a) ? w["updatedAt"] : l["updatedAt"]
    return .object(out)
}
private func mergePage(_ winner: Json, _ loser: Json, _ base: Json?) -> Json {
    var out = base.map { mergeFields(winner, loser, $0) } ?? winner
    // Without words on one side, those of the other stay, unless it only kept what this side took away.
    for f in typedFields where typed(out, f).isEmpty && !typed(loser, f).isEmpty && !isSame(typed(loser, f), typed(base, f)) { out = out.with(f, loser[f]) }
    return out
}
private func mergeNotebook(_ winner: Json, _ loser: Json, _ base: Json?) -> Json {
    if let base { return mergeFields(winner, loser, base) }
    let isGone = { (d: Json) in !(d["deletedAt"]?.string ?? "").isEmpty }
    // Nobody can tell which side is newer in this. A notebook too many is better than one that goes after 30 days.
    return isGone(winner) && isGone(loser) ? winner : winner.with("deletedAt", nil)
}

/// The author of `one` had read the very edit that `other` holds, and then replaced or deleted it. That is no conflict.
private func hadRead(_ one: SyncRecord, _ other: SyncRecord) -> Bool { !one.type.isByField && (one.clock[other.by] ?? 0) >= (other.clock[other.by] ?? 0) }

/// Joins two versions of one record. Pure, the same for (a, b) and (b, a), and safe to repeat. The rules are listed in sync.ts.
public func mergeRecords(_ a: SyncRecord, _ b: SyncRecord, base: Json? = nil) throws -> Merged {
    guard a.type == b.type, isSame(a.id, b.id) else { throw SyncProblem.damaged }
    let order = compareClocks(a.clock, b.clock)
    if order == .after { return Merged(record: a) }
    if order == .before { return Merged(record: b) }
    var (winner, loser) = isLater(a, b) ? (a, b) : (b, a)
    let winnerRead = order == .concurrent && hadRead(winner, loser), loserRead = order == .concurrent && hadRead(loser, winner)
    if loserRead, !winnerRead {
        swap(&winner, &loser)
    } else if winner.deleted, !loser.deleted, winnerRead == loserRead {
        swap(&winner, &loser)
    } else if !winnerRead, !winner.deleted, !loser.deleted, words(winner).isEmpty, !words(loser).isEmpty {
        swap(&winner, &loser)
    }
    var record = winner
    record.clock = a.clock.merging(b.clock, uniquingKeysWith: max)
    record.rev = max(a.rev, b.rev)
    if winnerRead || loserRead || winner.deleted || loser.deleted || isSame(a.content, b.content) { return Merged(record: record) }
    guard let w = winner.data, let l = loser.data else { return Merged(record: record) }
    switch a.type {
    case .book: if let base { record.data = mergeFields(w, l, base) }
    case .notebook: record.data = mergeNotebook(w, l, base)
    case .notebookPage: record.data = mergePage(w, l, base)
    default: break
    }
    return Merged(record: record, copies: needsCopy(record, loser, base) ? [conflictCopy(loser)] : [])
}

// MARK: Two copies of one book

/// Moves a row to another copy of the same file, when two devices imported it separately. The id changes too for a reading position and
/// for a margin, because both are named after the edition.
public func moveToEdition(_ type: SyncType, _ data: Json, _ editionId: String) -> (id: String, data: Json) {
    let old = "margin~\(data["editionId"]?.string ?? "")~"
    func renamed(_ id: String) -> String {
        let page = id.dropFirst(old.count)
        return id.hasPrefix(old) && !page.isEmpty && page.utf8.allSatisfy { (0x30 ... 0x39).contains($0) } ? "margin~\(editionId)~\(page)" : id
    }
    var out = data.with("editionId", .string(editionId))
    for key in ["locator", "anchor"] { if let place = data[key], place.fields != nil { out = out.with(key, place.with("editionId", .string(editionId))) } }
    if type == .sheet, let id = data["id"]?.string { out = out.with("id", .string(renamed(id))) }
    if let sheet = data["sheetId"]?.string { out = out.with("sheetId", .string(renamed(sheet))) }
    return (type == .position ? editionId : out["id"]?.string ?? "", out)
}

// MARK: Reading a record

func isChecksum(_ s: String?) -> Bool { s.map { $0.utf8.count == 64 && $0.utf8.allSatisfy { (0x30 ... 0x39).contains($0) || (0x61 ... 0x66).contains($0) } } ?? false }
/// "2026-12-28T08:00:00.000Z" and nothing else.
public func isExactTime(_ s: String) -> Bool {
    let shape = Array("dddd-dd-ddTdd:dd:dd.dddZ".utf8), all = Array(s.utf8)
    return all.count == shape.count && zip(all, shape).allSatisfy { $1 == 0x64 ? (0x30 ... 0x39).contains($0) : $0 == $1 }
}

/// Checks everything that merging and storing rely on.
public func parseSyncRecord(_ json: String) throws -> SyncRecord {
    guard let r = try? Json(parsing: json), r.fields != nil, let v = r["v"]?.count else { throw SyncProblem.damaged }
    guard v <= syncVersion else { throw SyncProblem.newerVersion }
    guard let name = r["type"]?.string else { throw SyncProblem.damaged }
    guard let type = SyncType(rawValue: name) else { throw SyncProblem.newerVersion }
    var clock: Clock = [:]
    for (device, n) in r["clock"]?.fields ?? [:] {
        guard let n = n.count else { throw SyncProblem.damaged }
        clock[device] = n
    }
    guard let id = r["id"]?.string, !id.isEmpty, let by = r["by"]?.string, clock[by] != nil, let rev = r["rev"]?.count else { throw SyncProblem.damaged }
    guard let at = r["at"]?.string, isExactTime(at) else { throw SyncProblem.damaged }
    var deleted = false
    if let said = r["deleted"] {
        guard case .bool(true) = said else { throw SyncProblem.damaged }
        deleted = true
    }
    let within = Within(r["within"])
    if r["within"] != nil, !deleted || within == nil { throw SyncProblem.damaged }
    var data: Json?
    switch r["data"] {
    case .null?: guard deleted else { throw SyncProblem.damaged }
    case let found?:
        guard fits(type, id, found), !deleted || type.holdsOthers else { throw SyncProblem.damaged }
        data = found
    case nil: throw SyncProblem.damaged
    }
    return SyncRecord(type: type, id: id, clock: clock, rev: rev, at: at, by: by, deleted: deleted, within: within, data: data)
}

private func fits(_ type: SyncType, _ id: String, _ data: Json) -> Bool {
    guard data.fields != nil else { return false }
    func has(_ key: String, _ value: String) -> Bool { data[key]?.string.map { isSame($0, value) } ?? false }
    func isText(_ key: String) -> Bool { data[key]?.string != nil }
    func isNumber(_ key: String) -> Bool { data[key]?.number != nil }
    func isObject(_ key: String) -> Bool { data[key]?.fields != nil }
    func isAbsentOrText(_ key: String) -> Bool { data[key] == nil || isText(key) }
    if type == .position { return has("editionId", id) && isObject("locator") }
    if type == .notebookPlace { return has("notebookId", id) && isText("pageId") }
    guard has("id", id) else { return false }
    switch type {
    case .notebook: return isText("title") && isNumber("order") && isAbsentOrText("deletedAt")
    case .notebookPage: return isText("notebookId") && isText("text") && isNumber("order") && isAbsentOrText("title")
    case .book: return data["edition"]?["id"]?.string != nil && isChecksum(data["edition"]?["sha256"]?.string)
    default: break
    }
    guard isText("editionId") else { return false }
    switch type {
    case .ink: return data["points"]?.list != nil
    case .sheetInk, .notebookInk: return data["points"]?.list != nil && isText("sheetId")
    case .sheetItem, .notebookItem: return isText("sheetId") && itemFits(data)
    case .sheet: return isObject("anchor") && isText("kind") && isText("text")
    default: return isObject("locator")
    }
}
private func itemFits(_ item: Json) -> Bool {
    guard let kind = item["kind"]?.string, ["x", "y", "w", "h", "rotation", "order"].allSatisfy({ item[$0]?.number != nil }) else { return false }
    if let text = item["text"], text.string == nil { return false }
    guard let asset = item["asset"] else { return kind != "image" }
    // The checksum becomes the name of a file.
    return isChecksum(asset["sha256"]?.string) && asset["sizeBytes"]?.count != nil && asset["type"]?.string != nil
}
