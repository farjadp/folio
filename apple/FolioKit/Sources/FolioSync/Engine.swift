import CryptoKit
import FolioCore
import Foundation

// The Swift side of packages/sync/src/engine.ts, in the same order and with the same names. A fix there belongs here too.

private let maxBody = 1_500_000
private let pushCount = 200
/// Small enough for the 10 ms of computing that a request may use on the free plan.
private let pushBytes = 500_000
let trashDays = 30.0
let day = 86_400.0

/// Not for secrecy: only tells whether a row changed.
func fingerprint(_ data: Doc) -> String { Data(SHA256.hash(data: Data(data.text.utf8)).prefix(12)).base64EncodedString() }

private func typeOf(_ k: LocalKey) -> SyncType { SyncType(rawValue: String(k.prefix { $0 != "/" }))! }

/// The library as sync sees it, plus the changes not yet written.
private final class Work {
    private(set) var rows: [LocalKey: Doc] = [:]
    private(set) var entries: [LocalKey: Entry]
    private(set) var deletions: Set<LocalKey>
    private(set) var state: SyncState
    private let store: LibraryStore
    private var original: [LocalKey: Doc] = [:]
    private var changedRows: Set<LocalKey> = []
    private var changedEntries: Set<LocalKey> = []
    private var stateChanged = false
    private var cleared: [LocalKey] = []
    private var byEdition: [String: Set<LocalKey>] = [:]
    private var bySheet: [String: Set<LocalKey>] = [:]
    private var live: [String: Set<LocalKey>] = [:]

    init(_ s: Snapshot, _ state: SyncState, _ store: LibraryStore) {
        self.state = state
        self.store = store
        entries = s.entries
        deletions = Set(s.deletions)
        for r in s.rows {
            let k = localKey(r.type, r.id)
            rows[k] = r.data
            countLive(k, r.type, r.data, true)
        }
        original = rows
        for (k, e) in entries { index(k, e) }
    }
    private func index(_ k: LocalKey, _ e: Entry) {
        byEdition[root(e.type, e.edition), default: []].insert(k)
        if let sheet = e.sheet { bySheet[paper(e.type, sheet), default: []].insert(k) }
    }
    private func root(_ type: SyncType, _ edition: String) -> String { "\(type.root.rawValue)/\(edition)" }
    private func paper(_ type: SyncType, _ sheet: String) -> String { localKey(type.paper, sheet) }
    private func countLive(_ k: LocalKey, _ type: SyncType, _ data: Doc, _ comes: Bool) {
        guard type.level == 0 else { return }
        let name = root(type, type.edition(of: data.json))
        if comes { live[name, default: []].insert(k) } else { live[name]?.remove(k) }
    }
    /// Of any row: whether its book or notebook is here.
    func isLive(_ type: SyncType, _ edition: String) -> Bool { !(live[root(type, edition)] ?? []).isEmpty }
    /// Everything in the same book or notebook, itself included.
    func ofEdition(_ type: SyncType, _ edition: String) -> Set<LocalKey> { byEdition[root(type, edition)] ?? [] }
    func ofSheet(_ type: SyncType, _ sheet: String) -> Set<LocalKey> { bySheet[paper(type, sheet)] ?? [] }
    /// What the reader deleted and took this row with it: a book, notebook, sheet or page.
    func deletedAround(_ e: Entry) -> LocalKey? {
        let root = isLive(e.type, e.edition) ? nil : ofEdition(e.type, e.edition).first { typeOf($0).level == 0 && deletions.contains($0) }
        guard root == nil, let sheet = e.sheet else { return root }
        let paper = paper(e.type, sheet)
        return deletions.contains(paper) ? paper : nil
    }
    /// Whether a living row can be in the library: its book and its sheet are there, and this app can show such rows.
    func hasPlace(_ k: LocalKey, _ e: Entry, _ data: Doc) -> Bool {
        guard store.kinds.contains(e.type) else { return false }
        if e.type.level == 0 {
            // Two books can never share an edition. If a confused device ever sends that, the first one stays.
            if ofEdition(e.type, e.edition).contains(where: { $0 != k && typeOf($0).level == 0 }) { return false }
        } else if !isLive(e.type, e.edition) || !(e.sheet.map { rows[paper(e.type, $0)] != nil } ?? true) {
            return false
        }
        return rows[k].map { isSame($0.text, data.text) } ?? false || store.canShow(e.type, data)
    }

