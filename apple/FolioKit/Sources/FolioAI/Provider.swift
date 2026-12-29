import Foundation

public enum AIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case anthropic, openai, gemini

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .anthropic: "Anthropic Claude"
        case .openai: "OpenAI"
        case .gemini: "Google Gemini"
        }
    }

    /// Checked against each provider's documentation on 2026-12-28. The first one is used until the reader picks another.
    public var models: [String] {
        switch self {
        case .anthropic: ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5", "claude-fable-5-2"]
        case .openai: ["gpt-6.2-sol", "gpt-6.3-astra", "gpt-6.1-terra", "gpt-6-luna"]
        case .gemini: ["gemini-3.8-flash", "gemini-helium", "gemini-3.5-flash-lite"]
        }
    }

    /// Where the reader makes a key.
    public var keyPage: URL {
        switch self {
        case .anthropic: URL(string: "https://platform.claude.com/settings/keys")!
        case .openai: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/api-keys")!
        }
    }
}

/// One question. Folio keeps no conversation, so nothing sent earlier is sent again.
public struct AIQuestion: Sendable, Equatable {
    public var system: String
    public var prompt: String
    public init(system: String, prompt: String) {
        self.system = system
        self.prompt = prompt
    }
}

public enum AIError: Error, Equatable, Sendable {
    /// The key is wrong, revoked or has no access.
    case key
    /// No money or credit left on the reader's account.
    case billing
    case busy
    case model
    case tooLong
    /// The model declined to answer.
    case declined
    case offline
    /// The answer stopped before its end. What arrived is still shown.
    case interrupted
    case server
}

enum AIEvent: Equatable {
    case text(String)
    case done
    case failed(AIError)
}

extension AIProvider {
    func base(_ path: String, key: String) -> URLRequest {
        let host = switch self {
        case .anthropic: "https://api.anthropic.com/v1/"
        case .openai: "https://api.openai.com/v1/"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/"
        }
        // The key travels in a header, never in the address, where logs could keep it.
        var r = URLRequest(url: URL(string: host + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        switch self {
        case .anthropic:
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        case .openai: r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .gemini:
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            r.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
        }
        return r
    }

    /// Lists models. It costs nothing and sends nothing about the reader.
    func check(key: String) -> URLRequest { base("models", key: key) }

    func ask(_ question: AIQuestion, model: String, key: String) throws -> URLRequest {
        var r: URLRequest
        var body: [String: Any]
        switch self {
        case .anthropic:
            r = base("messages", key: key)
            body = [
                "model": model, "max_tokens": 64000, "stream": true, "system": question.system,
                "messages": [["role": "user", "content": question.prompt]], "output_config": ["effort": "medium"],
            ]
            // When a safety check stops one model, Anthropic lets another one answer. Haiku has no such partner.
            if !model.contains("haiku") {
                r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                body["fallbacks"] = "default"
            }
        case .openai:
            r = base("responses", key: key)
            // store: false asks OpenAI not to keep the answer for later requests.
            body = ["model": model, "instructions": question.system, "input": question.prompt, "stream": true, "store": false]
        case .gemini:
            r = base("interactions?alt=sse", key: key)
            body = ["model": model, "system_instruction": question.system, "input": question.prompt, "stream": true, "store": false]
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        return r
    }

    /// Reads one `data:` line. Unknown events are skipped, because all three may add new ones.
    func event(_ data: String) -> AIEvent? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else { return nil }
        func object(_ key: String, in o: [String: Any]? = nil) -> [String: Any] { (o ?? json)[key] as? [String: Any] ?? [:] }
        let type = (json["type"] ?? json["event_type"]) as? String
        switch (self, type) {
        case (.anthropic, "content_block_delta"):
            let delta = object("delta")
            return delta["type"] as? String == "text_delta" ? .text(delta["text"] as? String ?? "") : nil
        case (.anthropic, "message_delta"):
            return switch object("delta")["stop_reason"] as? String {
            case "end_turn", "stop_sequence": .done
            case "refusal": .failed(.declined)
            case nil: nil
            default: .failed(.interrupted)
            }
        case (.anthropic, "error"):
            return .failed(object("error")["type"] as? String == "overloaded_error" ? .busy : .server)

        case (.openai, "response.output_text.delta"): return .text(json["delta"] as? String ?? "")
        case (.openai, "response.refusal.delta"): return .failed(.declined)
        case (.openai, "response.completed"): return .done
        case (.openai, "response.incomplete"): return .failed(.interrupted)
        case (.openai, "response.failed"):
            let code = object("error", in: object("response"))["code"] as? String
            return .failed(code == "rate_limit_exceeded" ? .busy : .server)
        case (.openai, "error"): return .failed(.server)

        case (.gemini, "step.delta"):
            let delta = object("delta")
            return delta["type"] as? String == "text" ? .text(delta["text"] as? String ?? "") : nil
        case (.gemini, "interaction.completed"):
            let status = object("interaction")["status"] as? String
            return status == nil || status == "completed" ? .done : .failed(.interrupted)
        case (.gemini, "error"): return .failed(.server)
        default: return nil
        }
    }

    /// `body` is only looked at for its error code. It is never kept or shown.
    static func error(status: Int, body: Data) -> AIError {
        let text = String(decoding: body.prefix(4096), as: UTF8.self)
        switch status {
        case 401, 403: return .key
        case 402: return .billing
        case 404: return .model
        case 413: return .tooLong
        case 429: return text.contains("insufficient_quota") ? .billing : .busy
        case 503, 529: return .busy
        // Google answers 400, not 401, to a wrong key. Anthropic answers 400 when the credit is used up.
        case 400 where text.contains("API_KEY_INVALID") || text.contains("API key not valid"): return .key
        case 400 where text.contains("moderation_blocked"): return .declined
        case 400 where text.contains("credit balance"): return .billing
        case 400 where text.contains("context_length") || text.contains("too long"): return .tooLong
        default: return .server
        }
    }
}
