import FolioCore
import ImageIO
import SwiftUI
import UIKit

/// Text boxes, pictures and stickers of one paper, under its ink. Every place is a part of the paper's width.
final class ItemLayer: UIView, UIGestureRecognizerDelegate {
    private let ink: InkBook
    private var views: [String: ItemView] = [:]
    let frameView = ItemFrame()
    /// Only in advanced mode, and only while no pen is in the hand. Otherwise the items are just there.
    var isActive = false { didSet { if isActive != oldValue { refresh() } } }
    private var sheet: String?
    private var across: CGFloat = 1
    private var night = false
    /// The caret or the size of a box moved.
    var onTyping: () -> Void = {}
    weak var scroll: UIScrollView? {
        didSet {
            // A handle turns or sizes the item. The paper under it stays.
            for handle in [frameView.resize, frameView.turn] { for gesture in handle.gestureRecognizers ?? [] { scroll?.panGestureRecognizer.require(toFail: gesture) } }
        }
    }

    init(ink: InkBook) {
        self.ink = ink
        super.init(frame: .zero)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedPaper))
        tap.delegate = self
        addGestureRecognizer(tap)
        frameView.resize.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resized)))
        frameView.turn.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(turned)))
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var chosen: ItemView? { ink.chosen.flatMap { views[$0] } }
    var typing: UITextView? { views.values.first { $0.words.isFirstResponder }?.words }

    var typedItem: SheetItem? { views.values.first { $0.words.isFirstResponder }?.typed }

    func show(_ sheet: String?, across: CGFloat, night: Bool) {
        if sheet != self.sheet {
            finish()
            for view in views.values { view.removeFromSuperview() }
            views = [:]
        }
        (self.sheet, self.across, self.night) = (sheet, across, night)
        refresh()
    }

    func refresh() {
        let items = sheet.map(ink.items(on:)) ?? []
        for (id, view) in views where !items.contains(where: { $0.id == id }) {
            view.removeFromSuperview()
            views[id] = nil
        }
        for item in items where SheetItem.Kind(rawValue: item.kind) != nil {
            let view = views[item.id] ?? make(item)
            view.isChosen = isActive && ink.chosen == item.id
            view.canEdit = isActive
            view.show(item, across: across, night: night, picture: ink.picture)
            bringSubviewToFront(view)
        }
        frameSelection()
    }

    private func make(_ item: SheetItem) -> ItemView {
        let view = ItemView(id: item.id)
        views[item.id] = view
        addSubview(view)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        view.move.addTarget(self, action: #selector(moved))
        view.addGestureRecognizer(view.move)
        // A chosen item is moved, not the paper under it.
        scroll?.panGestureRecognizer.require(toFail: view.move)
        view.onType = { [weak self, weak view] in
            guard let self, let view, let item = view.typed else { return }
            ink.hold(item)
            onTyping()
        }
        view.onCaret = { [weak self] in
            self?.frameSelection()
            self?.onTyping()
        }
        view.onEnd = { [weak self, weak view] before in
            guard let self, let view else { return }
            ink.finishTyping(view.typed, from: before)
        }
        view.act = { [weak self] in self?.act($0, on: item.id) }
        return view
    }

    private func frameSelection() {
        guard isActive, let view = chosen else { return frameView.isHidden = true }
        frameView.isHidden = false
        frameView.show(view, turnBelow: view.center.y - view.bounds.height / 2 < 48)
    }

    func finish() { for view in views.values where view.words.isFirstResponder { view.words.resignFirstResponder() } }
    func type(in id: String) { views[id]?.startTyping() }

    // MARK: Touch

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isActive else { return nil }
        let hit = super.hitTest(point, with: event)
        // The first touch beside a chosen item only lets go of it.
        return hit === self && ink.chosen == nil ? nil : hit
    }
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { touch.view === self }
    func owns(_ touch: UITouch) -> Bool {
        guard isActive, let view = touch.view else { return false }
        return view.isDescendant(of: frameView) || chosen.map(view.isDescendant(of:)) ?? false
    }

    @objc private func tappedPaper() {
        finish()
        ink.chosen = nil
    }
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let view = tap.view as? ItemView else { return }
        if ink.chosen == view.id { view.startTyping() } else {
            finish()
            ink.chosen = view.id
        }
    }

    @objc private func moved(_ pan: UIPanGestureRecognizer) {
        guard let view = pan.view as? ItemView, let item = ink.item(view.id) else { return }
        let by = pan.translation(in: self)
        let x = min(max(item.x + by.x / across, 0), 1), y = max(item.y + by.y / across, 0)
        switch pan.state {
        case .began, .changed: view.center = CGPoint(x: x * across, y: y * across + view.lowered)
        case .ended: ink.change(view.id) { ($0.x, $0.y) = (x, y) }
        default: refresh()
        }
        frameSelection()
    }

    @objc private func resized(_ pan: UIPanGestureRecognizer) {
        guard let view = chosen, var item = ink.item(view.id) else { return }
        let to = pan.location(in: self), dx = to.x - view.center.x, dy = to.y - view.center.y, a = item.rotation * .pi / 180
        if item.kind == SheetItem.Kind.text.rawValue {
            // The words flow again in the new width. Their size has buttons of its own.
            item.w = min(max(2 * abs(dx * cos(a) + dy * sin(a)) / across, 0.12), 1)
        } else {
            let scale = hypot(dx, dy) * 2 / across / max(hypot(item.w, item.h), 0.001)
            item = item.scaled(scale)
        }
        view.show(item, across: across, night: night, picture: ink.picture)
        finish(pan, item)
    }

    @objc private func turned(_ pan: UIPanGestureRecognizer) {
        guard let view = chosen, var item = ink.item(view.id) else { return }
        let to = pan.location(in: self)
        var degrees = atan2(to.y - view.center.y, to.x - view.center.x) * 180 / .pi + (frameView.turnsBelow ? -90 : 90)
        // Straight is easy to find again.
        let straight = (degrees / 90).rounded() * 90
        if abs(degrees - straight) < 5 { degrees = straight }
        item.rotation = (degrees.truncatingRemainder(dividingBy: 360) * 10).rounded() / 10
        view.show(item, across: across, night: night, picture: ink.picture)
        finish(pan, item)
    }

    private func finish(_ pan: UIPanGestureRecognizer, _ item: SheetItem) {
        switch pan.state {
        case .ended:
            let height = views[item.id].map { $0.bounds.height / across } ?? item.h
            ink.change(item.id) {
                $0 = item
                if item.kind == SheetItem.Kind.text.rawValue { $0.keepTop(height: height) }
            }
        case .cancelled, .failed: refresh()
        default: frameSelection()
        }
    }

    // MARK: Without touch

    enum Act: CaseIterable {
        case edit, up, down, left, right, larger, smaller, turn, delete
        var name: String {
            switch self {
            case .edit: String(localized: "Edit the words")
            case .up: String(localized: "Move up")
            case .down: String(localized: "Move down")
            case .left: String(localized: "Move left")
            case .right: String(localized: "Move right")
            case .larger: String(localized: "Larger")
            case .smaller: String(localized: "Smaller")
            case .turn: String(localized: "Turn")
            case .delete: String(localized: "Delete")
            }
        }
    }

    private func act(_ act: Act, on id: String) {
        guard isActive else { return }
        ink.chosen = id
        switch act {
        case .edit: views[id]?.startTyping()
        case .up: ink.change(id) { $0.y = max($0.y - 0.05, 0) }
        case .down: ink.change(id) { $0.y += 0.05 }
        case .left: ink.change(id) { $0.x = max($0.x - 0.05, 0) }
        case .right: ink.change(id) { $0.x = min($0.x + 0.05, 1) }
        case .larger: ink.change(id) { $0 = $0.enlarged(1.2) }
        case .smaller: ink.change(id) { $0 = $0.enlarged(1 / 1.2) }
        case .turn: ink.change(id) { $0.rotation = ($0.rotation + 15).truncatingRemainder(dividingBy: 360) }
        case .delete: ink.deleteChosen()
        }
    }
}

