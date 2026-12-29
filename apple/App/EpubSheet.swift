import FolioCore
import SwiftUI

/// Puts an open sheet beside the text of an EPUB, or under it where the window is high or narrow. See ADR48.
/// The text itself has no pen: its lines move when the type changes, and ink on them would not.
struct EpubSheetHost<Pages: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(\.layoutDirection) private var direction
    @Environment(\.room) private var room
    let book: Book
    let reader: EpubReader
    let takePen: () -> Void
    /// Gets whether a sheet lies under the text.
    @ViewBuilder let pages: (Bool) -> Pages
    /// Height of the keyboard over the sheet while its words are being typed.
    @State private var keyboard = 0.0

    /// The same side as the margin of a PDF: right of an English book, left of a Persian one.
    private var atRight: Bool { reader.isRTL == Preferences.shared.marginFlipped }

    var body: some View {
        GeometryReader { place in
            let size = place.size
            // A little wider than the margin of a PDF: the tools lie on the sheet, not on the book.
            let width = room == .wide ? MarginLayout.width(room: size.width, height: size.height, share: Preferences.shared.marginShare).map { max($0, 370) } : nil
            let sheet = room == .low ? nil : app.sheets.first { $0.id == reader.sheet }
            let lower = sheet != nil && width == nil ? (size.height / 2).rounded() : 0
            ZStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    if !atRight, let sheet, let width { pane(sheet).frame(width: width).zIndex(1) }
                    pages(lower > 0).environment(\.layoutDirection, direction).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if atRight, let sheet, let width { pane(sheet).frame(width: width).zIndex(1) }
                }
                .padding(.bottom, lower)
                // While words are typed it grows over the text. The text keeps its size, so its pages are not set again.
                if lower > 0, let sheet { pane(sheet, isBelow: true).frame(height: min(lower + keyboard, size.height)) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea(.keyboard)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let isTyping = reader.ink.papers.allObjects.contains { $0.isTyping }
            keyboard = isTyping ? max(0, (reader.front.view.window?.screen.bounds.maxY ?? 0) - frame.minY) : 0
        }
        .onChange(of: app.sheets, initial: true) { reader.setSheets(app.sheets(of: book)) }
        .onChange(of: reader.sheet, initial: true) { _, id in
            guard id != nil, room == .low else { return }
            Task {
                // A panel that is just closing would swallow the message.
                try? await Task.sleep(for: .milliseconds(700))
                app.say("Turn the phone upright", "The sheet needs more height. It opens there with everything you wrote.")
            }
        }
    }

    private func pane(_ sheet: MarginSheet, isBelow: Bool = false) -> some View {
        EpubSheetPane(book: book, reader: reader, sheet: sheet, isBelow: isBelow, atRight: atRight, takePen: takePen).environment(\.layoutDirection, direction)
    }
}

