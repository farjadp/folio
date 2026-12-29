import Compression
import CryptoKit
import Foundation

// The Swift side of packages/core/src/seal.ts: end-to-end encryption. The keys and what each is for are described there.
// Shared vectors: packages/core/fixtures/seal-v1.json, and seal-v2.json for packed records.

/// Wrong key, changed data, or sealed in a way this version does not know. Says nothing about the contents.
public struct SealError: Error {}
/// Not damaged: an update of this app may open it, so it must not be thrown away.
struct NewerSealError: Error {}

/// Never printed: a description would show nothing of the keys.
public struct LibraryKeys: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let keyId: String
    let records: SymmetricKey, files: SymmetricKey, names: SymmetricKey
    public var description: String { "LibraryKeys" }
    public var debugDescription: String { "LibraryKeys" }
    public var customMirror: Mirror { Mirror(self, children: []) }

    public init(keyId: String, raw: Data) {
        self.keyId = keyId
        let from = SymmetricKey(data: raw)
        func derive(_ info: String) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: from, salt: Data(), info: Data(info.utf8), outputByteCount: 32) }
        records = derive("folio/records/1")
        files = derive("folio/files/1")
        names = derive("folio/names/1")
    }

    private func hidden(_ name: String) -> String { hex(HMAC<SHA256>.authenticationCode(for: Data(name.utf8), using: names)) }
    /// The name of a record on the server. Tells neither the type nor the id.
    func name(ofRecord type: String, _ id: String) -> String { hidden("\(type)/\(id)") }
    /// The name of a file on the server. A plain hash would show which book it is.
    func name(ofFile sha256: String) -> String { hidden("file/\(sha256)") }

    /// "<version>.<key id>.<base64>". Bound to its name, so the server cannot swap two records. Version 2 is packed, version 1 is not: for the
    /// few that packing does not make smaller, and for those over `recordMax`, which are too large to send anyway.
    func seal(_ json: String, as name: String, iv: Data? = nil) throws -> String {
        let plain = Data(json.utf8), packed = plain.count > recordMax ? nil : pack(plain)
        return try seal(packed == nil ? 1 : 2, packed ?? plain, name, iv)
    }
    /// Always version 1: names of devices. They are tiny, and an app from before version 2 can still show them.
    func sealSmall(_ json: String, as name: String) throws -> String { try seal(1, Data(json.utf8), name, nil) }
    private func seal(_ version: Int, _ inside: Data, _ name: String, _ iv: Data?) throws -> String {
        "\(version).\(keyId).\(try sealBox(records, inside, "folio/record/\(version)/\(name)", iv).base64EncodedString())"
    }
    func open(_ body: String, as name: String) throws -> String {
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, (1 ... 4).contains(parts[0].utf8.count), parts[0].utf8.allSatisfy({ (48 ... 57).contains($0) }), parts[0].first != "0",
              let version = Int(parts[0]), parts[1] == keyId, !parts[2].isEmpty else { throw SealError() }
        guard version <= sealVersion else { throw NewerSealError() }
        guard let box = Data(base64Encoded: String(parts[2])) else { throw SealError() }
        let inside = try openBox(records, box, "folio/record/\(version)/\(name)")
        return String(decoding: version == 2 ? try unpack(inside) : inside, as: UTF8.self)
    }
    func sealPart(_ plain: Data, of name: String, _ index: Int, _ parts: Int, iv: Data? = nil) throws -> Data {
        try sealBox(files, plain, "folio/file/1/\(name)/\(index)/\(parts)", iv)
    }
    func openPart(_ box: Data, of name: String, _ index: Int, _ parts: Int) throws -> Data { try openBox(files, box, "folio/file/1/\(name)/\(index)/\(parts)") }
}

func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
/// Only for text that was checked to be hex.
func unhex(_ s: String) -> Data {
    let digits = s.utf8.map { UInt8(Character(UnicodeScalar($0)).hexDigitValue ?? 0) }
    return Data(stride(from: 0, to: digits.count - 1, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
}
func randomBytes(_ count: Int) -> Data { SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) } }

/// iv (12 bytes), ciphertext, tag (16 bytes). `about` is not secret, but opening fails when it differs.
private func sealBox(_ key: SymmetricKey, _ plain: Data, _ about: String, _ iv: Data?) throws -> Data {
    let nonce = try iv.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
    guard let out = try AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: Data(about.utf8)).combined else { throw SealError() }
    return out
}
private func openBox(_ key: SymmetricKey, _ box: Data, _ about: String) throws -> Data {
    do { return try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key, authenticating: Data(about.utf8)) } catch { throw SealError() }
}

