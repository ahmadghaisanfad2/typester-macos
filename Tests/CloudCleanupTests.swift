import XCTest
@testable import TypesterCore

// MARK: - Mocked network

/// Answers every request from `handler`; never touches the network. A `nil`
/// answer leaves the request hanging (a provider that does not reply).
private final class MockURLProtocol: URLProtocol {
    struct Reply {
        var status: Int = 200
        var body: Data = Data()
        var error: Error?
    }

    private static let lock = NSLock()
    private static var _handler: ((URLRequest, Data) -> Reply?)?
    private static var _requests: [(URLRequest, Data)] = []

    static func respond(_ handler: @escaping (URLRequest, Data) -> Reply?) {
        lock.withLock {
            _handler = handler
            _requests = []
        }
    }

    static var requests: [(URLRequest, Data)] { lock.withLock { _requests } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(of: request)
        let handler = Self.lock.withLock { () -> ((URLRequest, Data) -> Reply?)? in
            Self._requests.append((request, body))
            return Self._handler
        }
        guard let reply = handler?(request, body) else { return }
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream, not `httpBody`.
    private static func readBody(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private func completion(_ content: String) -> Data {
    let object: [String: Any] = ["choices": [["index": 0, "message": ["role": "assistant", "content": content]]]]
    return try! JSONSerialization.data(withJSONObject: object)
}

private func json(_ data: Data) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

// MARK: - Request building

final class CloudCleanupRequestTests: XCTestCase {
    private func request(_ provider: CloudCleanupProvider, model: String? = nil) throws -> (URLRequest, [String: Any]) {
        let request = try CloudCleanupClient.makeRequest(
            provider: provider,
            model: provider.model(for: model),
            apiKey: "test-key",
            transcript: "um halo semua"
        )
        return (request, try json(try XCTUnwrap(request.httpBody)))
    }

    func testOpenAIRequest() throws {
        let (request, body) = try request(.openai)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertNil(request.value(forHTTPHeaderField: "HTTP-Referer"))
        XCTAssertEqual(request.timeoutInterval, CloudCleanupClient.requestTimeout)

        XCTAssertEqual(body["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(body["reasoning_effort"] as? String, "none")
        XCTAssertNil(body["temperature"], "GPT-6 models do not take temperature")
        XCTAssertEqual(body["stream"] as? Bool, false)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.first?["role"], "developer")
    }

    func testOpenRouterRequest() throws {
        let (request, body) = try request(.openrouter)
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "HTTP-Referer"), OpenRouterAPI.appReferer)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Title"), OpenRouterAPI.appTitle)

        XCTAssertEqual(body["model"] as? String, "google/gemini-2.5-flash-lite")
        XCTAssertEqual(body["temperature"] as? Int, 0)
        XCTAssertNil(body["reasoning_effort"], "Thinking is already off on Flash Lite")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.first?["role"], "system")
    }

    func testOpenRouterCustomModelIsSentAsTyped() throws {
        let (_, body) = try request(.openrouter, model: "  meta-llama/llama-4-scout ")
        XCTAssertEqual(body["model"] as? String, "meta-llama/llama-4-scout")
        XCTAssertEqual(body["temperature"] as? Int, 0)
        XCTAssertNil(body["reasoning_effort"])
    }

    func testXaiRequest() throws {
        let (request, body) = try request(.xai)
        XCTAssertEqual(request.url?.absoluteString, "https://api.x.ai/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertNil(request.value(forHTTPHeaderField: "HTTP-Referer"))
        XCTAssertEqual(body["model"] as? String, "grok-4.3")
        XCTAssertEqual(body["reasoning_effort"] as? String, "none")
        XCTAssertEqual(body["temperature"] as? Int, 0)
    }

    func testXaiNonReasoningModelGetsNoReasoningEffort() throws {
        // xAI answers 400 when reasoning_effort goes to a model other than grok-4.3.
        let (_, body) = try request(.xai, model: "grok-4.20-0309-non-reasoning")
        XCTAssertEqual(body["model"] as? String, "grok-4.20-0309-non-reasoning")
        XCTAssertNil(body["reasoning_effort"])
    }

    func testMessagesUseTheOnDevicePromptAndExamples() throws {
        let (_, body) = try request(.xai)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.first?["content"], CleanupPrompt.system)
        XCTAssertEqual(messages.last?["role"], "user")
        XCTAssertEqual(messages.last?["content"], "<transcript>um halo semua</transcript>")
        // Instructions, three worked examples as user/assistant pairs, then the transcript.
        XCTAssertEqual(messages.count, 1 + 3 * 2 + 1)
        XCTAssertEqual(messages[1]["role"], "user")
        XCTAssertEqual(messages[2]["role"], "assistant")
        XCTAssertTrue(messages[1]["content"]?.hasPrefix("<transcript>") ?? false)
    }

    func testCatalogDefaultsAndCustomIDs() {
        XCTAssertEqual(CloudCleanupProvider.openai.defaultModelID, "gpt-6-luna")
        XCTAssertEqual(CloudCleanupProvider.openrouter.defaultModelID, "google/gemini-2.5-flash-lite")
        XCTAssertEqual(CloudCleanupProvider.xai.defaultModelID, "grok-4.3")
        XCTAssertEqual(CloudCleanupProvider.openai.model(for: "not-a-model").id, "gpt-6-luna")
        XCTAssertEqual(CloudCleanupProvider.openai.model(for: nil).id, "gpt-6-luna")
        XCTAssertEqual(CloudCleanupProvider.openrouter.model(for: "vendor/x").id, "vendor/x")
        XCTAssertEqual(CloudCleanupProvider.openrouter.model(for: "   ").id, "google/gemini-2.5-flash-lite")
        XCTAssertEqual(CloudCleanupProvider.unsupportedKeyProviders, [.soniox, .deepgram])
        XCTAssertEqual(CloudCleanupProvider.allCases.map(\.keyProvider), [.openai, .openrouter, .xai])
    }
}

// MARK: - Response parsing

final class CloudCleanupResponseTests: XCTestCase {
    func testParsesStringContent() throws {
        XCTAssertEqual(try CloudCleanupClient.parseResponse(completion("Halo semua.")), "Halo semua.")
    }

