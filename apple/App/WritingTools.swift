import FolioCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One switch between the calm paper and the paper with more tools. Nothing that was made is hidden by it.
struct AdvancedSwitch: View {
    let ink: InkBook

    var body: some View {
        let on = Preferences.shared.advancedWriting
        Button { Self.turn(ink) } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.on.circle").font(.system(size: 14))
                Text("Advanced tools").font(.folio(13, .medium))
                Spacer(minLength: 0)
                if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.brass) }
            }
            .padding(.horizontal, 20).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(on ? Palette.ink : Palette.muted)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityIdentifier("advanced").accessibilityAddTraits(on ? .isSelected : [])
    }

    static func turn(_ ink: InkBook) {
        for paper in ink.papers.allObjects { paper.finishItems() }
        ink.chosen = nil
        Preferences.shared.advancedWriting.toggle()
    }
}

/// Adds text boxes, pictures and stickers, and changes the chosen one.
struct WritingTools: View {
    @Environment(AppModel.self) private var app
    /// The edition or the notebook that the paper belongs to.
    let owner: String
    let ink: InkBook
    let sheetId: String
    /// Letters of a new text box, against those beside a book.
    var scale = 1.0
    @State private var isAddingPicture = false
    @State private var isAddingSticker = false
    @State private var isPickingPhoto = false
    @State private var isPickingFile = false
    @State private var photo: PhotosPickerItem?
    @State private var isBusy = false

    var body: some View {
        VStack(spacing: 0) {
            if let item = chosen {
                if item.kind == SheetItem.Kind.text.rawValue { style(item) }
                arrange
            } else { add }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .padding(.horizontal, 14)
        .background(Palette.raised)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .photosPicker(isPresented: $isPickingPhoto, selection: $photo, matching: .images)
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            let sheet = sheetId
            Task {
                let data = await Task.detached {
                    let isOpen = url.startAccessingSecurityScopedResource()
                    defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }.value
                await place(data, on: sheet)
            }
        }
        .onChange(of: photo) { _, picked in
            guard let picked else { return }
            photo = nil
            let sheet = sheetId
            Task { await place(try? picked.loadTransferable(type: Data.self), on: sheet) }
        }
        .onChange(of: sheetId) { ink.chosen = nil }
    }

    private var chosen: SheetItem? { ink.chosen.flatMap(ink.item).flatMap { $0.sheetId == sheetId ? $0 : nil } }

    // MARK: Adding

    private var add: some View {
        HStack(spacing: 0) {
            history
            tool("Text box", "character.textbox") { addText() }
            tool("Picture", "photo") { isAddingPicture = true }
                .disabled(isBusy).overlay { if isBusy { ProgressView() } }
                .popover(isPresented: $isAddingPicture) { pictures.presentationCompactAdaptation(.popover) }
            tool("Sticker", "face.smiling") { isAddingSticker = true }
                .popover(isPresented: $isAddingSticker) {
                    StickerPicker { sticker in
                        isAddingSticker = false
                        put(.sticker, w: 0.2, h: 0.2) { $0.text = sticker }
                    }
                    .presentationCompactAdaptation(.popover)
                }
        }
    }

