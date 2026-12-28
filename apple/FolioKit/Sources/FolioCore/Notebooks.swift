import Foundation

// The Swift side of Notebook, NotebookPage and NotebookPlace in packages/core/src/types.ts, and of notebooks.ts.

/// Colours of a cover. The stored name is neutral; the app gives it a colour.
public enum NotebookCover: String, CaseIterable, Sendable { case navy, sage, clay, brass, plum, slate }

/// Things in a row that the reader arranged. The same order on every device.
public protocol Arranged: Identifiable where ID == String {
    var order: Double { get set }
    var createdAt: String { get }
}
extension Arranged {
    public static func byOrder(_ a: Self, _ b: Self) -> Bool { (a.order, a.createdAt, a.id) < (b.order, b.createdAt, b.id) }
}

/// A notebook of the reader's own, which belongs to no book. Never an Edition: nothing may take it for a book.
public struct Notebook: Codable, Hashable, Arranged, Sendable {
    public var id: String
    public var title: String
    /// Kept as text, so a colour or a paper from a newer Folio is not lost.
    public var cover: String
    /// Style of new pages.
    public var paperStyle: String
    public var direction: Direction
    public var order: Double
    public var archived: Bool
    /// Deleted by the reader, and still to be brought back for a while.
    public var deletedAt: String?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, title: String, cover: NotebookCover = .navy, paper: PaperStyle = .ruled, direction: Direction, order: Double, archived: Bool = false,
        deletedAt: String? = nil, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.title = title
        self.cover = cover.rawValue
        paperStyle = paper.rawValue
        self.direction = direction
        self.order = order
        self.archived = archived
        self.deletedAt = deletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var colour: NotebookCover {
        get { NotebookCover(rawValue: cover) ?? .navy }
        set { cover = newValue.rawValue }
    }
    public var paper: PaperStyle {
        get { PaperStyle(rawValue: paperStyle) ?? .plain }
        set { paperStyle = newValue.rawValue }
    }

    /// A deleted notebook can be brought back this long.
    public static let keptDays = 30
}

/// One page. Its ink and items are SheetStroke and SheetItem, with the notebook as `editionId` and the page as `sheetId`.
public struct NotebookPage: Codable, Hashable, Arranged, Sendable {
    public var id: String
    public var notebookId: String
    /// May be a fraction, so putting a page between two others changes one record.
    public var order: Double
    public var title: String?
    public var paperStyle: String
    public var text: String
    /// Put away by the reader. Nothing is deleted.
    public var folded: Bool
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, notebookId: String, order: Double, title: String? = nil, paper: PaperStyle = .ruled, text: String = "", folded: Bool = false, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.notebookId = notebookId
        self.order = order
        self.title = title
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
}

/// The last page and the last use. Apart from the notebook, so opening one never looks newer than a change of its name.
public struct NotebookPlace: Codable, Hashable, Sendable {
    public var notebookId: String
    public var pageId: String
    public var updatedAt: String

    public init(notebookId: String, pageId: String, updatedAt: String) {
        self.notebookId = notebookId
        self.pageId = pageId
        self.updatedAt = updatedAt
    }
}

public enum Order {
    /// An order between two neighbours; nil stands for the end of the row. Nil when no number fits between them.
    public static func between(_ before: Double?, _ after: Double?) -> Double? {
        guard let before else { return after.map { $0 - 1 } ?? 1 }
        guard let after else { return before + 1 }
        let middle = before + (after - before) / 2
        return middle > before && middle < after ? middle : nil
    }

    /// Gives `id` a place in a sorted row, counted without the thing itself. Returns only the records that changed: nearly always one.
    /// `row` may hold `id` already, or not yet.
    public static func place<T: Arranged>(_ thing: T, at index: Int, in row: [T]) -> [T] {
        var thing = thing
        var others = row.filter { $0.id != thing.id }
        let at = min(max(index, 0), others.count)
        if let order = between(at > 0 ? others[at - 1].order : nil, at < others.count ? others[at].order : nil) {
            thing.order = order
            return [thing]
        }
        others.insert(thing, at: at)
        return others.enumerated().compactMap { i, old in
            var new = old
            new.order = Double(i + 1)
            return new.order == old.order && new.id != thing.id ? nil : new
        }
    }
}
