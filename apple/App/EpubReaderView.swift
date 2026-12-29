import FolioCore
import FolioLibrary
import SwiftUI

/// An open EPUB: the pages, and the same bars and panels a PDF has.
struct EpubReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.room) private var room
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks
    let book: Book
    let file: URL?
    let start: EpubLocator?
    @State private var reader: EpubReader?
    @State private var isMissing = false
    @State private var panel: Panel?
    @State private var showsAppearance = false
    @State private var editing: Annotation?
    /// A note without a place, waiting for the reader to show where it belongs.
    @State private var placing: Annotation?
    @State private var meter = ReadingMeter()
    /// Where the slider is while a finger holds it.
    @State private var sliding: Double?
    @State private var isSlow = false
    /// Kept while the book is open, because on a small screen the panel closes to show the page.
    @State private var query = ""
    /// A note to open once the panel is away. Two sheets cannot be up together.
    @State private var next: Annotation?
    @State private var offersFinger = false

    enum Panel { case contents, search, notes }
    private var prefs: Preferences { .shared }

    var body: some View {
        ZStack {
            // Something must be here while the book is being opened, or nothing below would run.
            Palette.desk
            if let reader {
                EpubSheetHost(book: book, reader: reader, takePen: { takePen(reader) }) { isBelow in VStack(spacing: 0) {
                    if !app.isFocused { topBar(reader) }
                    ZStack {
                        EpubPages(reader: reader, theme: prefs.theme, settings: EpubSettings.shared.values, singlePage: prefs.singlePage || room != .wide, isSmall: room != .wide)
                            .ignoresSafeArea(edges: .bottom)
                        if reader.hasFailed { failure(reader) } else if reader.place == nil, isSlow { ProgressView().controlSize(.large).tint(Palette.ink) }
                        // On a small screen they would lie on the words. There the arrows are in the bars and the edges of the page turn it.
                        if room == .wide || (app.isFocused && speaks) { turnButtons(reader) } else if app.isFocused { arrowKeys(reader) }
                    }
                    .overlay(alignment: .bottom) {
                        // On an upright small screen what a selection needs lies over the bar, never over the words.
                        if room != .tall || app.isFocused || isBelow || placing != nil || reader.footnote != nil { tools(reader).padding(.bottom, room == .wide ? 16 : 8) }
                    }
                    .overlay(alignment: .topTrailing) { if app.isFocused { leaveFocus } }
                    // A sheet under the text needs this room more. A swipe still turns the page.
                    if !app.isFocused, !isBelow {
                        switch room {
                        case .wide: slider(reader)
                        case .tall: bottomBar(reader)
                        case .low: EmptyView()
                        }
                    }
                } }
                // The keyboard of the search field covers the page. Making the page smaller would set the whole chapter again.
                .ignoresSafeArea(.keyboard)
                // Beside the book where there is room, over it where there is not, as for a PDF.
                .inspector(isPresented: Binding { panel != nil && room == .wide } set: { if !$0, room == .wide { panel = nil } }) {
                    panelContent(reader).inspectorColumnWidth(min: 280, ideal: 360, max: 440).presentationBackground(Palette.ivory)
                }
                .sheet(isPresented: Binding { panel != nil && room != .wide } set: { if !$0, room != .wide { panel = nil } }, onDismiss: {
                    editing = next
                    next = nil
                }) {
                    panelContent(reader).padding(.top, 8)
                        .overlay(alignment: .topTrailing) { CloseButton { panel = nil } }
                        .background(Palette.ivory)
                        .presentationBackground(Palette.ivory)
                        .presentationDragIndicator(.visible)
                        .tint(Palette.ink)
                }
                .alert("Draw with your finger?", isPresented: $offersFinger) {
                    Button("Draw with a finger") {
                        prefs.fingerDraws = true
                        reader.ink.tool = .pen
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("While the pen is out, one finger draws on the sheet and two fingers move it. Tap Done to type again.") }
                .alert("Open this link?", isPresented: Binding { reader.link != nil } set: { if !$0 { reader.link = nil } }, presenting: reader.link) { url in
                    Button("Open in browser") { UIApplication.shared.open(url) }
                    Button("Stay in the book", role: .cancel) {}
                } message: { Text(verbatim: $0.absoluteString) }
                .sheet(item: $editing) { NoteEditor(note: $0) }
                .onChange(of: reader.tapped) { _, id in
                    guard let id else { return }
                    if let sheet = app.sheets.first(where: { $0.id == id }) { reader.openSheet(sheet.id) } else { editing = app.annotations.first { $0.id == id } }
                    reader.tapped = nil
                }
                .onChange(of: app.annotations) { reader.draw(app.notes(of: book)) }
                .onChange(of: app.bookmarks) { reader.setBookmarks(app.bookmarks(of: book)) }
                .task(id: reader.place == nil) {
                    isSlow = false
                    guard reader.place == nil else { return }
                    try? await Task.sleep(for: .milliseconds(400))
                    isSlow = !Task.isCancelled
                }
            } else if isMissing {
                ContentUnavailableView("This book could not be opened", systemImage: "book.closed", description: Text("Its file is missing or damaged. Your other books are safe."))
            }
        }
        .background(Palette.desk.ignoresSafeArea())
        .task { await load() }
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

    /// Without a Pencil the finger must draw. The reader decides that, once.
    private func takePen(_ reader: EpubReader) {
        if !Preferences.hasPencil, !prefs.fingerDraws { offersFinger = true } else { reader.ink.tool = .pen }
    }

    private func load() async {
        guard reader == nil else { return }
        // Reading the list of files of a large book must not hold up the screen.
        guard let file, let source = await Task.detached(operation: { try? EpubBook(url: file) }).value else {
            isMissing = true
            return
        }
        guard !Task.isCancelled else { return }
        let reader = EpubReader(book: source, editionId: book.edition.id, title: book.title, isRTL: book.direction == .rtl, start: start)
        reader.onMove = { [app] in app.savePosition($0) }
        reader.onTurn = { [meter] in meter.turned($0) }
        reader.onSign = { [meter] in meter.sign() }
        reader.onMiddle = { [app] in app.isFocused.toggle() }
        meter.begin(book.edition.id) { [app] in app.save($0) }
        #if DEBUG
        // Notes as the web reader writes them, for UI tests. They go through the same store.
        if app.notes(of: book).isEmpty, let data = ProcessInfo.processInfo.environment["FOLIO_TEST_PLACES"]?.data(using: .utf8), let places = try? JSONDecoder().decode([EpubLocator].self, from: data) {
            for (n, place) in places.enumerated() {
                var place = place
                place.editionId = book.edition.id
                app.save(Annotation(id: "test-\(n)", editionId: book.edition.id, type: .highlight, locator: .epub(place), quote: place.quote, personalText: "Note \(n)", color: .sun, place: "", createdAt: isoStamp(.now), updatedAt: isoStamp(.now)))
            }
        }
        #endif
        reader.draw(app.notes(of: book))
        reader.setBookmarks(app.bookmarks(of: book))
        reader.setSheets(app.sheets(of: book))
        reader.ink.onChange = { [app, book] in app.changeInk(of: book, add: $0, remove: $1) }
        app.openInk = reader.ink
        reader.ink.onItems = { [app, book] in app.changeItems(of: book, add: $0, remove: $1) }
        reader.ink.picture = { [app] in app.file(of: $0) }
        reader.ink.loadItems(app.items(of: book))
        if let id = app.wantsSheet {
            app.wantsSheet = nil
            reader.openSheet(id)
        }
        self.reader = reader
        Task { reader.ink.load(await app.ink(of: book)) }
        Sound.shared.setReading(true)
        UIApplication.shared.isIdleTimerDisabled = prefs.staysAwake
    }

    private func failure(_ reader: EpubReader) -> some View {
        VStack(spacing: 14) {
            Text("These pages could not be shown").font(.folio(20, .semibold)).foregroundStyle(Palette.ink)
            Text("Your place and your notes are safe.").font(.folio(15)).foregroundStyle(Palette.muted)
            Button("Try again") { reader.tryAgain() }.buttonStyle(MainButton())
        }
    }

    // MARK: Bars

    private func percent(_ reader: EpubReader) -> String { (sliding ?? reader.progress).formatted(.percent.precision(.fractionLength(0))) }

    /// Page numbers change with the size of the type, so they are counted inside the chapter only.
    private func pageLabel(_ reader: EpubReader) -> Text {
        guard let place = reader.place else { return Text(verbatim: percent(reader)) }
        return Text("Part \(reader.chapter + 1), page \(place.opening + 1) of \(place.count), \(percent(reader))")
    }

    @ViewBuilder private func topBar(_ reader: EpubReader) -> some View {
        switch room {
        case .wide: bar(reader)
        case .tall:
            smallBar(reader) {
                back(reader)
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
                back(reader)
                bookmark(reader)
                panels
                appearance
                focus
            }
        }
    }

    private func bar(_ reader: EpubReader) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(1)
            Spacer()
            back(reader)
            place(reader, Text(verbatim: percent(reader)).font(.folio(14))).fixedSize().padding(.trailing, 8)
            bookmark(reader)
            panels
            EpubSheetButton(book: book, reader: reader)
            appearance
            focus
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .background(Palette.ivory)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    /// The top bar of a small screen, the same as for a PDF: the way back, the book and its page, then some buttons.
    private func smallBar(_ reader: EpubReader, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 0) {
            icon("Back", "chevron.backward", on: false) { app.show(app.screen) }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: book.title).font(.title(15, for: book.title, max: 19)).foregroundStyle(Palette.text).lineLimit(1)
                place(reader, pageLabel(reader).font(.folio(12, max: 16)))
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

    /// Under the page of a small upright screen: the place in the book, then the tools.
    private func bottomBar(_ reader: EpubReader) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                arrow("chevron.left", reader, forward: reader.isRTL)
                placeSlider(reader)
                arrow("chevron.right", reader, forward: !reader.isRTL)
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(height: 48)
            HStack(spacing: 0) {
                panels
                EpubSheetButton(book: book, reader: reader).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 420).frame(height: 48)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(Palette.ivory)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .overlay(alignment: .bottom) {
            if placing == nil, reader.footnote == nil, reader.picked != nil {
                tools(reader).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.ivory)
            }
        }
    }

    private func place(_ reader: EpubReader, _ words: Text) -> some View {
        words.foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
            .accessibilityLabel(pageLabel(reader)).accessibilityIdentifier("page")
            #if DEBUG
            .accessibilityValue("\(TurnProbe.shared.sounds) | \(TurnProbe.shared.frames)")
            #endif
    }

    @ViewBuilder private func back(_ reader: EpubReader) -> some View {
        if !reader.trail.isEmpty { icon("Back to where you were", "arrow.uturn.backward", on: false) { reader.goBack() } }
    }
    private func bookmark(_ reader: EpubReader) -> some View {
        icon(reader.marked.isEmpty ? "Bookmark this page" : "Remove bookmark", reader.marked.isEmpty ? "bookmark" : "bookmark.fill", on: false) { toggleBookmark(reader) }
    }
    @ViewBuilder private var panels: some View {
        let wide = room == .tall ? CGFloat.infinity : 44
        tool("Contents", "list.bullet", .contents).frame(maxWidth: wide)
        tool("Search in the book", "magnifyingglass", .search).frame(maxWidth: wide)
        tool("Notes", "note.text", .notes).frame(maxWidth: wide)
    }
    private var appearance: some View {
        icon("Appearance", "textformat.size", on: showsAppearance) { showsAppearance = true }
            .popover(isPresented: $showsAppearance) { EpubAppearance(isSmall: room != .wide) }
    }
    private var focus: some View {
        icon("Focus", "arrow.up.left.and.arrow.down.right", on: false) {
            panel = nil
            app.isFocused = true
        }
    }

    private func arrow(_ name: String, _ reader: EpubReader, forward: Bool) -> some View {
        let can = canTurn(reader, forward)
        return Button { reader.turn(forward: forward) } label: { Image(systemName: name).font(.system(size: 18)).frame(width: 44, height: 44).foregroundStyle(Palette.ink).contentShape(.rect) }
            .buttonStyle(.plain)
            .opacity(can ? 1 : 0.3)
            .disabled(!can)
            .accessibilityLabel(forward ? "Next page" : "Previous page")
            .keyboardShortcut(name == "chevron.left" ? .leftArrow : .rightArrow, modifiers: [])
    }

    /// The arrow keys of a keyboard still work when no arrow is on the screen.
    private func arrowKeys(_ reader: EpubReader) -> some View {
        HStack {
            arrow("chevron.left", reader, forward: reader.isRTL)
            arrow("chevron.right", reader, forward: !reader.isRTL)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func panelContent(_ reader: EpubReader) -> some View {
        // On a small screen the page lies behind the panel, so choosing a place closes it.
        let chosen = { if room != .wide { panel = nil } }
        switch panel {
        case .contents: EpubContents(book: book, reader: reader, slider: room == .low ? AnyView(placeSlider(reader).frame(height: 52)) : nil, chosen: chosen)
        case .notes:
            EpubNotes(book: book, reader: reader, chosen: chosen, edit: { note in
                if room == .wide { editing = note } else {
                    next = note
                    panel = nil
                }
            }, place: { note in
                placing = note
                chosen()
                if let at = note.locator.passage { Task { await reader.show(at) } }
            })
        case .search, nil: EpubSearchPanel(reader: reader, query: $query, chosen: chosen)
        }
    }

    private func toggleBookmark(_ reader: EpubReader) {
        if reader.marked.isEmpty {
            guard let at = reader.placeNow else { return }
            app.save(Bookmark(id: newId(), editionId: book.edition.id, locator: .epub(at), label: reader.label, createdAt: isoStamp(.now)))
        } else {
            for mark in app.bookmarks where reader.marked.contains(mark.id) { app.delete(mark) }
        }
    }

    private func icon(_ label: LocalizedStringKey, _ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 18)).frame(width: 44, height: 44)
                .foregroundStyle(on ? Palette.onButton : Palette.ink)
                .background(on ? Palette.button : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tool(_ label: LocalizedStringKey, _ name: String, _ which: Panel) -> some View {
        icon(label, name, on: panel == which) { panel = panel == which ? nil : which }
    }

    private var leaveFocus: some View {
        Button { app.isFocused = false } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 16)).frame(width: 44, height: 44)
                .foregroundStyle(Palette.ink).background(Palette.sheet.opacity(0.7), in: .circle)
        }
        .buttonStyle(.plain).keyboardShortcut(.escape, modifiers: []).padding(12).accessibilityLabel("Leave focus")
    }

    // MARK: Over the page

    @ViewBuilder private func tools(_ reader: EpubReader) -> some View {
        if let note = placing {
            card {
                VStack(spacing: 10) {
                    Text("Select the words this note belongs to.").font(.folio(15))
                    HStack(spacing: 10) {
                        Button("Cancel") { placing = nil }.buttonStyle(QuietButton())
                        Button("Place the note here") { place(note, reader) }.buttonStyle(MainButton()).disabled(reader.picked == nil)
                    }
                }
                .padding(8)
            }
        } else if let note = reader.footnote {
            card { footnote(note, reader).padding(10) }.frame(maxWidth: 560).padding(.horizontal, room == .wide ? 24 : 10)
        } else if let picked = reader.picked {
            card {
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
            }
        }
    }

    private func markColors(_ reader: EpubReader, _ picked: EpubReader.Picked) -> some View {
        ForEach(AnnotationColor.allCases, id: \.self) { color in
            Button { mark(reader, picked, .highlight, color) } label: { Dot(color: Palette.mark(color), selected: color == prefs.markColor) }
                .accessibilityLabel("Highlight").accessibilityValue(color.name)
        }
    }

    @ViewBuilder private func pickedActions(_ reader: EpubReader, _ picked: EpubReader.Picked) -> some View {
        small("Underline", "underline") { mark(reader, picked, .underline, prefs.markColor) }
        small("Note", "square.and.pencil") { editing = mark(reader, picked, .note, prefs.markColor) }
        small("Copy", "doc.on.doc") {
            UIPasteboard.general.string = picked.quote
            reader.unselect()
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, room == .tall ? 0 : 4)
            .background(Palette.sheet, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }

    private func footnote(_ note: EpubReader.Footnote, _ reader: EpubReader) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Group { if note.text.count > 400 { ScrollView { words(note.text) }.frame(height: room == .low ? 130 : 220) } else { words(note.text) } }
            .environment(\.layoutDirection, guessDirection(note.text) == .rtl ? .rightToLeft : .leftToRight)
            HStack {
                Button("Go to the note") {
                    reader.footnote = nil
                    reader.go(to: note.href, fragment: note.fragment)
                }
                .buttonStyle(QuietButton())
                Spacer()
                Button("Close") { reader.footnote = nil }.buttonStyle(QuietButton())
            }
        }
    }
    private func words(_ text: String) -> some View {
        Text(verbatim: text).font(.quote(17, for: text)).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("footnote")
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

    @discardableResult
    private func mark(_ reader: EpubReader, _ picked: EpubReader.Picked, _ type: AnnotationType, _ color: AnnotationColor) -> Annotation {
        let now = isoStamp(.now), at = reader.locator(picked.chapter, picked.range)
        let note = Annotation(
            id: newId(), editionId: book.edition.id, type: type, locator: .epub(at), quote: at.quote, color: color,
            place: reader.label(at: at.start, in: picked.chapter), createdAt: now, updatedAt: now
        )
        if type == .highlight { prefs.markColor = color }
        app.save(note)
        reader.unselect()
        return note
    }

    /// The reader's own words, color and review mark stay; only the place and the words it points to are new.
    private func place(_ note: Annotation, _ reader: EpubReader) {
        guard let picked = reader.picked, var note = app.annotations.first(where: { $0.id == note.id }) else { return }
        let at = reader.locator(picked.chapter, picked.range)
        note.locator = .epub(at)
        note.quote = at.quote
        note.place = reader.label(at: at.start, in: picked.chapter)
        app.save(note)
        reader.unselect()
        placing = nil
    }

    /// The left button goes where the left edge of the book leads: back in English, forward in Persian.
    private func turnButtons(_ reader: EpubReader) -> some View {
        HStack {
            turn("chevron.left", reader, forward: reader.isRTL).keyboardShortcut(.leftArrow, modifiers: [])
            Spacer()
            turn("chevron.right", reader, forward: !reader.isRTL).keyboardShortcut(.rightArrow, modifiers: [])
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 8)
        .opacity(app.isFocused ? 0.35 : 1)
    }

    /// While a chapter is being set the button stays, and the turn waits for it.
    private func canTurn(_ reader: EpubReader, _ forward: Bool) -> Bool { reader.place == nil ? !reader.hasFailed : reader.canTurn(forward: forward) }

    private func turn(_ symbol: String, _ reader: EpubReader, forward: Bool) -> some View {
        let can = canTurn(reader, forward)
        return Button { reader.turn(forward: forward) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                .foregroundStyle(Palette.ink)
                .background(Palette.sheet.opacity(0.92), in: .circle)
        }
        .buttonStyle(.plain)
        .opacity(can ? 1 : 0)
        .disabled(!can)
        .accessibilityLabel(forward ? "Next page" : "Previous page")
    }

    private func slider(_ reader: EpubReader) -> some View { placeSlider(reader).padding(.horizontal, 28).frame(height: 52).background(Palette.ivory) }

    private func placeSlider(_ reader: EpubReader) -> some View {
        Slider(value: Binding { sliding ?? reader.progress } set: { sliding = $0 }, in: 0 ... 1) { Text("Page") } onEditingChanged: { holds in
            guard !holds, let to = sliding else { return }
            sliding = nil
            reader.go(to: to)
        }
        .tint(Palette.brass)
        .accessibilityValue(pageLabel(reader))
        .accessibilityAdjustableAction { reader.turn(forward: $0 == .increment) }
        .environment(\.layoutDirection, reader.isRTL ? .rightToLeft : .leftToRight)
    }
}

