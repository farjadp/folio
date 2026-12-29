import FolioCore
import FolioLibrary
import PDFKit
import SwiftUI

/// Where the reader is in one PDF. PDFKit draws; this object alone decides which page is open.
@MainActor @Observable
final class PdfReader {
    struct Entry: Identifiable {
        let id: Int
        let title: String
        let page: Int
        let depth: Int
    }

    /// Words the reader selected, one part for each page.
    struct Picked: Equatable {
        struct Part: Equatable {
            var page: Int
            var quote: String
            var rects: [[Double]]
        }
        var parts: [Part]
        var text: String { parts.map(\.quote).joined(separator: "\n") }
    }

    let document: PDFDocument
    let isRTL: Bool
    let contents: [Entry]
    var count: Int { document.pageCount }
    /// First page of the open spread.
    private(set) var page: Int
    private(set) var twoUp = false
    var picked: Picked?
    /// A note whose mark on the page was tapped.
    var tapped: String?
    /// A web address in the book that was tapped. Nothing opens until the reader agrees.
    var link: URL?
    let ink = InkBook()
    let margin = MarginState()
    @ObservationIgnored var onMove: (Int, Int) -> Void = { _, _ in }
    /// Pages left behind by turning forward or back.
    @ObservationIgnored var onTurn: (Int) -> Void = { _ in }
    /// Any sign that someone is reading.
    @ObservationIgnored var onSign: () -> Void = {}
    /// A tap in the middle of the page on a small screen.
    @ObservationIgnored var onMiddle: () -> Void = {}
    @ObservationIgnored weak var view: PDFView?
    @ObservationIgnored weak var turner: PagesView?
    @ObservationIgnored private var marks: [PDFAnnotation] = []
    /// The document holds its delegate weakly.
    private let pageClass = PageClass()

    init(document: PDFDocument, isRTL: Bool, page: Int) {
        self.document = document
        self.isRTL = isRTL
        self.page = page
        contents = Self.outline(of: document)
        document.delegate = pageClass
    }

    var open: ClosedRange<Int> { Spread.pages(at: page, count: count, twoUp: twoUp) }
    var pageLabel: LocalizedStringKey {
        open.count > 1 ? "Pages \(open.lowerBound + 1)–\(open.upperBound + 1) of \(count)" : "Page \(open.lowerBound + 1) of \(count)"
    }

    private func target(forward: Bool) -> Int? {
        forward ? Spread.next(after: page, count: count, twoUp: twoUp) : Spread.previous(before: page, twoUp: twoUp)
    }
    func canTurn(forward: Bool) -> Bool { target(forward: forward) != nil }
    /// Turns by itself, for buttons and keys. A finger moves the paper through `turner`.
    func turn(forward: Bool) {
        // A page does not go over under a pencil that is writing.
        guard canTurn(forward: forward), !ink.isWriting else { return }
        if let turner { turner.turn(forward: forward) } else { commit(forward: forward, seconds: 0.3) }
    }

    /// The one place where a turn becomes real: place, statistics and sound, once each. `show` decides when the pages below change.
    func commit(forward: Bool, seconds: Double, show: ((@escaping () -> Void) -> Void)? = nil) {
        guard let to = target(forward: forward) else { return }
        onTurn(open.count)
        go(to: to, show: show)
        Sound.shared.turnPage(seconds: seconds, leftward: forward != isRTL)
    }

    /// What turning in one direction would show.
    func opening(forward: Bool) -> Opening? { target(forward: forward).map { Opening(at: $0, count: count, twoUp: twoUp) } }
    var opening: Opening { Opening(at: page, count: count, twoUp: twoUp) }

    func go(to wanted: Int, isMove: Bool = true, show: ((@escaping () -> Void) -> Void)? = nil) {
        ink.end()
        let to = Spread.start(of: min(max(wanted, 0), count - 1), twoUp: twoUp)
        if show == nil { turner?.stop() }
        if let sheet = document.page(at: to) {
            let work = { [weak self] in
                guard let self else { return }
                if let turner { turner.show(sheet) } else { view?.go(to: sheet) }
            }
            if let show { show(work) } else { work() }
        }
        guard to != page else { return }
        page = to
        view?.clearSelection()
        if isMove { onMove(page, count) }
        onSign()
    }

    func show(_ result: PageHit) {
        go(to: result.pageIndex)
        let range = NSRange(location: result.hit.start, length: result.hit.end - result.hit.start)
        guard let found = document.page(at: result.pageIndex)?.selection(for: range) else { return }
        found.color = UIColor(Palette.brass).withAlphaComponent(0.45)
        view?.highlightedSelections = [found]
        turner?.reveal(found)
    }

    /// Turning the device changes how many pages lie open, never the place in the book. So nothing is saved: a place written because a book
    /// was opened would also replace the one that another device has reached.
    func layout(twoUp now: Bool) {
        guard now != twoUp else { return }
        twoUp = now
        go(to: page, isMove: false)
    }