    func setState(_ change: (inout SyncState) -> Void) {
        change(&state)
        stateChanged = true
    }
    func setEntry(_ k: LocalKey, _ e: Entry?) {
        if let old = entries[k] {
            byEdition[root(old.type, old.edition)]?.remove(k)
            if let sheet = old.sheet { bySheet[paper(old.type, sheet)]?.remove(k) }
        }
        entries[k] = e
        if let e { index(k, e) }
        changedEntries.insert(k)
    }
    func setRow(_ k: LocalKey, _ data: Doc?) {
        if let old = rows[k] { countLive(k, typeOf(k), old, false) }
        rows[k] = data
        if let data { countLive(k, typeOf(k), data, true) }
        changedRows.insert(k)
    }
    func clearDeletions() {
        cleared += deletions
        deletions = []
    }

    /// False: the reader changed one of these rows meanwhile. Load again and repeat.
    func commit() async throws -> Bool {
        var batch = SyncBatch()
        for k in changedRows {
            let was = original[k], data = rows[k]
            // Compared as text: the row must end up exactly as it was fingerprinted.
            if was.map({ w in data.map { isSame(w.text, $0.text) } ?? false }) ?? (data == nil) { continue }
            let type = typeOf(k)
            batch.rows.append(RowChange(type: type, id: String(k.dropFirst(type.rawValue.count + 1)), data: data, was: was))
        }
        batch.rows.sort { $0.type.level < $1.type.level }
        batch.entries = changedEntries.map { ($0, entries[$0]) }
        batch.state = stateChanged ? state : nil
        batch.clearDeletions = cleared
        if batch.isEmpty { return true }
        guard try await store.commit(batch) else { return false }
        for r in batch.rows { original[localKey(r.type, r.id)] = r.data }
        changedRows = []
        changedEntries = []
        stateChanged = false
        cleared = []
        return true
    }
}

/// For a library that moves to another server: the rows that only wait beside it, for their book or for an app that can show them. They may be
/// nowhere else, so they are offered there like the rows of the library itself. Not those that the reader deleted, alone or with their book.
func waitingRows(_ snapshot: Snapshot, _ state: SyncState, _ store: LibraryStore, _ keys: LibraryKeys, _ device: String) -> [(LocalKey, Entry?)] {
    let work = Work(snapshot, state, store)
    return work.entries.compactMap { k, e in
        guard !e.deleted, let data = e.data, work.rows[k] == nil, !work.deletions.contains(k), work.deletedAround(e) == nil else { return nil }
        var next = Entry(type: e.type, id: e.id, name: keys.name(ofRecord: e.type.rawValue, e.id), edition: e.edition, sheet: e.sheet, clock: [device: 1], rev: 1, at: e.at, by: device)
        (next.dirty, next.data) = (true, data)
        return (k, next)
    }
}

struct Report: Equatable, Sendable {
    var pulled = 0
    var pushed = 0
    /// Conflict copies made on this device in this run.
    var copies = 0
    /// Still to send.
    var pending = 0
    /// On the server, but this version of the app cannot read them.
    var unread = 0
    /// Rows above the size limit. They stay on this device.
    var tooLarge = 0
}

/// Brings the library on this device and the sealed records on the server to the same state. One run at a time.
struct SyncEngine: Sendable {
    let store: LibraryStore
    let remote: RecordRemote
    var now: @Sendable () -> Date = { Date() }

    private var reader: String { "\(syncVersion).\(sealVersion):\(SyncType.allCases.map(\.rawValue).joined(separator: ",")):\(store.kinds.map(\.rawValue).joined(separator: ",")):\(store.shapes)" }
    private func time() -> String { isoStamp(now()) }

