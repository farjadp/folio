import FolioAI
import FolioCore
import FolioLibrary
import SwiftUI

/// The books that wait for a drawn cover, one after another.
struct CoverQueue: Identifiable {
    let id = UUID()
    let books: [Book]
}

/// A cover in one of the four approved looks. The model gives only the lines. Paper, color, frame and letters are always these.
struct DrawnCover: View {
    static let size = CGSize(width: 600, height: 833)

    let style: CoverStyle
    let title: String
    let author: String
    /// In its own language, such as فارسی.
    let language: String
    let wash: Color
    var art: CGImage?

    static let ivory = Color(hex: 0xF8F3E9)
    static let washes = [Color(hex: 0xD9A588), Color(hex: 0xB9C2A4), Color(hex: 0xE3C58B), Color(hex: 0xA9BCCB)]

    private var isNight: Bool { style == .night }
    private var isScene: Bool { style == .horizon }
    private var ink: Color { isNight ? Color(hex: 0xF1E7D3) : Color(hex: 0x14233A) }
    private var gold: Color { Color(hex: 0xB49A62) }
    private var titleSize: CGFloat { title.count < 14 ? 60 : title.count <= 22 ? 48 : title.count <= 60 ? 42 : 34 }

    var body: some View {
        ZStack(alignment: .top) {
            isNight ? Color(hex: 0x182B42) : Self.ivory
            if style == .color { Wash().fill(wash).frame(width: 390, height: 390).position(x: 300, y: 520) }
            if let art {
                let picture = Image(decorative: art, scale: 1).renderingMode(.template).resizable().interpolation(.high).scaledToFit().foregroundStyle(ink)
                if isScene {
                    picture.frame(width: Self.size.width, height: Self.size.height - 300, alignment: .bottom).padding(.top, 280)
                } else {
                    picture.frame(width: 380, height: 430).padding(.top, 305)
                }
            }
            VStack(spacing: 0) {
                Text(verbatim: title).font(.cover(titleSize, for: title, .semibold)).foregroundStyle(ink).lineLimit(3).minimumScaleFactor(0.5)
                if !author.isEmpty { Text(verbatim: author).font(.cover(27, for: author, .regular)).foregroundStyle(isNight ? gold : ink).lineLimit(1).minimumScaleFactor(0.6).padding(.top, 10) }
                if !language.isEmpty { Text(verbatim: language).font(.cover(20, for: language, .regular)).foregroundStyle(ink.opacity(0.72)).lineLimit(1).padding(.top, 6) }
            }
            .multilineTextAlignment(.center)
            .environment(\.layoutDirection, guessDirection(title) == .rtl ? .rightToLeft : .leftToRight)
            .frame(width: 480, height: 224, alignment: .top)
            .padding(.top, isScene ? 82 : 62)
            if isNight { Rectangle().strokeBorder(gold, lineWidth: 1.6).padding(26) }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    /// A small JPEG as a data URL, the way books keep their cover.
    @MainActor func picture() -> String? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.uiImage?.jpegData(compressionQuality: 0.85).map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }
}

/// A round spot of color that a brush could have left.
private struct Wash: Shape {
    func path(in rect: CGRect) -> Path {
        let far: [CGFloat] = [0.99, 0.95, 1, 0.94, 0.98, 1, 0.93, 0.97, 1, 0.95, 0.94, 1]
        let points = far.enumerated().map { i, r in
            let angle = CGFloat(i) * .pi / 6
            return CGPoint(x: rect.midX + rect.width / 2 * r * cos(angle), y: rect.midY + rect.height / 2 * r * sin(angle))
        }
        func middle(_ i: Int) -> CGPoint {
            let a = points[i % 12], b = points[(i + 1) % 12]
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        var path = Path()
        path.move(to: middle(11))
        for i in 0 ..< 12 { path.addQuadCurve(to: middle(i), control: points[i]) }
        path.closeSubpath()
        return path
    }
}

extension CoverStyle {
    var name: LocalizedStringKey {
        switch self {
        case .ivory: "Ivory"
        case .night: "Night"
        case .color: "Color"
        case .horizon: "Landscape"
        }
    }
    var kind: CoverRequest.Kind { self == .horizon ? .scene : .object }
}

/// A form sheet is too small to see the cover and the form together.
private struct PageSheet: ViewModifier {
    func body(content: Content) -> some View { if #available(iOS 18, *) { content.presentationSizing(.page) } else { content } }
}

/// Title, author and language are put right first, then the drawing is asked for, seen, and only then kept.
struct CoverStudio: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let books: [Book]