// MARK: Packing, raw DEFLATE

/// The newest seal of a record that this code opens.
let sealVersion = 2
/// The most a record may open to. A sender holds a key of its own and could pack endless zeros.
let recordMax = 4 * 1024 * 1024

/// nil when it would not be smaller.
private func pack(_ plain: Data) -> Data? {
    guard plain.count > 1 else { return nil }
    var out = Data(count: plain.count - 1)
    let size = out.withUnsafeMutableBytes { to in
        plain.withUnsafeBytes { from in
            compression_encode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, to.count, from.bindMemory(to: UInt8.self).baseAddress!, from.count, nil, COMPRESSION_ZLIB)
        }
    }
    return size > 0 ? out.prefix(size) : nil
}
/// Refuses what is cut off or grows beyond `recordMax`.
private func unpack(_ packed: Data) throws -> Data {
    guard !packed.isEmpty else { throw SealError() }
    let room = 64 * 1024, buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: room)
    defer { buffer.deallocate() }
    return try packed.withUnsafeBytes { from in
        let source = from.bindMemory(to: UInt8.self).baseAddress!
        var stream = compression_stream(dst_ptr: buffer, dst_size: room, src_ptr: source, src_size: from.count, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw SealError() }
        defer { compression_stream_destroy(&stream) }
        (stream.src_ptr, stream.src_size) = (source, from.count)
        var out = Data()
        while true {
            (stream.dst_ptr, stream.dst_size) = (buffer, room)
            let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue)), written = room - stream.dst_size
            guard status != COMPRESSION_STATUS_ERROR, out.count + written <= recordMax else { throw SealError() }
            out.append(buffer, count: written)
            if status == COMPRESSION_STATUS_END { return out }
            guard written > 0 else { throw SealError() }
        }
    }
}

// MARK: The owner's code

/// Crockford base32: no I, L, O or U.
private let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
func newCode() -> String { grouped(String(randomBytes(25).map { letters[Int($0 & 31)] })) }
func grouped(_ code: String) -> String {
    let all = Array(code)
    return stride(from: 0, to: all.count, by: 5).map { String(all[$0 ..< min($0 + 5, all.count)]) }.joined(separator: "-")
}
/// Forgives case, spaces, dashes and the letters people confuse. nil when it cannot be a code.
public func readCode(_ typed: String) -> String? {
    let s = typed.uppercased().filter { !$0.isWhitespace && $0 != "-" }.map { $0 == "O" ? "0" : $0 == "I" || $0 == "L" ? "1" : $0 }
    return s.count == 25 && s.allSatisfy(letters.contains) ? String(s) : nil
}

private func derive(from code: String, salt: String, info: String) throws -> SymmetricKey {
    guard let s = readCode(code) else { throw SealError() }
    return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(s.utf8)), salt: Data(salt.utf8), info: Data(info.utf8), outputByteCount: 32)
}
/// Seals the library key with the code. This is all the server ever gets of it.
func wrapLibraryKey(_ raw: Data, code: String, keyId: String, iv: Data? = nil) throws -> String {
    try sealBox(derive(from: code, salt: keyId, info: "folio/wrap/1"), raw, "folio/key/1/\(keyId)", iv).base64EncodedString()
}
func unwrapLibraryKey(_ wrapped: String, code: String, keyId: String) throws -> Data {
    guard let box = Data(base64Encoded: wrapped) else { throw SealError() }
    return try openBox(derive(from: code, salt: keyId, info: "folio/wrap/1"), box, "folio/key/1/\(keyId)")
}

func sha256Hex(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }
/// Sent when a device connects. The server keeps only its hash, and cannot get the code or the library key from it.
func joinProof(_ code: String) throws -> String { try hex(derive(from: code, salt: "", info: "folio/join/1").withUnsafeBytes { Data($0) }) }
/// The owner puts this into their own server before its first use. Not a secret: only the code itself opens the server.
func setupValue(_ code: String) throws -> String { sha256Hex(try joinProof(code)) }
/// A device makes its own token and tells the server only its hash.
func newToken() -> String { hex(randomBytes(32)) }

/// Files travel in parts, so an interrupted upload continues where it stopped.
let filePart = 4 * 1024 * 1024
func partCount(_ sizeBytes: Int) -> Int { max(1, (sizeBytes + filePart - 1) / filePart) }
