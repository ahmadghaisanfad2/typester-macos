import Foundation

/// Runs a downloaded cleanup model. `LlamaCleanupEngine` in builds that
/// include llama.cpp; test doubles otherwise.
public protocol CleanupModelRunner: Sendable {
    /// Loads the model ahead of use, so the first cleanup does not pay for it.
    func prepare(modelFile: URL) async
    func clean(_ text: String, modelFile: URL) async throws -> String
}

/// Decides, per dictation, whether cleanup runs, and with which model.
///
/// `activeCleaner()` is `nil` (the transcript is typed as is, with no wait)
/// when the toggle is off, when no cleanup model is installed, or when this
/// build does not include the llama.cpp runtime.
public final class TranscriptCleanupService: @unchecked Sendable {
    public static let shared = TranscriptCleanupService(
        isEnabled: { SettingsStore.shared.cleanupEnabled },
        modelFile: { LocalModelStore.cleanup.activeModelFolder.map(TranscriptCleanupService.modelFile(in:)) },
        runner: TranscriptCleanupService.bundledRunner
    )

    /// The llama.cpp engine when this build links it (`scripts/build-llama.sh`).
    public static let bundledRunner: CleanupModelRunner? = {
        #if canImport(llama)
        return LlamaCleanupEngine.shared
        #else
        return nil
        #endif
    }()

    /// False in builds made without `scripts/build-llama.sh`.
    public static var isRuntimeAvailable: Bool { bundledRunner != nil }

    public static func modelFile(in folder: URL) -> URL {
        folder.appendingPathComponent(CleanupModelCatalog.modelFileName)
    }

    private let isEnabled: () -> Bool
    private let modelFile: () -> URL?
    private let runner: CleanupModelRunner?

    public init(isEnabled: @escaping () -> Bool, modelFile: @escaping () -> URL?, runner: CleanupModelRunner?) {
        self.isEnabled = isEnabled
        self.modelFile = modelFile
        self.runner = runner
    }

    /// The cleaner to use for the next transcript, or `nil` to type it as is.
    public func activeCleaner() -> TranscriptCleaning? {
        guard isEnabled(), let runner, let file = modelFile() else { return nil }
        return BoundCleaner(runner: runner, modelFile: file)
    }

    /// Starts loading the model in the background (called when dictation
    /// starts, so it is ready by the time the transcript is).
    public func prewarm() {
        guard isEnabled(), let runner, let file = modelFile() else { return }
        Task.detached(priority: .utility) {
            await runner.prepare(modelFile: file)
        }
    }
}

private struct BoundCleaner: TranscriptCleaning {
    let runner: CleanupModelRunner
    let modelFile: URL

    func clean(_ text: String) async throws -> String {
        try await runner.clean(text, modelFile: modelFile)
    }
}
