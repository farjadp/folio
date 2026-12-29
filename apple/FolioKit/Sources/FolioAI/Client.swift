import Foundation

/// Sends one question with the reader's own key and gives the answer back as it is written.
/// Nothing here writes to disk or to a log: not the key, not the question, not the answer.
public struct AIClient: Sendable {
    private let session: URLSession

    public init() { self.init(configuration: .ephemeral) }

    #if DEBUG
    /// For tests: every request is answered inside the app.
    public init(answeringWith fake: URLProtocol.Type) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [fake]
        self.init(configuration: configuration)
    }
    #endif

    init(configuration: URLSessionConfiguration) {
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// Throws when the provider does not accept the key.
    public func check(_ provider: AIProvider, key: String) async throws {
        do {
            let (data, response) = try await session.data(for: provider.check(key: key))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw AIProvider.error(status: status, body: data) }
        } catch { throw Self.plain(error) }
    }

    public func ask(_ provider: AIProvider, model: String, key: String, _ question: AIQuestion) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { out in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: provider.ask(question, model: model, key: key))
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 4096 { break }
                        }
                        throw AIProvider.error(status: status, body: body)
                    }
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        switch provider.event(line.dropFirst(5).trimmingCharacters(in: .whitespaces)) {
                        case .text(let part): out.yield(part)
                        case .failed(let error): throw error
                        case .done:
                            out.finish()
                            return
                        case nil: break
                        }
                    }
                    // The connection closed without a last event: the answer may be cut.
                    throw AIError.interrupted
                } catch { out.finish(throwing: Self.plain(error)) }
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    /// The picture as the provider made it. It may be anything: check it before use.
    public func draw(_ provider: AIProvider, key: String, _ cover: CoverRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: provider.draw(cover, key: key))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw AIProvider.error(status: status, body: data) }
            return try provider.picture(in: data)
        } catch { throw Self.plain(error) }
    }

    private static func plain(_ error: Error) -> Error {
        if error is AIError || error is CancellationError { return error }
        guard let error = error as? URLError else { return AIError.server }
        switch error.code {
        case .cancelled: return CancellationError()
        case .networkConnectionLost: return AIError.interrupted
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed, .timedOut, .dnsLookupFailed: return AIError.offline
        default: return AIError.server
        }
    }
}

/// A redirect would carry the key to another address.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest) async -> URLRequest? { nil }
}