// MARK: Panels

private struct EpubContents: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: EpubReader
    /// A low screen has no room for the slider under the page, so it is here.
    let slider: AnyView?
    let chosen: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let slider {
                    Text(verbatim: reader.progress.formatted(.percent.precision(.fractionLength(0)))).font(.folio(20, .semibold)).foregroundStyle(Palette.ink)
                    slider.padding(.bottom, 12)
                }
                let marks = app.bookmarks(of: book).sorted { reader.isBefore($0.locator, $1.locator) }
                if !marks.isEmpty {
                    Text("Bookmarks").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 8)
                    ForEach(marks) { mark in
                        HStack {
                            Button {
                                if let at = mark.locator.passage { Task { await reader.show(at) } }
                                chosen()
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: mark.label).lineLimit(1)
                                        Text(verbatim: mark.locator.passage?.quote.replacing("\n", with: " ") ?? "").font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(1)
                                    }
                                } icon: { Image(systemName: "bookmark.fill").foregroundStyle(Palette.brass) }
                                    .font(.folio(15)).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
                            }
                            .accessibilityIdentifier("bookmark-row")
                            Button { app.delete(mark) } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Palette.muted).frame(width: 44, height: 44) }
                                .accessibilityLabel("Remove bookmark")
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer().frame(height: 24)
                }
                Text("Contents").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 12)
                if reader.book.contents.isEmpty { Text("This book has no table of contents.").font(.folio(15)).foregroundStyle(Palette.muted) }
                ForEach(Array(reader.book.contents.enumerated()), id: \.offset) { _, entry in
                    let isHere = entry.label == reader.label
                    Button {
                        reader.go(to: entry.href, fragment: entry.fragment)
                        chosen()
                    } label: {
                        Text(verbatim: entry.label).multilineTextAlignment(.leading)
                            .font(.folio(15, isHere ? .semibold : .regular))
                            .padding(.leading, CGFloat(min(entry.depth, 4)) * 16)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isHere ? .isSelected : [])
                }
            }
            .padding(20)
        }
        .foregroundStyle(Palette.text)
        .background(Palette.ivory)
    }
}

