import FolioCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var picking = false
    @State private var severalFiles = false
    @State private var dropping = false
    @State private var query = ""
    @State private var canPaste = false

    @State private var filter = Filter.all
    @State private var editing: Book?
    @State private var deleting: Book?
    @State private var drawing: CoverQueue?

    private enum Filter: CaseIterable {
        case all, reading, later, finished, favorite
        var name: LocalizedStringKey {
            switch self {
            case .all: "All"
            case .reading: "Being read"
            case .later: "For later"
            case .finished: "Finished"
            case .favorite: "Favorites"
            }
        }
        func holds(_ book: Book) -> Bool {
            switch self {
            case .all: true
            case .reading: book.status == .reading
            case .later: book.status == .later
            case .finished: book.status == .finished
            case .favorite: book.favorite
            }
        }
    }

    private var shown: [Book] {
        let isSearching = !NormalizedText(query).units.isEmpty
        let last = { (b: Book) in model.positions[b.edition.id]?.updatedAt ?? b.createdAt }
        return model.books
            .filter { filter.holds($0) && (!isSearching || !searchText("\($0.title) \($0.author)", query, limit: 1).isEmpty) }
            .sorted { a, b in
                switch Preferences.shared.sort {
                case .recent: return last(a) > last(b)
                case .added: return a.createdAt > b.createdAt
                case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
                case .author:
                    // Books with no author go last.
                    if a.author.isEmpty != b.author.isEmpty { return b.author.isEmpty }
                    return a.author.localizedStandardCompare(b.author) == .orderedAscending
                }
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: room == .wide ? 24 : 16) {
                header
                if let done = model.importProgress { ImportBar(done: done) }
                if model.books.count > 1 { shelves }
                if model.books.isEmpty {
                    empty
                } else if shown.isEmpty {
                    Text(query.isEmpty ? "There is no book here yet. Hold a book to change its place." : "No book has this title or author.").font(.folio(16)).foregroundStyle(Palette.muted)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: room == .wide ? 170 : 130, maximum: 230), spacing: room == .wide ? 36 : 24, alignment: .top)], spacing: room == .wide ? 36 : 28) {
                        ForEach(shown) { book in
                            BookTile(book: book, position: model.positions[book.edition.id]).contextMenu { menu(book) }
                        }
                    }
                }
            }
            .padding(room.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.brass, lineWidth: 3).padding(12).allowsHitTesting(false) }
        }
        .onDrop(of: BookFiles.selectable, isTargeted: $dropping) { providers in
            model.receive(providers)
            return !providers.isEmpty
        }
        .onAppear(perform: lookForCopy)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in lookForCopy() }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in lookForCopy() }
        .sheet(item: $editing) { BookDetails(book: $0) }
        .sheet(item: $drawing) { CoverStudio(books: $0.books) }
        .confirmationDialog("Remove this book?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { book in
            Button("Remove", role: .destructive) { model.delete(book) }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text("“\(book.title)” goes away with its \(model.notes(of: book).count) notes, its bookmarks and its handwriting. The file you added it from is not touched. This cannot be undone.")
                + Text(verbatim: model.server.isConnected ? " " + String(localized: "It is removed from your other devices too.") : "")
        }
        // With one file, a tap adds it. With several, a tap only marks a file and "Open" must follow, which is easy to miss.
        .fileImporter(isPresented: $picking, allowedContentTypes: BookFiles.selectable, allowsMultipleSelection: severalFiles, onCompletion: model.picked)
    }

    private func pick(several: Bool) {
        severalFiles = several
        picking = true
    }

    private func lookForCopy() { canPaste = UIPasteboard.general.contains(pasteboardTypes: BookFiles.accepted.map(\.identifier)) }

    private var shelves: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        Button { filter = f } label: {
                            Text(f.name).font(.folio(14, .medium)).padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(filter == f ? Palette.onButton : Palette.text)
                                .background(filter == f ? Palette.button : .clear, in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                }
            }
            if !Assistant.shared.painters.isEmpty, case let bare = shown.filter({ $0.coverStyle == nil }), !bare.isEmpty {
                Button { drawing = CoverQueue(books: bare) } label: {
                    if room == .tall {
                        Image(systemName: "paintbrush.pointed").font(.system(size: 16)).foregroundStyle(Palette.ink).frame(width: 44, height: 44).contentShape(.rect)
                    } else {
                        Label("Draw covers", systemImage: "paintbrush.pointed").font(.folio(14)).foregroundStyle(Palette.ink).frame(minHeight: 44)
                    }
                }
                .accessibilityLabel("Draw covers").accessibilityIdentifier("draw-covers")
            }
            Menu {
                @Bindable var prefs = Preferences.shared
                Picker("Order", selection: $prefs.sort) { ForEach(Sort.allCases) { Text($0.name).tag($0) } }
            } label: {
                if room == .tall {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 16)).foregroundStyle(Palette.ink).frame(width: 44, height: 44).contentShape(.rect)
                } else {
                    Label(Preferences.shared.sort.name, systemImage: "arrow.up.arrow.down").font(.folio(14)).foregroundStyle(Palette.ink).frame(minHeight: 44)
                }
            }
            .accessibilityLabel("Order").accessibilityValue(Text(Preferences.shared.sort.name))
        }
    }

    @ViewBuilder private func menu(_ book: Book) -> some View {
        Button("Details", systemImage: "info.circle") { editing = book }
        if !Assistant.shared.painters.isEmpty { Button("Draw a cover", systemImage: "paintbrush.pointed") { drawing = CoverQueue(books: [book]) } }
        if book.coverStyle != nil { Button("Bring back the first cover", systemImage: "arrow.uturn.backward") { Task { await model.restoreCover(book.id) } } }
        Button(book.favorite ? "Remove from favorites" : "Add to favorites", systemImage: book.favorite ? "star.slash" : "star") {
            var b = book
            b.favorite.toggle()
            model.update(b)
        }
        Menu("Place", systemImage: "books.vertical") {
            ForEach(BookStatus.all, id: \.self) { status in
                Button { var b = book; b.status = status; model.update(b) } label: {
                    if status == book.status { Label(status.name, systemImage: "checkmark") } else { Text(status.name) }
                }
            }
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) { deleting = book }
    }

    @ViewBuilder private var header: some View {
        if room == .tall {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader("Your library") { if !model.books.isEmpty { addButton } }
                if !model.books.isEmpty {
                    HStack(spacing: 12) {
                        TextField("Search title or author", text: $query).fieldFrame()
                        pasteButton
                    }
                }
            }
        } else {
            HStack(spacing: 16) {
                Text("Your library").screenTitle()
                Spacer(minLength: 12)
                if !model.books.isEmpty {
                    TextField("Search title or author", text: $query)
                        .fieldFrame().frame(maxWidth: 280)
                    pasteButton
                    addButton
                }
            }
        }
    }

    private var addButton: some View {
        Button("Add book", systemImage: "plus") { pick(several: false) }
            .buttonStyle(MainButton())
            .contextMenu { Button("Add several files", systemImage: "plus.square.on.square") { pick(several: true) } }
        .disabled(!model.isReady)
        .accessibilityIdentifier("add")
    }

    /// Only there when a book was copied in another app. Looking at the kind of content does not read it, so the system asks nothing.
    @ViewBuilder private var pasteButton: some View {
        if canPaste { PasteButton(supportedContentTypes: BookFiles.accepted, payloadAction: model.receive).tint(Palette.button).disabled(!model.isReady) }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Text("Bring your first book").font(.folio(24, .semibold)).foregroundStyle(Palette.ink)
            Text("Choose a PDF or an EPUB from Files, drag it here, or share it to Folio from another app such as Telegram. Folio keeps its own copy on this device and never changes your file.")
                .font(.folio(16)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
            addButton
            pasteButton
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, room == .wide ? 110 : room == .tall ? 72 : 12)
    }
}

