import Compression
import Foundation

enum ZipError: Error { case damaged, missing, tooLarge }

private extension Data {
    mutating func put16(_ v: Int) { append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
    mutating func put32(_ v: UInt32) { append(contentsOf: (0 ..< 4).map { UInt8(v >> (8 * $0) & 0xFF) }) }
    func u16(_ at: Int) -> Int { Int(self[startIndex + at]) | Int(self[startIndex + at + 1]) << 8 }
    func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
}

/// Writes entries without compression: PDFs do not shrink, and nothing has to be held in memory twice.
final class ZipWriter {
    private let out: FileHandle
    private var directory = Data()
    private var offset = 0
    private var count = 0

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        out = try FileHandle(forWritingTo: url)
    }

    func add(_ name: String, _ data: Data) throws {
        // Larger archives need ZIP64, which the web app cannot read either.
        guard offset + data.count < 0xFFFF_0000, count < 0xFFFF else { throw ZipError.tooLarge }
        let bytes = Data(name.utf8)
        var fields = Data()
        fields.put16(20) // version needed
        fields.put16(0x0800) // UTF-8 names
        fields.put16(0) // stored
        fields.put16(0) // time
        fields.put16(0x0021) // 1980-01-01
        fields.put32(crc32(data))
        fields.put32(UInt32(data.count))
        fields.put32(UInt32(data.count))
        fields.put16(bytes.count)
        fields.put16(0)
        var local = Data([0x50, 0x4B, 3, 4])
        local.append(fields)
        local.append(bytes)
        directory.append(contentsOf: [0x50, 0x4B, 1, 2])
        directory.put16(20)
        directory.append(fields)
        directory.put16(0) // comment
        directory.put16(0) // disk
        directory.put16(0) // internal attributes
        directory.put32(0) // external attributes
        directory.put32(UInt32(offset))
        directory.append(bytes)
        try out.write(contentsOf: local)
        try out.write(contentsOf: data)
        offset += local.count + data.count
        count += 1
    }

    func finish() throws {
        var end = Data([0x50, 0x4B, 5, 6])
        end.put32(0)
        end.put16(count)
        end.put16(count)
        end.put32(UInt32(directory.count))
        end.put32(UInt32(offset))
        end.put16(0)
        try out.write(contentsOf: directory)
        try out.write(contentsOf: end)
        try out.synchronize()
        try out.close()
    }
}

/// Reads entries by name. Names are only keys, never paths, so an entry cannot be written outside its place.
final class ZipReader {
    private struct Entry { var method: Int, crc: UInt32, packed: Int, size: Int, offset: Int, isLocked: Bool }
    private let file: Data
    private var entries: [String: Entry] = [:]
    var names: [String] { Array(entries.keys) }
    /// What the archive says each entry will be when opened. `data` never gives more than this.
    var sizes: [Int] { entries.values.map(\.size) }
    var hasLockedEntries: Bool { entries.values.contains(where: \.isLocked) }
    func size(of name: String) -> Int? { entries[name]?.size }
    func has(_ name: String) -> Bool { entries[name] != nil }

    init(url: URL) throws {
        file = try Data(contentsOf: url, options: .alwaysMapped)
        guard file.count >= 22 else { throw ZipError.damaged }
        var end = file.count - 22
        let stop = max(0, end - 0xFFFF)
        while file.u32(end) != 0x0605_4B50 {
            guard end > stop else { throw ZipError.damaged }
            end -= 1
        }
        var at = file.u32(end + 16)
        for _ in 0 ..< file.u16(end + 10) {
            guard at >= 0, at + 46 <= file.count, file.u32(at) == 0x0201_4B50 else { throw ZipError.damaged }
            let name = file.u16(at + 28)
            guard at + 46 + name <= file.count else { throw ZipError.damaged }
            let key = String(decoding: file[(at + 46) ..< (at + 46 + name)], as: UTF8.self)
            entries[key] = Entry(method: file.u16(at + 10), crc: UInt32(file.u32(at + 16)), packed: file.u32(at + 20), size: file.u32(at + 24), offset: file.u32(at + 42), isLocked: file.u16(at + 8) & 1 == 1)
            at += 46 + name + file.u16(at + 30) + file.u16(at + 32)
        }
    }

    func data(_ name: String, limit: Int) throws -> Data {
        guard let e = entries[name] else { throw ZipError.missing }
        guard e.size <= limit else { throw ZipError.tooLarge }
        guard e.offset + 30 <= file.count, file.u32(e.offset) == 0x0403_4B50 else { throw ZipError.damaged }
        let start = e.offset + 30 + file.u16(e.offset + 26) + file.u16(e.offset + 28)
        guard start + e.packed <= file.count else { throw ZipError.damaged }
        let packed = file[start ..< (start + e.packed)]
        let out: Data
        switch e.method {
        case 0 where e.packed == e.size: out = Data(packed)
        case 8: out = try inflate(packed, size: e.size)
        default: throw ZipError.damaged
        }
        guard crc32(out) == e.crc else { throw ZipError.damaged }
        return out
    }

    /// Never writes more than the size the archive announced, so a small entry cannot grow without end.
    private func inflate(_ packed: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        // Deflate cannot do better than about 1032 to 1. A bigger promise is a trap, not a book.
        guard size / 1100 <= packed.count else { throw ZipError.damaged }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from in
                compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size, from.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.damaged }
        return out
    }
}

private let crcTable: [UInt32] = (0 ..< 256).map { i in (0 ..< 8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }

func crc32(_ data: Data) -> UInt32 {
    var c: UInt32 = 0xFFFF_FFFF
    crcTable.withUnsafeBufferPointer { table in
        data.withUnsafeBytes { bytes in for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
    }
    return c ^ 0xFFFF_FFFF
}
