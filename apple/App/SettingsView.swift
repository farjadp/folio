import FolioAI
import FolioCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var backup: URL?
    @State private var isWorking = false
    @State private var isRestoring = false
    @State private var isErasing = false
    @State private var size = 0
    @State private var sample: LocalizedStringKey?

    var body: some View {
        @Bindable var prefs = Preferences.shared
        NavigationStack {
            Form {
                Group {
                    Section { ThemePicker(theme: $prefs.theme)
                        Toggle("Color the pages of a PDF too", isOn: $prefs.tintsPages)
                        LabeledContent("First color for highlights") { ColorDots(color: $prefs.markColor) }
                    } header: { head("Colors") } footer: { foot("Colored pages are only a view. Your PDF does not change. At night, photos look reversed.") }

                    Section {
                        ForEach(InterfaceFont.allCases) { font in
                            Button { prefs.font = font } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(font.name).font(.folio(16)).foregroundStyle(Palette.text)
                                        Text(verbatim: "کتاب، قلم و کاغذ · Read. Think. Write. ۱۲۳").font(.sample(font, 17)).foregroundStyle(Palette.muted)
                                    }
                                    Spacer()
                                    if prefs.font == font { Image(systemName: "checkmark").foregroundStyle(Palette.ink) }
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(prefs.font == font ? .isSelected : [])
                        }
                        Picker("Text size", selection: $prefs.textSize) { ForEach(TextSize.allCases) { Text($0.name).tag($0) } }
                    } header: { head("Font") } footer: { foot("These change menus, notes and answers. The letters inside a PDF are fixed by its publisher; zoom with two fingers to enlarge them.") }

                    Section {
                        Picker("Page turning", selection: $prefs.turnStyle) { ForEach(TurnStyle.allCases) { Text($0.name).tag($0) } }
                        if room == .wide { Toggle("One page at a time", isOn: $prefs.singlePage) }
                        Toggle("Keep the screen on while reading", isOn: $prefs.staysAwake)
                        Toggle("Draw with a finger", isOn: $prefs.fingerDraws)
                        Button("App language") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    } header: { head("While you read") } footer: { foot(Preferences.hasPencil ? "Paper follows your finger; let go early and it falls back. When Reduce Motion is on in the device's settings, pages fade instead. When finger drawing is off, only Apple Pencil draws and a finger still turns the page. The language of Folio is chosen in the device's own settings." : "Paper follows your finger; let go early and it falls back. When Reduce Motion is on in the device's settings, pages fade instead. When finger drawing is on, the pen button in a book lets your finger write; put the pen away and the finger turns pages again. The language of Folio is chosen in the device's own settings.") }

                    Section {
                        Toggle("Sound of turning pages", isOn: $prefs.pageSound)
                        Picker("Background", selection: $prefs.ambience) { ForEach(Ambience.allCases) { Text($0.name).tag($0) } }
                        if prefs.pageSound || prefs.ambience != .off {
                            Slider(value: $prefs.volume, in: 0.05 ... 1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker.fill") } maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                        }
                        Button("Play a page", systemImage: "play.circle", action: playSample).accessibilityIdentifier("sample")
                        if let sample { Text(sample).font(.folio(14)).foregroundStyle(Palette.muted).accessibilityIdentifier("sample-result") }
                    } header: { head("Sound") } footer: { foot("The page sounds once, when it really turns. Silent Mode mutes Folio; it is the bell in Control Center. The background plays only while a book is open.") }

                    ServerSection()

                    AssistantSection()

                    Section {
                        Toggle("Count my reading", isOn: $prefs.keepsStatistics)
                        Picker("Daily goal", selection: $prefs.dailyGoal) {
                            Text("None").tag(0)
                            ForEach([10, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) minutes").tag($0) }
                        }
                        Button("See statistics") { model.show(.statistics) }
                        Button("Erase statistics", role: .destructive) { isErasing = true }.disabled(model.sessions.isEmpty)
                    } header: { head("Statistics") } footer: { foot("Counted on your device, for nobody but you.") }

                    Section {
                        Button { makeBackup() } label: {
                            HStack {
                                Text("Make a backup")
                                if isWorking { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(isWorking || (model.books.isEmpty && model.shelf.notebooks.isEmpty))
                        Button("Restore from a backup") { isRestoring = true }.disabled(isWorking)
                        LabeledContent("Library on this device") { Text(Int64(size), format: .byteCount(style: .file)) }
                    } header: { head("Backup") } footer: { foot("One file with your books, notebooks, notes, handwriting and statistics. It also opens in the web version, which does not show notebooks yet. It is not encrypted, and API keys are never in it.") }

                    Section {
                        LabeledContent("Version") { Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") }
                    } header: { head("Privacy") } footer: {
                        foot("Folio has no account, no ads and no tracking. Books and notes stay on this device. Two things can leave it, and only if you want: your library, sealed, to a server of your own, and text that you send to an AI provider yourself.")
                    }
                }
                .listRowBackground(Palette.sheet)
                .listRowSeparatorTint(Palette.line)
            }
            .font(.folio(16))
            .scrollContentBackground(.hidden)
            .background(Palette.ivory)
            .safeAreaInset(edge: .top, spacing: 0) {
                Text("Settings").screenTitle().padding(.horizontal, room.margin).padding(.vertical, room == .wide ? 16 : 10).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity).background(Palette.ivory)
            }
            .contentMargins(.horizontal, room.margin, for: .scrollContent)
            // A list that touches the side of the screen slides under the camera cutout, and its cards lose their corners.
            .padding(.horizontal, room == .low ? 1 : 0)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .background(Palette.ivory)
            .toolbar(.hidden)
        }
        .task(id: model.books.count) { size = await model.librarySize() }
        .onChange(of: prefs.volume) { Sound.shared.update() }
        .fileMover(isPresented: Binding { backup != nil } set: { if !$0 { backup = nil } }, file: backup) { _ in backup = nil }
        .fileImporter(isPresented: $isRestoring, allowedContentTypes: [UTType(filenameExtension: "folio") ?? .data, .data]) { result in
            guard case .success(let url) = result else { return }
            isWorking = true
            Task {
                await model.restore(from: url)
                isWorking = false
            }
        }
        .confirmationDialog("Erase all reading statistics?", isPresented: $isErasing, titleVisibility: .visible) {
            Button("Erase", role: .destructive) { model.deleteSessions() }
        } message: { Text("Books and notes stay. This cannot be undone.") }
    }

    private func playSample() {
        if !Sound.shared.playSample() {
            sample = "The device did not allow sound now. Another app may be using it, for example a call."
        } else if Sound.shared.deviceVolume == 0 {
            sample = "The volume of the device is at zero. Raise it with the volume buttons."
        } else {
            sample = "If you heard nothing, open Control Center and turn off Silent Mode (the bell), then check the volume and your headphones."
        }
    }

    private func makeBackup() {
        isWorking = true
        Task {
            backup = await model.makeBackup()
            isWorking = false
        }
    }
}

@MainActor func head(_ text: LocalizedStringKey) -> some View { Text(text).font(.folio(17, .semibold)).foregroundStyle(Palette.ink).textCase(nil) }
@MainActor func foot(_ text: LocalizedStringKey) -> some View { Text(text).font(.folio(13)).foregroundStyle(Palette.muted) }

private struct ThemePicker: View {
    @Binding var theme: Theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { ForEach(Theme.allCases, content: choice) }
            Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow { ForEach(Theme.allCases.prefix(2), content: choice) }
                GridRow { ForEach(Theme.allCases.suffix(2), content: choice) }
            }
        }
        .padding(.vertical, 8)
    }

    private func choice(_ t: Theme) -> some View {
        let paper = Paper.of(t)
        return Button { theme = t } label: {
            VStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: "Aa  آ").font(.system(size: 18, weight: .semibold, design: .serif)).foregroundStyle(paper.ink)
                    ForEach([1, 0.85, 0.6], id: \.self) { w in Rectangle().fill(paper.muted.opacity(0.55)).frame(width: 74 * w, height: 2) }
                }
                .padding(12).frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                .background(paper.sheet, in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme == t ? Palette.brass : Palette.line, lineWidth: theme == t ? 3 : 1))
                Text(t.name).font(.folio(14, theme == t ? .semibold : .regular)).foregroundStyle(Palette.text)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(t.name).accessibilityAddTraits(theme == t ? [.isButton, .isSelected] : .isButton)
    }
}

