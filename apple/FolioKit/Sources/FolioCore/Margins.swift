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

    /// By page; at one page the margin first, then the sheets in their order.
    public static func byPlace(_ a: MarginSheet, _ b: MarginSheet) -> Bool {
        (a.page, a.kind == .margin ? 0 : 1, a.ordinal, a.createdAt, a.id) < (b.page, b.kind == .margin ? 0 : 1, b.ordinal, b.createdAt, b.id)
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