extension SheetItem {
    /// A picture or a sticker, with its shape kept.
    func scaled(_ by: Double) -> SheetItem {
        var out = self
        let by = min(max(by, 0.05 / max(min(w, h), 0.001)), 1.2 / max(w, h, 0.001))
        out.w = w * by
        out.h = h * by
        return out
    }
    func enlarged(_ by: Double) -> SheetItem {
        guard kind == Kind.text.rawValue else { return scaled(by) }
        var out = self
        out.size = min(max((size ?? 0.05) * by, 0.025), 0.25)
        return out
    }
    /// A box grows downwards, like writing.
    mutating func keepTop(height: Double) {
        let grown = (height - h) / 2, a = rotation * .pi / 180
        x -= grown * sin(a)
        y += grown * cos(a)
        h = height
    }
}

final class ItemView: UIView, UITextViewDelegate, UIScribbleInteractionDelegate {
    let id: String
    let words = UITextView()
    let move = UIPanGestureRecognizer()
    private let image = UIImageView()
    private let emoji = UILabel()
    private var item: SheetItem?
    private var before: SheetItem?
    private var across: CGFloat = 1
    private var night = false
    private var shownPicture: String?
    private var saving: Task<Void, Never>?
    /// The font here may need more room than the one the box was made with. The top stays where it was.
    private(set) var lowered: CGFloat = 0
    var onType: () -> Void = {}
    var onCaret: () -> Void = {}
    var onEnd: (SheetItem) -> Void = { _ in }
    var act: (ItemLayer.Act) -> Void = { _ in }
    var isChosen = false { didSet { move.isEnabled = isChosen } }
    var canEdit = false

