import CoreText
import FolioCore
import SwiftUI

/// One paper and everything printed on it. The same values as apps/web/src/tokens.css.
struct Paper {
    let ivory, sheet, raised, text, muted, line, desk, kicker, ink, button, onButton, danger: Color

    private init(_ ivory: UInt32, sheet: UInt32, raised: UInt32, text: UInt32, muted: UInt32, line: UInt32, desk: UInt32, kicker: UInt32, ink: UInt32 = 0x192D42, button: UInt32 = 0x192D42, onButton: UInt32 = 0xF8F4EB) {
        self.ivory = Color(hex: ivory)
        self.sheet = Color(hex: sheet)
        self.raised = Color(hex: raised)
        self.text = Color(hex: text)
        self.muted = Color(hex: muted)
        self.line = Color(hex: line)
        self.desk = Color(hex: desk)
        self.kicker = Color(hex: kicker)
        self.ink = Color(hex: ink)
        self.button = Color(hex: button)
        self.onButton = Color(hex: onButton)
        danger = Color(hex: kicker)
    }

    static func of(_ theme: Theme) -> Paper {
        switch theme {
        case .white: Paper(0xFFFFFF, sheet: 0xFFFFFF, raised: 0xF4F4F2, text: 0x35332F, muted: 0x615E59, line: 0xE2E1DD, desk: 0xEBEAE6, kicker: 0x8F4C38)
        case .light: Paper(0xF8F4EB, sheet: 0xFEFCF8, raised: 0xF4F0E7, text: 0x35332F, muted: 0x615E59, line: 0xE6E2D9, desk: 0xE6E2D9, kicker: 0x8F4C38)
        case .sepia: Paper(0xEFE3CD, sheet: 0xF5EBD8, raised: 0xE8D9BD, text: 0x3B2F1D, muted: 0x655338, line: 0xD6C6A4, desk: 0xE2D2B2, kicker: 0x7D3F2C)
        case .dark:
            Paper(0x071D31, sheet: 0x0D2438, raised: 0x192D42, text: 0xECE6D9, muted: 0xC9C6BE, line: 0x35485E, desk: 0x04131F, kicker: 0xEDA995,
                  ink: 0xECE6D9, button: 0xB39B68, onButton: 0x071D31)
        }
    }
}

/// The colors of the chosen theme. A view that reads one is drawn again when the theme changes.
@MainActor
enum Palette {
    /// The rail, the same in every theme.
    static let navy = Color(hex: 0x192D42)
    static let brass = Color(hex: 0xB39B68)
    static let onNavy = Color(hex: 0xF8F4EB)

    static var paper: Paper { .of(Preferences.shared.theme) }
    static var ivory: Color { paper.ivory }
    static var sheet: Color { paper.sheet }
    static var raised: Color { paper.raised }
    static var text: Color { paper.text }
    static var muted: Color { paper.muted }
    static var line: Color { paper.line }
    static var desk: Color { paper.desk }
    static var kicker: Color { paper.kicker }
    /// Headings and icons.
    static var ink: Color { paper.ink }
    static var button: Color { paper.button }
    static var onButton: Color { paper.onButton }
    static var danger: Color { paper.danger }

    static func mark(_ color: AnnotationColor) -> Color { Color(hex: markHex(color, dark: Preferences.shared.theme == .dark)) }

    nonisolated static func markHex(_ color: AnnotationColor, dark: Bool) -> UInt32 {
        switch color {
        case .sun: dark ? 0x56441A : 0xFBDFA7
        case .sage: dark ? 0x3D4F3A : 0xD3DBC6
        case .clay: dark ? 0x6B3A2B : 0xF3CFC3
        case .sky: dark ? 0x254778 : 0xD6E3FF
        }
    }
}

