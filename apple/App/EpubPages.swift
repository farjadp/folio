import FolioCore
import FolioLibrary
import MetalKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import WebKit

/// Pictures of openings, made on a second page that nobody sees. The turning sheet needs them before the finger does.
@MainActor
final class EpubPictures {
    struct Picture {
        let place: EpubPage.Place
        let image: UIImage
        /// Halves of the opening. With one page there is only `left`.
        let left: MTLTexture?
        let right: MTLTexture?
    }

    let page: EpubPage
    weak var reader: EpubReader?
    var device: MTLDevice?
    private var made: [EpubReader.Spot: Picture] = [:]
    private var making: [EpubReader.Spot: Task<Picture?, Never>] = [:]
    /// The number of the last opening, for chapters entered from behind.
    private var last: [Int: Int] = [:]
    private var chain: Task<Void, Never>?
    private var version = 0
    /// What the hidden page shows now.
    private var worn: (version: Int, look: EpubLook, size: CGSize)?

    init(page: EpubPage) { self.page = page }

    /// The type, the paper or a mark changed.
    func forget() {
        version += 1
        made = [:]
        making = [:]
        last = [:]
    }

    private func known(_ spot: EpubReader.Spot) -> EpubReader.Spot {
        spot.opening < 0 ? last[spot.chapter].map { .init(chapter: spot.chapter, opening: $0) } ?? spot : spot
    }
    func ready(_ spot: EpubReader.Spot) -> Picture? { made[known(spot)] }
    func keep(only near: [EpubReader.Spot]) {
        let near = Set(near.map(known))
        made = made.filter { near.contains($0.key) }
    }

    /// One after another: there is only one hidden page.
    private func queue<T: Sendable>(_ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let before = chain
        let task = Task { @MainActor in
            await before?.value
            return await work()
        }
        chain = Task { _ = await task.value }
        return task
    }

    func picture(_ spot: EpubReader.Spot) async -> Picture? {
        let spot = known(spot)
        if let done = made[spot] { return done }
        if let task = making[spot] { return await task.value }
        let mine = version
        let task: Task<Picture?, Never> = queue { [weak self] in
            guard let self, self.version == mine else { return nil }
            let picture = try? await self.make(spot)
            guard self.version == mine else { return nil }
            self.making[spot] = nil
            guard let picture else { return nil }
            if spot.opening < 0 { self.last[spot.chapter] = picture.place.opening }
            self.made[.init(chapter: spot.chapter, opening: picture.place.opening)] = picture
            return picture
        }
        making[spot] = task
        return await task.value
    }

    func text(of chapter: Int) async -> String? {
        await queue { [page] in try? await page.text(of: chapter) }.value
    }

    private func make(_ spot: EpubReader.Spot) async throws -> Picture {
        guard let reader else { throw EpubPage.Failed() }
        let look = reader.look, size = page.view.bounds.size, mine = version
        if page.chapter != spot.chapter {
            worn = nil
            try await reader.dress(page, spot.chapter, look)
        } else if worn?.version != mine || worn?.look != look || worn?.size != size {
            try await page.restyle(look)
            try await reader.redress(page, spot.chapter)
        }
        worn = (mine, look, size)
        let place = try await page.show(opening: spot.opening < 0 ? page.openings - 1 : spot.opening)
        let image = try await page.view.takeSnapshot(configuration: nil)
        guard let device, let whole = image.cgImage else { return Picture(place: place, image: image, left: nil, right: nil) }
        let halves = await Task.detached(priority: .userInitiated) { Self.textures(whole, look.twoUp, device) }.value
        return Picture(place: place, image: image, left: halves.first ?? nil, right: halves.count > 1 ? halves[1] : nil)
    }

    private nonisolated static func textures(_ image: CGImage, _ twoUp: Bool, _ device: MTLDevice) -> [MTLTexture?] {
        let parts = twoUp ? 2 : 1, w = image.width / parts, h = image.height
        return (0 ..< parts).map { part in
            guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return nil }
            context.draw(image, in: CGRect(x: -part * w, y: 0, width: image.width, height: h))
            let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            shape.usage = .shaderRead
            guard let data = context.data, let texture = device.makeTexture(descriptor: shape) else { return nil }
            texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
            return texture
        }
    }
}

struct EpubPages: UIViewRepresentable {
    let reader: EpubReader
    let theme: Theme
    let settings: EpubSettings.Values
    let singlePage: Bool
    let isSmall: Bool

    func makeUIView(context _: Context) -> EpubPagesView { EpubPagesView(reader: reader) }
    func updateUIView(_ view: EpubPagesView, context _: Context) { view.apply(theme: theme, settings: settings, singlePage: singlePage, isSmall: isSmall) }
}

