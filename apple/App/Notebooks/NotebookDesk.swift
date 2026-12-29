import FolioCore
import Metal
import SwiftUI
import UIKit

/// One page of a notebook, as large as there is room for, and the turn to the next one.
struct NotebookDesk: UIViewRepresentable {
    struct State: Equatable {
        var page: NotebookPage
        var direction: Direction
        var look: WritingPaper.Look
        var hint: String
        var paper: UIColor
        var desk: UIColor
        var line: UIColor
        var fingerDraws: Bool
        /// Items can be moved: advanced mode, and no pen in the hand.
        var movesItems: Bool
    }

    let open: OpenNotebook
    let shelf: NotebookShelf
    let state: State

    func makeUIView(context _: Context) -> NotebookDeskView { NotebookDeskView(open: open, shelf: shelf) }
    func updateUIView(_ view: NotebookDeskView, context _: Context) { view.update(state) }
    static func dismantleUIView(_ view: NotebookDeskView, coordinator _: ()) { view.paper.close() }

    /// Where the page lies in this much room.
    nonisolated static func place(in room: CGSize) -> CGRect {
        let gap = room.width > 600 ? 18.0 : 0
        let width = min(room.width - 2 * gap, 860), height = min(room.height - gap, width * 2.0.squareRoot())
        return CGRect(x: ((room.width - width) / 2).rounded(), y: gap, width: max(width, 1), height: max(height, 1))
    }
}

final class NotebookDeskView: UIView, UIGestureRecognizerDelegate {
    private let open: OpenNotebook
    private let shelf: NotebookShelf
    let paper: PaperView
    private let shadow = UIView()
    private let sheet = PageTurnView()
    private let pan = UIPanGestureRecognizer()
    private var state: NotebookDesk.State?
    private var drag: Drag?
    /// For the pictures of a turn that starts at once.
    private var pictures: [String: UIImage] = [:]
    private var reading: Task<Void, Never>?

    /// A finger that holds the page. The same rules as in PdfReader.
    private struct Drag {
        var forward: Bool
        var to: String
        var start: Double
        var gain: Double
        var lean: Double
        var moved: Double
    }

