import FolioAI
import FolioCore
import FolioLibrary
import PDFKit
import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.room) private var room
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks
    let book: Book
    @State private var reader: PdfReader?
    @State private var panel: Panel?
    @State private var editing: Annotation?
    @State private var meter = ReadingMeter()
    /// What the Ask panel works on, when it is not the open pages.
    @State private var passage: AskSource?
    /// Kept while the book is open, because on a small screen the panel closes to show the page.
    @State private var query = ""
    /// A note to open once the panel is away. Two sheets cannot be up together.
    @State private var next: Annotation?
    @State private var askHeight = PresentationDetent.large
    @State private var offersFinger = false
    let file: URL?
    let start: Int?

    enum Panel { case contents, search, notes, ask }
    private var prefs: Preferences { .shared }

    var body: some View {
        Group {
            if let reader {
                MarginHost(book: book, reader: reader, takePen: { takePen(reader) }) { VStack(spacing: 0) {
                    if !app.isFocused { topBar(reader) }
                    ZStack {
                        PdfPages(
                            reader: reader, theme: prefs.theme, tinted: prefs.tintsPages, singlePage: prefs.singlePage || room != .wide, room: room, tool: reader.ink.tool,
                            fingerDraws: prefs.fingerDraws && !reader.ink.isPencilOnly
                        )
                        // Above a bar there is nothing to ignore. The keyboard for the margin must not make the book taller.
                        .ignoresSafeArea(.container, edges: app.isFocused || room == .low || (room == .wide && reader.count == 1) ? .bottom : [])
                        // On a small screen they would lie on the words. There the arrows are in the bars and the edges of the page turn it.
                        if room == .wide || (app.isFocused && speaks) { turnButtons(reader) } else if app.isFocused { arrowKeys(reader) }
                    }
                    // Also beside a camera cutout, where the pages do not reach.
                    .background(Palette.desk)
                    .overlay(alignment: .bottom) { if room != .tall || app.isFocused { tools(reader).padding(.bottom, room == .wide ? 16 : 8) } }
                    .overlay(alignment: .topTrailing) { if app.isFocused { leaveFocus } }
                    if !app.isFocused {
                        switch room {
                        case .wide: if reader.count > 1 { slider(reader) }
                        case .tall: bottomBar(reader)
                        case .low: EmptyView()
                        }
                    }
                } }
                .ignoresSafeArea(room == .wide ? [] : .keyboard)
                // Beside the book where there is room, over it where there is not. Both are always here, so a window that
                // changes its size keeps the open book.
                .inspector(isPresented: Binding { panel != nil && room == .wide } set: { if !$0, room == .wide { panel = nil } }) {
                    panelContent(reader).inspectorColumnWidth(min: 280, ideal: 360, max: 440).presentationBackground(Palette.ivory)
                }
                .sheet(isPresented: Binding { panel != nil && room != .wide } set: { if !$0, room != .wide { panel = nil } }, onDismiss: {
                    editing = next
                    next = nil
                }) { panelSheet(reader) }
                .alert("Draw with your finger?", isPresented: $offersFinger) {
                    Button("Draw with a finger") {
                        prefs.fingerDraws = true
                        reader.ink.tool = .pen
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("While the pen is out, one finger draws and two fingers move and enlarge the page. The arrows turn pages. Tap Done and your finger turns pages again.") }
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
        reader.onMiddle = { [app] in app.isFocused.toggle() }
        reader.ink.onChange = { [app, book] in app.changeInk(of: book, add: $0, remove: $1) }
        app.openInk = reader.ink
        meter.begin(book.edition.id) { [app] in app.save($0) }
        self.reader = reader
        reader.draw(app.notes(of: book))
        Task { reader.ink.load(await app.ink(of: book)) }
        Sound.shared.setReading(true)
        UIApplication.shared.isIdleTimerDisabled = prefs.staysAwake
    }

    // MARK: Bars

    @ViewBuilder private func topBar(_ reader: PdfReader) -> some View {
        switch room {
        case .wide: bar(reader)
        case .tall:
            smallBar(reader) {
                bookmark(reader)
                appearance
                focus
            }
        case .low:
            smallBar(reader) {
                HStack(spacing: 0) {
                    arrow("chevron.left", reader, forward: reader.isRTL)
                    arrow("chevron.right", reader, forward: !reader.isRTL)
                }
                .environment(\.layoutDirection, .leftToRight)
                bookmark(reader)
                panels(reader)
                appearance
                focus
            }
        }
    }

    /// The top bar of a small screen: the way back, the book and its page, then some buttons.
    private func smallBar(_ reader: PdfReader, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 0) {
            Button { app.show(app.screen) } label: { symbol("chevron.backward", on: false) }.accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: book.title).font(.title(15, for: book.title, max: 19)).foregroundStyle(Palette.text).lineLimit(1)
                pageLabel(reader, size: 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .frame(minHeight: room == .low ? 44 : 50)
        .background(Palette.ivory)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    /// Under the page of a small upright screen: the place in the book, then the tools. What a selection needs lies over both, never over the words.
    private func bottomBar(_ reader: PdfReader) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                arrow("chevron.left", reader, forward: reader.isRTL)
                if reader.count > 1 { place(reader) } else { Spacer() }
                arrow("chevron.right", reader, forward: !reader.isRTL)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(height: 48)
            if reader.ink.tool != nil, !reader.margin.isPanel {
                InkBar(book: book, reader: reader)
            } else {
                HStack(spacing: 0) { panels(reader) }.frame(maxWidth: 420).frame(height: 48)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(Palette.ivory)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .overlay(alignment: .bottom) {
            if reader.ink.tool == nil, reader.picked?.parts.isEmpty == false {
                tools(reader).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.ivory)
            }
        }
    }

    @ViewBuilder private func panels(_ reader: PdfReader) -> some View {
        let wide = room == .tall ? CGFloat.infinity : 44
        tool("Contents", "list.bullet", .contents).frame(maxWidth: wide)
        tool("Search in the book", "magnifyingglass", .search).frame(maxWidth: wide)
        tool("Notes", "note.text", .notes).frame(maxWidth: wide)
        if room != .low { MarginButton(reader: reader).frame(maxWidth: wide) }
        icon("Pen", "pencil.tip.crop.circle", on: reader.ink.tool != nil) { takePen(reader) }.frame(maxWidth: wide)
        if Assistant.shared.isReady { tool("Ask", "sparkles", .ask).frame(maxWidth: wide) }
    }

    /// Without a Pencil the finger must draw, and then it cannot turn pages. The reader decides that, once.
    private func takePen(_ reader: PdfReader) {
        if reader.ink.tool != nil {
            reader.ink.tool = nil
        } else if !Preferences.hasPencil, !prefs.fingerDraws {
            offersFinger = true
        } else {
            reader.ink.tool = .pen
        }
    }

    private func arrow(_ name: String, _ reader: PdfReader, forward: Bool) -> some View {
        Button { reader.turn(forward: forward) } label: { symbol(name, on: false) }
            .buttonStyle(.plain)
            .opacity(reader.canTurn(forward: forward) ? 1 : 0.3)
            .disabled(!reader.canTurn(forward: forward))
            .accessibilityLabel(forward ? "Next page" : "Previous page")
            .keyboardShortcut(name == "chevron.left" ? .leftArrow : .rightArrow, modifiers: [])
    }

    /// The arrow keys of a keyboard still work when no arrow is on the screen.
    private func arrowKeys(_ reader: PdfReader) -> some View {
        HStack {
            arrow("chevron.left", reader, forward: reader.isRTL)
            arrow("chevron.right", reader, forward: !reader.isRTL)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: Panels

    @ViewBuilder private func panelContent(_ reader: PdfReader) -> some View {
        // On a small screen the page lies behind the panel, so choosing a place closes it.
        let chosen = { if room != .wide { panel = nil } }
        switch panel {
        case .contents: ContentsPanel(book: book, reader: reader, hasSlider: room == .low, chosen: chosen)
        case .notes:
            NotesPanel(book: book, reader: reader, chosen: chosen) { note in
                if room == .wide { editing = note } else {
                    next = note
                    panel = nil
                }
            }
        case .ask:
            AskPanel(sources: sources(reader)) { page in
                reader.go(to: page)
                // Closing would throw the answer away, so the panel steps aside. On a low screen a sheet is always full, and it must close.
                if room == .low { panel = nil } else { askHeight = .fraction(0.4) }
            }
        case .search, nil: SearchPanel(reader: reader, file: file, query: $query, chosen: chosen)
        }
    }

    @ViewBuilder private func panelSheet(_ reader: PdfReader) -> some View {
        let content = panelContent(reader).padding(.top, 8)
            .overlay(alignment: .topTrailing) { CloseButton { panel = nil } }
            .background(Palette.ivory)
            .presentationBackground(Palette.ivory)
            .presentationDragIndicator(.visible)
            .tint(Palette.ink)
        if panel == .ask {
            content.presentationDetents([.fraction(0.4), .large], selection: $askHeight)
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.4)))
                .onAppear { askHeight = .large }
        } else {
            content
        }
    }

    // MARK: Pieces of the bars

    private func pageLabel(_ reader: PdfReader, size: CGFloat) -> some View {
        Text(reader.pageLabel).font(.folio(size, max: room == .wide ? .infinity : 16)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
            .accessibilityIdentifier("page")
            #if DEBUG
            .accessibilityValue("\(TurnProbe.shared.sounds) | \(TurnProbe.shared.frames)\(room == .wide ? "" : String(format: " zoom %.2f", TurnProbe.shared.zoom))")
            #endif
    }

    private func bookmark(_ reader: PdfReader) -> some View {
        let marked = app.bookmarks(of: book).contains { $0.locator.pageIndex.map(reader.open.contains) ?? false }
        return icon(marked ? "Remove bookmark" : "Bookmark this page", marked ? "bookmark.fill" : "bookmark", on: false) {
            let page = app.bookmarks(of: book).compactMap(\.locator.pageIndex).first(where: reader.open.contains) ?? reader.page
            app.toggleBookmark(book, page: page)
        }
    }

    private var appearance: some View {
        Menu {
            @Bindable var prefs = Preferences.shared
            Picker("Paper", selection: $prefs.theme) { ForEach(Theme.allCases) { Text($0.name).tag($0) } }
            Group {
                Toggle("Color the pages too", isOn: $prefs.tintsPages)
                if room == .wide { Toggle("One page at a time", isOn: $prefs.singlePage) }
                if Hand.isHere { Toggle("My words in handwriting", isOn: $prefs.handwriting) }
            }
            // Without this a menu shows them dimmed, and they cannot be tapped.
            .toggleStyle(.automatic)
        } label: { symbol("textformat.size", on: false) }
            .accessibilityLabel("Appearance")
    }

    private var focus: some View {
        icon("Focus", "arrow.up.left.and.arrow.down.right", on: false) {
            panel = nil
            app.isFocused = true
        }
    }

    private func bar(_ reader: PdfReader) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(1)
            Spacer()
            pageLabel(reader, size: 14).fixedSize().padding(.trailing, 8)
            bookmark(reader)
            panels(reader)
            appearance
            focus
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    markColors(reader, picked)
                    pickedActions(reader, picked)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 4) { markColors(reader, picked) }
                    HStack(spacing: 4) { pickedActions(reader, picked) }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, room == .tall ? 0 : 4)
            .background(Palette.sheet, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(room == .tall && !app.isFocused ? 0 : 0.18), radius: 8, y: 4)
        }
    }

    private func markColors(_ reader: PdfReader, _ picked: PdfReader.Picked) -> some View {
        ForEach(AnnotationColor.allCases, id: \.self) { color in
            Button { mark(reader, picked, .highlight, color) } label: { Dot(color: Palette.mark(color), selected: color == prefs.markColor) }.accessibilityLabel("Highlight")
                .accessibilityValue(color.name)
        }
    }

    @ViewBuilder private func pickedActions(_ reader: PdfReader, _ picked: PdfReader.Picked) -> some View {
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

    private func small(_ label: LocalizedStringKey, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: name).font(.system(size: 17))
                Text(label).font(.folio(11, max: room == .wide ? .infinity : 14)).lineLimit(1)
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

    private func place(_ reader: PdfReader) -> some View { PlaceSlider(reader: reader) }

    private func slider(_ reader: PdfReader) -> some View {
        place(reader)
            .padding(.horizontal, 28)
            .frame(height: 52)
            .background(Palette.ivory.ignoresSafeArea(edges: .bottom))
    }
}

