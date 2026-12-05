import Foundation

/// Runs a downloaded model over recorded audio.
public protocol LocalTranscriptionEngine: AnyObject, Sendable {
    /// Transcribes 16 kHz mono samples in [-1, 1].
    /// - Parameters:
    ///   - language: ISO 639-1 code to force, or `nil` to detect.
    ///   - prompt: Words to bias recognition toward (dictionary terms).
    func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String
    /// Loads the model ahead of time so the first dictation is not slowed by it.
    func prepare(modelFolder: URL) async
    /// Lets go of any loaded model, once nothing is using it. Called when the
    /// Local provider switches to a model another engine runs, so two engines
    /// never keep a model in memory at the same time.
    func releaseModel() async
}

public extension LocalTranscriptionEngine {
    func releaseModel() async {}
}

public enum LocalTranscriptionError: Error, LocalizedError, Equatable {
    case noModelInstalled
    case emptyAudio
    case engine(String)

    public var errorDescription: String? {
        switch self {
        case .noModelInstalled:
            return "No on-device model is installed. Download one in Settings → Models."
        case .emptyAudio:
            return "No audio was captured."
        case .engine(let message):
            return "On-device transcription failed: \(message)"
        }
    }
}

/// The Local provider: buffers PCM while recording, then runs the active
/// on-device model once the user stops. No network, no API key.
public final class LocalWhisperClient: STTProvider {
    public var onTranscript: ((String, Bool) -> Void)?
    public var onEndpoint: (() -> Void)?
    public var onFinalized: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var onConnected: (() -> Void)?
    public var onDisconnected: (() -> Void)?

    public static let sampleRate = 16_000

    private let stateLock = NSLock()
    private var connectedState = false
    private var isFinalizing = false
    private var sessionGeneration: UInt = 0
    private let pcmBuffer = AudioSessionBuffer()
    private var transcriptionTask: Task<Void, Never>?
    private var inputRate = LocalWhisperClient.sampleRate