private struct ImportBar: View {
    @Environment(AppModel.self) private var model
    let done: Double

    var body: some View {
        HStack(spacing: 16) {
            ProgressView(value: done) { Text("Adding the book…").font(.folio(15)) }.tint(Palette.brass)
            Button("Cancel") { model.cancelImport() }.font(.folio(15, .semibold)).frame(minHeight: 44)
        }
        .padding(16)
        .background(Palette.sheet, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
    }
}

private struct BookTile: View {
    @Environment(AppModel.self) private var model
    let book: Book
    let position: ReadingPosition?

    var body: some View {
        Button { model.open(book) } label: {
            VStack(spacing: 10) {
                Cover(book: book)
                    .aspectRatio(0.72, contentMode: .fit)
                    .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
                    .overlay(alignment: .topTrailing) {
                        if book.favorite { Image(systemName: "star.fill").font(.system(size: 14)).foregroundStyle(Palette.brass).padding(7).background(Palette.navy, in: .circle).padding(8).accessibilityLabel("Favorite") }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if model.missing.contains(book.id) { Image(systemName: "arrow.down").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.onNavy).padding(7).background(Palette.navy, in: .circle).overlay(Circle().strokeBorder(Palette.onNavy.opacity(0.5))).padding(8).accessibilityLabel("Not downloaded yet") }
                    }
                Rectangle().fill(Palette.line).frame(height: 3)
                Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center)
                if !book.author.isEmpty { Text(verbatim: book.author).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(1) }
                if let position {
                    ProgressView(value: position.progress).tint(Palette.brass).frame(width: 90)
                        .accessibilityLabel("Read").accessibilityValue(Text(position.progress, format: .percent.precision(.fractionLength(0))))
                } else {
                    Text("Not started").font(.folio(12)).foregroundStyle(Palette.muted)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("book")
    }
}

private struct Cover: View {
    let book: Book
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.navy
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(verbatim: book.title).font(.title(20, for: book.title)).foregroundStyle(Palette.onNavy).padding(12).multilineTextAlignment(.center)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: book.cover) {
            guard let base64 = book.cover?.split(separator: ",").last, let data = Data(base64Encoded: String(base64)) else { return image = nil }
            image = UIImage(data: data)
        }
    }
}

