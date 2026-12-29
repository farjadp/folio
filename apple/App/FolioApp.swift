import FolioLibrary
import SwiftUI

@main
struct FolioApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
                // Without this, every book sent from another app opens one more window.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { url in
                    if url.pathExtension.lowercased() == "folio" { Task { await model.restore(from: url) } } else { model.receive(url) }
                }
        }
        .onChange(of: phase) { _, now in
            if now == .active { model.server.start() } else if now == .background { model.server.stop() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var isTyping = false

    var body: some View {
        @Bindable var model = model
        // One shape for every size. An iPad window that becomes narrow keeps the open book as it is.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if room == .wide, !model.isFocused { Rail() }
                Group {
                    if let book = model.openBook, model.missing.contains(book.id) {
                        FetchView(book: book).id(book.id)
                    } else if let book = model.openBook, book.edition.format == .epub {
                        EpubReaderView(book: book, file: model.file(of: book), start: model.passage ?? model.positions[book.edition.id]?.locator.passage)
                            .id("\(book.id) \(book.direction.rawValue) \(model.passage?.href ?? "") \(model.passage?.start ?? -1)")
                    } else if let book = model.openBook {
                        ReaderView(book: book, file: model.file(of: book), start: model.target ?? model.positions[book.edition.id]?.locator.pageIndex)
                            .id("\(book.id) \(book.direction.rawValue) \(model.target ?? -1)")
                    } else if let open = model.shelf.open {
                        NotebookView(open: open).id(open.id)
                    } else {
                        switch model.screen {
                        case .library: LibraryRoom()
                        case .notes: NotesView()
                        case .statistics: StatisticsView()
                        case .settings: SettingsView()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // An open book or notebook has bars of its own and needs all the height.
            if room != .wide, model.openBook == nil, model.shelf.open == nil, !isTyping { TabRow() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
        .background(Palette.ivory.ignoresSafeArea())
        .tint(Palette.ink)
        .toggleStyle(SwitchToggleStyle(tint: Palette.brass))
        .preferredColorScheme(Preferences.shared.theme == .dark ? .dark : .light)
        .statusBarHidden(model.isFocused)
        .overlay(alignment: .bottom) { ZStack { banner }.animation(.easeOut(duration: 0.25), value: model.banner == nil) }
        #if DEBUG
        .overlay(alignment: .bottom) { if SoundProbe.isOn { SoundProbeView() } }
        #endif
        .alert(model.notice?.title ?? "", isPresented: $model.showsNotice, presenting: model.notice) { notice in
            if let book = notice.book { Button("Read it") { model.open(book) } }
            Button(notice.book == nil ? "OK" : "Close", role: .cancel) {}
        } message: { $0.text }
    }

    /// Says that a book is on its way or has arrived, wherever the reader is. The library has its own bar with a Cancel button.
    @ViewBuilder private var banner: some View {
        let isAdding = model.importProgress != nil && (model.openBook != nil || model.screen != .library)
        if isAdding || model.banner != nil {
            HStack(spacing: 10) {
                if isAdding { ProgressView().tint(Palette.onNavy) } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.brass).accessibilityHidden(true) }
                Group { if isAdding { Text("Adding the book…") } else if let text = model.banner { Text(text) } }.font(.folio(16, .medium))
            }
            .foregroundStyle(Palette.onNavy)
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(Palette.navy, in: .capsule)
            .padding(.bottom, 72)
            .allowsHitTesting(false)
            .transition(.opacity)
            .accessibilityElement(children: .combine).accessibilityIdentifier("banner")
        }
    }
}

/// The rail, lying at the bottom of a small screen.
private struct TabRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room

    var body: some View {
        HStack(spacing: 0) {
            item("Library", "books.vertical", .library)
            if let book = model.lastBook { button("Reading", "book", active: false) { model.open(book) } }
            item("Notes", "note.text", .notes)
            item("Statistics", "chart.bar", .statistics)
            item("Settings", "gearshape", .settings)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, room == .low ? 3 : 6)
        .background(Palette.navy)
        .accessibilityElement(children: .contain)
    }

    private func item(_ label: LocalizedStringKey, _ symbol: String, _ screen: AppModel.Screen) -> some View {
        button(label, symbol, active: model.screen == screen) { model.show(screen) }
    }

    private func button(_ label: LocalizedStringKey, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        let shape = room == .low ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 2))
        return Button(action: action) {
            shape {
                Image(systemName: symbol).font(.system(size: 18)).frame(height: 22)
                Text(label).font(.folio(11, .medium, max: 15)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: room == .low ? 44 : 50)
            .foregroundStyle(active ? Palette.navy : Palette.onNavy)
            .background(active ? Palette.brass : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
    }
}

private struct Rail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            Image("Mark").resizable().scaledToFit().frame(width: 44).accessibilityHidden(true)
            Text(verbatim: "FOLIO").font(.folio(11, .semibold)).kerning(1.2)
            Spacer(minLength: 8)
            item("Library", "books.vertical", .library)
            if let book = model.lastBook {
                button("Reading", "book", active: model.openBook != nil) { model.open(book) }
            }
            item("Notes", "note.text", .notes)
            item("Statistics", "chart.bar", .statistics)
            Spacer(minLength: 8)
            item("Settings", "gearshape", .settings)
        }
        .foregroundStyle(Palette.onNavy)
        .padding(.vertical, 18)
        .frame(width: 88)
        .frame(maxHeight: .infinity)
        // With a keyboard the buttons need more height than is offered. An overlay does not push the window up for that.
        .modifier(AnyHeight())
        // The clock and the battery sit half over the rail and half over the page, in one dark color. So navy stays below them.
        .background(Palette.navy.ignoresSafeArea(edges: [.horizontal, .bottom]))
        .ignoresSafeArea(.keyboard)
    }

    private func item(_ label: LocalizedStringKey, _ symbol: String, _ screen: AppModel.Screen) -> some View {
        button(label, symbol, active: model.openBook == nil && model.screen == screen) { model.show(screen) }
    }

    private func button(_ label: LocalizedStringKey, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(label).font(.folio(12, .medium)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6)
            }
            .frame(width: 76, height: 58)
            .foregroundStyle(active ? Palette.navy : Palette.onNavy)
            .background(active ? Palette.brass : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct AnyHeight: ViewModifier {
    func body(content: Content) -> some View { GeometryReader { place in content.frame(height: place.size.height) }.frame(width: 88) }
}
