import CoreText
import FolioCore
import SwiftUI
import UIKit

/// The handwriting font of the owner. Its file is not in the repository, so an app may have none: see Hand/README.md.
enum Hand {
    static let isHere: Bool = {
        guard let url = Bundle.main.url(forResource: "hilda", withExtension: "ttf") else { return false }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return UIFont(name: "Hilda", size: 10) != nil
    }()
    /// The reader's own words are written by hand, unless they chose the plain font.
    @MainActor static var isOn: Bool { isHere && Preferences.shared.handwriting }
}

/// A font for words that the reader wrote, with what it needs to look right.
struct Face: Equatable {
    var font: UIFont
    /// Added after every space, in points. The space of Hilda is so narrow that English words run together.
    var gap: CGFloat = 0
    /// Moves the words down in a line of fixed height, so that every font stands on the same rule.
    var drop: CGFloat = 0

    /// Names in SheetItem.font. An unknown one, or handwriting in an app without its file, is shown in a font that is here.
    static func named(_ name: String?, _ size: CGFloat) -> Face {
        switch name {
        case "hand" where Hand.isHere:
            let font = UIFont(name: "Hilda", size: size * 1.35) ?? .systemFont(ofSize: size)
            return Face(font: font, gap: size * 0.17, drop: -font.descender - size * 0.3)
        case "hand", "book": return Face(font: bundled("Crimson Pro", size))
        default: return Face(font: bundled("Vazirmatn", size * 0.94))
        }
    }
    private static func bundled(_ family: String, _ size: CGFloat) -> UIFont {
        UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family, .cascadeList: [UIFontDescriptor(fontAttributes: [.family: "Vazirmatn"])]]), size: size)
    }

    /// Each paragraph runs in its own direction.
    func attributes(_ text: String, color: UIColor, line: CGFloat, align: SheetItem.Align = .start, rtlHint: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle(), isRTL = text.contains(where: \.isLetter) ? guessDirection(text) == .rtl : rtlHint
        p.minimumLineHeight = line
        p.maximumLineHeight = line
        p.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight
        p.alignment = align == .center ? .center : (align == .start) == isRTL ? .right : .left
        return [.font: font, .foregroundColor: color, .paragraphStyle: p, .baselineOffset: -drop]
    }

    func style(_ storage: NSTextStorage, color: UIColor, line: CGFloat, align: SheetItem.Align = .start, rtlHint: Bool) {
        let all = storage.string as NSString
        storage.beginEditing()
        all.enumerateSubstrings(in: NSRange(location: 0, length: all.length), options: [.byParagraphs, .substringNotRequired]) { _, _, whole, _ in
            storage.setAttributes(attributes(all.substring(with: whole), color: color, line: line, align: align, rtlHint: rtlHint), range: whole)
        }
        if gap > 0 { for i in 0 ..< all.length where all.character(at: i) == 32 { storage.addAttribute(.kern, value: gap, range: NSRange(location: i, length: 1)) } }
        storage.endEditing()
    }
}

/// The reader's own words in a note or in the notebook.
struct OwnText: View {
    let text: String
    var size: CGFloat = 15
    var plain: Font { .folio(size) }

    var body: some View {
        Group {
            if Hand.isOn { Text(byHand) } else { Text(verbatim: text).font(plain) }
        }
        .accessibilityLabel(Text(verbatim: text))
    }

    private var byHand: AttributedString {
        let face = Face.mine(size)
        var out = AttributedString(text)
        out.font = Font(face.font)
        var at = out.startIndex
        while at < out.endIndex {
            let next = out.characters.index(after: at)
            if out.characters[at] == " " { out[at ..< next].kern = face.gap }
            at = next
        }
        return out
    }
}

extension Face {
    /// Follows the size chosen in Settings and the text size of the iPad.
    @MainActor static func mine(_ size: CGFloat) -> Face {
        let size = UIFontMetrics.default.scaledValue(for: size * Preferences.shared.textSize.rawValue)
        return Hand.isOn ? .named("hand", size * 1.08) : .named("plain", size)
    }
}

/// A field for the reader's own words that grows with them.
struct WordsField: UIViewRepresentable {
    @Binding var text: String
    var focus = false

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = .zero
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "personal"
        view.accessibilityLabel = String(localized: "Your own words")
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.text = text
        if focus { Task { view.becomeFirstResponder() } }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text, view.markedTextRange == nil { view.text = text }
        style(view)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context _: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    fileprivate func style(_ view: UITextView) {
        guard view.markedTextRange == nil else { return }
        let face = Face.mine(16), color = UIColor(Palette.text), line = face.font.pointSize * (face.gap > 0 ? 1.3 : 1.7)
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        face.style(view.textStorage, color: color, line: line, rtlHint: rtl)
        view.typingAttributes = face.attributes(view.text, color: color, line: line, rtlHint: rtl)
        view.keyboardAppearance = Preferences.shared.theme == .dark ? .dark : .light
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ view: UITextView) {
            text.wrappedValue = view.text
            view.invalidateIntrinsicContentSize()
        }
    }
}