/// Knows how long the finger lay still, before it moved and before it let go. Measured by the touches themselves,
/// so a busy moment of the app changes nothing.
private final class TurnPan: UIPanGestureRecognizer {
    private var began = 0.0
    private var moved = 0.0
    private(set) var rested = 0.0
    private(set) var held = 0.0
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        began = event.timestamp
        moved = began
        rested = 0
        held = 0
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        moved = event.timestamp
        if state == .possible { rested = moved - began }
        super.touchesMoved(touches, with: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        held = event.timestamp - moved
        super.touchesEnded(touches, with: event)
    }
}

/// The open book on its desk. The way a page follows the finger is the same as for a PDF, see `PagesView`;
/// only the pages differ: they are pictures of text that was set a moment ago.
final class EpubPagesView: UIView, UIGestureRecognizerDelegate {
    private let reader: EpubReader
    /// Hides the live page until it shows what the reader already sees.
    private let covering = UIImageView()
    private let edges = BookEdges()
    private let sheet = PageTurnView()
    private let pan = TurnPan()
    private var drag: Drag?
    private var waiting: [Bool] = []
    private var turning: Task<Void, Never>?
    private var theme = Theme.light
    private var settings = EpubSettings.Values()
    private var singlePage = false
    private var isSmall = false
    private var paperFrame = CGRect.zero

    init(reader: EpubReader) {
        self.reader = reader
        super.init(frame: .zero)
        let hidden = reader.pictures.page.view
        hidden.isUserInteractionEnabled = false
        hidden.accessibilityElementsHidden = true
        covering.contentMode = .scaleToFill
        covering.isAccessibilityElement = false
        for view in [hidden, reader.front.view, covering, edges] { addSubview(view) }
        edges.isRTL = reader.isRTL
        if let sheet {
            sheet.isRTL = reader.isRTL
            reader.pictures.device = sheet.device
            addSubview(sheet)
        }
        reader.turner = self
        pan.addTarget(self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.delegate = self
            addGestureRecognizer(swipe)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func apply(theme: Theme, settings: EpubSettings.Values, singlePage: Bool, isSmall: Bool) {
        self.theme = theme
        self.settings = settings
        self.singlePage = singlePage
        self.isSmall = isSmall
        let colors = Paper.of(theme), paper = UIColor(colors.sheet), desk = UIColor(colors.desk)
        backgroundColor = desk
        covering.backgroundColor = paper
        sheet?.desk = desk
        sheet?.paper = paper
        edges.paper = paper
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        edges.frame = bounds
        sheet?.frame = bounds
        guard bounds.width > 80, bounds.height > 120 else { return }
        let em = settings.size, margin = isSmall ? (settings.margin.points / 2).rounded() : settings.margin.points
        // Room for the thickness of the paper beside it.
        let room = bounds.width - (isSmall ? 12 : 32)
        // Two pages when each has a line worth reading, as on the web.
        let two = !singlePage && bounds.width > bounds.height && (room - 4 * margin) / 2 >= 14 * em
        let widest = 40 * em + 2 * margin
        var width = min(room, widest * (two ? 2 : 1)).rounded(.down)
        if two { width -= width.truncatingRemainder(dividingBy: 2) }
        paperFrame = CGRect(x: ((bounds.width - width) / 2).rounded(), y: isSmall ? 6 : 12, width: width, height: (bounds.height - (isSmall ? 12 : 24)).rounded(.down))
        let isNew = reader.front.view.frame.size != paperFrame.size
        for view in [reader.pictures.page.view, reader.front.view, covering] as [UIView] { view.frame = paperFrame }
        if isNew { stop() }

        var look = EpubLook()
        look.twoUp = two
        look.margin = margin
        look.size = em
        look.lineHeight = settings.spacing.rawValue
        look.face = settings.face
        let colors = Paper.of(theme)
        look.paper = UIColor(colors.sheet).css
        look.text = UIColor(colors.text).css
        look.muted = UIColor(colors.muted).css
        look.recolors = theme == .dark
        // SwiftUI may be in the middle of an update here.
        Task { reader.set(look) }
        restEdges()
    }

    // MARK: Covering the live page

    /// Shows this picture instead of the page, or blank paper, until `settled`.
    func cover(_ image: UIImage?) {
        covering.layer.removeAllAnimations()
        covering.image = image
        covering.alpha = 1
        covering.isHidden = false
    }
    /// The page that is open stays in view while another is being set.
    func coverForJump() {
        guard covering.isHidden else { return }
        cover(reader.spot.flatMap(reader.pictures.ready)?.image)
    }

    /// The live page shows what it should. Draws the neighbours, so the next turn starts without waiting.
    func settled() {
        if !covering.isHidden { UIView.animate(withDuration: 0.12) { self.covering.alpha = 0 } completion: { if $0 { self.covering.isHidden = true } } }
        restEdges()
        guard style != .none, let spot = reader.spot else { return }
        let near = [spot] + [reader.neighbour(forward: true), reader.neighbour(forward: false)].compactMap { $0 }
        reader.pictures.keep(only: near)
        Task { for one in near { _ = await reader.pictures.picture(one) } }
    }

    // MARK: Touch

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        guard style != .curl, reader.picked == nil else { return }
        turn(forward: (swipe.direction == .left) != reader.isRTL)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: reader.front.view), across = tap.location(in: self).x / max(bounds.width, 1)
        Task {
            guard await reader.tap(at: point), isSmall else { return }
            // The same places as on a PDF: an outer edge turns, the middle hides the bars.
            if across < 0.2 { turn(forward: reader.isRTL) } else if across > 0.8 { turn(forward: !reader.isRTL) } else { reader.onMiddle() }
        }
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === pan else { return super.gestureRecognizerShouldBegin(gesture) }
        // A finger that rested first, or one near a selection, is choosing words.
        guard style == .curl, reader.picked == nil, pan.rested < 0.4 else { return false }
        let speed = pan.velocity(in: self)
        return abs(speed.x) > abs(speed.y) * 1.2 && reader.canTurn(forward: (speed.x < 0) != reader.isRTL)
    }

