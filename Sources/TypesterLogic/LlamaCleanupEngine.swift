#if canImport(llama)
import Foundation
import llama

public enum LlamaCleanupError: LocalizedError {
    case modelMissing
    case loadFailed
    case contextFailed
    case tokenizeFailed
    case promptTooLong
    case decodeFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .modelMissing: return "The cleanup model file is missing."
        case .loadFailed: return "The cleanup model could not be loaded."
        case .contextFailed: return "The cleanup model could not start."
        case .tokenizeFailed: return "The transcript could not be prepared for the cleanup model."
        case .promptTooLong: return "The transcript is too long for the cleanup model."
        case .decodeFailed(let code): return "The cleanup model stopped with error \(code)."
        }
    }
}

/// Dictation cleanup with llama.cpp (statically linked, see
/// `scripts/build-llama.sh`).
///
/// Everything llama.cpp touches lives on one serial queue, so a model is never
/// used by two threads and never freed while in use. Callers await results;
/// cancelling the awaiting task stops generation at the next token. The model
/// stays loaded between dictations and is unloaded after ten idle minutes, or
/// at once when its files are deleted.
public final class LlamaCleanupEngine: CleanupModelRunner, @unchecked Sendable {
    public static let shared = LlamaCleanupEngine()

    /// Unload after this long without a cleanup.
    public static let idleUnloadDelay: TimeInterval = 10 * 60

    /// Context for the system prompt, the transcript and the answer.
    private static let contextTokens: UInt32 = 6_144
    private static let batchTokens: UInt32 = 1_024

    private let queue = DispatchQueue(label: "app.alir.cleanup-llm", qos: .userInitiated)

    // Queue-confined.
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loadedFile: URL?
    private var idleUnload: DispatchWorkItem?

    private var observer: NSObjectProtocol?
    /// Set when the process exits; generation stops at the next token.
    private let shuttingDown = CancelFlag()

    /// ggml's Metal device is a C++ static whose destructor asserts that no
    /// model memory is still resident, so a model must be freed before exit
    /// or quitting Alir would crash. Registered after the first load, so it
    /// runs before that destructor (exit handlers run in reverse order).
    private static let exitHook: Void = {
        atexit { LlamaCleanupEngine.shared.releaseForExit() }
    }()

