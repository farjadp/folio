import FolioCore
import FolioLibrary
import SwiftUI

@MainActor @Observable
final class AppModel {
    enum Screen { case library, notes, statistics, settings }

    struct Notice {
        var title: LocalizedStringKey
        var text: LocalizedStringKey
        var book: Book?
    }

    private(set) var books: [Book] = []
    private(set) var positions: [String: ReadingPosition] = [:]
    private(set) var openBook: Book?
    /// What the rail shows when no book is open.
    private(set) var screen = Screen.library
    /// Only the page and the pen: no rail, no bars.
    var isFocused = false
    /// Page to open a book on, instead of the last place.
    private(set) var target: Int?
    /// The book was opened to read what is beside it.
    var wantsMargin = false
    private(set) var bookmarks: [Bookmark] = []
    private(set) var annotations: [Annotation] = []
    /// Margins and inserted sheets of every book.
    private(set) var sheets: [MarginSheet] = []
    /// Text boxes, pictures and stickers on them.
    private(set) var items: [SheetItem] = []
    private(set) var sessions: [ReadingSession] = []
    /// Notebooks that belong to no book.
    @ObservationIgnored private(set) lazy var shelf = NotebookShelf(app: self)
    /// nil when nothing is being imported.
    private(set) var importProgress: Double?
    private(set) var notice: Notice?
    var showsNotice = false
    /// False when the library itself cannot be opened. Importing is then off, so nothing is written over.
    private(set) var isReady = false

    private var library: Library?
    private var queue: [URL] = []
    private var lastWrite: Task<Void, Never>?
    private var importing: Task<Void, Never>?

    /// The book that was read last, for the rail.
    var lastBook: Book? {
        openBook ?? books.filter { positions[$0.edition.id] != nil }
            .max { positions[$0.edition.id]!.updatedAt < positions[$1.edition.id]!.updatedAt }
    }

    func start() async {
        guard library == nil else { return }
        do {
            var root = URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
            #if DEBUG
            if let name = ProcessInfo.processInfo.environment["FOLIO_TEST_LIBRARY"] { root = .temporaryDirectory.appending(path: name) }
            #endif
            let library = try Library(root: root)
            self.library = library
            try await reload()
            isReady = true
        } catch LibraryError.newerData {
            say("Your library needs a newer Folio", "It was saved by a newer version. Nothing was changed. Update Folio to open it.")
        } catch {
            say("Your library could not be opened", "Nothing was changed. Close Folio and open it again.")
        }
        #if DEBUG
        // UI tests cannot drive the system file picker reliably. This goes through the same import.
        for path in (ProcessInfo.processInfo.environment["FOLIO_TEST_IMPORT"] ?? "").split(separator: "|") {
            importFile(URL(filePath: String(path)))
        }
        #endif
        runQueue()
    }

    func file(of book: Book) -> URL? { library?.file(of: book.edition) }

    func open(_ book: Book, at page: Int? = nil) {
        shelf.close()
        target = page
        openBook = book
    }
    func show(_ screen: Screen) {
        self.screen = screen
        shelf.close()
        openBook = nil
        isFocused = false
    }

    func book(of editionId: String) -> Book? { books.first { $0.edition.id == editionId } }
    func notes(of book: Book) -> [Annotation] { annotations.filter { $0.editionId == book.edition.id }.sorted(by: Annotation.byPlace) }
    func bookmarks(of book: Book) -> [Bookmark] {
        bookmarks.filter { $0.editionId == book.edition.id }.sorted { ($0.locator.pageIndex ?? 0) < ($1.locator.pageIndex ?? 0) }
    }

    // MARK: Notes, bookmarks, ink