    init(open: OpenNotebook, shelf: NotebookShelf) {
        self.open = open
        self.shelf = shelf
        paper = PaperView(ink: open.ink)
        super.init(frame: .zero)
        clipsToBounds = true
        shadow.layer.shadowOpacity = 0.16
        shadow.layer.shadowRadius = 9
        shadow.layer.shadowOffset = CGSize(width: 0, height: 3)
        shadow.isUserInteractionEnabled = false
        addSubview(shadow)
        addSubview(paper)
        if let sheet { addSubview(sheet) }
        paper.save = { [weak shelf] id, text in shelf?.change(page: id) { $0.text = text } }
        pan.addTarget(self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        paper.scrolling.require(toFail: pan)
        open.desk = self
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let place = NotebookDesk.place(in: bounds.size)
        if sheet?.frame != bounds {
            sheet?.finish(fade: false)
            sheet?.frame = bounds
        }
        guard paper.frame != place else { return }
        paper.frame = place
        shadow.frame = place
        shadow.layer.shadowPath = UIBezierPath(rect: shadow.bounds).cgPath
    }

    func update(_ new: NotebookDesk.State) {
        guard new != state else { return }
        let isOther = new.page.id != state?.page.id
        state = new
        if isOther, let sheet, sheet.isTurning, drag == nil { sheet.covered { [weak self] in self?.apply() } } else { apply() }
        if isOther { read() }
    }

    /// Always the newest state, also when a turn asked for it a moment ago.
    private func apply() {
        guard let state else { return }
        backgroundColor = state.desk
        paper.backgroundColor = state.paper
        shadow.backgroundColor = state.paper
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.borderColor = state.line.cgColor
        shadow.layer.borderWidth = state.look.night ? 1 : 0
        sheet?.desk = state.desk
        sheet?.paper = state.paper
        sheet?.isRTL = isRTL
        paper.semanticContentAttribute = isRTL ? .forceRightToLeft : .forceLeftToRight
        paper.show(id: state.page.id, text: state.page.text, hint: state.hint, look: state.look)
        paper.fades = true
        paper.fingerDraws = state.fingerDraws
        paper.placed.isActive = state.movesItems
    }

    private var isRTL: Bool { state?.direction == .rtl }

    private func read() {
        reading?.cancel()
        reading = Task { [weak self, open] in
            let near = [self?.shelf.page(open.pageId), open.neighbour(forward: true), open.neighbour(forward: false)].compactMap { $0 }
            let found = await PagePainter.pictures(of: near.flatMap { open.ink.items(on: $0.id) }, from: open.ink.picture)
            if !Task.isCancelled { self?.pictures = found }
        }
    }

    // MARK: Turning

    private var style: TurnStyle {
        let wanted = Preferences.shared.turnStyle
        #if DEBUG
        if wanted == .curl, ProcessInfo.processInfo.environment["FOLIO_TEST_REDUCE_MOTION"] != nil { return .fade }
        #endif
        if wanted == .curl { return UIAccessibility.isReduceMotionEnabled || sheet?.isReady != true ? .fade : .curl }
        return wanted
    }

    /// What a page looks like now, for the sheet that turns.
    private func picture(_ id: String) -> MTLTexture? {
        guard let state, let page = shelf.page(id), let device = sheet?.device else { return nil }
        let size = paper.bounds.size, scale = min(traitCollection.displayScale, 2400 / max(size.width, size.height, 1))
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.setFillColor(state.paper.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: scale, y: -scale)
        var look = state.look
        look.style = page.paper
        let painter = PagePainter(look: look, isRTL: isRTL, pictures: pictures), content = open.content(page)
        let top = min(paper.top(of: id), max(painter.length(content) * size.width - size.height, 0))
        painter.paint(content, width: size.width, top: max(top, 0), height: size.height, in: context)
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        shape.usage = .shaderRead
        guard let data = context.data, let texture = device.makeTexture(descriptor: shape) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        return texture
    }

    private func scene(to page: String, forward: Bool) -> PageTurnView.Scene? {
        let from = forward ? open.pageId : page, to = forward ? page : open.pageId
        guard paper.frame.width > 1, let front = picture(from), let ahead = picture(to) else { return nil }
        let place = paper.frame
        let frame = BookFrame(hinge: isRTL ? place.maxX : place.minX, middle: place.midY, ahead: place.size)
        return PageTurnView.Scene(
            from: Opening(at: 0, count: 2, twoUp: false), to: Opening(at: 1, count: 2, twoUp: false), fromFrame: frame, toFrame: frame, twoUp: false, sheet: place.size, front: front, ahead: ahead
        )
    }

    func turn(to page: String, forward: Bool) {
        drag = nil
        // What is being typed belongs to the page that goes away, and to its picture.
        paper.close()
        let style = style
        sheet?.finish(fade: false, keep: style == .curl)
        paper.fades = style == .fade
        guard style == .curl, let sheet, let scene = scene(to: page, forward: forward) else {
            sheet?.finish(fade: false)
            return commit(page, forward: forward, seconds: 0.3)
        }
        let width = Double(scene.sheet.width), seconds = 0.72
        sheet.begin(scene, edge: forward ? width : -width, grab: Double(scene.sheet.height) * 0.85, slant: 0.32)
        sheet.glide(to: forward ? -width : width, speed: 0, seconds: seconds, landing: 0.7) {}
        commit(page, forward: forward, seconds: seconds)
    }

    private func commit(_ page: String, forward: Bool, seconds: Double) {
        open.move(to: page)
        Sound.shared.turnPage(seconds: seconds, leftward: forward != isRTL)
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let sheet else { return }
        let way = isRTL ? -1.0 : 1.0
        let moved = pan.translation(in: self), speed = Double(pan.velocity(in: self).x) * way
        switch pan.state {
        case .began:
            let forward = speed == 0 ? Double(moved.x) * way < 0 : speed < 0
            guard let next = open.neighbour(forward: forward) else { return }
            if style != .curl { return turn(to: next.id, forward: forward) }
            paper.close()
            sheet.finish(fade: false, keep: true)
            guard let scene = scene(to: next.id, forward: forward) else { return sheet.finish(fade: false) }
            let width = Double(scene.sheet.width), height = Double(scene.sheet.height), at = pan.location(in: self)
            let finger = (Double(at.x) - Double(scene.fromFrame.hinge)) * way, room = forward ? finger + width : width - finger
            let grab = min(max(Double(at.y) - Double(scene.fromFrame.middle) + height / 2, 0), height)
            let new = Drag(forward: forward, to: next.id, start: forward ? width : -width, gain: min(max(2 * width / max(room, 1), 1), 1.7), lean: (grab / height * 2 - 1) * 0.3, moved: CACurrentMediaTime())
            drag = new
            sheet.begin(scene, edge: new.start, grab: grab, slant: new.lean)
        case .changed:
            guard let drag, let scene = sheet.scene else { return }
            let width = Double(scene.sheet.width)
            self.drag?.moved = CACurrentMediaTime()
            let edge = min(max(drag.start + Double(moved.x) * way * drag.gain, -width), width)
            sheet.move(edge: edge, slant: drag.lean - Double(moved.y) / max(width - edge, 0.25 * width) * 0.6)
        case .ended, .cancelled, .failed:
            guard let drag, let scene = sheet.scene else { return }
            self.drag = nil
            let width = Double(scene.sheet.width), edge = sheet.edgeNow
            // UIKit reports the last speed even after the finger has rested.
            let fast = CACurrentMediaTime() - drag.moved > 0.1 ? 0 : speed * drag.gain
            let onward = drag.forward ? -fast : fast, done = abs(edge - drag.start) / (2 * width)
            let commits = pan.state == .ended && (onward > 350 || (done > 0.35 && onward > -350))
            let end = commits == drag.forward ? -width : width
            let seconds = min(max(abs(end - edge) / max(abs(fast), 2 * width / 0.7) * 1.25, 0.2), 0.7)
            sheet.glide(to: end, speed: fast, seconds: seconds, landing: commits ? 0.7 : 0.2) {}
            guard commits else { return }
            paper.fades = false
            commit(drag.to, forward: drag.forward, seconds: seconds)
        default: break
        }
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === pan else { return super.gestureRecognizerShouldBegin(gesture) }
        // A finger that draws or selects words does not turn the page. The buttons always do.
        guard !paper.fingerDraws, !open.ink.isWriting, !paper.isTyping else { return false }
        let speed = pan.velocity(in: self)
        guard abs(speed.x) > abs(speed.y) * 1.2 else { return false }
        return open.neighbour(forward: (speed.x < 0) != isRTL) != nil
    }
    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { !paper.placed.owns(touch) }
}
