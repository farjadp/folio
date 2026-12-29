import FolioSync
import SwiftUI
import UniformTypeIdentifiers

private let guide = URL(string: "https://github.com/farjadp/folio/blob/main/services/sync/README.md")!

/// One line in Settings. The rest is a page of its own.
struct ServerSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            NavigationLink { ServerView() } label: {
                LabeledContent("Your own server") { Text(model.server.status.summary) }
            }
            .accessibilityIdentifier("server")
        } header: { head("Several devices") } footer: {
            foot("Optional. A small server that you run yourself can keep your books and notes the same on all your devices.")
        }
    }
}

private extension Status {
    var summary: LocalizedStringKey {
        switch phase {
        case .notConnected, .remembered, .otherServer: "Not connected"
        case .off: "Paused"
        case .idle: pending > tooLarge ? "Waiting" : "In sync"
        case .syncing: "Syncing…"
        case .waiting: "Waiting"
        }
    }
}

/// What a button has to say after it was pressed.
private struct Said: Equatable {
    var text: LocalizedStringKey
    var isError = false
}
private struct SaidView: View {
    let said: Said?
    var id = "server-message"
    var body: some View {
        if let said {
            Label(said.text, systemImage: said.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(said.isError ? Palette.danger : Palette.text)
                .accessibilityElement(children: .ignore).accessibilityLabel(said.text).accessibilityIdentifier(id)
        }
    }
}

struct ServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var said: Said?
    private var server: Server { model.server }

    var body: some View {
        ScrollViewReader { place in
            Form {
                Group {
                    Section {
                        Text("If you read on several devices, a small server that you run yourself keeps your books, notes and reading places the same on all of them. It is optional, and Folio is complete without it.")
                            .foregroundStyle(Palette.text).id("top")
                        SaidView(said: said ?? (server.isConnected ? nil : server.status.problem.map { Said(text: Server.words($0), isError: true) }))
                    }
                    if let sync = server.sync {
                        switch server.status.phase {
                        case .remembered: RememberedSection(sync: sync, said: $said)
                        case .otherServer: OtherServerSection(sync: sync, said: $said)
                        case .notConnected: ConnectSections(sync: sync, said: $said)
                        // The Keychain could not be read, so it is not known yet whether there is a server.
                        case .waiting where server.status.server == nil: Section { Button("Try again") { Task { await sync.refresh() } } }
                        default: ConnectedSections(sync: sync, said: $said) { withAnimation { place.scrollTo("top", anchor: .top) } }
                        }
                    }
                    Section {} footer: {
                        foot("Everything is sealed on this device before it is sent; the server cannot read it. The connection code is kept in the Keychain of this device only, not in backups and not in iCloud. Sync is not a backup: a note that you delete is deleted on every device.")
                    }
                }
                .listRowBackground(Palette.sheet)
                .listRowSeparatorTint(Palette.line)
            }
            // The answer stands at the top, and the button that asked may be far below.
            .onChange(of: said) { if said != nil { withAnimation { place.scrollTo("top", anchor: .top) } } }
            // Another page now, and its first lines count: after set-up they are the code to keep.
            .onChange(of: server.isConnected) { place.scrollTo("top", anchor: .top) }
        }
        .font(.folio(16))
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, room.margin, for: .scrollContent)
        // A list that touches the side of the screen slides under the camera cutout, and its cards lose their corners.
        .padding(.horizontal, room == .low ? 1 : 0)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .background { Palette.ivory.ignoresSafeArea() }
        .navigationTitle("Your own server").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible)
        .toolbarBackground(Palette.ivory, for: .navigationBar).toolbarBackground(.visible, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
    }
}

/// A row that works for a moment.
private struct WorkButton: View {
    let title: LocalizedStringKey
    var role: ButtonRole?
    let isBusy: Bool
    let action: () -> Void
    var body: some View {
        Button(role: role, action: action) {
            HStack {
                Text(title)
                if isBusy { Spacer(); ProgressView() }
            }
        }
    }
}

