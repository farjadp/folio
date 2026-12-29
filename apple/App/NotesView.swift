import FolioAI
import FolioCore
import SwiftUI
import UniformTypeIdentifiers

/// One note: the author's words, then the reader's own.
struct NoteText: View {
    let note: Annotation

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.mark(note.color)).frame(width: 14, height: 14).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.ink.opacity(0.3)))
                Text(verbatim: note.place).font(.folio(13, .medium)).foregroundStyle(Palette.muted)
                if note.conflictOf != nil { Label("Another version", systemImage: "doc.on.doc").font(.folio(12)).foregroundStyle(Palette.muted) }
                if note.forReview { Label("For review", systemImage: "arrow.clockwise").font(.folio(12)).foregroundStyle(Palette.muted) }
            }
            let rtl = guessDirection(note.quote) == .rtl
            Text(verbatim: note.quote).font(.quote(18, for: note.quote)).foregroundStyle(Palette.text).lineLimit(8)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            if !note.personalText.isEmpty {
                OwnText(text: note.personalText).foregroundStyle(Palette.kicker)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, guessDirection(note.personalText) == .rtl ? .rightToLeft : .leftToRight)
            }
        }
        .contentShape(.rect)
    }
}

/// Every note of every book.
struct NotesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.room) private var room
    @State private var query = ""
    @State private var kind = Kind.all
    @State private var editing: Annotation?
    @State private var export: ExportFile?
    @State private var asking: AskSource?
    /// Margins and sheets with handwriting.
    @State private var inked: Set<String> = []

    private enum Kind: CaseIterable {
        case all, mine, review
        var name: LocalizedStringKey {
            switch self {
            case .all: "All"
            case .mine: "With my words"
            case .review: "For review"
            }
        }
    }

    /// A sheet was put in on purpose, so it is listed even when it is blank. An empty margin is not.
    private var sheets: [MarginSheet] { model.sheets.filter { $0.kind == .sheet || !$0.text.isEmpty || inked.contains($0.id) } }

    private var groups: [(book: Book, notes: [Annotation], sheets: [MarginSheet])] {
        let isSearching = !NormalizedText(query).units.isEmpty
        let sheets = kind == .review ? [] : sheets
        return model.books.map { book in
            let all = model.sheets(of: book)
            return (book, model.notes(of: book).filter { n in
                (kind == .all || (kind == .mine ? !n.personalText.isEmpty : n.forReview))
                    && (!isSearching || !searchText("\(n.quote) \(n.personalText) \(n.place)", query, limit: 1).isEmpty)
            }, all.filter { s in
                sheets.contains { $0.id == s.id } && (!isSearching || !searchText("\(s.text) \(model.items(on: s).compactMap(\.text).joined(separator: " ")) \(SheetNote.name(s, among: all))", query, limit: 1).isEmpty)
            })
        }.filter { !$0.notes.isEmpty || !$0.sheets.isEmpty }
    }

    var body: some View {
        let groups = groups, isEmpty = model.annotations.isEmpty && sheets.isEmpty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if room == .tall {
                    VStack(alignment: .leading, spacing: 12) {
                        ScreenHeader("Notes") { if !isEmpty { exportAll(groups) } }
                        if !isEmpty { TextField("Search notes", text: $query).fieldFrame() }
                    }
                } else {
                    HStack(spacing: 16) {
                        Text("Notes").screenTitle()
                        Spacer(minLength: 12)
                        if !isEmpty {
                            TextField("Search notes", text: $query).fieldFrame().frame(maxWidth: 280)
                            exportAll(groups)
                        }
                    }
                }
                if isEmpty {
                    VStack(spacing: 14) {
                        Text("No notes yet").font(.folio(24, .semibold)).foregroundStyle(Palette.ink)
                        Text("While reading, hold a word and drag to select a sentence. Then highlight it or write beside it. Everything gathers here.")
                            .font(.folio(16)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
                        Button("Go to the library") { model.show(.library) }.buttonStyle(MainButton())
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, room == .wide ? 110 : room == .tall ? 72 : 12)
                } else {
                    Picker("Show", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 420)
                    if groups.isEmpty { Text("No note matches.").font(.folio(16)).foregroundStyle(Palette.muted) }
                }
                ForEach(groups, id: \.book.id) { group in
                    section(group.book, group.notes, group.sheets)
                }
            }
            .padding(room.margin)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { inked = await model.inkedSheets() }
        .sheet(item: $editing) { NoteEditor(note: $0) }
        .sheet(item: $asking) { source in
            NavigationStack {
                AskPanel(sources: [source]) { page in
                    asking = nil
                    if let book = model.books.first(where: { $0.id == source.bookId }) { model.open(book, at: page) }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { asking = nil } } }
            }
        }
        .fileExporter(isPresented: Binding { export != nil } set: { if !$0 { export = nil } }, item: export, contentTypes: [export?.type ?? .json], defaultFilename: export?.name) { _ in }
    }

    private func exportAll(_ groups: [(book: Book, notes: [Annotation], sheets: [MarginSheet])]) -> some View {
        Button("Export all", systemImage: "square.and.arrow.up") {
            let notes = groups.flatMap(\.notes)
            guard let data = try? notesToJSON(groups.map(\.book), notes, exportedAt: isoStamp(.now)) else { return }
            export = ExportFile(name: "folio-notes.json", type: .json, data: data)
        }
        .buttonStyle(QuietButton()).disabled(groups.allSatisfy(\.notes.isEmpty))
    }

    private func section(_ book: Book, _ notes: [Annotation], _ sheets: [MarginSheet]) -> some View {
        let row = room == .tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 0) {
            row {
                Text(verbatim: book.title).font(.title(22, for: book.title)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                if room != .tall { Spacer() }
                // Sheets are not in the exports and not in what the assistant gets.
                if !notes.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { actions(book, notes) }.lineLimit(1)
                        VStack(alignment: .leading, spacing: 10) { actions(book, notes) }
                    }
                }
            }
            .padding(.top, 12).padding(.bottom, 10)
            ForEach(notes) { note in
                Divider().overlay(Palette.line)
                HStack(alignment: .top, spacing: 12) {
                    Button { editing = note } label: { NoteText(note: note) }.buttonStyle(.plain).accessibilityIdentifier("note")
                    Button("Go to page", systemImage: "arrow.up.forward") { model.open(book, at: note.locator.pageIndex, passage: note.locator.passage) }
                        .labelStyle(.iconOnly).font(.system(size: 17)).frame(width: 44, height: 44).contentShape(.rect)
                }
                .padding(.vertical, 14)
            }
            SheetNotes(book: book, sheets: sheets)
        }
    }

    @ViewBuilder private func actions(_ book: Book, _ notes: [Annotation]) -> some View {
        if Assistant.shared.isReady, book.edition.format == .pdf {
            Button("Ask about these", systemImage: "sparkles") {
                let pages = Dictionary(grouping: notes) { $0.locator.pageIndex ?? 0 }.sorted { $0.key < $1.key }
                    .map { page, notes in AIPage(number: page + 1, text: notes.map { $0.personalText.isEmpty ? $0.quote : "\($0.quote)\nReader's note: \($0.personalText)" }.joined(separator: "\n\n")) }
                asking = AskSource(name: "Your notes in this book", title: book.title, pages: pages, bookId: book.id)
            }
            .buttonStyle(QuietButton())
        }
        Button("Markdown", systemImage: "square.and.arrow.up") {
            export = ExportFile(name: safeFileName(book.title) + ".md", type: UTType("net.daringfireball.markdown") ?? .plainText, data: Data(notesToMarkdown(book, notes).utf8))
        }
        .buttonStyle(QuietButton())
    }
}

