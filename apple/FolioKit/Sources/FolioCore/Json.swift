import Foundation

/// Any JSON value. Sync works on this and not on the app's own types, so a field from a newer Folio is never lost on the way.
/// Not Equatable on purpose: Swift calls "é" and "e + accent" equal and JavaScript does not. Compare `canonical` with `isSame`.
public enum Json: Sendable {
    case null
    case bool(Bool)
    /// As in JavaScript, every number is a Double.
    case number(Double)
    case string(String)
    case array([Json])
    case object([String: Json])

    public subscript(key: String) -> Json? { if case .object(let o) = self { o[key] } else { nil } }
    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var number: Double? { if case .number(let n) = self { n } else { nil } }
    public var fields: [String: Json]? { if case .object(let o) = self { o } else { nil } }
    public var list: [Json]? { if case .array(let a) = self { a } else { nil } }
    /// A whole number above 0 that JavaScript holds exactly.
    public var count: Int? { number.flatMap { $0 > 0 && $0 <= 9_007_199_254_740_991 && $0.rounded() == $0 ? Int($0) : nil } }

    /// Changes one field of an object. nil removes it.
    public func with(_ key: String, _ value: Json?) -> Json {
        guard case .object(var o) = self else { return self }
        o[key] = value
        return .object(o)
    }
}

