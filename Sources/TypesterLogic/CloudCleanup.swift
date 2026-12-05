import Foundation

// MARK: - Engine

/// What cleans the final transcript before it is typed.
public enum CleanupEngine: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Type the transcript as recognised.
    case off
    /// A downloaded model running on this Mac (Settings → Models).
    case onDevice
    /// A text model at a provider whose API key is already saved for dictation.
    case cloud

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .onDevice: return "On-device"
        case .cloud: return "Cloud API"
        }
    }
}

// MARK: - Providers and models

/// A chat model offered for cloud cleanup, with the request options it needs.
public struct CloudCleanupModel: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    /// Price per million input / output tokens, as listed by the provider.
    public let price: String?
    /// Sent as `reasoning_effort` to turn thinking off (latency is what
    /// matters here); `nil` when the model has no such option.
    public let reasoningEffort: String?
    /// False for models that reject `temperature` (OpenAI's GPT-6 family).
    public let supportsTemperature: Bool

    public init(id: String, name: String, price: String? = nil, reasoningEffort: String? = nil, supportsTemperature: Bool = true) {
        self.id = id
        self.name = name
        self.price = price
        self.reasoningEffort = reasoningEffort
        self.supportsTemperature = supportsTemperature
    }
}

/// Providers Alir already holds a key for that also sell a text model.
///
/// Soniox and Deepgram are not here: Soniox offers speech-to-text,
/// text-to-speech and speech translation only, and Deepgram's text API
/// (`/v1/read`) runs fixed analyses (summary, topics, intents, sentiment), not
/// an instruction-following model. Checked December 2026.
public enum CloudCleanupProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case openai
    case openrouter
    case xai

    public var id: String { rawValue }

    /// The dictation provider whose saved key is reused.
    public var keyProvider: STTProviderType {
        switch self {
        case .openai: return .openai
        case .openrouter: return .openrouter
        case .xai: return .xai
        }
    }

    public var displayName: String { keyProvider.displayName }

    /// Dictation providers whose keys cannot be used for cleanup.
    public static let unsupportedKeyProviders: [STTProviderType] = [.soniox, .deepgram]

    public var chatCompletionsURL: URL {
        switch self {
        case .openai: return URL(string: "https://api.openai.com/v1/chat/completions")!
        case .openrouter: return OpenRouterAPI.baseURL.appendingPathComponent("chat/completions")
        case .xai: return XaiAPI.baseURL.appendingPathComponent("v1/chat/completions")
        }
    }

    /// OpenAI's reasoning models take instructions as `developer` messages;
    /// the others use `system`.
    var instructionRole: String {
        self == .openai ? "developer" : "system"
    }

    /// The choices shown in Settings, cheapest and fastest first. Model ids,
    /// prices and options were taken from each provider's model pages and
    /// OpenRouter's model list in December 2026.
    public var models: [CloudCleanupModel] {
        switch self {
        case .openai:
            return [
                // OpenAI: "our most efficient model for focused, high-volume tasks".
                // GPT-6 models accept reasoning effort "none"; OpenRouter lists
                // no temperature support for them.
                CloudCleanupModel(id: "gpt-6-luna", name: "GPT-6 Luna", price: "$0.10 / $0.50", reasoningEffort: "none", supportsTemperature: false),
                CloudCleanupModel(id: "gpt-6.1-terra", name: "GPT-6.1 Terra", price: "$1 / $5", reasoningEffort: "none", supportsTemperature: false)
            ]
        case .openrouter:
            return [
                // Thinking is off by default on 2.5 Flash Lite.
                CloudCleanupModel(id: "google/gemini-2.5-flash-lite", name: "Gemini 2.5 Flash Lite", price: "$0.10 / $0.40"),
                CloudCleanupModel(id: "openai/gpt-6-luna", name: "GPT-6 Luna", price: "$0.10 / $0.50", reasoningEffort: "none", supportsTemperature: false)
            ]
        case .xai:
            return [
                // xAI's cheapest current model; "none" turns its reasoning off
                // (only grok-4.3 accepts it, others answer 400).
                CloudCleanupModel(id: "grok-4.3", name: "Grok 4.3", price: "$1.25 / $2.50", reasoningEffort: "none"),
                CloudCleanupModel(id: "grok-4.20-0309-non-reasoning", name: "Grok 4.20 (non-reasoning)", price: "$1.25 / $2.50")
            ]
        }
    }

    public var defaultModelID: String { models[0].id }

    /// True when `id` is one of the models offered in the menu.
    public func isListedModel(_ id: String) -> Bool {
        models.contains { $0.id == id }
    }

    /// OpenRouter routes to hundreds of models, so any id can be typed.
    public var acceptsCustomModelID: Bool { self == .openrouter }

    /// The catalog entry for `id`. A typed OpenRouter id gets plain options
    /// (OpenRouter drops parameters a model does not support); an unknown id
    /// at the other providers falls back to the default model.
    public func model(for id: String?) -> CloudCleanupModel {
        let trimmed = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let known = models.first(where: { $0.id == trimmed }) { return known }
        if acceptsCustomModelID, !trimmed.isEmpty {
            return CloudCleanupModel(id: trimmed, name: trimmed)
        }
        return models[0]
    }
}

