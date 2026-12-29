import FolioCore
import MetalKit
import PDFKit
import SwiftUI

/// The pages that lie open, seen from the hinge: `behind` is already read, `ahead` is the side the next sheet lifts from.
struct Opening: Equatable {
    var behind: Int?
    var ahead: Int?

    init(at page: Int, count: Int, twoUp: Bool) {
        let open = Spread.pages(at: page, count: count, twoUp: twoUp)
        // In a book the cover stands alone on the far side; after it the odd indexes come first.
        if twoUp, open.lowerBound > 0 {
            behind = open.lowerBound
            ahead = open.count > 1 ? open.upperBound : nil
        } else {
            ahead = open.lowerBound
        }
    }
    var pages: [Int] { [behind, ahead].compactMap { $0 } }
}

/// Knows how long the finger lay still, before it moved and before it let go. Measured by the touches themselves,
/// so a busy moment of the app changes nothing: UIKit then brings all missed samples in one event with a late time,
/// and a finger that rested would look like one that still moves.
final class TurnPan: UIPanGestureRecognizer {
    private var began = 0.0
    private var moved = 0.0
    private var place = CGPoint.zero
    private(set) var rested = 0.0
    private(set) var held = 0.0
    #if DEBUG
    /// The app is busy for half a second in the middle of every drag.
    private static let stalls = ProcessInfo.processInfo.environment["FOLIO_TEST_STALL"] != nil
    private var hasStalled = false
    #endif

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        began = event.timestamp
        moved = began
        place = touches.first?.location(in: nil) ?? .zero
        rested = 0
        held = 0
        #if DEBUG
        hasStalled = false
        #endif
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first {
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                let at = sample.location(in: nil)
                // A resting finger trembles by less than this.
                guard hypot(at.x - place.x, at.y - place.y) > 1 else { continue }
                place = at
                moved = sample.timestamp
            }
        }
        if state == .possible { rested = moved - began }
        super.touchesMoved(touches, with: event)
        #if DEBUG
        if Self.stalls, !hasStalled, state == .began {
            hasStalled = true
            Thread.sleep(forTimeInterval: 0.5)
        }
        #endif
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        held = event.timestamp - moved
        super.touchesEnded(touches, with: event)
    }
}

/// Where an opening lies on the screen.
struct BookFrame: Equatable {
    var hinge: CGFloat = 0
    var middle: CGFloat = 0
    var behind = CGSize.zero
    var ahead = CGSize.zero
    /// Thickness of the paper at the two outer edges.
    var read: CGFloat = 0
    var left: CGFloat = 0

    func mixed(with other: BookFrame, _ t: CGFloat) -> BookFrame {
        var out = self
        out.hinge += (other.hinge - hinge) * t
        out.middle += (other.middle - middle) * t
        out.read += (other.read - read) * t
        out.left += (other.left - left) * t
        return out
    }
}

/// Pictures of pages for the turning sheet, made ahead of time so the turn can start at once.
@MainActor
final class PagePictures {
    private let device: MTLDevice
    private let document: PDFDocument
    private let ink: InkBook
    private var ready: [Int: MTLTexture] = [:]
    private var making: Set<Int> = []
    private var version = 0
    private let queue = DispatchQueue(label: "folio.pages", qos: .userInitiated)

    init(device: MTLDevice, document: PDFDocument, ink: InkBook) {
        self.device = device
        self.document = document
        self.ink = ink
    }

    func forget() {
        version += 1
        ready = [:]
        making = []
    }

    func keep(only pages: Set<Int>) { ready = ready.filter { pages.contains($0.key) } }

    /// PDFKit types are not marked as safe to send, but drawing a page away from the main thread is what PDFView itself does.
    private struct Job: @unchecked Sendable {
        let device: MTLDevice
        let page: PDFPage
        let strokes: [Line]
        let pixels: CGSize
    }