private struct AssistantSection: View {
    var body: some View {
        @Bindable var assistant = Assistant.shared
        Section {
            Toggle("Help from AI", isOn: $assistant.isOn).accessibilityIdentifier("ai")
            if assistant.isOn {
                ForEach(AIProvider.allCases) { provider in
                    NavigationLink { KeyView(provider: provider) } label: {
                        LabeledContent { Text(assistant.withKey.contains(provider) ? "Key saved" : "No key") } label: { Text(verbatim: provider.name) }
                    }
                    .accessibilityIdentifier(provider.rawValue)
                }
                if assistant.withKey.count > 1 {
                    Picker("Answers come from", selection: $assistant.provider) {
                        ForEach(AIProvider.allCases.filter(assistant.withKey.contains)) { Text(verbatim: $0.name).tag($0) }
                    }
                }
                if !assistant.withKey.isEmpty {
                    Picker("Answer in", selection: $assistant.language) { ForEach(Assistant.Language.allCases) { Text($0.name).tag($0) } }
                    if !assistant.allowed.isEmpty { Button("Ask me again before sending") { assistant.forgetPermissions() } }
                }
            }
        } header: { head("Artificial intelligence") } footer: {
            foot("Off by default. With a key of your own, you can explain, translate, summarize or ask about selected text, a page, a chapter or your notes. Look for the sparkles button. With an OpenAI or Google key, Folio can also draw a cover: hold a book in your library. Reading never needs it.")
        }
    }
}

