import Foundation

/// Joins whisper.cpp segments into the text Alir types.
public enum WhisperCppText {
    /// Drops whole-segment annotations whisper.cpp writes for non-speech,
    /// such as `[BLANK_AUDIO]` or `[MUSIC]`, and joins the rest with single
    /// spaces (segments start with whisper's own leading space).
    public static func join(_ segments: [String]) -> String {
        segments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isAnnotation($0) }
            .joined(separator: " ")
    }

    static func isAnnotation(_ segment: String) -> Bool {
        guard segment.count >= 3, segment.first == "[", segment.last == "]" else { return false }
        let inner = segment.dropFirst().dropLast()
        return !inner.isEmpty && inner.allSatisfy { $0.isUppercase || $0 == "_" || $0 == " " }
    }
}

#if TYPESTER_WHISPERCPP
import llama

/// On-device Whisper through whisper.cpp, for ggml `.bin` models the user
/// already had (for example from whisper.cpp itself or another app).
///
/// whisper.cpp shares llama.cpp's ggml inside one static library (see
/// `scripts/build-llama.sh`). Everything it touches lives on one serial queue,
/// so a context is never used by two threads or freed while in use. Cancelling
/// the awaiting task stops the decode through whisper's abort callback. The
/// model stays loaded between dictations and is unloaded after ten idle
/// minutes, when another engine takes over, or when its file is removed.
public final class WhisperCppEngine: LocalTranscriptionEngine, @unchecked Sendable {
    public static let shared = WhisperCppEngine()

    /// Unload after this long without a transcription.
    public static let idleUnloadDelay: TimeInterval = 10 * 60

    private let queue = DispatchQueue(label: "app.alir.whisper-cpp", qos: .userInitiated)

    // Queue-confined.
    private var context: OpaquePointer?
    private var loadedFile: URL?
    private var idleUnload: DispatchWorkItem?

    private var observer: NSObjectProtocol?
    /// Set when the process exits; decoding stops at the next check.
    private let shuttingDown = WhisperAbortFlag()

    /// ggml's Metal device is a C++ static whose destructor asserts that no
    /// model memory is still resident, so the context is freed before exit.
    /// Registered after the first load, so it runs before that destructor.
    private static let exitHook: Void = {
        atexit { WhisperCppEngine.shared.releaseForExit() }
    }()