    private func job(_ index: Int, _ size: CGSize, _ scale: CGFloat) -> Job? {
        guard let page = document.page(at: index), size.width > 1, size.height > 1 else { return nil }
        // A huge window must not ask for more memory than a turn is worth.
        let fit = min(scale, 2400 / max(size.width, size.height))
        return Job(device: device, page: page, strokes: ink.lines(on: .page(index)), pixels: CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded()))
    }

    func prepare(_ index: Int, size: CGSize, scale: CGFloat) {
        guard ready[index] == nil, !making.contains(index), let job = job(index, size, scale) else { return }
        making.insert(index)
        let version = version
        queue.async { [weak self] in
            let made = Self.draw(job)
            Task { @MainActor in
                guard let self, self.version == version else { return }
                self.making.remove(index)
                self.ready[index] = made
            }
        }
    }

    /// The picture, drawn now if it was not ready.
    func picture(_ index: Int, size: CGSize, scale: CGFloat) -> MTLTexture? {
        if let made = ready[index] { return made }
        guard let job = job(index, size, scale) else { return nil }
        ready[index] = Self.draw(job)
        return ready[index]
    }

    private nonisolated static func draw(_ job: Job) -> MTLTexture? {
        let w = Int(job.pixels.width), h = Int(job.pixels.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let paper = job.page.shownSize
        context.saveGState()
        context.scaleBy(x: CGFloat(w) / paper.width, y: CGFloat(h) / paper.height)
        job.page.draw(with: .cropBox, to: context)
        context.restoreGState()
        // Ink counts from the top, like UIKit.
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        InkSheet.paint(job.strokes, size: job.pixels, rotation: Rotation(degrees: job.page.rotation), in: context)

        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        shape.usage = .shaderRead
        guard let data = context.data, let texture = job.device.makeTexture(descriptor: shape) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        return texture
    }
}

extension PDFPage {
    /// The size of the page as it is seen, after rotation.
    var shownSize: CGSize {
        let box = bounds(for: .cropBox).size
        return rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
    }
}

/// Draws one turning sheet over the resting book. It takes no touches; `PagesView` tells it where the finger is.
@MainActor
final class PageTurnView: MTKView, MTKViewDelegate {
    /// One turn. `from` and `to` are always in reading order, so turning back is the same picture run backwards.
    struct Scene {
        var from: Opening
        var to: Opening
        var fromFrame: BookFrame
        var toFrame: BookFrame
        var twoUp: Bool
        var sheet: CGSize
        var front: MTLTexture?
        var back: MTLTexture?
        var behind: MTLTexture?
        var ahead: MTLTexture?
    }

    private struct Fixed {
        /// Position and size of the screen, hinge and middle.
        var screen: SIMD4<Float>
        /// Sheet width and height, fold, slant.
        var sheet: SIMD4<Float>
        /// Grab height, radius, direction of reading (1 or -1), how solid the sheet is.
        var bend: SIMD4<Float>
        /// Sizes of the resting pages: behind, ahead.
        var rest: SIMD4<Float>
        /// Thickness read and left, strength of the gutter, 1 when the back of the sheet is a printed page.
        var book: SIMD4<Float>
        var desk: SIMD4<Float>
        var paper: SIMD4<Float>
    }

    private let commands: MTLCommandQueue
    private var resting: MTLRenderPipelineState?
    private var turning: MTLRenderPipelineState?
    private var depthOn: MTLDepthStencilState?
    private var depthOff: MTLDepthStencilState?
    private var corners: MTLBuffer?
    private var cornerCount = 0

    private(set) var scene: Scene?
    var isRTL = false
    var desk = UIColor.white
    var paper = UIColor.white
    private var edge = 0.0
    private var grab = 0.0
    private var slant = 0.0
    private var slantTo = 0.0
    private var glide: Glide?
    private var glideStart = 0.0
    private var atEnd: () -> Void = {}
    /// Runs once the sheet is on the screen, so the page below can change unseen.
    private var whenCovered: [() -> Void] = []
    private var isCovering = false
    /// Counts turns, so a late callback of an older one is ignored.
    private var turnNumber = 0
    #if DEBUG
    private(set) var frameTimes: [Double] = []
    #endif

