import FolioCore
import SwiftUI

/// A margin or an inserted sheet in the notebook: its place, the typed words, and the handwriting as it was drawn.
struct SheetNote: View {
    let sheet: MarginSheet
    /// All sheets of the book, to say which one of how many this is.
    let all: [MarginSheet]
    let lines: [Line]
    let items: [SheetItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: sheet.kind == .margin ? "rectangle.righthalf.inset.filled" : "doc.text").font(.system(size: 13)).foregroundStyle(Palette.brass)
                Text(verbatim: Self.name(sheet, among: all)).font(.folio(13, .medium)).foregroundStyle(Palette.muted)
            }
            if !sheet.text.isEmpty {
                OwnText(text: sheet.text).foregroundStyle(Palette.text).lineLimit(8)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, guessDirection(sheet.text) == .rtl ? .rightToLeft : .leftToRight)
            }
            ForEach(items.filter { $0.kind == SheetItem.Kind.text.rawValue }) { item in
                OwnText(text: item.text ?? "").foregroundStyle(Palette.text).lineLimit(6)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, guessDirection(item.text ?? "") == .rtl ? .rightToLeft : .leftToRight)
            }
            if !lines.isEmpty { handwriting }
            if items.contains(where: { $0.kind != SheetItem.Kind.text.rawValue }) { PlacedPictures(items: items) }
            if sheet.text.isEmpty, lines.isEmpty, items.isEmpty { Text("Nothing is written on it yet.").font(.folio(14)).foregroundStyle(Palette.muted) }
        }
        .contentShape(.rect)
    }

    private var handwriting: some View {
        let width = 300.0, night = Preferences.shared.theme == .dark
        let box = lines.dropFirst().reduce(lines[0].box) { $0.union($1.box) }
        return Canvas { context, _ in
            context.withCGContext { cg in
                InkPainter.paint(lines, across: width, onNight: night, in: cg) { CGPoint(x: $0 * width, y: ($1 - box.minY) * width + 8) }
            }
        }
        .frame(width: width, height: min(box.height * width + 16, 180))
        .background(Palette.sheet, in: .rect(cornerRadius: 6))
        .clipShape(.rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement()
        .accessibilityLabel("Handwriting: \(lines.count) strokes")
    }

    static func name(_ sheet: MarginSheet, among all: [MarginSheet]) -> String {
        guard sheet.kind == .sheet else {
            // The first page of a book is a cover and has a margin of its own.
            return "\(String(localized: "Margin")) · \(pagesLabel(sheet.page ... (sheet.page == 0 ? 0 : sheet.page + 1)))"
        }
        let mates = all.filter { $0.kind == .sheet && $0.isBeside(sheet) }, n = (mates.firstIndex { $0.id == sheet.id } ?? 0) + 1
        if let at = sheet.anchor.passage {
            // An EPUB has no page numbers. Its own words say where the sheet lies.
            return [String(localized: "Inserted sheet"), at.shortQuote, mates.count > 1 ? String(localized: "\(n) of \(mates.count)") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return "\(String(localized: "Inserted sheet")) · \(pagesLabel(sheet.page ... sheet.page)) · \(String(localized: "\(n) of \(mates.count)"))"
    }
}

/// The margins and sheets of one book in the notebook. Tapping one opens the book there.
struct SheetNotes: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let sheets: [MarginSheet]

    var body: some View {
        let all = app.sheets(of: book)
        ForEach(sheets) { sheet in
            Divider().overlay(Palette.line)
            HStack(alignment: .top, spacing: 12) {
                Button { open(sheet) } label: { Stored(sheet: sheet, all: all) }.buttonStyle(.plain).accessibilityIdentifier("sheet-note")
                Button("Go to page", systemImage: "arrow.up.forward") { open(sheet) }
                    .labelStyle(.iconOnly).font(.system(size: 17)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .padding(.vertical, 14)
        }
    }

    private func open(_ sheet: MarginSheet) {
        if let at = sheet.anchor.passage {
            app.wantsSheet = sheet.id
            app.open(book, passage: at)
            return
        }
        if sheet.kind == .sheet { app.unfold(sheet.id, of: book) } else {
            // A sheet that lies over the margin would hide it.
            for other in app.sheets(of: book) where other.kind == .sheet && !other.folded && Margin.page(of: other.page) == sheet.page { app.change(other.id, of: book) { $0.folded = true } }
        }
        app.wantsMargin = true
        app.open(book, at: sheet.page)
    }

    private struct Stored: View {
        @Environment(AppModel.self) private var app
        let sheet: MarginSheet
        let all: [MarginSheet]
        @State private var lines: [Line] = []
        var body: some View { SheetNote(sheet: sheet, all: all, lines: lines, items: app.items(on: sheet)).task { lines = await app.ink(on: sheet) } }
    }
}