// MARK: Not connected

/// A sheet or a question hangs on the one row that opens it. On a section it would hang on every row, and they would close each other.
private struct ConnectSections: View {
    @Environment(\.openURL) private var openURL
    let sync: FolioSync
    @Binding var said: Said?
    @State private var code = ""
    @State private var address = ""
    @State private var setup: String?
    @State private var isBusy = false
    @State private var isScanning = false
    /// What was typed for a server that holds another library.
    @State private var replacing: Try?
    /// The answer to the first question; the second one follows.
    @State private var isSure: Try?

    private struct Try: Equatable {
        var typed: String
        /// With a setup value, not with a code.
        var isFirst: Bool
    }

    var body: some View {
        Section {
            TextField("Connection code", text: $code, prompt: Text(verbatim: "https://…/#XXXXX-XXXXX-XXXXX-XXXXX-XXXXX"), axis: .vertical).codeField().accessibilityIdentifier("code")
                .onSubmit { enter(code) }
            Button("Scan the QR code", systemImage: "qrcode.viewfinder") { isScanning = true }.disabled(isBusy)
                .sheet(isPresented: $isScanning) {
                    QrScanner { text in
                        code = text
                        enter(text)
                    }
                }
            WorkButton(title: "Connect", isBusy: isBusy && setup == nil) { enter(code) }.disabled(isBusy || code.trimmed.isEmpty).accessibilityIdentifier("connect")
        } header: { head("Connect this device") } footer: { foot("A connected device shows the code under “Add a device”. The camera is used only while you scan.") }

        Section {
            if let setup {
                Text("1. Copy this value to the computer where you set up the server.")
                CodeText(text: setup, label: "Setup value")
                HStack(spacing: 24) {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = setup }.accessibilityIdentifier("copy-setup")
                    ShareLink(item: setup) { Label("Send", systemImage: "square.and.arrow.up") }
                }
                .buttonStyle(.borderless)
                VStack(alignment: .leading, spacing: 8) {
                    Text("2. In Cloudflare, give it to your server under the name OWNER.")
                    Link("Set-up guide", destination: guide).font(.folio(15, .medium))
                }
                Text("3. Enter the address of your server and connect. Then you see your connection code.")
                TextField("Server address", text: $address, prompt: Text(verbatim: "folio-sync.example.workers.dev")).codeField().keyboardType(.URL).accessibilityIdentifier("address")
                    .onSubmit { begin() }
                WorkButton(title: "Done, connect", isBusy: isBusy, action: begin).disabled(isBusy || address.trimmed.isEmpty)
                    .confirmationDialog("This server holds another library", isPresented: Binding { replacing != nil } set: { if !$0 { replacing = nil } }, titleVisibility: .visible, presenting: replacing) { this in
                        Button("Erase it and start again", role: .destructive) { isSure = this }
                    } message: { _ in Text("It was made with another code. If you go on, everything on the server is erased for good and the library on this device takes its place.") }
                    .alert("Erase the library on the server?", isPresented: Binding { isSure != nil } set: { if !$0 { isSure = nil } }, presenting: isSure) { this in
                        Button("Erase it", role: .destructive) { connect(this, replace: true) }
                        Button("Cancel", role: .cancel) {}
                    } message: { _ in Text("This cannot be undone. Notes that are only on the server are lost.") }
            } else {
                Button("Set up a new server") {
                    Task {
                        do { setup = try await sync.prepareServer() } catch { said = Said(text: Server.words(Server.problem(of: error)), isError: true) }
                    }
                }
            }
        } header: { head("Is the server new?") } footer: { foot("If no device is connected yet, start here. The server runs in your own free Cloudflare account. Book files need R2, for which Cloudflare may ask for a payment card; notes work without it.") }
    }

    private func enter(_ typed: String) {
        switch Connection(typed) {
        case .library: connect(Try(typed: typed, isFirst: false))
        case .add: said = Said(text: "This code is for a browser extension and does not open the library.", isError: true)
        case nil: said = Said(text: "This is not a connection code. It begins with the address of the server and ends with five groups of five characters.", isError: true)
        }
    }
    private func begin() {
        guard let url = serverAddress(address) else { return said = Said(text: "This is not the address of a server. It looks like folio-sync.example.workers.dev.", isError: true) }
        connect(Try(typed: url, isFirst: true))
    }
    private func connect(_ this: Try, replace: Bool = false) {
        guard !isBusy else { return }
        (isBusy, said) = (true, nil)
        UIResponder.first?.resignFirstResponder()
        Task {
            // Before the page changes: a new library has a code that nobody has seen yet.
            if this.isFirst { Preferences.shared.codeIsUnsaved = true }
            do {
                let now = try await sync.connect(this.typed, takeOver: replace, replace: replace)
                if this.isFirst, now.phase == .otherServer { Preferences.shared.codeIsUnsaved = false }
            } catch {
                if this.isFirst { Preferences.shared.codeIsUnsaved = false }
                let problem = Server.problem(of: error)
                if problem == .inUse, this.isFirst {
                    replacing = this
                } else if problem == .wrongCode, this.isFirst {
                    said = Said(text: "OWNER on the server does not fit this device. Copy the value again and enter it in Cloudflare.", isError: true)
                } else {
                    said = Said(text: Server.words(problem), isError: true)
                }
            }
            isBusy = false
        }
    }
}

