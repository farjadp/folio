import FolioCore
import FolioLibrary
import SwiftUI
import WebKit

extension Locator {
    /// The passage of an EPUB. nil for a place in a PDF.
    var passage: EpubLocator? { if case .epub(let l) = self { l } else { nil } }
}
extension EpubLocator {
    /// The first words of the place, for lists.
    var shortQuote: String {
        let words = quote.split(whereSeparator: \.isWhitespace), first = words.prefix(6).joined(separator: " ")
        return first.isEmpty ? "" : String(localized: "“\(words.count > 6 ? first + "…" : first)”")
    }
}

/// Where the reader is in one EPUB. The pages are drawn by `EpubPage`; this object alone decides what is open.
///
/// A place is an offset in the text of a chapter. Page numbers only exist for one size of paper and one size of type.
@MainActor @Observable
final class EpubReader {
    /// One opening of one chapter. -1 is the last one, whose number is not known before the chapter is set.
    struct Spot: Hashable {
        var chapter: Int
        var opening: Int
    }
    struct Picked: Equatable {
        var chapter: Int
        var range: Range<Int>
        var quote: String
    }
    struct Footnote: Identifiable {
        let id = UUID()
        var text: String
        var href: String
        var fragment: String
    }
    private enum Target { case opening(Int), last, offset(Int), fragment(String), fraction(Double) }

    let book: EpubBook
    let editionId: String
    let title: String
    let isRTL: Bool

    private(set) var chapter = 0
    /// nil while a chapter is being set.
    private(set) var place: EpubPage.Place?
    private(set) var label = ""
    private(set) var progress = 0.0
    private(set) var look = EpubLook()
    private(set) var hasFailed = false
    var picked: Picked?
    /// A note whose mark on the page was tapped.
    var tapped: String?
    /// A web address in the book that was tapped. Nothing opens until the reader agrees.
    var link: URL?
    var footnote: Footnote?
    /// Notes whose words are not in the book any more, or not where they were.
    private(set) var lost: Set<String> = []
    /// Bookmarks on the open pages.
    private(set) var marked: [String] = []
    /// Pens and paper of the sheets. Nothing is ever drawn on the text.
    let ink = InkBook()
    /// The sheet that lies open beside the text.
    private(set) var sheet: String?
    /// Sheets of the open pages, in the order of the text.
    private(set) var sheetsHere: [String] = []
    /// Places left by a jump, to come back to.
    private(set) var trail: [(chapter: Int, start: Int)] = []

    @ObservationIgnored var onMove: (ReadingPosition) -> Void = { _ in }
    @ObservationIgnored var onTurn: (Int) -> Void = { _ in }
    @ObservationIgnored var onSign: () -> Void = {}
    /// A tap in the middle of the page on a small screen.
    @ObservationIgnored var onMiddle: () -> Void = {}

    @ObservationIgnored let front: EpubPage
    @ObservationIgnored let pictures: EpubPictures
    @ObservationIgnored weak var turner: EpubPagesView?
    @ObservationIgnored private var target = Target.opening(0)
    /// The first letter that must stay in view when the type or the paper changes.
    @ObservationIgnored private var anchor = 0
    @ObservationIgnored private var start: EpubLocator?
    @ObservationIgnored private var saves = false
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var again = false
    /// Counts decisions about the place, so an answer to an older one is dropped.
    @ObservationIgnored private var decision = 0
    @ObservationIgnored private var frontLook: EpubLook?
    @ObservationIgnored private var frontSize = CGSize.zero
    @ObservationIgnored private var isDressed = false
    @ObservationIgnored private var crashes = 0
    @ObservationIgnored private var texts: [Int: String] = [:]
    @ObservationIgnored private var labels: [Int: [(at: Int, label: String)]] = [:]
    @ObservationIgnored private var notes: [Annotation] = []
    @ObservationIgnored private var bookmarks: [Bookmark] = []
    private struct SheetPlace: Equatable {
        var id: String
        var place: EpubLocator
    }
    @ObservationIgnored private var sheets: [SheetPlace] = []
    @ObservationIgnored private var found: [String: (EpubLocator, ResolvedText)] = [:]
    @ObservationIgnored private var flash: (chapter: Int, range: Range<Int>)?
    @ObservationIgnored private var selecting: Task<Void, Never>?
    @ObservationIgnored private var reviewing: Task<Void, Never>?

