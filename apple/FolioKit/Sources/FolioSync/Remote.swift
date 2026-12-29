import Foundation

// The Swift side of packages/sync/src/remote.ts.

public enum Problem: String, Sendable {
    /// No connection. Wait and try again.
    case offline
    /// The server is busy or broken. Wait and try again.
    case busy
    /// The free plan's work for today is used up. It goes on after midnight UTC.
    case dayLimit
    /// This device was removed from the server, or the server was emptied.
    case notConnected
    case wrongCode
    /// The owner has not given the server its setup value.
    case notSetUp
    /// The server holds a library under another code. Going on would erase it: ask first, then `replace`.
    case inUse
    /// The library on the server was replaced or removed by another device.
    case libraryChanged
    /// No room for more notes.
    case full
    /// No room for more book files. Notes still sync.
    case filesFull
    /// This server keeps no book files.
    case noFiles
    /// The book file is not on the server yet: the device that has it did not finish.
    case notUploaded
    case notAllowed
    case failed
    // From here on: never said by a server.
    case damaged
    /// No room on this device.
    case noSpace
    /// This device does not open the Keychain now.
    case locked

    fileprivate var isFromServer: Bool { ![.offline, .damaged, .noSpace, .locked].contains(self) }
}

/// The detail holds a status code at most. Never a body, a name or a token.
public struct RemoteError: Error, CustomStringConvertible, Sendable {
    public let problem: Problem
    let detail: String
    let retryAfter: TimeInterval?
    init(_ problem: Problem, _ detail: String = "", retryAfter: TimeInterval? = nil) { (self.problem, self.detail, self.retryAfter) = (problem, detail, retryAfter) }
    public var description: String { "\(problem.rawValue) \(detail)" }
}

struct LibraryInfo: Codable, Sendable {
    var library: String
    var keyId: String
    var wrappedKey: String
    var version: Int
    var fileBytes: Int
    /// False on a server without a place for book files.
    var files: Bool
}
struct Change: Codable, Sendable {
    var key: String
    var base: Int
    var body: String
}
struct PushResult: Codable, Sendable {
    var key: String
    var ok: Bool
    var version: Int
}
struct Page: Codable, Sendable {
    struct Item: Codable, Sendable {
        var key: String
        var version: Int
        var body: String
    }
    var items: [Item]
    var version: Int
    var more: Bool
}
/// All that the engine needs.
protocol RecordRemote: Sendable {
    func push(_ library: String, _ changes: [Change]) async throws -> [PushResult]
    func pull(_ library: String, after: Int) async throws -> Page
}
struct FilePart: Codable, Sendable {
    var name: String
    /// Milliseconds since 1970.
    var at: Double
}
struct DeviceRow: Codable, Sendable {
    var id: String
    var role: String
    var label: String?
    var created: Double
    var seen: Double
    var me: Bool
}
struct WaitingArrival: Codable, Sendable {
    var sender: String
    var key: String
    var body: String
    var label: String?
}
struct ConnectRequest: Codable, Sendable {
    var proof: String
    var device: String
    var tokenHash: String
    /// Used only when the server has no library yet.
    var keyId: String
    var wrappedKey: String
    var replace: Bool?
}

/// The owner's server over plain HTTP. The token goes into a header, never into an address.
struct Remote: RecordRemote {
    let url: String
    var token: String?
    var session = Remote.session

    /// Remembers nothing: no cache, no cookies, no stored passwords.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.httpShouldSetCookies = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 300
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()
    /// A server that sends the token elsewhere is not the owner's.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    }

