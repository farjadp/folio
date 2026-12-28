import Foundation

public let exportVersion = 1

/// The same file as notesToMarkdown in packages/core/src/export.ts, byte for byte.
public func notesToMarkdown(_ book: Book, _ notes: [Annotation]) -> String {
    var out = [
        "---", "schema_version: \(exportVersion)", "book_id: \(quoted(book.id))", "edition_id: \(quoted(book.edition.id))",
        "title: \(quoted(book.title))", "author: \(quoted(book.author))", "source: folio", "---", "", "# \(book.title)",
    ]
    if !book.author.isEmpty { out += ["", book.author] }
    for n in notes {
        out += ["", "## \(n.place.isEmpty ? "—" : n.place)"]
        if !n.quote.isEmpty { out += ["", quoteBlock(n.quote)] }
        if !n.personalText.isEmpty { out += ["", trim(n.personalText)] }
        let source = "{\"id\":\(quoted(n.id)),\"createdAt\":\(quoted(n.createdAt)),\"locator\":\(slim(n.locator))}"
        // "--" would end the comment.
        out += ["", "<!-- folio \(source.replacingOccurrences(of: "--", with: "\\u002d\\u002d")) -->"]
    }
    return (out + [""]).joined(separator: "\n")
}

private struct NotesFile: Encodable {
    let format = "folio-notes"
    let schema_version = exportVersion
    let exported_at: String
    let books: [Book]
    let notes: [Annotation]
}

public func notesToJSON(_ books: [Book], _ notes: [Annotation], exportedAt: String) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
    let bare = books.map { book in
        var b = book
        b.cover = nil
        return b
    }
    return try encoder.encode(NotesFile(exported_at: exportedAt, books: bare, notes: notes))
}

public func safeFileName(_ name: String) -> String {
    let banned = CharacterSet(charactersIn: "\\/:*?\"<>|\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}").union(.controlCharacters.subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}\u{200E}\u{200F}")))
    let clean = name.components(separatedBy: banned).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let short = trim(String(String(clean.drop { $0 == "." }).unicodeScalars.prefix(80)))
    return short.isEmpty ? "folio" : short
}

private func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

private func quoteBlock(_ s: String) -> String {
    trim(s).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        .map { "> \($0)".replacing(#/\s+$/#, with: "") }.joined(separator: "\n")
}

/// Same escapes as JSON.stringify, so the two exports stay equal.
private func quoted(_ s: String) -> String {
    var out = "\""
    for u in s.unicodeScalars {
        switch u {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        case "\u{8}": out += "\\b"
        case "\u{C}": out += "\\f"
        case _ where u.value < 0x20: out += String(format: "\\u%04x", u.value)
        default: out.unicodeScalars.append(u)
        }
    }
    return out + "\""
}

/// Whole numbers have no ".0" in JavaScript.
private func number(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : "\(d)" }

/// The quote is already in the visible text.
private func slim(_ locator: Locator) -> String {
    switch locator {
    case .pdf(let l):
        let rects = l.rects.map { ",\"rects\":[" + $0.map { "[" + $0.map(number).joined(separator: ",") + "]" }.joined(separator: ",") + "]" } ?? ""
        return "{\"v\":1,\"kind\":\"pdf\",\"editionId\":\(quoted(l.editionId)),\"pageIndex\":\(l.pageIndex)\(rects)}"
    case .epub(let l):
        return "{\"v\":1,\"kind\":\"epub\",\"editionId\":\(quoted(l.editionId)),\"href\":\(quoted(l.href)),\"start\":\(l.start),\"end\":\(l.end)"
            + ",\"prefix\":\(quoted(l.prefix)),\"suffix\":\(quoted(l.suffix)),\"progression\":\(number(l.progression))}"
    }
}
