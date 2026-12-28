import FolioLibrary
import SwiftUI

@main
struct FolioApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Palette.navy)
                // Dark and sepia paper belong to card F08. Until then every screen is drawn for ivory.
                .preferredColorScheme(.light)
                .task { await model.start() }
                .onOpenURL { model.importFile($0) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Rail()
            Group {
                if let book = model.openBook {
                    ReaderView(book: book, file: model.file(of: book), start: model.positions[book.edition.id])
                        .id(book.id)
                } else {
                    LibraryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.ivory.ignoresSafeArea())
        .alert(model.notice?.title ?? "", isPresented: $model.showsNotice, presenting: model.notice) { notice in
            if let book = notice.book { Button("Read it") { model.open(book) } }
            Button(notice.book == nil ? "OK" : "Close", role: .cancel) {}
        } message: { Text($0.text) }
    }
}

private struct Rail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image("Mark").resizable().scaledToFit().frame(width: 44).accessibilityHidden(true)
            Text(verbatim: "FOLIO").font(.folio(11, .semibold)).kerning(1.2)
            Spacer()
            item("Library", "books.vertical", active: model.openBook == nil) { model.closeBook() }
            if let book = model.lastBook {
                item("Reading", "book", active: model.openBook != nil) { model.open(book) }
            }
            Spacer()
        }
        .foregroundStyle(Palette.ivory)
        .padding(.vertical, 18)
        .frame(width: 80)
        .frame(maxHeight: .infinity)
        // The clock and the battery sit half over the rail and half over the page, in one dark color. So navy stays below them.
        .background(Palette.navy.ignoresSafeArea(edges: [.horizontal, .bottom]))
    }

    private func item(_ label: LocalizedStringKey, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(label).font(.folio(12, .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: 64, height: 56)
            .foregroundStyle(active ? Palette.navy : Palette.ivory)
            .background(active ? Palette.brass : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
