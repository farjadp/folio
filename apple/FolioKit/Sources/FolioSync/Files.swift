import CryptoKit
import FolioCore
import Foundation

/// 0...1 of one file.
public typealias Progress = @Sendable (Double) -> Void

private func isFullDisk(_ e: Error) -> Bool { (e as? CocoaError)?.code == .fileWriteOutOfSpace || ((e as NSError).domain == NSPOSIXErrorDomain && (e as NSError).code == Int(ENOSPC)) }

/// Fetches a sealed file part by part into `target`, so that a large book never lies in memory. Parts from an earlier try are used again.
/// Throws, and leaves nothing behind, unless the whole is exactly the original.
func openFile(_ keys: LibraryKeys, _ name: String, sha256: String, sizeBytes: Int, into target: URL, progress: Progress? = nil, get: (Int) async throws -> Data) async throws {
    let parts = partCount(sizeBytes), files = FileManager.default
    var hash = SHA256(), done = 0
    if !files.fileExists(atPath: target.path) { files.createFile(atPath: target.path, contents: nil) }
    let file: FileHandle
    do { file = try FileHandle(forUpdating: target) } catch { throw RemoteError(.noSpace) }
    defer { try? file.close() }
    while done < parts - 1, let part = try file.read(upToCount: filePart), part.count == filePart {
        hash.update(data: part)
        done += 1
    }
    try file.truncate(atOffset: UInt64(done * filePart))
    try file.seekToEnd()
    var size = done * filePart
    do {
        for i in done ..< parts {
            let plain = try keys.openPart(await get(i), of: name, i, parts)
            hash.update(data: plain)
            size += plain.count
            do { try file.write(contentsOf: plain) } catch { throw isFullDisk(error) ? RemoteError(.noSpace) : error }
            progress?(Double(i + 1) / Double(parts))
        }
        try file.synchronize()
    } catch {
        // A lost connection may go on later from here. What does not fit together never will.
        if error is SealError || (error as? RemoteError)?.problem == .noSpace { try? files.removeItem(at: target) }
        throw error
    }
    guard size == sizeBytes, hex(hash.finalize()) == sha256 else {
        try? files.removeItem(at: target)
        throw RemoteError(.damaged, "file")
    }
}

/// Book files and pictures, apart from records: they are large, they never change, and a device may choose not to have them all.
/// The Swift side of packages/sync/src/files.ts.
struct FileSync: Sendable {
    let store: LibraryStore
    let files: FileStore
    let remote: Remote
    var now: @Sendable () -> Date = { Date() }

