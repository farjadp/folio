import Foundation

/// A small tree for the few XML files an EPUB describes itself with. Names have no prefix, so `dc:title` is `title`.
final class XmlNode {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XmlNode] = []
    private(set) weak var parent: XmlNode?
    fileprivate var pieces: [Piece] = []
    fileprivate enum Piece { case text(String), node(XmlNode) }

    fileprivate init(_ name: String, _ attributes: [String: String], parent: XmlNode?) {
        self.name = name
        self.attributes = attributes
        self.parent = parent
    }
    fileprivate func add(_ node: XmlNode) {
        children.append(node)
        pieces.append(.node(node))
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    /// Every element of this name below this one, in document order.
    func all(_ name: String) -> [XmlNode] {
        var out: [XmlNode] = [], stack = Array(children.reversed())
        while let node = stack.popLast() {
            if node.name == name { out.append(node) }
            stack.append(contentsOf: node.children.reversed())
        }
        return out
    }
    func first(_ name: String) -> XmlNode? { all(name).first }

    /// The words inside, with single spaces.
    var words: String {
        var out = ""
        func walk(_ node: XmlNode) {
            for piece in node.pieces {
                switch piece {
                case .text(let s): out += s
                case .node(let n): walk(n)
                }
            }
        }
        walk(self)
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// nil when the file is not well formed or is built to exhaust memory.
    static func parse(_ source: String) -> XmlNode? {
        // Without a document type there are no entities to define, fetch or multiply. The few names books really use are put in by hand.
        var text = source.replacing(#/<!DOCTYPE[^>\[]*(\[[^\]]*\]\s*)?>/#, with: "").replacing(#/^\uFEFF?\s*<\?xml[^>]*\?>/#, with: "")
        if text.contains("&") {
            text = text.replacing(#/&([A-Za-z]+);/#) { names[String($0.output.1)] ?? String($0.output.0) }
        }
        let builder = Builder()
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        return parser.parse() ? builder.root : nil
    }

    private static let names = [
        "nbsp": "\u{A0}", "shy": "\u{AD}", "zwnj": "\u{200C}", "zwj": "\u{200D}", "ndash": "–", "mdash": "—", "hellip": "…", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "copy": "©", "eacute": "é", "egrave": "è", "middot": "·", "bull": "•",
    ]

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XmlNode?
        private var open: [XmlNode] = []
        private var count = 0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
            count += 1
            guard open.count < 200, count < 200_000 else { return parser.abortParsing() }
            let bare = name.split(separator: ":").last.map(String.init) ?? name
            let node = XmlNode(bare, attributes, parent: open.last)
            open.last?.add(node)
            if root == nil { root = node }
            open.append(node)
        }
        func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) { open.removeLast() }
        func parser(_: XMLParser, foundCharacters s: String) { open.last?.pieces.append(.text(s)) }
        func parser(_: XMLParser, foundCDATA data: Data) { open.last?.pieces.append(.text(String(decoding: data, as: UTF8.self))) }
    }
}
