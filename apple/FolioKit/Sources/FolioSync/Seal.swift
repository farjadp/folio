import CryptoKit
import Foundation

// The Swift side of packages/core/src/seal.ts: end-to-end encryption, version 1. The keys and what each is for are described there.
// Shared vectors: packages/core/fixtures/seal-v1.json.

/// Wrong key, changed data, or sealed in a way this version does not know. Says nothing about the contents.
public struct SealError: Error {}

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

    /// "1.<key id>.<base64>". Bound to its name, so the server cannot swap two records.
    func seal(_ json: String, as name: String, iv: Data? = nil) throws -> String {
        "1.\(keyId).\(try sealBox(records, Data(json.utf8), "folio/record/1/\(name)", iv).base64EncodedString())"
    }
    func open(_ body: String, as name: String) throws -> String {
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "1", parts[1] == keyId, !parts[2].isEmpty, let box = Data(base64Encoded: String(parts[2])) else { throw SealError() }
        return String(decoding: try openBox(records, box, "folio/record/1/\(name)"), as: UTF8.self)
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
