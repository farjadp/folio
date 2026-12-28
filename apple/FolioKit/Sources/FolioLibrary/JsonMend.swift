import Foundation

/// JavaScript can cut an emoji in half and write the half into JSON as `\ud83d`. Foundation then refuses the whole file, so one such note would
/// make a backup unreadable. The half letter becomes the replacement character; every other byte stays.
func mendHalfLetters(_ json: Data) -> Data {
    guard json.range(of: Data("\\ud".utf8)) != nil || json.range(of: Data("\\uD".utf8)) != nil else { return json }
    let bytes = [UInt8](json)
    var out = Data(capacity: bytes.count)
    func unit(_ at: Int) -> UInt16? {
        guard at + 6 <= bytes.count, bytes[at] == 0x5C, bytes[at + 1] == 0x75 else { return nil }
        return UInt16(String(decoding: bytes[at + 2 ..< at + 6], as: UTF8.self), radix: 16)
    }
    var i = 0
    while i < bytes.count {
        guard bytes[i] == 0x5C else {
            out.append(bytes[i])
            i += 1
            continue
        }
        guard let first = unit(i), UTF16.isSurrogate(first) else {
            // Two bytes at once, so an escaped backslash is never read as the start of the next escape.
            out.append(contentsOf: bytes[i ..< min(i + 2, bytes.count)])
            i += 2
            continue
        }
        if UTF16.isLeadSurrogate(first), let second = unit(i + 6), UTF16.isTrailSurrogate(second) {
            out.append(contentsOf: bytes[i ..< i + 12])
            i += 12
        } else {
            out.append(contentsOf: Data("\\ufffd".utf8))
            i += 6
        }
    }
    return out
}
