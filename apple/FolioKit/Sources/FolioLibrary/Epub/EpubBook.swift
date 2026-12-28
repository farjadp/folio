import FolioCore
import Foundation
import ImageIO

/// One EPUB file, read as untrusted input. The same rules as apps/web/src/epub.ts: names are only keys inside the archive, never paths on disk,
/// and only what the book lists is ever given out. Nothing is unpacked to disk.
public final class EpubBook: @unchecked Sendable {
    public struct Item: Hashable, Sendable {
        /// The path inside the archive. Locators keep this.
        public let href: String
        /// How much of the book this file is. Used to measure progress.
        public let size: Int
    }

    public struct Entry: Hashable, Sendable {
        public let label: String
        public let href: String
        public let fragment: String?
        public let depth: Int
    }

    public struct Limits: Sendable {
        public var entries = 20_000
        public var entry = 256 << 20
        public var total = 1 << 30
        /// A chapter or style sheet. Larger ones would exhaust the page's memory.
        public var text = 32 << 20
        public var image = 64 << 20
        /// Width times height. A tiny file can promise an enormous picture.
        public var pixels = 80_000_000
        public init() {}
    }

    public let title: String
    public let author: String
    public let language: String
    /// What the book says about itself, if anything.
    public let direction: Direction?
    public let spine: [Item]
    public let contents: [Entry]
    private let coverHref: String?
    private let types: [String: String]
    private let mangled: Set<String>
    private let zip: ZipReader
    private let limits: Limits
    private let places: [String: Int]

    public init(url: URL, limits: Limits = Limits()) throws {
        guard let zip = try? ZipReader(url: url) else { throw LibraryError.corrupt }
        self.zip = zip
        self.limits = limits
        let sizes = zip.sizes
        guard sizes.count <= limits.entries, sizes.allSatisfy({ $0 <= limits.entry }), sizes.reduce(0, +) <= limits.total else { throw LibraryError.tooLarge }
        guard zip.size(of: "META-INF/container.xml") != nil else {
            // Word files and backups are archives too.
            throw zip.size(of: "mimetype") == nil ? LibraryError.unsupported : LibraryError.corrupt
        }
        if ["META-INF/license.lcpl", "META-INF/rights.xml", "META-INF/sinf.xml"].contains(where: { zip.size(of: $0) != nil }) || zip.hasLockedEntries { throw LibraryError.drm }

        func xml(_ name: String) throws -> XmlNode {
            guard let source = Self.text(name, zip, limits), let root = XmlNode.parse(source) else { throw LibraryError.corrupt }
            return root
        }
        var mangled = Set<String>()
        if zip.size(of: "META-INF/encryption.xml") != nil {
            for data in try xml("META-INF/encryption.xml").all("EncryptedData") {
                let method = data.first("EncryptionMethod")?["Algorithm"] ?? ""
                // Hiding a font from copying is not a lock on the book. The book then shows in our own font.
                guard method.contains("idpf.org/2008/embedding") || method.contains("ns.adobe.com/pdf/enc#RC") else { throw LibraryError.drm }
                mangled.insert(Self.resolve(data.first("CipherReference")?["URI"] ?? "", from: ""))
            }
        }
        self.mangled = mangled

        guard let packagePath = try xml("META-INF/container.xml").first("rootfile")?["full-path"] else { throw LibraryError.corrupt }
        let package = try xml(packagePath)
        title = package.first("title")?.words ?? ""
        author = package.all("creator").map(\.words).filter { !$0.isEmpty }.joined(separator: "، ")
        language = package.first("language")?.words ?? ""

        var items: [String: (href: String, type: String, properties: [Substring])] = [:], order: [String] = [], types: [String: String] = [:]
        for item in package.all("item") {
            let id = item["id"] ?? "", href = Self.resolve(item["href"] ?? "", from: packagePath), type = item["media-type"] ?? ""
            if items[id] == nil { order.append(id) }
            items[id] = (href, type, (item["properties"] ?? "").split(separator: " "))
            types[href] = type
        }
        self.types = types
        let spineNode = package.first("spine")
        direction = spineNode?["page-progression-direction"].flatMap(Direction.init)
        let spine: [Item] = (spineNode?.all("itemref") ?? []).compactMap { ref in
            guard let item = items[ref["idref"] ?? ""], let size = zip.size(of: item.href), item.type.contains("html") || item.type.contains("xml") else { return nil }
            return Item(href: item.href, size: max(1, size))
        }
        guard !spine.isEmpty else { throw LibraryError.corrupt }
        guard spine.allSatisfy({ $0.size <= limits.text }) else { throw LibraryError.tooLarge }
        self.spine = spine
        places = Dictionary(spine.enumerated().map { ($1.href, $0) }, uniquingKeysWith: { a, _ in a })

        let list = order.compactMap { items[$0] }
        let named = package.all("meta").first { $0["name"] == "cover" }?["content"]
        coverHref = (list.first { $0.properties.contains("cover-image") } ?? named.flatMap { items[$0] })?.href
        let nav = list.first { $0.properties.contains("nav") }?.href
        let ncx = (spineNode?["toc"].flatMap { items[$0] } ?? list.first { $0.type == "application/x-dtbncx+xml" })?.href
        // A broken table of contents must not block reading.
        contents = Self.contents(nav: nav, ncx: ncx) { Self.text($0, zip, limits).flatMap(XmlNode.parse) }
    }

    public func index(of href: String) -> Int? { places[href] }

