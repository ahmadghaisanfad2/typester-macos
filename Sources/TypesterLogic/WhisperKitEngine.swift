import Foundation
import CoreML
import WhisperKit

/// On-device Whisper through WhisperKit (Core ML).
///
/// Keeps one model loaded and swaps it when the active model changes. A model
/// that is swapped out or deleted while a transcription is using it is only
/// "retired": it is unloaded once no transcription is running, so a delete
/// can never pull the weights out from under a running decode (the files are
/// only unlinked, and Core ML already holds them). After `idleUnloadDelay`
/// without use the model is unloaded to give the memory back, and reloads on
/// the next dictation.
public actor WhisperKitEngine: LocalTranscriptionEngine {
    public static let shared = WhisperKitEngine()

    private var pipeline: LoadedWhisperKit?
    private var loadedFolder: URL?
    private var loadingTask: Task<LoadedWhisperKit, Error>?
    private var loadingFolder: URL?
    private var idleGeneration: UInt = 0
    /// Transcriptions currently running (the actor is re-entrant across awaits).
    private var inFlight = 0
    /// Models to unload as soon as `inFlight` drops to zero.
    private var retired: [LoadedWhisperKit] = []
    private nonisolated let observer = NotificationObserverBox()

    /// Unload after this long without a transcription.
    public static let idleUnloadDelay: TimeInterval = 10 * 60

    public init() {
        let box = observer
        box.token = NotificationCenter.default.addObserver(
            forName: .localModelsChanged,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let folder = note.userInfo?["removedFolder"] as? URL else { return }
            Task { await self?.unloadIfLoaded(folder) }
        }
    }

    public func prepare(modelFolder: URL) async {
        do {
            _ = try await loadedPipeline(for: modelFolder).kit
            scheduleIdleUnload()
        } catch {
            Debug.log("Local: preparing \(modelFolder.lastPathComponent) failed: \(error.localizedDescription)")
        }
    }

    public func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        guard !samples.isEmpty else { throw LocalTranscriptionError.emptyAudio }
        inFlight += 1
        let result: Result<String, Error>
        do {
            let kit = try await loadedPipeline(for: modelFolder).kit
            result = .success(try await run(kit, samples: samples, language: language, prompt: prompt))
        } catch {
            result = .failure(error)
        }
        inFlight -= 1
        await unloadRetiredIfIdle()
        scheduleIdleUnload()
        return try result.get()
    }

    private func run(_ kit: WhisperKit, samples: [Float], language: String?, prompt: String?) async throws -> String {
        var options = DecodingOptions(
            task: .transcribe,
            language: language,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            chunkingStrategy: .vad
        )
        if let prompt, let tokenizer = kit.tokenizer {
            let begin = tokenizer.specialTokens.specialTokenBegin
            let tokens = tokenizer.encode(text: " " + prompt).filter { $0 < begin }
            if !tokens.isEmpty {
                options.promptTokens = tokens
            }
        }

        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        try Task.checkCancellation()
        return results
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: Loading

    private func loadedPipeline(for folder: URL) async throws -> LoadedWhisperKit {
        let folder = folder.standardizedFileURL
        if let pipeline, loadedFolder == folder {
            return pipeline
        }
        if let loadingTask, loadingFolder == folder {
            return try await loadingTask.value
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw LocalTranscriptionError.noModelInstalled
        }

        // Another model was loaded: let it go before loading the next one, so
        // two large models never sit in memory together. No suspension point
        // between the checks above and publishing `loadingTask` below, so a
        // second caller always joins this load instead of starting its own.
        if let previous = pipeline {
            retired.append(previous)
        }
        pipeline = nil
        loadedFolder = nil

        let task = Task<LoadedWhisperKit, Error> {
            await self.unloadRetiredIfIdle()
            let config = WhisperKitConfig(
                modelFolder: folder.path,
                // tokenizer.json ships inside the model folder; pointing the
                // tokenizer here also keeps WhisperKit out of ~/Documents.
                tokenizerFolder: folder,
                computeOptions: Self.computeOptions(),
                verbose: false,
                logLevel: .error,
                prewarm: false,
                load: true,
                download: false
            )
            let started = Date()
            let kit = try await WhisperKit(config)
            Debug.log("Local: loaded \(folder.lastPathComponent) in \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            return LoadedWhisperKit(kit: kit)
        }
        loadingTask = task
        loadingFolder = folder
        defer {
            if loadingFolder == folder {
                loadingTask = nil
                loadingFolder = nil
            }
        }
        let loaded = try await task.value
        pipeline = loaded
        loadedFolder = folder
        return loaded
    }

    /// Apple Silicon: WhisperKit's defaults (Neural Engine). Intel has no
    /// Neural Engine, so ask for the GPU for the encoder and the CPU for the
    /// small sequential decoder steps.
    private static func computeOptions() -> ModelComputeOptions {
        switch HardwareProfile.currentChip() {
        case .appleSilicon:
            return ModelComputeOptions()
        case .intel:
            return ModelComputeOptions(
                melCompute: .cpuAndGPU,
                audioEncoderCompute: .cpuAndGPU,
                textDecoderCompute: .cpuOnly
            )
        }
    }

    /// Retires the loaded model; it is unloaded once no transcription uses it.
    public func releaseModel() async {
        guard let loaded = pipeline else { return }
        pipeline = nil
        loadedFolder = nil
        retired.append(loaded)
        await unloadRetiredIfIdle()
    }

    private func unloadIfLoaded(_ folder: URL) async {
        let folder = folder.standardizedFileURL
        guard loadedFolder == folder, let loaded = pipeline else { return }
        pipeline = nil
        loadedFolder = nil
        retired.append(loaded)
        Debug.log("Local: retiring deleted model \(folder.lastPathComponent)")
        await unloadRetiredIfIdle()
    }

    /// Unloads swapped-out or deleted models once nothing is transcribing.
    private func unloadRetiredIfIdle() async {
        guard inFlight == 0, !retired.isEmpty else { return }
        let models = retired
        retired.removeAll()
        for model in models {
            await model.kit.unloadModels()
        }
    }

    private func scheduleIdleUnload() {
        idleGeneration &+= 1
        let generation = idleGeneration
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.idleUnloadDelay * 1_000_000_000))
            await self?.unloadIfIdle(generation: generation)
        }
    }

    private func unloadIfIdle(generation: UInt) async {
        guard generation == idleGeneration, inFlight == 0, loadingTask == nil, let loaded = pipeline else { return }
        pipeline = nil
        loadedFolder = nil
        await loaded.kit.unloadModels()
        Debug.log("Local: unloaded idle model")
    }
}

/// WhisperKit is not `Sendable`; the engine actor is its only user, one call
/// at a time, so handing it across the actor boundary is safe.
final class LoadedWhisperKit: @unchecked Sendable {
    let kit: WhisperKit

    init(kit: WhisperKit) {
        self.kit = kit
    }
}

/// Holds a NotificationCenter token so a deinit-free actor can register once.
final class NotificationObserverBox: @unchecked Sendable {
    var token: NSObjectProtocol?

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}
