import FolioCore
import FolioLibrary
import FolioSync
import SwiftUI

/// The reader's own server, if there is one. Until it is connected, nothing here uses the network.
@MainActor @Observable
final class Server {
    private(set) var status = Status()
    /// nil until the library is open.
    private(set) var sync: FolioSync?
    @ObservationIgnored private var isActive = false

    /// This library belongs to a server, also while sync is paused.
    var isConnected: Bool { [.off, .idle, .syncing, .waiting].contains(status.phase) }

    func begin(_ model: AppModel, _ library: Library) {
        var service = "com.ashavid.folio.sync"
        if let name = Preferences.testName { service += ".\(name)" }
        var options = FolioSyncOptions(library: library, files: library, secrets: KeychainSecrets(service: service), deviceName: UIDevice.current.model) { file, arrival in
            // The address and the title come from outside. The import reads the bytes and trusts nothing else.
            do {
                switch try await library.importFile(at: file, name: arrival.fileName, address: arrival.source) {
                case .added:
                    await model.arrived(arrival.title)
                    return .added
                case .duplicate: return .alreadyHere
                }
            } catch let error as LibraryError where [.unsupported, .corrupt, .password, .drm, .tooLarge].contains(error) {
                await model.arrived(arrival.title, refused: error)
                return .refused
            }
        }
        options.mayWrite = { await model.waitForHand() }
        options.didWrite = { await model.follow($0) }
        options.onStatus = { new in Task { @MainActor in self.status = new } }
        sync = FolioSync(options)
        Task { await sync?.refresh() }
        if isActive { start() }
    }

    func start() {
        isActive = true
        Task { await sync?.start() }
    }
    /// What is running gets the short time that the system gives every app. There is no background mode.
    func stop() {
        isActive = false
        guard let sync else { return }
        let app = UIApplication.shared
        var pass = UIBackgroundTaskIdentifier.invalid
        let work = Task {
            await sync.stop()
            if isConnected, status.phase != .off { await sync.syncNow() }
            app.endBackgroundTask(pass)
            pass = .invalid
        }
        pass = app.beginBackgroundTask(withName: "sync") {
            work.cancel()
            app.endBackgroundTask(pass)
            pass = .invalid
        }
    }
    func changed() { Task { await sync?.changed() } }

    func download(_ edition: Edition, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let sync else { return }
        try await sync.download(edition, progress: progress)
    }

    static func problem(of error: Error) -> Problem { (error as? RemoteError)?.problem ?? .failed }
    /// What went wrong and what the reader can do, in plain words.
    static func words(_ problem: Problem) -> LocalizedStringKey {
        switch problem {
        case .offline: "The server could not be reached. Your changes stay here until the connection is back."
        case .busy: "The server is not answering now. Folio tries again shortly."
        case .dayLimit: "The server's free share for today is used up. It goes on after midnight UTC, and nothing is lost."
        case .notConnected: "This device is no longer connected: it was removed on another device, or the server was emptied. The library here is safe."
        case .wrongCode: "This code does not fit the server. It may have been changed; get the new one from a connected device."
        case .notSetUp: "The server has no setup value yet. First enter it in Cloudflare under the name OWNER."
        case .inUse: "This server holds another library."
        case .libraryChanged: "The library on the server was replaced. Sync again."
        case .full: "The server is full. Everything stays on your devices, but new notes are not sent."
        case .filesFull: "The server has no room for more book files. Notes go on syncing."
        case .noFiles: "This server keeps no files (R2 is off). Notes, reading places and book details sync; the files themselves do not."
        case .notUploaded: "The file of this book is not on the server yet. Open Folio on the device that has it, so that it is sent."
        case .notAllowed: "The server did not allow this."
        case .damaged: "Something arrived damaged and was put aside. Folio tries again."
        case .noSpace: "The device is out of space."
        case .locked: "The Keychain of this device could not be opened. Unlock the device and try again."
        case .failed: "That did not work. Try again."
        }
    }
}

/// A book whose file is not here yet: fetches it, then the reader takes its place.
struct FetchView: View {
    @Environment(AppModel.self) private var model
    let book: Book
    @State private var done = 0.0
    @State private var problem: Problem?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 18) {
            Text(verbatim: book.title).font(.title(24, for: book.title)).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
            if !model.server.isConnected {
                Text("The file of this book is not on this device. Add the same file again, and your notes are back in it.").font(.folio(16)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            } else if let problem {
                Text(Server.words(problem)).font(.folio(16)).foregroundStyle(Palette.danger).multilineTextAlignment(.center).accessibilityIdentifier("fetch-problem")
                Button("Try again") { attempt += 1 }.buttonStyle(MainButton())
            } else {
                ProgressView(value: done) { Text("Fetching the book from your server…").font(.folio(15)).foregroundStyle(Palette.muted) }.tint(Palette.brass).frame(maxWidth: 340)
            }
            Button("Go to the library") { model.show(.library) }.buttonStyle(QuietButton())
        }
        .frame(maxWidth: 460).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ivory)
        .task(id: attempt) {
            guard model.server.isConnected else { return }
            (problem, done) = (nil, 0)
            do { try await model.fetch(book) { now in Task { @MainActor in done = now } } } catch {
                if !Task.isCancelled { problem = Server.problem(of: error) }
            }
        }
    }
}
