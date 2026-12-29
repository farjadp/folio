import Foundation

/// Search normalization for Persian and English, the same rules as packages/core/src/text.ts.
/// The original text is never changed or stored in this form. All offsets are UTF-16.
public struct NormalizedText: Sendable {
    public let units: [UInt16]
    /// map[i] is the UTF-16 offset in the source of unit i. Has one extra entry for the end.
    public let map: [Int]

    private static let letters: [Unicode.Scalar: Unicode.Scalar] = [
        "ي": "ی", "ى": "ی", "ئ": "ی", "ك": "ک", "ة": "ه", "ۀ": "ه", "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ؤ": "و",
        // Some PDFs give paired marks back mirrored, so both sides count as the same mark.
        ")": "(", "]": "[", "}": "{", "»": "«", "›": "‹",
    ]

    /// Combining marks, tatweel, zero-width characters, bidi controls, soft hyphen.
    private static func isDropped(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0640, 0x200B ... 0x200F, 0x202A ... 0x202E, 0x2066 ... 0x2069, 0x00AD, 0xFEFF: return true
        default: break
        }
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    public init(_ source: String) {
        var units: [UInt16] = []
        var map: [Int] = []
        var at = 0
        let space = UInt16(0x20)
        for scalar in source.unicodeScalars {
            let width = scalar.value > 0xFFFF ? 2 : 1
            defer { at += width }
            // The common case, and the only one that matters for speed.
            if scalar.isASCII {
                var v = UInt16(scalar.value)
                if v == 0x20 || (0x09 ... 0x0D).contains(v) {
                    if units.last == space { continue }
                    v = space
                } else if (0x41 ... 0x5A).contains(v) {
                    v += 0x20
                } else if v == 0x29 || v == 0x5D || v == 0x7D, let open = Self.letters[scalar] { v = UInt16(open.value) }
                units.append(v)
                map.append(at)
                continue
            }
            for raw in String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars {
                let mapped = Self.letters[raw] ?? raw
                for part in String(mapped).decomposedStringWithCanonicalMapping.unicodeScalars where !Self.isDropped(part) {
                    var out: String
                    switch part.value {
                    case 0x06F0 ... 0x06F9: out = String(part.value - 0x06F0)
                    case 0x0660 ... 0x0669: out = String(part.value - 0x0660)
                    default: out = part.properties.lowercaseMapping
                    }
                    if part.properties.isWhitespace {
                        if units.last == space { continue }
                        out = " "
                    }
                    for u in out.utf16 {
                        units.append(u)
                        map.append(at)
                    }
                }
            }
        }
        map.append(at)
        self.units = units
        self.map = map
    }
}

public struct TextHit: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let before: String
    public let match: String
    public let after: String
}

func firstIndex(of needle: ArraySlice<UInt16>, in hay: [UInt16], from: Int) -> Int? {
    guard let head = needle.first, hay.count >= needle.count else { return nil }
    var i = from
    while i <= hay.count - needle.count {
        if hay[i] == head, hay[i ..< i + needle.count].elementsEqual(needle) { return i }
        i += 1
    }
    return nil
}

func slice(_ units: [UInt16], _ from: Int, _ to: Int) -> String {
    String(decoding: units[max(0, from) ..< min(units.count, max(to, from, 0))], as: UTF16.self)
}

/// Where a match of `query` that starts at `at` ends. At a joint the text may have one more space.
private func matchEnd(_ query: ArraySlice<UInt16>, _ joints: Set<Int>, in hay: [UInt16], at: Int) -> Int? {
    var j = at
    for i in query.indices {
        if joints.contains(i), j < hay.count, hay[j] == 0x20 { j += 1 }
        guard j < hay.count, hay[j] == query[i] else { return nil }
        j += 1
    }
    return j
}

public func searchText(_ source: String, _ query: String, limit: Int = 200, prepared: NormalizedText? = nil) -> [TextHit] {
    let wanted = NormalizedText(query)
    var q = wanted.units[...]
    while q.first == 0x20 { q.removeFirst() }
    while q.last == 0x20 { q.removeLast() }
    guard let head = q.first else { return [] }
    // Some PDFs give a zero-width non-joiner back as a space, so where the query has one, the text may have a space or nothing.
    let typed = Array(query.utf16)
    let joints = Set(q.indices.dropFirst().filter {
        q[$0] != 0x20 && q[$0 - 1] != 0x20 && typed[wanted.map[$0 - 1] ..< wanted.map[$0]].contains(0x200C)
    })
    let text = prepared ?? NormalizedText(source)
    var original: [UInt16]?
    var hits: [TextHit] = []
    var i = 0
    while hits.count < limit, i < text.units.count {
        guard text.units[i] == head, let stop = matchEnd(q, joints, in: text.units, at: i) else {
            i += 1
            continue
        }
        let src = original ?? Array(source.utf16)
        original = src
        let start = text.map[i]
        let end = max(text.map[stop], start + 1)
        hits.append(TextHit(
            start: start, end: end,
            before: slice(src, start - 40, start), match: slice(src, start, end), after: slice(src, end, end + 40)
        ))
        i = stop
    }
    return hits
}

/// Majority of letters, so one English title inside a Persian book does not flip it.
public func guessDirection(_ sample: String) -> Direction {
    let (letters, rtl) = countLetters(sample)
    return letters > 0 && Double(rtl) / Double(letters) > 0.4 ? .rtl : .ltr
}

/// A scan has no words, or only a few that a scanner or a website left on its pages. Below 100 letters
/// the title and the file name are asked too, and one of them in Persian is enough.
public func guessPdfDirection(sample: String, title: String, fileName: String) -> Direction {
    if countLetters(sample).letters >= 100 { return guessDirection(sample) }
    return [sample, title, bookTitle("", fileName: fileName)].contains { guessDirection($0) == .rtl } ? .rtl : .ltr
}

private func countLetters(_ sample: String) -> (letters: Int, rtl: Int) {
    var letters = 0
    var rtl = 0
    for s in sample.unicodeScalars {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: letters += 1
        default: break
        }
        switch s.value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFC: rtl += 1
        default: break
        }
    }
    return (letters, rtl)
}

/// What to call a new book. Printing a web page to PDF leaves its address, or "about:blank", as the title; the file name says more.
public func bookTitle(_ title: String, fileName: String) -> String {
    let own = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let useless = own.firstMatch(of: #/^(about:|https?:|file:|data:)/#.ignoresCase()) != nil || own.lowercased() == "untitled"
    return own.isEmpty || useless ? fileName.replacing(#/\.(pdf|epub)$/#.ignoresCase(), with: "") : own
}

/// Persian and Arabic letters stored in their drawn shapes, back to plain letters. For text that is quoted, copied or exported.
public func plainArabic(_ s: String) -> String {
    s.replacing(#/[\u{FB50}-\u{FDFF}\u{FE70}-\u{FEFC}]+/#) { String($0.output).precomposedStringWithCompatibilityMapping }
}