private struct EpubNotes: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: EpubReader
    let chosen: () -> Void
    let edit: (Annotation) -> Void
    let place: (Annotation) -> Void

    var body: some View {
        let notes = app.notes(of: book).sorted { reader.isBefore($0.locator, $1.locator) }
        let sheets = app.sheets(of: book).filter { $0.kind == .sheet }.sorted { reader.isBefore($0.anchor, $1.anchor) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Notes").font(.folio(20, .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 12)
                if notes.isEmpty, sheets.isEmpty { Text("Hold a word on the page and drag to select. Then highlight it or write a note.").font(.folio(15)).foregroundStyle(Palette.muted) }
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            Button {
                                if let at = note.locator.passage { Task { await reader.show(at) } }
                                chosen()
                            } label: { NoteText(note: note) }
                                .buttonStyle(.plain).accessibilityIdentifier("note")
                            Button("Edit", systemImage: "square.and.pencil") { edit(note) }.labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }
                        if reader.lost.contains(note.id) {
                            Label("These words were not found in the book. The note is safe.", systemImage: "questionmark.circle").font(.folio(13)).foregroundStyle(Palette.kicker)
                                .accessibilityIdentifier("lost")
                            Button("Show its place again") { place(note) }.buttonStyle(QuietButton())
                        }
                    }
                    .padding(.vertical, 12)
                    Divider().overlay(Palette.line)
                }
                ForEach(sheets) { sheet in
                    Button {
                        if let at = sheet.anchor.passage { Task { await reader.show(at) } }
                        reader.openSheet(sheet.id)
                        chosen()
                    } label: { SheetNote(sheet: sheet, all: sheets, lines: reader.ink.lines(on: .sheet(sheet.id)), items: reader.ink.items(on: sheet.id)) }
                        .buttonStyle(.plain).padding(.vertical, 12).accessibilityIdentifier("sheet-note")
                    Divider().overlay(Palette.line)
                }
            }
            .padding(20)
        }
        .background(Palette.ivory)
    }
}