    func sync(_ info: LibraryInfo, _ keys: LibraryKeys) async throws -> Report {
        var report = Report()
        // Each round starts from what is on disk. More than one is needed when the reader or another device was faster.
        for round in 0 ..< 10 {
            let snapshot = try await store.load(only: nil)
            guard let state = snapshot.state else { throw RemoteError(.failed, "sync is off") }
            let work = Work(snapshot, state, store)
            var done = try await prepare(work, info, keys, firstRound: round == 0)
            if done { done = try await pull(work, info, keys, &report) }
            if done { done = try await push(work, info, keys, &report) }
            report.pending = work.entries.values.count { $0.dirty }
            report.unread = work.state.unread.count
            if !done { continue }
            work.setState { $0.lastSyncedAt = time() }
            _ = try await work.commit()
            break
        }
        return report
    }

    /// How many rows still have to go, without asking the server. It changes nothing.
    func waiting() async throws -> Int {
        let snapshot = try await store.load(only: nil)
        guard let state = snapshot.state else { return 0 }
        let work = Work(snapshot, state, store)
        let changed = work.rows.count { k, data in
            guard let e = work.entries[k] else { return true }
            return e.dirty || e.deleted || e.print != fingerprint(data)
        }
        return changed + work.entries.count { k, e in work.rows[k] == nil && (e.dirty || !e.deleted && work.deletions.contains(k)) }
    }

    /// Notes what changed on this device since the last run, also while signed out.
    private func prepare(_ work: Work, _ info: LibraryInfo, _ keys: LibraryKeys, firstRound: Bool) async throws -> Bool {
        // Later rounds have moved past `info` themselves.
        if firstRound, work.state.library != info.library || info.version < work.state.cursor {
            // The cloud library was replaced or went back in time. What is here is complete, so offer all of it again.
            for (k, var e) in work.entries {
                e.base = nil
                e.name = keys.name(ofRecord: e.type.rawValue, e.id)
                (e.version, e.dirty, e.sent) = (0, true, true)
                work.setEntry(k, e)
            }
            work.setState { ($0.library, $0.cursor, $0.unread, $0.reader) = (info.library, 0, [:], reader) }
        }
        if work.state.reader != reader {
            // An updated app may read what the old one could not.
            let first = work.state.unread.values.min()
            work.setState {
                ($0.reader, $0.unread) = (reader, [:])
                if let first { $0.cursor = min($0.cursor, first - 1) }
            }
            settle(work, work.entries.keys)
        }

        var opened: [Entry] = []
        for (k, data) in work.rows {
            let e = work.entries[k], print = fingerprint(data)
            if let e, !e.deleted, e.print == print { continue }
            let type = typeOf(k), id = String(k.dropFirst(type.rawValue.count + 1)), json = data.json
            let at = (json["updatedAt"] ?? json["createdAt"])?.string.flatMap(parseStamp).map(isoStamp) ?? time()
            // Edits nobody has seen yet are one revision, so a long offline session does not outrank a short one.
            if var e, !e.deleted, e.dirty, !e.sent {
                (e.data, e.print, e.at, e.edition, e.sheet) = (nil, print, at, type.edition(of: json), type.sheet(of: json))
                work.setEntry(k, e)
                continue
            }
            let r = editRecord(e.map { record($0, nil) }, type, id, json, device: work.state.device, at: at)
            var next = entry(r, e?.name ?? keys.name(ofRecord: type.rawValue, id), type.edition(of: json), type.sheet(of: json))
            (next.version, next.dirty, next.print, next.base) = (e?.version ?? 0, true, print, e?.base)
            work.setEntry(k, next)
            if type.holdsOthers, e?.deleted ?? true { opened.append(next) }
        }
        // The reader took a delete back. What came from elsewhere meanwhile was waiting for that.
        for e in opened { settleIn(work, e) }
        // Asked before anything goes, and a book before what was in it, so that the rest can name the delete that took it.
        let missing = work.entries.filter { !$1.deleted && work.rows[$0] == nil }.sorted { $0.value.type.level < $1.value.type.level }
        let around = missing.map { work.deletedAround($0.value) }
        for ((k, e), cause) in zip(missing, around) {
            if work.deletions.contains(k) {
                remove(work, k, e)
            } else if let cause {
                remove(work, k, e, cause: work.entries[cause])
            } else if e.data == nil {
                // Gone without the reader's wish. Forget it here, so that it comes back from the server.
                work.setEntry(k, nil)
                work.setState { $0.cursor = 0 }
            }
        }
        work.clearDeletions()
        return try await work.commit()
    }
    private func remove(_ work: Work, _ k: LocalKey, _ e: Entry, cause: Entry? = nil) {
        if e.version == 0, !e.sent { return work.setEntry(k, nil) } // Nobody else ever saw it.
        let device = work.state.device
        var r = editRecord(record(e, e.base?.json), e.type, e.id, nil, device: device, at: time())
        if let cause, cause.deleted, let count = cause.clock[device] { r.within = Within(type: cause.type, id: cause.id, count: count) }
        var next = entry(r, e.name, e.edition, e.sheet)
        (next.version, next.dirty, next.data, next.base) = (e.version, true, r.data.map { Doc($0) }, e.base)
        work.setEntry(k, next)
    }

