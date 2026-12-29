import Foundation

// The Swift side of packages/core/src/types.ts. Field names and meanings must stay the same there and here.

public enum Direction: String, Codable, Sendable { case rtl, ltr }
public enum BookStatus: String, Codable, Sendable { case reading, finished, later }
public enum BookFormat: String, Codable, Sendable { case pdf, epub }

public struct Edition: Codable, Hashable, Sendable {
    public var id: String
    public var format: BookFormat
    public var fileName: String
    public var sha256: String
    public var sizeBytes: Int
    public var importedAt: String

    public init(id: String, format: BookFormat, fileName: String, sha256: String, sizeBytes: Int, importedAt: String) {
        self.id = id
        self.format = format
        self.fileName = fileName
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.importedAt = importedAt
    }
}

/// The four approved looks of a drawn cover.
public enum CoverStyle: String, Codable, CaseIterable, Sendable { case ivory, night, color, horizon }

public struct Book: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var author: String
    public var language: String?
    public var direction: Direction
    public var status: BookStatus
    public var favorite: Bool
    /// Small data URL.
    public var cover: String?
    /// Set when `cover` was drawn by Folio. The first cover is still in the book's own file.
    public var coverStyle: CoverStyle?
    public var edition: Edition
    /// Web address it came from, when the browser extension sent it. Without query or fragment.
    public var source: String?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, title: String, author: String, language: String? = nil, direction: Direction, status: BookStatus = .reading,
        favorite: Bool = false, cover: String? = nil, edition: Edition, source: String? = nil, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.language = language
        self.direction = direction
        self.status = status
        self.favorite = favorite
        self.cover = cover
        self.edition = edition
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct PdfLocator: Codable, Hashable, Sendable {
    public var editionId: String
    /// Zero-based. The page label shown to the reader is not a locator.
    public var pageIndex: Int
    /// x, y, width, height in 0...1 of the unrotated crop box, origin top-left.
    public var rects: [[Double]]?
    public var quote: String?

    public init(editionId: String, pageIndex: Int, rects: [[Double]]? = nil, quote: String? = nil) {
        self.editionId = editionId
        self.pageIndex = pageIndex
        self.rects = rects
        self.quote = quote
    }
}

public struct EpubLocator: Codable, Hashable, Sendable {
    public var editionId: String
    public var href: String
    /// UTF-16 offsets into the document text.
    public var start: Int
    public var end: Int
    public var quote: String
    public var prefix: String
    public var suffix: String
    public var progression: Double

    public init(editionId: String, href: String, start: Int, end: Int, quote: String, prefix: String, suffix: String, progression: Double) {
        self.editionId = editionId
        self.href = href
        self.start = start
        self.end = end
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
        self.progression = progression
    }
}

public enum Locator: Codable, Hashable, Sendable {
    case pdf(PdfLocator)
    case epub(EpubLocator)

    public static let version = 1
    private enum Key: String, CodingKey { case v, kind }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let v = try c.decode(Int.self, forKey: .v)
        guard v == Self.version else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "locator version \(v)")
        }
        switch try c.decode(BookFormat.self, forKey: .kind) {
        case .pdf: self = .pdf(try PdfLocator(from: decoder))
        case .epub: self = .epub(try EpubLocator(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(Self.version, forKey: .v)
        switch self {
        case .pdf(let l):
            try c.encode(BookFormat.pdf, forKey: .kind)
            try l.encode(to: encoder)
        case .epub(let l):
            try c.encode(BookFormat.epub, forKey: .kind)
            try l.encode(to: encoder)
        }
    }
}

public struct ReadingPosition: Codable, Hashable, Sendable {
    public var editionId: String
    public var locator: Locator
    /// 0...1 of the whole book.
    public var progress: Double
    public var label: String
    public var updatedAt: String

    public init(editionId: String, locator: Locator, progress: Double, label: String, updatedAt: String) {
        self.editionId = editionId
        self.locator = locator
        self.progress = progress
        self.label = label
        self.updatedAt = updatedAt
    }
}

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var locator: Locator
    public var label: String
    /// Set on the second version of a bookmark that two devices changed at once: the id of the other one.
    public var conflictOf: String?
    public var createdAt: String

    public init(id: String, editionId: String, locator: Locator, label: String, createdAt: String) {
        self.id = id
        self.editionId = editionId
        self.locator = locator
        self.label = label
        self.createdAt = createdAt
    }
}

public enum AnnotationColor: String, Codable, CaseIterable, Sendable { case sun, sage, clay, sky }
public enum AnnotationType: String, Codable, Sendable { case highlight, underline, note }

public struct Annotation: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var type: AnnotationType
    public var locator: Locator
    /// The author's words. Never mixed with personalText.
    public var quote: String
    /// The reader's words.
    public var personalText: String
    public var color: AnnotationColor
    /// Chapter or page name for display.
    public var place: String
    public var forReview: Bool
    public var revision: Int
    /// Set on the second version of a note that two devices changed at once: the id of the other one.
    public var conflictOf: String?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String, editionId: String, type: AnnotationType, locator: Locator, quote: String, personalText: String = "", color: AnnotationColor,
        place: String, forReview: Bool = false, revision: Int = 1, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.editionId = editionId
        self.type = type
        self.locator = locator
        self.quote = quote
        self.personalText = personalText
        self.color = color
        self.place = place
        self.forReview = forReview
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Reading order inside a book.
    public static func byPlace(_ a: Annotation, _ b: Annotation) -> Bool {
        if case .pdf(let p) = a.locator, case .pdf(let q) = b.locator {
            let (m, n) = (p.rects?.first?.dropFirst().first ?? 0, q.rects?.first?.dropFirst().first ?? 0)
            return (p.pageIndex, m, a.createdAt) < (q.pageIndex, n, b.createdAt)
        }
        if case .epub(let p) = a.locator, case .epub(let q) = b.locator, p.href == q.href { return p.start < q.start }
        return a.createdAt < b.createdAt
    }
}

public enum InkTool: String, Codable, Sendable { case pen, marker }

public struct InkStroke: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var pageIndex: Int
    public var tool: InkTool
    public var color: String
    /// 0...1. Without it a pen is solid and a marker is 0.35.
    public var opacity: Double?
    /// Fraction of the unrotated page width.
    public var width: Double
    /// x, y normalized like NormPoint; pressure 0...1.
    public var points: [[Double]]
    /// Draw order inside the page.
    public var order: Int
    public var createdAt: String
    /// Set when the stroke was moved after it was drawn.
    public var updatedAt: String?

    public init(
        id: String, editionId: String, pageIndex: Int, tool: InkTool, color: String, opacity: Double? = nil, width: Double, points: [[Double]], order: Int,
        createdAt: String, updatedAt: String? = nil
    ) {
        self.id = id
        self.editionId = editionId
        self.pageIndex = pageIndex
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

/// One stretch of reading. Stays on this device; the reader can turn it off.
public struct ReadingSession: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var editionId: String
    public var startAt: String
    public var endAt: String?
    public var activeSeconds: Double
    /// Pages turned to one opening after another. A jump does not count.
    public var pagesTurned: Int?

    public init(id: String, editionId: String, startAt: String, endAt: String? = nil, activeSeconds: Double = 0, pagesTurned: Int? = nil) {
        self.id = id
        self.editionId = editionId
        self.startAt = startAt
        self.endAt = endAt
        self.activeSeconds = activeSeconds
        self.pagesTurned = pagesTurned
    }
}