/// The app was removed and installed again. The Keychain kept the connection.
private struct RememberedSection: View {
    let sync: FolioSync
    @Binding var said: Said?
    @State private var isBusy = false

    var body: some View {
        Section {
            Text("This device was connected before Folio was removed. You can connect it again without a code. Your books and notes then come back from the server.")
            WorkButton(title: "Connect again", isBusy: isBusy) { run { _ = try await sync.connectAgain() } }
            Button("Forget this server") { run { try await sync.disconnect() } }
        } header: { head("Connect this device") }
        .disabled(isBusy)
    }
    private func run(_ work: @escaping () async throws -> Void) {
        (isBusy, said) = (true, nil)
        Task {
            do { try await work() } catch { said = Said(text: Server.words(Server.problem(of: error)), isError: true) }
            isBusy = false
        }
    }
}

private struct OtherServerSection: View {
    let sync: FolioSync
    @Binding var said: Said?
    @State private var isBusy = false

    var body: some View {
        Section {
            Text("This library was in sync with another server before. If you go on, it is joined with the library on this server. Nothing is removed from this device.")
            WorkButton(title: "Join with this server", isBusy: isBusy) { run(true) }
            Button("No, go back") { run(false) }
        } header: { head("Another server") }
        .disabled(isBusy)
    }
    private func run(_ takeOver: Bool) {
        (isBusy, said) = (true, nil)
        Task {
            do { try await sync.decideOtherServer(takeOver: takeOver) } catch { said = Said(text: Server.words(Server.problem(of: error)), isError: true) }
            isBusy = false
        }
    }
}

// MARK: Connected

private struct ConnectedSections: View {
    @Environment(AppModel.self) private var model
    let sync: FolioSync
    @Binding var said: Said?
    let goUp: () -> Void
    @State private var devices: [Device]?
    @State private var devicesProblem: Problem?
    @State private var removing: Device?
    @State private var isBusy = false
    /// On the screen until it is closed. nil text: another device has changed the code.
    @State private var shown: (isExtension: Bool, text: String?)?
    @State private var isChanging = false
    @State private var isLeaving = false
    @State private var isErasing = false
    @State private var isSureToErase = false
    private var prefs: Preferences { .shared }
    private var status: Status { model.server.status }