    private func record(_ e: Entry, _ data: Json?) -> SyncRecord {
        let kept = e.deleted && !e.type.holdsOthers ? nil : data ?? e.data?.json
        return SyncRecord(type: e.type, id: e.id, clock: e.clock, rev: e.rev, at: e.at, by: e.by, deleted: e.deleted, within: e.within, data: kept)
    }
    private func entry(_ r: SyncRecord, _ name: String, _ edition: String, _ sheet: String?) -> Entry {
        var e = Entry(type: r.type, id: r.id, name: name, edition: edition, sheet: sheet, clock: r.clock, rev: r.rev, at: r.at, by: r.by)
        (e.deleted, e.within) = (r.deleted, r.within)
        return e
    }

    private func pull(_ work: Work, _ info: LibraryInfo, _ keys: LibraryKeys, _ report: inout Report) async throws -> Bool {
        while true {
            let page = try await remote.pull(info.library, after: work.state.cursor)
            var unread = work.state.unread
            for item in page.items {
                guard let json = try? keys.open(item.body, as: item.key), let r = try? parseSyncRecord(json), keys.name(ofRecord: r.type.rawValue, r.id) == item.key else {
                    unread[item.key] = item.version
                    continue
                }
                unread[item.key] = nil
                if receive(work, keys, r, item.key, item.version, &report) {
                    report.pulled += 1
                    if !r.deleted, r.type.root == .notebook { writtenElsewhere(work, r) }
                }
            }
            if let last = page.items.last?.version { work.setState { ($0.cursor, $0.unread) = (last, unread) } }
            let complete = page.more || revive(work)
            guard try await work.commit(), complete else { return false }
            if !page.more { return true }
        }
    }

    private struct Meta {
        var name: String
        var version: Int
        var dirty: Bool
        var sent: Bool
        var base: Doc?
    }