    // MARK: Turning

    /// A finger that holds a page.
    private struct Drag {
        var forward: Bool
        var start: Double
        /// How far the edge goes for each point of the finger, so any starting place can finish the turn.
        var gain: Double
        var lean: Double
        var grab: Double
        let id = UUID()
    }

    private var style: TurnStyle {
        let wanted = Preferences.shared.turnStyle
        #if DEBUG
        if wanted == .curl, ProcessInfo.processInfo.environment["FOLIO_TEST_REDUCE_MOTION"] != nil { return .fade }
        #endif
        if wanted == .curl { return UIAccessibility.isReduceMotionEnabled || sheet?.isReady != true ? .fade : .curl }
        return wanted
    }

    private func frame(at progress: Double) -> BookFrame {
        var out = BookFrame()
        let two = reader.look.twoUp, page = CGSize(width: paperFrame.width / (two ? 2 : 1), height: paperFrame.height)
        out.ahead = page
        out.behind = two ? page : .zero
        out.hinge = two ? paperFrame.midX : reader.isRTL ? paperFrame.maxX : paperFrame.minX
        out.middle = paperFrame.midY
        if two {
            out.read = 1 + (9 * progress).rounded()
            out.left = 1 + (9 * (1 - progress)).rounded()
        }
        return out
    }

    private func restEdges() {
        guard paperFrame.width > 0 else { return }
        edges.twoUp = reader.look.twoUp
        edges.book = frame(at: reader.progress)
    }

    /// A jump replaces a turn that is still under way.
    func stop() {
        waiting = []
        drag = nil
        sheet?.finish(fade: false)
    }

    /// nil until the pictures of both openings are there.
    private func scene(forward: Bool) -> PageTurnView.Scene? {
        guard let spot = reader.spot, let next = reader.neighbour(forward: forward), let here = reader.pictures.ready(spot), let there = reader.pictures.ready(next) else { return nil }
        let two = reader.look.twoUp, from = forward ? here : there, to = forward ? there : here
        let other = reader.book.progress(chapter: next.chapter, opening: there.place.opening, count: there.place.count)
        let a = frame(at: forward ? reader.progress : other), b = frame(at: forward ? other : reader.progress)
        func behind(_ p: EpubPictures.Picture) -> MTLTexture? { two ? (reader.isRTL ? p.right : p.left) : nil }
        func ahead(_ p: EpubPictures.Picture) -> MTLTexture? { two && !reader.isRTL ? p.right : p.left }
        var open = Opening(at: 0, count: 1, twoUp: false)
        if two { open.behind = 1 }
        guard let front = ahead(from), ahead(to) != nil else { return nil }
        return PageTurnView.Scene(from: open, to: open, fromFrame: a, toFrame: b, twoUp: two, sheet: a.ahead, front: front, back: behind(to), behind: behind(from), ahead: ahead(to))
    }

    private func prepare(forward: Bool) async {
        guard style != .none, let spot = reader.spot, let next = reader.neighbour(forward: forward) else { return }
        _ = await reader.pictures.picture(spot)
        _ = await reader.pictures.picture(next)
    }

