import FolioCore
import Foundation
import PDFKit

struct PdfMeta {
    var title: String
    var author: String
    var direction: Direction
    var cover: String?
}

/// `fileName` is the name the person knows; `url` may be a temporary copy.
func readPdf(at url: URL, fileName: String) throws -> PdfMeta {
    guard let document = PDFDocument(url: url) else { throw LibraryError.corrupt }
    guard !document.isLocked else { throw LibraryError.password }
    guard document.pageCount > 0, let first = document.page(at: 0) else { throw LibraryError.corrupt }
    func text(_ key: PDFDocumentAttribute) -> String {
        (document.documentAttributes?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    let title = text(.titleAttribute)
    var sample = ""
    for i in 0 ..< min(5, document.pageCount) where sample.utf16.count < 2000 { sample += document.page(at: i)?.string ?? "" }
    return PdfMeta(title: title, author: text(.authorAttribute), direction: guessPdfDirection(sample: sample, title: title, fileName: fileName), cover: coverImage(first))
}

private func coverImage(_ page: PDFPage) -> String? {
    let bounds = page.bounds(for: .cropBox)
    let turned = Rotation(degrees: page.rotation)
    let size = turned == .quarter || turned == .threeQuarter ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
    guard size.width > 0, size.height > 0 else { return nil }
    let image = page.thumbnail(of: CGSize(width: 360, height: 360 * size.height / size.width), for: .cropBox)
    #if canImport(UIKit)
    let data = image.jpegData(compressionQuality: 0.8)
    #else
    let data = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) }
    #endif
    return data.map { "data:image/jpeg;base64," + $0.base64EncodedString() }
}

public struct PageHit: Identifiable, Hashable, Sendable {
    public let pageIndex: Int
    public let hit: TextHit
    public var id: String { "\(pageIndex)-\(hit.start)" }
}

/// Searches a whole PDF away from the main thread. Has its own copy of the document, because PDFKit is not thread-safe.
public actor PdfSearch {
    private let document: PDFDocument?
    private var pages: [Int: (text: String, prepared: NormalizedText)] = [:]

    public init(url: URL) { document = PDFDocument(url: url) }

    public func find(_ query: String, limit: Int = 200) throws -> [PageHit] {
        guard let document else { return [] }
        var out: [PageHit] = []
        for i in 0 ..< document.pageCount where out.count < limit {
            try Task.checkCancellation()
            let page = pages[i] ?? {
                let text = document.page(at: i)?.string ?? ""
                return (text, NormalizedText(text))
            }()
            pages[i] = page
            out += searchText(page.text, query, limit: limit - out.count, prepared: page.prepared).map { PageHit(pageIndex: i, hit: $0) }
        }
        return out
    }
}
