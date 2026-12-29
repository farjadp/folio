import FolioCore
import SwiftUI
import UIKit

/// A long strip of paper beside the book: typed text below, handwriting above. It grows downwards as it fills.
struct WritingPaper: UIViewRepresentable {
    struct Look: Equatable {
        var style: PaperStyle
        var night: Bool
        var rule: UIColor
        var text: UIColor
        var hint: UIColor
        var byHand: Bool
        /// Size of lines and letters. Beside a book the paper is narrow, so they are a larger part of its width.
        var scale = 1.0
        /// Height of a page as a part of its width. Nothing for a strip that always has more room below.
        var page: Double?

        /// Parts of the width.
        var pitch: Double { 0.078 * scale }
        var letters: Double { 0.046 * scale }
        static let inset = 0.07
        /// How long the paper is, with `used` as the lowest place that has something on it.
        func length(used: Double, seen: Double) -> Double {
            guard let page else { return max(used + seen * 0.75, seen) }
            return max(used > page - pitch ? used + 4 * pitch : page, page)
        }
    }

    let ink: InkBook
    /// The sheet's id, also of a margin that has nothing on it yet.
    let id: String
    let text: String
    let hint: String
    let look: Look
    let fingerDraws: Bool
    let isAdvanced: Bool
    let save: (String, String) -> Void
    var onSign: () -> Void = {}

    func makeUIView(context _: Context) -> PaperView { PaperView(ink: ink) }
    func updateUIView(_ view: PaperView, context _: Context) {
        view.save = save
        view.onSign = onSign
        view.show(id: id, text: text, hint: hint, look: look)
        view.fingerDraws = fingerDraws && ink.tool != nil
        view.placed.isActive = isAdvanced && ink.tool == nil
    }
    static func dismantleUIView(_ view: PaperView, coordinator _: ()) { view.close() }
}

final class PaperView: UIView, UITextViewDelegate, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIScribbleInteractionDelegate {
    private let ink: InkBook
    private(set) var surface: Surface?
    private let scroll = UIScrollView()
    private let rules = RuleView()
    private let words = UITextView()
    private let hint = UILabel()
    private let canvas = InkCanvas()
    let placed: ItemLayer
    private let pen = PenGesture()
    /// Without this a touch was too short to begin.
    private var hasBegun = false
    private var look: WritingPaper.Look?
    private var laidOut = CGSize.zero
    private var saving: Task<Void, Never>?
    private var unsaved = false
    /// Where each paper was left.
    private var offsets: [String: CGFloat] = [:]
    private var keyboard: CGFloat = 0
    /// The old paper fades when another one is shown. A page that turns over needs no fading.
    var fades = true
    var save: (String, String) -> Void = { _, _ in }
    var onSign: () -> Void = {}

    /// With a finger that draws, two fingers move the paper.
    var fingerDraws = false {
        didSet {
            scroll.panGestureRecognizer.minimumNumberOfTouches = fingerDraws ? 2 : 1
            pen.allowedTouchTypes = (fingerDraws ? [UITouch.TouchType.pencil, .direct] : [.pencil]).map { NSNumber(value: $0.rawValue) }
        }
    }

    // Everything is a part of the width, so text and ink keep their places when the margin is resized.
    private var across: CGFloat { max(scroll.bounds.width, 1) }
    private var pitch: CGFloat { across * (look?.pitch ?? 0.078) }