    /// PDFKit moved on its own, for example through a link inside the book.
    func viewMoved(to index: Int) {
        guard !Spread.pages(at: page, count: count, twoUp: twoUp).contains(index) else { return }
        page = Spread.start(of: index, twoUp: twoUp)
        onMove(page, count)
    }

    // MARK: Text

    func text(of pages: some Sequence<Int>, limit: Int = .max) -> [(page: Int, text: String)] {
        var out: [(Int, String)] = [], size = 0
        for i in pages where size < limit {
            let text = plainArabic(document.page(at: i)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            size += text.count
            if !text.isEmpty { out.append((i, text)) }
        }
        return out
    }

    /// The part of the contents that the open page belongs to, up to the next entry of the same depth or higher.
    var chapter: (title: String, pages: ClosedRange<Int>)? {
        guard let i = contents.lastIndex(where: { $0.page <= open.upperBound && $0.depth == 0 }) else { return nil }
        let end = contents[(i + 1)...].first { $0.depth == 0 && $0.page > contents[i].page }?.page ?? count
        return (contents[i].title, contents[i].page ... max(contents[i].page, end - 1))
    }

    func selectionChanged() {
        guard let selection = view?.currentSelection, let text = selection.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if picked != nil { picked = nil }
            return
        }
        let lines = selection.selectionsByLine()
        picked = Picked(parts: selection.pages.compactMap { page in
            let mine = lines.filter { $0.pages.contains(page) }
            let quote = plainArabic(mine.compactMap(\.string).joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
            let rects = mine.map { page.norm($0.bounds(for: page)) }.filter { $0[2] > 0.001 && $0[3] > 0.001 }
            return quote.isEmpty || rects.isEmpty ? nil : Picked.Part(page: document.index(for: page), quote: quote, rects: rects)
        })
        onSign()
    }

    // MARK: Marks on the page

    /// Draws the notes over the pages. They are never written into the PDF.
    func draw(_ notes: [Annotation]) {
        var pages = Set(marks.compactMap(\.page))
        for mark in marks { mark.page?.removeAnnotation(mark) }
        marks = notes.compactMap { note in
            guard case .pdf(let place) = note.locator, let rects = place.rects, !rects.isEmpty, let page = document.page(at: place.pageIndex) else { return nil }
            let mark = MarkAnnotation(note, rects: rects.map(page.rect(of:)))
            page.addAnnotation(mark)
            pages.insert(page)
            return mark
        }
        repaint(pages)
    }

    /// PDFKit keeps the drawn page after `annotationsChanged` and paints it again only when the whole view asks for it.
    func repaint(_ pages: Set<PDFPage>) {
        guard !pages.isEmpty else { return }
        for page in pages { view?.annotationsChanged(on: page) }
        view?.setNeedsDisplay()
        turner?.pagesChanged()
    }

    func note(at point: CGPoint, on page: PDFPage) -> String? {
        page.annotations.compactMap { $0 as? MarkAnnotation }.last { $0.lines.contains { $0.insetBy(dx: -4, dy: -4).contains(point) } }?.noteId
    }

    private static func outline(of document: PDFDocument) -> [Entry] {
        var out: [Entry] = []
        func walk(_ node: PDFOutline, _ depth: Int) {
            for i in 0 ..< node.numberOfChildren {
                guard out.count < 5000, depth < 20, let child = node.child(at: i) else { return }
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = destination?.page, let title = child.label { out.append(Entry(id: out.count, title: plainArabic(title), page: document.index(for: page), depth: depth)) }
                walk(child, depth + 1)
            }
        }
        if let root = document.outlineRoot { walk(root, 0) }
        return out
    }
}

/// Between PDF page space (origin bottom-left) and the contract (0...1 of the unrotated crop box, origin top-left).
extension PDFPage {
    func norm(_ r: CGRect) -> [Double] {
        let box = bounds(for: .cropBox)
        return [(r.minX - box.minX) / box.width, (box.maxY - r.maxY) / box.height, r.width / box.width, r.height / box.height].map(Double.init)
    }
    func norm(_ p: CGPoint) -> NormPoint {
        let box = bounds(for: .cropBox)
        return NormPoint((p.x - box.minX) / box.width, (box.maxY - p.y) / box.height)
    }
    func rect(of n: [Double]) -> CGRect {
        guard n.count == 4 else { return .null }
        let box = bounds(for: .cropBox)
        return CGRect(x: box.minX + n[0] * box.width, y: box.maxY - (n[1] + n[3]) * box.height, width: n[2] * box.width, height: n[3] * box.height)
    }
}

// MARK: Drawing

/// How pages are colored now. PDFKit draws on its own threads, so this is read behind a lock.
final class PageTint: @unchecked Sendable {
    static let shared = PageTint()
    private let lock = NSLock()
    private var value: Theme?
    /// nil draws the page as it was printed.
    var theme: Theme? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private final class PageClass: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { TintedPage.self }
}

private final class TintedPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        super.draw(with: box, to: context)
        tint(context)
        // Marks belong to the drawing of the page. PDFKit paints annotations on a clear layer of their own,
        // where multiply has nothing to work on and the color hides the words.
        context.saveGState()
        transform(context, for: box)
        for mark in annotations { (mark as? PaintedMark)?.paint(in: context) }
        context.restoreGState()
    }

    private func tint(_ context: CGContext) {
        guard let theme = PageTint.shared.theme else { return }
        let area = context.boundingBoxOfClipPath
        func fill(_ mode: CGBlendMode, _ hex: UInt32) {
            context.setBlendMode(mode)
            context.setFillColor(UIColor(Color(hex: hex)).cgColor)
            context.fill(area)
        }
        context.saveGState()
        switch theme {
        case .white: break
        case .light: fill(.multiply, 0xFEFCF8)
        case .sepia: fill(.multiply, 0xF5EBD8)
        case .dark:
            // White paper becomes black, then navy. Black letters become light.
            fill(.difference, 0xFFFFFF)
            fill(.lighten, 0x0D2438)
        }
        context.restoreGState()
    }
}