    private static let backend: Void = {
        llama_log_set({ level, text, _ in
            guard level.rawValue >= GGML_LOG_LEVEL_ERROR.rawValue, let text else { return }
            Debug.log("llama.cpp: \(String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines))")
        }, nil)
        llama_backend_init()
    }()

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .localModelsChanged,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let folder = note.userInfo?["removedFolder"] as? URL else { return }
            self?.queue.async {
                guard let self, let loaded = self.loadedFile,
                      loaded.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
                self.unload()
            }
        }
    }

    // MARK: CleanupModelRunner

    public func prepare(modelFile: URL) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                do {
                    try self.load(modelFile)
                } catch {
                    Debug.log("Cleanup: preparing \(modelFile.deletingLastPathComponent().lastPathComponent) failed: \(error.localizedDescription)")
                }
                self.scheduleIdleUnload()
                continuation.resume()
            }
        }
    }

    public func clean(_ text: String, modelFile: URL) async throws -> String {
        let cancel = CancelFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                queue.async {
                    defer { self.scheduleIdleUnload() }
                    guard !cancel.isSet else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try self.load(modelFile)
                        let started = Date()
                        let output = try self.generate(transcript: text, cancel: cancel)
                        Debug.log("Cleanup: \(text.count) → \(output.count) characters in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
                        continuation.resume(returning: output)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancel.set()
        }
    }

    private func releaseForExit() {
        shuttingDown.set()
        queue.sync { unload() }
    }

    // MARK: Model lifetime (queue only)

    private func load(_ file: URL) throws {
        if loadedFile == file, context != nil { return }
        unload()
        guard FileManager.default.fileExists(atPath: file.path) else { throw LlamaCleanupError.modelMissing }
        _ = Self.backend

        let started = Date()
        var modelParams = llama_model_default_params()
        #if arch(arm64)
        modelParams.n_gpu_layers = -1
        #else
        // Intel Macs: the CPU. Metal on their GPUs is slower or unsupported.
        modelParams.n_gpu_layers = 0
        #endif
        guard let loaded = llama_model_load_from_file(file.path, modelParams) else {
            throw LlamaCleanupError.loadFailed
        }
        _ = Self.exitHook

        var contextParams = llama_context_default_params()
        contextParams.n_ctx = Self.contextTokens
        contextParams.n_batch = Self.batchTokens
        contextParams.n_ubatch = Self.batchTokens
        contextParams.n_seq_max = 1
        let threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount / 2)))
        contextParams.n_threads = threads
        contextParams.n_threads_batch = threads
        contextParams.no_perf = true
        #if !arch(arm64)
        contextParams.offload_kqv = false
        contextParams.op_offload = false
        #endif
        guard let created = llama_init_from_model(loaded, contextParams) else {
            llama_model_free(loaded)
            throw LlamaCleanupError.contextFailed
        }
        model = loaded
        context = created
        loadedFile = file
        Debug.log("Cleanup: loaded \(file.deletingLastPathComponent().lastPathComponent) in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
    }

    private func unload() {
        idleUnload?.cancel()
        idleUnload = nil
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        if loadedFile != nil {
            Debug.log("Cleanup: unloaded \(loadedFile?.deletingLastPathComponent().lastPathComponent ?? "model")")
        }
        context = nil
        model = nil
        loadedFile = nil
    }

    private func scheduleIdleUnload() {
        idleUnload?.cancel()
        guard loadedFile != nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.unload() }
        idleUnload = work
        queue.asyncAfter(deadline: .now() + Self.idleUnloadDelay, execute: work)
    }

    // MARK: Generation (queue only)

    private func generate(transcript: String, cancel: CancelFlag) throws -> String {
        guard let model, let context, let vocab = llama_model_get_vocab(model) else {
            throw LlamaCleanupError.contextFailed
        }
        let prompt = try tokenize(CleanupPrompt.chatML(for: transcript), vocab: vocab)
        let transcriptTokens = try tokenize(transcript, vocab: vocab).count
        let capacity = Int(llama_n_ctx(context))
        // The answer is about as long as the transcript; leave room for a bit
        // more (restored punctuation) and stop well before running away.
        let maxNewTokens = min(capacity - prompt.count - 1, transcriptTokens * 3 / 2 + 48)
        guard maxNewTokens > 8 else { throw LlamaCleanupError.promptTooLong }

        llama_memory_clear(llama_get_memory(context), true)
        guard let batch = llama_batch_ext_init(context) else { throw LlamaCleanupError.contextFailed }
        defer { llama_batch_ext_free(batch) }
        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(sampler) }
        // Greedy: cleanup wants the single most likely rewrite, every time.
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())

        // Prompt, in batch-sized chunks.
        var position: Int32 = 0
        var offset = 0
        while offset < prompt.count {
            if cancel.isSet { throw CancellationError() }
            let chunk = prompt[offset..<min(prompt.count, offset + Int(Self.batchTokens))]
            try decode(Array(chunk), from: position, batch: batch, context: context)
            position += Int32(chunk.count)
            offset += chunk.count
        }

        var bytes: [UInt8] = []
        var piece = [CChar](repeating: 0, count: 256)
        for _ in 0..<maxNewTokens {
            if cancel.isSet || shuttingDown.isSet { throw CancellationError() }
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            let count = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            if count > 0 {
                bytes.append(contentsOf: piece[0..<Int(count)].map { UInt8(bitPattern: $0) })
            }
            try decode([token], from: position, batch: batch, context: context)
            position += 1
        }
        // Tokens split multi-byte characters; decode the whole answer at once.
        return String(decoding: bytes, as: UTF8.self)
    }

    private func decode(_ tokens: [llama_token], from start: Int32, batch: OpaquePointer, context: OpaquePointer) throws {
        llama_batch_ext_clear(batch)
        for (index, token) in tokens.enumerated() {
            let slot = llama_batch_ext_add_token(batch, 0, token)
            guard slot >= 0 else { throw LlamaCleanupError.promptTooLong }
            var position = start + Int32(index)
            llama_batch_ext_set_pos(batch, slot, &position)
        }
        llama_batch_ext_set_output_logits(batch, Int32(tokens.count - 1), true)
        let status = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard status == 0 else { throw LlamaCleanupError.decodeFailed(status) }
    }

    private func tokenize(_ text: String, vocab: OpaquePointer) throws -> [llama_token] {
        let utf8Count = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(utf8Count) + 16)
        var count = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), false, true)
        if count < 0 {
            tokens = [llama_token](repeating: 0, count: Int(-count))
            count = llama_tokenize(vocab, text, utf8Count, &tokens, Int32(tokens.count), false, true)
        }
        guard count >= 0 else { throw LlamaCleanupError.tokenizeFailed }
        return Array(tokens.prefix(Int(count)))
    }
}

/// Set from the cancelling thread, read on the engine queue between tokens.
private final class CancelFlag: @unchecked Sendable {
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
#endif
