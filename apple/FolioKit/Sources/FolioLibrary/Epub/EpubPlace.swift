import FolioCore
import Foundation

public extension EpubLocator {
    /// A place in the text of a chapter, kept with its words and what stands around them. The same as makeTextAnchor in packages/core.
    init(editionId: String, href: String, text: String, range: Range<Int>) {
        let t = Array(text.utf16), context = 32
        // Half an emoji is not text: JSON cannot carry it. The edge moves outward or inward by one unit instead.
        func whole(_ at: Int, _ step: Int) -> Int { at > 0 && at < t.count && UTF16.isTrailSurrogate(t[at]) ? at + step : at }
        func words(_ a: Int, _ b: Int) -> String { a < b ? String(decoding: t[a ..< b], as: UTF16.self) : "" }
        let start = whole(min(max(0, range.lowerBound), t.count), -1), end = whole(min(max(start, range.upperBound), t.count), 1)
        self.init(
            editionId: editionId, href: href, start: start, end: end, quote: words(start, end),
            prefix: words(whole(max(0, start - context), 1), start), suffix: words(end, whole(min(t.count, end + context), -1)),
            progression: t.isEmpty ? 0 : Double(start) / Double(t.count)
        )
    }

    func resolved(in text: String) -> ResolvedText {
        resolveTextAnchor(in: text, start: start, end: end, quote: quote, prefix: prefix, suffix: suffix, progression: progression)
    }
}

func readEpub(at url: URL) throws -> PdfMeta {
    let book = try EpubBook(url: url)
    return PdfMeta(title: book.title, author: book.author, direction: book.readingDirection ?? guessDirection(book.sample), cover: book.cover)
}