    var isReady: Bool { resting != nil }
    var isGliding: Bool { glide != nil }
    var isTurning: Bool { scene != nil }
    var edgeNow: Double { edge }

    init?(resting: Void = ()) {
        guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue() else { return nil }
        self.commands = commands
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        sampleCount = 4
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        preferredFramesPerSecond = 120
        isPaused = true
        enableSetNeedsDisplay = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        alpha = 0
        delegate = self
        build(device)
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    private static let across = 120, down = 48

    private func build(_ device: MTLDevice) {
        var points: [SIMD2<Float>] = []
        for j in 0 ..< Self.down {
            for i in 0 ..< Self.across {
                let a = SIMD2(Float(i) / Float(Self.across), Float(j) / Float(Self.down)), d = SIMD2(1 / Float(Self.across), 1 / Float(Self.down))
                points += [a, a + SIMD2(d.x, 0), a + SIMD2(0, d.y), a + SIMD2(d.x, 0), a + d, a + SIMD2(0, d.y)]
            }
        }
        corners = device.makeBuffer(bytes: points, length: points.count * MemoryLayout<SIMD2<Float>>.stride)
        cornerCount = points.count
        // Compiled when a book opens. Until it is ready pages turn without the sheet.
        device.makeLibrary(source: pageTurnShader, options: nil) { [weak self] library, problem in
            assert(library != nil, "page turn shader: \(problem?.localizedDescription ?? "")")
            guard let library else { return }
            Task { @MainActor in self?.finish(library) }
        }
    }

    private func finish(_ library: MTLLibrary) {
        guard let device else { return }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = colorPixelFormat
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[0].sourceAlphaBlendFactor = .one
            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            d.depthAttachmentPixelFormat = depthStencilPixelFormat
            d.rasterSampleCount = sampleCount
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        depthOn = device.makeDepthStencilState(descriptor: depth)
        depth.depthCompareFunction = .always
        depth.isDepthWriteEnabled = false
        depthOff = device.makeDepthStencilState(descriptor: depth)
        turning = pipeline("sheetVertex", "sheetFragment")
        resting = pipeline("restVertex", "restFragment")
    }

    // MARK: The turn

    private var curl: PageCurl { PageCurl(width: Double(scene?.sheet.width ?? 1), height: Double(scene?.sheet.height ?? 1)) }

    /// `edge` is where the free edge starts: the sheet's width to lift it, minus the width to bring it back.
    func begin(_ scene: Scene, edge: Double, grab: Double, slant: Double) {
        self.scene = scene
        self.edge = edge
        self.grab = grab
        self.slant = slant
        slantTo = slant
        glide = nil
        turnNumber += 1
        #if DEBUG
        frameTimes = []
        #endif
        isPaused = false
    }

    func move(edge: Double, slant: Double) {
        self.edge = edge
        slantTo = slant
    }

    func glide(to: Double, speed: Double, seconds: Double, landing: Double, then: @escaping () -> Void) {
        var seconds = seconds
        #if DEBUG
        // Slow enough to photograph.
        seconds *= Double(ProcessInfo.processInfo.environment["FOLIO_TEST_SLOW"] ?? "") ?? 1
        #endif
        glide = Glide(from: edge, to: to, speed: speed, seconds: seconds, landing: landing)
        glideStart = CACurrentMediaTime()
        atEnd = then
    }

    func covered(_ work: @escaping () -> Void) {
        if isCovering || !isTurning { work() } else { whenCovered.append(work) }
    }

    /// Ends the turn where it was going. The page below is already the right one.
    /// `keep` leaves the last picture up for a turn that follows at once.
    func finish(fade: Bool, keep: Bool = false) {
        guard isTurning else {
            if !keep, alpha > 0 { alpha = 0 }
            return
        }
        #if DEBUG
        TurnProbe.shared.add(frameTimes)
        #endif
        let end = atEnd, waiting = whenCovered
        atEnd = {}
        whenCovered = []
        glide = nil
        scene = nil
        isCovering = false
        isPaused = true
        turnNumber += 1
        for work in waiting { work() }
        end()
        guard !keep else { return }
        if fade { UIView.animate(withDuration: 0.14) { self.alpha = 0 } } else { alpha = 0 }
    }

    func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {}

    func draw(in _: MTKView) {
        guard let scene, let resting, let turning, let buffer = commands.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        #if DEBUG
        frameTimes.append(now)
        #endif
        var isDone = false
        if let glide {
            edge = glide.value(at: now - glideStart)
            isDone = now - glideStart >= glide.seconds
        }
        slant += (slantTo - slant) * 0.18

        let curl = curl
        let fold = curl.fold(edge: edge), lean = curl.slant(slant, fold: fold, grab: grab), radius = curl.radius(fold: fold)
        let way = CGFloat((curl.width - edge) / (2 * curl.width))
        let book = scene.fromFrame.mixed(with: scene.toFrame, way * way * (3 - 2 * way))
        // Alone on the screen there is no other side to lie on, so the sheet leaves the picture as it goes over.
        let solid = scene.twoUp ? 1 : min(max((fold / curl.width - 0.02) / 0.22, 0), 1)
        var fixed = Fixed(
            screen: SIMD4(Float(bounds.width), Float(bounds.height), Float(book.hinge), Float(book.middle)),
            sheet: SIMD4(Float(curl.width), Float(curl.height), Float(fold), Float(lean)),
            bend: SIMD4(Float(grab), Float(radius), isRTL ? -1 : 1, Float(solid)),
            rest: SIMD4(Float(scene.fromFrame.behind.width), Float(scene.fromFrame.behind.height), Float(scene.toFrame.ahead.width), Float(scene.toFrame.ahead.height)),
            book: SIMD4(Float(book.read), Float(book.left), scene.twoUp ? 1 : 0, scene.back == nil ? 0 : 1),
            desk: desk.parts, paper: paper.parts
        )
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setVertexBytes(&fixed, length: MemoryLayout<Fixed>.stride, index: 0)
        encoder.setFragmentBytes(&fixed, length: MemoryLayout<Fixed>.stride, index: 0)
        encoder.setRenderPipelineState(resting)
        encoder.setDepthStencilState(depthOff)
        // 0: desk and paper edges, 1: page behind, 2: page ahead.
        for (kind, picture) in [(Float(0), nil), (1, scene.behind), (2, scene.ahead)] where kind == 0 || picture != nil {
            var kind = kind
            encoder.setVertexBytes(&kind, length: 4, index: 1)
            encoder.setFragmentBytes(&kind, length: 4, index: 1)
            if let picture { encoder.setFragmentTexture(picture, index: 0) }
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.setRenderPipelineState(turning)
        encoder.setDepthStencilState(depthOn)
        encoder.setVertexBuffer(corners, offset: 0, index: 1)
        encoder.setFragmentTexture(scene.front, index: 0)
        encoder.setFragmentTexture(scene.back ?? scene.front, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cornerCount)
        encoder.endEncoding()

        if !isCovering {
            let number = turnNumber
            buffer.addCompletedHandler { [weak self] _ in Task { @MainActor in self?.cover(number) } }
        }
        buffer.present(drawable)
        buffer.commit()
        if isDone, isCovering { finish(fade: true) }
    }

    private func cover(_ number: Int) {
        guard number == turnNumber, isTurning, !isCovering else { return }
        isCovering = true
        layer.removeAllAnimations()
        alpha = 1
        // One more turn of the run loop puts this view on the screen before the page below changes.
        let waiting = whenCovered
        whenCovered = []
        DispatchQueue.main.async { for work in waiting { work() } }
    }
}

private extension UIColor {
    var parts: SIMD4<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4(Float(r), Float(g), Float(b), Float(a))
    }
}

#if DEBUG
/// What the tests may see of a turn: how often it sounded, and how evenly the last one was drawn.
@MainActor @Observable
final class TurnProbe {
    static let shared = TurnProbe()
    private(set) var frames = ""
    var sounds = 0
    var zoom = 1.0