    init(book: EpubBook, editionId: String, title: String, isRTL: Bool, start: EpubLocator?) {
        self.book = book
        self.editionId = editionId
        self.title = title
        self.isRTL = isRTL
        self.start = start
        let font: @Sendable (String) -> Data? = { name in
            guard ["Vazirmatn.ttf", "CrimsonPro.ttf", "Amiri.ttf"].contains(name), let url = Bundle.main.url(forResource: name, withExtension: nil) else { return nil }
            return try? Data(contentsOf: url)
        }
        front = EpubPage(book: book, isRTL: isRTL, font: font)
        pictures = EpubPictures(page: EpubPage(book: book, isRTL: isRTL, font: font))
        if let start { chapter = book.index(of: start.href) ?? 0 }
        pictures.reader = self
        front.onCrash = { [weak self] in self?.frontCrashed() }
        front.onSelect = { [weak self] in self?.selectionMayHaveChanged() }
    }

    var isSettled: Bool { place != nil && syncing == nil }

    // MARK: Moving

    func neighbour(forward: Bool) -> Spot? {
        guard let place else { return nil }
        if forward {
            if place.opening + 1 < place.count { return Spot(chapter: chapter, opening: place.opening + 1) }
            return chapter + 1 < book.spine.count ? Spot(chapter: chapter + 1, opening: 0) : nil
        }
        if place.opening > 0 { return Spot(chapter: chapter, opening: place.opening - 1) }
        return chapter > 0 ? Spot(chapter: chapter - 1, opening: -1) : nil
    }
    var spot: Spot? { place.map { Spot(chapter: chapter, opening: $0.opening) } }
    func canTurn(forward: Bool) -> Bool { neighbour(forward: forward) != nil }

    /// Turns by itself, for buttons and keys. A finger moves the paper through `turner`.
    func turn(forward: Bool) { turner?.turn(forward: forward) }

    /// The one place where a turn becomes real: place, statistics and sound, once each. `show` decides when the pages below change.
    func commit(forward: Bool, seconds: Double, show: ((@escaping () -> Void) -> Void)? = nil) {
        guard let next = neighbour(forward: forward) else { return }
        let picture = pictures.ready(next)
        decision += 1
        flash = nil
        chapter = next.chapter
        saves = true
        if let made = picture?.place {
            target = .opening(made.opening)
            arrived(made)
        } else {
            place = nil
            target = next.opening < 0 ? .last : .opening(next.opening)
        }
        let work = { [weak self] in
            self?.turner?.cover(picture?.image)
            self?.sync()
        }
        if let show { show(work) } else { work() }
        onTurn(look.twoUp ? 2 : 1)
        Sound.shared.turnPage(seconds: seconds, leftward: forward != isRTL)
    }

    private func jump(to chapter: Int, _ target: Target, keepsTrail: Bool = true) {
        guard book.spine.indices.contains(chapter) else { return }
        if keepsTrail, place != nil {
            trail.append((self.chapter, anchor))
            if trail.count > 50 { trail.removeFirst() }
        }
        turner?.stop()
        turner?.coverForJump()
        decision += 1
        flash = nil
        saves = true
        start = nil
        self.chapter = chapter
        self.target = target
        place = nil
        onSign()
        sync()
    }

    /// Follows a link or an entry of the contents. False when it leads nowhere.
    @discardableResult
    func go(to href: String, fragment: String?) -> Bool {
        guard let chapter = book.index(of: href) else { return false }
        jump(to: chapter, fragment.map { .fragment($0) } ?? .opening(0))
        return true
    }
    func go(to progress: Double) {
        let to = book.place(at: progress)
        jump(to: to.chapter, .fraction(to.fraction))
    }
    func show(chapter: Int, range: Range<Int>) {
        jump(to: chapter, .offset(range.lowerBound))
        flash = (chapter, range)
    }
    /// To a note or a bookmark. When its words are gone, to where they most likely were.
    func show(_ locator: EpubLocator) async {
        guard let chapter = book.index(of: locator.href) else { return }
        let text = await text(of: chapter), at = locator.resolved(in: text)
        jump(to: chapter, .offset(at.start))
        if at.status == .exact, at.start < at.end { flash = (chapter, at.start ..< at.end) }
    }
    func goBack() {
        guard let last = trail.popLast() else { return }
        jump(to: last.chapter, .offset(last.start), keepsTrail: false)
    }