/// Byte for byte, unlike ==, which takes two spellings of one letter as equal.
public func isSame(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
/// The order of JavaScript's `<`: by UTF-16 code units.
public func comesBefore(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

// MARK: Writing

extension Json {
    /// The same text as canonical() in packages/core/src/sync.ts: sorted keys, no spaces, numbers as JavaScript writes them.
    public var canonical: String {
        var out: [UInt8] = []
        write(to: &out)
        return String(decoding: out, as: UTF8.self)
    }

    private func write(to out: inout [UInt8]) {
        switch self {
        case .null: out += Array("null".utf8)
        case .bool(let b): out += Array((b ? "true" : "false").utf8)
        case .number(let n): out += Array(Self.text(n).utf8)
        case .string(let s): Self.write(s, to: &out)
        case .array(let a):
            out.append(0x5B)
            for (i, value) in a.enumerated() {
                if i > 0 { out.append(0x2C) }
                value.write(to: &out)
            }
            out.append(0x5D)
        case .object(let o):
            out.append(0x7B)
            for (i, key) in o.keys.sorted(by: comesBefore).enumerated() {
                if i > 0 { out.append(0x2C) }
                Self.write(key, to: &out)
                out.append(0x3A)
                o[key]!.write(to: &out)
            }
            out.append(0x7D)
        }
    }

    private static func write(_ s: String, to out: inout [UInt8]) {
        out.append(0x22)
        for b in s.utf8 {
            switch b {
            case 0x22: out += [0x5C, 0x22]
            case 0x5C: out += [0x5C, 0x5C]
            case 0x08: out += [0x5C, 0x62]
            case 0x0C: out += [0x5C, 0x66]
            case 0x0A: out += [0x5C, 0x6E]
            case 0x0D: out += [0x5C, 0x72]
            case 0x09: out += [0x5C, 0x74]
            case 0 ..< 0x20: out += Array(String(format: "\\u%04x", b).utf8)
            default: out.append(b)
            }
        }
        out.append(0x22)
    }

    /// Both languages use the shortest digits that give the number back, but they place the point and the exponent differently.
    static func text(_ n: Double) -> String {
        guard n.isFinite else { return "null" }
        if n == 0 { return "0" }
        if abs(n) < 1e15, n.rounded() == n { return String(Int64(n)) }
        var digits = "\(abs(n))", exponent = 0
        if let e = digits.firstIndex(of: "e") {
            exponent = Int(digits[digits.index(after: e)...]) ?? 0
            digits = String(digits[..<e])
        }
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        var all = String(parts[0]) + (parts.count > 1 ? String(parts[1]) : "")
        var point = parts[0].count + exponent
        let zeros = all.prefix { $0 == "0" }.count
        all.removeFirst(zeros)
        point -= zeros
        while all.last == "0" { all.removeLast() }
        let k = all.count, sign = n < 0 ? "-" : ""
        if k <= point, point <= 21 { return sign + all + String(repeating: "0", count: point - k) }
        if point > 0, point <= 21 { return sign + all.prefix(point) + "." + all.dropFirst(point) }
        if point > -6, point <= 0 { return sign + "0." + String(repeating: "0", count: -point) + all }
        let e = point - 1
        return sign + all.prefix(1) + (k > 1 ? "." + all.dropFirst() : "") + "e" + (e < 0 ? "-" : "+") + String(abs(e))
    }
}

// MARK: Reading

public struct JsonError: Error {}

extension Json {
    /// Strict, like JSON.parse. Half of an emoji, which JavaScript can write, becomes the replacement character.
    public init(parsing text: String) throws { try self.init(parsing: Data(text.utf8)) }
    public init(parsing data: Data) throws {
        self = try data.withUnsafeBytes { raw in
            var parser = Parser(bytes: raw.bindMemory(to: UInt8.self))
            return try parser.whole()
        }
    }

    private struct Parser {
        let bytes: UnsafeBufferPointer<UInt8>
        var at = 0
        var depth = 0

        mutating func whole() throws -> Json {
            let value = try value()
            space()
            guard at == bytes.count else { throw JsonError() }
            return value
        }
        private var next: UInt8? { at < bytes.count ? bytes[at] : nil }
        private mutating func space() { while let b = next, b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 { at += 1 } }
        private mutating func take(_ b: UInt8) throws {
            guard next == b else { throw JsonError() }
            at += 1
        }
        private mutating func word(_ w: StaticString, _ value: Json) throws -> Json {
            let n = w.utf8CodeUnitCount
            guard at + n <= bytes.count, memcmp(bytes.baseAddress! + at, w.utf8Start, n) == 0 else { throw JsonError() }
            at += n
            return value
        }

        mutating func value() throws -> Json {
            space()
            // Deep enough for every real record. Without a limit a hostile one could end the app.
            guard depth < 100, let b = next else { throw JsonError() }
            switch b {
            case 0x7B:
                at += 1
                depth += 1
                defer { depth -= 1 }
                var out: [String: Json] = [:]
                space()
                if next == 0x7D { at += 1; return .object(out) }
                while true {
                    space()
                    let key = try string()
                    space()
                    try take(0x3A)
                    out[key] = try value()
                    space()
                    if next == 0x2C { at += 1; continue }
                    try take(0x7D)
                    return .object(out)
                }
            case 0x5B:
                at += 1
                depth += 1
                defer { depth -= 1 }
                var out: [Json] = []
                space()
                if next == 0x5D { at += 1; return .array(out) }
                while true {
                    out.append(try value())
                    space()
                    if next == 0x2C { at += 1; continue }
                    try take(0x5D)
                    return .array(out)
                }
            case 0x22: return .string(try string())
            case 0x74: return try word("true", .bool(true))
            case 0x66: return try word("false", .bool(false))
            case 0x6E: return try word("null", .null)
            default: return .number(try number())
            }
        }

        private mutating func digits() -> Int {
            let from = at
            while let b = next, b >= 0x30, b <= 0x39 { at += 1 }
            return at - from
        }
        private mutating func number() throws -> Double {
            let from = at
            if next == 0x2D { at += 1 }
            let zero = next == 0x30
            let whole = digits()
            guard whole > 0, !zero || whole == 1 else { throw JsonError() }
            var isWhole = true
            if next == 0x2E {
                at += 1
                isWhole = false
                guard digits() > 0 else { throw JsonError() }
            }
            if next == 0x65 || next == 0x45 {
                at += 1
                isWhole = false
                if next == 0x2B || next == 0x2D { at += 1 }
                guard digits() > 0 else { throw JsonError() }
            }
            if isWhole, at - from < 16 {
                var n = 0, i = bytes[from] == 0x2D ? from + 1 : from
                while i < at { n = n * 10 + Int(bytes[i] - 0x30); i += 1 }
                return bytes[from] == 0x2D ? -Double(n) : Double(n)
            }
            guard let n = Double(String(decoding: bytes[from ..< at], as: UTF8.self)) else { throw JsonError() }
            return n
        }

        private mutating func unit() throws -> UInt16 {
            guard at + 4 <= bytes.count else { throw JsonError() }
            var n: UInt16 = 0
            for b in bytes[at ..< at + 4] {
                guard let d = Character(UnicodeScalar(b)).hexDigitValue else { throw JsonError() }
                n = n << 4 | UInt16(d)
            }
            at += 4
            return n
        }
        private mutating func string() throws -> String {
            try take(0x22)
            let from = at
            // Almost every string has no escape and is copied in one piece.
            while let b = next, b != 0x22, b != 0x5C, b >= 0x20 { at += 1 }
            var out = Array(bytes[from ..< at])
            while true {
                guard let b = next, b >= 0x20 else { throw JsonError() }
                at += 1
                if b == 0x22 { return String(decoding: out, as: UTF8.self) }
                guard b == 0x5C else { out.append(b); continue }
                guard let e = next else { throw JsonError() }
                at += 1
                switch e {
                case 0x22, 0x5C, 0x2F: out.append(e)
                case 0x62: out.append(0x08)
                case 0x66: out.append(0x0C)
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                case 0x75:
                    var units = [try unit()]
                    if UTF16.isLeadSurrogate(units[0]), at + 6 <= bytes.count, bytes[at] == 0x5C, bytes[at + 1] == 0x75 {
                        let back = at
                        at += 2
                        let second = try unit()
                        if UTF16.isTrailSurrogate(second) { units.append(second) } else { at = back }
                    }
                    out += Array(String(decoding: units, as: UTF16.self).utf8)
                default: throw JsonError()
                }
            }
        }
    }
}