    func add(_ times: [Double]) {
        // The first gap includes making the pictures.
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }.sorted()
        guard gaps.count > 5 else { return }
        frames = String(format: "%d frames, median %.1f ms, 95%% %.1f ms, longest %.1f ms", gaps.count, gaps[gaps.count / 2] * 1000, gaps[gaps.count * 95 / 100] * 1000, gaps.last! * 1000)
    }
}
#endif

/// The resting book: the gutter between two pages and the paper at the outer edges. The shader draws the same while a sheet turns.
final class BookEdges: UIView {
    var book: BookFrame? { didSet { if book != oldValue { setNeedsDisplay() } } }
    var isRTL = false
    var twoUp = false { didSet { if twoUp != oldValue { setNeedsDisplay() } } }
    var paper = UIColor.white { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_: CGRect) {
        guard let book, let context = UIGraphicsGetCurrentContext() else { return }
        if isRTL {
            context.translateBy(x: 2 * book.hinge, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        func stack(_ size: CGSize, _ depth: CGFloat, _ side: CGFloat) {
            guard size.width > 0 else { return }
            var d: CGFloat = 0
            while d < depth {
                let shade = Self.leaf(d, depth)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                paper.getRed(&r, green: &g, blue: &b, alpha: &a)
                context.setFillColor(UIColor(red: r * shade, green: g * shade, blue: b * shade, alpha: 1).cgColor)
                let x = book.hinge + side * (size.width + d), step = min(1, depth - d)
                context.fill(CGRect(x: side > 0 ? x : x - step, y: book.middle - size.height / 2 + d * 0.3, width: step, height: size.height - d * 0.6))
                d += 1
            }
        }
        stack(book.behind, book.read, -1)
        stack(book.ahead, book.left, 1)
        guard twoUp else { return }
        for (size, side) in [(book.behind, CGFloat(-1)), (book.ahead, 1)] where size.width > 0 {
            for d in stride(from: CGFloat(0), to: min(size.width, 90), by: 1) {
                context.setFillColor(gray: 0, alpha: Self.gutter(d + 0.5))
                context.fill(CGRect(x: side > 0 ? book.hinge + d : book.hinge - d - 1, y: book.middle - size.height / 2, width: 1, height: size.height))
            }
        }
    }

    /// Same numbers as `gutter` and `leaf` in the shader.
    static func gutter(_ d: CGFloat) -> CGFloat { 0.20 * exp(-d / 9) + 0.055 * exp(-d / 30) }
    static func leaf(_ d: CGFloat, _ depth: CGFloat) -> CGFloat { (d.truncatingRemainder(dividingBy: 2) < 1 ? 0.80 : 0.93) - 0.10 * d / max(depth, 1) }
}

/// Compiled on the device. Xcode's separate Metal toolchain is then not needed to build Folio.
private let pageTurnShader = """
#include <metal_stdlib>
using namespace metal;

struct Fixed { float4 screen, sheet, bend, rest, book, desk, paper; };

struct Out {
    float4 position [[position]];
    float2 at;      // point on the flat sheet or on the book, from the hinge, y from the top of the sheet
    float along;    // distance past the fold
    float height;
};

static float4 onScreen(float2 at, float z, constant Fixed& f) {
    float2 size = f.screen.xy;
    float2 p = float2(f.screen.z + f.bend.z * at.x, f.screen.w - f.sheet.y / 2 + at.y);
    // The eye is above the middle of the screen, so lifted paper comes a little closer.
    float eye = 2.4 * max(size.x, size.y);
    float2 c = (p - size / 2) / (size / 2);
    float w = (eye - z) / eye;
    return float4(c.x, -c.y, (0.5 - z / eye) * w, w);
}

static float2 across(constant Fixed& f) {
    float n = 1 / sqrt(1 + f.sheet.w * f.sheet.w);
    return float2(n, f.sheet.w * n);
}

vertex Out sheetVertex(uint id [[vertex_id]], constant Fixed& f [[buffer(0)]], const device float2* corners [[buffer(1)]]) {
    float2 at = corners[id] * f.sheet.xy, n = across(f);
    float r = f.bend.y, s = dot(at - float2(f.sheet.z, f.bend.x), n);
    float2 p = at;
    float z = 0;
    if (s > 0) {
        bool rolls = s < M_PI_F * r;
        p = at + n * ((rolls ? r * sin(s / r) : M_PI_F * r - s) - s);
        z = rolls ? r * (1 - cos(s / r)) : 2 * r + 0.3;
    }
    Out o;
    o.position = onScreen(p, z, f);
    o.at = at;
    o.along = s;
    o.height = z;
    return o;
}

vertex Out restVertex(uint id [[vertex_id]], constant Fixed& f [[buffer(0)]], constant float& kind [[buffer(1)]]) {
    float2 c = float2(id & 1, id >> 1);
    Out o;
    o.along = 0;
    o.height = 0;
    if (kind == 0) {
        o.position = float4(c.x * 2 - 1, 1 - c.y * 2, 0.9, 1);
        o.at = float2((c.x * f.screen.x - f.screen.z) * f.bend.z, c.y * f.screen.y - (f.screen.w - f.sheet.y / 2));
        return o;
    }
    float2 size = kind == 1 ? f.rest.xy : f.rest.zw;
    float top = (f.sheet.y - size.y) / 2;
    o.at = float2(kind == 1 ? (c.x - 1) * size.x : c.x * size.x, top + c.y * size.y);
    o.position = onScreen(o.at, 0, f);
    return o;
}

static float box(float2 p, float2 low, float2 high) {
    float2 d = max(low - p, p - high);
    return length(max(d, 0)) + min(max(d.x, d.y), 0.0);
}

static float gutter(float d) { return 0.20 * exp(-d / 9) + 0.055 * exp(-d / 30); }

// How much light the lifted paper takes from the point p of the book.
static float shade(float2 p, constant Fixed& f) {
    float2 n = across(f);
    float r = f.bend.y, s = dot(p - float2(f.sheet.z, f.bend.x), n);
    // The point of the sheet that hangs above p.
    float2 q = p + n * (M_PI_F * r - (s > 0 ? r * asin(min(s / r, 1.0)) : s) - s);
    float d = max(box(q, float2(0), f.sheet.xy), s - r);
    // The higher the free edge, the wider and softer its shadow.
    float2 corner = float2(f.sheet.x, n.y > 0 ? f.sheet.y : 0);
    float past = max(dot(corner - float2(f.sheet.z, f.bend.x), n), 0.0);
    float lift = past < M_PI_F * r ? r * (1 - cos(past / r)) : 2 * r;
    float reach = 4 + 0.7 * lift;
    float dark = 1 - smoothstep(-0.35 * reach, reach, d);
    // Darkest where paper meets paper, just before the fold.
    float close = s > 0 ? 0.20 * exp(-max(s - r * 0.6, 0.0) / (0.35 * r + 1)) * smoothstep(0.0, 30.0, past) * (1 - smoothstep(0.0, 6.0, box(p, float2(0), f.sheet.xy))) : 0;
    return min(0.30 * dark * smoothstep(0.0, 24.0, lift) + close, 0.5) * smoothstep(0.0, 0.05 * f.sheet.x, r) * f.bend.w;
}

fragment float4 restFragment(Out in [[stage_in]], constant Fixed& f [[buffer(0)]], constant float& kind [[buffer(1)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 p = in.at;
    float3 color;
    if (kind == 0) {
        color = f.desk.rgb;
        float2 behind = f.rest.xy, ahead = f.rest.zw;
        float near = 1e6;
        if (behind.x > 0) near = min(near, box(p, float2(-behind.x, (f.sheet.y - behind.y) / 2), float2(0, (f.sheet.y + behind.y) / 2)));
        if (ahead.x > 0) near = min(near, box(p, float2(0, (f.sheet.y - ahead.y) / 2), float2(ahead.x, (f.sheet.y + ahead.y) / 2)));
        color *= 1 - 0.10 * exp(-max(near, 0.0) / 8);
        for (int side = 0; side < 2; side++) {
            float2 size = side == 0 ? behind : ahead;
            float depth = side == 0 ? f.book.x : f.book.y, d = (side == 0 ? -p.x : p.x) - size.x;
            float top = (f.sheet.y - size.y) / 2 + d * 0.3;
            if (size.x > 0 && d >= 0 && d < depth && p.y > top && p.y < f.sheet.y - top) {
                color = f.paper.rgb * ((fmod(floor(d), 2.0) < 1 ? 0.80 : 0.93) - 0.10 * floor(d) / max(depth, 1.0));
            }
        }
    } else {
        float2 size = kind == 1 ? f.rest.xy : f.rest.zw;
        float u = kind == 1 ? 1 + p.x / size.x : p.x / size.x;
        if (f.bend.z < 0) u = 1 - u;
        color = picture.sample(s, float2(u, (p.y - (f.sheet.y - size.y) / 2) / size.y)).rgb;
        color *= 1 - f.book.z * gutter(abs(p.x));
    }
    return float4(color * (1 - shade(p, f)), 1);
}

fragment float4 sheetFragment(Out in [[stage_in]], constant Fixed& f [[buffer(0)]], texture2d<float> front [[texture(0)]], texture2d<float> back [[texture(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge, max_anisotropy(4));
    float2 uv = in.at / f.sheet.xy;
    if (f.bend.z < 0) uv.x = 1 - uv.x;
    float2 other = float2(1 - uv.x, uv.y);
    float r = f.bend.y, turn = clamp(in.along / r, 0.0, M_PI_F);
    // The side we see: the front until the roll passes the upright.
    bool isBack = turn > M_PI_F / 2;
    float3 a = front.sample(s, uv).rgb;
    float3 color = a;
    if (isBack) {
        // Paper is thin: a breath of the print on its other side comes through.
        float3 b = f.book.w > 0 ? back.sample(s, other).rgb : f.paper.rgb;
        color = mix(b, min(b, a), f.book.w > 0 ? 0.05 : 0.10);
    }
    // Light from above, a little from the hinge side and the top.
    float3 light = normalize(float3(-0.42, -0.22, 0.88));
    float2 n = across(f);
    float3 up = isBack ? float3(n * sin(turn), -cos(turn)) : float3(-n * sin(turn), cos(turn));
    float lit = dot(up, light) / light.z;
    color *= clamp(0.52 + 0.48 * lit, 0.42, 1.06);
    float shine = pow(max(dot(up, normalize(light + float3(0, 0, 1))), 0.0), 26.0) * sin(turn);
    color += 0.10 * shine * f.paper.rgb;
    // The gutter belongs to the hinge, on both sides of the sheet.
    color *= 1 - f.book.z * gutter(in.at.x);
    if (in.along < 0) color *= 1 - shade(in.at, f);
    return float4(color, f.bend.w);
}
"""