    // MARK: Setting the pages

    /// The paper or the type changed. The place in the text stays.
    func set(_ look: EpubLook) {
        guard look != self.look || front.view.bounds.size != frontSize else { return }
        // An old picture on paper of another size would be a wrong page.
        if front.view.bounds.size == frontSize { turner?.coverForJump() } else { turner?.cover(nil) }
        self.look = look
        decision += 1
        if place != nil { target = .offset(anchor) }
        place = nil
        pictures.forget()
        sync()
    }

    func tryAgain() {
        crashes = 0
        hasFailed = false
        sync()
    }

    private func frontCrashed() {
        turner?.coverForJump()
        frontLook = nil
        crashes += 1
        decision += 1
        if place != nil { target = .offset(anchor) }
        place = nil
        sync()
    }

    /// Brings the visible page to where the reader is. One run at a time; a change meanwhile starts another round.
    private func sync() {
        again = true
        guard syncing == nil else { return }
        syncing = Task {
            while again {
                again = false
                do { try await settle() } catch {
                    guard !again else { continue }
                    if crashes > 3 { hasFailed = true } else { crashes += 1; again = true }
                    if hasFailed { break }
                }
            }
            syncing = nil
            guard !hasFailed, place != nil else { return }
            await updateBookmarks()
            await updateSheets()
            await front.rendered()
            guard syncing == nil else { return }
            crashes = 0
            turner?.settled()
            review()
        }
    }

    private func settle() async throws {
        let mine = decision, chapter = chapter, look = look, size = front.view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if front.chapter != chapter {
            frontLook = nil
            try await dress(front, chapter, look)
            isDressed = true
        } else if frontLook != look || frontSize != size {
            try await front.restyle(look)
        }
        frontLook = look
        frontSize = size
        if !isDressed || flash != nil {
            let mark = flash.flatMap { $0.chapter == chapter ? EpubPage.Mark(id: nil, range: $0.range, kind: .highlight, color: "rgba(179,155,104,.45)") : nil }
            try await front.setMarks(marks(in: chapter) + (mark.map { [$0] } ?? []))
            isDressed = mark == nil
        }
        guard decision == mine else { return }
        if let start {
            target = .offset(start.resolved(in: texts[chapter] ?? "").start)
            if book.index(of: start.href) == nil { target = .opening(0) }
            self.start = nil
        }
        var kept: Int?
        let to: Int
        switch target {
        case .opening(let n): to = n
        case .last: to = front.openings - 1
        case .offset(let at):
            to = try await front.opening(at: at)
            kept = at
        case .fragment(let id): to = try await front.opening(ofId: id)
        case .fraction(let f): to = min(Int(f * Double(front.openings)), front.openings - 1)
        }
        let made = try await front.show(opening: to)
        guard decision == mine else { return }
        target = .opening(made.opening)
        if made != place { arrived(made, anchor: kept) }
    }

    private func arrived(_ made: EpubPage.Place, anchor kept: Int? = nil) {
        place = made
        anchor = kept ?? made.start
        label = label(at: made.start, in: chapter)
        progress = book.progress(chapter: chapter, opening: made.opening, count: made.count)
        guard saves else { return }
        saves = false
        onMove(ReadingPosition(
            editionId: editionId, locator: .epub(locator(chapter, anchor ..< anchor + 40)), progress: progress, label: label, updatedAt: isoStamp(.now)
        ))
        onSign()
    }

    /// Puts a chapter on a page, with its running head and the reader's marks.
    func dress(_ page: EpubPage, _ chapter: Int, _ look: EpubLook) async throws {
        try await page.load(chapter, look: look, title: title, ids: book.fragments(in: chapter))
        if texts[chapter] == nil { texts[chapter] = try await page.text(of: chapter) }
        let names = book.labels(in: chapter, anchors: page.anchors)
        labels[chapter] = names.isEmpty ? [(0, String(localized: "Part \(chapter + 1)"))] : names
        try await page.setLabels(labels[chapter] ?? [])
        try await page.setMarks(marks(in: chapter))
    }

