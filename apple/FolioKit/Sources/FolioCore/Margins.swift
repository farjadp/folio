import Foundation

// The Swift side of MarginSheet and SheetStroke in packages/core/src/types.ts, and of margins.ts.

public enum SheetKind: String, Codable, Sendable { case margin, sheet }
public enum PaperStyle: String, CaseIterable, Sendable { case ruled, dotted, plain }

/// Paper beside the book: the margin of an opening, or a blank sheet put in at a page.
public struct MarginSheet: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var anchor: Locator
    public var kind: SheetKind
    /// Order of the sheets at one page.
    public var ordinal: Int
    /// Kept as text, so a style from a newer Folio is not lost.
    public var paperStyle: String
    public var text: String
    /// Put away by the reader. Nothing is deleted.
    public var folded: Bool
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, editionId: String, anchor: Locator, kind: SheetKind, ordinal: Int = 0, paper: PaperStyle = .plain, text: String = "", folded: Bool = false,
        createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.editionId = editionId
        self.anchor = anchor
        self.kind = kind
        self.ordinal = ordinal
        paperStyle = paper.rawValue
        self.text = text
        self.folded = folded
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var paper: PaperStyle {
        get { PaperStyle(rawValue: paperStyle) ?? .plain }
        set { paperStyle = newValue.rawValue }
    }

    public var page: Int { if case .pdf(let l) = anchor { l.pageIndex } else { 0 } }

    /// Both lie at one place: one page of a PDF, or the same words of an EPUB.
    public func isBeside(_ other: MarginSheet) -> Bool {
        if case .epub(let a) = anchor, case .epub(let b) = other.anchor { return a.href == b.href && a.start == b.start }
        return page == other.page
    }

    /// By page; at one page the margin first, then the sheets in their order. In an EPUB by chapter file and place in its text.
    public static func byPlace(_ a: MarginSheet, _ b: MarginSheet) -> Bool {
        if case .epub(let p) = a.anchor, case .epub(let q) = b.anchor {
            guard p.href == q.href else { return p.href.compare(q.href, options: .numeric) == .orderedAscending }
            return (p.start, a.ordinal, a.createdAt, a.id) < (q.start, b.ordinal, b.createdAt, b.id)
        }
        return (a.page, a.kind == .margin ? 0 : 1, a.ordinal, a.createdAt, a.id) < (b.page, b.kind == .margin ? 0 : 1, b.ordinal, b.createdAt, b.id)
    }
}

/// A stroke on a sheet. Never an InkStroke: older code would draw that on the book.
public struct SheetStroke: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var sheetId: String
    public var tool: InkTool
    public var color: String
    public var opacity: Double?
    /// Fraction of the paper width.
    public var width: Double
    /// x and y are both fractions of the paper width. Paper grows downwards, so y can pass 1.
    public var points: [[Double]]
    public var order: Int
    public var createdAt: String
    public var updatedAt: String?

    public init(
        id: String, editionId: String, sheetId: String, tool: InkTool, color: String, opacity: Double? = nil, width: Double, points: [[Double]], order: Int,
        createdAt: String, updatedAt: String? = nil
    ) {
        self.id = id
        self.editionId = editionId
        self.sheetId = sheetId
        self.tool = tool
        self.color = color
        self.opacity = opacity
        self.width = width
        self.points = points
        self.order = order
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Something placed on a sheet, under its ink. The Swift side of SheetItem.
public struct SheetItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case text, image, sticker }
    public enum Align: String, Codable, CaseIterable, Sendable { case start, center, end }

    public var id: String
    public var editionId: String
    public var sheetId: String
    /// Kept as text, so a kind from a newer Folio is not lost.
    public var kind: String
    /// Centre and size, fractions of the paper width.
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    /// Degrees, clockwise.
    public var rotation: Double
    public var order: Int
    public var text: String?
    /// "hand", "book" or "plain", never the name of a font file.
    public var font: String?
    public var size: Double?
    public var color: String?
    public var align: Align?
    public var asset: SheetAsset?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, editionId: String, sheetId: String, kind: Kind, x: Double, y: Double, w: Double, h: Double, rotation: Double = 0, order: Int, text: String? = nil,
        font: String? = nil, size: Double? = nil, color: String? = nil, align: Align? = nil, asset: SheetAsset? = nil, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.editionId = editionId
        self.sheetId = sheetId
        self.kind = kind.rawValue
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.rotation = rotation
        self.order = order
        self.text = text
        self.font = font
        self.size = size
        self.color = color
        self.align = align
        self.asset = asset
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The lowest point, also when it is turned.
    public var bottom: Double {
        let a = rotation * .pi / 180
        return y + (abs(w * sin(a)) + abs(h * cos(a))) / 2
    }

    public static func byOrder(_ a: SheetItem, _ b: SheetItem) -> Bool { (a.order, a.createdAt, a.id) < (b.order, b.createdAt, b.id) }
}

/// A picture on a sheet. Its file is named after its checksum.
public struct SheetAsset: Codable, Hashable, Sendable {
    public var sha256: String
    public var type: String
    public var width: Int
    public var height: Int
    public var sizeBytes: Int

    public init(sha256: String, type: String, width: Int, height: Int, sizeBytes: Int) {
        self.sha256 = sha256
        self.type = type
        self.width = width
        self.height = height
        self.sizeBytes = sizeBytes
    }
}

public enum Margin {
    /// First page of the printed opening that a page lies in, however many pages are shown now.
    public static func page(of index: Int) -> Int { Spread.start(of: index, twoUp: true) }

    /// The same on every device, so a margin written on two of them stays one margin.
    public static func id(editionId: String, page: Int) -> String { "margin~\(editionId)~\(self.page(of: page))" }

    /// For two copies of a book that never knew each other: both texts stay. Safe to repeat.
    public static func join(_ mine: String, _ other: String) -> String {
        func bare(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if bare(other).isEmpty || mine.contains(bare(other)) { return mine }
        if bare(mine).isEmpty || other.contains(bare(mine)) { return other }
        return "\(mine)\n\n\(other)"
    }
}

/// How the reader's room is shared between the book and the margin.
public enum MarginLayout {
    /// The design: 6% navigation, 62% book, 32% margin. Here as a part of what is left beside the navigation.
    public static let share = 0.34
    static let least = 260.0, book = 600.0

    /// Width of a margin beside the book, or nil when the book would become too small and the margin needs a view of its own.
    public static func width(room: Double, height: Double, share: Double) -> Double? {
        guard room > height, room >= least + book else { return nil }
        return min(max(room * share, least), min(room * 0.6, room - book)).rounded()
    }

    /// Two pages need a wide place. Beside a margin the spread may stand a little lower on the desk, as in the design.
    /// But pages narrower than this are too small to read, and one page is better.
    public static func showsTwoPages(width: Double, height: Double, besideMargin: Bool) -> Bool {
        besideMargin ? width > height * 0.85 && width >= 720 : width > height * 1.1
    }
}

/// Points inside a loop drawn around them. x and y must share one unit.
public func isInside(_ x: Double, _ y: Double, of loop: [[Double]]) -> Bool {
    guard loop.count > 2 else { return false }
    var inside = false, j = loop.count - 1
    for i in loop.indices {
        let (a, b) = (loop[i], loop[j])
        if (a[1] > y) != (b[1] > y), x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0] { inside.toggle() }
        j = i
    }
    return inside
}