    private var pictures: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Photos", "photo.on.rectangle") { isPickingPhoto = true }
            row("Files", "folder") { isPickingFile = true }
            // The system's own button, so nothing is read from the clipboard before it is tapped.
            PasteButton(supportedContentTypes: [.image]) { found in
                isAddingPicture = false
                let sheet = sheetId
                guard let one = found.first else { return }
                _ = one.loadDataRepresentation(for: .image) { data, _ in Task { @MainActor in await place(data, on: sheet) } }
            }
            .tint(Palette.button)
            Text("Folio keeps a smaller copy, without place or camera details.").font(.folio(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .padding(16).frame(width: 260, alignment: .leading)
        .presentationBackground(Palette.sheet)
    }
    private func row(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            isAddingPicture = false
            // One sheet has to be gone before the next one can come.
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                action()
            }
        } label: { Label(label, systemImage: symbol).font(.folio(15, .medium)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect) }
    }

    private var paper: PaperView? { ink.papers.allObjects.first { $0.surface == .sheet(sheetId) } }
    private func finish() {
        paper?.finishItems()
        ink.chosen = nil
    }

    private func put(_ kind: SheetItem.Kind, on sheet: String? = nil, w: Double, h: Double, _ fill: (inout SheetItem) -> Void) {
        finish()
        ink.tool = nil
        let now = isoStamp(.now), sheet = sheet ?? sheetId
        // The reader may have turned the page while a picture was read.
        var y = max(sheet == sheetId ? paper?.middle ?? 0.5 : 0.5, h / 2 + 0.05)
        // Never on top of what is already there.
        for other in ink.items(on: sheet).sorted(by: { $0.y < $1.y }) where abs(other.y - y) < other.bottom - other.y + h / 2 { y = other.bottom + h / 2 + 0.03 }
        var item = SheetItem(id: newId(), editionId: owner, sheetId: sheet, kind: kind, x: 0.5, y: y, w: w, h: h, order: 0, createdAt: now, updatedAt: now)
        fill(&item)
        ink.place(item)
        if sheet != sheetId { ink.chosen = nil }
    }
    private func addText() {
        put(.text, w: 0.7, h: 0.11) {
            $0.text = ""
            $0.font = Hand.isOn ? "hand" : "book"
            $0.size = 0.05 * scale
            $0.color = ink.color
            $0.align = .start
        }
        guard let id = ink.chosen else { return }
        Task { paper?.placed.type(in: id) }
    }
    private func place(_ data: Data?, on sheet: String) async {
        isBusy = true
        defer { isBusy = false }
        guard let asset = await app.addPicture(data) else { return }
        let shape = Double(asset.height) / Double(max(asset.width, 1)), w = min(0.6, 0.9 / max(shape, 0.01))
        put(.image, on: sheet, w: w, h: w * shape) { $0.asset = asset }
    }

    // MARK: The chosen item

    private func style(_ item: SheetItem) -> some View {
        HStack(spacing: 0) {
            Menu {
                Picker("Font", selection: Binding { item.font ?? "plain" } set: { font in ink.restyle(item.id) { $0.font = font } }) {
                    if Hand.isHere { Text("Handwriting font").tag("hand") }
                    Text("Book font").tag("book")
                    Text("Plain font").tag("plain")
                }
            } label: { icon("textformat") }.accessibilityLabel("Font")
            tool("Smaller", "textformat.size.smaller") { ink.restyle(item.id) { $0 = $0.enlarged(1 / 1.15) } }
            tool("Larger", "textformat.size.larger") { ink.restyle(item.id) { $0 = $0.enlarged(1.15) } }
            Menu {
                Picker("Color", selection: Binding { item.color ?? "" } set: { color in ink.restyle(item.id) { $0.color = color } }) {
                    ForEach(InkBook.colors, id: \.hex) { c in
                        Label { Text(c.name) } icon: { Image(uiImage: Self.dot(c.hex)) }.tag(c.hex)
                    }
                }
            } label: {
                Circle().fill(Color(hex: UInt32((item.color ?? "#254778").dropFirst(), radix: 16) ?? 0x254778)).frame(width: 20, height: 20)
                    .overlay(Circle().strokeBorder(Palette.line)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Color")
            Menu {
                Picker("Alignment", selection: Binding { item.align ?? .start } set: { align in ink.restyle(item.id) { $0.align = align } }) {
                    Label("Start", systemImage: "text.alignleft").tag(SheetItem.Align.start)
                    Label("Center", systemImage: "text.aligncenter").tag(SheetItem.Align.center)
                    Label("End", systemImage: "text.alignright").tag(SheetItem.Align.end)
                }
            } label: { icon("text.aligncenter") }.accessibilityLabel("Alignment")
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var arrange: some View {
        HStack(spacing: 0) {
            history
            Menu {
                Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { ink.reorderChosen(toFront: true) }
                Button("Send to back", systemImage: "square.3.layers.3d.bottom.filled") { ink.reorderChosen(toFront: false) }
            } label: { icon("square.3.layers.3d") }.accessibilityLabel("Order")
            tool("Duplicate", "plus.square.on.square") { ink.duplicateChosen() }
            tool("Delete the item", "trash") { ink.deleteChosen() }
            tool("Finish the item", "checkmark") { finish() }
        }
    }

    // MARK: Pieces

    @ViewBuilder private var history: some View {
        // The bar of the Pencil has its own.
        if ink.tool == nil {
            tool("Undo", "arrow.uturn.backward") { ink.undo() }.disabled(!ink.canUndo).opacity(ink.canUndo ? 1 : 0.35).keyboardShortcut("z")
            tool("Redo", "arrow.uturn.forward") { ink.redo() }.disabled(!ink.canRedo).opacity(ink.canRedo ? 1 : 0.35).keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 17)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
    private func tool(_ label: LocalizedStringKey, _ symbol: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(symbol).foregroundStyle(on ? Palette.kicker : Palette.ink) }
            .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
    private static func dot(_ hex: String) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor(Color(hex: UInt32(hex.dropFirst(), radix: 16) ?? 0)).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 18, height: 18))
        }.withRenderingMode(.alwaysOriginal)
    }
}

