import FolioCore
import FolioLibrary
import UIKit
import WebKit

// MARK: Tools

let books = Bundle.main.resourceURL!.appending(path: "books")
let documents = URL.documentsDirectory
func say(_ s: String) {
    print(s)
    fflush(stdout)
}
func ms(_ from: ContinuousClock.Instant) -> Double { Double((ContinuousClock.now - from).components.attoseconds) / 1e15 + Double((ContinuousClock.now - from).components.seconds) * 1000 }
func f(_ x: Double) -> String { String(format: "%.1f", x) }
/// Median and the value 95 of 100 stay under.
func spread(_ v: [Double]) -> String {
    let s = v.sorted()
    return s.isEmpty ? "-" : "median \(f(s[s.count / 2])) p95 \(f(s[min(s.count - 1, Int(Double(s.count) * 0.95))])) max \(f(s.last!))"
}
/// Memory the system charges to a process, in MB. On the simulator a page's process is an ordinary one of this user.
func footprint(_ pid: pid_t = getpid()) -> Double {
    typealias Call = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    let call = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_pid_rusage"), to: Call.self)
    var info = [UInt64](repeating: 0, count: 64)
    // ri_phys_footprint is the ninth word of rusage_info_v2: 16 bytes of uuid, then seven others before it.
    return call(pid, 2, &info) == 0 ? Double(info[9]) / 1_048_576 : -1
}
func font(_ name: String) -> Data? { try? Data(contentsOf: Bundle.main.resourceURL!.appending(path: name)) }

func longest(_ book: EpubBook) -> Int { book.spine.indices.max { book.spine[$0].size < book.spine[$1].size } ?? 0 }

// MARK: WKWebView with columns

