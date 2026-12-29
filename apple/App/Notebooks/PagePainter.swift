import FolioCore
import SwiftUI
import UIKit

/// Everything that is on one page of a notebook.
struct PageContent {
    var id: String
    var title: String?
    var text: String
    var lines: [Line]
    var items: [SheetItem]
}

/// Draws a page without a view: for the turning sheet, the small previews and PDF. Letters break into lines as they do in PaperView and ItemView.
@MainActor
struct PagePainter {
    let look: WritingPaper.Look
    let isRTL: Bool
    /// Pictures by checksum, already read.
    var pictures: [String: UIImage] = [:]

    /// Reads what one page needs. A missing picture is drawn as an empty frame.
    static func pictures(of items: [SheetItem], from place: (SheetAsset) -> URL?) async -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for asset in Set(items.compactMap(\.asset)) { if let url = place(asset) { out[asset.sha256] = await PictureCache.shared.image(asset.sha256, url) } }
        return out
    }

    /// Length of the page, as a part of its width.
    func length(_ page: PageContent) -> Double {
        let width = 800.0
        let typed = page.text.isEmpty ? 0 : (words(page, width).height + 2 * look.pitch * width) / width
        return look.length(used: max(typed, page.lines.map(\.box.maxY).max() ?? 0, page.items.map(\.bottom).max() ?? 0), seen: 0)
    }

    /// `top` is how far the page is scrolled, in points of the context.
    func paint(_ page: PageContent, width: CGFloat, top: CGFloat = 0, height: CGFloat, in context: CGContext) {
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: -top)
        let pitch = look.pitch * width, end = top + height
        RuleView.paint(look, from: max(2 * pitch, (top / pitch).rounded(.down) * pitch), to: end, width: width, pitch: pitch, in: context)
        if !page.text.isEmpty { words(page, width).draw(at: CGPoint(x: WritingPaper.Look.inset * width, y: pitch)) }
        for item in page.items.sorted(by: SheetItem.byOrder) { paint(item, width, in: context) }
        InkPainter.paint(page.lines.filter { $0.box.maxY * width > top - 20 && $0.box.minY * width < end + 20 }, across: width, onNight: look.night, in: context) { CGPoint(x: $0 * width, y: $1 * width) }
        context.restoreGState()
    }

    private func words(_ page: PageContent, _ width: CGFloat) -> Block {
        Block(page.text, Face.named(look.byHand ? "hand" : "book", look.letters * width), look.text, line: look.pitch * width, width: width * (1 - 2 * WritingPaper.Look.inset), rtl: isRTL)
    }

    private func paint(_ item: SheetItem, _ width: CGFloat, in context: CGContext) {
        guard let kind = SheetItem.Kind(rawValue: item.kind) else { return }
        var box = CGSize(width: item.w * width, height: item.h * width), block: Block?, pad = 0.0
        if kind == .text {
            let size = (item.size ?? 0.05) * width
            pad = size * 0.25
            block = Block(
                item.text ?? "", Face.named(item.font, size), InkPainter.shade(item.color ?? "#254778", look.night), line: size * 1.65, width: box.width - 2 * pad, align: item.align ?? .start,
                rtl: UIApplication.shared.userInterfaceLayoutDirection == .rightToLeft
            )
            box.height = block!.height + 2 * pad
        }
        context.saveGState()
        defer { context.restoreGState() }
        // The top stays where it was when the font here needs more room.
        context.translateBy(x: item.x * width, y: item.y * width + (box.height - item.h * width) / 2)
        context.rotate(by: item.rotation * .pi / 180)
        let frame = CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height)
        switch kind {
        case .text: block?.draw(at: CGPoint(x: frame.minX + pad, y: frame.minY + pad))
        case .image:
            if let picture = item.asset.flatMap({ pictures[$0.sha256] }) { fill(frame, with: picture, in: context) } else {
                context.setStrokeColor(look.rule.cgColor)
                context.stroke(frame)
            }
        case .sticker:
            // The emoji shows a flag that is not used in Folio.
            if item.text == "🇮🇷" {
                if let flag = UIImage(named: "iran-flag-4x3.png") { fill(frame, with: flag, in: context) }
                return
            }
            let sign = NSAttributedString(string: item.text ?? "", attributes: [.font: UIFont.systemFont(ofSize: box.height * 0.82)]), size = sign.size()
            let shrink = min(1, box.width / max(size.width, 1))
            context.scaleBy(x: shrink, y: shrink)
            sign.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        }
    }

    private func fill(_ frame: CGRect, with picture: UIImage, in context: CGContext) {
        context.saveGState()
        UIBezierPath(roundedRect: frame, cornerRadius: 3).addClip()
        let scale = max(frame.width / max(picture.size.width, 1), frame.height / max(picture.size.height, 1))
        let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        picture.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    /// Laid out words.
    @MainActor
    private struct Block {
        private let storage: NSTextStorage
        private let layout = NSLayoutManager()
        private let container: NSTextContainer

        init(_ text: String, _ face: Face, _ color: UIColor, line: CGFloat, width: CGFloat, align: SheetItem.Align = .start, rtl: Bool) {
            storage = NSTextStorage(string: text)
            container = NSTextContainer(size: CGSize(width: max(width, 1), height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            face.style(storage, color: color, line: line, align: align, rtlHint: rtl)
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            layout.ensureLayout(for: container)
        }
        var height: CGFloat { layout.usedRect(for: container).height }
        func draw(at point: CGPoint) {
            let all = layout.glyphRange(for: container)
            layout.drawBackground(forGlyphRange: all, at: point)
            layout.drawGlyphs(forGlyphRange: all, at: point)
        }
    }
}

extension WritingPaper.Look {
    /// The paper of a notebook: a whole page, with lines as far apart as in one on a real desk.
    @MainActor static func notebook(_ style: PaperStyle, night: Bool) -> Self {
        Self(
            style: style, night: night, rule: UIColor(night ? Color(hex: 0x35485E) : Color(hex: 0xD9D2C3)), text: UIColor(Color(hex: night ? 0xA9C4EE : 0x254778)),
            hint: UIColor(Palette.muted).withAlphaComponent(0.8), byHand: Hand.isOn, scale: notebookScale, page: 2.0.squareRoot()
        )
    }
    static let notebookScale = 0.64
}

@MainActor
extension OpenNotebook {
    func content(_ page: NotebookPage) -> PageContent { PageContent(id: page.id, title: page.title, text: page.text, lines: ink.lines(on: .sheet(page.id)), items: ink.items(on: page.id)) }
}
