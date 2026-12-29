import CryptoKit
import FolioCore
import Foundation

public enum BackupError: Error, Equatable, Sendable { 
    case notFolio, newerVersion, damaged
    /// So many books are only on the reader's server. A backup without them could not be restored.
    case missingFiles(Int)
}

/// manifest.json at the root of the .folio zip. Same shape as packages/core/src/backup.ts.
struct BackupManifest: Codable {
    struct File: Codable {
        var sha256: String
        var sizeBytes: Int
    }
    static let format = "folio-backup"
    static let version = 1
    var format: String
    var version: Int
    var exportedAt: String
    var dataSha256: String
    var files: [File]
}

struct LibraryData: Codable {
    var books: [Book]
    var positions: [ReadingPosition]
    var bookmarks: [Bookmark]
    var annotations: [Annotation]
    var ink: [InkStroke]
    /// Only the iPad app writes it.
    var sessions: [ReadingSession]?
    /// Absent in backups made before margins. Folio 0.1.0 and the web ignore both.
    var sheets: [MarginSheet]?
    var sheetInk: [SheetStroke]?
    /// Pictures lie beside it as pictures/<sha256>. They are not in the manifest, so older code does not look for them.
    var sheetItems: [SheetItem]?
    /// Notebooks that belong to no book. Older code ignores all five.
    var notebooks: [Notebook]?
    var notebookPages: [NotebookPage]?
    var notebookPlaces: [NotebookPlace]?
    var notebookInk: [SheetStroke]?
    var notebookItems: [SheetItem]?

    /// A restore must never leave notes that point at a missing book.
    func isWhole(_ manifest: BackupManifest) -> Bool {
        let files = Set(manifest.files.map(\.sha256)), editions = Set(books.map(\.edition.id)), papers = Set((sheets ?? []).map(\.id))
        return editions.count == books.count && Set(books.map(\.id)).count == books.count
            && books.allSatisfy { files.contains($0.edition.sha256) }
            && (positions.map(\.editionId) + bookmarks.map(\.editionId) + annotations.map(\.editionId) + ink.map(\.editionId) + (sessions ?? []).map(\.editionId))
            .allSatisfy(editions.contains)
            && (sheets ?? []).allSatisfy { editions.contains($0.editionId) }
            && (sheetInk ?? []).allSatisfy { editions.contains($0.editionId) && papers.contains($0.sheetId) }
            && (sheetItems ?? []).allSatisfy { editions.contains($0.editionId) && papers.contains($0.sheetId) && $0.hasSafePicture }
            && hasWholeNotebooks
    }
}

extension Locator {
    func moved(to editionId: String) -> Locator {
        switch self {
        case .pdf(var l):
            l.editionId = editionId
            return .pdf(l)
        case .epub(var l):
            l.editionId = editionId
            return .epub(l)
        }
    }
}

func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