/// Belongs to the drawing of its page, so it also goes over with a turning page.
protocol PaintedMark: PDFAnnotation {
    func paint(in context: CGContext)
}

private final class MarkAnnotation: PDFAnnotation, PaintedMark {
    let noteId: String
    let lines: [CGRect]
    private let kind: AnnotationType
    private let mark: AnnotationColor

    init(_ note: Annotation, rects: [CGRect]) {
        noteId = note.id
        lines = rects
        kind = note.type
        mark = note.color
        // Not .highlight: PDFKit draws that kind itself, in its own yellow.
        super.init(bounds: rects.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -2, dy: -3), forType: .stamp, withProperties: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The page paints it.
    override func draw(with _: PDFDisplayBox, in _: CGContext) {}

    func paint(in context: CGContext) {
        let dark = PageTint.shared.theme == .dark
        context.saveGState()
        if kind == .underline {
            context.setFillColor(UIColor(Color(hex: dark ? 0xEDA995 : 0x8F4C38)).cgColor)
            for r in lines { context.fill(CGRect(x: r.minX, y: r.minY - 1, width: r.width, height: 1.5)) }
        } else {
            context.setBlendMode(dark ? .lighten : .multiply)
            context.setFillColor(UIColor(Color(hex: Palette.markHex(mark, dark: dark))).cgColor)
            for r in lines { context.fill(r) }
        }
        context.restoreGState()
    }
}

struct PdfPages: UIViewRepresentable {
    let reader: PdfReader
    let theme: Theme
    let tinted: Bool
    let singlePage: Bool
    let room: Room
    let tool: InkBook.Tool?
    let fingerDraws: Bool

    func makeUIView(context _: Context) -> PagesView {
        PageTint.shared.theme = tinted ? theme : nil
        return PagesView(reader: reader, singlePage: singlePage, room: room)
    }
    func updateUIView(_ view: PagesView, context: Context) {
        view.apply(
            tint: tinted ? theme : nil, desk: UIColor(Paper.of(theme).desk), singlePage: singlePage, room: room, besideMargin: context.environment.isBesideMargin,
            tool: tool, fingerDraws: fingerDraws
        )
    }
}

final class PagesView: UIView, PDFViewDelegate, UIGestureRecognizerDelegate, PDFPageOverlayViewProvider {
    private let reader: PdfReader
    private let pdf = PDFView()
    private var laidOut = CGSize.zero
    private var singlePage: Bool
    private var room: Room
    private var besideMargin = false
    private var isDrawing = false
    /// The pen has come down, on a page or not. Without this a touch was too short to begin.
    private var hasBegun = false
    private var lastSize: Task<Void, Never>?
    private let pen = PenGesture()
    private var drawingOn: InkSheet?
    private var fingerDraws = false
    private let edges = BookEdges()
    private let sheet = PageTurnView()
    private var pictures: PagePictures?
    private let pan = TurnPan()
    private var drag: Drag?
    private let twice = UITapGestureRecognizer()
    /// Where the words of a page lie, in fractions of the page as it is shown. nil for a page without text.
    private var words: [Int: CGRect?] = [:]
    private var redraw: Task<Void, Never>?

