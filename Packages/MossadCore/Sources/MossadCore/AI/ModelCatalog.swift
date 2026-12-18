import Foundation

public struct ModelInfo: Equatable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    /// US dollars per million tokens, when the list gives them (OpenRouter does).
    public var inputPerMillion: Double?
    public var outputPerMillion: Double?
    /// When the model came out, in seconds since 1970, when the list gives it (OpenAI does).
    public var created: Int?

    public init(id: String, name: String, inputPerMillion: Double? = nil, outputPerMillion: Double? = nil, created: Int? = nil) {
        self.id = id
        self.name = name
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.created = created
    }
}

/// The models each provider offers, for the pickers in Settings.
public enum ModelCatalog {
    /// OpenAI lists every model it has; keep the chat models that can do structured output and tools.
    static let openAIExclusions = ["transcribe", "tts", "audio", "realtime", "image", "embedding", "search", "moderation", "whisper", "dall-e", "codex"]

    static func data(_ json: Data) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: json)) as? [String: Any])?["data"] as? [[String: Any]] ?? []
    }

    static func parseAnthropic(_ json: Data) -> [ModelInfo] {
        data(json).compactMap { m in (m["id"] as? String).map { ModelInfo(id: $0, name: m["display_name"] as? String ?? $0) } }
    }

    static func parseOpenAI(_ json: Data) -> [ModelInfo] {
        data(json).compactMap { m in (m["id"] as? String).map { ModelInfo(id: $0, name: $0, created: m["created"] as? Int) } }
            .filter { m in m.id.hasPrefix("gpt-") && !openAIExclusions.contains { m.id.contains($0) } }
            .sorted { $0.id < $1.id }
    }

    static func parseOpenRouter(_ json: Data) -> [ModelInfo] {
        data(json).filter { m in
            let params = m["supported_parameters"] as? [String] ?? []
            return params.contains("tools") && params.contains("structured_outputs")
        }.compactMap { m in
            guard let id = m["id"] as? String else { return nil }
            // Prices come as strings in dollars per token.
            let pricing = m["pricing"] as? [String: Any]
            func perMillion(_ key: String) -> Double? { (pricing?[key] as? String).flatMap(Double.init).map { $0 * 1_000_000 } }
            return ModelInfo(id: id, name: m["name"] as? String ?? id, inputPerMillion: perMillion("prompt"), outputPerMillion: perMillion("completion"))
        }
    }

    /// `serverURL` is the local server's address; nothing else uses it.
    public static func fetch(_ provider: AIProvider, apiKey: String?, serverURL: URL? = nil, session: URLSession = .shared) async throws -> [ModelInfo] {
        var request: URLRequest
        switch provider {
        case .apple:
            return [ModelInfo(id: AppleModelInfo.id, name: AppleModelInfo.name)]
        case .localServer:
            let base = serverURL ?? LocalServer.ollama
            request = URLRequest(url: LocalServer.endpoint(base, "models"), timeoutInterval: 10)
            if let apiKey, !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            let (data, status) = try await LocalServerModel.load(request, session: session, base: base)
            guard (200..<300).contains(status) else { throw ProviderError.http("Local server", status, data.snippet) }
            return LocalServer.parseModels(data)
        case .anthropic:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
            request.setValue(apiKey ?? "", forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            request.setValue("Bearer \(apiKey ?? "")", forHTTPHeaderField: "Authorization")
        case .openrouter:
            // Public: no key needed to list models.
            request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/models?supported_parameters=tools,structured_outputs")!)
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError.http(provider.displayName, status, data.snippet) }
        switch provider {
        case .anthropic: return parseAnthropic(data)
        case .openai: return parseOpenAI(data)
        case .openrouter: return parseOpenRouter(data)
        case .localServer, .apple: return []
        }
    }
}

/// A provider's list of models with the provider it was read from. After a change of the provider the list of the
/// provider before is still here until the new one arrives: a menu asks for its provider's models and gets none of
/// another's, also from an answer that comes late.
public struct ProviderModels: Equatable, Sendable {
    public var provider: AIProvider?
    public var models: [ModelInfo]

    public init(provider: AIProvider? = nil, models: [ModelInfo] = []) {
        self.provider = provider
        self.models = models
    }

    public func models(for provider: AIProvider) -> [ModelInfo] { self.provider == provider ? models : [] }
}
