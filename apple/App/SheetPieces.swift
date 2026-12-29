import FolioCore
import SwiftUI

// What every sheet has, beside a PDF and beside an EPUB.

extension WritingPaper.Look {
    /// Paper beside a book, for the chosen colors.
    @MainActor static func beside(_ style: PaperStyle) -> Self {
        let night = Preferences.shared.theme == .dark
        return Self(
            style: style, night: night, rule: UIColor(night ? Palette.line : Color(hex: 0xD9D2C3)), text: UIColor(Color(hex: night ? 0xA9C4EE : 0x254778)),
            hint: UIColor(Palette.muted).withAlphaComponent(0.8), byHand: Hand.isOn
        )
    }
}

struct PaperButton: View {
    let label: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    init(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) { Self.face(symbol) }.buttonStyle(.plain).foregroundStyle(Palette.ink).accessibilityLabel(label)
    }
    static func face(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 34, height: 34)
            .background(Palette.sheet, in: .circle).overlay(Circle().strokeBorder(Palette.line)).frame(width: 44, height: 44).contentShape(.rect)
    }
}

struct PaperTitle: View {
    let name: LocalizedStringKey
    let place: String
    let ink: InkBook
    let sheetId: String
    let date: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.folio(16, .semibold)).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("margin-title")
                .accessibilityValue("Handwriting: \(ink.lines(on: .sheet(sheetId)).count) strokes")
            Text(verbatim: [place, date.flatMap(MarginPane.day)].compactMap { $0 }.joined(separator: " · ")).font(.folio(13)).foregroundStyle(Palette.muted).lineLimit(2)
                .accessibilityIdentifier("margin-place")
        }
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Name, place and paper of a sheet, and the way to the others at the same place.
struct SheetHead<Buttons: View>: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let sheet: MarginSheet
    let ink: InkBook
    let place: String
    let all: [MarginSheet]
    /// One row, where the sheet has little height. The paper is then in the menu.
    var isLow = false
    let open: (String) -> Void
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: isLow ? 0 : 4) {
                PaperTitle(name: "Inserted sheet", place: place, ink: ink, sheetId: sheet.id, date: isLow ? nil : sheet.createdAt)
                if all.count > 1, let i = all.firstIndex(where: { $0.id == sheet.id }) {
                    PaperButton("Previous sheet", "chevron.backward") { open(all[i - 1].id) }.disabled(i == 0)
                    PaperButton("Next sheet", "chevron.forward") { open(all[i + 1].id) }.disabled(i == all.count - 1)
                }
                buttons
            }
            if !isLow { PaperPicker(book: book, sheet: sheet).pickerStyle(.segmented).padding(.trailing, 8) }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, isLow ? 4 : 10)
    }
}

struct PaperPicker: View {
    @Environment(AppModel.self) private var app
    let book: Book
    let sheet: MarginSheet

    var body: some View {
        Picker("Paper of the sheet", selection: Binding { sheet.paper } set: { style in
            Preferences.shared.paperStyle = style
            app.change(sheet.id, of: book) { $0.paper = style }
        }) {
            Text("Ruled").tag(PaperStyle.ruled)
            Text("Dotted").tag(PaperStyle.dotted)
            Text("Blank").tag(PaperStyle.plain)
        }
    }
}

struct SheetFoot<Insert: View>: View {
    let remove: () -> Void
    let fold: () -> Void
    @ViewBuilder let insert: Insert
    @State private var isRemoving = false

    var body: some View {
        HStack(spacing: 4) {
            insert
            Spacer(minLength: 0)
            Button(action: fold) { SheetFootLabel("Fold sheet", "arrow.down.right.and.arrow.up.left") }
            Button { isRemoving = true } label: { SheetFootLabel("Remove", "trash").foregroundStyle(Palette.danger) }
                .modifier(RemovalQuestion(isAsking: $isRemoving, remove: remove))
        }
        .buttonStyle(.plain).foregroundStyle(Palette.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

struct SheetFootLabel: View {
    let label: LocalizedStringKey
    let symbol: String
    init(_ label: LocalizedStringKey, _ symbol: String) {
        self.label = label
        self.symbol = symbol
    }
    var body: some View {
        Label(label, systemImage: symbol).font(.folio(13, .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 6).frame(minHeight: 44).contentShape(.rect)
    }
}

struct RemovalQuestion: ViewModifier {
    @Binding var isAsking: Bool
    let remove: () -> Void
    func body(content: Content) -> some View {
        content.confirmationDialog("Remove this sheet?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Remove the sheet", role: .destructive, action: remove)
        } message: { Text("Everything written on it goes too. This cannot be undone.") }
    }
}