    init(id: String) {
        self.id = id
        super.init(frame: .zero)
        move.isEnabled = false
        words.isScrollEnabled = false
        words.backgroundColor = .clear
        words.textContainer.lineFragmentPadding = 0
        words.isUserInteractionEnabled = false
        // The item speaks for them, except while they are typed.
        words.accessibilityElementsHidden = true
        words.delegate = self
        words.accessibilityIdentifier = "item-words"
        words.addInteraction(UIScribbleInteraction(delegate: self))
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.layer.cornerRadius = 3
        image.tintColor = .gray
        emoji.textAlignment = .center
        emoji.adjustsFontSizeToFitWidth = true
        for view in [image, emoji, words] { view.autoresizingMask = [.flexibleWidth, .flexibleHeight] }
        addSubview(image)
        addSubview(emoji)
        isAccessibilityElement = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// As it stands in the box now.
    var typed: SheetItem? {
        guard var item else { return nil }
        item.text = words.text
        item.keepTop(height: bounds.height / across)
        return item
    }

    func show(_ new: SheetItem, across: CGFloat, night: Bool, picture: (SheetAsset) -> URL?) {
        let kind = SheetItem.Kind(rawValue: new.kind)
        item = new
        (self.across, self.night) = (across, night)
        image.isHidden = kind != .image && !isFlag(new)
        emoji.isHidden = kind != .sticker || isFlag(new)
        if kind == .text, words.superview == nil { addSubview(words) }
        transform = .identity
        let width = new.w * across
        var height = new.h * across
        if kind == .text {
            if !words.isFirstResponder, words.text != new.text { words.text = new.text ?? "" }
            style()
            height = words.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        }
        lowered = (height - new.h * across) / 2
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        center = CGPoint(x: new.x * across, y: new.y * across + lowered)
        for view in [image, emoji, words] { view.frame = bounds }
        transform = CGAffineTransform(rotationAngle: new.rotation * .pi / 180)
        if kind == .sticker {
            emoji.text = new.text
            emoji.font = .systemFont(ofSize: height * 0.82)
            if isFlag(new) { image.image = UIImage(named: "iran-flag-4x3.png") }
        }
        if kind == .image, let asset = new.asset { load(asset, picture(asset)) }
        describe(kind)
    }

    /// The emoji shows a flag that is not used in Folio.
    private func isFlag(_ item: SheetItem) -> Bool { item.kind == SheetItem.Kind.sticker.rawValue && item.text == "🇮🇷" }

    private func load(_ asset: SheetAsset, _ url: URL?) {
        guard shownPicture != asset.sha256 else { return }
        shownPicture = asset.sha256
        image.contentMode = .center
        image.image = UIImage(systemName: "photo")
        guard let url else { return }
        Task { [weak self] in
            guard let found = await PictureCache.shared.image(asset.sha256, url), let self, shownPicture == asset.sha256 else { return }
            image.contentMode = .scaleAspectFill
            image.image = found
        }
    }

    private func style() {
        guard let item, words.markedTextRange == nil else { return }
        let size = (item.size ?? 0.05) * across, face = Face.named(item.font, size), color = InkPainter.shade(item.color ?? "#254778", night), pad = size * 0.25
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        words.textContainerInset = UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        face.style(words.textStorage, color: color, line: size * 1.65, align: item.align ?? .start, rtlHint: rtl)
        words.typingAttributes = face.attributes(words.text, color: color, line: size * 1.65, align: item.align ?? .start, rtlHint: rtl)
        words.tintColor = color
        words.keyboardAppearance = night ? .dark : .light
    }

    // MARK: Typing

    func startTyping() {
        guard let item, item.kind == SheetItem.Kind.text.rawValue, !words.isFirstResponder else { return }
        before = item
        isAccessibilityElement = false
        words.accessibilityElementsHidden = false
        words.isUserInteractionEnabled = true
        words.becomeFirstResponder()
    }
    func textViewDidChange(_: UITextView) {
        style()
        let height = words.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height
        if abs(height - bounds.height) > 0.5 {
            let grown = height - bounds.height, a = (item?.rotation ?? 0) * .pi / 180
            bounds.size.height = height
            center = CGPoint(x: center.x - grown / 2 * sin(a), y: center.y + grown / 2 * cos(a))
        }
        onCaret()
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.onType() }
        }
    }
    func textViewDidEndEditing(_: UITextView) {
        saving?.cancel()
        words.isUserInteractionEnabled = false
        words.accessibilityElementsHidden = true
        isAccessibilityElement = true
        guard let before else { return }
        self.before = nil
        onEnd(before)
    }
    func scribbleInteraction(_: UIScribbleInteraction, shouldBeginAt _: CGPoint) -> Bool { false }

    // MARK: VoiceOver

    private func describe(_ kind: SheetItem.Kind?) {
        switch kind {
        case .text: (accessibilityLabel, accessibilityValue, accessibilityIdentifier) = (String(localized: "Text box"), item?.text, "item-text")
        case .image: (accessibilityLabel, accessibilityValue, accessibilityIdentifier) = (String(localized: "Picture"), nil, "item-image")
        default: (accessibilityLabel, accessibilityValue, accessibilityIdentifier) = (String(localized: "Sticker"), isFlag(item!) ? String(localized: "Lion and Sun flag") : item?.text, "item-sticker")
        }
        accessibilityTraits = isChosen ? [.selected] : []
        accessibilityCustomActions = canEdit ? ItemLayer.Act.allCases.filter { kind == .text || $0 != .edit }.map { act in
            UIAccessibilityCustomAction(name: act.name) { [weak self] _ in
                self?.act(act)
                return true
            }
        } : nil
    }
}

