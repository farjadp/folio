import FolioCore
import FolioLibrary
import SwiftUI

/// The reader's own notebooks, which belong to no book. See ADR50.
@MainActor @Observable
final class NotebookShelf {
    @ObservationIgnored private unowned let app: AppModel
    private(set) var notebooks: [Notebook] = []
    private var pages: [String: NotebookPage] = [:]
    private var places: [String: NotebookPlace] = [:]
    /// Text boxes, pictures and stickers, by page. Kept here because their words can be searched.
    private var items: [String: [SheetItem]] = [:]
    /// The notebook on the desk.
    private(set) var open: OpenNotebook?
    /// The library shows the notebooks, not the books.
    var isShown = false
    /// What was just deleted, while Undo is offered.
    private(set) var justDeleted: Notebook?
    @ObservationIgnored private var forgetting: Task<Void, Never>?

    init(app: AppModel) { self.app = app }

    /// Everything the library has of notebooks, read before anything of it is shown.
    struct Content {
        let notebooks: [Notebook], pages: [NotebookPage], places: [NotebookPlace], items: [SheetItem]
        init(_ library: Library) async throws {
            notebooks = try await library.notebooks()
            pages = try await library.notebookPages()
            places = try await library.notebookPlaces()
            items = try await library.notebookItems()
        }
    }
    func show(_ new: Content) {
        let old = open.flatMap { pages[$0.pageId] }
        notebooks = new.notebooks
        pages = Dictionary(new.pages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        places = Dictionary(new.places.map { ($0.notebookId, $0) }, uniquingKeysWith: { a, _ in a })
        items = Dictionary(grouping: new.items, by: \.sheetId)
        guard let open else { return }
        // Another device may have deleted the open notebook, or put its open page away. Nothing is written here: nobody has moved.
        let row = pages(of: open.id)
        guard let notebook = notebook(open.id), notebook.deletedAt == nil, let first = row.first else {
            self.open = nil
            return app.say("This notebook was removed", "It was removed on another of your devices.")
        }
        if !row.contains(where: { $0.id == open.pageId }) { open.follow(to: (row.last { $0.order <= old?.order ?? 0 } ?? first).id) }
    }
    /// After sync brought ink or items into the open notebook.
    func redrawInk() async {
        while let open {
            let now = app.edits
            guard let lines = try? await app.settled()?.notebookInk(of: open.id), self.open === open else { return }
            if now == app.edits, !open.ink.isWriting {
                open.ink.load(lines.map(Line.init))
                return open.ink.loadItems(items(of: open.id))
            }
            await app.waitForHand()
        }
    }

    // MARK: Looking

    enum Part: CaseIterable { case here, archived, deleted }

    func notebooks(in part: Part, by sort: NotebookSort) -> [Notebook] {
        notebooks.filter { ($0.deletedAt != nil) == (part == .deleted) && (part == .deleted || $0.archived == (part == .archived)) }.sorted { a, b in
            if part == .deleted { return a.deletedAt! > b.deletedAt! }
            switch sort {
            case .recent: return (lastUse(a), b.id) > (lastUse(b), a.id)
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .mine: return Notebook.byOrder(a, b)
            }
        }
    }
    func lastUse(_ notebook: Notebook) -> String { places[notebook.id]?.updatedAt ?? notebook.createdAt }
    func notebook(_ id: String) -> Notebook? { notebooks.first { $0.id == id } }
    func page(_ id: String) -> NotebookPage? { pages[id] }
    func pages(of id: String, folded: Bool = false) -> [NotebookPage] { pages.values.filter { $0.notebookId == id && $0.folded == folded }.sorted(by: NotebookPage.byOrder) }
    func items(of id: String) -> [SheetItem] { items.values.flatMap { $0 }.filter { $0.editionId == id } }

    // MARK: Notebooks

    func make(title: String, cover: NotebookCover, paper: PaperStyle, direction: Direction) {
        let now = isoStamp(.now), order = (notebooks.map(\.order).max() ?? 0) + 1
        let notebook = Notebook(id: newId(), title: title, cover: cover, paper: paper, direction: direction, order: order, createdAt: now, updatedAt: now)
        let page = NotebookPage(id: newId(), notebookId: notebook.id, order: 1, paper: paper, createdAt: now, updatedAt: now)
        notebooks.append(notebook)
        pages[page.id] = page
        app.write { try await $0.save(notebooks: [notebook], pages: [page]) }
        show(notebook)
    }

    func change(_ id: String, _ edit: (inout Notebook) -> Void) {
        guard let i = notebooks.firstIndex(where: { $0.id == id }) else { return }
        var new = notebooks[i]
        edit(&new)
        guard new != notebooks[i] else { return }
        new.updatedAt = isoStamp(.now)
        notebooks[i] = new
        app.write { [new] in try await $0.save(notebooks: [new]) }
    }

    /// Puts a notebook at the place of another one, among those that are shown.
    func move(_ id: String, to index: Int, among row: [Notebook]) {
        guard let notebook = notebook(id) else { return }
        let changed = stamped(Order.place(notebook, at: index, in: row)) { $0.updatedAt = $1 }
        for new in changed { if let i = notebooks.firstIndex(where: { $0.id == new.id }) { notebooks[i] = new } }
        app.write { try await $0.save(notebooks: changed) }
    }
    private func stamped<T>(_ rows: [T], _ set: (inout T, String) -> Void) -> [T] {
        let now = isoStamp(.now)
        return rows.map { row in
            var row = row
            set(&row, now)
            return row
        }
    }

    /// Nothing is erased yet: the notebook lies among the deleted ones for thirty days.
    func delete(_ notebook: Notebook) {
        change(notebook.id) { $0.deletedAt = isoStamp(.now) }
        justDeleted = notebook
        forgetting?.cancel()
        forgetting = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { justDeleted = nil }
        }
    }
    func bringBack(_ notebook: Notebook) {
        change(notebook.id) { $0.deletedAt = nil }
        if justDeleted?.id == notebook.id { justDeleted = nil }
    }
    func erase(_ notebook: Notebook) {
        if justDeleted?.id == notebook.id { justDeleted = nil }
        for page in pages.values where page.notebookId == notebook.id {
            items[page.id] = nil
            pages[page.id] = nil
        }
        places[notebook.id] = nil
        notebooks.removeAll { $0.id == notebook.id }
        app.write { try await $0.deleteNotebook(notebook.id) }
    }

