import FolioCore
import SwiftUI

/// The library has two shelves: books, and the reader's own notebooks.
struct LibraryRoom: View {
    @Environment(AppModel.self) private var app
    @Environment(\.room) private var room

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                tab("Books", "shelf-books", isOn: !app.shelf.isShown) { app.shelf.isShown = false }
                tab("Notebooks", "shelf-notebooks", isOn: app.shelf.isShown) { app.shelf.isShown = true }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, room.margin)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
            if app.shelf.isShown { NotebookShelfView() } else { LibraryView() }
        }
    }

    private func tab(_ name: LocalizedStringKey, _ id: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.folio(17, isOn ? .semibold : .medium)).foregroundStyle(isOn ? Palette.ink : Palette.muted)
                .frame(minWidth: 44, minHeight: 50)
                .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Palette.brass).frame(height: 3) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier(id).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension NotebookCover {
    var color: Color {
        switch self {
        case .navy: Color(hex: 0x23405F)
        case .sage: Color(hex: 0x5F7355)
        case .clay: Color(hex: 0x98553F)
        case .brass: Color(hex: 0x9A8047)
        case .plum: Color(hex: 0x64394A)
        case .slate: Color(hex: 0x55646E)
        }
    }
    var name: LocalizedStringKey {
        switch self {
        case .navy: "Navy"
        case .sage: "Green"
        case .clay: "Terracotta"
        case .brass: "Brass"
        case .plum: "Plum"
        case .slate: "Slate"
        }
    }
}

/// Cloth, a spine on the side where the pages are bound, and a paper label with the name.
struct NotebookCoverView: View {
    let title: String
    let cover: NotebookCover
    let direction: Direction

