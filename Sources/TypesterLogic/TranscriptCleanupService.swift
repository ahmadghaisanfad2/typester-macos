import Foundation

/// Runs a downloaded cleanup model. `LlamaCleanupEngine` in builds that
/// include llama.cpp; test doubles otherwise.
public protocol CleanupModelRunner: Sendable {
    /// Loads the model ahead of use, so the first cleanup does not pay for it.
    func prepare(modelFile: URL) async
    func clean(_ text: String, modelFile: URL) async throws -> String
}

/// Decides, per dictation, whether cleanup runs, and with what.
///
/// `activeCleaner()` is `nil` (the transcript is typed as is, with no wait)
/// when cleanup is off; for on-device, when no cleanup model is installed or
/// this build does not include the llama.cpp runtime; for cloud, when no key
/// is saved for the chosen provider.
public final class TranscriptCleanupService: @unchecked Sendable {
    public static let shared = TranscriptCleanupService(
        engine: { SettingsStore.shared.cleanupEngine },
        modelFile: { LocalModelStore.cleanup.activeModelFolder.map(TranscriptCleanupService.modelFile(in:)) },
        runner: TranscriptCleanupService.bundledRunner,
        cloudCleaner: {
            let settings = SettingsStore.shared
            let provider = settings.cleanupCloudProvider
            return CloudCleanupClient.make(
                provider: provider,
                modelID: settings.cleanupCloudModelID(for: provider),
                hasKey: settings.hasAPIKey(for:),
                readKey: settings.cloudCleanupAPIKey(for:)
            )
        }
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

    private let engine: () -> CleanupEngine
    private let modelFile: () -> URL?
    private let runner: CleanupModelRunner?
    private let cloudCleaner: () -> TranscriptCleaning?

    public init(
        engine: @escaping () -> CleanupEngine,
        modelFile: @escaping () -> URL?,
        runner: CleanupModelRunner?,
        cloudCleaner: @escaping () -> TranscriptCleaning? = { nil }
    ) {
        self.engine = engine
        self.modelFile = modelFile
        self.runner = runner
        self.cloudCleaner = cloudCleaner
    }

    /// On-device only: `isEnabled` switches between off and the local model.
    public convenience init(isEnabled: @escaping () -> Bool, modelFile: @escaping () -> URL?, runner: CleanupModelRunner?) {
        self.init(engine: { isEnabled() ? .onDevice : .off }, modelFile: modelFile, runner: runner)
    }

    /// The cleaner to use for the next transcript, or `nil` to type it as is.
    /// Called on the main thread when a transcript is ready.
    public func activeCleaner() -> TranscriptCleaning? {
        switch engine() {
        case .off:
            return nil
        case .onDevice:
            guard let runner, let file = modelFile() else { return nil }
            return BoundCleaner(runner: runner, modelFile: file)
        case .cloud:
            return cloudCleaner()
        }
    }

    /// Starts loading the on-device model in the background (called when
    /// dictation starts, so it is ready by the time the transcript is).
    public func prewarm() {
        guard engine() == .onDevice, let runner, let file = modelFile() else { return }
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
