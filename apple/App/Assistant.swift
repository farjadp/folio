import FolioAI
import SwiftUI

/// The optional helper. Off until the reader turns it on and brings a key. Reading never waits for it.
@MainActor @Observable
final class Assistant {
    static let shared = Assistant()

    enum Language: String, CaseIterable, Identifiable {
        case app, persian = "Persian", english = "English"
        var id: String { rawValue }
        var name: LocalizedStringKey {
            switch self {
            case .app: "Same as the app"
            case .persian: "Persian"
            case .english: "English"
            }
        }
    }

    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private let keys: KeyStore
    @ObservationIgnored private let client: AIClient

    var isOn: Bool { didSet { store.set(isOn, forKey: "ai.on") } }
    var provider: AIProvider { didSet { store.set(provider.rawValue, forKey: "ai.provider") } }
    var language: Language { didSet { store.set(language.rawValue, forKey: "ai.language") } }
    private var models: [String: String] { didSet { store.set(models, forKey: "ai.models") } }
    /// Providers the reader agreed to send text to without being asked each time.
    private(set) var allowed: Set<String> { didSet { store.set(Array(allowed), forKey: "ai.allowed") } }
    private(set) var withKey: Set<AIProvider> = []

    /// Nothing about AI is shown in the book before this is true.
    var isReady: Bool { isOn && withKey.contains(provider) }

    private init() {
        let name = Preferences.testName
        store = name.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        keys = name.map { KeyStore(service: "app.folio.reader.test.\($0)") } ?? KeyStore()
        #if DEBUG
        client = ProcessInfo.processInfo.environment["FOLIO_TEST_AI"] == nil ? AIClient() : AIClient(answeringWith: StagedAnswer.self)
        #else
        client = AIClient()
        #endif
        isOn = store.bool(forKey: "ai.on")
        provider = store.string(forKey: "ai.provider").flatMap(AIProvider.init) ?? .anthropic
        language = store.string(forKey: "ai.language").flatMap(Language.init) ?? .app
        models = store.dictionary(forKey: "ai.models") as? [String: String] ?? [:]
        allowed = Set(store.stringArray(forKey: "ai.allowed") ?? [])
        withKey = Set(AIProvider.allCases.filter(keys.has))
    }

    /// Providers that can draw a cover with a key the reader added. Empty while AI is off.
    var painters: [AIProvider] { isOn ? AIProvider.allCases.filter { $0.coverModel != nil && withKey.contains($0) } : [] }
    /// Asked for apart from text: a drawing costs more than an answer.
    func allowCovers(_ provider: AIProvider) { allowed.insert(provider.rawValue + ".cover") }
    func isAllowedCovers(_ provider: AIProvider) -> Bool { allowed.contains(provider.rawValue + ".cover") }

    func draw(_ provider: AIProvider, title: String, author: String, idea: String, kind: CoverRequest.Kind) async throws -> Data {
        guard let key = try keys.key(for: provider) else { throw AIError.key }
        guard let url = Bundle.main.url(forResource: kind == .object ? "sample-object" : "sample-scene", withExtension: "png") else { throw AIError.server }
        return try await client.draw(provider, key: key, CoverRequest(title: title, author: author, idea: idea, kind: kind, sample: Data(contentsOf: url)))
    }

    func model(of provider: AIProvider) -> String {
        // A model that was retired since falls back to the current default.
        models[provider.rawValue].flatMap { provider.models.contains($0) ? $0 : nil } ?? provider.models[0]
    }
    func setModel(_ model: String, of provider: AIProvider) { models[provider.rawValue] = model }

    func allow(_ provider: AIProvider) { allowed.insert(provider.rawValue) }
    func isAllowed(_ provider: AIProvider) -> Bool { allowed.contains(provider.rawValue) }
    func forgetPermissions() { allowed = [] }

    /// Saves a key only when the provider accepts it, or when there is no connection to ask.
    /// Returns false when it was saved without being checked.
    func addKey(_ key: String, for provider: AIProvider) async throws -> Bool {
        var checked = true
        do { try await client.check(provider, key: key) } catch AIError.offline { checked = false } catch AIError.busy { checked = false }
        try keys.save(key, for: provider)
        withKey.insert(provider)
        // The first key decides, so one key is enough to begin.
        if !withKey.contains(self.provider) { self.provider = provider }
        return checked
    }

    func test(_ provider: AIProvider) async throws {
        guard let key = try keys.key(for: provider) else { throw AIError.key }
        try await client.check(provider, key: key)
    }

    func deleteKey(of provider: AIProvider) throws {
        try keys.delete(provider)
        withKey.remove(provider)
        allowed.subtract([provider.rawValue, provider.rawValue + ".cover"])
        if self.provider == provider, let other = AIProvider.allCases.first(where: withKey.contains) { self.provider = other }
    }

    private var languageName: String {
        guard language == .app else { return language.rawValue }
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    func ask(_ task: AITask, title: String, pages: [AIPage]) throws -> AsyncThrowingStream<String, Error> {
        guard let key = try keys.key(for: provider) else { throw AIError.key }
        return client.ask(provider, model: model(of: provider), key: key, AIQuestion(task, title: title, pages: pages, language: languageName))
    }

    static func explain(_ error: Error) -> LocalizedStringKey {
        switch error as? AIError {
        case .key: "The provider did not accept this key. Make a new one and add it in Settings."
        case .billing: "This account has no credit left. Add credit on the provider's site."
        case .busy: "The provider is busy or your limit is reached. Try again in a minute."
        case .model: "This model is not available to your account. Choose another one in Settings."
        case .tooLong: "This text is too long for the model. Ask about fewer pages."
        case .declined: "The model declined to answer. Ask in another way, or choose another provider."
        case .offline: "There is no connection. Your book and notes work without it."
        case .interrupted: "The answer stopped before its end. Ask again for the rest."
        default: error is KeyStoreError ? "The device could not open its Keychain. Unlock it and try again." : "The provider had a problem. Try again later."
        }
    }
}

#if DEBUG
/// Stands in for all three providers in UI tests, so they need no key and no connection. A key with "bad" in it is refused.
final class StagedAnswer: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let refused = (request.value(forHTTPHeaderField: "x-api-key") ?? request.value(forHTTPHeaderField: "x-goog-api-key") ?? request.value(forHTTPHeaderField: "Authorization") ?? "bad").contains("bad")
        if !refused, request.url?.path().hasSuffix("images/edits") == true {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{\"data\":[{\"b64_json\":\"\(sample)\"}]}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let body = ["The reader answers the page. [p. 1]\\n", "A margin is a place to think. [p. 4]"]
            .map { "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"\($0)\"}}\n\n" }.joined()
            + "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"}}\n\n"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: refused ? 401 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// The cover drawing it gives back is the sample drawing it was sent.
    private var sample: String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["images"] as? [[String: String]])?.first?["image_url"]?.components(separatedBy: ",").last ?? ""
    }
}
#endif