    var body: some View {
        if prefs.codeIsUnsaved { KeepCodeSection(sync: sync) }

        Section {
            LabeledContent("State") { Text(state) }.accessibilityElement(children: .combine).accessibilityIdentifier("state")
                // Again when the server can be reached again.
                .task(id: status.problem) { await list() }
            if let last = status.lastSyncedAt.flatMap({ try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }) {
                LabeledContent("Last sync") { Text(last, format: .dateTime.day().month().hour().minute()) }
            } else {
                LabeledContent("Last sync") { Text("Not yet") }
            }
            LabeledContent("Waiting to be sent") { if status.pending > 0 { Text("\(status.pending)") } else { Text("Nothing") } }.accessibilityElement(children: .combine).accessibilityIdentifier("to-send")
            LabeledContent("Server address") { Text(verbatim: status.server?.replacingOccurrences(of: "https://", with: "") ?? "").environment(\.layoutDirection, .leftToRight) }
            if status.phase == .off {
                Button("Resume sync") { run { try await sync.turnOn() } }
            } else {
                WorkButton(title: "Sync now", isBusy: status.phase == .syncing) { Task { await sync.syncNow() } }.disabled(status.phase == .syncing)
                Button("Pause sync") { run { try await sync.turnOff() } }.disabled(isBusy)
            }
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in Text(note).font(.folio(14)).foregroundStyle(Palette.muted) }
            if let problem = status.problem {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Server.words(problem)).foregroundStyle(problem == .noFiles ? Palette.muted : Palette.danger)
                    if let at = status.retryAt { Text("Tries again at \(at.formatted(.dateTime.hour().minute())).").foregroundStyle(Palette.muted) }
                }
                .font(.folio(14)).accessibilityElement(children: .combine).accessibilityIdentifier("problem")
            }
        } header: { head("State") }

        Section {
            if let devices {
                ForEach(devices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            if let name = device.name { Text(verbatim: name) } else { Text("No name") }
                            Group {
                                if device.isThisOne { Text("This device") } else if device.isExtension { Text("Browser extension, can only add books") } else {
                                    Text("Last seen \(device.seen.formatted(.dateTime.day().month().year()))")
                                }
                            }
                            .font(.folio(13)).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if !device.isThisOne {
                            Button("Remove", role: .destructive) { removing = device }.buttonStyle(.borderless).foregroundStyle(Palette.danger).frame(minHeight: 44)
                                .confirmationDialog("Remove this device?", isPresented: Binding { removing?.id == device.id } set: { if !$0 { removing = nil } }, titleVisibility: .visible) {
                                    Button("Remove this device", role: .destructive) {
                                        run {
                                            try await sync.removeDevice(device.id)
                                            await list()
                                            say("Device removed. If it was lost or stolen, change the connection code too.")
                                        }
                                    }
                                } message: { Text("It will no longer reach the server. What it already has stays on it.") }
                        }
                    }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("device")
                }
            } else if let devicesProblem {
                Text(Server.words(devicesProblem)).foregroundStyle(Palette.danger)
                Button("Try again") { Task { await list() } }
            } else {
                Text("Loading…").foregroundStyle(Palette.muted)
            }
        } header: { head("Devices") }

        Section {
            if let shown {
                if let text = shown.text {
                    Text(shown.isExtension ? "Enter this code in the extension. It can only add books and sees nothing. The code is not shown again." : "Enter or scan this code on the next device. Whoever has it can see the whole library.")
                    SecretText(text: text, label: shown.isExtension ? "Add code" : "Connection code", hasQr: !shown.isExtension)
                } else {
                    Text("The code was changed on another device. Get the new one there.")
                }
                Button("Close") { self.shown = nil }
            } else {
                Button("Show the connection code", systemImage: "qrcode") { run { shown = (false, try await sync.connectionCode()) } }
                Button("Add a browser extension", systemImage: "puzzlepiece.extension") {
                    run {
                        shown = (true, try await sync.addExtension(String(localized: "Browser extension")))
                        await list()
                    }
                }
                Button("Change the connection code", systemImage: "arrow.triangle.2.circlepath") { isChanging = true }.disabled(prefs.codeIsUnsaved)
                    .confirmationDialog("Change the connection code?", isPresented: $isChanging, titleVisibility: .visible) {
                        Button("Make a new code") {
                            run {
                                _ = try await sync.changeCode()
                                // The old one was kept somewhere; the new one is not yet.
                                prefs.codeIsUnsaved = true
                                goUp()
                            }
                        }
                    } message: { Text("The present code will connect no new device. Connected devices stay connected.") }
            }
        } header: { head("Add a device") } footer: { if status.problem == .noFiles { foot("The extension cannot send books until R2 is turned on for your server.") } }
        .disabled(isBusy)

        Section {
            Button("Disconnect") { isLeaving = true }
                .confirmationDialog("Disconnect this device?", isPresented: $isLeaving, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { leave("Disconnected. Your library is still here.") { try await sync.disconnect() } }
                } message: { Text("Books and notes stay on this device and no longer sync. The copy on the server stays too.") + absent }
            Button("Delete everything on my server", role: .destructive) { isErasing = true }.foregroundStyle(Palette.danger)
                .confirmationDialog("Delete everything on your server?", isPresented: $isErasing, titleVisibility: .visible) {
                    Button("Delete everything", role: .destructive) { isSureToErase = true }
                } message: { Text("All notes, files and devices are deleted from the server. Every device keeps its own library.") + absent }
                .alert("Are you sure?", isPresented: $isSureToErase) {
                    Button("Delete it all from the server", role: .destructive) { leave("The server is empty. The library on this device is untouched.") { try await sync.eraseServer() } }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("This cannot be undone. All your devices stop syncing.") }
        } header: { head("Disconnect and delete") } footer: { foot("Books and notes on this device stay in both cases.") }
        .disabled(isBusy)
    }

    /// Books that will not open once the server is gone.
    private var absent: Text { model.missing.isEmpty ? Text(verbatim: "") : Text(verbatim: "\n\n") + Text("Books whose file is not on this device will not open after that: \(model.missing.count).") }

    private var state: LocalizedStringKey {
        switch status.phase {
        case .off: "Paused. Nothing is sent or fetched."
        case .syncing: "Syncing…"
        case .idle where status.pending <= status.tooLarge: "Everything is in sync"
        default: "Waiting"
        }
    }
    private var notes: [LocalizedStringKey] {
        var all: [LocalizedStringKey] = []
        if status.phase == .idle, status.filesPending, status.problem == nil { all.append("Some files are still to be sent.") }
        if !model.missing.isEmpty { all.append("Books whose file is not on this device yet: \(model.missing.count). Each one is downloaded when you open it.") }
        if status.arrivalsWaiting > 0 { all.append("Books from the extension that are not added yet: \(status.arrivalsWaiting).") }
        if status.unread > 0 { all.append("Records on the server that this version cannot read and leaves alone: \(status.unread). Folio may need an update.") }
        if status.tooLarge > 0 { all.append("Too large for the server, kept only here: \(status.tooLarge).") }
        return all
    }

    private func say(_ text: LocalizedStringKey, isError: Bool = false) {
        said = Said(text: text, isError: isError)
        goUp()
    }
    private func list() async {
        do { (devices, devicesProblem) = (try await sync.devices(), nil) } catch { if !Task.isCancelled { devicesProblem = Server.problem(of: error) } }
    }
    private func run(_ work: @escaping () async throws -> Void) {
        (isBusy, said) = (true, nil)
        Task {
            do { try await work() } catch { say(Server.words(Server.problem(of: error)), isError: true) }
            isBusy = false
        }
    }
    private func leave(_ done: LocalizedStringKey, _ work: @escaping () async throws -> Void) {
        run {
            try await work()
            prefs.codeIsUnsaved = false
            say(done)
        }
    }
}