    var body: some View {
        GeometryReader { place in
            let w = place.size.width, atRight = direction == .rtl
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.035).fill(cover.color)
                HStack(spacing: 0) {
                    if atRight { Spacer(minLength: 0) }
                    Rectangle().fill(.black.opacity(0.18)).frame(width: w * 0.1)
                        .overlay(alignment: atRight ? .leading : .trailing) { Rectangle().fill(.white.opacity(0.16)).frame(width: 1) }
                    if !atRight { Spacer(minLength: 0) }
                }
                Text(verbatim: title).font(.title(w * 0.095, for: title)).foregroundStyle(Color(hex: 0x192D42))
                    .lineLimit(3).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                    .environment(\.layoutDirection, direction == .rtl ? .rightToLeft : .leftToRight)
                    .padding(w * 0.05)
                    .frame(width: w * 0.66, height: w * 0.42)
                    .background(Color(hex: 0xF8F4EB), in: .rect(cornerRadius: 2))
                    .overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(Color(hex: 0xB39B68), lineWidth: 1).padding(w * 0.02))
                    .offset(x: w * (atRight ? -0.05 : 0.05), y: -place.size.height * 0.14)
            }
            .clipShape(.rect(cornerRadius: w * 0.035))
        }
        .environment(\.layoutDirection, .leftToRight)
        .aspectRatio(0.72, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct NotebookShelfView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @State private var part = NotebookShelf.Part.here
    @State private var query = ""
    @State private var hits: [NotebookShelf.Hit]?
    @State private var form: Form?
    @State private var deleting: Notebook?
    @State private var erasing: Notebook?

    private enum Form: Identifiable {
        case new, change(Notebook)
        var id: String { if case .change(let n) = self { n.id } else { "" } }
    }
    private var shelf: NotebookShelf { app.shelf }
    private var sort: NotebookSort { Preferences.shared.notebookSort }

    var body: some View {
        let shown = shelf.notebooks(in: part, by: sort)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let hits { found(hits) } else if shelf.notebooks.isEmpty { empty } else {
                    parts
                    if shown.isEmpty { Text(part == .here ? "There is no notebook here." : part == .archived ? "No notebook is in the archive." : "Nothing was deleted in the last 30 days.").font(.folio(16)).foregroundStyle(Palette.muted) }
                    if part == .deleted, !shown.isEmpty { Text("A deleted notebook is kept for 30 days, and then erased.").font(.folio(14)).foregroundStyle(Palette.muted) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: width == .compact ? 130 : 170, maximum: 210), spacing: width == .compact ? 20 : 36, alignment: .top)], spacing: 32) {
                        ForEach(shown) { tile($0, among: shown) }
                    }
                }
            }
            .padding(width == .compact ? 20 : 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .bottom) { if let gone = shelf.justDeleted { undo(gone) } }
        .animation(.easeOut(duration: 0.2), value: shelf.justDeleted)
        .task(id: query) {
            guard !NormalizedText(query).units.isEmpty else { return hits = nil }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let found = await shelf.find(query)
            if !Task.isCancelled { hits = found }
        }
        .sheet(item: $form) { form in
            if case .change(let notebook) = form { NotebookForm(notebook: notebook) } else { NotebookForm(notebook: nil) }
        }
        .confirmationDialog("Delete this notebook?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { notebook in
            Button("Delete", role: .destructive) { shelf.delete(notebook) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("“\($0.title)” goes to the deleted ones. You can bring it back for 30 days.") }
        .confirmationDialog("Erase this notebook?", isPresented: Binding { erasing != nil } set: { if !$0 { erasing = nil } }, titleVisibility: .visible, presenting: erasing) { notebook in
            Button("Erase for good", role: .destructive) { shelf.erase(notebook) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\($0.title)” and all its pages are erased now. This cannot be undone.")
                + Text(verbatim: app.server.isConnected ? " " + String(localized: "It is removed from your other devices too.") : "")
        }
    }

    // MARK: Head

    private var header: some View {
        let layout = width == .compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Text("Your notebooks").screenTitle()
            if width != .compact { Spacer(minLength: 12) }
            if !shelf.notebooks.isEmpty {
                TextField("Search in all notebooks", text: $query).autocorrectionDisabled().fieldFrame().frame(maxWidth: width == .compact ? .infinity : 280).accessibilityIdentifier("notebook-search")
                addButton
            }
        }
    }
    private var addButton: some View {
        Button("New notebook", systemImage: "plus") { form = .new }.buttonStyle(MainButton()).disabled(!app.isReady).accessibilityIdentifier("new-notebook")
    }

    private var empty: some View {
        VStack(spacing: 16) {
            NotebookCoverView(title: String(localized: "My notebook"), cover: .navy, direction: systemDirection).frame(width: 120)
                .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
            Text("A notebook of your own").font(.folio(24, .semibold)).foregroundStyle(Palette.ink)
            Text("For a language, a class, or anything that belongs to no book. Write with the Pencil or type. It stays on your devices.")
                .font(.folio(16)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
            addButton
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
    }

    private var parts: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(NotebookShelf.Part.allCases, id: \.self) { p in
                        Button { part = p } label: {
                            Text(p == .here ? "On the shelf" : p == .archived ? "Archive" : "Recently deleted").font(.folio(14, .medium)).padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(part == p ? Palette.onButton : Palette.text)
                                .background(part == p ? Palette.button : .clear, in: .capsule).contentShape(.capsule)
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(part == p ? .isSelected : [])
                    }
                }
            }
            if part != .deleted {
                Menu {
                    @Bindable var prefs = Preferences.shared
                    Picker("Order", selection: $prefs.notebookSort) { ForEach(NotebookSort.allCases) { Text($0.name).tag($0) } }
                } label: { Label(sort.name, systemImage: "arrow.up.arrow.down").font(.folio(14)).foregroundStyle(Palette.ink).frame(minHeight: 44) }
                    .accessibilityIdentifier("notebook-sort")
            }
        }
    }

    // MARK: Notebooks

    @ViewBuilder private func tile(_ notebook: Notebook, among row: [Notebook]) -> some View {
        let count = shelf.pages(of: notebook.id).count
        let button = Button { if part == .deleted { shelf.bringBack(notebook) } else { shelf.show(notebook) } } label: {
            VStack(spacing: 10) {
                NotebookCoverView(title: notebook.title, cover: notebook.colour, direction: notebook.direction)
                    .shadow(color: .black.opacity(0.22), radius: 7, y: 5).opacity(part == .deleted ? 0.55 : 1)
                VStack(spacing: 2) {
                    Text(verbatim: notebook.title).font(.title(18, for: notebook.title)).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center)
                    if part == .deleted { Label("Bring back", systemImage: "arrow.uturn.backward").font(.folio(14, .medium)).foregroundStyle(Palette.ink).frame(minHeight: 30) } else {
                        Text("\(count) pages").font(.folio(13)).foregroundStyle(Palette.muted)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier("notebook")
        .contextMenu { menu(notebook, among: row) }
        if sort == .mine, part == .here {
            button.draggable(notebook.id).dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first, id != notebook.id, row.contains(where: { $0.id == id }), let to = row.firstIndex(where: { $0.id == notebook.id }) else { return false }
                withAnimation(.easeOut(duration: 0.2)) { shelf.move(id, to: to, among: row) }
                return true
            }
        } else { button }
    }

    @ViewBuilder private func menu(_ notebook: Notebook, among row: [Notebook]) -> some View {
        if part == .deleted {
            Button("Bring back", systemImage: "arrow.uturn.backward") { shelf.bringBack(notebook) }
            Button("Erase for good", systemImage: "trash", role: .destructive) { erasing = notebook }
        } else {
            Button("Name and cover", systemImage: "paintpalette") { form = .change(notebook) }
            if sort == .mine, let i = row.firstIndex(where: { $0.id == notebook.id }) {
                Button("Move earlier", systemImage: "arrow.backward") { shelf.move(notebook.id, to: i - 1, among: row) }.disabled(i == 0)
                Button("Move later", systemImage: "arrow.forward") { shelf.move(notebook.id, to: i + 1, among: row) }.disabled(i == row.count - 1)
            }
            Button(notebook.archived ? "Back to the shelf" : "Move to the archive", systemImage: "archivebox") { shelf.change(notebook.id) { $0.archived.toggle() } }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = notebook }
        }
    }

    private func undo(_ gone: Notebook) -> some View {
        HStack(spacing: 14) {
            Text("“\(gone.title)” was deleted.").font(.folio(15)).foregroundStyle(Palette.text).lineLimit(1)
            Button("Undo") { shelf.bringBack(gone) }.buttonStyle(QuietButton()).accessibilityIdentifier("undo-delete")
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
        .background(Palette.sheet, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        .padding(20)
    }

    // MARK: Found

    @ViewBuilder private func found(_ hits: [NotebookShelf.Hit]) -> some View {
        Text(hits.isEmpty ? "Nothing found. Handwriting with the Pencil has no letters to search." : "\(hits.count) results").font(.folio(14)).foregroundStyle(Palette.muted)
        LazyVStack(spacing: 0) {
            ForEach(hits) { hit in
                Button { shelf.show(hit.notebook, at: hit.page?.id) } label: {
                    HStack(alignment: .top, spacing: 14) {
                        RoundedRectangle(cornerRadius: 2).fill(hit.notebook.colour.color).frame(width: 22, height: 30).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(verbatim: hit.notebook.title).font(.folio(13, .semibold)).foregroundStyle(Palette.kicker)
                                if hit.page != nil { Text("Page \(hit.number)").font(.folio(13)).foregroundStyle(Palette.muted) }
                                if let title = hit.page?.title { Text(verbatim: title).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(1) }
                            }
                            let line = hit.text.before + hit.text.match + hit.text.after
                            Text("\(Self.flat(hit.text.before))\(Text(verbatim: Self.flat(hit.text.match)).foregroundStyle(Palette.ink).bold())\(Self.flat(hit.text.after))")
                                .font(.folio(16)).foregroundStyle(Palette.text).lineLimit(3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                                .environment(\.layoutDirection, guessDirection(line) == .rtl ? .rightToLeft : .leftToRight)
                        }
                    }
                    .padding(.vertical, 12).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier("notebook-hit")
                Rectangle().fill(Palette.line).frame(height: 1)
            }
        }
    }
    private static func flat(_ s: String) -> String { s.replacing("\n", with: " ") }
}

/// The direction of the interface, for things that have no letters yet.
@MainActor var systemDirection: Direction { UIApplication.shared.userInterfaceLayoutDirection == .rightToLeft ? .rtl : .ltr }

/// Name, cover, paper and direction, for a new notebook or one that is here.
struct NotebookForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let notebook: Notebook?
    @State private var title: String
    @State private var cover: NotebookCover
    @State private var paper: PaperStyle
    /// Nothing until the reader chooses: then the name decides.
    @State private var chosen: Direction?
    @FocusState private var isNaming: Bool

    init(notebook: Notebook?) {
        self.notebook = notebook
        _title = State(initialValue: notebook?.title ?? "")
        _cover = State(initialValue: notebook?.colour ?? .navy)
        _paper = State(initialValue: notebook?.paper ?? .ruled)
        _chosen = State(initialValue: notebook?.direction)
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var direction: Direction { chosen ?? (title.contains(where: \.isLetter) ? guessDirection(title) : systemDirection) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        NotebookCoverView(title: name, cover: cover, direction: direction).frame(width: 130).shadow(color: .black.opacity(0.2), radius: 6, y: 4)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("Name of the notebook", text: $title).focused($isNaming).accessibilityIdentifier("notebook-name")
                    HStack(spacing: 2) {
                        Text("Cover")
                        Spacer()
                        ForEach(NotebookCover.allCases, id: \.self) { c in
                            Button { cover = c } label: { Dot(color: c.color, selected: c == cover) }
                                .buttonStyle(.plain).accessibilityLabel(c.name).accessibilityAddTraits(c == cover ? .isSelected : [])
                        }
                    }
                }
                Section {
                    PaperChoice(name: "Paper", paper: $paper)
                    Picker("Pages turn", selection: Binding { direction } set: { chosen = $0 }) {
                        Text("Right to left, like Persian").tag(Direction.rtl)
                        Text("Left to right, like English").tag(Direction.ltr)
                    }
                } footer: { if notebook != nil { Text("The paper is for new pages. Pages that are here keep theirs.").font(.folio(13)) } }
            }
            .listRowBackground(Palette.sheet)
            .scrollContentBackground(.hidden)
            .background(Palette.ivory)
            .font(.folio(16))
            .navigationTitle(notebook == nil ? "New notebook" : "Name and cover").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(notebook == nil ? "Create" : "Save", action: save).disabled(name.isEmpty).accessibilityIdentifier("save-notebook") }
            }
            .onAppear { isNaming = notebook == nil }
        }
        .tint(Palette.ink)
        .holdsSync(app)
    }

    private func save() {
        dismiss()
        if let notebook {
            app.shelf.change(notebook.id) { ($0.title, $0.colour, $0.paper, $0.direction) = (name, cover, paper, direction) }
        } else { app.shelf.make(title: name, cover: cover, paper: paper, direction: direction) }
    }
}

struct PaperChoice: View {
    let name: LocalizedStringKey
    @Binding var paper: PaperStyle
    var body: some View {
        Picker(name, selection: $paper) {
            Text("Ruled").tag(PaperStyle.ruled)
            Text("Dotted").tag(PaperStyle.dotted)
            Text("Blank").tag(PaperStyle.plain)
        }
    }
}
