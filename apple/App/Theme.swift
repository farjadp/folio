import CoreText
import FolioCore
import SwiftUI

/// The Stitch palette, the same values as apps/web/src/tokens.css.
enum Palette {
    static let navy = Color(hex: 0x192D42)
    static let brass = Color(hex: 0xB39B68)
    static let ivory = Color(hex: 0xF8F4EB)
    static let sheet = Color(hex: 0xFEFCF8)
    static let raised = Color(hex: 0xF4F0E7)
    static let text = Color(hex: 0x35332F)
    static let muted = Color(hex: 0x615E59)
    static let line = Color(hex: 0xE6E2D9)
    static let desk = Color(hex: 0xE6E2D9)
    static let kicker = Color(hex: 0x8F4C38)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum FolioWeight: CGFloat { case regular = 400, medium = 500, semibold = 600 }

extension Font {
    /// Interface text. Vazirmatn draws Persian and Latin alike.
    static func folio(_ size: CGFloat, _ weight: FolioWeight = .regular) -> Font { bundled("Vazirmatn", size, weight) }

    /// Book titles. Crimson Pro has no Persian letters, so a Persian title stays in Vazirmatn.
    static func title(_ size: CGFloat, for text: String) -> Font {
        guessDirection(text) == .rtl ? bundled("Vazirmatn", size * 0.9, .semibold) : bundled("Crimson Pro", size, .semibold)
    }

    /// Both are variable fonts: the weight is set on the axis, and the size follows the reader's text size setting.
    private static func bundled(_ family: String, _ size: CGFloat, _ weight: FolioWeight) -> Font {
        let axis = 0x7767_6874 // "wght"
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: family,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [axis: weight.rawValue],
        ])
        return Font(UIFontMetrics.default.scaledFont(for: UIFont(descriptor: descriptor, size: size)))
    }
}