/// After set-up and after a change of the code, until the reader has shown that it is kept somewhere.
private struct KeepCodeSection: View {
    let sync: FolioSync
    @State private var code: String?
    @State private var isGone = false
    @State private var problem: Problem?
    @State private var end = ""
    @State private var isWrong = false

    var body: some View {
        Section {
            Text("It is the only way to open the library on your next device. If the code and every device are lost, nobody can open what is on the server. Keep it on paper or in your password manager.")
                .task { await load() }
            if let code {
                SecretText(text: code, label: "Connection code", hasQr: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("To be sure, type the last five characters of the code you kept.")
                    TextField("Last five characters", text: $end, prompt: Text(verbatim: "XXXXX")).codeField().accessibilityIdentifier("code-end")
                        .onChange(of: end) { isWrong = false }
                        .onSubmit(check)
                }
                if isWrong { SaidView(said: Said(text: "That is not the same as the code. Look again.", isError: true), id: "code-wrong") }
                Button("I have kept it", action: check).disabled(end.trimmed.isEmpty)
            } else if isGone {
                Text("The code was changed on another device. Get the new one there.")
                Button("Close") { Preferences.shared.codeIsUnsaved = false }
            } else if let problem {
                Text(Server.words(problem)).foregroundStyle(Palette.danger)
                Button("Try again") { Task { await load() } }
            } else {
                Text("Loading…").foregroundStyle(Palette.muted)
            }
        } header: { head("Keep your connection code") }
    }
    private func load() async {
        problem = nil
        do {
            code = try await sync.connectionCode()
            isGone = code == nil
        } catch { if !Task.isCancelled { problem = Server.problem(of: error) } }
    }
    private func check() {
        guard let code else { return }
        // The alphabet of the code has no I, L, O or U, so those letters can only be a slip of the pen.
        let typed = end.uppercased().filter { $0.isLetter || $0.isNumber }.replacing("O", with: "0").replacing("I", with: "1").replacing("L", with: "1")
        if typed == code.suffix(5) { Preferences.shared.codeIsUnsaved = false } else { isWrong = true }
    }
}

