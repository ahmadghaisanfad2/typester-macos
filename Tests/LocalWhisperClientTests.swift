import XCTest
@testable import TypesterCore

final class LocalWhisperClientTests: XCTestCase {
    func testLanguageIsForcedOnlyForASingleHint() {
        XCTAssertNil(LocalWhisperClient.whisperLanguage(for: []))
        XCTAssertEqual(LocalWhisperClient.whisperLanguage(for: ["ID"]), "id")
        XCTAssertNil(LocalWhisperClient.whisperLanguage(for: ["id", "en"]))
        XCTAssertNil(LocalWhisperClient.whisperLanguage(for: [""]))
    }

    func testPromptJoinsTermsAndStaysUnderTheCap() {
        XCTAssertNil(LocalWhisperClient.prompt(for: []))
        XCTAssertNil(LocalWhisperClient.prompt(for: ["  ", ""]))
        XCTAssertEqual(LocalWhisperClient.prompt(for: ["Alir", " Soniox ", "WhisperKit"]), "Alir, Soniox, WhisperKit")

        let many = (0..<200).map { "term\($0)" }
        let prompt = LocalWhisperClient.prompt(for: many, maxCharacters: 60) ?? ""
        XCTAssertLessThanOrEqual(prompt.count, 60)
        XCTAssertTrue(prompt.hasPrefix("term0, term1"))
        XCTAssertFalse(prompt.hasSuffix(", "))
    }

    func testPCM16Conversion() {
        var pcm = Data()
        for value: Int16 in [0, Int16.max, Int16.min, -16384] {
            withUnsafeBytes(of: value.littleEndian) { pcm.append(contentsOf: $0) }
        }
        pcm.append(0x01) // a stray odd byte is ignored
        let samples = LocalWhisperClient.floatSamples(fromPCM16: pcm)
        XCTAssertEqual(samples.count, 4)
        XCTAssertEqual(samples[0], 0)
        XCTAssertEqual(samples[1], 32767.0 / 32768.0, accuracy: 1e-6)
        XCTAssertEqual(samples[2], -1)
        XCTAssertEqual(samples[3], -0.5)
    }

    func testResampling() {
        let source = (0..<24_000).map { Float($0) / 24_000 }
        let resampled = LocalWhisperClient.resample(source, from: 24_000, to: 16_000)
        XCTAssertEqual(resampled.count, 16_000)
        XCTAssertEqual(resampled[0], 0)
        XCTAssertEqual(resampled[8_000], 0.5, accuracy: 1e-3)
        XCTAssertEqual(LocalWhisperClient.resample(source, from: 16_000, to: 16_000), source)
        XCTAssertEqual(LocalWhisperClient.resample([], from: 24_000, to: 16_000), [])
    }

    func testTranscribesBufferedAudioWithHintsAndPrompt() {
        let engine = RecordingEngine(result: "  halo dunia  ")
        let folder = URL(fileURLWithPath: "/tmp/model")
        let client = LocalWhisperClient(
            engine: engine,
            modelFolder: { folder },
            languageHints: { ["id"] },
            promptTerms: { ["Alir"] }
        )
        var transcripts: [(String, Bool)] = []
        let finalized = expectation(description: "finalized")
        client.onTranscript = { transcripts.append(($0, $1)) }
        client.onFinalized = { finalized.fulfill() }
        client.onError = { XCTFail("unexpected error \($0)") }

        client.connect()
        XCTAssertTrue(client.isConnected)
        client.sendAudio(Data(repeating: 0, count: 3_200))
        client.sendAudio(Data(repeating: 0, count: 3_200))
        client.sendFinalize()
        wait(for: [finalized], timeout: 2)

        XCTAssertEqual(transcripts.count, 1)
        XCTAssertEqual(transcripts.first?.0, "halo dunia")
        XCTAssertEqual(transcripts.first?.1, true)
        let call = engine.lastCall
        XCTAssertEqual(call?.samples, 3_200)
        XCTAssertEqual(call?.language, "id")
        XCTAssertEqual(call?.prompt, "Alir")
        XCTAssertEqual(call?.folder, folder)
    }

    func testReplayedAudioIsResampledTo16kHz() {
        let engine = RecordingEngine(result: "ok")
        let client = LocalWhisperClient(engine: engine, modelFolder: { URL(fileURLWithPath: "/tmp/model") }, languageHints: { [] }, promptTerms: { [] })
        let finalized = expectation(description: "finalized")
        client.onFinalized = { finalized.fulfill() }

        client.connect()
        client.inputSampleRate = 24_000
        client.sendAudio(Data(repeating: 0, count: 48_000)) // 1 s at 24 kHz
        client.sendFinalize()
        wait(for: [finalized], timeout: 2)
        XCTAssertEqual(engine.lastCall?.samples, 16_000)
        XCTAssertNil(engine.lastCall?.language, "no hint means auto-detect")
    }

    func testEmptyAudioAndEngineErrorsAreReported() {
        let engine = RecordingEngine(result: nil)
        let client = LocalWhisperClient(engine: engine, modelFolder: { URL(fileURLWithPath: "/tmp/model") }, languageHints: { [] }, promptTerms: { [] })
        var errors: [String] = []
        let first = expectation(description: "empty")
        client.onError = { errors.append($0); first.fulfill() }

        client.connect()
        client.sendFinalize()
        wait(for: [first], timeout: 2)
        XCTAssertEqual(errors, [LocalTranscriptionError.emptyAudio.localizedDescription])

        let second = expectation(description: "engine")
        client.onError = { errors.append($0); second.fulfill() }
        client.sendAudio(Data(repeating: 0, count: 320))
        client.sendFinalize()
        wait(for: [second], timeout: 2)
        XCTAssertTrue(errors.last?.contains("On-device transcription failed") ?? false)
    }

    func testDisconnectDropsALateResult() {
        let engine = RecordingEngine(result: "late", delay: 0.2)
        let client = LocalWhisperClient(engine: engine, modelFolder: { URL(fileURLWithPath: "/tmp/model") }, languageHints: { [] }, promptTerms: { [] })
        client.onTranscript = { _, _ in XCTFail("result after disconnect") }
        client.onFinalized = { XCTFail("finalized after disconnect") }

        client.connect()
        client.sendAudio(Data(repeating: 0, count: 320))
        client.sendFinalize()
        client.disconnect()
        XCTAssertFalse(client.isConnected)

        let settle = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settle.fulfill() }
        wait(for: [settle], timeout: 2)
    }
}

private final class RecordingEngine: LocalTranscriptionEngine, @unchecked Sendable {
    struct Call {
        let samples: Int
        let language: String?
        let prompt: String?
        let folder: URL
    }

    private let lock = NSLock()
    private var calls: [Call] = []
    private let result: String?
    private let delay: TimeInterval

    init(result: String?, delay: TimeInterval = 0) {
        self.result = result
        self.delay = delay
    }

    var lastCall: Call? {
        lock.lock()
        defer { lock.unlock() }
        return calls.last
    }

    func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        lock.lock()
        calls.append(Call(samples: samples.count, language: language, prompt: prompt, folder: modelFolder))
        lock.unlock()
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        guard let result else { throw LocalTranscriptionError.engine("boom") }
        return result
    }

    func prepare(modelFolder: URL) async {}
}