    init(ink: InkBook) {
        self.ink = ink
        placed = ItemLayer(ink: ink)
        super.init(frame: .zero)
        clipsToBounds = true
        scroll.alwaysBounceVertical = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = self
        // A page turn is a sideways movement. The paper only knows up and down.
        scroll.isDirectionalLockEnabled = true
        addSubview(scroll)
        scroll.addSubview(rules)
        words.isScrollEnabled = false
        words.backgroundColor = .clear
        words.textContainer.lineFragmentPadding = 0
        words.delegate = self
        words.accessibilityIdentifier = "margin-text"
        words.accessibilityLabel = String(localized: "Typed text")
        // The Pencil writes ink here. Scribble would turn it into letters.
        words.addInteraction(UIScribbleInteraction(delegate: self))
        scroll.addSubview(words)
        hint.numberOfLines = 2
        hint.isAccessibilityElement = false
        scroll.addSubview(hint)
        canvas.owner = self
        placed.scroll = scroll
        placed.onTyping = { [weak self] in
            self?.measure()
            self?.showCaret()
        }
        scroll.addSubview(placed)
        scroll.addSubview(canvas)
        scroll.addSubview(placed.frameView)
        pen.addTarget(self, action: #selector(drew))
        pen.delegate = self
        scroll.addGestureRecognizer(pen)
        fingerDraws = false
        ink.papers.add(self)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardMoved), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(leaving), name: UIApplication.willResignActiveNotification, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: What it shows

    private var id: String? { if case .sheet(let id) = surface { id } else { nil } }

    func show(id new: String, text: String, hint hintText: String, look: WritingPaper.Look) {
        let isOther = id != new
        if isOther {
            close()
            if fades, surface != nil, window != nil, let old = scroll.snapshotView(afterScreenUpdates: false) {
                // The old paper fades while the page goes over, so nothing blinks.
                old.frame = scroll.frame
                old.isUserInteractionEnabled = false
                addSubview(old)
                UIView.animate(withDuration: 0.22) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
            }
            surface = .sheet(new)
        }
        if isOther || self.look != look {
            self.look = look
            rules.look = look
            canvas.night = look.night
            words.tintColor = look.text
            words.keyboardAppearance = look.night ? .dark : .light
            hint.textColor = look.hint
            laidOut = .zero
        }
        hint.text = hintText
        // While someone types, what they see is newer than what is stored.
        if isOther || (!words.isFirstResponder && !unsaved && words.text != text) {
            words.text = text
            laidOut = .zero
        }
        guard laidOut == .zero else { return }
        setNeedsLayout()
        layoutIfNeeded()
        if isOther { scroll.contentOffset.y = min(offsets[new] ?? 0, max(scroll.contentSize.height - scroll.bounds.height, 0)) }
        canvas.setNeedsDisplay()
    }

    /// Nothing that was begun on this paper may be lost.
    func close() {
        if ink.isWriting, pen.state == .began || pen.state == .changed { ink.end() }
        if words.isFirstResponder { words.resignFirstResponder() }
        placed.finish()
        store()
        if let id { offsets[id] = scroll.contentOffset.y }
    }

    @objc private func leaving() { store() }

    private func store() {
        saving?.cancel()
        guard unsaved, let id else { return }
        unsaved = false
        save(id, words.text)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, bounds.width > 1, bounds.height > 1 else { return }
        // The same place of the paper stays at the top when its width changes.
        let top = scroll.contentOffset.y / across
        laidOut = bounds.size
        scroll.frame = bounds
        rules.pitch = pitch
        restyle()
        placed.show(id, across: across, night: look?.night == true)
        measure()
        scroll.contentOffset.y = min(max(top * across, 0), max(scroll.contentSize.height - bounds.height, 0))
        follow()
        canvas.setNeedsDisplay()
    }

    /// The paper is as long as what is on it, and there is always room for more below.
    private func measure() {
        let inset = across * WritingPaper.Look.inset
        words.textContainerInset = UIEdgeInsets(top: pitch, left: inset, bottom: pitch, right: inset)
        let typed = words.text.isEmpty ? 0 : words.sizeThatFits(CGSize(width: across, height: .greatestFiniteMagnitude)).height
        let drawn = (surface.map { ink.lines(on: $0).map(\.box.maxY).max() ?? 0 } ?? 0) * across
        let put = (id.map { ink.items(on: $0).map(\.bottom).max() ?? 0 } ?? 0) * across
        let length = look?.length(used: max(typed, drawn, put) / across, seen: scroll.bounds.height / across) ?? 0
        let height = max(length * across, scroll.bounds.height).rounded(.up)
        words.frame = CGRect(x: 0, y: 0, width: across, height: height)
        placed.frame = words.frame
        hint.isHidden = !words.text.isEmpty || drawn > 0 || put > 0
        let size = hint.sizeThatFits(CGSize(width: across - 2 * inset, height: 200))
        hint.frame = CGRect(x: inset, y: 2 * pitch - hint.font.lineHeight, width: across - 2 * inset, height: size.height)
        if scroll.contentSize.height != height || scroll.contentSize.width != across { scroll.contentSize = CGSize(width: across, height: height) }
    }

    private func follow() {
        let view = CGRect(origin: CGPoint(x: 0, y: scroll.contentOffset.y), size: scroll.bounds.size)
        if canvas.frame != view { canvas.frame = view }
        rules.frame = CGRect(x: 0, y: ((max(view.minY, 0) / pitch).rounded(.down) - 1) * pitch, width: view.width, height: view.height + 3 * pitch)
        rules.isAtTop = view.minY < pitch
    }

    func scrollViewDidScroll(_: UIScrollView) {
        follow()
        canvas.setNeedsDisplay()
    }

    /// How far a paper is scrolled, or was when it was left.
    func top(of id: String) -> CGFloat { id == self.id ? scroll.contentOffset.y : offsets[id] ?? 0 }
    var isTyping: Bool { typing != nil }
    /// For a gesture that comes before scrolling.
    var scrolling: UIPanGestureRecognizer { scroll.panGestureRecognizer }

    // MARK: Placed items

    func itemsChanged() {
        guard laidOut != .zero else { return }
        placed.refresh()
        measure()
    }
    func finishItems() { placed.finish() }
    var typedItem: SheetItem? { placed.typedItem }
    /// The middle of what can be seen, as a part of the width.
    var middle: Double { (scroll.contentOffset.y + max(scroll.bounds.height - keyboard, 0) * 0.4) / across }

    // MARK: Ink

    /// `area` in parts of the width, or everything.
    func inkChanged(_ area: CGRect?) {
        if let area {
            canvas.setNeedsDisplay(CGRect(x: area.minX * across, y: area.minY * across - canvas.frame.minY, width: area.width * across, height: area.height * across).insetBy(dx: -3, dy: -3))
        } else {
            canvas.setNeedsDisplay()
        }
        if !ink.isWriting, laidOut != .zero { measure() }
        if !hint.isHidden, ink.isWriting { hint.isHidden = true }
    }

    fileprivate func paint(_ rect: CGRect, in context: CGContext) {
        guard let surface else { return }
        let top = canvas.frame.minY, night = look?.night == true
        let seen = CGRect(x: rect.minX / across, y: (rect.minY + top) / across, width: rect.width / across, height: rect.height / across)
        let lines = ink.shown(on: surface).filter { $0.box.insetBy(dx: -$0.width - 0.001, dy: -$0.width - 0.001).intersects(seen) }
        let place = { [across] (x: Double, y: Double) in CGPoint(x: x * across, y: y * across - top) }
        InkPainter.paint(lines, across: across, onNight: night, in: context, place: place)
        let picked = ink.picked.flatMap { $0.surface == surface ? $0.box.offsetBy(dx: $0.by.dx, dy: $0.by.dy) : nil }
        InkPainter.paintSelection(
            loop: ink.loop(on: surface)?.map { place($0[0], $0[1]) },
            frame: picked.map { CGRect(x: $0.minX * across, y: $0.minY * across - top, width: $0.width * across, height: $0.height * across) }, onNight: night, in: context
        )
    }

    @objc private func drew(_ pen: PenGesture) {
        let points = pen.fresh.map { [min(max($0.point.x / across, 0), 1), max($0.point.y / across, 0), $0.pressure] }
        func begin() {
            guard let surface else { return }
            ink.pencilArrived()
            // The hand rests on the paper while the Pencil writes.
            scroll.panGestureRecognizer.isEnabled = false
            ink.begin(on: surface, points)
            onSign()
        }
        switch pen.state {
        case .began:
            hasBegun = true
            begin()
        case .changed: ink.extend(points)
        case .ended:
            // A tap so short that it never began: a dot.
            if !hasBegun { begin() }
            hasBegun = false
            ink.end()
            scroll.panGestureRecognizer.isEnabled = true
        default:
            hasBegun = false
            ink.cancel()
            scroll.panGestureRecognizer.isEnabled = true
        }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The Pencil may also move and turn what is chosen.
        if gesture === pen, placed.owns(touch) { return false }
        // A hand on this paper must not end a stroke on the page.
        return gesture !== pen || pen.state != .possible || !ink.isWriting
    }
    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { fingerDraws && other === scroll.panGestureRecognizer }
    /// A finger waits a moment for a second one before it writes. A tap must not start typing in that moment.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { gesture === pen && fingerDraws && other is UITapGestureRecognizer }
    func scribbleInteraction(_: UIScribbleInteraction, shouldBeginAt _: CGPoint) -> Bool { false }

    // MARK: Typing

    func textViewDidBeginEditing(_: UITextView) { onSign() }

    func textViewDidChange(_: UITextView) {
        unsaved = true
        // Not in the middle of composing a letter.
        if words.markedTextRange == nil { restyle() }
        measure()
        showCaret()
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.store() }
        }
    }
    func textViewDidEndEditing(_: UITextView) { store() }

    /// Each paragraph runs in its own direction. Lines are as high as the rules, so typed words stand on them.
    private func restyle() {
        let size = across * (look?.letters ?? 0.046), face = Face.named(look?.byHand == true ? "hand" : "book", size), color = look?.text ?? .label
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft, all = words.text as NSString
        face.style(words.textStorage, color: color, line: pitch, rtlHint: rtl)
        let caret = min(words.selectedRange.location, all.length)
        words.typingAttributes = face.attributes(all.substring(with: all.paragraphRange(for: NSRange(location: caret, length: 0))), color: color, line: pitch, rtlHint: rtl)
        hint.font = face.font
        hint.textAlignment = effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
    }

    @objc private func keyboardMoved(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window else { return }
        let mine = convert(bounds, to: window)
        keyboard = typing != nil ? max(0, mine.maxY - window.convert(frame, from: nil).minY) : 0
        scroll.contentInset.bottom = keyboard
        scroll.verticalScrollIndicatorInsets.bottom = keyboard
        if keyboard > 0 { showCaret() }
    }

    private var typing: UITextView? { words.isFirstResponder ? words : placed.typing }

    private func showCaret() {
        guard let typing, let at = typing.selectedTextRange?.end else { return }
        let caret = typing.convert(typing.caretRect(for: at), to: scroll)
        guard caret.minY.isFinite else { return }
        let low = scroll.contentOffset.y, high = low + scroll.bounds.height - keyboard
        if caret.maxY + pitch > high { scroll.setContentOffset(CGPoint(x: 0, y: caret.maxY + pitch - scroll.bounds.height + keyboard), animated: false) }
        if caret.minY < low { scroll.setContentOffset(CGPoint(x: 0, y: max(caret.minY - pitch, 0)), animated: false) }
    }
}

