import FolioAI
import FolioCore
import FolioLibrary
import PDFKit
import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    let book: Book
    @State private var reader: PdfReader?
    @State private var panel: Panel?
    @State private var editing: Annotation?
    @State private var meter = ReadingMeter()
    /// What the Ask panel works on, when it is not the open pages.
    @State private var passage: AskSource?
    let file: URL?
    let start: Int?

    enum Panel { case contents, search, notes, ask }
    private var prefs: Preferences { .shared }

    var body: some View {
        Group {
            if let reader {
                MarginHost(book: book, reader: reader) { VStack(spacing: 0) {
                    if !app.isFocused { bar(reader) }
                    ZStack {
                        PdfPages(
                            reader: reader, theme: prefs.theme, tinted: prefs.tintsPages, singlePage: prefs.singlePage, tool: reader.ink.tool, fingerDraws: prefs.fingerDraws && !reader.ink.isPencilOnly
                        )
                        // Above the slider there is nothing to ignore, and a keyboard for the margin would make the book taller.
                        .ignoresSafeArea(edges: app.isFocused || reader.count == 1 ? .bottom : [])
                        turnButtons(reader)
                    }
                    .overlay(alignment: .bottom) { tools(reader).padding(.bottom, 16) }
                    .overlay(alignment: .topTrailing) { if app.isFocused { leaveFocus } }
                    if reader.count > 1, !app.isFocused { slider(reader) }
                } }
                .inspector(isPresented: Binding { panel != nil } set: { if !$0 { panel = nil } }) {
                    Group {
                        switch panel {
                        case .contents: ContentsPanel(book: book, reader: reader)
                        case .notes: NotesPanel(book: book, reader: reader) { editing = $0 }
                        case .ask: AskPanel(sources: sources(reader)) { reader.go(to: $0) }
                        case .search, nil: SearchPanel(reader: reader, file: file)
                        }
                    }
                    .inspectorColumnWidth(min: 280, ideal: 360, max: 440)
                    .presentationBackground(Palette.ivory)
                }
                .alert("Open this link?", isPresented: Binding { reader.link != nil } set: { if !$0 { reader.link = nil } }, presenting: reader.link) { url in
                    Button("Open in browser") { UIApplication.shared.open(url) }
                    Button("Stay in the book", role: .cancel) {}
                } message: { Text(verbatim: $0.absoluteString) }
                .sheet(item: $editing) { NoteEditor(note: $0) }
                .onChange(of: reader.tapped) { _, id in
                    guard let id else { return }
                    editing = app.annotations.first { $0.id == id }
                    reader.tapped = nil
                }
                .onChange(of: app.annotations) { reader.draw(app.notes(of: book)) }
            } else {
                ContentUnavailableView("This book could not be opened", systemImage: "book.closed", description: Text("Its file is missing or damaged. Your other books are safe."))
            }
        }
        .background(Palette.desk.ignoresSafeArea())
        .onAppear(perform: load)
        .onDisappear {
            meter.pause()
            Sound.shared.setReading(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: phase) { _, now in
            if now == .active { meter.sign() } else { meter.pause() }
            Sound.shared.setReading(now == .active)
        }
        .onChange(of: panel) { meter.sign() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                meter.tick()
            }
        }
    }

    private func load() {
        guard reader == nil, let file, let document = PDFDocument(url: file), document.pageCount > 0 else { return }
        let reader = PdfReader(document: document, isRTL: book.direction == .rtl, page: min(max(start ?? 0, 0), document.pageCount - 1))
        reader.onMove = { [app, book] page, count in
            app.savePosition(ReadingPosition(
                editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)),
                progress: count > 1 ? Double(page) / Double(count - 1) : 1,
                label: String(localized: "Page \(page + 1) of \(count)"), updatedAt: isoStamp(.now)
            ))
        }
        reader.onTurn = { [meter] in meter.turned($0) }
        reader.onSign = { [meter] in meter.sign() }
        reader.ink.onChange = { [app, book] in app.changeInk(of: book, add: $0, remove: $1) }
        meter.begin(book.edition.id) { [app] in app.save($0) }
        self.reader = reader
        reader.draw(app.notes(of: book))
        Task { reader.ink.load(await app.ink(of: book)) }
        Sound.shared.setReading(true)
        UIApplication.shared.isIdleTimerDisabled = prefs.staysAwake
    }

    // MARK: Bars

    private func bar(_ reader: PdfReader) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(1)
            Spacer()
            Text(reader.pageLabel).font(.folio(14)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1).fixedSize()
                .accessibilityIdentifier("page").padding(.trailing, 8)
                #if DEBUG
                .accessibilityValue("\(TurnProbe.shared.sounds) | \(TurnProbe.shared.frames)")
                #endif
            let marked = app.bookmarks(of: book).contains { $0.locator.pageIndex.map(reader.open.contains) ?? false }
            icon(marked ? "Remove bookmark" : "Bookmark this page", marked ? "bookmark.fill" : "bookmark", on: false) {
                let page = app.bookmarks(of: book).compactMap(\.locator.pageIndex).first(where: reader.open.contains) ?? reader.page
                app.toggleBookmark(book, page: page)
            }
            tool("Contents", "list.bullet", .contents)
            tool("Search in the book", "magnifyingglass", .search)
            tool("Notes", "note.text", .notes)
            MarginButton(reader: reader)
            icon("Pen", "pencil.tip.crop.circle", on: reader.ink.tool != nil) { reader.ink.tool = reader.ink.tool == nil ? .pen : nil }
            if Assistant.shared.isReady { tool("Ask", "sparkles", .ask) }
            Menu {
                @Bindable var prefs = Preferences.shared
                Picker("Paper", selection: $prefs.theme) { ForEach(Theme.allCases) { Text($0.name).tag($0) } }
                Group {
                    Toggle("Color the pages too", isOn: $prefs.tintsPages)
                    Toggle("One page at a time", isOn: $prefs.singlePage)
                    if Hand.isHere { Toggle("My words in handwriting", isOn: $prefs.handwriting) }
                }
                // Without this a menu shows them dimmed, and they cannot be tapped.
                .toggleStyle(.automatic)
            } label: { symbol("textformat.size", on: false) }
                .accessibilityLabel("Appearance")
            icon("Focus", "arrow.up.left.and.arrow.down.right", on: false) {
                panel = nil
                app.isFocused = true
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .background(Palette.ivory)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func symbol(_ name: String, on: Bool) -> some View {
        Image(systemName: name).font(.system(size: 18)).frame(width: 44, height: 44)
            .foregroundStyle(on ? Palette.onButton : Palette.ink)
            .background(on ? Palette.button : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
    }

    private func icon(_ label: LocalizedStringKey, _ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(name, on: on) }.accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tool(_ label: LocalizedStringKey, _ name: String, _ which: Panel) -> some View {
        icon(label, name, on: panel == which) {
            passage = nil
            panel = panel == which ? nil : which
        }
    }

    private var leaveFocus: some View {
        Button { app.isFocused = false } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 16)).frame(width: 44, height: 44)
                .foregroundStyle(Palette.ink).background(Palette.sheet.opacity(0.7), in: .circle)
        }
        .buttonStyle(.plain).keyboardShortcut(.escape, modifiers: []).padding(12).accessibilityLabel("Leave focus")
    }

    @ViewBuilder private func tools(_ reader: PdfReader) -> some View {
        if reader.margin.isPanel {
            // The panel over the book has its own.
        } else if reader.ink.tool != nil {
            InkBar(book: book, reader: reader)
        } else if let picked = reader.picked, !picked.parts.isEmpty {
            HStack(spacing: 4) {
                ForEach(AnnotationColor.allCases, id: \.self) { color in
                    Button { mark(reader, picked, .highlight, color) } label: { Dot(color: Palette.mark(color), selected: color == prefs.markColor) }.accessibilityLabel("Highlight")
                        .accessibilityValue(color.name)
                }
                small("Underline", "underline") { mark(reader, picked, .underline, prefs.markColor) }
                small("Note", "square.and.pencil") { editing = mark(reader, picked, .note, prefs.markColor) }
                small("Copy", "doc.on.doc") {
                    UIPasteboard.general.string = picked.text
                    reader.view?.clearSelection()
                }
                if Assistant.shared.isReady {
                    small("Ask", "sparkles") {
                        passage = AskSource(name: "Selected text", title: book.title, pages: picked.parts.map { AIPage(number: $0.page + 1, text: $0.quote) })
                        panel = .ask
                    }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Palette.sheet, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        }
    }

    private func small(_ label: LocalizedStringKey, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: name).font(.system(size: 17))
                Text(label).font(.folio(11))
            }
            .frame(minWidth: 56, minHeight: 48).contentShape(.rect)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(.isButton)
    }

    /// One record for each page, because a place in a book is always on one page. Returns the first.
    @discardableResult
    private func mark(_ reader: PdfReader, _ picked: PdfReader.Picked, _ type: AnnotationType, _ color: AnnotationColor) -> Annotation? {
        let now = isoStamp(.now)
        let notes = picked.parts.map { part in
            Annotation(
                id: newId(), editionId: book.edition.id, type: type,
                locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: part.page, rects: part.rects, quote: part.quote)),
                quote: part.quote, color: color, place: String(localized: "Page \(part.page + 1)"), createdAt: now, updatedAt: now
            )
        }
        if type == .highlight { prefs.markColor = color }
        for note in notes { app.save(note) }
        reader.view?.clearSelection()
        reader.picked = nil
        return notes.first
    }

    private func sources(_ reader: PdfReader) -> [AskSource] {
        if let passage { return [passage] }
        var out = [AskSource(name: reader.open.count > 1 ? "The open pages" : "This page", title: book.title, pages: reader.text(of: reader.open).map { AIPage(number: $0.page + 1, text: $0.text) })]
        if let chapter = reader.chapter {
            let pages = reader.text(of: chapter.pages, limit: AIQuestion.limit)
            out.append(AskSource(name: "This chapter", title: book.title, pages: pages.map { AIPage(number: $0.page + 1, text: $0.text) }))
        }
        return out
    }

    /// The left button goes where the left edge of the book leads: back in English, forward in Persian.
    private func turnButtons(_ reader: PdfReader) -> some View {
        HStack {
            turn("chevron.left", reader, forward: reader.isRTL).keyboardShortcut(.leftArrow, modifiers: [])
            Spacer()
            turn("chevron.right", reader, forward: !reader.isRTL).keyboardShortcut(.rightArrow, modifiers: [])
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 8)
        .opacity(app.isFocused ? 0.35 : 1)
    }

    private func turn(_ symbol: String, _ reader: PdfReader, forward: Bool) -> some View {
        Button { reader.turn(forward: forward) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                .foregroundStyle(Palette.ink)
                .background(Palette.sheet.opacity(0.92), in: .circle)
        }
        .buttonStyle(.plain)
        .opacity(reader.canTurn(forward: forward) ? 1 : 0)
        .disabled(!reader.canTurn(forward: forward))
        .accessibilityLabel(forward ? "Next page" : "Previous page")
    }

    private func slider(_ reader: PdfReader) -> some View {
        Slider(value: Binding { Double(reader.page) } set: { reader.go(to: Int($0.rounded())) }, in: 0 ... Double(reader.count - 1), step: 1) { Text("Page") }
            .tint(Palette.brass)
            .accessibilityValue(Text(reader.pageLabel))
            .environment(\.layoutDirection, reader.isRTL ? .rightToLeft : .leftToRight)
            .padding(.horizontal, 28)
            .frame(height: 52)
            .background(Palette.ivory.ignoresSafeArea(edges: .bottom))
    }
}