/// The frame of the chosen item, over the ink, with a handle for its size and one for its turn.
final class ItemFrame: UIView {
    let resize = UIImageView(image: UIImage(systemName: "arrow.up.left.and.arrow.down.right.circle.fill"))
    let turn = UIImageView(image: UIImage(systemName: "arrow.clockwise.circle.fill"))
    private(set) var turnsBelow = false
    private let line = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isHidden = true
        line.fillColor = nil
        line.lineWidth = 1.5
        line.lineDashPattern = [6, 4]
        layer.addSublayer(line)
        for (view, id, label) in [(resize, "item-resize", String(localized: "Resize")), (turn, "item-turn", String(localized: "Turn"))] {
            view.isUserInteractionEnabled = true
            view.contentMode = .center
            view.preferredSymbolConfiguration = .init(pointSize: 24)
            view.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
            view.isAccessibilityElement = true
            view.accessibilityIdentifier = id
            view.accessibilityLabel = label
            addSubview(view)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ item: UIView, turnBelow: Bool) {
        turnsBelow = turnBelow
        transform = .identity
        bounds = item.bounds.insetBy(dx: -5, dy: -5)
        center = item.center
        transform = item.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.path = UIBezierPath(rect: bounds).cgPath
        line.strokeColor = UIColor(Palette.brass).cgColor
        CATransaction.commit()
        for view in [resize, turn] { view.tintColor = UIColor(Palette.brass) }
        resize.center = CGPoint(x: bounds.maxX, y: bounds.maxY)
        turn.center = CGPoint(x: bounds.midX, y: turnBelow ? bounds.maxY + 26 : bounds.minY - 26)
    }

    /// Only the handles are touched here, also where they stand outside the frame.
    override func hitTest(_ point: CGPoint, with _: UIEvent?) -> UIView? {
        isHidden ? nil : [resize, turn].first { $0.frame.contains(point) }
    }
}

/// Pictures that were opened, so turning a page back does not read them again.
actor PictureCache {
    static let shared = PictureCache()
    private let kept = NSCache<NSString, UIImage>()
    init() { kept.totalCostLimit = 120 << 20 }

    func image(_ name: String, _ url: URL) -> UIImage? {
        if let found = kept.object(forKey: name as NSString) { return found }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              // A picture from a backup was not made by Folio's own code.
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let w = facts[kCGImagePropertyPixelWidth] as? Int,
              let h = facts[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= 50_000_000 / h,
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: picture)
        kept.setObject(image, forKey: name as NSString, cost: picture.bytesPerRow * picture.height)
        return image
    }
}