    private func receive(_ work: Work, _ keys: LibraryKeys, _ r: SyncRecord, _ name: String, _ version: Int, _ report: inout Report) -> Bool {
        let k = localKey(r.type, r.id)
        let base = r.type.holdsOthers && !r.deleted ? r.data.map { Doc($0) } : nil
        guard let e = work.entries[k] else {
            let twin = r.type == .book && !r.deleted ? twin(work, r) : nil
            let moved = twin.map { takeApart(work, $0) } ?? []
            place(work, k, r, Meta(name: name, version: version, dirty: false, sent: true, base: base))
            for m in moved {
                let (id, data) = moveToEdition(m.type, m.data, r.type.edition(of: r.data!))
                let mk = localKey(m.type, id), known = work.entries[mk]
                if m.type == .sheet, let known, !known.deleted, let there = work.rows[mk]?.json ?? known.data?.json {
                    // Both copies of the book had a margin at this page: one margin, with the words of both.
                    let text = Margin.join(there["text"]?.string ?? "", data["text"]?.string ?? "")
                    let joined = editRecord(record(known, there), .sheet, id, there.with("text", .string(text)), device: work.state.device, at: time())
                    place(work, mk, joined, Meta(name: known.name, version: known.version, dirty: true, sent: false, base: known.base))
                    continue
                }
                let mine = editRecord(nil, m.type, id, data, device: work.state.device, at: m.at)
                let merged = known.flatMap { try? mergeRecords(record($0, work.rows[mk]?.json), mine).record } ?? mine
                place(work, mk, merged, Meta(name: keys.name(ofRecord: m.type.rawValue, id), version: known?.version ?? 0, dirty: true, sent: known != nil))
            }
            return true
        }
        guard e.version < version else { return false }
        var local = record(e, work.rows[k]?.json), isBack = false
        // Another device brought this back from what it had. What this one has may be newer, so both are compared.
        if e.deleted, !r.deleted, let within = e.within, e.data != nil, !(within.type.flatMap { work.entries[localKey($0, within.id)] }?.deleted ?? false) {
            (local, isBack) = (back(work, e), true)
        }
        // Same type and id, so it cannot throw.
        guard let (merged, copies) = (try? mergeRecords(local, r, base: e.base?.json)).map({ ($0.record, $0.copies) }) else { return false }
        let leaves = inBin(merged) && !inBin(local) && writtenUnsent(work, merged.id)
        let record = leaves ? outOfBin(work, merged) : merged
        let text = record.canonical
        // Not sent only when this device's own unsent version stands as it is.
        let isMine = !isBack && isSame(text, local.canonical)
        place(work, k, record, Meta(name: name, version: version, dirty: !isSame(text, r.canonical), sent: isMine ? e.sent : true, base: base))
        for c in copies {
            let ck = localKey(c.type, c.id)
            if work.entries[ck] != nil { continue }
            place(work, ck, c, Meta(name: keys.name(ofRecord: c.type.rawValue, c.id), version: 0, dirty: true, sent: true))
            report.copies += 1
        }
        return true
    }

    /// Deleted by the reader, but kept for 30 days.
    private func inBin(_ r: SyncRecord) -> Bool { r.type == .notebook && !r.deleted && !(r.data?["deletedAt"]?.string ?? "").isEmpty }
    private func outOfBin(_ work: Work, _ r: SyncRecord) -> SyncRecord {
        let at = time()
        return editRecord(r, .notebook, r.id, r.data?.with("deletedAt", nil).with("updatedAt", .string(at)), device: work.state.device, at: at)
    }
    /// Something here that the device which deleted the notebook had not seen.
    private func writtenUnsent(_ work: Work, _ notebook: String) -> Bool {
        work.ofEdition(.notebook, notebook).contains { k in
            let e = work.entries[k]!
            return e.type.level > 0 && e.dirty && !e.deleted && !e.type.isPlace
        }
    }
    /// The other way round: deleted here, not sent yet, and now a page or ink arrives that this device had not seen.
    private func writtenElsewhere(_ work: Work, _ what: SyncRecord) {
        guard what.type.level > 0, !what.type.isPlace, let data = what.data else { return }
        let k = localKey(.notebook, what.type.edition(of: data))
        guard let e = work.entries[k], e.dirty, !e.deleted, let base = e.base, (base.json["deletedAt"]?.string ?? "").isEmpty else { return }
        let r = record(e, work.rows[k]?.json)
        guard inBin(r) else { return }
        place(work, k, outOfBin(work, r), Meta(name: e.name, version: e.version, dirty: true, sent: false, base: base))
    }
    /// The next version of a deleted record, with what this device still has of it. A notebook does not return into the bin.
    private func back(_ work: Work, _ e: Entry) -> SyncRecord {
        var r = editRecord(record(e, nil), e.type, e.id, e.data?.json, device: work.state.device, at: time())
        if inBin(r) { r.data = r.data?.with("deletedAt", nil) }
        return r
    }

