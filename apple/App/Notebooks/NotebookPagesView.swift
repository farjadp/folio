import FolioCore
import SwiftUI

/// Every page as a small picture: to jump, to move, to put away and to bring back.
struct NotebookPagesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let open: OpenNotebook
    let notebook: Notebook
    @State private var erasing: NotebookPage?
    private var shelf: NotebookShelf { app.shelf }

    var body: some View {
        let row = open.pages, away = shelf.pages(of: open.id, folded: true)
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    grid {
                        ForEach(Array(row.enumerated()), id: \.element.id) { i, page in tile(page, i, row) }
                        Button {
                            dismiss()
                            open.add(at: row.count)
                        } label: {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.muted.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).aspectRatio(1 / 2.0.squareRoot(), contentMode: .fit)
                                    .overlay { Image(systemName: "plus").font(.system(size: 24)).foregroundStyle(Palette.ink) }
                                Text("New page").font(.folio(14)).foregroundStyle(Palette.text)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    if !away.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Put away").font(.folio(18, .semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                            Text("These pages are not in the notebook and not in its PDF. Nothing on them is lost.").font(.folio(14)).foregroundStyle(Palette.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 12)
                        grid { ForEach(away) { awayTile($0) } }
                    }
                }
                .onAppear { scroll.scrollTo(open.pageId, anchor: .center) }
            }
            .background(Palette.ivory)
            .navigationTitle(Text(verbatim: notebook.title)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Palette.ink)
        .confirmationDialog("Erase this page?", isPresented: Binding { erasing != nil } set: { if !$0 { erasing = nil } }, titleVisibility: .visible, presenting: erasing) { page in
            Button("Erase for good", role: .destructive) { shelf.erase(page) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Everything written on it goes too. This cannot be undone.") }
    }

    private func grid(@ViewBuilder _ content: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 180), spacing: 22, alignment: .top)], spacing: 24, content: content)
            // The pages lie in the order of the notebook, whatever the language of the interface is.
            .environment(\.layoutDirection, notebook.direction == .rtl ? .rightToLeft : .leftToRight)
            .padding(24)
    }

    private func tile(_ page: NotebookPage, _ i: Int, _ row: [NotebookPage]) -> some View {
        Button {
            dismiss()
            open.go(to: page.id)
        } label: { label(page, String(localized: "Page \(i + 1)"), isOpen: page.id == open.pageId) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine).accessibilityAddTraits(page.id == open.pageId ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("page-preview")
            .contextMenu {
                Button("Move earlier", systemImage: "arrow.backward") { move(page, to: i - 1) }.disabled(i == 0)
                Button("Move later", systemImage: "arrow.forward") { move(page, to: i + 1) }.disabled(i == row.count - 1)
                Button("Insert a page after it", systemImage: "doc.badge.plus") { withAnimation(.easeOut(duration: 0.2)) { _ = shelf.add(to: open.id, at: i + 1) } }
                Divider()
                Button("Put away", systemImage: "tray.and.arrow.down") { withAnimation(.easeOut(duration: 0.2)) { shelf.putAway(page) } }.disabled(row.count < 2)
            }
            .draggable(page.id)
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first, id != page.id, row.contains(where: { $0.id == id }), let to = row.firstIndex(where: { $0.id == page.id }) else { return false }
                withAnimation(.easeOut(duration: 0.2)) { shelf.move(page: id, to: to) }
                return true
            }
    }
    private func move(_ page: NotebookPage, to index: Int) { withAnimation(.easeOut(duration: 0.2)) { shelf.move(page: page.id, to: index) } }

    private func awayTile(_ page: NotebookPage) -> some View {
        VStack(spacing: 4) {
            label(page, nil, isOpen: false).opacity(0.7)
            Button("Bring back") { withAnimation(.easeOut(duration: 0.2)) { shelf.bringBack(page) } }.font(.folio(14, .semibold)).frame(minHeight: 44)
            Button("Erase for good") { erasing = page }.font(.folio(14)).foregroundStyle(Palette.danger).frame(minHeight: 44)
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
    }

    private func label(_ page: NotebookPage, _ number: String?, isOpen: Bool) -> some View {
        VStack(spacing: 8) {
            PagePreview(page: open.content(page), paper: page.paper, isRTL: notebook.direction == .rtl, picture: open.ink.picture)
                .overlay { if isOpen { RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.brass, lineWidth: 3).padding(-5) } }
            VStack(spacing: 2) {
                if let number { Text(verbatim: number).font(.folio(14, isOpen ? .semibold : .medium)).foregroundStyle(Palette.text).monospacedDigit() }
                if let title = page.title { Text(verbatim: title).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(1) }
            }
        }
        .contentShape(.rect)
    }
}

/// The top of a page, drawn small.
private struct PagePreview: View {
    let page: PageContent
    let paper: PaperStyle
    let isRTL: Bool
    let picture: (SheetAsset) -> URL?
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.sheet
            if let image { Image(uiImage: image).resizable() }
        }
        .aspectRatio(1 / 2.0.squareRoot(), contentMode: .fit)
        .clipShape(.rect(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .accessibilityHidden(true)
        .task {
            let painter = PagePainter(look: .notebook(paper, night: Preferences.shared.theme == .dark), isRTL: isRTL, pictures: await PagePainter.pictures(of: page.items, from: picture))
            let size = CGSize(width: 180, height: 180 * 2.0.squareRoot()), format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = false
            image = UIGraphicsImageRenderer(size: size, format: format).image { painter.paint(page, width: size.width, height: size.height, in: $0.cgContext) }
        }
    }
}
