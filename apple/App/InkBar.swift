import FolioCore
import SwiftUI

/// The Pencil's tools. The same bar serves the pages, the margin and the sheets.
struct InkBar: View {
    let ink: InkBook
    /// Only beside a book can a sheet be put in.
    private var insert: (book: Book, reader: PdfReader)?

    init(book: Book, reader: PdfReader) {
        ink = reader.ink
        insert = (book, reader)
    }
    init(ink: InkBook) { self.ink = ink }

    var body: some View {
        VStack(spacing: 8) {
            if let tool = ink.tool {
                if tool == .pen || tool == .marker { line(tool) }
                if tool == .lasso { selection }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 2) {
                    history
                    divider
                    tools
                    divider
                    colors
                    divider
                    finish
                }
                .barFrame()
                VStack(spacing: 0) {
                    HStack(spacing: 2) { tools }
                    HStack(spacing: 2) {
                        history
                        colors
                        finish
                    }
                }
                .barFrame()
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ink-bar")
    }

    @ViewBuilder private var history: some View {
        Button { ink.undo() } label: { icon("arrow.uturn.backward") }.disabled(!ink.canUndo).opacity(ink.canUndo ? 1 : 0.35).accessibilityLabel("Undo").keyboardShortcut("z")
        Button { ink.redo() } label: { icon("arrow.uturn.forward") }.disabled(!ink.canRedo).opacity(ink.canRedo ? 1 : 0.35).accessibilityLabel("Redo")
            .keyboardShortcut("z", modifiers: [.command, .shift])
    }
    @ViewBuilder private var tools: some View {
        tool(.pen, "Pen", "pencil.tip")
        tool(.marker, "Marker", "highlighter")
        tool(.eraser, "Eraser", "eraser")
        tool(.lasso, "Select strokes", "lasso")
        if let insert { InsertSheetButton(book: insert.book, reader: insert.reader) { icon("doc.badge.plus") }.accessibilityLabel("Insert sheet") }
    }
    private var colors: some View {
        ForEach(InkBook.colors, id: \.hex) { c in
            Button { ink.color = c.hex } label: { Dot(color: Color(hex: UInt32(c.hex.dropFirst(), radix: 16)!), selected: ink.color == c.hex) }
                .accessibilityLabel(c.name).accessibilityAddTraits(ink.color == c.hex ? .isSelected : [])
        }
    }
    private var finish: some View {
        Button { ink.tool = nil } label: { Text("Done").font(.folio(15, .semibold)).padding(.horizontal, 10).frame(minHeight: 44).contentShape(.rect) }
    }

    /// Width and strength of the pen or the marker.
    private func line(_ tool: InkBook.Tool) -> some View {
        let widths = InkBook.widths[tool]!, step = ink.step[tool] ?? 1, strength = ink.opacity[tool] ?? 1
        return HStack(spacing: 2) {
            Text("Line width").font(.folio(12)).foregroundStyle(Palette.muted).padding(.horizontal, 6)
            ForEach(widths.indices, id: \.self) { i in
                Button { ink.step[tool] = i } label: {
                    Circle().fill(Palette.ink).frame(width: 5 + CGFloat(i) * 4, height: 5 + CGFloat(i) * 4).frame(width: 30, height: 30)
                        .overlay { if i == step { Circle().strokeBorder(Palette.brass, lineWidth: 2) } }
                        .frame(width: 36, height: 44).contentShape(.rect)
                }
                .accessibilityLabel(Text("\(widths[i], format: .number) mm")).accessibilityAddTraits(i == step ? .isSelected : [])
            }
            Text("\(widths[step], format: .number) mm").font(.folio(12, .medium)).monospacedDigit().fixedSize().frame(minWidth: 54).accessibilityHidden(true)
            divider
            Text("Opacity").font(.folio(12)).foregroundStyle(Palette.muted).padding(.horizontal, 6)
            Slider(value: Binding { strength } set: { ink.opacity[tool] = $0 }, in: 0.1 ... 1, step: 0.05) { Text("Opacity") }.tint(Palette.brass).frame(width: 100)
            Text(strength, format: .percent.precision(.fractionLength(0))).font(.folio(12, .medium)).monospacedDigit().frame(width: 46).accessibilityHidden(true)
        }
        .lineLimit(1).fixedSize()
        .barFrame()
    }

    @ViewBuilder private var selection: some View {
        HStack(spacing: 4) {
            if ink.picked == nil {
                Text("Draw a loop around strokes to select them.").font(.folio(13)).foregroundStyle(Palette.muted).padding(.horizontal, 10).frame(minHeight: 44)
            } else {
                Text("Drag the selection to move it.").font(.folio(13)).foregroundStyle(Palette.muted).padding(.horizontal, 10)
                Button { ink.deletePicked() } label: { Label("Delete strokes", systemImage: "trash").font(.folio(14, .medium)).foregroundStyle(Palette.danger).padding(.horizontal, 10).frame(minHeight: 44) }
            }
        }
        .barFrame()
    }

    private var divider: some View { Rectangle().fill(Palette.line).frame(width: 1, height: 26).padding(.horizontal, 4) }
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 18)).frame(width: 44, height: 44).contentShape(.rect) }
    private func tool(_ which: InkBook.Tool, _ label: LocalizedStringKey, _ symbol: String) -> some View {
        Button { ink.tool = which } label: {
            icon(symbol).foregroundStyle(ink.tool == which ? Palette.onButton : Palette.ink).background(ink.tool == which ? Palette.button : .clear, in: .rect(cornerRadius: 8))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(ink.tool == which ? .isSelected : [])
    }
}

private extension View {
    func barFrame() -> some View {
        padding(.horizontal, 8)
            .background(Palette.sheet, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }
}