    /// The same file, imported here on its own and never uploaded. Returns its edition.
    private func twin(_ work: Work, _ book: SyncRecord) -> String? {
        let edition = book.data!["edition"]!
        for (k, data) in work.rows where typeOf(k) == .book {
            guard let e = work.entries[k], e.version == 0, !e.sent, e.edition != edition["id"]?.string else { continue }
            if data.json["edition"]?["sha256"]?.string == edition["sha256"]?.string { return e.edition }
        }
        return nil
    }
    /// Removes the local copy of a book and returns its rows, to put them into the other copy.
    private func takeApart(_ work: Work, _ edition: String) -> [(type: SyncType, at: String, data: Json)] {
        var rows: [(type: SyncType, at: String, data: Json)] = []
        for k in work.ofEdition(.book, edition) {
            let e = work.entries[k]!
            if e.type != .book, let data = work.rows[k] ?? (e.deleted ? nil : e.data) { rows.append((e.type, e.at, data.json)) }
            work.setRow(k, nil)
            work.setEntry(k, nil)
        }
        // A sheet goes before the strokes on it.
        return rows.sorted { $0.type.level < $1.type.level }
    }

    /// Writes a record where it belongs: the library, or aside until its book and sheet are here.
    private func place(_ work: Work, _ k: LocalKey, _ r: SyncRecord, _ meta: Meta) {
        let old = work.entries[k], had = work.rows[k]
        var e = entry(r, meta.name, r.data.map(r.type.edition) ?? old?.edition ?? "", r.data.map(r.type.sheet) ?? old?.sheet)
        (e.version, e.dirty, e.sent, e.base) = (meta.version, meta.dirty, meta.sent, meta.base)
        let data = r.data.map { Doc($0) }
        let show = !r.deleted && data.map { work.hasPlace(k, e, $0) } ?? false
        if show {
            e.print = fingerprint(data!)
        } else if let data {
            e.data = data
        } else if r.type.holdsOthers || r.within != nil {
            // The server no longer has the details, but this device still does, in case something here needs them back.
            e.data = had ?? (old?.deleted ?? false && r.within == nil ? nil : old?.data)
        }
        work.setRow(k, show ? data : nil)
        work.setEntry(k, e)
        settleIn(work, e)
    }
    /// After a book, notebook, sheet or page came or went: what is inside follows.
    private func settleIn(_ work: Work, _ e: Entry) {
        if e.type.level == 0 { settle(work, work.ofEdition(e.type, e.edition)) }
        if e.type.level == 1 { settle(work, work.ofSheet(e.type, e.id)) }
    }
    private func settle(_ work: Work, _ inside: some Sequence<LocalKey>) {
        for k in inside.sorted(by: { typeOf($0).level < typeOf($1).level }) {
            guard var e = work.entries[k], !e.deleted, let data = work.rows[k] ?? e.data else { continue }
            let isHere = work.rows[k] != nil, show = work.hasPlace(k, e, data)
            if show, !isHere {
                (e.data, e.print) = (nil, fingerprint(data))
                work.setRow(k, data)
                work.setEntry(k, e)
            } else if !show, isHere {
                (e.data, e.print) = (data, "")
                work.setRow(k, nil)
                work.setEntry(k, e)
            }
        }
    }

