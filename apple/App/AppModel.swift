import FolioCore
import FolioLibrary
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class AppModel {
    enum Screen { case library, notes, statistics, settings }

    struct Notice {
        var title: LocalizedStringKey
        var text: Text
        var book: Book?
    }

    /// A file on its way into the library.
    private struct Arrival {
        var name: String
        /// nil when the other app promised a file and did not give it.
        var url: URL?
        /// Access to a file outside Folio, held from the moment it was chosen until it is copied.
        var isScoped = false
        /// Sent from another app, so the reader wants to see it now.
        var opens = false
    }

    private struct Outcome {
        var added: [Book] = []
        /// Already in the library.
        var known: [Book] = []
        var refused: [(name: String, reason: LibraryError?)] = []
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
    /// The same for an EPUB, where a place is a passage and not a page.
    private(set) var passage: EpubLocator?
    /// The book was opened to read what is beside it.
    var wantsMargin = false
    /// The same for an EPUB: the sheet to open.
    var wantsSheet: String?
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
    /// Books whose file is not on this device, only on the reader's server.
    private(set) var missing: Set<String> = []
    /// Optional: the reader's own server.
    let server = Server()
    /// Open forms that hold a copy of a note or a book. Sync waits for them, or their Save would undo what another device wrote.
    @ObservationIgnored var openForms = 0
    /// The ink on the screen, which is read once when a book opens.
    @ObservationIgnored weak var openInk: InkBook?

    private var library: Library?
    private var queue: [Arrival] = []
    /// Why the library could not be opened.
    private var trouble: Notice?
    /// A short line that goes away by itself.
    private(set) var banner: LocalizedStringResource?
    private var bannerEnd: Task<Void, Never>?
    private nonisolated static let dropped = URL.temporaryDirectory.appending(path: "dropped", directoryHint: .isDirectory)
    /// Apple documents Documents/Inbox. iPadOS 27 really uses a folder in tmp, named after the app.
    private let inbox = Inbox(folders: [
        .documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory),
        .temporaryDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? "")-Inbox", directoryHint: .isDirectory),
        dropped,
    ])
    private var lastWrite: Task<Void, Never>?
    /// Grows with every change made here, so that reading the library again never brings back what was there before one.
    @ObservationIgnored private(set) var edits = 0
    private var importing: Task<Void, Never>?
    /// What the message about added files says while it is on the screen.
    private var outcome = Outcome()
    private var reopening: Task<Void, Never>?
    private var hasMessage: Bool { showsNotice || reopening != nil }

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
            // A file in the place of the folder, so the library cannot be opened.
            if ProcessInfo.processInfo.environment["FOLIO_TEST_BROKEN"] != nil { try Data().write(to: root) }
            #endif
            let library = try Library(root: root)
            self.library = library
            try await reload()
            isReady = true
            server.begin(self, library)
        } catch LibraryError.newerData {
            say("Your library needs a newer Folio", "It was saved by a newer version. Nothing was changed. Update Folio to open it.")
        } catch {
            say("Your library could not be opened", "Nothing was changed. Close Folio and open it again.")
        }
        if !isReady { trouble = notice }
        if inbox.removeLeftovers() > 0, isReady {
            say("A book was not added", "Folio was closed before the book was saved. Send it again.")
        }
        #if DEBUG
        // UI tests cannot drive the system file picker reliably. This goes through the same import.
        for path in (ProcessInfo.processInfo.environment["FOLIO_TEST_IMPORT"] ?? "").split(separator: "|") {
            importFiles([URL(filePath: String(path))])
        }
        if let path = ProcessInfo.processInfo.environment["FOLIO_TEST_LATER"] {
            Task {
                try? await Task.sleep(for: .seconds(12))
                importFiles([URL(filePath: path)])
            }
        }
        for path in (ProcessInfo.processInfo.environment["FOLIO_TEST_OPEN"] ?? "").split(separator: "|") { receive(URL(filePath: String(path))) }
        if ProcessInfo.processInfo.environment["FOLIO_TEST_PICKER_FAILS"] != nil { picked(.failure(CocoaError(.fileReadNoPermission))) }
        #endif
        runQueue()
    }

    func file(of book: Book) -> URL? { library?.file(of: book.edition) }

    func open(_ book: Book, at page: Int? = nil, passage: EpubLocator? = nil) {
        shelf.close()
        target = page
        self.passage = passage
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
    func save(_ mark: Bookmark) {
        bookmarks.append(mark)
        write { try await $0.save(mark) }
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
        insertSheet(in: book, at: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)), paper: paper)
    }
    func insertSheet(in book: Book, at place: Locator, paper: PaperStyle) -> MarginSheet {
        let now = isoStamp(.now)
        var sheet = MarginSheet(id: newId(), editionId: book.edition.id, anchor: place, kind: .sheet, paper: paper, folded: true, createdAt: now, updatedAt: now)
        sheet.ordinal = (sheets.filter { $0.editionId == book.edition.id && $0.kind == .sheet && $0.isBeside(sheet) }.map(\.ordinal).max() ?? 0) + 1
        sheets.append(sheet)
        write { [sheet] in try await $0.save(sheet) }
        return sheet
    }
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
        write(orElse: {}) { try await $0.save(session) }
    }
    func deleteSessions() {
        sessions = []
        write { try await $0.deleteSessions() }
    }

    // MARK: Books

    func update(_ book: Book) {
        write { library in
            let saved = try await library.update(book)
            if let i = self.books.firstIndex(where: { $0.id == saved.id }) { self.books[i] = saved }
        }
    }
    /// Changes only what stands on the cover, so a page read or a star given meanwhile stays.
    func setCover(_ id: String, title: String, author: String, language: String?, cover: String, style: CoverStyle) async -> Bool {
        guard var book = books.first(where: { $0.id == id }) else { return false }
        book.title = title
        book.author = author
        book.language = language
        book.cover = cover
        book.coverStyle = style
        return await save(book)
    }
    /// Brings back the cover in the book's own file.
    func restoreCover(_ id: String) async {
        guard let library, var book = books.first(where: { $0.id == id }) else { return }
        do { book.cover = try await library.originalCover(of: book) } catch { return say("The first cover could not be read", "Your drawn cover was kept.") }
        book.coverStyle = nil
        _ = await save(book)
    }
    private func save(_ book: Book) async -> Bool {
        guard library != nil else { return false }
        return await withCheckedContinuation { answer in
            write(orElse: {
                self.sayNotSaved()
                answer.resume(returning: false)
            }) { library in
                let saved = try await library.update(book)
                if let i = self.books.firstIndex(where: { $0.id == saved.id }) { self.books[i] = saved }
                answer.resume(returning: true)
            }
        }
    }
    func delete(_ book: Book) {
        if openBook?.id == book.id { openBook = nil }
        write(orElse: { self.say("The book was not removed", "Try again.") }) { try await $0.delete(book) }
        Task { try? await reload() }
    }

    // MARK: Changes from other devices

    /// A pen on the paper, a text box in use or an open form. Search fields do not count.
    private var isHandBusy: Bool { openForms > 0 || openInk?.isWriting == true || shelf.open?.ink.isWriting == true || (UIResponder.first as? UITextView)?.isEditable == true }
    func waitForHand() async {
        while isHandBusy, (try? await Task.sleep(for: .milliseconds(300))) != nil {}
    }

    /// Shows what sync has written.
    func follow(_ rows: [RowChange]) async {
        let before = openBook
        try? await reload()
        if let before, openBook?.id == before.id {
            // The same book, perhaps with another title. When two devices added one file, one of the two entries stays and carries on.
            if let now = books.first(where: { $0.id == before.id }) ?? books.first(where: { $0.edition.sha256 == before.edition.sha256 }) {
                if now != before { openBook = now }
            } else {
                openBook = nil
                isFocused = false
                say("This book was removed", "It was removed on another of your devices.")
            }
        }
        if rows.isEmpty || rows.contains(where: { [.ink, .sheet, .sheetInk, .sheetItem].contains($0.type) }) { await redrawInk() }
        if rows.isEmpty || rows.contains(where: { $0.type == .notebookInk || $0.type == .notebookItem }) { await shelf.redrawInk() }
    }
    private func redrawInk() async {
        while let ink = openInk, let book = openBook {
            let now = edits, lines = await self.ink(of: book)
            guard openInk === ink else { return }
            if now == edits, !ink.isWriting {
                ink.load(lines)
                ink.loadItems(items(of: book))
                return
            }
            await waitForHand()
        }
    }

    /// Fetches the file of a book from the reader's server.
    func fetch(_ book: Book, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await server.download(book.edition, progress: progress)
        missing.remove(book.id)
    }
    /// A book that the browser extension sent, after the same checks as any import.
    func arrived(_ title: String, refused: LibraryError? = nil) async {
        if let refused { return say("A book from the extension was not added", Text(verbatim: "\u{2068}\(title)\u{2069}: " + String(localized: BookFiles.reason(refused)))) }
        try? await reload()
        flash("A book from the extension was added")
    }

    // MARK: Backup

    /// The finished file, ready to be saved where the reader wants.
    func makeBackup() async -> URL? {
        guard let library else { return nil }
        let day = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let url = URL.temporaryDirectory.appending(path: "Folio-\(day).folio")
        do {
            // A backup holds whole books, so what is only on the server comes here first.
            for book in books where missing.contains(book.id) { try? await fetch(book) { _ in } }
            try await library.backUp(to: url)
            return url
        } catch BackupError.missingFiles(let count) {
            say("The backup was not made", "Books whose file is not on this device: \(count). Open each of them once while you are online, then try again.")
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
            server.changed()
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
    func write(orElse failed: (() -> Void)? = nil, _ work: @escaping (Library) async throws -> Void) {
        guard let library else { return }
        edits += 1
        // One after another, so an old version of a note can never land after a new one.
        let before = lastWrite
        lastWrite = Task {
            await before?.value
            do { try await work(library) } catch { if let failed { failed() } else { sayNotSaved() } }
            server.changed()
        }
    }
    private func sayNotSaved() { say("Your last change was not saved", "The device may be out of space. Free some space, then make the change again.") }

    func savePosition(_ position: ReadingPosition) {
        positions[position.editionId] = position
        write(orElse: { self.say("Your place was not saved", "The device may be out of space. Free some space, then turn the page once.") }) { try await $0.savePosition(position) }
    }

    // MARK: Import

    func importFiles(_ urls: [URL]) { add(urls.map { Arrival(name: $0.lastPathComponent, url: $0) }) }

    /// The answer of the system's file picker. It does not answer when the reader cancels.
    func picked(_ result: Result<[URL], Error>) {
        if case .success(let urls) = result, !urls.isEmpty { importFiles(urls) } else { explain(.unreadable) }
    }

    /// A file sent from another app, for example through the share sheet.
    func receive(_ url: URL) { add([Arrival(name: url.lastPathComponent, url: url, opens: true)]) }

    /// Files dropped or pasted. All are asked for at once, because the other app only waits until this returns.
    func receive(_ providers: [NSItemProvider]) {
        let (files, out) = AsyncStream<Arrival>.makeStream()
        for provider in providers {
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            let name = provider.suggestedName ?? ""
            guard let type = BookFiles.best(of: types) else {
                out.yield(Arrival(name: name))
                continue
            }
            _ = provider.loadFileRepresentation(for: type) { url, _, _ in
                // The system deletes its file when this block ends, so take a copy now.
                let folder = Self.dropped.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                let copy = url.map { folder.appending(path: $0.lastPathComponent) }
                do {
                    guard let url, let copy else { throw CocoaError(.fileNoSuchFile) }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: copy)
                    out.yield(Arrival(name: copy.lastPathComponent, url: copy))
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    out.yield(Arrival(name: name))
                }
            }
        }
        Task {
            var all: [Arrival] = []
            for await file in files.prefix(providers.count) { all.append(file) }
            add(all)
        }
    }

    func cancelImport() {
        let waiting = queue
        queue = []
        waiting.forEach(release)
        importing?.cancel()
    }

    private func add(_ files: [Arrival]) {
        queue += files.map { file in
            var file = file
            file.isScoped = file.url?.startAccessingSecurityScopedResource() ?? false
            return file
        }
        runQueue()
    }

    private func release(_ file: Arrival) {
        guard let url = file.url else { return }
        if file.isScoped { url.stopAccessingSecurityScopedResource() }
        inbox.remove(url)
    }

    private func runQueue() {
        guard importing == nil, !queue.isEmpty else { return }
        guard isReady, let library else {
            // Still opening: start() comes back here. Failed: say why, and let go of the files.
            guard let trouble else { return }
            cancelImport()
            show(trouble)
            return
        }
        importing = Task {
            // Several files from one share may come one by one. A message that nobody has closed yet grows, instead of being replaced.
            var now = hasMessage ? outcome : Outcome(), opens = false
            while !queue.isEmpty {
                let file = queue.removeFirst()
                opens = opens || file.opens
                importProgress = 0
                do {
                    guard let url = file.url else { throw LibraryError.unreadable }
                    let result = try await library.importFile(at: url) { done in
                        Task { @MainActor in if self.importProgress != nil { self.importProgress = done } }
                    }
                    switch result {
                    case .added(let book): now.added.append(book)
                    case .duplicate(let book): now.known.append(book)
                    }
                    try await reload()
                    server.changed()
                } catch is CancellationError {
                    // The person asked for it.
                } catch {
                    now.refused.append((file.name, error as? LibraryError))
                }
                release(file)
            }
            importProgress = nil
            importing = nil
            report(now, opens: opens)
        }
    }

    /// Every file is accounted for, in one message.
    private func report(_ now: Outcome, opens: Bool) {
        let (added, known, refused) = (now.added, now.known, now.refused)
        if refused.isEmpty, known.isEmpty {
            guard let book = added.first else { return }
            if added.count > 1, hasMessage {
                say("Saved in your library", "Books added: \(added.count)")
            } else if added.count > 1 {
                flash("Books added: \(added.count)")
            } else if !opens {
                flash("Saved in your library")
            } else if openBook == nil, !isBusy {
                open(book)
                flash("Saved in your library")
            } else {
                // Never pull away the page, a note or a form the reader is busy with.
                say("Saved in your library", Text(verbatim: book.title), book: book)
            }
        } else if added.isEmpty, refused.isEmpty, known.count == 1 {
            say("You already have this book", "The same file is in your library.", book: known[0])
        } else if added.isEmpty, known.isEmpty, refused.count == 1 {
            explain(refused[0].reason)
        } else {
            var lines = refused.prefix(6).map { "\u{2068}\($0.name)\u{2069}: " + String(localized: BookFiles.reason($0.reason)) }
            if refused.count > 6 { lines.append(String(localized: "Other files not added: \(refused.count - 6)")) }
            if !known.isEmpty { lines.append(String(localized: "Already in your library: \(known.count)")) }
            if !added.isEmpty { lines.append(String(localized: "Books added: \(added.count)")) }
            say(refused.isEmpty ? "You already have some of these books" : "Some files were not added", Text(verbatim: lines.joined(separator: "\n\n")))
        }
        if hasMessage { outcome = now }
    }

    /// A sheet or a menu is open.
    private var isBusy: Bool {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.contains { $0.presentedViewController != nil }
    }

    private func flash(_ text: LocalizedStringResource) {
        banner = text
        AccessibilityNotification.Announcement(String(localized: text)).post()
        bannerEnd?.cancel()
        bannerEnd = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { banner = nil }
        }
    }

    private func reload() async throws {
        guard let library else { return }
        while true {
            // Everything that was changed here must be in the library before it is read, and nothing may change while it is read.
            await lastWrite?.value
            let now = edits
            let new = (
                try await library.books(), try await library.positions(), try await library.bookmarks(), try await library.annotations(),
                try await library.sheets(), try await library.sheetItems(), try await library.sessions(), try await library.missingFiles()
            )
            let notebooks = try await NotebookShelf.Content(library)
            guard now == edits else { continue }
            (books, positions, bookmarks, annotations, sheets, items, sessions) = (new.0, new.1, new.2, new.3, new.4, new.5, new.6)
            let gone = Set(new.7.map(\.id))
            missing = Set(books.filter { gone.contains($0.edition.id) }.map(\.id))
            shelf.show(notebooks)
            return
        }
    }

    private func explain(_ reason: LibraryError?) { say("This file was not added", Text(BookFiles.reason(reason))) }

    func say(_ title: LocalizedStringKey, _ text: LocalizedStringKey) { say(title, Text(text)) }
    private func say(_ title: LocalizedStringKey, _ text: LocalizedStringKey, book: Book) { say(title, Text(text), book: book) }
    private func say(_ title: LocalizedStringKey, _ text: Text, book: Book? = nil) {
        outcome = Outcome()
        show(Notice(title: title, text: text, book: book))
    }

    /// An alert that is already open keeps its old words, so it has to close first.
    private func show(_ new: Notice) {
        let isOpen = hasMessage
        reopening?.cancel()
        reopening = nil
        guard isOpen else {
            notice = new
            showsNotice = true
            return
        }
        showsNotice = false
        reopening = Task {
            try? await Task.sleep(for: .seconds(0.6))
            guard !Task.isCancelled else { return }
            notice = new
            showsNotice = true
            reopening = nil
        }
    }
}

extension UIResponder {
    private static weak var found: UIResponder?
    /// The one that gets what is typed.
    @MainActor static var first: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(answer), to: nil, from: nil, for: nil)
        return found
    }
    @objc private func answer() { Self.found = self }
}

extension View {
    /// For a form with a copy of something from the library.
    func holdsSync(_ model: AppModel) -> some View { onAppear { model.openForms += 1 }.onDisappear { model.openForms -= 1 } }
}

/// Lower case, like the ids the web app makes.
func newId() -> String { UUID().uuidString.lowercased() }

extension Locator {
    var pageIndex: Int? { if case .pdf(let l) = self { l.pageIndex } else { nil } }
}
