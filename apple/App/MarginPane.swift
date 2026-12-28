import FolioCore
import PDFKit
import SwiftUI

/// Whether the margin of the open book can be seen, and the marks of its sheets on the pages.
@MainActor @Observable
final class MarginState {
    /// The margin has a place beside the book. Without it, for example in portrait, it opens over the book.
    var fits = true
    private var panelOpen = false
    /// A phone on its side is too low for it. The panel waits there until the phone is upright again.
    var isTooLow = false
    /// A sheet whose mark on the page was tapped.
    var tapped: String?
    @ObservationIgnored private var marks: [SheetMark] = []

    var isPanel: Bool { !fits && panelOpen && !isTooLow }
    var isOpen: Bool { fits ? Preferences.shared.marginOpen : panelOpen }
    func show(_ open: Bool) { if fits { Preferences.shared.marginOpen = open } else { panelOpen = open } }

    func sheet(at point: CGPoint, on page: PDFPage) -> String? {
        page.annotations.lazy.compactMap { $0 as? SheetMark }.first { $0.bounds.insetBy(dx: -10, dy: -10).contains(point) }?.sheetId
    }

    /// `sheets` has the first sheet of each page.
    func mark(_ sheets: [Int: String], in reader: PdfReader) {
        var pages = Set(marks.compactMap(\.page))
        for mark in marks { mark.page?.removeAnnotation(mark) }
        marks = sheets.compactMap { index, id in
            guard let page = reader.document.page(at: index) else { return nil }
            // At the outer edge, where a paper put into a printed book would show. Even indexes are the pages after the fold.
            let mark = SheetMark(id, on: page, atRight: (index % 2 == 0) != reader.isRTL)
            page.addAnnotation(mark)
            pages.insert(page)
            return mark
        }
        reader.repaint(pages)
    }
}

/// A turned corner of brass: a sheet lies at this page.
final class SheetMark: PDFAnnotation, PaintedMark {
    let sheetId: String
    private let corner: [CGPoint]

    init(_ id: String, on page: PDFPage, atRight: Bool) {
        sheetId = id
        let box = page.bounds(for: .cropBox), shown = page.shownSize, turn = Rotation(degrees: page.rotation)
        let w = 0.075, h = w * shown.width / max(shown.height, 1), edge = atRight ? 1.0 : 0.0, inner = atRight ? 1 - w : w
        corner = [(edge, 0), (inner, 0), (edge, h), (inner, h)].map { x, y in
            let p = NormPoint(x, y).fromDisplay(turn)
            return CGPoint(x: box.minX + p.x * box.width, y: box.maxY - p.y * box.height)
        }
        let area = corner.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        super.init(bounds: area, forType: .stamp, withProperties: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The page paints it.
    override func draw(with _: PDFDisplayBox, in _: CGContext) {}

    func paint(in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.normal)
        for (points, color) in [([corner[0], corner[1], corner[2]], UInt32(0xD8CBAA)), ([corner[3], corner[1], corner[2]], 0xB39B68)] {
            context.setFillColor(UIColor(Color(hex: color)).cgColor)
            context.addLines(between: points)
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()
    }
}

private struct BesideMarginKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// The book shares its room with an open margin.
    var isBesideMargin: Bool {
        get { self[BesideMarginKey.self] }
        set { self[BesideMarginKey.self] = newValue }
    }
}

@MainActor
extension AppModel {
    func sheets(of book: Book, at page: Int) -> [MarginSheet] { sheets(of: book).filter { $0.kind == .sheet && $0.page == page } }

