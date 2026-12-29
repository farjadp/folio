import Foundation

// The Swift side of packages/core/src/connect.ts. Shared cases: packages/core/fixtures/connect-v1.json.

/// One line of text, also shown as a QR code.
public enum Connection: Equatable, Sendable {
    /// Connects a reading device to the whole library.
    case library(url: String, code: String)
    /// Lets a browser extension add books, and nothing else.
    case add(url: String, device: String, token: String, key: String)

    /// nil when it is not a connection code.
    public init?(_ typed: String) {
        guard let at = typed.firstIndex(of: "#"), let url = serverAddress(String(typed[..<at])) else { return nil }
        let secret = typed[typed.index(after: at)...].trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.hasPrefix("add.") {
            let parts = secret.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4, isDeviceId(parts[1]), isHex64(parts[2]), isHex64(parts[3]) else { return nil }
            self = .add(url: url, device: parts[1], token: parts[2], key: parts[3])
        } else {
            guard let code = readCode(secret) else { return nil }
            self = .library(url: url, code: code)
        }
    }

    public var text: String {
        switch self {
        case .library(let url, let code): "\(url)/#\(grouped(readCode(code) ?? code))"
        case .add(let url, let device, let token, let key): "\(url)/#add.\(device).\(token).\(key)"
        }
    }
}

func isHex64(_ s: String) -> Bool { s.wholeMatch(of: #/[0-9a-f]{64}/#) != nil }
private func isDeviceId(_ s: String) -> Bool { s.wholeMatch(of: #/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/#) != nil }

/// The bare address of a server, or nil. Only https, except on this computer.
public func serverAddress(_ typed: String) -> String? {
    let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    let full = typed.firstMatch(of: #/^[A-Za-z]+:\/\//#) == nil ? "https://\(typed)" : typed
    guard let u = URLComponents(string: full), let scheme = u.scheme?.lowercased(), let host = u.encodedHost?.lowercased(), !host.isEmpty else { return nil }
    guard scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)), (u.user ?? "").isEmpty, (u.password ?? "").isEmpty else { return nil }
    let port = u.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : ":\($0)" } ?? ""
    return "\(scheme)://\(host)\(port)"
}

/// What the extension says about a file it sends. A hint only: the library reads and checks the file itself.
public struct Arrival: Codable, Sendable {
    var v: Int
    public var title: String
    public var fileName: String
    public var format: String
    public var sha256: String
    public var sizeBytes: Int
    public var source: String?
    public var at: String

    /// nil when it is damaged or from a newer version.
    init?(json: String) {
        guard let a = try? JSONDecoder().decode(Arrival.self, from: Data(json.utf8)) else { return nil }
        guard a.v == 1, a.title.utf16.count <= 1000, a.fileName.utf16.count <= 1000, a.format == "pdf" || a.format == "epub", isHex64(a.sha256), a.sizeBytes > 0,
              a.source.map({ $0.utf16.count <= 4000 && isClean($0) }) ?? true, (try? Date(a.at, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))) != nil
        else { return nil }
        self = a
    }
}
/// Web address without user name, password, query and fragment: those can hold a private key to the file.
func cleanSource(_ address: String) -> String? {
    guard var u = URLComponents(string: address), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http", !(u.host ?? "").isEmpty else { return nil }
    (u.user, u.password, u.query, u.fragment, u.scheme) = (nil, nil, nil, nil, scheme)
    if u.percentEncodedPath.isEmpty { u.percentEncodedPath = "/" }
    return u.string
}
private func isClean(_ address: String) -> Bool {
    guard let u = URLComponents(string: address), u.scheme == "https" || u.scheme == "http", !(u.host ?? "").isEmpty else { return false }
    return u.user == nil && u.password == nil && u.query == nil && u.fragment == nil
}
