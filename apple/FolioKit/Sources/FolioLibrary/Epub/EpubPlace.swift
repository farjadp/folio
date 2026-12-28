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

/// Where a place lies in the whole book, by the same rules as the web reader: a chapter counts by the size of its file.
public extension EpubBook {
    /// Anchors inside this chapter that the contents point to.
    func fragments(in chapter: Int) -> [String] { contents.compactMap { index(of: $0.href) == chapter ? $0.fragment : nil } }

    /// What to call the text from each offset on: the last entry of the contents at or before it. Empty when the contents have not begun.
    func labels(in chapter: Int, anchors: [String: Int]) -> [(at: Int, label: String)] {
        var out: [(at: Int, label: String)] = []
        for entry in contents {
            guard let i = index(of: entry.href) else { continue }
            if i > chapter { break }
            if i < chapter { out = [(0, entry.label)] } else { out.append((entry.fragment.flatMap { anchors[$0] } ?? 0, entry.label)) }
        }
        return out
    }

    func progress(chapter: Int, opening: Int, count: Int) -> Double {
        if chapter == spine.count - 1, opening == count - 1 { return 1 }
        let total = spine.reduce(0) { $0 + $1.size }, before = spine[..<chapter].reduce(0) { $0 + $1.size }
        guard total > 0 else { return 0 }
        return (Double(before) + Double(spine[chapter].size * opening) / Double(max(count, 1))) / Double(total)
    }

    /// The other way: a chapter, and how far into it.
    func place(at progress: Double) -> (chapter: Int, fraction: Double) {
        var left = min(max(progress, 0), 1) * Double(spine.reduce(0) { $0 + $1.size })
        for (i, item) in spine.enumerated() {
            if left < Double(item.size) { return (i, left / Double(item.size)) }
            left -= Double(item.size)
        }
        return (spine.count - 1, 1)
    }
}