/// Opens the sheet of the open pages, or lays a new one there. While a sheet is open it closes it.
struct EpubSheetButton: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let reader: EpubReader

    var body: some View {
        let on = reader.sheet != nil, has = !reader.sheetsHere.isEmpty
        Button { on ? reader.closeSheet() : app.openSheet(of: book, in: reader) } label: {
            Image(systemName: on || has ? "doc.text" : "doc.badge.plus").font(.system(size: 18)).frame(width: 44, height: 44)
                .foregroundStyle(on ? Palette.onButton : Palette.ink)
                .background(on ? Palette.button : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .disabled(!on && reader.place == nil)
        .accessibilityLabel(on ? "Close the sheet" : has ? "Open the sheet" : "Write on a sheet")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("sheet-button")
    }
}

@MainActor
extension AppModel {
    /// Picked words get a sheet of their own. Without them it is the first sheet of the open pages, or a new one.
    func openSheet(of book: Book, in reader: EpubReader) {
        guard reader.picked == nil else { return addSheet(to: book, in: reader) }
        Task {
            if let id = await reader.sheetsOnPage().first { reader.openSheet(id) } else { addSheet(to: book, in: reader) }
        }
    }
    func addSheet(to book: Book, in reader: EpubReader) {
        let picked = reader.picked.map { reader.locator($0.chapter, $0.range) }
        guard let at = picked ?? reader.placeNow else { return }
        if picked != nil { reader.unselect() }
        let sheet = insertSheet(in: book, at: .epub(at), paper: Preferences.shared.paperStyle)
        reader.setSheets(sheets(of: book))
        reader.openSheet(sheet.id)
    }
}

private struct EpubSheetPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.layoutDirection) private var direction
    let book: Book
    let reader: EpubReader
    let sheet: MarginSheet
    let isBelow: Bool
    let atRight: Bool
    let takePen: () -> Void
    @State private var isRemoving = false
    private var prefs: Preferences { .shared }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                head
                if prefs.advancedWriting { WritingTools(owner: book.edition.id, ink: reader.ink, sheetId: sheet.id) }
                WritingPaper(
                    ink: reader.ink, id: sheet.id, text: sheet.text, hint: String(localized: "Write a reflection with the Pencil, or tap to type…"),
                    look: .beside(sheet.paper), fingerDraws: prefs.fingerDraws && !reader.ink.isPencilOnly, isAdvanced: prefs.advancedWriting,
                    save: { [app, book] id, text in app.change(id, of: book) { $0.text = text } }, onSign: { [reader] in reader.onSign() }
                )
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                if !isBelow {
                    AdvancedSwitch(ink: reader.ink)
                    SheetFoot(remove: remove, fold: { reader.closeSheet() }) { Button(action: insert) { SheetFootLabel("Insert sheet", "doc.badge.plus") } }
                }
            }
            .background(Palette.sheet, in: .rect(cornerRadius: 6))
            .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
            .padding(isBelow ? 8 : 14)
            if reader.ink.tool != nil {
                // The small form of the bar: this place is never as wide as the window.
                InkBar(ink: reader.ink).environment(\.horizontalSizeClass, .compact).padding(.horizontal, 8).padding(.bottom, 10)
            }
        }
        .background(Palette.desk.ignoresSafeArea())
        .overlay(alignment: isBelow ? .top : atRight == (direction == .leftToRight) ? .leading : .trailing) {
            Rectangle().fill(Palette.line).frame(width: isBelow ? nil : 1, height: isBelow ? 1 : nil).ignoresSafeArea(edges: isBelow ? .horizontal : .all)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet")
    }

    private var head: some View {
        SheetHead(book: book, sheet: sheet, ink: reader.ink, place: place, all: mates, isLow: isBelow, open: { reader.openSheet($0) }) {
            // The reader may read on while the sheet stays open.
            if reader.place != nil, !reader.sheetsHere.contains(sheet.id), let at = sheet.anchor.passage {
                PaperButton("Go to page", "arrow.up.forward") { Task { await reader.show(at) } }
            }
            if reader.ink.tool == nil { PaperButton("Pen", "pencil.tip", action: takePen) }
            if isBelow {
                Menu {
                    PaperPicker(book: book, sheet: sheet)
                    Button("Insert sheet", systemImage: "doc.badge.plus", action: insert)
                    Button("Advanced tools", systemImage: prefs.advancedWriting ? "checkmark" : "square.on.circle") { AdvancedSwitch.turn(reader.ink) }
                        .accessibilityAddTraits(prefs.advancedWriting ? .isSelected : [])
                    Button("Remove", systemImage: "trash", role: .destructive) { isRemoving = true }
                } label: { PaperButton.face("ellipsis") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink).accessibilityLabel("More about this sheet")
                    .modifier(RemovalQuestion(isAsking: $isRemoving, remove: remove))
                PaperButton("Close the sheet", "xmark") { reader.closeSheet() }
            }
        }
    }

    /// The sheets of the open pages, or those at the same words when the reader has gone on.
    private var mates: [MarginSheet] {
        let all = app.sheets(of: book).filter { $0.kind == .sheet }
        if reader.sheetsHere.contains(sheet.id) { return reader.sheetsHere.compactMap { id in all.first { $0.id == id } } }
        return all.filter { $0.isBeside(sheet) }
    }

    private var place: String {
        let mates = mates, n = (mates.firstIndex { $0.id == sheet.id } ?? 0) + 1
        return [sheet.anchor.passage.map(reader.name), mates.count > 1 ? String(localized: "\(n) of \(mates.count)") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func insert() { app.addSheet(to: book, in: reader) }
    private func remove() {
        reader.closeSheet()
        reader.ink.forget(.sheet(sheet.id))
        app.delete(sheet)
    }
}