/// Measures time in one open book. Saves every few seconds, so a crash loses little.
@MainActor
final class ReadingMeter {
    private var clock = ReadingClock(patience: 300)
    private var session: ReadingSession?
    private var edition = ""
    private var save: (ReadingSession) -> Void = { _ in }
    private var saved = 0.0

    func begin(_ editionId: String, save: @escaping (ReadingSession) -> Void) {
        edition = editionId
        self.save = save
        sign()
    }

    func sign() {
        guard !edition.isEmpty else { return }
        if session == nil {
            clock = ReadingClock(patience: 300)
            saved = 0
            session = ReadingSession(id: newId(), editionId: edition, startAt: isoStamp(.now), pagesTurned: 0)
        }
        clock.sign(at: .now)
    }
    func turned(_ pages: Int) {
        sign()
        session?.pagesTurned? += pages
    }
    func tick() {
        clock.tick(at: .now)
        store()
    }
    func pause() {
        clock.pause(at: .now)
        store()
        session = nil
    }
    private func store() {
        // Opening a book for a glance is not reading.
        guard var session, clock.seconds >= 5, clock.seconds > saved else { return }
        saved = clock.seconds
        session.activeSeconds = clock.seconds.rounded()
        session.endAt = isoStamp(.now)
        self.session = session
        save(session)
    }
}