/// A few signs that help while reading, and any other emoji from the keyboard.
private struct StickerPicker: View {
    let pick: (String) -> Void
    @State private var typed = ""
    static let flag = "🇮🇷"
    private static let offered = ["⭐️", "❤️", "❗️", "❓", "💡", "✅", "❌", "📌", "🔖", "📖", "✏️", "🔍", "🎯", "⏳", "🔥", "🌱", "🌹", "☕️", "😊", "😂", "😮", "😢", "🤔", "👏", "👍", "👎", "🙏", "➡️", "⬅️", flag]

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 0) {
                ForEach(Self.offered, id: \.self) { sign in
                    Button { pick(sign) } label: {
                        Group {
                            if sign == Self.flag, let flag = UIImage(named: "iran-flag-4x3.png") {
                                Image(uiImage: flag).resizable().scaledToFit().frame(width: 32).accessibilityLabel("Lion and Sun flag")
                            } else { Text(verbatim: sign).font(.system(size: 28)) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect)
                    }
                }
            }
            TextField("Another emoji", text: $typed).font(.folio(16)).padding(10)
                .background(Palette.raised, in: .rect(cornerRadius: 8))
                .onChange(of: typed) { _, now in
                    guard let last = now.last else { return }
                    typed = ""
                    if last.isEmoji { pick(String(last)) }
                }
        }
        .buttonStyle(.plain).foregroundStyle(Palette.text)
        .padding(14).frame(width: 316)
        .presentationBackground(Palette.sheet)
    }
}

private extension Character {
    /// Digits are emoji to Unicode, but not to a reader.
    var isEmoji: Bool { unicodeScalars.first.map { $0.properties.isEmoji && ($0.value > 0x238C || unicodeScalars.count > 1) } ?? false }
}

/// The pictures and stickers of one paper in the notebook.
struct PlacedPictures: View {
    @Environment(AppModel.self) private var app
    let items: [SheetItem]

    var body: some View {
        // It lies in a button, so it does not scroll.
        HStack(spacing: 8) { ForEach(items.filter { $0.kind != SheetItem.Kind.text.rawValue }.prefix(5)) { item in one(item) } }
    }

    @ViewBuilder private func one(_ item: SheetItem) -> some View {
        switch SheetItem.Kind(rawValue: item.kind) {
        case .image: if let asset = item.asset { Thumb(asset: asset, url: app.file(of: asset)) }
        case .sticker:
            if item.text == StickerPicker.flag, let flag = UIImage(named: "iran-flag-4x3.png") {
                Image(uiImage: flag).resizable().scaledToFit().frame(height: 40).accessibilityLabel("Lion and Sun flag")
            } else { Text(verbatim: item.text ?? "").font(.system(size: 36)) }
        default: EmptyView()
        }
    }

    private struct Thumb: View {
        let asset: SheetAsset
        let url: URL?
        @State private var image: UIImage?
        var body: some View {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(Palette.muted) }
            }
            .frame(width: 84, height: 84).background(Palette.sheet).clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line))
            .accessibilityElement().accessibilityLabel("Picture")
            .task { if let url { image = await PictureCache.shared.image(asset.sha256, url) } }
        }
    }
}