    private struct Said: Decodable { var error: String? }
    @discardableResult
    private func call(_ method: String, _ path: String, _ body: Data? = nil, isFile: Bool = false) async throws -> Data {
        guard let address = URL(string: "\(url)/v1/\(path)") else { throw RemoteError(.failed, "address") }
        // Four megabytes over a slow connection take a while.
        var request = URLRequest(url: address, timeoutInterval: isFile ? 300 : 60)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body {
            request.httpBody = body
            request.setValue(isFile ? "application/octet-stream" : "application/json", forHTTPHeaderField: "content-type")
        }
        let data: Data, response: HTTPURLResponse
        do {
            let (d, r) = try await session.data(for: request)
            guard let r = r as? HTTPURLResponse else { throw RemoteError(.failed) }
            (data, response) = (d, r)
        } catch {
            try Task.checkCancellation()
            throw RemoteError(.offline)
        }
        if (200 ..< 300).contains(response.statusCode) { return data }
        let wait = response.value(forHTTPHeaderField: "retry-after").flatMap(TimeInterval.init).flatMap { $0 > 0 ? $0 : nil }
        let said = (try? JSONDecoder().decode(Said.self, from: data))?.error.flatMap(Problem.init)
        // Without Folio's own word it is Cloudflare or something in between that answered.
        let problem = said.flatMap { $0.isFromServer ? $0 : nil } ?? (response.statusCode == 429 || response.statusCode >= 500 ? .busy : .failed)
        throw RemoteError(problem, String(response.statusCode), retryAfter: wait)
    }
    private func read<T: Decodable>(_ method: String, _ path: String, _ body: Data? = nil) async throws -> T {
        let data = try await call(method, path, body)
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw RemoteError(.failed, "answer") }
    }
    private func json(_ value: some Encodable) throws -> Data { try JSONEncoder().encode(value) }

    struct Connected: Decodable {
        var server: String
        var info: LibraryInfo
    }
    func connect(_ asked: ConnectRequest) async throws -> Connected { try await read("POST", "connect", json(asked)) }
    func open() async throws -> LibraryInfo? { try await read("GET", "library") }
    func push(_ library: String, _ changes: [Change]) async throws -> [PushResult] {
        try await read("POST", "push?library=\(library)&count=\(changes.count)", json(changes))
    }
    func pull(_ library: String, after: Int) async throws -> Page { try await read("GET", "pull?library=\(library)&after=\(after)") }
    func changeCode(_ library: String, setup: String, wrappedKey: String) async throws {
        try await call("POST", "code", json(["library": library, "setup": setup, "wrappedKey": wrappedKey]))
    }
    func devices() async throws -> [DeviceRow] { try await read("GET", "devices") }
    func label(_ id: String, _ label: String) async throws { try await call("PUT", "devices/\(id)", json(["label": label])) }
    func addSender(id: String, tokenHash: String, label: String) async throws {
        try await call("POST", "devices", json(["id": id, "tokenHash": tokenHash, "label": label]))
    }
    func removeDevice(_ id: String) async throws { try await call("DELETE", "devices/\(id)") }
    /// False: call again.
    func erase() async throws -> Bool {
        let more: [String: Bool] = try await read("DELETE", "everything")
        return more["more"] != true
    }
    func arrivals() async throws -> [WaitingArrival] { try await read("GET", "arrivals") }
    func arrivalPart(_ sender: String, _ key: String, _ part: Int) async throws -> Data { try await call("GET", "arrivals/\(sender)/\(key)/\(part)", isFile: true) }
    func takeArrival(_ sender: String, _ key: String) async throws { try await call("DELETE", "arrivals/\(sender)/\(key)") }

    func fileNames() async throws -> [String] { try await read("GET", "files") }
    func fileParts(_ name: String) async throws -> [FilePart] { try await read("GET", "files/\(name)") }
    func putFile(_ name: String, _ part: Int, _ bytes: Data) async throws { try await call("PUT", "files/\(name)/\(part)", bytes, isFile: true) }
    func getFile(_ name: String, _ part: Int) async throws -> Data { try await call("GET", "files/\(name)/\(part)", isFile: true) }
    func removeFile(_ name: String) async throws { try await call("DELETE", "files/\(name)") }
}