extension AnnotationColor {
    var name: LocalizedStringKey {
        switch self {
        case .sun: "Gold"
        case .sage: "Green"
        case .clay: "Terracotta"
        case .sky: "Blue"
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum FolioWeight: CGFloat { case regular = 400, medium = 500, semibold = 600 }

@MainActor
extension Font {
    /// Interface text, in the font and size chosen in Settings.
    /// `max` is for bars, which cannot grow with the largest text sizes. They show a large label while held instead.
    static func folio(_ size: CGFloat, _ weight: FolioWeight = .regular, max: CGFloat = .infinity) -> Font { sample(Preferences.shared.font, size * Preferences.shared.textSize.rawValue, weight, max: max) }

    static func sample(_ font: InterfaceFont, _ size: CGFloat, _ weight: FolioWeight = .regular, max: CGFloat = .infinity) -> Font {
        switch font {
        case .vazirmatn: bundled("Vazirmatn", size, weight, max: max)
        // Crimson Pro has no Persian letters. Amiri, a Naskh of the same spirit, draws those.
        case .classic: bundled("Crimson Pro", size * 1.08, weight, max: max)
        case .system: scaled(.systemFont(ofSize: size, weight: weight == .regular ? .regular : weight == .medium ? .medium : .semibold), max: max)
        }
    }

    /// Book titles.
    static func title(_ size: CGFloat, for text: String, max: CGFloat = .infinity) -> Font {
        let size = size * Preferences.shared.textSize.rawValue
        guard guessDirection(text) == .rtl else { return bundled("Crimson Pro", size, .semibold, max: max) }
        return Preferences.shared.font == .classic ? bundled("Amiri", size, .regular, max: max) : bundled("Vazirmatn", size * 0.9, .semibold, max: max)
    }

    /// The author's words in a note.
    static func quote(_ size: CGFloat, for text: String) -> Font {
        let size = size * Preferences.shared.textSize.rawValue
        guard guessDirection(text) == .rtl else { return bundled("Crimson Pro", size, .regular) }
        return bundled(Preferences.shared.font == .classic ? "Amiri" : "Vazirmatn", size * 0.95, .regular)
    }

    /// Letters on a drawn cover. A cover is a picture, so its letters do not follow the text size of the device.
    static func cover(_ size: CGFloat, for text: String, _ weight: FolioWeight) -> Font {
        Font(guessDirection(text) == .rtl ? face("Vazirmatn", size, weight) : face("Crimson Pro", size * 1.04, weight))
    }

    /// Both are variable fonts: the weight is set on the axis, and the size follows the text size setting of the device.
    private static func bundled(_ family: String, _ size: CGFloat, _ weight: FolioWeight, max: CGFloat = .infinity) -> Font { scaled(face(family, size, weight), max: max) }

    private static func face(_ family: String, _ size: CGFloat, _ weight: FolioWeight) -> UIFont {
        let axis = 0x7767_6874 // "wght"
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [axis: weight.rawValue],
            .cascadeList: [UIFontDescriptor(fontAttributes: [.family: "Amiri"])],
        ])
        return UIFont(descriptor: descriptor, size: size)
    }

    private static func scaled(_ font: UIFont, max: CGFloat) -> Font {
        Font(max.isFinite ? UIFontMetrics.default.scaledFont(for: font, maximumPointSize: max) : UIFontMetrics.default.scaledFont(for: font))
    }
}

// MARK: Shared pieces

/// The one filled button of a screen.
struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.folio(15, .semibold))
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .foregroundStyle(Palette.onButton)
            .background(Palette.button, in: .rect(cornerRadius: 8))
            .opacity(enabled ? configuration.isPressed ? 0.8 : 1 : 0.45)
            .contentShape(.rect)
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.folio(15, .medium))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(Palette.ink)
            .background(configuration.isPressed ? Palette.raised : Palette.sheet, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(.rect)
    }
}

extension View {
    func fieldFrame() -> some View {
        font(.folio(15)).foregroundStyle(Palette.text)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(Palette.sheet, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
    }

    func screenTitle() -> some View { font(.folio(28, .semibold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader) }
}

/// The title of a narrow screen with its one button beside it, or below it when the letters are large.
struct ScreenHeader<Action: View>: View {
    let title: LocalizedStringKey
    let action: Action

    init(_ title: LocalizedStringKey, @ViewBuilder action: () -> Action) {
        self.title = title
        self.action = action()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(title).screenTitle().lineLimit(1)
                Spacer(minLength: 0)
                action.lineLimit(1).fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(title).screenTitle()
                action
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Closes a sheet that a small screen shows instead of a panel.
struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.ink).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).padding(.top, 14).padding(.trailing, 10).accessibilityLabel("Close")
    }
}

struct ColorDots: View {
    @Binding var color: AnnotationColor

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AnnotationColor.allCases, id: \.self) { c in
                Button { color = c } label: { Dot(color: Palette.mark(c), selected: c == color) }
                    .buttonStyle(.plain).accessibilityLabel(c.name).accessibilityAddTraits(c == color ? .isSelected : [])
            }
        }
    }
}

struct Dot: View {
    let color: Color
    var selected = false
    var body: some View {
        Circle().fill(color).frame(width: 26, height: 26)
            .overlay(Circle().strokeBorder(Palette.ink.opacity(0.35)))
            .padding(4)
            .overlay { if selected { Circle().strokeBorder(Palette.ink, lineWidth: 2) } }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
    }
}