    // MARK: The open notebook

    func show(_ notebook: Notebook, at page: String? = nil) {
        justDeleted = nil
        let row = pages(of: notebook.id)
        // A notebook from a damaged or newer place may have no page to show.
        let first = row.first ?? add(to: notebook.id, at: 0)
        let wanted = page ?? places[notebook.id]?.pageId
        let open = OpenNotebook(id: notebook.id, page: row.first { $0.id == wanted }?.id ?? first.id, shelf: self)
        open.ink.loadItems(items(of: notebook.id))
        open.ink.picture = { [app] in app.file(of: $0) }
        open.ink.onItems = { [weak self] in self?.changeItems(add: $0, remove: $1) }
        open.ink.onChange = { [app] add, remove in
            let new = add.compactMap { $0.onSheet(notebook.id) }, gone = remove.compactMap { $0.onSheet(notebook.id)?.id }
            app.write { try await $0.changeNotebookInk(add: new, remove: gone) }
        }
        self.open = open
        isShown = true
        keepPlace(open)
        Task { open.ink.load(((try? await app.settled()?.notebookInk(of: notebook.id)) ?? []).map(Line.init)) }
    }
    func close() {
        guard let open else { return }
        for paper in open.ink.papers.allObjects { paper.close() }
        keepPlace(open)
        self.open = nil
    }
    func keepPlace(_ open: OpenNotebook) {
        let place = NotebookPlace(notebookId: open.id, pageId: open.pageId, updatedAt: isoStamp(.now))
        places[open.id] = place
        app.write { try await $0.save(place) }
    }

    private func changeItems(add: [SheetItem], remove: [SheetItem]) {
        let gone = Set((add + remove).map(\.id))
        for page in Set((add + remove).map(\.sheetId)) { items[page] = (items[page] ?? []).filter { !gone.contains($0.id) } + add.filter { $0.sheetId == page } }
        app.write { try await $0.changeNotebookItems(add: add, remove: remove.map(\.id)) }
    }

    // MARK: Pages

