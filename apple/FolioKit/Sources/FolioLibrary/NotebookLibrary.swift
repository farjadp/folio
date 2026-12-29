import FolioCore
import Foundation

/// Notebooks that belong to no book. Their ink and items have tables of their own, so nothing can take them for writing beside a book.
extension Library {
    public func notebooks() throws -> [Notebook] { try all("notebooks") }
    public func notebookPages() throws -> [NotebookPage] { try all("notebookPages") }
    public func notebookPlaces() throws -> [NotebookPlace] { try all("notebookPlaces") }
    public func notebookItems() throws -> [SheetItem] { try all("notebookItems") }
    public func notebookInk(of notebookId: String) throws -> [SheetStroke] {
        let strokes: [SheetStroke] = try decode(database.rows("SELECT json FROM notebookInk WHERE notebookId = ?", [notebookId]))
        return strokes.sorted { ($0.sheetId, $0.order) < ($1.sheetId, $1.order) }
    }

    /// Everything in one step: a new notebook never appears without its first page, and a new order never half done.
    public func save(notebooks: [Notebook] = [], pages: [NotebookPage] = []) throws {
        try database.transaction {
            for notebook in notebooks { try put(notebook) }
            for page in pages { try put(page) }
        }
    }
    public func save(_ place: NotebookPlace) throws {
        try database.rows("""
        INSERT INTO notebookPlaces (notebookId, updatedAt, json) VALUES (?, ?, ?)
        ON CONFLICT (notebookId) DO UPDATE SET updatedAt = excluded.updatedAt, json = excluded.json WHERE excluded.updatedAt >= updatedAt
        """, [place.notebookId, place.updatedAt, text(of: place, over: "SELECT json FROM notebookPlaces WHERE notebookId = ?", place.notebookId)])
    }

    /// For good, with every page. The app first only marks a notebook as deleted.
    public func deleteNotebook(_ id: String) throws { try remove(.notebook, "notebooks", [id]) }
    /// For good, with its ink and what was placed on it.
    public func deleteNotebookPage(_ id: String) throws { try remove(.notebookPage, "notebookPages", [id]) }

    public func changeNotebookInk(add: [SheetStroke], remove: [String]) throws {
        try database.transaction {
            try removeRows(.notebookInk, "notebookInk", remove)
            for stroke in add { try putOnPage("notebookInk", stroke.id, stroke.editionId, stroke.sheetId, stroke) }
        }
    }
    public func changeNotebookItems(add: [SheetItem], remove: [String]) throws {
        try database.transaction {
            try removeRows(.notebookItem, "notebookItems", remove)
            for item in add { try putOnPage("notebookItems", item.id, item.editionId, item.sheetId, item) }
        }
    }

    private func put(_ notebook: Notebook) throws {
        try database.rows("INSERT INTO notebooks (id, json) VALUES (?, ?) ON CONFLICT (id) DO UPDATE SET json = excluded.json", [notebook.id, text(of: notebook, over: "SELECT json FROM notebooks WHERE id = ?", notebook.id)])
    }
    private func put(_ page: NotebookPage) throws {
        try database.rows("""
        INSERT INTO notebookPages (id, notebookId, json) VALUES (?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET notebookId = excluded.notebookId, json = excluded.json
        """, [page.id, page.notebookId, text(of: page, over: "SELECT json FROM notebookPages WHERE id = ?", page.id)])
    }
    private func putOnPage(_ table: String, _ id: String, _ notebookId: String, _ pageId: String, _ value: some Codable) throws {
        try database.rows("""
        INSERT INTO \(table) (id, notebookId, pageId, json) VALUES (?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET notebookId = excluded.notebookId, pageId = excluded.pageId, json = excluded.json
        """, [id, notebookId, pageId, text(of: value, over: "SELECT json FROM \(table) WHERE id = ?", id)])
    }

    // MARK: Backup

    func addNotebooks(to data: inout LibraryData) throws {
        data.notebooks = try notebooks()
        data.notebookPages = try notebookPages()
        data.notebookPlaces = try notebookPlaces()
        data.notebookInk = try all("notebookInk")
        data.notebookItems = try notebookItems()
    }

    /// Inside the transaction of a restore. A record already here stays, unless the backup has a newer version of it.
    func restoreNotebooks(from data: LibraryData) throws -> Int {
        func newer<T: Identifiable>(_ rows: [T]?, than mine: [T], _ stamp: (T) -> String) -> [T] where T.ID == String {
            let known = Dictionary(mine.map { ($0.id, stamp($0)) }, uniquingKeysWith: { a, _ in a })
            return (rows ?? []).filter { row in known[row.id].map { stamp(row) > $0 } ?? true }
        }
        let changed = newer(data.notebooks, than: try notebooks()) { $0.updatedAt }
        for r in changed { try put(r) }
        for r in newer(data.notebookPages, than: try notebookPages(), { $0.updatedAt }) { try put(r) }
        for r in data.notebookPlaces ?? [] { try save(r) }
        for r in newer(data.notebookInk, than: try all("notebookInk"), { $0.updatedAt ?? "" }) { try putOnPage("notebookInk", r.id, r.editionId, r.sheetId, r) }
        for r in newer(data.notebookItems, than: try notebookItems(), { $0.updatedAt }) { try putOnPage("notebookItems", r.id, r.editionId, r.sheetId, r) }
        return changed.count
    }
}

extension LibraryData {
    var pictures: Set<SheetAsset> { Set(((sheetItems ?? []) + (notebookItems ?? [])).compactMap(\.asset)) }

    /// The same checks as checkNotebooks() in packages/core/src/backup.ts.
    var hasWholeNotebooks: Bool {
        let books = Set((notebooks ?? []).map(\.id))
        let pages = Dictionary((notebookPages ?? []).map { ($0.id, $0.notebookId) }, uniquingKeysWith: { a, _ in a })
        func fits(_ notebook: String, _ page: String) -> Bool { books.contains(notebook) && pages[page] == notebook }
        return pages.values.allSatisfy(books.contains)
            && (notebookPlaces ?? []).allSatisfy { books.contains($0.notebookId) }
            && (notebookInk ?? []).allSatisfy { fits($0.editionId, $0.sheetId) }
            && (notebookItems ?? []).allSatisfy { fits($0.editionId, $0.sheetId) && $0.hasSafePicture }
    }
}

extension SheetItem {
    /// The checksum becomes the name of a file.
    var hasSafePicture: Bool { (kind != "image" || asset != nil) && (asset.map { $0.sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil } ?? true) }
}