struct ExportFile: Transferable, Identifiable {
    let id = UUID()
    let name: String
    let type: UTType
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { $0.data }.suggestedFileName { $0.name }
    }
}

/// The notes of the open book, beside it.
struct NotesPanel: View {
    @Environment(AppModel.self) private var model
    let book: Book
    let reader: PdfReader
    let chosen: () -> Void
    let edit: (Annotation) -> Void

    var body: some View {
        let notes = model.notes(of: book), all = model.sheets(of: book)
        let sheets = all.filter { $0.kind == .sheet || !$0.text.isEmpty || !reader.ink.lines(on: .sheet($0.id)).isEmpty || !reader.ink.items(on: $0.id).isEmpty }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Notes").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 12)
                if notes.isEmpty, sheets.isEmpty { Text("Hold a word on the page and drag to select. Then highlight it or write a note.").font(.folio(15)).foregroundStyle(Palette.muted) }
                ForEach(notes) { note in
                    HStack(alignment: .top) {
                        Button { reader.go(to: note.locator.pageIndex ?? 0); chosen() } label: { NoteText(note: note) }.buttonStyle(.plain)
                        Button("Edit", systemImage: "square.and.pencil") { edit(note) }.labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .padding(.vertical, 12)
                    Divider().overlay(Palette.line)
                }
                ForEach(sheets) { sheet in
                    Button {
                        reader.go(to: sheet.page)
                        if sheet.kind == .sheet { model.unfold(sheet.id, of: book) }
                        chosen()
                        model.showMargin(of: reader)
                    } label: { SheetNote(sheet: sheet, all: all, lines: reader.ink.lines(on: .sheet(sheet.id)), items: reader.ink.items(on: sheet.id)) }
                        .buttonStyle(.plain).padding(.vertical, 12)
                    Divider().overlay(Palette.line)
                }
            }
            .padding(20)
        }
        .background(Palette.ivory)
    }
}

struct NoteEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var note: Annotation
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: note.quote).font(.quote(18, for: note.quote)).foregroundStyle(Palette.text)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.mark(note.color).opacity(0.6), in: .rect(cornerRadius: 8))
                        .environment(\.layoutDirection, guessDirection(note.quote) == .rtl ? .rightToLeft : .leftToRight)
                    ColorDots(color: $note.color)
                    WordsField(text: $note.personalText, focus: note.type == .note && note.personalText.isEmpty)
                        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                        .overlay(alignment: .topLeading) {
                            if note.personalText.isEmpty { Text("Your own words").font(.folio(16)).foregroundStyle(Palette.muted).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .padding(12)
                        .background(Palette.sheet, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
                    Toggle("Keep for review", isOn: $note.forReview).font(.folio(16)).foregroundStyle(Palette.text)
                    Button("Delete this note", systemImage: "trash", role: .destructive) { isDeleting = true }.font(.folio(15)).foregroundStyle(Palette.danger).frame(minHeight: 44)
                }
                .padding(24)
            }
            .background(Palette.ivory)
            .navigationTitle(Text(verbatim: note.place)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if !note.personalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { note.type = .note }
                        model.save(note)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Delete this note?", isPresented: $isDeleting, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    model.delete(note)
                    dismiss()
                }
            }
        }
        .tint(Palette.ink)
        .holdsSync(model)
        // A swipe must not throw away what was written.
        .interactiveDismissDisabled(model.annotations.first { $0.id == note.id }.map { $0 != note } ?? true)
    }
}
