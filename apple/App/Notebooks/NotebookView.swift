import FolioCore
import SwiftUI

/// An open notebook.
struct NotebookView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    let open: OpenNotebook
    @State private var showsPages = false
    @State private var isChanging = false
    @State private var isMaking = false
    @State private var shared: SharedFile?
    @State private var failed = false
    @State private var offersFinger = false
    private var shelf: NotebookShelf { app.shelf }
    private var prefs: Preferences { .shared }
    private var ink: InkBook { open.ink }

    var body: some View {
        if let notebook = shelf.notebook(open.id), let page = shelf.page(open.pageId) {
            VStack(spacing: 0) {
                bar(notebook, page)
                // Above the paper, where the keyboard does not cover them.
                if prefs.advancedWriting { WritingTools(owner: notebook.id, ink: ink, sheetId: page.id, scale: WritingPaper.Look.notebookScale) }
                name(page, notebook)
                desk(notebook, page)
                AdvancedSwitch(ink: ink).background(Palette.ivory)
            }
            .background(Palette.ivory)
            // The keyboard lies over the page. The page must not change its size because someone types.
            .ignoresSafeArea(.keyboard)
            .sheet(isPresented: $showsPages) { NotebookPagesView(open: open, notebook: notebook).modifier(LargeSheet()) }
            .sheet(isPresented: $isChanging) { NotebookForm(notebook: notebook) }
            .sheet(item: $shared) { ShareSheet(url: $0.url) }
            .alert("The PDF was not made", isPresented: $failed) { Button("OK", role: .cancel) {} } message: { Text("The device may be out of space. Nothing in the notebook has changed.") }
            .alert("Draw with your finger?", isPresented: $offersFinger) {
                Button("Draw with a finger") {
                    prefs.fingerDraws = true
                    ink.tool = .pen
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("While the pen is out, one finger draws on the sheet and two fingers move it. Tap Done to type again.") }
        }
    }

    /// As in a book: a phone has no Pencil, so the pen asks once before a finger may draw.
    private func takePen() {
        if ink.tool != nil { ink.tool = nil } else if !Preferences.hasPencil, !prefs.fingerDraws { offersFinger = true } else { ink.tool = .pen }
    }

    // MARK: Head

    private var pageLabel: String { String(localized: "Page \(open.index + 1) of \(open.pages.count)") }

    private func bar(_ notebook: Notebook, _ page: NotebookPage) -> some View {
        HStack(spacing: 2) {
            icon("Back to the notebooks", "chevron.backward") { shelf.close() }.accessibilityIdentifier("close-notebook")
            Text(verbatim: notebook.title).font(.title(18, for: notebook.title)).foregroundStyle(Palette.text).lineLimit(1).accessibilityIdentifier("notebook-title")
            Spacer(minLength: 4)
            if width != .compact { number.padding(.trailing, 8) }
            icon("All pages", "square.grid.2x2") {
                for paper in ink.papers.allObjects { paper.close() }
                showsPages = true
            }
            Menu {
                let i = open.index
                Button("After this page", systemImage: "arrow.forward.to.line") { open.add(at: i + 1) }
                Button("Before this page", systemImage: "arrow.backward.to.line") { open.add(at: i) }
                Button("At the end", systemImage: "text.append") { open.add(at: open.pages.count) }
            } label: { symbol("doc.badge.plus") }.accessibilityLabel("Add a page").accessibilityIdentifier("add-page")
            icon("Pen", "pencil.tip.crop.circle", on: ink.tool != nil) { takePen() }
            Menu {
                @Bindable var prefs = Preferences.shared
                PaperChoice(name: "Paper of this page", paper: Binding { page.paper } set: { style in shelf.change(page: page.id) { $0.paper = style } })
                Picker("Theme", selection: $prefs.theme) { ForEach(Theme.allCases) { Text($0.name).tag($0) } }
                if Hand.isHere { Toggle("My words in handwriting", isOn: $prefs.handwriting).toggleStyle(.automatic) }
            } label: { symbol("textformat.size") }.accessibilityLabel("Appearance")
            Menu {
                Button("Send as PDF", systemImage: "square.and.arrow.up") { export(notebook) }.disabled(isMaking || !ink.isLoaded)
                Button("Name and cover", systemImage: "paintpalette") { isChanging = true }
                Divider()
                Button("Put this page away", systemImage: "tray.and.arrow.down") {
                    for paper in ink.papers.allObjects { paper.close() }
                    shelf.putAway(page)
                }
                .disabled(open.pages.count < 2)
            } label: { if isMaking { ProgressView().frame(width: 44, height: 44) } else { symbol("ellipsis.circle") } }
                .accessibilityLabel("More").accessibilityIdentifier("notebook-more")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, width == .compact ? 4 : 14)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var number: some View {
        Text(verbatim: pageLabel).font(.folio(14)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1).fixedSize().accessibilityIdentifier("notebook-page")
            .accessibilityValue("Handwriting: \(ink.lines(on: .sheet(open.pageId)).count) strokes")
    }

    private func name(_ page: NotebookPage, _ notebook: Notebook) -> some View {
        let words = page.title ?? "", rtl = words.contains(where: \.isLetter) ? guessDirection(words) == .rtl : notebook.direction == .rtl
        return TextField("Title of the page", text: Binding { page.title ?? "" } set: { new in shelf.change(page: page.id) { $0.title = new.isEmpty ? nil : new } })
            .font(.title(20, for: words)).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .frame(maxWidth: 800, minHeight: 46).padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("page-title")
            .id(page.id)
    }

    // MARK: Desk

    private func desk(_ notebook: Notebook, _ page: NotebookPage) -> some View {
        NotebookDesk(open: open, shelf: shelf, state: .init(
            page: page, direction: notebook.direction, look: .notebook(page.paper, night: prefs.theme == .dark), hint: String(localized: "Write with the Pencil, or tap to type…"),
            paper: UIColor(Palette.sheet), desk: UIColor(Palette.desk), line: UIColor(Palette.line),
            fingerDraws: prefs.fingerDraws && !ink.isPencilOnly && ink.tool != nil, movesItems: prefs.advancedWriting && ink.tool == nil
        ))
        .overlay(alignment: width == .compact ? .bottom : .center) { if width != .compact { turnButtons(notebook) } }
        .overlay(alignment: .bottom) { if ink.tool != nil { InkBar(ink: ink).padding(12) } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if width == .compact {
                ZStack {
                    number
                    turnButtons(notebook)
                }
                .frame(height: 56).background(Palette.ivory)
            }
        }
    }

    /// The left button goes where the left edge of the notebook leads: back in English, forward in Persian.
    private func turnButtons(_ notebook: Notebook) -> some View {
        HStack {
            turn("chevron.left", forward: notebook.direction == .rtl)
            Spacer()
            turn("chevron.right", forward: notebook.direction != .rtl)
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 8)
    }

    /// After the last page the button puts in a new one.
    @ViewBuilder private func turn(_ picture: String, forward: Bool) -> some View {
        let adds = forward && open.neighbour(forward: true) == nil
        if adds || open.neighbour(forward: forward) != nil {
            Button { if adds { open.add(at: open.pages.count) } else { open.turn(forward: forward) } } label: {
                Image(systemName: adds ? "plus" : picture).font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                    .foregroundStyle(Palette.ink).background(Palette.sheet.opacity(0.92), in: .circle)
                    .overlay(Circle().strokeBorder(Palette.line))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(forward ? "]" : "[", modifiers: .command)
            .accessibilityLabel(adds ? "New page at the end" : forward ? "Next page" : "Previous page")
        }
    }

    private func symbol(_ name: String, on: Bool = false) -> some View {
        Image(systemName: name).font(.system(size: 18)).frame(width: 44, height: 44)
            .foregroundStyle(on ? Palette.onButton : Palette.ink).background(on ? Palette.button : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
    }
    private func icon(_ label: LocalizedStringKey, _ name: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(name, on: on) }.accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: PDF

    private func export(_ notebook: Notebook) {
        for paper in ink.papers.allObjects { paper.close() }
        isMaking = true
        Task {
            defer { isMaking = false }
            do { shared = SharedFile(url: try await NotebookPdf.make(notebook, pages: open.pages.map(open.content), papers: open.pages.map(\.paper), picture: ink.picture)) } catch { failed = true }
        }
    }
}

private struct LargeSheet: ViewModifier {
    func body(content: Content) -> some View { if #available(iOS 18, *) { content.presentationSizing(.page) } else { content } }
}

private struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system's own sheet: only here does a notebook leave Folio, and only where the reader sends it.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context _: Context) -> UIActivityViewController {
        let view = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Only after the other app has its copy.
        view.completionWithItemsHandler = { [url] _, _, _, _ in try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return view
    }
    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

enum NotebookPdf {
    /// Width of A4 in points. A page is as high as A4, or higher when more is on it.
    static let width = 595.0, height = 842.0

    /// Every page that is not put away, on white paper whatever the theme is. Typed words stay text.
    @MainActor
    static func make(_ notebook: Notebook, pages: [PageContent], papers: [PaperStyle], picture: (SheetAsset) -> URL?) async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "notebook-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = notebook.title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters)).joined(separator: "-").prefix(60)
        let url = folder.appending(path: "\(name.isEmpty ? "Folio" : String(name)).pdf")
        guard let context = CGContext(url as CFURL, mediaBox: nil, [kCGPDFContextTitle: notebook.title, kCGPDFContextCreator: "Folio"] as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        for (page, paper) in zip(pages, papers) {
            // One page at a time, so many pictures never lie in memory together.
            let painter = PagePainter(look: .notebook(paper, night: false), isRTL: notebook.direction == .rtl, pictures: await PagePainter.pictures(of: page.items, from: picture))
            let title = page.title.flatMap { $0.isEmpty ? nil : heading($0, isRTL: notebook.direction == .rtl) }
            let band = title.map { $0.size.height + 34 } ?? 0, long = painter.length(page) * width
            var box = CGRect(x: 0, y: 0, width: width, height: max(height, long + band))
            context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: 1, y: -1)
            if let title {
                UIGraphicsPushContext(context)
                title.text.draw(with: CGRect(x: width * WritingPaper.Look.inset, y: 24, width: title.size.width, height: title.size.height), options: .usesLineFragmentOrigin, context: nil)
                UIGraphicsPopContext()
                context.translateBy(x: 0, y: band)
            }
            painter.paint(page, width: width, height: box.height - band, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 > 0 else { throw CocoaError(.fileWriteOutOfSpace) }
        return url
    }

    @MainActor
    private static func heading(_ title: String, isRTL: Bool) -> (text: NSAttributedString, size: CGSize) {
        let face = Face.named("book", 20), room = width * (1 - 2 * WritingPaper.Look.inset)
        let text = NSAttributedString(string: title, attributes: face.attributes(title, color: UIColor(Color(hex: 0x192D42)), line: 30, rtlHint: isRTL))
        return (text, CGSize(width: room, height: text.boundingRect(with: CGSize(width: room, height: 400), options: .usesLineFragmentOrigin, context: nil).height.rounded(.up)))
    }
}