    /// The same chapter with marks that changed.
    func redress(_ page: EpubPage, _ chapter: Int) async throws { try await page.setMarks(marks(in: chapter)) }

    // MARK: Text

    func text(of chapter: Int) async -> String {
        if let text = texts[chapter] { return text }
        let text = await pictures.text(of: chapter)
        texts[chapter] = text
        return text ?? ""
    }
    func label(at offset: Int, in chapter: Int) -> String {
        let names = labels[chapter] ?? book.labels(in: chapter, anchors: [:])
        return (names.last { $0.at <= offset } ?? names.first)?.label ?? String(localized: "Part \(chapter + 1)")
    }
    func locator(_ chapter: Int, _ range: Range<Int>) -> EpubLocator {
        EpubLocator(editionId: editionId, href: book.spine[chapter].href, text: texts[chapter] ?? "", range: range)
    }
    /// Reading order.
    func isBefore(_ a: Locator, _ b: Locator) -> Bool {
        guard let a = a.passage, let b = b.passage else { return false }
        return (book.index(of: a.href) ?? .max, a.start) < (book.index(of: b.href) ?? .max, b.start)
    }

    private func selectionMayHaveChanged() {
        selecting?.cancel()
        selecting = Task {
            // The handles report every step of the finger.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let range = await front.selection()
            guard !Task.isCancelled else { return }
            guard let range, let chapter = front.chapter, chapter == self.chapter, let text = texts[chapter] else {
                if picked != nil { picked = nil }
                return
            }
            picked = Picked(chapter: chapter, range: range, quote: EpubLocator(editionId: "", href: "", text: text, range: range).quote)
            onSign()
        }
    }
    func unselect() {
        picked = nil
        Task { await front.unselect() }
    }

    // MARK: Marks

    func draw(_ notes: [Annotation]) {
        self.notes = notes
        for (id, was) in found where notes.first(where: { $0.id == id })?.locator.passage != was.0 { found[id] = nil }
        lost.formIntersection(notes.map(\.id))
        isDressed = false
        pictures.forget()
        if front.chapter != nil { sync() }
    }
    func setBookmarks(_ list: [Bookmark]) {
        bookmarks = list
        Task { await updateBookmarks() }
    }

    private func resolve(_ id: String, _ place: EpubLocator, in chapter: Int) -> ResolvedText? {
        guard let text = texts[chapter] else { return nil }
        if let known = found[id], known.0 == place { return known.1 }
        let at = place.resolved(in: text)
        found[id] = (place, at)
        return at
    }
    private func resolve(_ note: Annotation, in chapter: Int) -> ResolvedText? {
        guard let place = note.locator.passage, let at = resolve(note.id, place, in: chapter) else { return nil }
        let isLost = at.status != .exact
        if isLost != lost.contains(note.id) { if isLost { lost.insert(note.id) } else { lost.remove(note.id) } }
        return at
    }

    private func marks(in chapter: Int) -> [EpubPage.Mark] {
        let href = book.spine[chapter].href, dark = look.recolors
        var seen: Set<Int> = []
        // Several sheets at one place have one mark. A sheet whose words are gone keeps it where they most likely were.
        let papers = sheets.filter { $0.place.href == href }.compactMap { sheet -> EpubPage.Mark? in
            guard let at = resolve(sheet.id, sheet.place, in: chapter), seen.insert(at.start).inserted else { return nil }
            return EpubPage.Mark(id: sheet.id, range: at.start ..< at.start + 1, kind: .sheet, color: css(dark ? 0xB39B68 : 0x8C7540))
        }
        return papers + notes.filter { $0.locator.passage?.href == href }.compactMap { note in
            guard let at = resolve(note, in: chapter), at.status == .exact, at.start < at.end else { return nil }
            let isLine = note.type == .underline
            return EpubPage.Mark(id: note.id, range: at.start ..< at.end, kind: isLine ? .underline : .highlight, color: css(isLine ? (dark ? 0xEDA995 : 0x8F4C38) : Palette.markHex(note.color, dark: dark)))
        }
    }

