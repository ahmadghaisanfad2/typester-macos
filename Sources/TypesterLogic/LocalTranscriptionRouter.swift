import Foundation

/// Sends each Local transcription to the engine that can run the model:
/// WhisperKit for catalog models (a folder of Core ML bundles), whisper.cpp
/// for a ggml `.bin` file the user added. When the model moves from one engine
/// to the other, the engine no longer in use lets go of its model.
public actor LocalTranscriptionRouter: LocalTranscriptionEngine {
    public enum Kind: Equatable, Sendable {
        case whisperKit
        case whisperCpp
    }

    public static let shared = LocalTranscriptionRouter(
        whisperKit: WhisperKitEngine.shared,
        whisperCpp: WhisperCppRuntime.engine
    )

    private let whisperKit: LocalTranscriptionEngine
    /// nil when this build has no whisper.cpp.
    private let whisperCpp: LocalTranscriptionEngine?
    private var lastKind: Kind?

    public init(whisperKit: LocalTranscriptionEngine, whisperCpp: LocalTranscriptionEngine?) {
        self.whisperKit = whisperKit
        self.whisperCpp = whisperCpp
    }

    /// A folder is a WhisperKit model, a file a whisper.cpp model. Asks the
    /// disk first, so a folder URL without a trailing slash still counts as a
    /// folder; a missing location falls back to how the URL was written.
    public static func kind(for location: URL) -> Kind {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: location.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue ? .whisperKit : .whisperCpp
        }
        return location.hasDirectoryPath ? .whisperKit : .whisperCpp
    }

    public func prepare(modelFolder: URL) async {
        guard let engine = try? await engine(for: modelFolder) else { return }
        await engine.prepare(modelFolder: modelFolder)
    }

    public func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        let engine = try await engine(for: modelFolder)
        return try await engine.transcribe(samples: samples, language: language, prompt: prompt, modelFolder: modelFolder)
    }

    public func releaseModel() async {
        await whisperKit.releaseModel()
        await whisperCpp?.releaseModel()
        lastKind = nil
    }

    private func engine(for location: URL) async throws -> LocalTranscriptionEngine {
        let kind = Self.kind(for: location)
        let previous = lastKind
        lastKind = kind
        switch kind {
        case .whisperKit:
            if previous == .whisperCpp { await whisperCpp?.releaseModel() }
            return whisperKit
        case .whisperCpp:
            guard let whisperCpp else {
                throw LocalTranscriptionError.engine(WhisperCppRuntime.unavailableMessage)
            }
            if previous == .whisperKit { await whisperKit.releaseModel() }
            return whisperCpp
        }
    }
}

/// Whether this build carries whisper.cpp (see `scripts/build-llama.sh`).
public enum WhisperCppRuntime {
    public static var isAvailable: Bool { engine != nil }

    public static let unavailableMessage = "This build of Alir was made without whisper.cpp, so it cannot run ggml model files."

    public static var engine: LocalTranscriptionEngine? {
        #if TYPESTER_WHISPERCPP
        return WhisperCppEngine.shared
        #else
        return nil
        #endif
    }
}