    func testParsesTextParts() throws {
        let object: [String: Any] = ["choices": [["message": ["content": [["type": "text", "text": "Halo "], ["type": "text", "text": "semua."]]]]]]
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertEqual(try CloudCleanupClient.parseResponse(data), "Halo semua.")
    }

    func testEmptyContentThrows() {
        XCTAssertThrowsError(try CloudCleanupClient.parseResponse(completion("  "))) {
            XCTAssertEqual($0 as? CloudCleanupError, .emptyResponse)
        }
        let nullContent = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": NSNull()]]]])
        XCTAssertThrowsError(try CloudCleanupClient.parseResponse(nullContent)) {
            XCTAssertEqual($0 as? CloudCleanupError, .emptyResponse)
        }
        XCTAssertThrowsError(try CloudCleanupClient.parseResponse(Data(#"{"choices":[]}"#.utf8))) {
            XCTAssertEqual($0 as? CloudCleanupError, .emptyResponse)
        }
    }

    func testNonCompletionThrows() {
        XCTAssertThrowsError(try CloudCleanupClient.parseResponse(Data("<html>".utf8))) {
            XCTAssertEqual($0 as? CloudCleanupError, .malformedResponse)
        }
    }
}

// MARK: - Keys and the service

final class CloudCleanupKeyTests: XCTestCase {
    func testMissingKeyMeansNoCleanerAndNoKeychainRead() {
        var reads = 0
        let client = CloudCleanupClient.make(
            provider: .openrouter,
            modelID: nil,
            hasKey: { _ in false },
            readKey: { _ in reads += 1; return "secret" }
        )
        XCTAssertNil(client)
        XCTAssertEqual(reads, 0, "A missing key must not touch the Keychain")
    }

    func testBlankOrUnreadableKeyMeansNoCleaner() {
        XCTAssertNil(CloudCleanupClient.make(provider: .openai, modelID: nil, hasKey: { _ in true }, readKey: { _ in nil }))
        XCTAssertNil(CloudCleanupClient.make(provider: .openai, modelID: nil, hasKey: { _ in true }, readKey: { _ in "  " }))
    }

    func testSavedKeyGivesTheChosenProviderAndModel() throws {
        var asked: [STTProviderType] = []
        let client = try XCTUnwrap(CloudCleanupClient.make(
            provider: .xai,
            modelID: "grok-4.20-0309-non-reasoning",
            hasKey: { asked.append($0); return true },
            readKey: { _ in "xai-key" }
        ))
        XCTAssertEqual(asked, [.xai])
        XCTAssertEqual(client.provider, .xai)
        XCTAssertEqual(client.model.id, "grok-4.20-0309-non-reasoning")
    }

    func testCloudEngineWithoutKeyIsPassthrough() {
        let service = TranscriptCleanupService(engine: { .cloud }, modelFile: { nil }, runner: nil, cloudCleaner: { nil })
        XCTAssertNil(service.activeCleaner())
    }

    func testOffEngineNeverAsksForTheCloudCleaner() {
        var built = 0
        let service = TranscriptCleanupService(engine: { .off }, modelFile: { nil }, runner: nil, cloudCleaner: {
            built += 1
            return CloudCleanupClient(provider: .openai, model: CloudCleanupProvider.openai.model(for: nil), apiKey: "k")
        })
        XCTAssertNil(service.activeCleaner())
        XCTAssertEqual(built, 0)
    }

    func testCloudEngineUsesTheCloudCleanerAndDoesNotLoadTheLocalModel() {
        let service = TranscriptCleanupService(
            engine: { .cloud },
            modelFile: { URL(fileURLWithPath: "/m/model.gguf") },
            runner: nil,
            cloudCleaner: { CloudCleanupClient(provider: .openai, model: CloudCleanupProvider.openai.model(for: nil), apiKey: "k") }
        )
        XCTAssertTrue(service.activeCleaner() is CloudCleanupClient)
    }

    func testCleanupIsOffByDefault() {
        XCTAssertEqual(SettingsStore.defaultCleanupEngine, .off)
    }
}

// MARK: - Through the cleanup pipeline (mocked network)

final class CloudCleanupPipelineTests: XCTestCase {
    private func client(_ provider: CloudCleanupProvider = .openrouter) -> CloudCleanupClient {
        CloudCleanupClient(provider: provider, model: provider.model(for: nil), apiKey: "test-key", session: MockURLProtocol.session())
    }

    func testCleanedAnswerIsTyped() async throws {
        MockURLProtocol.respond { _, _ in .init(body: completion("So I think we should meet tomorrow.")) }
        let outcome = await TranscriptCleanup.run("um so i think we should meet tomorrow", cleaner: client())
        XCTAssertEqual(outcome, .cleaned("So I think we should meet tomorrow."))

        let (request, body) = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(request.url?.host, "openrouter.ai")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let messages = try XCTUnwrap(try json(body)["messages"] as? [[String: String]])
        XCTAssertEqual(messages.last?["content"], "<transcript>um so i think we should meet tomorrow</transcript>")
    }

    func testHTTPErrorFallsBackToRawText() async throws {
        MockURLProtocol.respond { _, _ in
            .init(status: 401, body: Data(#"{"error":{"message":"Incorrect API key provided: sk-abc***wxyz"}}"#.utf8))
        }
        let raw = "um halo semua"
        let outcome = await TranscriptCleanup.run(raw, cleaner: client(.openai))
        XCTAssertEqual(outcome, .unchanged(raw, .failed))

        do {
            _ = try await client(.openai).clean(raw)
            XCTFail("Expected an HTTP error")
        } catch {
            // The provider's text (which echoes a masked key) is not kept.
            XCTAssertEqual(error as? CloudCleanupError, .http(status: 401, message: "The saved API key was rejected."))
        }
    }

    func testOtherHTTPErrorsKeepTheProviderMessage() async {
        MockURLProtocol.respond { _, _ in
            .init(status: 429, body: Data(#"{"error":{"message":"Rate limit reached"}}"#.utf8))
        }
        do {
            _ = try await client(.openrouter).clean("halo")
            XCTFail("Expected an HTTP error")
        } catch {
            XCTAssertEqual(error as? CloudCleanupError, .http(status: 429, message: "Rate limit reached"))
        }
    }

    func testNetworkErrorFallsBackToRawText() async {
        MockURLProtocol.respond { _, _ in .init(error: URLError(.notConnectedToInternet)) }
        let outcome = await TranscriptCleanup.run("halo", cleaner: client(.xai))
        XCTAssertEqual(outcome, .unchanged("halo", .failed))
    }

    func testSlowProviderTimesOutQuicklyWithRawText() async {
        MockURLProtocol.respond { _, _ in nil } // never answers
        let started = Date()
        let outcome = await TranscriptCleanup.run("halo semua", cleaner: client(), timeout: 0.3)
        XCTAssertEqual(outcome, .unchanged("halo semua", .timedOut))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "The paste must not wait for the request timeout")
    }

    func testChattyAnswerIsRejected() async {
        MockURLProtocol.respond { _, _ in
            .init(body: completion("Sure! Here is the cleaned text. I removed the filler words and fixed the punctuation for you: Halo semua."))
        }
        let outcome = await TranscriptCleanup.run("halo semua", cleaner: client())
        XCTAssertEqual(outcome, .unchanged("halo semua", .rejected))
    }
}