    @State private var index = 0
    @State private var title = ""
    @State private var author = ""
    @State private var language = ""
    @State private var idea = ""
    @State private var style = CoverStyle.ivory
    @State private var wash = 0
    /// One for the three looks with an object, one for the landscape. Changing the look costs nothing.
    @State private var art: [CoverRequest.Kind: CGImage] = [:]
    @State private var provider: AIProvider?
    @State private var work: Task<Void, Never>?
    @State private var error: LocalizedStringKey?
    @State private var asks = false
    @State private var isSaving = false
    /// Counts finished drawings.
    @State private var drawings = 0
    @FocusState private var isTyping: Bool

    private static let languages = ["fa", "en", "ar", "fr", "de", "tr", "es", "it", "ru"]
    private var assistant: Assistant { .shared }
    private var painter: AIProvider? { provider.flatMap { assistant.painters.contains($0) ? $0 : nil } ?? assistant.painters.first { $0 == assistant.provider } ?? assistant.painters.first }
    private var isLast: Bool { index >= books.count - 1 }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var cover: DrawnCover {
        DrawnCover(
            style: style, title: name, author: author.trimmingCharacters(in: .whitespacesAndNewlines), language: Self.ownName(language),
            wash: DrawnCover.washes[wash], art: art[style.kind]
        )
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                // The cover stays in sight beside the form, and above it only where there is no room.
                let isWide = space.size.width > 660
                HStack(spacing: 0) {
                    if isWide { preview.frame(width: 340).padding(.leading, 16) }
                    ScrollViewReader { scroll in
                        form(isWide: isWide).onChange(of: drawings) { if !isWide { withAnimation { scroll.scrollTo("cover", anchor: .top) } } }
                    }
                }
            }
            .background(Palette.ivory)
            .font(.folio(16))
            .navigationTitle(books.count > 1 ? "Cover \(index + 1) of \(books.count)" : "Cover").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if !isLast { Button("Skip") { next() }.disabled(isSaving) }
                    Button("Use this cover", action: save).disabled(art[style.kind] == nil || name.isEmpty || work != nil || isSaving).accessibilityIdentifier("use-cover")
                }
            }
            .alert("Send this to \(painter?.name ?? "")?", isPresented: $asks) {
                Button("Send this time", action: draw)
                Button("Always send when I ask") {
                    if let painter { assistant.allowCovers(painter) }
                    draw()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The title, the author, your words and a sample drawing by Folio leave this device and go to \(painter?.name ?? "") with your own key. The text of the book, your notes and the file stay here. \(painter?.name ?? "") charges your account for each drawing. Folio sends nothing by itself.")
            }
        }
        .tint(Palette.ink)
        .modifier(PageSheet())
        .holdsSync(model)
        .interactiveDismissDisabled(work != nil || !art.isEmpty)
        .onAppear { if name.isEmpty { begin() } }
        .onDisappear { work?.cancel() }
    }

    private func form(isWide: Bool) -> some View {
        Form {
            Section {
                if !isWide { preview.id("cover") }
                Picker("Look", selection: $style) { ForEach(CoverStyle.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("look")
                if style == .color {
                    HStack(spacing: 4) {
                        ForEach(DrawnCover.washes.indices, id: \.self) { i in
                            Button { wash = i } label: { Dot(color: DrawnCover.washes[i], selected: wash == i) }
                                .buttonStyle(.plain).accessibilityLabel("Color \(i + 1)").accessibilityAddTraits(wash == i ? .isSelected : [])
                        }
                    }
                }
            }
            Section {
                TextField("Title", text: $title).focused($isTyping).accessibilityIdentifier("cover-title")
                TextField("Author", text: $author).focused($isTyping).accessibilityIdentifier("cover-author")
                Picker("Language of the book", selection: $language) {
                    Text("Not shown").tag("")
                    ForEach(choices, id: \.self) { Text(verbatim: Self.ownName($0)).tag($0) }
                }
            } footer: { Text("Check these first: a scanned file often has a wrong title or author. They are saved with the cover.").font(.folio(13)) }
            Section {
                TextField("What should the picture show? (optional)", text: $idea, axis: .vertical).lineLimit(1 ... 3).focused($isTyping).accessibilityIdentifier("cover-idea")
                if assistant.painters.count > 1 {
                    Picker("Drawn by", selection: Binding { painter } set: { provider = $0 }) { ForEach(assistant.painters) { Text(verbatim: $0.name).tag(Optional($0)) } }
                }
                if work == nil {
                    Button(art[style.kind] == nil ? "Draw" : "Draw again", systemImage: "paintbrush.pointed", action: ask)
                        .disabled(name.isEmpty || painter == nil || isSaving).accessibilityIdentifier("draw")
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Drawing… This can take a minute or two.").foregroundStyle(Palette.muted)
                        Spacer()
                        Button("Stop") { stop() }.buttonStyle(.borderless)
                    }
                }
                if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.danger).accessibilityIdentifier("cover-error") }
            } footer: {
                if let painter {
                    Text("Only the title, the author, your words above and a sample drawing by Folio go to \(painter.name), never the text of the book. Each drawing costs money on your account. Changing the look does not, except between an object and a landscape.").font(.folio(13))
                }
            }
        }
        .listRowBackground(Palette.sheet)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    private var preview: some View {
        let scale = 0.5
        // As an overlay, so the letters of the cover, laid out at full size, do not push the row of the form down.
        return Color.clear.frame(width: DrawnCover.size.width * scale, height: DrawnCover.size.height * scale).overlay {
            ZStack {
                cover
                if art[style.kind] == nil {
                    Image(systemName: "paintbrush.pointed").font(.system(size: 70, weight: .ultraLight)).foregroundStyle(style == .night ? Palette.onNavy.opacity(0.4) : Palette.navy.opacity(0.3)).offset(y: 105)
                }
            }
            .scaleEffect(scale)
        }
        .clipShape(.rect(cornerRadius: 3))
        .shadow(color: .black.opacity(0.22), radius: 7, y: 5)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the cover")
        .accessibilityValue(art[style.kind] == nil ? "Without a drawing" : "With a drawing")
        .accessibilityIdentifier("cover-preview")
    }

    private var choices: [String] { language.isEmpty || Self.languages.contains(language) ? Self.languages : [language] + Self.languages }

    private static func ownName(_ code: String) -> String {
        guard !code.isEmpty else { return "" }
        let locale = Locale(identifier: code)
        return (locale.localizedString(forLanguageCode: code) ?? code).capitalized(with: locale)
    }

    private func begin() {
        let book = books[index]
        title = book.title
        author = book.author
        language = book.language.map { String($0.prefix { $0 != "-" && $0 != "_" }).lowercased() } ?? (guessDirection(book.title) == .rtl ? "fa" : "en")
        idea = ""
        art = [:]
        error = nil
        style = book.coverStyle ?? CoverStyle.allCases[index % 4]
        wash = (Int(book.edition.sha256.prefix(2), radix: 16) ?? 0) % DrawnCover.washes.count
    }

    private func next() {
        stop()
        guard !isLast else { return dismiss() }
        index += 1
        begin()
    }

    private func stop() {
        work?.cancel()
        work = nil
    }

    private func ask() {
        isTyping = false
        guard let painter else { return }
        if assistant.isAllowedCovers(painter) { draw() } else { asks = true }
    }

    private func draw() {
        guard let painter, work == nil else { return }
        error = nil
        let kind = style.kind, (title, author, idea) = (name, author, idea)
        work = Task {
            do {
                let data = try await assistant.draw(painter, title: title, author: author, idea: idea, kind: kind)
                let lines = try await Task.detached { try inkArt(from: data) }.value
                try Task.checkCancellation()
                art[kind] = lines
                drawings += 1
            } catch {
                // After Stop or Skip this drawing belongs to nothing on the screen.
                if Task.isCancelled || error is CancellationError { return }
                self.error = switch error {
                case is InkArtError: "The answer was not a clear line drawing. Draw again, or say what the picture should show."
                case AIError.offline: "There is no connection. The cover you have stays."
                case AIError.interrupted: "The connection was lost before the drawing arrived. Draw again."
                case AIError.declined: "The model declined to draw this. Say in your own words what the picture should show."
                default: Assistant.explain(error)
                }
            }
            work = nil
        }
    }

    private func save() {
        guard let picture = cover.picture() else { return error = "The cover could not be made. Try again." }
        isSaving = true
        Task {
            let done = await model.setCover(
                books[index].id, title: name, author: author.trimmingCharacters(in: .whitespacesAndNewlines), language: language.isEmpty ? nil : language, cover: picture, style: style
            )
            isSaving = false
            if done { next() } else { error = "The cover was not saved. Try again." }
        }
    }
}