    func change(page id: String, _ edit: (inout NotebookPage) -> Void) {
        guard let old = pages[id] else { return }
        var new = old
        edit(&new)
        guard new != old else { return }
        new.updatedAt = isoStamp(.now)
        pages[id] = new
        app.write { [new] in try await $0.save(pages: [new]) }
    }
    /// A new page, with this many before it.
    @discardableResult
    func add(to id: String, at index: Int) -> NotebookPage {
        let now = isoStamp(.now)
        let new = NotebookPage(id: newId(), notebookId: id, order: 0, paper: notebook(id)?.paper ?? .ruled, createdAt: now, updatedAt: now)
        pages[new.id] = new
        move(page: new.id, to: index)
        return pages[new.id]!
    }
    func move(page id: String, to index: Int) {
        guard let page = pages[id] else { return }
        let changed = stamped(Order.place(page, at: index, in: pages(of: page.notebookId))) { $0.updatedAt = $1 }
        for new in changed { pages[new.id] = new }
        app.write { try await $0.save(pages: changed) }
    }
    /// Out of the notebook, but kept. The last page that is left stays.
    func putAway(_ page: NotebookPage) {
        let row = pages(of: page.notebookId)
        guard row.count > 1, let i = row.firstIndex(where: { $0.id == page.id }) else { return }
        if let open, open.pageId == page.id { open.move(to: row[i > 0 ? i - 1 : 1].id) }
        change(page: page.id) { $0.folded = true }
    }
    func bringBack(_ page: NotebookPage) { change(page: page.id) { $0.folded = false } }
    func erase(_ page: NotebookPage) {
        open?.ink.forget(.sheet(page.id))
        items[page.id] = nil
        pages[page.id] = nil
        app.write { try await $0.deleteNotebookPage(page.id) }
    }

    // MARK: Search

    struct Hit: Identifiable, Sendable {
        var id: String
        var notebook: Notebook
        /// Nothing when only the name of the notebook was found.
        var page: NotebookPage?
        /// Counted from 1.
        var number = 0
        var text: TextHit
    }

    /// Everything that was typed, on every notebook that is not deleted. Pages that were put away are left out.
    func find(_ query: String) async -> [Hit] {
        let all = (notebooks(in: .here, by: .recent) + notebooks(in: .archived, by: .recent)).map { ($0, pages(of: $0.id)) }, items = items
        return await Task.detached {
            var out: [Hit] = []
            for (notebook, pages) in all {
                if let hit = searchText(notebook.title, query, limit: 1).first { out.append(Hit(id: notebook.id, notebook: notebook, text: hit)) }
                for (i, page) in pages.enumerated() {
                    let words = [page.title ?? "", page.text] + (items[page.id] ?? []).sorted { $0.y < $1.y }.filter { $0.kind == SheetItem.Kind.text.rawValue }.compactMap(\.text)
                    // One line for a page, however often the word is on it.
                    guard let hit = words.lazy.compactMap({ searchText($0, query, limit: 1).first }).first else { continue }
                    out.append(Hit(id: page.id, notebook: notebook, page: page, number: i + 1, text: hit))
                    if out.count >= 200 { return out }
                }
            }
            return out
        }.value
    }
}

/// One notebook on the desk: the page it is open at, and everything written in it.
@MainActor @Observable
final class OpenNotebook {
    let id: String
    let ink = InkBook()
    private(set) var pageId: String
    @ObservationIgnored private unowned let shelf: NotebookShelf
    @ObservationIgnored weak var desk: NotebookDeskView?

    init(id: String, page: String, shelf: NotebookShelf) {
        self.id = id
        pageId = page
        self.shelf = shelf
    }

    var pages: [NotebookPage] { shelf.pages(of: id) }
    var index: Int { pages.firstIndex { $0.id == pageId } ?? 0 }

    /// The desk has turned, or there is no desk.
    func move(to page: String) {
        guard page != pageId else { return }
        ink.end()
        ink.chosen = nil
        pageId = page
        shelf.keepPlace(self)
    }
    /// The page that was open is gone.
    func follow(to page: String) {
        ink.end()
        ink.chosen = nil
        pageId = page
    }
    func neighbour(forward: Bool) -> NotebookPage? {
        let row = pages, i = index + (forward ? 1 : -1)
        return row.indices.contains(i) ? row[i] : nil
    }
    func turn(forward: Bool) { if let next = neighbour(forward: forward) { go(to: next.id) } }
    func go(to page: String) {
        let row = pages
        guard page != pageId, let to = row.firstIndex(where: { $0.id == page }) else { return }
        if let desk { desk.turn(to: page, forward: to > index) } else { move(to: page) }
    }
    /// Puts a new page in and turns to it.
    func add(at place: Int) {
        for paper in ink.papers.allObjects { paper.close() }
        go(to: shelf.add(to: id, at: place).id)
    }
}
