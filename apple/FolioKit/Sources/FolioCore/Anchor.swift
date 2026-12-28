import Foundation

public struct ResolvedText: Hashable, Sendable {
    public enum Status: String, Sendable {
        case exact
        /// Only the nearest place. Tell the reader; never move the note silently.
        case needsReview
    }
    public let start: Int
    public let end: Int
    public let status: Status
}

/// Finds a quoted passage again after the text around it changed. Same rules as packages/core/src/locator.ts.
public func resolveTextAnchor(
    in text: String, start: Int, end: Int, quote: String, prefix: String, suffix: String, progression: Double
) -> ResolvedText {
    let t = Array(text.utf16), q = Array(quote.utf16), pre = Array(prefix.utf16), post = Array(suffix.utf16)
    func near(_ at: Int) -> ResolvedText {
        ResolvedText(start: min(at, t.count), end: min(at + q.count, t.count), status: .needsReview)
    }
    func has(_ part: [UInt16], at i: Int) -> Bool {
        i >= 0 && i + part.count <= t.count && t[i ..< i + part.count].elementsEqual(part)
    }
    func inContext(_ i: Int) -> Bool { has(pre, at: i - pre.count) && has(post, at: i + q.count) }
    if q.isEmpty {
        return start <= t.count ? ResolvedText(start: start, end: end, status: .exact) : near(t.count)
    }
    if has(q, at: start), inContext(start) { return ResolvedText(start: start, end: start + q.count, status: .exact) }

    var hits: [Int] = []
    var from = 0
    while let i = firstIndex(of: q[...], in: t, from: from) {
        hits.append(i)
        from = i + 1
    }
    let framed = hits.filter(inContext)
    if let only = framed.count == 1 ? framed[0] : hits.count == 1 ? hits[0] : nil {
        return ResolvedText(start: only, end: only + q.count, status: .exact)
    }
    let guess = Int((progression * Double(t.count)).rounded())
    return near(hits.min { abs($0 - guess) < abs($1 - guess) } ?? guess)
}
