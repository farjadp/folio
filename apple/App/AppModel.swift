import FolioCore
import FolioLibrary
import SwiftUI

@MainActor @Observable
final class AppModel {
    struct Notice {
        var title: LocalizedStringKey
        var text: LocalizedStringKey
        var book: Book?
    }

    private(set) var books: [Book] = []
    private(set) var positions: [String: ReadingPosition] = [:]
    private(set) var openBook: Book?
    /// nil when nothing is being imported.
    private(set) var importProgress: Double?
    private(set) var notice: Notice?
    var showsNotice = false
    /// False when the library itself cannot be opened. Importing is then off, so nothing is written over.
    private(set) var isReady = false

    private var library: Library?
    private var queue: [URL] = []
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

    func open(_ book: Book) { openBook = book }
    func closeBook() { openBook = nil }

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