    private static let logging: Void = {
        // Also sets ggml's logger, which llama.cpp shares; both log errors only.
        whisper_log_set({ level, text, _ in
            guard level.rawValue >= GGML_LOG_LEVEL_ERROR.rawValue, let text else { return }
            Debug.log("whisper.cpp: \(String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines))")
        }, nil)
    }()

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .localModelsChanged,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let removed = note.userInfo?["removedFolder"] as? URL else { return }
            self?.queue.async {
                guard let self, self.loadedFile?.standardizedFileURL == removed.standardizedFileURL else { return }
                self.unload()
            }
        }
    }

    // MARK: LocalTranscriptionEngine

    public func prepare(modelFolder: URL) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                do {
                    try self.load(modelFolder)
                } catch {
                    Debug.log("Local: preparing \(modelFolder.lastPathComponent) failed: \(error.localizedDescription)")
                }
                self.scheduleIdleUnload()
                continuation.resume()
            }
        }
    }

    public func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        guard !samples.isEmpty else { throw LocalTranscriptionError.emptyAudio }
        let abort = WhisperAbortFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                queue.async {
                    defer { self.scheduleIdleUnload() }
                    guard !abort.isSet else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try self.load(modelFolder)
                        let started = Date()
                        let text = try self.run(samples: samples, language: language, prompt: prompt, abort: abort)
                        Debug.log("Local: whisper.cpp transcribed \(String(format: "%.1f", Double(samples.count) / 16_000)) s in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
                        continuation.resume(returning: text)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            abort.set()
        }
    }

    public func releaseModel() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.unload()
                continuation.resume()
            }
        }
    }

    private func releaseForExit() {
        shuttingDown.set()
        queue.sync { unload() }
    }

    // MARK: Model lifetime (queue only)

    private func load(_ file: URL) throws {
        let file = file.standardizedFileURL
        if loadedFile == file, context != nil { return }
        unload()
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw LocalTranscriptionError.noModelInstalled
        }
        do {
            _ = try WhisperGGMLModelInfo.read(from: file)
        } catch {
            throw LocalTranscriptionError.engine(error.localizedDescription)
        }
        _ = Self.logging

        let started = Date()
        var params = whisper_context_default_params()
        #if arch(arm64)
        params.use_gpu = true
        params.flash_attn = true
        #else
        // Intel Macs: the CPU. Metal on their GPUs is slower or unsupported.
        params.use_gpu = false
        params.flash_attn = false
        #endif
        guard let created = whisper_init_from_file_with_params(file.path, params) else {
            throw LocalTranscriptionError.engine("whisper.cpp could not load \(file.lastPathComponent).")
        }
        _ = Self.exitHook
        context = created
        loadedFile = file
        Debug.log("Local: whisper.cpp loaded \(file.lastPathComponent) in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
    }

    private func unload() {
        idleUnload?.cancel()
        idleUnload = nil
        if let context {
            whisper_free(context)
            Debug.log("Local: whisper.cpp unloaded \(loadedFile?.lastPathComponent ?? "model")")
        }
        context = nil
        loadedFile = nil
    }

    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        guard loadedFile != nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.unload() }
        idleUnload = work
        queue.asyncAfter(deadline: .now() + Self.idleUnloadDelay, execute: work)
    }

    // MARK: Decoding (queue only)

    private func run(samples: [Float], language: String?, prompt: String?, abort: WhisperAbortFlag) throws -> String {
        guard let context else { throw LocalTranscriptionError.noModelInstalled }
        // A language-specific code on an English-only model would make
        // whisper.cpp fail; those models only ever speak English.
        let isMultilingual = whisper_is_multilingual(context) != 0
        let languageCode = isMultilingual ? (language ?? "auto") : "en"

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount / 2)))
        params.translate = false
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = false
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.detect_language = false // true means "detect, then stop"
        params.suppress_blank = true
        params.suppress_nst = true
        params.temperature = 0
        // No temperature fallback, and a stricter no-speech cut: on a quiet,
        // nearly silent recording the fallback retries kept "improving" a
        // hallucination (junk text after ~8 s for 5 s of room noise); with
        // these two the segment is dropped as no speech in ~3 s, and real
        // speech decodes the same. (A segment is only dropped when its average
        // log-probability is also below logprob_thold.)
        params.temperature_inc = 0
        params.no_speech_thold = 0.3

        // Both the engine's own flag (quit) and the caller's (cancel) stop it.
        let flags = WhisperAbortFlags(request: abort, shutdown: shuttingDown)
        let flagsPointer = Unmanaged.passRetained(flags)
        defer { flagsPointer.release() }
        params.abort_callback = { userData in
            guard let userData else { return false }
            return Unmanaged<WhisperAbortFlags>.fromOpaque(userData).takeUnretainedValue().shouldAbort
        }
        params.abort_callback_user_data = flagsPointer.toOpaque()

        let status: Int32 = languageCode.withCString { languagePointer in
            params.language = languagePointer
            let decode = { (params: whisper_full_params) -> Int32 in
                samples.withUnsafeBufferPointer { buffer in
                    whisper_full(context, params, buffer.baseAddress, Int32(buffer.count))
                }
            }
            guard let prompt, !prompt.isEmpty else { return decode(params) }
            return prompt.withCString { promptPointer in
                params.initial_prompt = promptPointer
                return decode(params)
            }
        }
        if abort.isSet || shuttingDown.isSet { throw CancellationError() }
        guard status == 0 else {
            throw LocalTranscriptionError.engine("whisper.cpp stopped with error \(status).")
        }

        let count = whisper_full_n_segments(context)
        var segments: [String] = []
        segments.reserveCapacity(Int(count))
        for index in 0..<count {
            if let text = whisper_full_get_segment_text(context, index) {
                segments.append(String(cString: text))
            }
        }
        return WhisperCppText.join(segments)
    }
}

/// Set from the cancelling thread, read by whisper.cpp's abort callback.
private final class WhisperAbortFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
}

private final class WhisperAbortFlags {
    let request: WhisperAbortFlag
    let shutdown: WhisperAbortFlag

    init(request: WhisperAbortFlag, shutdown: WhisperAbortFlag) {
        self.request = request
        self.shutdown = shutdown
    }

    var shouldAbort: Bool { request.isSet || shutdown.isSet }
}
#endif