/// One provider: its key and its model.
private struct KeyView: View {
    let provider: AIProvider
    @State private var key = ""
    @State private var isBusy = false
    @State private var message: (text: LocalizedStringKey, isError: Bool)?
    @State private var isDeleting = false
    @Environment(\.room) private var room
    private var assistant: Assistant { .shared }
    private var hasKey: Bool { assistant.withKey.contains(provider) }

    var body: some View {
        Form {
            Group {
                Section {
                    SecureField(hasKey ? "Paste a new key to replace the old one" : "Paste your key here", text: $key)
                        .textContentType(nil).autocorrectionDisabled().textInputAutocapitalization(.never).environment(\.layoutDirection, .leftToRight)
                        .accessibilityIdentifier("key")
                    Button(action: add) {
                        HStack {
                            Text("Check and save")
                            if isBusy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isBusy || cleaned.isEmpty)
                    if hasKey {
                        Button("Test the saved key", action: test).disabled(isBusy)
                        Button("Delete the key", role: .destructive) { isDeleting = true }.disabled(isBusy)
                    }
                    if let message {
                        Label(message.text, systemImage: message.isError ? "exclamationmark.triangle" : "checkmark.circle")
                            .foregroundStyle(message.isError ? Palette.danger : Palette.text)
                            .accessibilityElement(children: .ignore).accessibilityLabel(message.text).accessibilityIdentifier("key-message")
                    }
                } header: { head("Key") } footer: {
                    foot("Kept in the Keychain of this device only. It is not in backups, not in iCloud and never shown again. Checking it sends no text and costs nothing.")
                }
                Section {
                    Picker("Model", selection: Binding { assistant.model(of: provider) } set: { assistant.setModel($0, of: provider) }) {
                        ForEach(provider.models, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    Link(destination: provider.keyPage) { Label("Make a key on the provider's site", systemImage: "arrow.up.forward.square") }
                } header: { head("Model") } footer: { foot(note) }
            }
            .listRowBackground(Palette.sheet)
        }
        .font(.folio(16))
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, room.margin, for: .scrollContent)
        // A list that touches the side of the screen slides under the camera cutout, and its cards lose their corners.
        .padding(.horizontal, room == .low ? 1 : 0)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .background { Palette.ivory.ignoresSafeArea() }
        .navigationTitle(Text(verbatim: provider.name)).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible)
        .confirmationDialog("Delete this key?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do {
                    try assistant.deleteKey(of: provider)
                    message = ("The key is deleted from this device. To stop it everywhere, delete it on the provider's site too.", false)
                } catch { message = (Assistant.explain(error), true) }
            }
        }
    }

    private var note: LocalizedStringKey {
        switch provider {
        case .anthropic: "Each question costs money on your account. Opus 5.6 and Fable 5.2 work only on accounts where Anthropic keeps requests for 30 days. When a safety check stops the chosen model, Anthropic may let another Claude model answer."
        case .openai: "Each question costs money on your account. Folio asks OpenAI not to store the answer for later use."
        case .gemini: "Google has free and paid keys. With a free key, Google may use what you send to improve its products. Folio asks Google not to store the conversation."
        }
    }

    private var cleaned: String { key.filter { !$0.isWhitespace } }

    private func add() {
        let new = cleaned
        run {
            let checked = try await assistant.addKey(new, for: provider)
            key = ""
            return checked ? "The key works and is saved." : "The key is saved, but it could not be checked now. Test it when you are online."
        }
    }
    private func test() {
        run {
            try await assistant.test(provider)
            return "The key works."
        }
    }
    private func run(_ work: @escaping () async throws -> LocalizedStringKey) {
        isBusy = true
        message = nil
        Task {
            do { message = (try await work(), false) } catch { message = (Assistant.explain(error), true) }
            isBusy = false
        }
    }
}
