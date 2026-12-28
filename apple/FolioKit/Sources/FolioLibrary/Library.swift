import CryptoKit
import FolioCore
import Foundation

public enum LibraryError: Error, Equatable, Sendable {
    case unsupported, epubNotYet, corrupt, password, noSpace, unreadable
    /// The data was written by a newer Folio. It is left alone.
    case newerData
}

public enum ImportResult: Sendable {
    case added(Book)
    case duplicate(Book)
}

/// Books on this device. Original files are copied in once, byte for byte, and never written to again.
public actor Library {
    private let root: URL
    private let database: Database
    private let now: @Sendable () -> Date
    private var files: URL { root.appendingPathComponent("files", isDirectory: true) }
    private var incoming: URL { root.appendingPathComponent("incoming", isDirectory: true) }

    public init(root: URL, now: @escaping @Sendable () -> Date = { Date() }) throws {
        self.root = root
        self.now = now
        let files = root.appendingPathComponent("files", isDirectory: true)
        let incoming = root.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        // Whatever is here belongs to an import that never finished. The person still has their own file.
        try? FileManager.default.removeItem(at: incoming)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        database = try Database(url: root.appendingPathComponent("folio.sqlite"))
    }

    public nonisolated func file(of edition: Edition) -> URL {
        root.appendingPathComponent("files", isDirectory: true).appendingPathComponent("\(edition.sha256).\(edition.format.rawValue)")
    }

    // MARK: Import

    /// Copies, checks and records a book. Nothing appears in the library until every step has succeeded.
    public func importFile(at source: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ImportResult {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let temporary = incoming.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let (hash, size) = try copy(source, to: temporary, progress: progress)
        if let book = try books(sha256: hash).first { return .duplicate(book) }
        let meta = try readPdf(at: temporary)
        try Task.checkCancellation()

        let at = stamp()
        let name = source.lastPathComponent
        let edition = Edition(id: UUID().uuidString.lowercased(), format: .pdf, fileName: name, sha256: hash, sizeBytes: size, importedAt: at)
        let book = Book(
            id: UUID().uuidString.lowercased(), title: meta.title.isEmpty ? (name as NSString).deletingPathExtension : meta.title,
            author: meta.author, direction: meta.direction, cover: meta.cover, edition: edition, createdAt: at, updatedAt: at
        )
        // The file first, the record second: a stop in between leaves an unused file, never a book without its file.
        let target = file(of: edition)
        if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.moveItem(at: temporary, to: target) }
        try database.rows("INSERT INTO books (id, editionId, sha256, json) VALUES (?, ?, ?, ?)", [book.id, edition.id, hash, encode(book)])
        return .added(book)
    }

    private func copy(_ source: URL, to target: URL, progress: (Double) -> Void) throws -> (hash: String, size: Int) {
        var result: Result<(String, Int), Error> = .failure(LibraryError.unreadable)
        var blocked: NSError?
        // Files in iCloud Drive or another app may still be on their way; the coordinator waits for them.
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &blocked) { url in
            result = Result { try stream(url, to: target, progress: progress) }
        }
        if blocked != nil { throw LibraryError.unreadable }
        return try result.get()
    }

    private func stream(_ source: URL, to target: URL, progress: (Double) -> Void) throws -> (String, Int) {
        guard let input = try? FileHandle(forReadingFrom: source) else { throw LibraryError.unreadable }
        defer { try? input.close() }
        let expected = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        FileManager.default.createFile(atPath: target.path, contents: nil)
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var hash = SHA256()
        var size = 0
        do {
            while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                if size == 0 { try Self.checkKind(chunk) }
                hash.update(data: chunk)
                try output.write(contentsOf: chunk)
                size += chunk.count
                if expected > 0 { progress(min(1, Double(size) / Double(expected))) }
            }
            try output.synchronize()
        } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw LibraryError.noSpace
        }
        guard size > 0 else { throw LibraryError.corrupt }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), size)
    }

    /// Looks at the bytes, not at the name.
    private static func checkKind(_ head: Data) throws {
        if head.prefix(1024).range(of: Data("%PDF-".utf8)) != nil { return }
        throw head.starts(with: [0x50, 0x4B]) ? LibraryError.epubNotYet : LibraryError.unsupported
    }

    // MARK: Records

    public func books() throws -> [Book] { try decode(database.rows("SELECT json FROM books ORDER BY rowid DESC", [])) }
    private func books(sha256: String) throws -> [Book] { try decode(database.rows("SELECT json FROM books WHERE sha256 = ?", [sha256])) }

    public func positions() throws -> [String: ReadingPosition] {
        let all: [ReadingPosition] = try decode(database.rows("SELECT json FROM positions", []))
        return Dictionary(all.map { ($0.editionId, $0) }, uniquingKeysWith: { $1 })
    }

    public func savePosition(_ position: ReadingPosition) throws {
        // Two quick page turns may arrive out of order. The later one wins.
        try database.rows("""
        INSERT INTO positions (editionId, updatedAt, json) VALUES (?, ?, ?)
        ON CONFLICT (editionId) DO UPDATE SET updatedAt = excluded.updatedAt, json = excluded.json WHERE excluded.updatedAt >= updatedAt
        """, [position.editionId, position.updatedAt, encode(position)])
    }

    private func stamp() -> String { isoStamp(now()) }
    private func encode(_ value: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
    private func decode<T: Decodable>(_ rows: [[String]]) throws -> [T] {
        try rows.map { try JSONDecoder().decode(T.self, from: Data($0[0].utf8)) }
    }
}

/// UTC with milliseconds, the same text as JavaScript's toISOString().
public func isoStamp(_ date: Date) -> String {
    date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt))
}