private struct ContentsPanel: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: PdfReader

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let marks = app.bookmarks(of: book)
                if !marks.isEmpty {
                    Text("Bookmarks").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 8)
                    ForEach(marks) { mark in
                        HStack {
                            Button { reader.go(to: mark.locator.pageIndex ?? 0) } label: {
                                Label { Text("Page \((mark.locator.pageIndex ?? 0) + 1)") } icon: { Image(systemName: "bookmark.fill").foregroundStyle(Palette.brass) }
                                    .font(.folio(15)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                            }
                            Button { app.delete(mark) } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 44, height: 44) }
                                .accessibilityLabel("Remove bookmark")
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer().frame(height: 24)
                }
                Text("Contents").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 12)
                if reader.contents.isEmpty { Text("This PDF has no table of contents.").font(.folio(15)).foregroundStyle(Palette.muted) }
                ForEach(reader.contents) { entry in
                    Button { reader.go(to: entry.page) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: entry.title).multilineTextAlignment(.leading)
                            Spacer()
                            Text(entry.page + 1, format: .number).foregroundStyle(Palette.muted)
                        }
                        .font(.folio(15))
                        .padding(.leading, CGFloat(min(entry.depth, 4)) * 16)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ivory)
    }
}

private struct SearchPanel: View {
    let reader: PdfReader
    let file: URL?
    @State private var engine: PdfSearch?
    @State private var query = ""
    @State private var hits: [PageHit]?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Search in the book").font(.folio(20, .semibold)).foregroundStyle(Palette.ink)
            TextField("Word or phrase", text: $query)
                .focused($focused).autocorrectionDisabled().fieldFrame()
                .accessibilityIdentifier("query")
            if let hits {
                Text(hits.isEmpty ? "Nothing found. A scanned book has no text to search." : "\(hits.count) results").font(.folio(13)).foregroundStyle(Palette.muted)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(hits) { result in
                            Button { reader.show(result) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Page \(result.pageIndex + 1)").font(.folio(12, .semibold)).foregroundStyle(Palette.kicker)
                                    Text("\(clean(result.hit.before))\(Text(verbatim: clean(result.hit.match)).foregroundStyle(Palette.ink).bold())\(clean(result.hit.after))")
                                        .font(.folio(14)).lineLimit(3).multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.vertical, 10)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("hit")
                            Divider()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .foregroundStyle(Palette.text)
        .background(Palette.ivory)
        .onAppear { focused = true }
        .task(id: query) {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty, let file else {
                hits = nil
                return
            }
            // Wait for a pause in typing. A new letter cancels this task.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let engine = engine ?? PdfSearch(url: file)
            self.engine = engine
            if let found = try? await engine.find(query), !Task.isCancelled { hits = found }
        }
    }

    private func clean(_ s: String) -> String { plainArabic(s.replacing("\n", with: " ")) }
}