/// Search leaves the main thread, and prepares each chapter once.
private actor EpubSearch {
    private var prepared: [Int: NormalizedText] = [:]
    func find(_ query: String, in text: String, chapter: Int, limit: Int) -> [TextHit] {
        let ready = prepared[chapter] ?? NormalizedText(text)
        prepared[chapter] = ready
        return searchText(text, query, limit: limit, prepared: ready)
    }
}

private struct EpubSearchPanel: View {
    let reader: EpubReader
    @Binding var query: String
    let chosen: () -> Void
    @State private var engine = EpubSearch()
    @State private var hits: [Found]?
    @State private var isBusy = false
    @FocusState private var focused: Bool

    private struct Found: Identifiable {
        var chapter: Int
        var hit: TextHit
        var id: String { "\(chapter) \(hit.start)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Search in the book").font(.folio(20, .semibold)).foregroundStyle(Palette.ink)
            TextField("Word or phrase", text: $query)
                .focused($focused).autocorrectionDisabled().fieldFrame()
                .accessibilityIdentifier("query")
            if let hits {
                HStack(spacing: 8) {
                    if !hits.isEmpty || !isBusy { Text(hits.isEmpty ? "Nothing found." : "\(hits.count) results").font(.folio(13)).foregroundStyle(Palette.muted) }
                    if isBusy { ProgressView().controlSize(.small) }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(hits) { found in
                            Button {
                                reader.show(chapter: found.chapter, range: found.hit.start ..< found.hit.end)
                                chosen()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: reader.label(at: found.hit.start, in: found.chapter)).font(.folio(12, .semibold)).foregroundStyle(Palette.kicker)
                                    Text("\(clean(found.hit.before))\(Text(verbatim: clean(found.hit.match)).foregroundStyle(Palette.ink).bold())\(clean(found.hit.after))")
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
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                hits = nil
                isBusy = false
                return
            }
            // Wait for a pause in typing. A new letter cancels this task.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            isBusy = true
            var out: [Found] = []
            for chapter in reader.book.spine.indices where out.count < 200 {
                let text = await reader.text(of: chapter)
                let found = await engine.find(query, in: text, chapter: chapter, limit: 200 - out.count)
                guard !Task.isCancelled else { return }
                out += found.map { Found(chapter: chapter, hit: $0) }
                if !found.isEmpty || chapter == 0 { hits = out }
            }
            hits = out
            isBusy = false
        }
    }

    private func clean(_ s: String) -> String { s.replacing("\n", with: " ") }
}