    init(reader: PdfReader, singlePage: Bool, room: Room) {
        self.reader = reader
        self.singlePage = singlePage
        self.room = room
        super.init(frame: .zero)
        pdf.displaysAsBook = true
        pdf.displaysRTL = reader.isRTL
        pdf.displayMode = .singlePage
        pdf.pageBreakMargins = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        pdf.delegate = self
        pdf.pageOverlayViewProvider = self
        pdf.document = reader.document
        reader.view = pdf
        reader.turner = self
        addSubview(pdf)
        edges.isRTL = reader.isRTL
        addSubview(edges)
        if let sheet, let device = sheet.device {
            sheet.isRTL = reader.isRTL
            pictures = PagePictures(device: device, document: reader.document, ink: reader.ink)
            addSubview(sheet)
        }
        reader.ink.onDrawn = { [weak self] in self?.pagesChanged() }
        pan.addTarget(self, action: #selector(dragged))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pdf.addGestureRecognizer(pan)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.delegate = self
            pdf.addGestureRecognizer(swipe)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        pdf.addGestureRecognizer(tap)
        twice.addTarget(self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        twice.delegate = self
        twice.isEnabled = room != .wide
        tap.require(toFail: twice)
        pdf.addGestureRecognizer(twice)
        pen.addTarget(self, action: #selector(drew))
        pen.isEnabled = false
        pdf.addGestureRecognizer(pen)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(moved), name: .PDFViewPageChanged, object: pdf)
        center.addObserver(self, selector: #selector(selected), name: .PDFViewSelectionChanged, object: pdf)
        center.addObserver(self, selector: #selector(zoomed), name: .PDFViewScaleChanged, object: pdf)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func apply(tint: Theme?, desk: UIColor, singlePage: Bool, room: Room, besideMargin: Bool, tool: InkBook.Tool?, fingerDraws: Bool) {
        pdf.backgroundColor = desk
        let paper: UIColor = switch tint {
        case .dark: UIColor(Color(hex: 0x0D2438))
        case .sepia: UIColor(Color(hex: 0xF5EBD8))
        default: UIColor(Color(hex: 0xFEFCF8))
        }
        sheet?.desk = desk
        sheet?.paper = paper
        edges.paper = paper
        if PageTint.shared.theme != tint {
            PageTint.shared.theme = tint
            // PDFKit keeps drawn pages. Giving it the document again is the only way to have them drawn in the new color.
            pdf.document = nil
            pdf.document = reader.document
            laidOut = .zero
            pictures?.forget()
            setNeedsLayout()
        }
        if self.singlePage != singlePage || self.room != room || self.besideMargin != besideMargin {
            self.singlePage = singlePage
            self.room = room
            self.besideMargin = besideMargin
            twice.isEnabled = room != .wide
            laidOut = .zero
            setNeedsLayout()
        }
        self.fingerDraws = fingerDraws
        pen.isEnabled = tool != nil
        pen.allowedTouchTypes = (fingerDraws ? [UITouch.TouchType.pencil, .direct] : [.pencil]).map { NSNumber(value: $0.rawValue) }
        if tool != nil { pdf.clearSelection() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Asked before the size changes: a page that was whole must stay whole when a bar comes or goes.
        let enlarged = zoom > 1.05
        settling = true
        defer { settling = false }
        pdf.frame = bounds
        edges.frame = bounds
        sheet?.frame = bounds
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0 else { return }
        let before = laidOut
        laidOut = bounds.size
        sheet?.finish(fade: false)
        pictures?.forget()
        let two = !singlePage && MarginLayout.showsTwoPages(width: bounds.width, height: bounds.height, besideMargin: besideMargin) && reader.count > 1
        pdf.displayMode = two ? .twoUp : .singlePage
        if room == .wide {
            pdf.autoScales = true
            if let page = reader.document.page(at: Spread.start(of: reader.page, twoUp: two)) { pdf.go(to: page) }
        } else if before.width == bounds.width, enlarged {
            // Only the bars came or went. What the reader enlarged stays where it is.
            zoom = pdf.scaleFactor / rest(reader.opening)
        } else if let page = reader.document.page(at: reader.page) {
            zoom = 1
            pdf.go(to: page)
            land()
        }
        // SwiftUI may be in the middle of an update here.
        Task {
            reader.layout(twoUp: two)
            restEdges()
        }
        // While the margin is being dragged the size changes many times. The pictures for the next turn wait for the last one.
        lastSize?.cancel()
        lastSize = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { self?.settled() }
        }
    }

    private var isZoomedIn: Bool { room == .wide ? pdf.scaleFactor > pdf.scaleFactorForSizeToFit * 1.05 : pdf.scaleFactor > rest(reader.opening) * 1.05 }

    // MARK: Small screens
    // There the reader enlarges a page once and then reads on. So the enlargement goes along to the next page, and a finger that
    // finds no more words on its way turns the page. See ADR42.

    /// How much larger than at rest the reader wants pages.
    private var zoom: CGFloat = 1
    /// True while this view changes its own size. A new scale is then not a wish of the reader.
    private var settling = false
    private var scroll: UIScrollView? { pdf.subviews.lazy.compactMap { $0 as? UIScrollView }.first }
    private static let gap: CGFloat = 8

    /// The size a page has when nobody enlarged it: whole on an upright screen, as wide as the screen on a low one.
    private func rest(_ opening: Opening) -> CGFloat {
        guard room == .low, let page = opening.pages.first.flatMap(reader.document.page(at:)) else { return fit(opening) }
        return bounds.width / max(page.shownSize.width, 1)
    }

    /// The open page as it lies on the screen now.
    private var shown: CGRect? { pdf.currentPage.map { pdf.convert($0.bounds(for: .cropBox), from: $0) } }

    /// The words of a page, in fractions of the shown page.
    private func words(_ index: Int) -> CGRect? {
        if let known = words[index] { return known }
        var out: CGRect?
        if let page = reader.document.page(at: index), let box = page.selection(for: page.bounds(for: .cropBox))?.bounds(for: page), box.width > 1, box.height > 1 {
            let turn = Rotation(degrees: page.rotation)
            let a = page.norm(CGPoint(x: box.minX, y: box.maxY)).toDisplay(turn), b = page.norm(CGPoint(x: box.maxX, y: box.minY)).toDisplay(turn)
            out = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        words[index] = .some(out)
        return out
    }

    /// Where reading starts on a page of this size: at its top, and at the side where its lines begin.
    private func landing(_ index: Int, _ size: CGSize) -> CGPoint {
        var at = CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        if size.width > bounds.width + 1 {
            let words = words(index) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            // Lines that fit lie in the middle. Longer ones start at the edge of the screen.
            if words.width * size.width <= bounds.width { at.x = bounds.width / 2 - words.midX * size.width }
            else { at.x = reader.isRTL ? bounds.width - Self.gap - words.maxX * size.width : Self.gap - words.minX * size.width }
            at.x = min(max(at.x, bounds.width - size.width), 0)
        }
        if size.height > bounds.height - 2 * Self.gap { at.y = Self.gap }
        return at
    }

    /// Opens a page at the size the reader wants. PDFKit may choose a size of its own on the way, which is nobody's wish.
    func show(_ page: PDFPage) {
        settling = true
        pdf.go(to: page)
        land()
        settling = false
        settled()
    }

    /// Puts the open page where reading starts, at the size the reader wants.
    private func land() {
        guard room != .wide, laidOut != .zero, let page = pdf.currentPage else { return }
        let index = reader.document.index(for: page), scale = rest(Opening(at: index, count: reader.count, twoUp: false))
        pdf.minScaleFactor = min(fit(Opening(at: index, count: reader.count, twoUp: false)), scale)
        pdf.maxScaleFactor = scale * 5
        pdf.scaleFactor = scale * zoom
        pdf.layoutIfNeeded()
        guard let now = shown else { return }
        move(now.origin, to: landing(index, now.size))
    }

    /// Scrolls until what is at one point of the screen lies at another, as far as the page allows.
    private func move(_ from: CGPoint, to: CGPoint) {
        guard let scroll else { return }
        let edges = scroll.adjustedContentInset
        let low = CGPoint(x: -edges.left, y: -edges.top)
        let high = CGPoint(x: max(scroll.contentSize.width + edges.right - scroll.bounds.width, low.x), y: max(scroll.contentSize.height + edges.bottom - scroll.bounds.height, low.y))
        scroll.contentOffset = CGPoint(x: min(max(scroll.contentOffset.x + from.x - to.x, low.x), high.x), y: min(max(scroll.contentOffset.y + from.y - to.y, low.y), high.y))
    }

    /// Brings a found word into view.
    func reveal(_ found: PDFSelection) {
        guard room != .wide, let page = pdf.currentPage else { return }
        let box = pdf.convert(found.bounds(for: page), from: page)
        guard !bounds.insetBy(dx: 0, dy: 24).contains(box) else { return }
        move(CGPoint(x: box.midX, y: box.midY), to: CGPoint(x: box.width > bounds.width ? box.midX : bounds.midX, y: bounds.height / 3))
    }

    /// True when a finger moving this way would find no more words, only margin or nothing.
    private func isAtEdge(fingerGoesLeft: Bool) -> Bool {
        guard let shown else { return true }
        if shown.width <= bounds.width + 1 { return true }
        let words = words(reader.page) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return fingerGoesLeft ? shown.minX + words.maxX * shown.width <= bounds.width + 2 : shown.minX + words.minX * shown.width >= -2
    }

    /// Two taps: the lines fill the width, without the margins of the paper. Two more: the page as it was.
    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        guard !pen.isEnabled, let shown, let page = pdf.currentPage else { return }
        sheet?.finish(fade: false)
        let at = tap.location(in: self), wasIn = isZoomedIn, scale = rest(reader.opening)
        let part = CGPoint(x: (at.x - shown.minX) / shown.width, y: (at.y - shown.minY) / shown.height)
        let index = reader.document.index(for: page)
        zoom = 1
        if !wasIn {
            let lines = (words(index)?.width ?? 0) * page.shownSize.width * scale
            let filled = lines > 0 ? (bounds.width - 2 * Self.gap) / lines : 0
            // Margins too thin to matter: enlarge by a fixed step instead.
            zoom = filled < 1.12 ? 1.8 : min(filled, 2.5)
        }
        pdf.clearSelection()
        pdf.scaleFactor = scale * zoom
        pdf.layoutIfNeeded()
        guard let now = self.shown else { return }
        let start = landing(index, now.size)
        move(CGPoint(x: now.minX, y: now.minY + part.y * now.height), to: CGPoint(x: start.x, y: wasIn ? start.y + part.y * now.height : at.y))
        reader.onSign()
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        // When zoomed in, a finger moves the page instead of turning it. With a tool in hand it draws.
        // Paper follows the finger instead, see `dragged`.
        guard style != .curl, room == .wide ? !isZoomedIn : isAtEdge(fingerGoesLeft: swipe.direction == .left), !(pen.isEnabled && fingerDraws) else { return }
        reader.turn(forward: (swipe.direction == .left) != reader.isRTL)
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: pdf)
        reader.onSign()
        guard !pen.isEnabled else { return }
        let page = pdf.page(for: point, nearest: false)
        if let page, let sheet = reader.margin.sheet(at: pdf.convert(point, to: page), on: page) {
            reader.margin.tapped = sheet
            return
        }
        if let page, let note = reader.note(at: pdf.convert(point, to: page), on: page) { return reader.tapped = note }
        // The first tap after a selection only takes the selection away. A link does its own work.
        guard room != .wide, reader.picked == nil, page?.annotation(at: page.map { pdf.convert(point, to: $0) } ?? .zero)?.type != "Link" else { return }
        if let forward = side(point) { reader.turn(forward: forward) } else { reader.onMiddle() }
    }

    /// The outer fifths of a page that nobody enlarged turn it, like the edges of a book in the hand.
    private func side(_ point: CGPoint) -> Bool? {
        guard !isZoomedIn else { return nil }
        let x = point.x / max(bounds.width, 1)
        return x < 0.2 ? reader.isRTL : x > 0.8 ? !reader.isRTL : nil
    }

    @objc private func selected() {
        // Asking PDFKit about its selection while it reports a change can start a second report.
        Task { reader.selectionChanged() }
    }

    @objc private func moved() {
        // While this view lays itself out, or the reader has not heard yet how many pages lie open, nobody has moved.
        guard laidOut != .zero, !settling, (pdf.displayMode == .twoUp) == reader.twoUp, let page = pdf.currentPage else { return }
        reader.viewMoved(to: reader.document.index(for: page))
    }

    @objc private func zoomed() {
        restEdges()
        for sheet in reader.ink.sheets.allObjects { sheet.sharpen(zoom: pdf.scaleFactor) }
        guard room != .wide, laidOut != .zero, !settling else { return }
        zoom = max(pdf.scaleFactor / rest(reader.opening), 1)
        // The pictures for the turning paper have the old size. New ones wait until the fingers are done.
        redraw?.cancel()
        redraw = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, sheet?.isTurning != true else { return }
            pagesChanged()
        }
    }

    // MARK: Turning

    /// A finger that holds a page.
    private struct Drag {
        var forward: Bool
        var start: Double
        /// How far the edge goes for each point of the finger, so any starting place can finish the turn.
        var gain: Double
        var lean: Double
    }

    private var style: TurnStyle {
        let wanted = Preferences.shared.turnStyle
        #if DEBUG
        if wanted == .curl, ProcessInfo.processInfo.environment["FOLIO_TEST_REDUCE_MOTION"] != nil { return .fade }
        #endif
        if wanted == .curl { return UIAccessibility.isReduceMotionEnabled || sheet?.isReady != true ? .fade : .curl }
        return wanted
    }

    /// Where PDFKit puts these pages when it shows them whole.
    private func frame(of opening: Opening, scale: CGFloat) -> BookFrame {
        func size(_ index: Int?) -> CGSize {
            guard let index, let page = reader.document.page(at: index) else { return .zero }
            return CGSize(width: page.shownSize.width * scale, height: page.shownSize.height * scale)
        }
        var out = BookFrame()
        out.behind = size(opening.behind)
        out.ahead = size(opening.ahead)
        let left = (bounds.width - out.behind.width - out.ahead.width) / 2
        out.hinge = left + (reader.isRTL ? out.ahead.width : out.behind.width)
        out.middle = bounds.height / 2
        if room != .wide, let index = opening.pages.first {
            // Enlarged pages do not lie in the middle: this one is where the finger left it, the others where reading starts.
            let at = opening == reader.opening ? shown?.origin ?? .zero : landing(index, out.ahead)
            out.hinge = at.x + (reader.isRTL ? out.ahead.width : 0)
            out.middle = at.y + out.ahead.height / 2
        }
        if reader.twoUp {
            // About a twentieth of a millimetre for a leaf, but never so thick that it becomes decoration.
            let depth = min(3 + CGFloat(reader.count) * 0.03, 12), done = CGFloat(opening.pages.first ?? 0) / CGFloat(max(reader.count - 1, 1))
            out.read = opening.behind == nil ? 0 : (depth * done).rounded()
            out.left = opening.ahead == nil ? 0 : (depth * (1 - done)).rounded()
        }
        return out
    }

    private func fit(_ opening: Opening) -> CGFloat {
        let sizes = opening.pages.compactMap { reader.document.page(at: $0)?.shownSize }
        guard let height = sizes.map(\.height).max(), height > 0, bounds.height > 24 else { return 1 }
        return min((bounds.height - 24) / height, bounds.width / max(sizes.map(\.width).reduce(0, +), 1))
    }

    /// The real place of the open pages, and the expected place of others on the same terms.
    private func frames(_ from: Opening, _ to: Opening) -> (BookFrame, BookFrame) {
        let ratio = pdf.scaleFactor / max(rest(reader.opening), 0.0001)
        return (frame(of: from, scale: rest(from) * ratio), frame(of: to, scale: rest(to) * ratio))
    }

    private func restEdges() {
        guard bounds.width > 0 else { return }
        edges.twoUp = reader.twoUp
        let book = isZoomedIn ? nil : frame(of: reader.opening, scale: pdf.scaleFactor)
        edges.book = book
        UIView.animate(withDuration: 0.15) { self.edges.alpha = book == nil ? 0 : 1 }
    }

    /// The pages lie still. Draws the neighbours, so the next turn starts without waiting.
    func settled() {
        restEdges()
        #if DEBUG
        TurnProbe.shared.zoom = Double(pdf.scaleFactor / rest(reader.opening))
        #endif
        guard style == .curl, let pictures, laidOut != .zero else { return }
        let near = [reader.opening] + [reader.opening(forward: true), reader.opening(forward: false)].compactMap { $0 }
        pictures.keep(only: Set(near.flatMap(\.pages)))
        for opening in near {
            let book = frames(opening, opening).0
            if let i = opening.behind { pictures.prepare(i, size: book.behind, scale: traitCollection.displayScale) }
            if let i = opening.ahead { pictures.prepare(i, size: book.ahead, scale: traitCollection.displayScale) }
        }
    }

    /// Ink, notes or colors changed.
    func pagesChanged() {
        pictures?.forget()
        settled()
    }

    /// A jump replaces a turn that is still under way.
    func stop() { sheet?.finish(fade: false) }

    private func scene(forward: Bool) -> PageTurnView.Scene? {
        guard let other = reader.opening(forward: forward), let pictures else { return nil }
        let from = forward ? reader.opening : other, to = forward ? other : reader.opening
        let (a, b) = frames(from, to)
        guard let front = from.ahead else { return nil }
        let scale = traitCollection.displayScale
        return PageTurnView.Scene(
            from: from, to: to, fromFrame: a, toFrame: b, twoUp: reader.twoUp, sheet: a.ahead,
            front: pictures.picture(front, size: a.ahead, scale: scale),
            back: to.behind.flatMap { pictures.picture($0, size: b.behind, scale: scale) },
            behind: from.behind.flatMap { pictures.picture($0, size: a.behind, scale: scale) },
            ahead: to.ahead.flatMap { pictures.picture($0, size: b.ahead, scale: scale) }
        )
    }

    /// With two pages open there is no telling where an enlarged sheet would come down.
    private var canCurl: Bool { room != .wide || !isZoomedIn }

    /// A whole turn without a finger.
    func turn(forward: Bool) {
        // Pressing again before the paper lands: that page is down, the next one lifts.
        drag = nil
        sheet?.finish(fade: false, keep: style == .curl && canCurl)
        switch style {
        case .none: reader.commit(forward: forward, seconds: 0.3)
        case .fade:
            let old = !canCurl ? nil : pdf.snapshotView(afterScreenUpdates: false)
            if let old {
                old.frame = pdf.frame
                insertSubview(old, aboveSubview: edges)
            }
            reader.commit(forward: forward, seconds: 0.3)
            UIView.animate(withDuration: 0.25, delay: 0.04) { old?.alpha = 0 } completion: { _ in old?.removeFromSuperview() }
        case .curl:
            guard canCurl, let sheet, let scene = scene(forward: forward) else {
                sheet?.finish(fade: false)
                return reader.commit(forward: forward, seconds: 0.3)
            }
            let width = Double(scene.sheet.width), seconds = 0.72
            sheet.begin(scene, edge: forward ? width : -width, grab: Double(scene.sheet.height) * 0.85, slant: 0.32)
            sheet.glide(to: forward ? -width : width, speed: 0, seconds: seconds, landing: 0.7) {}
            reader.commit(forward: forward, seconds: seconds) { sheet.covered($0) }
        }
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        guard let sheet else { return }
        // Along the way of reading: positive opens the book further back.
        let way = reader.isRTL ? -1.0 : 1.0
        let moved = pan.translation(in: self), speed = Double(pan.velocity(in: self).x) * way
        switch pan.state {
        case .began:
            sheet.finish(fade: false, keep: true)
            pdf.clearSelection()
            let forward = speed == 0 ? Double(moved.x) * way < 0 : speed < 0
            guard reader.canTurn(forward: forward), let scene = scene(forward: forward) else { return sheet.finish(fade: false) }
            if room != .wide, let mine = scroll?.panGestureRecognizer {
                // The paper has the finger now. The page below must not slide along.
                mine.isEnabled = false
                mine.isEnabled = true
            }
            let width = Double(scene.sheet.width), at = pan.location(in: self)
            let finger = (Double(at.x) - Double(scene.fromFrame.hinge)) * way
            // With one page on a small screen the finger cannot follow the paper past the spine, only as far as the glass goes.
            let room = forward ? finger + (self.room == .wide ? width : 0) : width - finger
            let grab = min(max(Double(at.y) - Double(scene.fromFrame.middle) + Double(scene.sheet.height) / 2, 0), Double(scene.sheet.height))
            drag = Drag(forward: forward, start: forward ? width : -width, gain: min(max(2 * width / max(room, 1), 1), 1.7), lean: (grab / Double(scene.sheet.height) * 2 - 1) * 0.3)
            sheet.begin(scene, edge: drag!.start, grab: grab, slant: drag!.lean)
            reader.onSign()
        case .changed:
            guard let drag, let scene = sheet.scene else { return }
            let width = Double(scene.sheet.width)
            let edge = min(max(drag.start + Double(moved.x) * way * drag.gain, -width), width)
            sheet.move(edge: edge, slant: drag.lean - Double(moved.y) / max(width - edge, 0.25 * width) * 0.6)
        case .ended, .cancelled, .failed:
            guard let drag, let scene = sheet.scene else { return }
            self.drag = nil
            let width = Double(scene.sheet.width), edge = sheet.edgeNow
            // UIKit reports the last speed even after the finger has rested.
            let fast = self.pan.held > 0.1 ? 0 : speed * drag.gain
            let onward = drag.forward ? -fast : fast, done = abs(edge - drag.start) / (2 * width)
            let turned = onward > 350 || (done > 0.35 && onward > -350)
            let commits = pan.state == .ended && turned
            let end = commits == drag.forward ? -width : width
            // As fast as the finger, within what paper can do.
            let seconds = min(max(abs(end - edge) / max(abs(fast), 2 * width / 0.7) * 1.25, 0.2), 0.7)
            sheet.glide(to: end, speed: fast, seconds: seconds, landing: commits ? 0.7 : 0.2) {}
            if commits { reader.commit(forward: drag.forward, seconds: seconds) { sheet.covered($0) } }
        default: break
        }
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === pan else { return super.gestureRecognizerShouldBegin(gesture) }
        guard style == .curl, canCurl, !(pen.isEnabled && fingerDraws), !reader.ink.isWriting else { return false }
        let speed = pan.velocity(in: self)
        guard abs(speed.x) > abs(speed.y) * 1.2 else { return false }
        if room != .wide, !isAtEdge(fingerGoesLeft: speed.x < 0) { return false }
        // The handles of a selection are dragged too.
        if let selection = pdf.currentSelection {
            let at = pan.location(in: pdf)
            if selection.pages.contains(where: { pdf.convert(selection.bounds(for: $0), from: $0).insetBy(dx: -70, dy: -70).contains(at) }) { return false }
        }
        return reader.canTurn(forward: (speed.x < 0) != reader.isRTL)
    }

    // MARK: Ink

    func pdfView(_: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        let sheet = InkSheet(book: reader.ink, page: reader.document.index(for: page), rotation: Rotation(degrees: page.rotation))
        sheet.sharpen(zoom: pdf.scaleFactor)
        reader.ink.sheets.add(sheet)
        return sheet
    }

    @objc private func drew(_ pen: PenGesture) {
        func points(on page: PDFPage) -> [[Double]] {
            pen.fresh.map { touch in
                let n = page.norm(pdf.convert(touch.point, to: page))
                return [min(max(n.x, 0), 1), min(max(n.y, 0), 1), touch.pressure]
            }
        }
        func begin() {
            guard !reader.ink.isWriting, let start = pen.fresh.first, let page = pdf.page(for: start.point, nearest: false) else { return }
            let index = reader.document.index(for: page)
            drawingOn = reader.ink.sheets.allObjects.first { $0.page == index && $0.window != nil }
            isDrawing = true
            reader.ink.begin(on: .page(index), points(on: page))
        }
        switch pen.state {
        case .began:
            hasBegun = true
            begin()
        case .changed:
            guard let index = drawingOn?.page, let page = reader.document.page(at: index) else { return }
            reader.ink.extend(points(on: page))
        default:
            // A tap so short that it never began: a dot.
            if pen.state == .ended, !hasBegun { begin() }
            hasBegun = false
            // The stroke may be on the margin, where another hand is writing.
            guard isDrawing else { return }
            if pen.state == .ended { reader.ink.end() } else { reader.ink.cancel() }
            isDrawing = false
            drawingOn = nil
        }
        reader.onSign()
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Only in the middle, so a tap at the edge turns the page without waiting for a second one.
        gesture !== twice || side(touch.location(in: pdf)) == nil
    }

    /// PDFKit has two taps of its own. They go back to the whole page without telling anyone, so ours come first.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === twice && twice.isEnabled && (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !(other is PenGesture) }

    func pdfViewWillClick(onLink _: PDFView, with url: URL) {
        // A book must not leave the app by itself, and must not start other apps through their own schemes.
        if ["http", "https"].contains(url.scheme?.lowercased()) { reader.link = url }
    }
}