// MARK: - Client

public enum CloudCleanupError: LocalizedError, Equatable {
    case http(status: Int, message: String)
    case emptyResponse
    case malformedResponse

    public var errorDescription: String? {
        switch self {
        case .http(let status, let message): return "HTTP \(status): \(message)"
        case .emptyResponse: return "The model returned no text."
        case .malformedResponse: return "The response was not a chat completion."
        }
    }
}

/// Cleans a transcript with a provider's chat-completions API, using the same
/// prompt as the on-device model. Time budget, answer checks and the fallback
/// to the raw text all live in `TranscriptCleanup.run`, as for on-device.
public struct CloudCleanupClient: TranscriptCleaning {
    public let provider: CloudCleanupProvider
    public let model: CloudCleanupModel
    private let apiKey: String
    private let session: URLSession

    /// Upper bound for the request itself; the cleanup budget (at most 8 s)
    /// normally cancels it first.
    public static let requestTimeout: TimeInterval = 10

    public init(provider: CloudCleanupProvider, model: CloudCleanupModel, apiKey: String, session: URLSession = .shared) {
        self.provider = provider
        self.model = model
        self.apiKey = apiKey
        self.session = session
    }

    /// The cleaner for the chosen provider, or `nil` (type the transcript as
    /// is) when no key is saved for it. `hasKey` answers without touching the
    /// Keychain, so a missing key costs nothing; the key is read only when one
    /// is known to exist.
    public static func make(
        provider: CloudCleanupProvider,
        modelID: String?,
        hasKey: (STTProviderType) -> Bool,
        readKey: (CloudCleanupProvider) -> String?,
        session: URLSession = .shared
    ) -> CloudCleanupClient? {
        guard hasKey(provider.keyProvider) else { return nil }
        guard let key = readKey(provider)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        return CloudCleanupClient(provider: provider, model: provider.model(for: modelID), apiKey: key, session: session)
    }

    public func clean(_ text: String) async throws -> String {
        let request = try Self.makeRequest(provider: provider, model: model, apiKey: apiKey, transcript: text)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            // Auth errors can echo a masked key fragment; keep that out of logs.
            let message = (status == 401 || status == 403) ? "The saved API key was rejected." : Self.errorMessage(from: data)
            throw CloudCleanupError.http(status: status, message: message)
        }
        return try Self.parseResponse(data)
    }

    // MARK: Request

    public static func makeRequest(
        provider: CloudCleanupProvider,
        model: CloudCleanupModel,
        apiKey: String,
        transcript: String
    ) throws -> URLRequest {
        var request = URLRequest(url: provider.chatCompletionsURL, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if provider == .openrouter {
            OpenRouterAPI.applyAttributionHeaders(to: &request)
        }
        request.httpBody = try JSONSerialization.data(
            withJSONObject: makeBody(provider: provider, model: model, transcript: transcript),
            options: [.sortedKeys]
        )
        return request
    }

    static func makeBody(provider: CloudCleanupProvider, model: CloudCleanupModel, transcript: String) -> [String: Any] {
        var body: [String: Any] = [
            "model": model.id,
            "messages": CleanupPrompt.chatMessages(for: transcript, instructionRole: provider.instructionRole),
            "stream": false
        ]
        if model.supportsTemperature { body["temperature"] = 0 }
        if let effort = model.reasoningEffort { body["reasoning_effort"] = effort }
        return body
    }

    // MARK: Response

    /// The assistant text of a chat completion (`choices[0].message.content`),
    /// as a string or as text parts.
    public static func parseResponse(_ data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]] else {
            throw CloudCleanupError.malformedResponse
        }
        guard let message = choices.first?["message"] as? [String: Any] else {
            throw CloudCleanupError.emptyResponse
        }
        let text: String
        if let content = message["content"] as? String {
            text = content
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        } else {
            text = ""
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudCleanupError.emptyResponse
        }
        return text
    }

    /// `error.message` from an OpenAI-style error body, else a short excerpt.
    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["error"] as? String { return message }
        }
        let excerpt = String(decoding: data.prefix(200), as: UTF8.self)
        return excerpt.isEmpty ? "No details" : excerpt
    }
}

// MARK: - Saved keys

extension SettingsStore {
    /// The saved dictation key for a cleanup provider. Reads the Keychain
    /// payload (cached per launch), so call it only when `hasAPIKey` is true.
    public func cloudCleanupAPIKey(for provider: CloudCleanupProvider) -> String? {
        switch provider {
        case .openai: return openaiApiKey
        case .openrouter: return openrouterApiKey
        case .xai: return xaiApiKey
        }
    }
}