/// Only as large as what can be seen, however long the paper is.
private final class InkCanvas: UIView {
    weak var owner: PaperView?
    var night = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        owner?.paint(rect, in: context)
    }
}

final class RuleView: UIView {
    var look: WritingPaper.Look? { didSet { if look != oldValue { setNeedsDisplay() } } }
    var pitch: CGFloat = 30 { didSet { if pitch != oldValue { setNeedsDisplay() } } }
    /// The first two lines are left out at the head of the paper.
    var isAtTop = true { didSet { if isAtTop != oldValue { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_: CGRect) {
        guard let look, let context = UIGraphicsGetCurrentContext() else { return }
        // The view starts one line above the paper when the paper is at its top.
        Self.paint(look, from: isAtTop ? 3 * pitch : 0, to: bounds.height, width: bounds.width, pitch: pitch, in: context)
    }

    /// Also for small pictures of pages and for PDF.
    static func paint(_ look: WritingPaper.Look, from top: CGFloat, to end: CGFloat, width: CGFloat, pitch: CGFloat, in context: CGContext) {
        guard look.style != .plain, pitch > 0 else { return }
        context.setFillColor(look.rule.cgColor)
        // Thinner where the whole paper is small.
        let thick = min(1, max(width / 500, 0.35)), dots = (12 / look.scale).rounded()
        var y = top
        while y < end {
            if look.style == .ruled {
                context.fill(CGRect(x: width * 0.05, y: y - thick / 2, width: width * 0.9, height: thick))
            } else {
                for i in 0 ... Int(dots) {
                    let x = width * (0.05 + 0.9 * Double(i) / dots), r = 1.1 * thick
                    context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                }
            }
            y += pitch
        }
    }
}
