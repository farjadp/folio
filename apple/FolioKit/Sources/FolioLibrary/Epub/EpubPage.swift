import FolioCore
import Foundation
import WebKit

/// How the text is set. Changing it never changes a place in the book.
public struct EpubLook: Hashable, Sendable {
    public enum Face: String, CaseIterable, Sendable { case book, vazirmatn, amiri, serif }
    public var twoUp = false
    /// Points between the text and the edge of its page.
    public var margin = 48.0
    public var size = 20.0
    /// 0 keeps the book's own value.
    public var lineHeight = 0.0
    public var face = Face.book
    public var paper = "#fefcf8"
    public var text = "#35332f"
    public var muted = "#615e59"
    /// The book's own colors cannot be read on this paper.
    public var recolors = false
    public init() {}

    func values(rtl: Bool) -> [String: Any] {
        ["two": twoUp, "pad": margin, "size": size, "line": lineHeight, "font": face.rawValue, "rtl": rtl, "locale": rtl ? "fa" : "en", "recolor": recolors,
         "colors": ["paper": paper, "text": text, "muted": muted]]
    }
}

/// One sheet of book text: a web view that shows one chapter at a time, cut into pages.
///
/// The book is hostile. Its files are parsed without running, rebuilt from an allowlist, and shown in a page where
/// scripts are off, the network is blocked twice (page policy and rule list), leaving the page is refused,
/// and the only files that exist are pictures and fonts of this one book.
@MainActor
public final class EpubPage: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    public struct Mark: Hashable, Sendable {
        public enum Kind: String, Sendable { case highlight, underline, sheet }
        public var id: String?
        public var range: Range<Int>
        public var kind: Kind
        public var color: String
        public init(id: String?, range: Range<Int>, kind: Kind, color: String) {
            self.id = id
            self.range = range
            self.kind = kind
            self.color = color
        }
    }
    public struct Place: Hashable, Sendable {
        /// Which opening of the chapter: one page, or two that lie side by side.
        public var opening: Int
        public var count: Int
        /// Offset of the first letter on it.
        public var start: Int
    }
    public enum Hit: Hashable, Sendable { case none, mark(String), web(URL), place(href: String, fragment: String?, isNote: Bool) }
    public struct Failed: Error { public init() {} }

    public let view: WKWebView
    public let book: EpubBook
    private let isRTL: Bool
    private let font: @Sendable (String) -> Data?
    public private(set) var chapter: Int?
    public private(set) var openings = 1
    /// Offsets of the anchors asked for when the chapter was loaded.
    public private(set) var anchors: [String: Int] = [:]
    /// The system ended the page's process, usually because of memory. The chapter must be loaded again.
    public var onCrash: () -> Void = {}
    /// The selection may have changed.
    public var onSelect: () -> Void = {}

    private static let world = WKContentWorld.world(name: "folio")
    private var ready: Task<Void, Error>?
    private var opened: CheckedContinuation<Void, Error>?
    private var answering: Set<ObjectIdentifier> = []

    /// `font` gives the bytes of the app's own fonts by file name.
    public init(book: EpubBook, isRTL: Bool, font: @escaping @Sendable (String) -> Data? = { _ in nil }) {
        self.book = book
        self.isRTL = isRTL
        self.font = font
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.defaultWebpagePreferences.allowsContentJavaScript = false
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        setup.mediaTypesRequiringUserActionForPlayback = .all
        #if os(iOS)
        setup.dataDetectorTypes = []
        setup.allowsInlineMediaPlayback = false
        #endif
        let relay = Relay()
        setup.setURLSchemeHandler(relay, forURLScheme: "folio-book")
        setup.userContentController.add(relay, contentWorld: Self.world, name: "folio")
        setup.userContentController.addUserScript(WKUserScript(source: Self.file("page.js"), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 800), configuration: setup)
        super.init()
        relay.page = self
        view.navigationDelegate = self
        view.allowsLinkPreview = false
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        #endif
    }

    /// The configuration keeps its handlers alive; this one lets go of the page.
    private final class Relay: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
        weak var page: EpubPage?
        func webView(_ view: WKWebView, start task: any WKURLSchemeTask) { page?.webView(view, start: task) }
        func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) { page?.webView(view, stop: task) }
        func userContentController(_: WKUserContentController, didReceive _: WKScriptMessage) { page?.onSelect() }
    }

    private static func file(_ name: String) -> String {
        Bundle.module.url(forResource: "Page/\(name)", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    // MARK: Opening the page

    private static let rules = """
    [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^folio-book://"},"action":{"type":"ignore-previous-rules"}},
     {"trigger":{"url-filter":"^data:image/"},"action":{"type":"ignore-previous-rules"}}]
    """

    private func open() async throws {
        if ready == nil {
            ready = Task {
                // Without the rules there is no page at all, rather than a page with one guard less.
                let store = WKContentRuleListStore.default()!
                var list = try? await store.contentRuleList(forIdentifier: "folio-book-1")
                if list == nil { list = try await store.compileContentRuleList(forIdentifier: "folio-book-1", encodedContentRuleList: Self.rules) }
                guard let list else { throw Failed() }
                view.configuration.userContentController.removeAllContentRuleLists()
                view.configuration.userContentController.add(list)
                try await withCheckedThrowingContinuation { opened = $0; view.load(URLRequest(url: URL(string: "folio-book://page/shell.html")!)) }
            }
        }
        do { try await ready?.value } catch {
            ready = nil
            throw error
        }
    }

    public func webView(_: WKWebView, didFinish _: WKNavigation!) {
        opened?.resume()
        opened = nil
    }
    public func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) { fail(error) }
    public func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) { fail(error) }
    private func fail(_ error: Error) {
        opened?.resume(throwing: error)
        opened = nil
    }
    public func webViewWebContentProcessDidTerminate(_: WKWebView) {
        ready = nil
        chapter = nil
        fail(Failed())
        onCrash()
    }
    /// The page never leaves itself. Links are followed by the app, after a tap.
    public func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "folio-book://page/shell.html" && opened != nil ? .allow : .cancel
    }

    // MARK: Files

    public func webView(_: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
        answering.insert(id)
        let name = String(url.path(percentEncoded: false).dropFirst()), book = book, font = font
        Task {
            let found: (data: Data, type: String)? = switch url.host() {
            case "page": switch name {
                case "shell.html": (Data(Self.file(name).utf8), "text/html")
                case "page.css": (Data(Self.file(name).utf8), "text/css")
                default: nil
                }
            case "font": font(name).map { ($0, "font/ttf") }
            // Unpacking a large picture must not hold up a turning page.
            case "book": await Task.detached { book.resource(name) }.value
            default: nil
            }
            // The page may have moved on meanwhile; answering then is an error.
            guard answering.remove(id) != nil else { return }
            guard let found, let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
                "Content-Type": found.type, "Content-Length": "\(found.data.count)", "Access-Control-Allow-Origin": "*", "X-Content-Type-Options": "nosniff",
            ]) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            task.didReceive(head)
            task.didReceive(found.data)
            task.didFinish()
        }
    }
    public func webView(_: WKWebView, stop task: any WKURLSchemeTask) { answering.remove(ObjectIdentifier(task)) }

    // MARK: Chapters

    @discardableResult
    private func call(_ script: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: Self.world)
    }

    /// Puts a chapter on the page. `ids` are anchors whose place in the text is wanted.
    public func load(_ index: Int, look: EpubLook, title: String, ids: [String] = []) async throws {
        try await open()
        let href = book.spine[index].href
        // A chapter that cannot be read is an empty page. The rest of the book stays open.
        let source = book.text(href) ?? ""
        let wanted = try await call("return folio.prepare(source, href, lang)", ["source": source, "href": href, "lang": book.language]) as? [String] ?? []
        let sheets = wanted.map { $0.isEmpty ? "" : book.text($0) ?? "" }
        try await sized()
        let made = try await call("return await folio.mount(sheets, look, title, rtl, ids)", ["sheets": sheets, "look": look.values(rtl: isRTL), "title": title, "rtl": isRTL, "ids": ids]) as? [String: Any]
        guard let made, let pages = made["pages"] as? Int else { throw Failed() }
        openings = pages
        anchors = made["ids"] as? [String: Int] ?? [:]
        chapter = index
    }

    /// The text of a chapter, the space in which locators count. Shows nothing.
    public func text(of index: Int) async throws -> String {
        try await open()
        let href = book.spine[index].href
        guard let source = book.text(href) else { return "" }
        return try await call("return folio.text(source, href, lang)", ["source": source, "href": href, "lang": book.language]) as? String ?? ""
    }

    public func restyle(_ look: EpubLook) async throws {
        try await sized()
        openings = try await call("return await folio.style(look)", ["look": look.values(rtl: isRTL)]) as? Int ?? 1
    }

    /// The web process hears of a new size later than the view. Pages cut before that belong to the old paper, and the reader would lose the place.
    /// The body is measured, which fills the window: `innerHeight` is already new while the page still lies in its old size.
    private func sized() async throws {
        for _ in 0 ..< 100 {
            guard let now = try await call("return [document.body.clientWidth, document.body.clientHeight]") as? [Double], now.count == 2 else { return }
            if abs(now[0] - view.bounds.width) < 1.5, abs(now[1] - view.bounds.height) < 1.5 { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Names for the running head, each from its offset on.
    public func setLabels(_ labels: [(at: Int, label: String)]) async throws { try await call("folio.labels(list)", ["list": labels.map { ["at": $0.at, "label": $0.label] as [String: Any] }]) }

    public func setMarks(_ marks: [Mark]) async throws {
        try await call("folio.marks(list)", ["list": marks.map { m in
            ["id": m.id ?? "", "start": m.range.lowerBound, "end": m.range.upperBound, "kind": m.kind.rawValue, "color": m.color] as [String: Any]
        }])
    }

    @discardableResult
    public func show(opening: Int) async throws -> Place {
        guard let r = try await call("return folio.show(to)", ["to": opening]) as? [String: Any], let page = r["page"] as? Int, let count = r["pages"] as? Int, let start = r["start"] as? Int
        else { throw Failed() }
        return Place(opening: page, count: count, start: start)
    }
    public func opening(at offset: Int) async throws -> Int { try await call("return folio.openingAt(at)", ["at": offset]) as? Int ?? 0 }
    public func opening(ofId id: String) async throws -> Int { try await call("return folio.openingOfId(id)", ["id": id]) as? Int ?? 0 }

    // MARK: Touch

    public func selection() async -> Range<Int>? {
        guard let r = try? await call("return folio.selection()") as? [String: Any], let a = r["start"] as? Int, let b = r["end"] as? Int, a < b else { return nil }
        return a ..< b
    }
    public func select(_ range: Range<Int>) async throws { try await call("folio.select(a, b)", ["a": range.lowerBound, "b": range.upperBound]) }
    public func unselect() async { _ = try? await call("folio.unselect()") }

    public func hit(_ point: CGPoint) async -> Hit {
        guard let r = try? await call("return folio.hit(x, y)", ["x": point.x, "y": point.y]) as? [String: Any] else { return .none }
        if let id = r["mark"] as? String { return .mark(id) }
        if let target = r["internal"] as? String { return Self.target(target, isNote: r["note"] as? Bool ?? false) }
        // A book must not start other apps through their own schemes.
        if let address = r["external"] as? String, let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()) { return .web(url) }
        return .none
    }
    private static func target(_ target: String, isNote: Bool) -> Hit {
        let parts = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return .place(href: parts[0], fragment: parts.count > 1 ? parts[1] : nil, isNote: isNote)
    }

    /// The words of a footnote, from this chapter or another file of the book.
    public func passage(href: String, fragment: String) async -> String {
        let here = chapter.map { book.spine[$0].href } == href
        guard let source = here ? "" : book.text(href) else { return "" }
        return (try? await call("return folio.passage(source, href, id)", ["source": source, "href": href, "id": fragment]) as? String) ?? ""
    }
}