    func save(_ note: Annotation) {
        var note = note
        if let i = annotations.firstIndex(where: { $0.id == note.id }) {
            guard annotations[i] != note else { return }
            note.revision = annotations[i].revision + 1
            note.updatedAt = isoStamp(.now)
            annotations[i] = note
        } else {
            annotations.append(note)
        }
        write { [note] in try await $0.save(note) }
    }
    func delete(_ note: Annotation) {
        annotations.removeAll { $0.id == note.id }
        write { try await $0.deleteAnnotation(note.id) }
    }

    /// Adds a bookmark, or takes it away when the page has one.
    func toggleBookmark(_ book: Book, page: Int) {
        if let mark = bookmarks(of: book).first(where: { $0.locator.pageIndex == page }) {
            delete(mark)
        } else {
            let mark = Bookmark(
                id: newId(), editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)),
                label: String(localized: "Page \(page + 1)"), createdAt: isoStamp(.now)
            )
            bookmarks.append(mark)
            write { try await $0.save(mark) }
        }
    }
    func delete(_ mark: Bookmark) {
        bookmarks.removeAll { $0.id == mark.id }
        write { try await $0.deleteBookmark(mark.id) }
    }

    /// On the pages and on the paper beside them.
    func ink(of book: Book) async -> [Line] {
        await lastWrite?.value
        let id = book.edition.id
        return ((try? await library?.ink(of: id)) ?? []).map(Line.init) + ((try? await library?.sheetInk(of: id)) ?? []).map(Line.init)
    }
    func changeInk(of book: Book, add: [Line], remove: [Line]) {
        let id = book.edition.id
        let pages = add.compactMap { $0.onPage(id) }, papers = add.compactMap { $0.onSheet(id) }
        let fromPages = remove.compactMap { $0.onPage(id)?.id }, fromPapers = remove.compactMap { $0.onSheet(id)?.id }
        if !pages.isEmpty || !fromPages.isEmpty { write { try await $0.changeInk(add: pages, remove: fromPages) } }
        guard !papers.isEmpty || !fromPapers.isEmpty else { return }
        // The first stroke on an empty margin makes the margin.
        for sheet in Set(papers.map(\.sheetId)) { change(sheet, of: book) { _ in } }
        write { try await $0.changeSheetInk(add: papers, remove: fromPapers) }
    }

    // MARK: Margins and sheets

    func sheets(of book: Book) -> [MarginSheet] { sheets.filter { $0.editionId == book.edition.id }.sorted(by: MarginSheet.byPlace) }

    /// Changes a sheet, or makes the margin of an opening the first time something is put on it.
    func change(_ id: String, of book: Book, _ edit: (inout MarginSheet) -> Void) {
        let now = isoStamp(.now)
        if let i = sheets.firstIndex(where: { $0.id == id }) {
            var sheet = sheets[i]
            edit(&sheet)
            guard sheet != sheets[i] else { return }
            sheet.updatedAt = now
            sheets[i] = sheet
            write { [sheet] in try await $0.save(sheet) }
        } else if let page = id.split(separator: "~").last.flatMap({ Int($0) }), id == Margin.id(editionId: book.edition.id, page: page) {
            let place = Locator.pdf(PdfLocator(editionId: book.edition.id, pageIndex: page))
            var sheet = MarginSheet(id: id, editionId: book.edition.id, anchor: place, kind: .margin, createdAt: now, updatedAt: now)
            edit(&sheet)
            sheets.append(sheet)
            write { [sheet] in try await $0.save(sheet) }
        }
    }
    func insertSheet(in book: Book, page: Int, paper: PaperStyle) -> MarginSheet {
        let now = isoStamp(.now), last = sheets.filter { $0.editionId == book.edition.id && $0.kind == .sheet && $0.page == page }.map(\.ordinal).max() ?? 0
        let sheet = MarginSheet(
            id: newId(), editionId: book.edition.id, anchor: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)), kind: .sheet, ordinal: last + 1, paper: paper,
            folded: true, createdAt: now, updatedAt: now
        )
        sheets.append(sheet)
        write { try await $0.save(sheet) }
        return sheet
    }
    /// With the ink on it.
    func delete(_ sheet: MarginSheet) {
        sheets.removeAll { $0.id == sheet.id }
        items.removeAll { $0.sheetId == sheet.id }
        write { try await $0.deleteSheet(sheet.id) }
    }
    func items(of book: Book) -> [SheetItem] { items.filter { $0.editionId == book.edition.id } }
    func items(on sheet: MarginSheet) -> [SheetItem] { items.filter { $0.sheetId == sheet.id }.sorted(by: SheetItem.byOrder) }
    func changeItems(of book: Book, add: [SheetItem], remove: [SheetItem]) {
        let gone = Set((add + remove).map(\.id))
        items = items.filter { !gone.contains($0.id) } + add
        // The first item on an empty margin makes the margin.
        for sheet in Set(add.map(\.sheetId)) { change(sheet, of: book) { _ in } }
        write { try await $0.changeSheetItems(add: add, remove: remove.map(\.id)) }
    }
    func file(of asset: SheetAsset) -> URL? { library?.file(of: asset) }
    /// A smaller copy in the library, or nothing and a message why.
    func addPicture(_ data: Data?) async -> SheetAsset? {
        let title: LocalizedStringKey = "The picture was not added"
        guard let library else { return nil }
        do {
            guard let data else { throw LibraryError.unreadable }
            return try await library.addPicture(data)
        } catch LibraryError.noSpace {
            say(title, "The device is out of space.")
        } catch LibraryError.tooLarge {
            say(title, "It is too large. Make a smaller copy and add that.")
        } catch LibraryError.unreadable {
            say(title, "The file could not be read. If it is in iCloud Drive, download it first.")
        } catch {
            say(title, "Folio cannot open this kind of picture, or it is damaged.")
        }
        return nil
    }
    /// Which sheets have handwriting, for the notebook.
    func inkedSheets() async -> Set<String> {
        await lastWrite?.value
        return (try? await library?.inkedSheets()) ?? []
    }
    func ink(on sheet: MarginSheet) async -> [Line] {
        await lastWrite?.value
        return ((try? await library?.sheetInk(on: sheet.id)) ?? []).map(Line.init)
    }

    // MARK: Statistics

    func save(_ session: ReadingSession) {
        guard Preferences.shared.keepsStatistics else { return }
        if let i = sessions.firstIndex(where: { $0.id == session.id }) { sessions[i] = session } else { sessions.append(session) }
        // Not worth a warning: a lost minute is not lost work.
        Task { try? await library?.save(session) }
    }
    func deleteSessions() {
        sessions = []
        write { try await $0.deleteSessions() }
    }

    // MARK: Books

    func update(_ book: Book) {
        Task {
            do {
                guard let saved = try await library?.update(book) else { return }
                if let i = books.firstIndex(where: { $0.id == saved.id }) { books[i] = saved }
            } catch { sayNotSaved() }
        }
    }
    func delete(_ book: Book) {
        if openBook?.id == book.id { openBook = nil }
        Task {
            do {
                try await library?.delete(book)
                try await reload()
            } catch { say("The book was not removed", "Try again.") }
        }
    }

    // MARK: Backup

    /// The finished file, ready to be saved where the reader wants.
    func makeBackup() async -> URL? {
        guard let library else { return nil }
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let url = URL.temporaryDirectory.appending(path: "Folio-\(day).folio")
        do {
            try await library.backUp(to: url)
            return url
        } catch LibraryError.noSpace {
            say("The backup was not made", "The device is out of space.")
        } catch {
            say("The backup was not made", "Something went wrong while saving. Try again.")
        }
        return nil
    }

    func restore(from url: URL) async {
        guard let library else { return }
        let title: LocalizedStringKey = "Nothing was restored"
        do {
            let added = try await library.restore(from: url)
            try await reload()
            say("The backup is restored", "Books added: \(added.books). Notes added or updated: \(added.notes). Notebooks added or updated: \(added.notebooks). What you already had is still here.")
        } catch BackupError.notFolio {
            say(title, "This is not a Folio backup.")
        } catch BackupError.newerVersion {
            say(title, "The backup was made by a newer Folio. Update Folio first.")
        } catch BackupError.damaged {
            say(title, "The backup is damaged. Your library was not changed.")
        } catch LibraryError.noSpace {
            say(title, "The device is out of space.")
        } catch {
            say(title, "The file could not be read. If it is in iCloud Drive, download it first.")
        }
    }

    func librarySize() async -> Int { await library?.size() ?? 0 }

    /// The library, once everything before is saved.
    func settled() async -> Library? {
        await lastWrite?.value
        return library
    }
    func write(_ work: @escaping (Library) async throws -> Void) {
        guard let library else { return }
        // One after another, so an old version of a note can never land after a new one.
        let before = lastWrite
        lastWrite = Task {
            await before?.value
            do { try await work(library) } catch { sayNotSaved() }
        }
    }
    private func sayNotSaved() { say("Your last change was not saved", "The device may be out of space. Free some space, then make the change again.") }

    func savePosition(_ position: ReadingPosition) {
        positions[position.editionId] = position
        guard let library else { return }
        Task {
            do { try await library.savePosition(position) } catch {
                say("Your place was not saved", "The device may be out of space. Free some space, then turn the page once.")
            }
        }
    }

    // MARK: Import

    func importFile(_ url: URL) { importFiles([url]) }

    func importFiles(_ urls: [URL]) {
        queue += urls
        runQueue()
    }

    func cancelImport() {
        queue = []
        importing?.cancel()
    }

    private func runQueue() {
        guard isReady, importing == nil, !queue.isEmpty, let library else { return }
        importing = Task {
            while !queue.isEmpty {
                let url = queue.removeFirst()
                importProgress = 0
                do {
                    let result = try await library.importFile(at: url) { done in
                        Task { @MainActor in if self.importProgress != nil { self.importProgress = done } }
                    }
                    try await reload()
                    if case .duplicate(let book) = result {
                        say("You already have this book", "The same file is in your library.", book: book)
                    }
                } catch is CancellationError {
                    // The person asked for it.
                } catch {
                    explain(error)
                }
                if url.path.hasPrefix(URL.temporaryDirectory.appending(path: "dropped").path) { try? FileManager.default.removeItem(at: url) }
            }
            importProgress = nil
            importing = nil
        }
    }

    private func reload() async throws {
        guard let library else { return }
        books = try await library.books()
        positions = try await library.positions()
        bookmarks = try await library.bookmarks()
        annotations = try await library.annotations()
        sheets = try await library.sheets()
        items = try await library.sheetItems()
        sessions = try await library.sessions()
        try await shelf.load(from: library)
    }

    private func explain(_ error: Error) {
        let title: LocalizedStringKey = "This file was not added"
        switch error as? LibraryError {
        case .epubNotYet: say(title, "Folio for iPad opens PDF for now. EPUB works in the web version and comes here next.")
        case .unsupported: say(title, "It is not a PDF.")
        case .corrupt: say(title, "The PDF is damaged and cannot be read.")
        case .password: say(title, "This PDF has a password. Save a copy without it and add that copy.")
        case .noSpace: say(title, "The device is out of space.")
        case .unreadable: say(title, "The file could not be read. If it is in iCloud Drive, download it first.")
        default: say(title, "Something went wrong while saving. Try again.")
        }
    }

    private func say(_ title: LocalizedStringKey, _ text: LocalizedStringKey, book: Book? = nil) {
        notice = Notice(title: title, text: text, book: book)
        showsNotice = true
    }
}

/// Lower case, like the ids the web app makes.
func newId() -> String { UUID().uuidString.lowercased() }

extension Locator {
    var pageIndex: Int? { if case .pdf(let l) = self { l.pageIndex } else { nil } }
}