    /// A whole turn without a finger. Pressing again before the paper lands lifts the next page.
    func turn(forward: Bool) {
        waiting.append(forward)
        guard turning == nil else { return }
        turning = Task {
            while !waiting.isEmpty {
                // A chapter that is still being set has no next page yet.
                for _ in 0 ..< 100 where reader.place == nil { try? await Task.sleep(for: .milliseconds(50)) }
                guard !waiting.isEmpty else { break }
                let forward = waiting.removeFirst()
                guard reader.canTurn(forward: forward) else { continue }
                await prepare(forward: forward)
                turnNow(forward: forward)
            }
            turning = nil
        }
    }

    private func turnNow(forward: Bool) {
        guard reader.canTurn(forward: forward) else { return }
        drag = nil
        let scene = style == .curl ? scene(forward: forward) : nil
        sheet?.finish(fade: false, keep: scene != nil)
        if let sheet, let scene {
            let width = Double(scene.sheet.width), seconds = 0.72
            sheet.begin(scene, edge: forward ? width : -width, grab: Double(scene.sheet.height) * 0.85, slant: 0.32)
            sheet.glide(to: forward ? -width : width, speed: 0, seconds: seconds, landing: 0.7) {}
            reader.commit(forward: forward, seconds: seconds) { sheet.covered($0) }
            return
        }
        let old = style == .none ? nil : UIImageView(image: covering.isHidden ? reader.spot.flatMap(reader.pictures.ready)?.image : covering.image)
        reader.commit(forward: forward, seconds: 0.3)
        restEdges()
        guard let old, old.image != nil else { return }
        old.frame = paperFrame
        insertSubview(old, belowSubview: edges)
        UIView.animate(withDuration: 0.25, delay: 0.04) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let sheet else { return }
        // Along the way of reading: positive opens the book further back.
        let way = reader.isRTL ? -1.0 : 1.0
        let moved = pan.translation(in: self), speed = Double(pan.velocity(in: self).x) * way
        switch pan.state {
        case .began:
            let forward = speed == 0 ? Double(moved.x) * way < 0 : speed < 0
            waiting = []
            guard reader.canTurn(forward: forward) else { return sheet.finish(fade: false) }
            let rest = frame(at: reader.progress), width = Double(rest.ahead.width), height = Double(rest.ahead.height), at = pan.location(in: self)
            let finger = (Double(at.x) - Double(rest.hinge)) * way
            let room = forward ? finger + width : width - finger
            let grab = min(max(Double(at.y) - Double(rest.middle) + height / 2, 0), height)
            let held = Drag(forward: forward, start: forward ? width : -width, gain: min(max(2 * width / max(room, 1), 1), 1.7), lean: (grab / height * 2 - 1) * 0.3, grab: grab)
            drag = held
            reader.onSign()
            if scene(forward: forward) != nil { return lift(held) }
            sheet.finish(fade: false)
            // The next chapter may still be on its way to the hidden page. The paper joins the finger when it is there.
            Task {
                await prepare(forward: forward)
                if drag?.id == held.id { lift(held) }
            }
        case .changed:
            guard drag != nil else { return }
            follow()
        case .ended, .cancelled, .failed:
            guard let drag else { return }
            self.drag = nil
            // UIKit reports the last speed even after the finger has rested.
            let fast = self.pan.held > 0.1 ? 0 : speed * drag.gain
            let onward = drag.forward ? -fast : fast
            let width = abs(drag.start), edge = sheet.isTurning ? sheet.edgeNow : drag.start + Double(moved.x) * way * drag.gain
            let done = abs(edge - drag.start) / (2 * width)
            let commits = pan.state == .ended && (onward > 350 || (done > 0.35 && onward > -350))
            guard sheet.isTurning else {
                if commits { turn(forward: drag.forward) }
                return
            }
            let end = commits == drag.forward ? -width : width
            // As fast as the finger, within what paper can do.
            let seconds = min(max(abs(end - edge) / max(abs(fast), 2 * width / 0.7) * 1.25, 0.2), 0.7)
            sheet.glide(to: end, speed: fast, seconds: seconds, landing: commits ? 0.7 : 0.2) {}
            if commits { reader.commit(forward: drag.forward, seconds: seconds) { sheet.covered($0) } }
        default: break
        }
    }

    private func lift(_ drag: Drag) {
        guard let sheet, let scene = scene(forward: drag.forward) else { return }
        sheet.finish(fade: false, keep: true)
        sheet.begin(scene, edge: drag.start, grab: drag.grab, slant: drag.lean)
        follow()
    }
    private func follow() {
        guard let sheet, let drag, sheet.isTurning else { return }
        let moved = pan.translation(in: self), width = abs(drag.start)
        let edge = min(max(drag.start + Double(moved.x) * (reader.isRTL ? -1 : 1) * drag.gain, -width), width)
        sheet.move(edge: edge, slant: drag.lean - Double(moved.y) / max(width - edge, 0.25 * width) * 0.6)
    }
}

extension UIColor {
    /// As the page's style sheet writes it.
    var css: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