private struct PlaceSlider: View {
    let reader: PdfReader
    var body: some View {
        Slider(value: Binding { Double(reader.page) } set: { reader.go(to: Int($0.rounded())) }, in: 0 ... Double(reader.count - 1), step: 1) { Text("Page") }
            .tint(Palette.brass)
            .accessibilityValue(Text(reader.pageLabel))
            .environment(\.layoutDirection, reader.isRTL ? .rightToLeft : .leftToRight)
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
    /// A low screen has no room for the slider under the page, so it is here.
    let hasSlider: Bool
    let chosen: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if hasSlider, reader.count > 1 {
                    Text(reader.pageLabel).font(.folio(20, .semibold)).foregroundStyle(Palette.ink)
                    PlaceSlider(reader: reader).frame(height: 52).padding(.bottom, 12)
                }
                let marks = app.bookmarks(of: book)
                if !marks.isEmpty {
                    Text("Bookmarks").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 8)
                    ForEach(marks) { mark in
                        HStack {
                            Button { reader.go(to: mark.locator.pageIndex ?? 0); chosen() } label: {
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
                    Button { reader.go(to: entry.page); chosen() } label: {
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
    @Binding var query: String
    let chosen: () -> Void
    @State private var engine: PdfSearch?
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
                            Button { reader.show(result); chosen() } label: {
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
        .onAppear { focused = query.isEmpty }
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
