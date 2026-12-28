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

    let document: PDFDocument
    let isRTL: Bool
    let contents: [Entry]
    var count: Int { document.pageCount }
    /// First page of the open spread.
    private(set) var page: Int
    private(set) var twoUp = false
    /// A web address in the book that was tapped. Nothing opens until the reader agrees.
    var link: URL?
    @ObservationIgnored var onMove: (Int, Int) -> Void = { _, _ in }
    @ObservationIgnored weak var view: PDFView?

    init(document: PDFDocument, isRTL: Bool, page: Int) {
        self.document = document
        self.isRTL = isRTL
        self.page = page
        contents = Self.outline(of: document)
    }

    var pageLabel: LocalizedStringKey {
        let open = Spread.pages(at: page, count: count, twoUp: twoUp)
        return open.count > 1 ? "Pages \(open.lowerBound + 1)–\(open.upperBound + 1) of \(count)" : "Page \(open.lowerBound + 1) of \(count)"
    }

    private func target(forward: Bool) -> Int? {
        forward ? Spread.next(after: page, count: count, twoUp: twoUp) : Spread.previous(before: page, twoUp: twoUp)
    }
    func canTurn(forward: Bool) -> Bool { target(forward: forward) != nil }
    func turn(forward: Bool) { if let to = target(forward: forward) { go(to: to) } }

    func go(to wanted: Int) {
        let to = Spread.start(of: min(max(wanted, 0), count - 1), twoUp: twoUp)
        if let sheet = document.page(at: to) { view?.go(to: sheet) }
        guard to != page else { return }
        page = to
        view?.clearSelection()
        onMove(page, count)
    }

    func show(_ result: PageHit) {
        go(to: result.pageIndex)
        let range = NSRange(location: result.hit.start, length: result.hit.end - result.hit.start)
        guard let found = document.page(at: result.pageIndex)?.selection(for: range) else { return }
        found.color = UIColor(Palette.brass).withAlphaComponent(0.45)
        view?.highlightedSelections = [found]
    }

    /// Turning the iPad changes how many pages lie open, never the place in the book.
    func layout(twoUp now: Bool) {
        guard now != twoUp else { return }
        twoUp = now
        go(to: page)
    }

    /// PDFKit moved on its own, for example through a link inside the book.
    func viewMoved(to index: Int) {
        guard !Spread.pages(at: page, count: count, twoUp: twoUp).contains(index) else { return }
        page = Spread.start(of: index, twoUp: twoUp)
        onMove(page, count)
    }

    private static func outline(of document: PDFDocument) -> [Entry] {
        var out: [Entry] = []
        func walk(_ node: PDFOutline, _ depth: Int) {
            for i in 0 ..< node.numberOfChildren {
                guard out.count < 5000, depth < 20, let child = node.child(at: i) else { return }
                let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
                if let page = destination?.page, let title = child.label { out.append(Entry(id: out.count, title: title, page: document.index(for: page), depth: depth)) }
                walk(child, depth + 1)
            }
        }
        if let root = document.outlineRoot { walk(root, 0) }
        return out
    }
}

struct PdfPages: UIViewRepresentable {
    let reader: PdfReader

    func makeUIView(context: Context) -> PagesView { PagesView(reader: reader) }
    func updateUIView(_ view: PagesView, context: Context) {}
}

final class PagesView: UIView, PDFViewDelegate, UIGestureRecognizerDelegate {
    private let reader: PdfReader
    private let pdf = PDFView()
    private var laidOut = CGSize.zero

    init(reader: PdfReader) {
        self.reader = reader
        super.init(frame: .zero)
        pdf.displaysAsBook = true
        pdf.displaysRTL = reader.isRTL
        pdf.displayMode = .singlePage
        pdf.backgroundColor = UIColor(Palette.desk)
        pdf.pageBreakMargins = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 0)
        pdf.delegate = self
        pdf.document = reader.document
        reader.view = pdf
        addSubview(pdf)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            swipe.delegate = self
            pdf.addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: .PDFViewPageChanged, object: pdf)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        pdf.frame = bounds
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0 else { return }
        laidOut = bounds.size
        let two = bounds.width > bounds.height * 1.1 && reader.count > 1
        pdf.displayMode = two ? .twoUp : .singlePage
        pdf.autoScales = true
        if let page = reader.document.page(at: Spread.start(of: reader.page, twoUp: two)) { pdf.go(to: page) }
        // SwiftUI may be in the middle of an update here.
        Task { reader.layout(twoUp: two) }
    }

    private var isZoomedIn: Bool { pdf.scaleFactor > pdf.scaleFactorForSizeToFit * 1.05 }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        // When zoomed in, a finger moves the page instead of turning it.
        guard !isZoomedIn else { return }
        reader.turn(forward: (swipe.direction == .left) != reader.isRTL)
    }

    @objc private func moved() {
        guard laidOut != .zero, let page = pdf.currentPage else { return }
        reader.viewMoved(to: reader.document.index(for: page))
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    func pdfViewWillClick(onLink _: PDFView, with url: URL) {
        // A book must not leave the app by itself, and must not start other apps through their own schemes.
        if ["http", "https"].contains(url.scheme?.lowercased()) { reader.link = url }
    }
}