    /// Right to left when the book says so, or when its language is written so. nil when only the text can tell.
    public var readingDirection: Direction? {
        if let direction { return direction }
        guard !language.isEmpty else { return nil }
        return language.firstMatch(of: #/^(fa|ar|he|ur|ps|ckb|yi|dv|sd|ug)\b/#.ignoresCase()) != nil ? .rtl : .ltr
    }

    /// Rough words from the start of the book, only to guess its direction.
    var sample: String {
        var out = ""
        for item in spine.prefix(6) where out.utf16.count < 2000 {
            guard let source = text(item.href) else { continue }
            let body = source.firstRange(of: "<body").map { source[$0.lowerBound...] } ?? source[...]
            out += String(body.prefix(40_000)).replacing(#/<[^>]*>/#, with: " ")
        }
        return out
    }

    // MARK: Files of the book

    /// A chapter or a style sheet, decoded.
    public func text(_ name: String) -> String? { Self.text(name, zip, limits) }

    /// A picture or a font of this book, recognised by its bytes. Everything else does not exist for the page.
    public func resource(_ name: String) -> (data: Data, type: String)? {
        guard !mangled.contains(name), let data = try? zip.data(name, limit: limits.image) else { return nil }
        let head = [UInt8](data.prefix(16))
        func starts(_ s: String, at: Int = 0) -> Bool { head.dropFirst(at).starts(with: Array(s.utf8)) }
        let picture: String? = if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { "image/png" }
            else if head.starts(with: [0xFF, 0xD8, 0xFF]) { "image/jpeg" }
            else if starts("GIF8") { "image/gif" }
            else if starts("RIFF"), starts("WEBP", at: 8) { "image/webp" }
            else if starts("ftypavif", at: 4) { "image/avif" }
            else { nil }
        if let picture {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = facts[kCGImagePropertyPixelWidth] as? Int, let h = facts[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0, w <= limits.pixels / h
            else { return nil }
            return (data, picture)
        }
        // As an image, an SVG cannot run script or load anything.
        if types[name] == "image/svg+xml" { return (data, "image/svg+xml") }
        if head.starts(with: [0, 1, 0, 0]) || starts("true") { return (data, "font/ttf") }
        if starts("OTTO") { return (data, "font/otf") }
        if starts("wOFF") { return (data, "font/woff") }
        if starts("wOF2") { return (data, "font/woff2") }
        return nil
    }

    /// A small JPEG as a data URL, the way books keep their cover.
    var cover: String? {
        guard let coverHref, let (data, type) = resource(coverHref), type.hasPrefix("image/"), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 540]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(target) ? "data:image/jpeg;base64," + (out as Data).base64EncodedString() : nil
    }

    // MARK: Parts

    /// Resolves a relative path. The result is only looked up in the archive, so ".." cannot escape anywhere.
    static func resolve(_ relative: String, from base: String) -> String {
        let bare = String(relative.prefix { $0 != "?" && $0 != "#" })
        let path = bare.removingPercentEncoding ?? bare
        var parts = path.hasPrefix("/") ? [] : base.split(separator: "/", omittingEmptySubsequences: false).dropLast().map(String.init)
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    private static func text(_ name: String, _ zip: ZipReader, _ limits: Limits) -> String? {
        guard let data = try? zip.data(name, limit: limits.text) else { return nil }
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) }
        let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        let head = String(decoding: body.prefix(120), as: UTF8.self)
        if let name = head.firstMatch(of: #/encoding=["']([\w-]+)/#)?.output.1, name.lowercased() != "utf-8" {
            let known = CFStringConvertIANACharSetNameToEncoding(String(name) as CFString)
            // Browsers read ISO-8859-1 as Windows-1252.
            let wanted = known == CFStringEncoding(CFStringBuiltInEncodings.isoLatin1.rawValue) ? CFStringEncoding(CFStringBuiltInEncodings.windowsLatin1.rawValue) : known
            if known != kCFStringEncodingInvalidId, let text = String(data: body, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(wanted))) { return text }
        }
        return String(decoding: body, as: UTF8.self)
    }

    private static func contents(nav: String?, ncx: String?, _ xml: (String) -> XmlNode?) -> [Entry] {
        var out: [Entry] = []
        func add(_ label: String, _ base: String, _ href: String?, _ depth: Int) {
            guard out.count < 5000, !label.isEmpty, let href, !href.isEmpty else { return }
            let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            out.append(Entry(label: label, href: href.hasPrefix("#") ? base : resolve(href, from: base), fragment: parts.count > 1 ? String(parts[1]) : nil, depth: depth))
        }
        func depth(_ node: XmlNode, of name: String, below root: XmlNode?) -> Int {
            var n = 0, p = node.parent
            while let q = p, q !== root {
                if q.name == name { n += 1 }
                p = q.parent
            }
            return n
        }
        if let nav, let root = xml(nav) {
            let navs = root.name == "nav" ? [root] : root.all("nav")
            if let toc = navs.first(where: { ($0["epub:type"] ?? "").split(separator: " ").contains("toc") }) ?? navs.first {
                for a in toc.all("a") { add(a.words, nav, a["href"], max(0, depth(a, of: "ol", below: toc) - 1)) }
            }
        }
        if out.isEmpty, let ncx, let root = xml(ncx) {
            for point in root.all("navPoint") { add(point.first("text")?.words ?? "", ncx, point.first("content")?["src"], depth(point, of: "navPoint", below: nil)) }
        }
        return out
    }
}