    /// Looks for the notes of the other chapters too, so that a lost one is known before the reader comes to it.
    private func review() {
        guard reviewing == nil else { return }
        reviewing = Task {
            for note in notes where found[note.id] == nil {
                guard let place = note.locator.passage else { continue }
                guard let chapter = book.index(of: place.href) else {
                    lost.insert(note.id)
                    continue
                }
                _ = await text(of: chapter)
                _ = resolve(note, in: chapter)
            }
            reviewing = nil
        }
    }

    private func updateBookmarks() async {
        guard let place, front.chapter == chapter else { return }
        let mine = decision, text = texts[chapter] ?? "", href = book.spine[chapter].href
        var here: [String] = []
        for mark in bookmarks {
            guard let at = mark.locator.passage, at.href == href else { continue }
            if let opening = try? await front.opening(at: at.resolved(in: text).start), opening == place.opening { here.append(mark.id) }
        }
        if mine == decision, here != marked { marked = here }
    }

    // MARK: Sheets

    /// Writing on a sheet changes its date many times a minute. Only a new, moved or removed one changes the pages.
    func setSheets(_ list: [MarginSheet]) {
        let now = list.compactMap { sheet in sheet.kind == .sheet ? sheet.anchor.passage.map { SheetPlace(id: sheet.id, place: $0) } : nil }
        guard now != sheets else { return }
        sheets = now
        isDressed = false
        pictures.forget()
        if front.chapter != nil { sync() }
    }
    func openSheet(_ id: String) {
        ink.end()
        sheet = id
        // The sheet takes room from the text. Its own words must still be there afterwards.
        if place != nil, let words = sheets.first(where: { $0.id == id })?.place, words.href == book.spine[chapter].href, let at = resolve(id, words, in: chapter) { anchor = at.start }
        if ink.tool == nil, Preferences.hasPencil || Preferences.shared.fingerDraws { ink.tool = .pen }
    }
    func closeSheet() {
        ink.end()
        ink.tool = nil
        ink.chosen = nil
        sheet = nil
    }
    func sheetsOnPage() async -> [String] {
        guard let place, front.chapter == chapter else { return [] }
        let href = book.spine[chapter].href
        var here: [(at: Int, id: String)] = []
        for sheet in sheets where sheet.place.href == href {
            guard let at = resolve(sheet.id, sheet.place, in: chapter)?.start else { continue }
            if let opening = try? await front.opening(at: at), opening == place.opening { here.append((at, sheet.id)) }
        }
        // Sheets at one place come in the order they were made, which is how the list has them.
        return here.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element.id)
    }
    private func updateSheets() async {
        let mine = decision, here = await sheetsOnPage()
        if mine == decision, here != sheetsHere { sheetsHere = here }
    }
    /// The chapter and the first words of a place.
    func name(_ at: EpubLocator) -> String {
        let chapter = label(at: at.start, in: book.index(of: at.href) ?? 0)
        var words = at
        // At the head of a chapter the words begin with its name.
        if words.quote.hasPrefix(chapter) { words.quote.removeFirst(chapter.count) }
        return [chapter, words.shortQuote].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The start of the open page, for a new bookmark.
    var placeNow: EpubLocator? { place.map { locator(chapter, $0.start ..< $0.start + 40) } }

    // MARK: Touch

    /// True when the tap hit nothing and closed nothing.
    func tap(at point: CGPoint) async -> Bool {
        onSign()
        guard picked == nil, isSettled else { return false }
        switch await front.hit(point) {
        case .none:
            if footnote == nil { return true }
            footnote = nil
        case .mark(let id): tapped = id
        case .web(let url): link = url
        case .place(let href, let fragment, let isNote):
            if isNote, let fragment {
                let words = await front.passage(href: href, fragment: fragment)
                if !words.isEmpty {
                    footnote = Footnote(text: words, href: href, fragment: fragment)
                    return false
                }
            }
            go(to: href, fragment: fragment)
        }
        return false
    }
}

func css(_ hex: UInt32) -> String { String(format: "#%06x", hex) }

extension EpubPage {
    /// Returns when what was last asked for is on the screen.
    func rendered() async {
        let small = WKSnapshotConfiguration()
        small.rect = CGRect(x: 0, y: 0, width: 8, height: 8)
        _ = try? await view.takeSnapshot(configuration: small)
    }
}
