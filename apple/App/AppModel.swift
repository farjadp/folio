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
    private(set) var bookmarks: [Bookmark] = []
    private(set) var annotations: [Annotation] = []
    private(set) var sessions: [ReadingSession] = []
    /// nil when nothing is being imported.
    private(set) var importProgress: Double?
    private(set) var notice: Notice?
    var showsNotice = false
    /// False when the library itself cannot be opened. Importing is then off, so nothing is written over.
    private(set) var isReady = false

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
                try? await Task.sleep(for: .seconds(6))
                importFiles([URL(filePath: path)])
            }
        }
        for path in (ProcessInfo.processInfo.environment["FOLIO_TEST_OPEN"] ?? "").split(separator: "|") { receive(URL(filePath: String(path))) }
        if ProcessInfo.processInfo.environment["FOLIO_TEST_PICKER_FAILS"] != nil { picked(.failure(CocoaError(.fileReadNoPermission))) }
        #endif
        runQueue()
    }

    func file(of book: Book) -> URL? { library?.file(of: book.edition) }

    func open(_ book: Book, at page: Int? = nil) {
        target = page
        openBook = book
    }
    func show(_ screen: Screen) {
        self.screen = screen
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

    func ink(of book: Book) async -> [InkStroke] { (try? await library?.ink(of: book.edition.id)) ?? [] }
    func changeInk(add: [InkStroke], remove: [String]) { write { try await $0.changeInk(add: add, remove: remove) } }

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
            say("The backup is restored", "Books added: \(added.books). Notes added or updated: \(added.notes). What you already had is still here.")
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

    private func write(_ work: @escaping (Library) async throws -> Void) {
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
            guard let type = types.first(where: { $0.conforms(to: .pdf) }) ?? types.first(where: { $0.conforms(to: .data) }) else {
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
            var lines = refused.prefix(6).map { "\u{2068}\($0.name)\u{2069}: " + String(localized: Self.reason($0.reason)) }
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
        books = try await library.books()
        positions = try await library.positions()
        bookmarks = try await library.bookmarks()
        annotations = try await library.annotations()
        sessions = try await library.sessions()
    }

    private func explain(_ reason: LibraryError?) { say("This file was not added", Text(Self.reason(reason))) }

    private static func reason(_ error: LibraryError?) -> LocalizedStringResource {
        switch error {
        case .epubNotYet: "Folio for iPad opens PDF for now. EPUB works in the web version and comes here next."
        case .unsupported: "It is not a PDF."
        case .corrupt: "The PDF is damaged and cannot be read."
        case .password: "This PDF has a password. Save a copy without it and add that copy."
        case .noSpace: "The device is out of space."
        case .unreadable: "The file could not be read. If it is in iCloud Drive, download it first."
        default: "Something went wrong while saving. Try again."
        }
    }

    private func say(_ title: LocalizedStringKey, _ text: LocalizedStringKey) { say(title, Text(text)) }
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

/// Lower case, like the ids the web app makes.
func newId() -> String { UUID().uuidString.lowercased() }

extension Locator {
    var pageIndex: Int? { if case .pdf(let l) = self { l.pageIndex } else { nil } }
}