    private func edition(_ data: Doc?) -> Edition? { data.flatMap { try? JSONDecoder().decode(Book.self, from: Data($0.text.utf8)).edition } }
    private func asset(_ type: SyncType, _ data: Doc) -> SheetAsset? {
        type.asset(of: data.json).flatMap { try? JSONDecoder().decode(SheetAsset.self, from: Data($0.canonical.utf8)) }
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func uploaded(_ name: String) async throws {
        var batch = SyncBatch()
        batch.uploaded = [name]
        _ = try await store.commit(batch)
    }

    /// Sends what the server lacks, pictures first. After an interruption it continues with the first missing part.
    func upload(_ keys: LibraryKeys) async throws {
        let found = try await store.load(only: [.book, .sheetItem, .notebookItem])
        var pictures: [String: (size: Int, url: URL)] = [:], books: [String: (size: Int, url: URL)] = [:]
        // The record goes first; a file that no record names would be cleaned up.
        for row in found.rows where found.entries[localKey(row.type, row.id)]?.version ?? 0 > 0 {
            if let a = asset(row.type, row.data) { pictures[a.sha256] = (a.sizeBytes, files.file(of: a)) }
            if row.type == .book, let e = edition(row.data) { books[e.sha256] = (e.sizeBytes, files.file(of: e)) }
        }
        for (sha256, wanted) in Array(pictures) + Array(books) {
            let name = keys.name(ofFile: sha256)
            if found.uploaded.contains(name) { continue }
            guard let file = try? FileHandle(forReadingFrom: wanted.url) else { continue }
            defer { try? file.close() }
            guard try file.seekToEnd() == UInt64(wanted.size) else { continue }
            let parts = partCount(wanted.size), there = Set(try await remote.fileParts(name).map(\.name))
            for i in 0 ..< parts where !there.contains(String(i)) {
                try file.seek(toOffset: UInt64(i * filePart))
                try await remote.putFile(name, i, keys.sealPart(file.read(upToCount: filePart) ?? Data(), of: name, i, parts))
            }
            try await uploaded(name)
        }
    }

    /// Brings the pictures of all sheets here. Returns how many are not on the server yet, or not as they should be, and how many came.
    func fetchPictures(_ keys: LibraryKeys) async throws -> (missing: Int, came: Int) {
        var wanted: [String: SheetAsset] = [:], missing = 0, came = 0
        for row in try await store.load(only: [.sheetItem, .notebookItem]).rows { if let a = asset(row.type, row.data) { wanted[a.sha256] = a } }
        for a in wanted.values where !exists(files.file(of: a)) {
            do {
                try await fetch(keys, sha256: a.sha256, sizeBytes: a.sizeBytes, to: files.file(of: a))
                came += 1
            } catch let e where e is SealError || [.notUploaded, .damaged].contains((e as? RemoteError)?.problem) {
                // One bad picture must not keep the others away.
                missing += 1
            }
        }
        return (missing, came)
    }

    /// Brings one book to this device. Nothing appears in the library unless the whole file is exactly the original.
    func download(_ keys: LibraryKeys, _ edition: Edition, progress: Progress? = nil) async throws {
        if exists(files.file(of: edition)) { return }
        try await fetch(keys, sha256: edition.sha256, sizeBytes: edition.sizeBytes, to: files.file(of: edition), progress: progress)
    }
    private func fetch(_ keys: LibraryKeys, sha256: String, sizeBytes: Int, to target: URL, progress: Progress? = nil) async throws {
        let name = keys.name(ofFile: sha256), temporary = files.incomingFile("\(sha256).part")
        try await openFile(keys, name, sha256: sha256, sizeBytes: sizeBytes, into: temporary, progress: progress) { try await remote.getFile(name, $0) }
        try await files.keep(temporary, at: target)
        try await uploaded(name) // All of it came from there.
    }

    /// Removes files that no book, sheet or notebook has needed for 30 days. Call only after a complete sync.
    func clean(_ keys: LibraryKeys) async throws {
        let found = try await store.load(only: nil), names = Set(try await remote.fileNames())
        // Another device removed it, and here it may be wanted again: after an undo, or for a book imported once more.
        let gone = found.uploaded.subtracting(names)
        if !gone.isEmpty {
            var batch = SyncBatch()
            batch.notUploaded = Array(gone)
            _ = try await store.commit(batch)
        }
        guard let state = found.state, state.unread.isEmpty, !found.entries.values.contains(where: \.dirty) else { return }
        let old = now().addingTimeInterval(-trashDays * day)
        guard let wanted = wanted(keys, found, old) else { return }
        for name in names.subtracting(wanted) {
            guard try await remote.fileParts(name).allSatisfy({ $0.at < old.timeIntervalSince1970 * 1000 }) else { continue }
            try await remote.removeFile(name)
            var batch = SyncBatch()
            batch.notUploaded = [name]
            _ = try await store.commit(batch)
        }
    }
    /// nil when something is not known: unknown details mean unknown needs, so nothing may be removed.
    private func wanted(_ keys: LibraryKeys, _ found: Snapshot, _ old: Date) -> Set<String>? {
        let rows = Dictionary(found.rows.map { (localKey($0.type, $0.id), $0.data) }, uniquingKeysWith: { a, _ in a })
        var wanted: Set<String> = []
        for (k, e) in found.entries {
            if e.type == .book {
                let sha256 = (e.deleted ? e.data : e.base)?.json["edition"]?["sha256"]?.string
                if !e.deleted, sha256 == nil { return nil }
                if let sha256, !e.deleted || parseStamp(e.at) ?? .distantFuture > old { wanted.insert(keys.name(ofFile: sha256)) }
            } else if e.type.isItem, !e.deleted {
                guard let item = rows[k] ?? e.data else { return nil }
                if let sha256 = e.type.asset(of: item.json)?["sha256"]?.string { wanted.insert(keys.name(ofFile: sha256)) }
            }
        }
        return wanted
    }
}
