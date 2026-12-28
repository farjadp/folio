import Foundation

/// Search normalization for Persian and English, the same rules as packages/core/src/text.ts.
/// The original text is never changed or stored in this form. All offsets are UTF-16.
public struct NormalizedText: Sendable {
    public let units: [UInt16]
    /// map[i] is the UTF-16 offset in the source of unit i. Has one extra entry for the end.
    public let map: [Int]

    private static let letters: [Unicode.Scalar: Unicode.Scalar] = [
        "ي": "ی", "ى": "ی", "ئ": "ی", "ك": "ک", "ة": "ه", "ۀ": "ه", "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ؤ": "و",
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
                } else if (0x41 ... 0x5A).contains(v) { v += 0x20 }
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

public func searchText(_ source: String, _ query: String, limit: Int = 200, prepared: NormalizedText? = nil) -> [TextHit] {
    var q = NormalizedText(query).units[...]
    while q.first == 0x20 { q.removeFirst() }
    while q.last == 0x20 { q.removeLast() }
    guard !q.isEmpty else { return [] }
    let text = prepared ?? NormalizedText(source)
    var original: [UInt16]?
    var hits: [TextHit] = []
    var from = 0
    while hits.count < limit, let i = firstIndex(of: q, in: text.units, from: from) {
        let src = original ?? Array(source.utf16)
        original = src
        let start = text.map[i]
        let end = max(text.map[i + q.count], start + 1)
        hits.append(TextHit(
            start: start, end: end,
            before: slice(src, start - 40, start), match: slice(src, start, end), after: slice(src, end, end + 40)
        ))
        from = i + q.count
    }
    return hits
}

/// Majority of letters, so one English title inside a Persian book does not flip it.
public func guessDirection(_ sample: String) -> Direction {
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
    return letters > 0 && Double(rtl) / Double(letters) > 0.4 ? .rtl : .ltr
}