    /// Someone deleted a book, notebook, sheet or page without knowing of something in it, or of an edit to it. It returns whole, with
    /// everything that went with it. False: some of that is only on the server, so another round is needed.
    private func revive(_ work: Work) -> Bool {
        func bring(_ k: LocalKey, _ e: Entry) { place(work, k, back(work, e), Meta(name: e.name, version: e.version, dirty: true, sent: false, base: e.base)) }
        for upper in [1, 0] {
            for (k, e) in work.entries where e.type.level == upper && e.deleted && e.data != nil {
                if upper == 0, work.isLive(e.type, e.edition) { continue }
                let inside = upper == 0 ? work.ofEdition(e.type, e.edition) : work.ofSheet(e.type, e.id)
                let unseen = inside.contains { c in
                    let child = work.entries[c]!
                    return child.type.level > 0 && !child.type.isPlace && !child.deleted && child.data != nil
                }
                if unseen { bring(k, e) }
            }
        }
        var complete = true
        for (k, var e) in work.entries.filter({ $1.deleted && $1.within != nil }).sorted(by: { $0.value.type.level < $1.value.type.level }) {
            let within = e.within!
            // Its own delete may still be on the way. Until then nothing is decided.
            guard let cause = within.type.flatMap({ work.entries[localKey($0, within.id)] }), (cause.clock[e.by] ?? 0) >= within.count else { continue }
            if cause.deleted {
                if e.data == nil || e.type.holdsOthers { continue }
                e.data = nil
                work.setEntry(k, e)
            } else if e.dirty, e.by == work.state.device {
                // This device deleted it, and the server was not told yet. There it is complete; what is left here may be older.
                work.setEntry(k, nil)
                work.setState { $0.cursor = 0 }
                complete = false
            } else if e.data != nil {
                bring(k, e)
            }
        }
        return complete
    }

    private func push(_ work: Work, _ info: LibraryInfo, _ keys: LibraryKeys, _ report: inout Report) async throws -> Bool {
        // After the trash time, a deleted book, notebook, sheet or page loses its details too.
        for (k, e) in work.entries where e.type.holdsOthers && e.deleted && e.data != nil {
            guard let at = parseStamp(e.at), now().timeIntervalSince(at) >= trashDays * day else { continue }
            var bare = record(e, nil)
            bare.data = nil
            var next = entry(editRecord(bare, e.type, e.id, nil, device: work.state.device, at: time()), e.name, e.edition, e.sheet)
            (next.version, next.dirty) = (e.version, true)
            work.setEntry(k, next)
        }
        // A book goes before its sheets, and those before the rest. When deleting, the other way round: a missing book with living notes
        // means a conflict.
        func rank(_ e: Entry) -> Int { e.deleted ? 5 - e.type.level : e.type.level }
        let queue = work.entries.filter { $1.dirty && work.state.unread[$1.name] == nil }.sorted { rank($0.value) < rank($1.value) }.map(\.key)
        report.tooLarge = 0
        var settled = true, i = 0
        while i < queue.count {
            var part: [(k: LocalKey, data: Doc?, change: Change)] = [], size = 0
            while i < queue.count, part.count < pushCount {
                let k = queue[i]
                var e = work.entries[k]!
                let r = record(e, work.rows[k]?.json)
                let body = try keys.seal(r.canonical, as: e.name), bytes = body.utf8.count
                if bytes > maxBody {
                    report.tooLarge += 1
                    i += 1
                    continue
                }
                if !part.isEmpty, size + bytes > pushBytes { break }
                size += bytes
                part.append((k, r.data.map { Doc($0) }, Change(key: e.name, base: e.version, body: body)))
                // Written down before it leaves: after a lost answer, the next edit must not reuse this revision.
                if !e.sent {
                    e.sent = true
                    work.setEntry(k, e)
                }
                i += 1
            }
            if part.isEmpty { continue }
            guard try await work.commit() else { return false }
            let results = Dictionary(try await remote.push(info.library, part.map(\.change)).map { ($0.key, $0) }, uniquingKeysWith: { $1 })
            var next = work.state.cursor
            for (k, data, change) in part {
                var e = work.entries[k]!
                if let result = results[change.key], result.ok {
                    report.pushed += 1
                    if result.version == next + 1 { next += 1 }
                    (e.version, e.dirty) = (result.version, false)
                    if e.type.holdsOthers, !e.deleted { e.base = data }
                    work.setEntry(k, e)
                } else {
                    settled = false
                    if results[change.key]?.version == 0 {
                        e.version = 0
                        work.setEntry(k, e)
                    }
                }
            }
            // When nobody else wrote in between, there is no need to download our own changes.
            if next > work.state.cursor { work.setState { $0.cursor = next } }
            guard try await work.commit() else { return false }
        }
        return settled
    }
}