    /// Lays one sheet over the margin. Another one that lies open at the same pages is folded away.
    func unfold(_ id: String, of book: Book) {
        guard let sheet = sheets.first(where: { $0.id == id }) else { return }
        for other in sheets(of: book) where other.kind == .sheet && other.id != id && !other.folded && Margin.page(of: other.page) == Margin.page(of: sheet.page) {
            change(other.id, of: book) { $0.folded = true }
        }
        change(id, of: book) { $0.folded = false }
    }
    func insert(at page: Int, of book: Book, reader: PdfReader) {
        unfold(insertSheet(in: book, page: page, paper: Preferences.shared.paperStyle).id, of: book)
        reader.margin.show(true)
    }
    func showMargin(of reader: PdfReader) {
        reader.margin.show(true)
        guard reader.margin.isTooLow else { return }
        Task {
            // A panel that is just closing would swallow the message.
            try? await Task.sleep(for: .milliseconds(700))
            say("Turn the phone upright", "The margin needs more height. It opens there with everything you wrote.")
        }
    }
}

func pagesLabel(_ pages: ClosedRange<Int>) -> String {
    pages.count > 1 ? String(localized: "Pages \(pages.lowerBound + 1)–\(pages.upperBound + 1)") : String(localized: "Page \(pages.lowerBound + 1)")
}

// MARK: Layout

/// Puts the margin beside the book, or over it when there is too little room for both.
struct MarginHost<Pages: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.layoutDirection) private var direction
    let book: Book
    let reader: PdfReader
    /// Takes the pen, after asking when a finger must draw.
    let takePen: () -> Void
    @ViewBuilder let pages: Pages
    @Environment(\.room) private var size
    /// While the edge is being dragged.
    @State private var dragged: Double?
    private var prefs: Preferences { .shared }

    /// The end side of the book: right of an English one, left of a Persian one. See ADR43.
    private var atRight: Bool { reader.isRTL == prefs.marginFlipped }

    var body: some View {
        GeometryReader { place in
            let room = place.size.width
            let width = size != .wide ? nil : MarginLayout.width(room: room, height: place.size.height, share: dragged ?? prefs.marginShare)
            let beside = width != nil && prefs.marginOpen
            HStack(spacing: 0) {
                if beside, !atRight, let width { pane(width, room) }
                pages.environment(\.layoutDirection, direction).environment(\.isBesideMargin, beside)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if beside, atRight, let width { pane(width, room) }
            }
            .coordinateSpace(.named("margin-host"))
            .overlay { if reader.margin.isPanel { panel(room) } }
            .onChange(of: width != nil, initial: true) { _, fits in reader.margin.fits = fits }
            .onChange(of: size == .low, initial: true) { _, low in reader.margin.isTooLow = low }
        }
        .environment(\.layoutDirection, .leftToRight)
        // The keyboard lies over the margin. The book must not change its size because someone types.
        .ignoresSafeArea(.keyboard)
        .onAppear {
            reader.ink.onItems = { [app, book] in app.changeItems(of: book, add: $0, remove: $1) }
            reader.ink.picture = { [app] in app.file(of: $0) }
            reader.ink.loadItems(app.items(of: book))
            guard app.wantsMargin else { return }
            app.wantsMargin = false
            // After the first layout, which knows whether there is room beside the book.
            Task { app.showMargin(of: reader) }
        }
        .onChange(of: firstSheets, initial: true) { _, now in reader.margin.mark(now, in: reader) }
        .onChange(of: reader.margin.tapped) { _, id in
            guard let id else { return }
            reader.margin.tapped = nil
            app.unfold(id, of: book)
            app.showMargin(of: reader)
        }
    }

    private var firstSheets: [Int: String] {
        Dictionary(app.sheets(of: book).filter { $0.kind == .sheet }.map { ($0.page, $0.id) }, uniquingKeysWith: { first, _ in first })
    }

    private func pane(_ width: Double, _ room: Double) -> some View {
        MarginPane(book: book, reader: reader, atRight: atRight)
            .environment(\.layoutDirection, direction)
            .frame(width: width)
            .overlay(alignment: atRight ? .leading : .trailing) { handle(width, room).offset(x: atRight ? -12 : 12) }
            .zIndex(1)
    }

    private func handle(_ width: Double, _ room: Double) -> some View {
        Capsule().fill(Palette.brass).frame(width: 5, height: 52)
            .frame(width: 24).frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("margin-host"))
                    .onChanged { dragged = (atRight ? room - $0.location.x : $0.location.x) / room }
                    .onEnded { _ in
                        prefs.marginShare = width / room
                        dragged = nil
                    }
            )
            .accessibilityElement()
            .accessibilityIdentifier("margin-edge")
            .accessibilityLabel("Width of the margin")
            .accessibilityValue(Text(width / room, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { way in prefs.marginShare = min(max(width / room + (way == .increment ? 0.05 : -0.05), 0.1), 0.6) }
    }

    private func panel(_ room: Double) -> some View {
        ZStack(alignment: atRight ? .trailing : .leading) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture { reader.margin.show(false) }.accessibilityHidden(true)
            MarginPane(book: book, reader: reader, atRight: atRight, isPanel: true, takePen: takePen)
                .environment(\.layoutDirection, direction)
                .frame(width: min(room - (size == .wide ? 44 : 24), 640))
                .shadow(color: .black.opacity(0.25), radius: 16)
        }
    }
}

struct MarginButton: View {
    let reader: PdfReader