// MARK: Codes

/// Whoever reads this can open the library. So it is away while the app is not in front, also in the picture that the system takes for its list of open
/// apps, and a copy of it does not leave the device and is gone after two minutes.
private struct SecretText: View {
    let text: String
    let label: LocalizedStringKey
    let hasQr: Bool
    @Environment(\.scenePhase) private var phase
    @State private var isCopied = false

    var body: some View {
        if phase == .active {
            VStack(alignment: .leading, spacing: 14) {
                if hasQr { QrCode(text: text).frame(maxWidth: .infinity) }
                CodeText(text: text, label: label)
                HStack(spacing: 12) {
                    Button("Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
                        isCopied = true
                    }
                    .buttonStyle(.borderless)
                    if isCopied { Text("Copied for two minutes.").font(.folio(14)).foregroundStyle(Palette.muted) }
                }
            }
        } else {
            Text("Hidden").foregroundStyle(Palette.muted)
        }
    }
}

private struct CodeText: View {
    let text: String
    let label: LocalizedStringKey
    var body: some View {
        Text(verbatim: text).font(.system(size: 15, design: .monospaced)).foregroundStyle(Palette.text).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).environment(\.layoutDirection, .leftToRight)
            .padding(12).background(Palette.raised, in: .rect(cornerRadius: 8))
            .accessibilityLabel(label).accessibilityValue(Text(verbatim: text)).accessibilityIdentifier("secret")
    }
}

private extension View {
    func codeField() -> some View {
        font(.system(size: 16, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never).textContentType(nil).environment(\.layoutDirection, .leftToRight).submitLabel(.go)
    }
}
private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }
