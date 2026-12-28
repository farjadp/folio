import FolioCore
import FolioLibrary
import PDFKit
import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    let book: Book
    @State private var reader: PdfReader?
    @State private var panel: Panel?
    let file: URL?
    let start: ReadingPosition?

    enum Panel { case contents, search }

    var body: some View {
        Group {
            if let reader {
                VStack(spacing: 0) {
                    bar(reader)
                    ZStack {
                        PdfPages(reader: reader).ignoresSafeArea(edges: .bottom)
                        turnButtons(reader)
                    }
                    if reader.count > 1 { slider(reader) }
                }
                .inspector(isPresented: Binding { panel != nil } set: { if !$0 { panel = nil } }) {
                    Group {
                        if panel == .contents { ContentsPanel(reader: reader) } else { SearchPanel(reader: reader, file: file) }
                    }
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 420)
                    .presentationBackground(Palette.ivory)
                }
                .alert("Open this link?", isPresented: Binding { reader.link != nil } set: { if !$0 { reader.link = nil } }, presenting: reader.link) { url in
                    Button("Open in browser") { UIApplication.shared.open(url) }
                    Button("Stay in the book", role: .cancel) {}
                } message: { Text(verbatim: $0.absoluteString) }
            } else {
                ContentUnavailableView("This book could not be opened", systemImage: "book.closed", description: Text("Its file is missing or damaged. Your other books are safe."))
            }
        }
        .background(Palette.desk.ignoresSafeArea())
        .onAppear {
            guard reader == nil, let file, let document = PDFDocument(url: file), document.pageCount > 0 else { return }
            var page = 0
            if case .pdf(let locator) = start?.locator { page = min(max(locator.pageIndex, 0), document.pageCount - 1) }
            let reader = PdfReader(document: document, isRTL: book.direction == .rtl, page: page)
            reader.onMove = { [app, book] page, count in
                app.savePosition(ReadingPosition(
                    editionId: book.edition.id, locator: .pdf(PdfLocator(editionId: book.edition.id, pageIndex: page)),
                    progress: count > 1 ? Double(page) / Double(count - 1) : 1,
                    label: String(localized: "Page \(page + 1) of \(count)"), updatedAt: isoStamp(.now)
                ))
            }
            self.reader = reader
        }
    }

    private func bar(_ reader: PdfReader) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(1)
            Spacer()
            Text(reader.pageLabel).font(.folio(14)).foregroundStyle(Palette.muted).monospacedDigit().accessibilityIdentifier("page")
            if !reader.contents.isEmpty { tool("Contents", "list.bullet", .contents) }
            tool("Search in the book", "magnifyingglass", .search)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 56)
        .background(Palette.ivory)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func tool(_ label: LocalizedStringKey, _ symbol: String, _ which: Panel) -> some View {
        Button { panel = panel == which ? nil : which } label: {
            Image(systemName: symbol).font(.system(size: 18)).frame(width: 44, height: 44)
                .foregroundStyle(panel == which ? Palette.ivory : Palette.navy)
                .background(panel == which ? Palette.navy : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(panel == which ? .isSelected : [])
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
    }

    private func turn(_ symbol: String, _ reader: PdfReader, forward: Bool) -> some View {
        Button { reader.turn(forward: forward) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                .foregroundStyle(Palette.navy)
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
            .background(Palette.ivory)
    }
}

private struct ContentsPanel: View {
    let reader: PdfReader

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Contents").font(.folio(20, .semibold)).foregroundStyle(Palette.navy).padding(.bottom, 12)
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
            Text("Search in the book").font(.folio(20, .semibold)).foregroundStyle(Palette.navy)
            TextField("Word or phrase", text: $query)
                .font(.folio(16)).focused($focused).autocorrectionDisabled()
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Palette.sheet, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
                .accessibilityIdentifier("query")
            if let hits {
                Text(hits.isEmpty ? "Nothing found. A scanned book has no text to search." : "\(hits.count) results").font(.folio(13)).foregroundStyle(Palette.muted)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(hits) { result in
                            Button { reader.show(result) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Page \(result.pageIndex + 1)").font(.folio(12, .semibold)).foregroundStyle(Palette.kicker)
                                    Text("\(clean(result.hit.before))\(Text(verbatim: clean(result.hit.match)).foregroundStyle(Palette.navy).bold())\(clean(result.hit.after))")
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

    private func clean(_ s: String) -> String { s.replacing("\n", with: " ") }
}