@MainActor func web(_ name: String, in window: UIWindow) async throws {
    let start = ContinuousClock.now
    let book = try EpubBook(url: books.appending(path: name))
    let parsed = ms(start)
    let page = EpubPage(book: book, isRTL: book.readingDirection == .rtl, font: { font($0) })
    page.view.frame = window.bounds
    window.rootViewController!.view.addSubview(page.view)
    defer { page.view.removeFromSuperview() }
    var look = EpubLook()
    look.twoUp = window.bounds.width > window.bounds.height
    look.face = page.book.readingDirection == .rtl ? .vazirmatn : .serif
    let middle = longest(book)
    _ = try await page.text(of: 0)
    let ready = ms(start)
    try await page.load(middle, look: look, title: book.title)
    _ = try await page.show(opening: 0)
    let opened = ms(start)
    var again: [Double] = []
    for i in 0 ..< min(8, book.spine.count) {
        let t = ContinuousClock.now
        try await page.load((middle + i) % book.spine.count, look: look, title: book.title)
        again.append(ms(t))
    }
    try await page.load(middle, look: look, title: book.title)
    say("WEB \(name): book \(f(parsed)) ms, page ready \(f(ready)) ms, first page \(f(opened)) ms, chapter \(spread(again)) ms, openings \(page.openings)")

    // Turning: the page moves, then its picture is taken for the paper.
    var moves: [Double] = [], pictures: [Double] = []
    var starts: [Int] = []
    for i in 0 ..< min(60, page.openings) {
        var t = ContinuousClock.now
        starts.append(try await page.show(opening: i).start)
        moves.append(ms(t))
        t = ContinuousClock.now
        let setup = WKSnapshotConfiguration()
        setup.afterScreenUpdates = true
        _ = try await page.view.takeSnapshot(configuration: setup)
        pictures.append(ms(t))
    }
    say("  move \(spread(moves)) ms; picture \(spread(pictures)) ms")

    // The same settings must give the same pages.
    try await page.load((middle + 1) % book.spine.count, look: look, title: book.title)
    try await page.load(middle, look: look, title: book.title)
    var same = true
    for (i, at) in starts.enumerated() where try await page.show(opening: i).start != at { same = false }
    say("  same pages after loading again: \(same); strictly forward: \(zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 })")

    // Search over the whole book, in the text that places count in.
    var t = ContinuousClock.now
    var texts: [String] = []
    for i in book.spine.indices { texts.append(try await page.text(of: i)) }
    let read = ms(t)
    t = ContinuousClock.now
    let word = book.readingDirection == .rtl ? "نشان‌دار" : "marked sentence"
    let found = texts.reduce(0) { $0 + searchText($1, word, limit: 500).count }
    say("  text of \(texts.count) files, \(texts.reduce(0) { $0 + $1.utf16.count }) units: \(f(read)) ms; search \(f(ms(t))) ms, \(found) found")

    // Places after every change of setting.
    let text = texts[middle] as NSString
    let offsets = (0 ..< 40).map { $0 * (text.length - 1) / 40 }.filter { !(UnicodeScalar(text.character(at: $0)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false) }
    var changes: [(String, EpubLook, CGSize)] = []
    var big = look; big.size = 30; changes.append(("size 30", big, window.bounds.size))
    var other = look; other.face = .amiri; other.lineHeight = 2; changes.append(("Amiri, line 2", other, window.bounds.size))
    var wide = look; wide.margin = 96; changes.append(("margin 96", wide, window.bounds.size))
    var night = look; night.paper = "#111111"; night.text = "#dddddd"; night.recolors = true; changes.append(("night", night, window.bounds.size))
    var turned = look; turned.twoUp.toggle(); changes.append(("rotated", turned, CGSize(width: window.bounds.height, height: window.bounds.width)))
    changes.append(("back", look, window.bounds.size))
    for (label, look, size) in changes {
        let t = ContinuousClock.now
        page.view.frame.size = size
        try await Task.sleep(for: .milliseconds(50))
        try await page.restyle(look)
        let took = ms(t) - 50
        var kept = 0, lost = Set<Int>()
        for at in offsets {
            let opening = try await page.opening(at: at), here = try await page.show(opening: opening)
            let next = opening + 1 < here.count ? try await page.show(opening: opening + 1).start : Int.max
            if here.start <= at, at < next { kept += 1 } else { lost.insert(at) }
        }
        say("  \(label): \(f(took)) ms, \(page.openings) openings, places on their page \(kept)/\(offsets.count)\(lost.isEmpty ? "" : " lost \(lost.sorted())")")
    }

    // Selection by offsets and back, and whether the page tells about it.
    var heard = 0
    page.onSelect = { heard += 1 }
    let range = searchText(texts[middle], word, limit: 1).first.map { $0.start ..< $0.end } ?? 0 ..< 5
    _ = try await page.show(opening: page.opening(at: range.lowerBound))
    try await page.select(range)
    let back = await page.selection()
    try await Task.sleep(for: .milliseconds(150))
    say("  selection returned the same words: \(back == range); selection events: \(heard)")
    try await page.setMarks([.init(id: "a", range: range, kind: .highlight, color: "#e8c95a88")])
    await page.unselect()
    let pid = (page.view.value(forKey: "_webProcessIdentifier") as? Int32) ?? -1
    say("  memory: app \(f(footprint())) MB, page process \(f(footprint(pid))) MB")
    let shot = try await page.view.takeSnapshot(configuration: nil)
    try shot.pngData()?.write(to: documents.appending(path: "web-\(name).png"))
}

/// Ink over words: how often do the words keep the shape a stroke was drawn around?
@MainActor func inkModes(_ name: String, _ window: UIWindow) async throws {
    let book = try EpubBook(url: books.appending(path: name)), rtl = book.readingDirection == .rtl
    let page = EpubPage(book: book, isRTL: rtl, font: { font($0) })
    page.view.frame = window.bounds
    window.rootViewController!.view.addSubview(page.view)
    defer { page.view.removeFromSuperview() }
    var look = EpubLook()
    look.face = rtl ? .vazirmatn : .serif
    try await page.load(longest(book), look: look, title: book.title)
    _ = try await page.show(opening: 0)
    let png = try await page.view.takeSnapshot(configuration: nil).pngData()?.count ?? 0
    // Words as runs of letters in the text that places count in.
    let text = try await page.text(of: longest(book)) as NSString
    var words: [NSRange] = []
    text.enumerateSubstrings(in: NSRange(location: 0, length: min(text.length, 12000)), options: .byWords) { _, r, _, _ in words.append(r) }
    let world = WKContentWorld.world(name: "folio")
    func boxes(_ count: Int) async throws -> [[CGRect]] {
        var out: [[CGRect]] = []
        for i in stride(from: 20, to: min(words.count - count, 1200), by: 40) {
            let r = try await page.view.callAsyncJavaScript("folio.select(a, b); return [...getSelection().getRangeAt(0).getClientRects()].map(r => [r.left, r.top, r.width, r.height])",
                                                          arguments: ["a": words[i].location, "b": NSMaxRange(words[i + count - 1])], in: nil, contentWorld: world) as? [[Double]] ?? []
            // One box a line.
            var lines: [CGRect] = []
            for v in r {
                let b = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
                func near(_ line: CGRect) -> Bool { abs(line.midY - b.midY) < b.height / 2 && abs(line.midX - b.midX) < window.bounds.width }
                if let k = lines.firstIndex(where: near) { lines[k] = lines[k].union(b) } else { lines.append(b) }
            }
            out.append(lines)
        }
        return out
    }
    var report: [String] = []
    for count in [1, 4, 12, 60] {
        try await page.restyle(look)
        let before = try await boxes(count)
        var parts: [String] = []
        for (label, change) in [("size 24", { (l: inout EpubLook) in l.size = 24 }), ("margin 96", { $0.margin = 96 })] {
            var other = look
            change(&other)
            try await page.restyle(other)
            let after = try await boxes(count)
            // The same shape: as many lines, and every line as wide as before for its height.
            func shape(_ r: CGRect) -> Double { r.width / r.height }
            var same = 0
            for (a, b) in zip(before, after) where a.count == b.count {
                if zip(a, b).allSatisfy({ abs(shape($0) - shape($1)) < 0.1 * shape($0) }) { same += 1 }
            }
            parts.append("\(label) \(same)/\(before.count)")
        }
        report.append("\(count) words: " + parts.joined(separator: ", "))
    }
    await page.unselect()
    say("INK \(name): words that keep their shape: \(report.joined(separator: "; ")); picture of one page \(png / 1024) KB")
}

/// Can a picture be taken of a page that is not on the screen?
@MainActor func outside(_ window: UIWindow) async throws {
    let book = try EpubBook(url: books.appending(path: "english.epub"))
    let page = EpubPage(book: book, isRTL: false, font: { font($0) })
    let size = window.bounds.size
    page.view.frame = CGRect(origin: .zero, size: size)
    // Never added to a window at all.
    try await page.load(0, look: EpubLook(), title: book.title)
    _ = try await page.show(opening: 0)
    let setup = WKSnapshotConfiguration()
    for (label, below) in [("no window", false), ("under another view", true)] {
        if below {
            window.rootViewController!.view.insertSubview(page.view, at: 0)
            let cover = UIView(frame: window.bounds)
            cover.backgroundColor = .white
            window.rootViewController!.view.addSubview(cover)
        }
        var inks: [Int] = []
        for i in 0 ..< min(3, page.openings) {
            _ = try await page.show(opening: i)
            let image = try? await page.view.takeSnapshot(configuration: setup)
            inks.append(image?.cgImage.map(ink) ?? -1)
        }
        say("OUTSIDE \(label): dark points in pictures of openings \(inks)")
    }
    window.rootViewController!.view.subviews.forEach { $0.removeFromSuperview() }
}
func ink(_ image: CGImage) -> Int {
    let w = 200, h = 260
    var px = [UInt8](repeating: 255, count: w * h)
    let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return px.filter { $0 < 200 }.count
}

/// What a hostile book manages to do. run.sh does not start a listener; a test in FolioKit does.
@MainActor func hostile(_ window: UIWindow) async throws {
    let book = try EpubBook(url: books.appending(path: "hostile.epub"))
    let page = EpubPage(book: book, isRTL: false)
    page.view.frame = window.bounds
    window.rootViewController!.view.addSubview(page.view)
    defer { page.view.removeFromSuperview() }
    for i in book.spine.indices {
        try await page.load(i, look: EpubLook(), title: book.title)
        try await Task.sleep(for: .milliseconds(300))
    }
    let own = try? await page.view.evaluateJavaScript("1 + 1")
    say("HOSTILE: address \(page.view.url?.absoluteString ?? "-"), title \(page.view.title ?? "-"), page's own world answers the app only: \(own != nil)")
}

// MARK: TextKit

/// Paragraphs, headings, bold, italic and pictures. No style sheets, tables, notes or MathML: that is what a native layout would have to grow.
final class Simple: NSObject, XMLParserDelegate {
    let out = NSMutableAttributedString()
    var body = false, bold = 0, italic = 0, heading = 0, skipped: [String: Int] = [:]
    let size: CGFloat, rtl: Bool, face: String, line: CGFloat
    init(size: CGFloat, rtl: Bool, face: String, line: CGFloat) { (self.size, self.rtl, self.face, self.line) = (size, rtl, face, line) }
    func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes _: [String: String]) {
        switch name {
        case "body": body = true
        case "b", "strong": bold += 1
        case "i", "em": italic += 1
        case "h1", "h2", "h3": heading += 1
        case "table", "math", "svg", "img", "aside": skipped[name, default: 0] += 1
        default: break
        }
    }
    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        switch name {
        case "b", "strong": bold -= 1
        case "i", "em": italic -= 1
        case "h1", "h2", "h3": heading -= 1; out.append(NSAttributedString(string: "\n"))
        case "p", "li", "div", "td": out.append(NSAttributedString(string: "\n"))
        default: break
        }
    }
    func parser(_: XMLParser, foundCharacters s: String) {
        guard body else { return }
        // Text of a book has line breaks that mean nothing. Folding them moves every offset after it.
        let words = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if words == " ", out.string.last?.isNewline ?? true { return }
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        style.alignment = .justified
        style.lineHeightMultiple = line
        style.hyphenationFactor = rtl ? 0 : 1
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold > 0 || heading > 0 { traits.insert(.traitBold) }
        if italic > 0 { traits.insert(.traitItalic) }
        let base = UIFont(name: face, size: heading > 0 ? size * 1.5 : size) ?? .systemFont(ofSize: size)
        let font = base.fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? base
        out.append(NSAttributedString(string: words, attributes: [.font: font, .paragraphStyle: style]))
    }
}

