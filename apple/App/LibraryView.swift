import FolioCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var dropping = false
    @State private var query = ""

    private var shown: [Book] {
        let words = NormalizedText(query).units
        guard !words.isEmpty else { return model.books }
        return model.books.filter { !searchText("\($0.title) \($0.author)", query, limit: 1).isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if let done = model.importProgress { ImportBar(done: done) }
                if model.books.isEmpty {
                    empty
                } else if shown.isEmpty {
                    Text("No book has this title or author.").font(.folio(16)).foregroundStyle(Palette.muted)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 36, alignment: .top)], spacing: 36) {
                        ForEach(shown) { BookTile(book: $0, position: model.positions[$0.edition.id]) }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.brass, lineWidth: 3).padding(12).allowsHitTesting(false) }
        }
        .onDrop(of: [.pdf], isTargeted: $dropping, perform: drop)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls) }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Text("Your library").font(.folio(28, .semibold)).foregroundStyle(Palette.navy).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            if !model.books.isEmpty {
                TextField("Search title or author", text: $query)
                    .font(.folio(15))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: 280, minHeight: 44)
                    .background(Palette.sheet, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
                addButton
            }
        }
    }

    private var addButton: some View {
        Button { picking = true } label: {
            Label("Add PDF", systemImage: "plus")
                .font(.folio(15, .semibold))
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .foregroundStyle(Palette.ivory)
                .background(Palette.navy, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!model.isReady)
        .accessibilityIdentifier("add")
    }

    private var empty: some View {
        VStack(spacing: 16) {
            Text("Bring your first book").font(.folio(24, .semibold)).foregroundStyle(Palette.navy)
            Text("Choose a PDF from Files, or drag it here. Folio keeps its own copy on this iPad and never changes your file.")
                .font(.folio(16)).foregroundStyle(Palette.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
            addButton
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 110)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadFileRepresentation(for: .pdf) { url, _, _ in
                // The system deletes its file when this block ends, so take a copy now.
                guard let url else { return }
                let folder = URL.temporaryDirectory.appending(path: "dropped/\(UUID().uuidString)", directoryHint: .isDirectory)
                let copy = folder.appending(path: url.lastPathComponent)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                Task { @MainActor in model.importFile(copy) }
            }
        }
        return !providers.isEmpty
    }
}

private struct ImportBar: View {
    @Environment(AppModel.self) private var model
    let done: Double

    var body: some View {
        HStack(spacing: 16) {
            ProgressView(value: done) { Text("Adding the book…").font(.folio(15)) }.tint(Palette.brass)
            Button("Cancel") { model.cancelImport() }.font(.folio(15, .semibold)).frame(minHeight: 44)
        }
        .padding(16)
        .background(Palette.sheet, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
    }
}

private struct BookTile: View {
    @Environment(AppModel.self) private var model
    let book: Book
    let position: ReadingPosition?

    var body: some View {
        Button { model.open(book) } label: {
            VStack(spacing: 10) {
                Cover(book: book)
                    .aspectRatio(0.72, contentMode: .fit)
                    .shadow(color: Palette.navy.opacity(0.22), radius: 7, y: 5)
                Rectangle().fill(Palette.line).frame(height: 3)
                Text(verbatim: book.title).font(.title(18, for: book.title)).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.center)
                if !book.author.isEmpty { Text(verbatim: book.author).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(1) }
                if let position {
                    ProgressView(value: position.progress).tint(Palette.brass).frame(width: 90)
                        .accessibilityLabel("Read").accessibilityValue(Text(position.progress, format: .percent.precision(.fractionLength(0))))
                } else {
                    Text("Not started").font(.folio(12)).foregroundStyle(Palette.muted)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("book")
    }
}

private struct Cover: View {
    let book: Book
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Palette.navy
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Text(verbatim: book.title).font(.title(20, for: book.title)).foregroundStyle(Palette.ivory).padding(12).multilineTextAlignment(.center)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
        .task(id: book.cover) {
            guard let base64 = book.cover?.split(separator: ",").last, let data = Data(base64Encoded: String(base64)) else { return }
            image = UIImage(data: data)
        }
    }
}