    /// Rate of the PCM passed to `sendAudio`. Live dictation records at 16 kHz;
    /// re-transcribing history may replay audio recorded for another provider.
    /// Reset to 16 kHz by `connect()`.
    public var inputSampleRate: Int {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return inputRate
        }
        set {
            stateLock.lock()
            inputRate = newValue > 0 ? newValue : LocalWhisperClient.sampleRate
            stateLock.unlock()
        }
    }

    private let engine: LocalTranscriptionEngine
    private let modelFolder: () -> URL?
    private let languageHints: () -> [String]
    private let promptTerms: () -> [String]

    public var isConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return connectedState
    }

    public init(
        engine: LocalTranscriptionEngine = LocalTranscriptionRouter.shared,
        modelFolder: @escaping () -> URL? = { LocalModelStore.shared.activeModelFolder },
        languageHints: @escaping () -> [String] = { SettingsStore.shared.languageHints },
        promptTerms: @escaping () -> [String] = { SettingsStore.shared.sonioxTerms }
    ) {
        self.engine = engine
        self.modelFolder = modelFolder
        self.languageHints = languageHints
        self.promptTerms = promptTerms
    }

    /// Whisper can only be told one language. With exactly one hint it is
    /// forced (faster and more accurate); with none or several, Whisper
    /// detects the language itself.
    public static func whisperLanguage(for hints: [String]) -> String? {
        let codes = hints.map { $0.lowercased() }.filter { !$0.isEmpty }
        return codes.count == 1 ? codes[0] : nil
    }

    /// Dictionary terms as a Whisper prompt: comma-separated, capped so the
    /// prompt never crowds out the decoder's context.
    public static func prompt(for terms: [String], maxCharacters: Int = 400) -> String? {
        var prompt = ""
        for term in terms.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !term.isEmpty {
            let next = prompt.isEmpty ? term : prompt + ", " + term
            if next.count > maxCharacters { break }
            prompt = next
        }
        return prompt.isEmpty ? nil : prompt
    }

    /// Int16 little-endian PCM to floats in [-1, 1].
    public static func floatSamples(fromPCM16 pcm: Data) -> [Float] {
        let count = pcm.count / MemoryLayout<Int16>.size
        var samples = [Float](repeating: 0, count: count)
        pcm.withUnsafeBytes { raw in
            for index in 0..<count {
                let value = raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                samples[index] = Float(Int16(littleEndian: value)) / 32768
            }
        }
        return samples
    }

    /// Linear resampling to `targetRate`. Speech energy sits well below 8 kHz,
    /// so this is enough for 24 → 16 kHz.
    public static func resample(_ samples: [Float], from sourceRate: Int, to targetRate: Int) -> [Float] {
        guard sourceRate > 0, targetRate > 0, sourceRate != targetRate, samples.count > 1 else { return samples }
        let ratio = Double(sourceRate) / Double(targetRate)
        let count = max(1, Int(Double(samples.count) / ratio))
        var output = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let position = Double(index) * ratio
            let lower = min(Int(position), samples.count - 1)
            let upper = min(lower + 1, samples.count - 1)
            let fraction = Float(position - Double(lower))
            output[index] = samples[lower] + (samples[upper] - samples[lower]) * fraction
        }
        return output
    }

    public func connect() {
        guard let folder = modelFolder() else {
            onError?(LocalTranscriptionError.noModelInstalled.localizedDescription)
            return
        }
        stateLock.lock()
        inputRate = Self.sampleRate
        connectedState = true
        isFinalizing = false
        sessionGeneration &+= 1
        stateLock.unlock()
        pcmBuffer.clear()
        // Load while the user speaks, so stopping does not wait on it.
        let engine = self.engine
        Task.detached(priority: .utility) {
            await engine.prepare(modelFolder: folder)
        }
        onConnected?()
    }

    public func disconnect() {
        stateLock.lock()
        let wasConnected = connectedState
        connectedState = false
        isFinalizing = false
        sessionGeneration &+= 1
        stateLock.unlock()
        transcriptionTask?.cancel()
        transcriptionTask = nil
        pcmBuffer.clear()
        if wasConnected {
            onDisconnected?()
        }
    }

    public func sendAudio(_ data: Data) {
        stateLock.lock()
        let accepting = connectedState && !isFinalizing
        stateLock.unlock()
        guard accepting else { return }
        pcmBuffer.append(data)
    }

    public func sendFinalize() {
        stateLock.lock()
        guard connectedState, !isFinalizing else {
            stateLock.unlock()
            return
        }
        isFinalizing = true
        let generation = sessionGeneration
        let rate = inputRate
        stateLock.unlock()

        let pcm = pcmBuffer.take()
        guard !pcm.isEmpty else {
            finish(.failure(.emptyAudio), generation: generation)
            return
        }
        guard let folder = modelFolder() else {
            finish(.failure(.noModelInstalled), generation: generation)
            return
        }

        let language = Self.whisperLanguage(for: languageHints())
        let prompt = Self.prompt(for: promptTerms())
        let engine = self.engine
        Debug.log("Local: transcribing \(pcm.count / 2) samples with \(folder.lastPathComponent), language=\(language ?? "auto")")

        transcriptionTask = Task.detached(priority: .userInitiated) { [weak self] in
            let samples = Self.resample(Self.floatSamples(fromPCM16: pcm), from: rate, to: Self.sampleRate)
            do {
                let text = try await engine.transcribe(samples: samples, language: language, prompt: prompt, modelFolder: folder)
                self?.finish(.success(text), generation: generation)
            } catch is CancellationError {
                return
            } catch let error as LocalTranscriptionError {
                self?.finish(.failure(error), generation: generation)
            } catch {
                self?.finish(.failure(.engine(error.localizedDescription)), generation: generation)
            }
        }
    }

    private func finish(_ result: Result<String, LocalTranscriptionError>, generation: UInt) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let current = self.sessionGeneration == generation && self.connectedState
            if current { self.isFinalizing = false }
            self.stateLock.unlock()
            guard current else { return }
            switch result {
            case .success(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    self.onTranscript?(trimmed, true)
                }
                self.onFinalized?()
            case .failure(let error):
                self.onError?(error.localizedDescription)
            }
        }
    }
}