    var body: some View {
        let on = reader.margin.isOpen
        Button { reader.margin.show(!on) } label: {
            Image(systemName: reader.isRTL == Preferences.shared.marginFlipped ? "sidebar.right" : "sidebar.left").font(.system(size: 18)).frame(width: 44, height: 44)
                .foregroundStyle(on ? Palette.onButton : Palette.ink)
                .background(on ? Palette.button : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        // The picture shows a real side of the screen, so it is not mirrored in Persian.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("Margin").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Asks which of two open pages gets the sheet. One page needs no question.
struct InsertSheetButton<Label: View>: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: PdfReader
    @ViewBuilder let label: Label

    var body: some View {
        if reader.open.count > 1 {
            Menu {
                ForEach(Array(reader.open), id: \.self) { page in Button("Sheet at page \(page + 1)") { app.insert(at: page, of: book, reader: reader) } }
            } label: { label }
        } else {
            Button { app.insert(at: reader.page, of: book, reader: reader) } label: { label }
        }
    }
}

// MARK: The pane

/// The margin of the open pages, or a sheet that lies over it.
struct MarginPane: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: PdfReader
    let atRight: Bool
    var isPanel = false
    var takePen: () -> Void = {}
    @State private var isRemoving = false
    private var prefs: Preferences { .shared }

    var body: some View {
        let mine = app.sheets(of: book), home = Margin.page(of: reader.page)
        let here = mine.filter { $0.kind == .sheet && reader.open.contains($0.page) }
        let marginId = Margin.id(editionId: book.edition.id, page: home)
        let margin = mine.first { $0.id == marginId }
        let sheet = here.first { !$0.folded }
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if let sheet { sheetHead(sheet, among: here.filter { $0.page == sheet.page }) } else { marginHead(margin, id: marginId, home) }
                // Above the paper, where the keyboard does not cover them.
                if prefs.advancedWriting { WritingTools(book: book, ink: reader.ink, sheetId: sheet?.id ?? marginId) }
                WritingPaper(
                    ink: reader.ink, id: sheet?.id ?? marginId, text: (sheet ?? margin)?.text ?? "",
                    hint: String(localized: sheet == nil ? "Write a reflection with the Pencil, or tap to type…" : "Continue writing on this sheet…"),
                    look: look(sheet?.paper ?? margin?.paper ?? .plain), fingerDraws: prefs.fingerDraws && !reader.ink.isPencilOnly, isAdvanced: prefs.advancedWriting,
                    save: { [app, book] id, text in app.change(id, of: book) { $0.text = text } }, onSign: { [reader] in reader.onSign() }
                )
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                AdvancedSwitch(ink: reader.ink)
                if let sheet { sheetFoot(sheet) } else { marginFoot(here) }
            }
            .background(sheet == nil ? Palette.ivory : Palette.sheet, in: .rect(cornerRadius: sheet == nil ? 0 : 6))
            .shadow(color: .black.opacity(sheet == nil ? 0 : 0.16), radius: sheet == nil ? 0 : 10, y: 3)
            .padding(sheet == nil ? 0 : 14)
            if isPanel, reader.ink.tool != nil { InkBar(book: book, reader: reader).padding(.horizontal, 8).padding(.vertical, 10) }
        }
        .background((sheet == nil ? Palette.ivory : Palette.desk).ignoresSafeArea())
        .overlay(alignment: atRight == (direction == .leftToRight) ? .leading : .trailing) { Rectangle().fill(Palette.line).frame(width: 1).ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("margin")
    }

    @Environment(\.layoutDirection) private var direction

    private func look(_ style: PaperStyle) -> WritingPaper.Look {
        let night = prefs.theme == .dark
        return WritingPaper.Look(
            style: style, night: night, rule: UIColor(night ? Palette.line : Color(hex: 0xD9D2C3)), text: UIColor(Color(hex: night ? 0xA9C4EE : 0x254778)),
            hint: UIColor(Palette.muted).withAlphaComponent(0.8), byHand: Hand.isOn
        )
    }

    // MARK: Margin

    private func marginHead(_ margin: MarginSheet?, id: String, _ home: Int) -> some View {
        HStack(alignment: .top, spacing: 4) {
            title("Margin notes", pagesLabel(Spread.pages(at: home, count: reader.count, twoUp: true)), written: id, date: margin?.updatedAt)
            if isPanel {
                pen
                small("Close the margin", "xmark") { reader.margin.show(false) }
            } else {
                small(atRight ? "Move to the left side" : "Move to the right side", "arrow.left.arrow.right") { prefs.marginFlipped.toggle() }
                small("Close the margin", atRight ? "chevron.right" : "chevron.left") { reader.margin.show(false) }
            }
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 10)
    }

    @ViewBuilder private func marginFoot(_ here: [MarginSheet]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !here.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(here) { sheet in
                            Button { app.unfold(sheet.id, of: book) } label: {
                                Label { Text(verbatim: place(sheet)) } icon: { Image(systemName: "doc.text") }
                                    .font(.folio(13, .medium)).padding(.horizontal, 10).frame(minHeight: 44)
                                    .background(Palette.sheet, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.brass))
                            }
                            .accessibilityIdentifier("folded-sheet")
                        }
                    }
                }
            }
            InsertSheetButton(book: book, reader: reader) {
                Label("Insert blank sheet", systemImage: "doc.badge.plus").font(.folio(15, .medium)).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Palette.sheet, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line)).contentShape(.rect)
            }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    // MARK: Sheet

    private func place(_ sheet: MarginSheet) -> String {
        let all = app.sheets(of: book, at: sheet.page), n = (all.firstIndex { $0.id == sheet.id } ?? 0) + 1
        return "\(pagesLabel(sheet.page ... sheet.page)) · \(String(localized: "\(n) of \(all.count)"))"
    }

    private func sheetHead(_ sheet: MarginSheet, among all: [MarginSheet]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                title("Inserted sheet", place(sheet), written: sheet.id, date: sheet.createdAt)
                if all.count > 1, let i = all.firstIndex(where: { $0.id == sheet.id }) {
                    small("Previous sheet", "chevron.backward") { app.unfold(all[i - 1].id, of: book) }.disabled(i == 0)
                    small("Next sheet", "chevron.forward") { app.unfold(all[i + 1].id, of: book) }.disabled(i == all.count - 1)
                }
                if isPanel {
                    pen
                    small("Close the margin", "xmark") { reader.margin.show(false) }
                }
            }
            Picker("Paper of the sheet", selection: Binding { sheet.paper } set: { style in
                prefs.paperStyle = style
                app.change(sheet.id, of: book) { $0.paper = style }
            }) {
                Text("Ruled").tag(PaperStyle.ruled)
                Text("Dotted").tag(PaperStyle.dotted)
                Text("Blank").tag(PaperStyle.plain)
            }
            .pickerStyle(.segmented).padding(.trailing, 8)
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 10)
    }

    private func sheetFoot(_ sheet: MarginSheet) -> some View {
        HStack(spacing: 4) {
            InsertSheetButton(book: book, reader: reader) { foot("Insert sheet", "doc.badge.plus") }
            Spacer(minLength: 0)
            Button { app.change(sheet.id, of: book) { $0.folded = true } } label: { foot("Fold sheet", "arrow.down.right.and.arrow.up.left") }
            Button { isRemoving = true } label: { foot("Remove", "trash").foregroundStyle(Palette.danger) }
                .confirmationDialog("Remove this sheet?", isPresented: $isRemoving, titleVisibility: .visible) {
                    Button("Remove the sheet", role: .destructive) {
                        reader.ink.forget(.sheet(sheet.id))
                        app.delete(sheet)
                    }
                } message: { Text("Everything written on it goes too. This cannot be undone.") }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func foot(_ label: LocalizedStringKey, _ symbol: String) -> some View {
        Label(label, systemImage: symbol).font(.folio(13, .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 6).frame(minHeight: 44).contentShape(.rect)
    }

    // MARK: Pieces

    /// The panel lies over the pen of the bars. A Pencil needs no button here, a finger does.
    @ViewBuilder private var pen: some View {
        if reader.ink.tool == nil { small("Pen", "pencil.tip", action: takePen) }
    }

    private func title(_ name: LocalizedStringKey, _ place: String, written id: String, date: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.folio(16, .semibold)).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("margin-title")
                .accessibilityValue("Handwriting: \(reader.ink.lines(on: .sheet(id)).count) strokes")
            Text(verbatim: [place, date.flatMap(Self.day)].compactMap { $0 }.joined(separator: " · ")).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(2)
                .accessibilityIdentifier("margin-place")
        }
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func day(_ stamp: String) -> String? {
        (try? Date(stamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))?.formatted(.dateTime.day().month(.wide).year())
    }

    private func small(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 34, height: 34)
                .background(Palette.sheet, in: .circle).overlay(Circle().strokeBorder(Palette.line)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink).accessibilityLabel(label)
    }
}