extension BookStatus {
    static let all: [BookStatus] = [.reading, .later, .finished]
    var name: LocalizedStringKey {
        switch self {
        case .reading: "Being read"
        case .later: "For later"
        case .finished: "Finished"
        }
    }
}

struct BookDetails: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var book: Book

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $book.title).accessibilityIdentifier("title")
                    TextField("Author", text: $book.author)
                }
                Section {
                    Picker("Place", selection: $book.status) { ForEach(BookStatus.all, id: \.self) { Text($0.name).tag($0) } }
                    Toggle("Favorite", isOn: $book.favorite)
                    Picker("Pages turn", selection: $book.direction) {
                        Text("Right to left, like Persian").tag(Direction.rtl)
                        Text("Left to right, like English").tag(Direction.ltr)
                    }
                } footer: { Text("Folio guesses the direction from the text. Change it when the guess is wrong.").font(.folio(13)) }
                Section {
                    LabeledContent("File") { Text(verbatim: book.edition.fileName) }
                    LabeledContent("Size") { Text(Int64(book.edition.sizeBytes), format: .byteCount(style: .file)) }
                }
            }
            .listRowBackground(Palette.sheet)
            .scrollContentBackground(.hidden)
            .background(Palette.ivory)
            .font(.folio(16))
            .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        book.title = book.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.update(book)
                        dismiss()
                    }
                    .disabled(book.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tint(Palette.ink)
        .holdsSync(model)
    }
}