@MainActor func native(_ name: String, _ size: CGSize) throws {
    let book = try EpubBook(url: books.appending(path: name)), rtl = book.readingDirection == .rtl
    let source = Data((book.text(book.spine[longest(book)].href) ?? "").utf8)
    let two = size.width > size.height, box = CGSize(width: (two ? size.width / 2 : size.width) - 96, height: size.height - 120)
    func set(_ points: CGFloat, _ box: CGSize) -> (NSTextStorage, NSLayoutManager, [NSTextContainer], [String: Int]) {
        let reader = Simple(size: points, rtl: rtl, face: rtl ? "Vazirmatn" : "Crimson Pro", line: 1.2), parser = XMLParser(data: source)
        parser.delegate = reader
        parser.parse()
        let storage = NSTextStorage(attributedString: reader.out), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var pages: [NSTextContainer] = []
        while pages.count < 5000 {
            let page = NSTextContainer(size: box)
            page.lineFragmentPadding = 0
            layout.addTextContainer(page)
            pages.append(page)
            let glyphs = layout.glyphRange(for: page)
            if NSMaxRange(glyphs) >= layout.numberOfGlyphs || glyphs.length == 0 { break }
        }
        return (storage, layout, pages, reader.skipped)
    }
    let before = footprint()
    let t = ContinuousClock.now
    let (storage, layout, pages, skipped) = set(20, box)
    let took = ms(t)
    let renderer = UIGraphicsImageRenderer(size: size)
    var draws: [Double] = [], first: UIImage?
    for page in pages.prefix(60) {
        let t = ContinuousClock.now
        let image = renderer.image { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            let glyphs = layout.glyphRange(for: page)
            layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: 48, y: 60))
        }
        draws.append(ms(t))
        if first == nil { first = image }
    }
    func starts(_ l: NSLayoutManager, _ p: [NSTextContainer]) -> [Int] { p.map { l.characterRange(forGlyphRange: l.glyphRange(for: $0), actualGlyphRange: nil).location } }
    let a = starts(layout, pages)
    let again = set(20, box)
    let bigger = set(30, box)
    let kept = (0 ..< 40).filter { i in
        let at = i * (storage.length - 1) / 40, g = bigger.1.glyphIndexForCharacter(at: at)
        guard let c = bigger.1.textContainer(forGlyphAt: g, effectiveRange: nil), let n = bigger.2.firstIndex(of: c) else { return false }
        return NSLocationInRange(at, bigger.1.characterRange(forGlyphRange: bigger.1.glyphRange(for: bigger.2[n]), actualGlyphRange: nil))
    }.count
    say("TEXTKIT \(name): layout \(f(took)) ms, \(pages.count) pages; draw \(spread(draws)) ms; same pages again \(a == starts(again.1, again.2)); places after size 30 \(kept)/40; memory +\(f(footprint() - before)) MB; not shown \(skipped)")
    try first?.pngData()?.write(to: documents.appending(path: "textkit-\(name).png"))
}

// MARK: Start

final class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        self.window = window
        Task { @MainActor in
            say("\(UIDevice.current.systemName) \(UIDevice.current.systemVersion), \(window.bounds.size), start memory \(f(footprint())) MB")
            let only = ProcessInfo.processInfo.environment["ONLY"]
            for name in ["english", "persian", "rich", "old", "novel", "persian-novel", "long", "long-fa"].map({ $0 + ".epub" }) where only == nil || name.hasPrefix(only!) {
                do { try await web(name, in: window) } catch { say("WEB \(name) failed: \(error)") }
                do { try autoreleasepool { try native(name, window.bounds.size) } } catch { say("TEXTKIT \(name) failed: \(error)") }
            }
            for name in ["novel.epub", "persian-novel.epub"] { do { try await inkModes(name, window) } catch { say("INK failed: \(error)") } }
            do { try await outside(window) } catch { say("OUTSIDE failed: \(error)") }
            do { try await hostile(window) } catch { say("HOSTILE failed: \(error)") }
            for name in ["broken.epub", "drm.epub"] {
                do { _ = try EpubBook(url: books.appending(path: name)); say("\(name): opened") } catch { say("\(name): \(error)") }
            }
            say("DONE")
            exit(0)
        }
        return true
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Delegate.self))
