import Foundation

// MARK: - Files and manifests

/// How a downloaded file is checked against what Hugging Face published.
public enum LocalModelChecksum: Equatable, Sendable {
    /// SHA-256 of the file (Git LFS object id).
    case sha256(String)
    /// Git blob id: SHA-1 of `"blob <size>\0" + contents`, used by Hugging
    /// Face for small files that are not stored in LFS.
    case gitBlobSHA1(String)
}

/// One file of a Local model, pinned to a repository revision.
public struct LocalModelFile: Equatable, Sendable {
    public let repo: String
    public let revision: String
    /// Path inside the repository.
    public let remotePath: String
    /// Path inside the installed model folder.
    public let localPath: String
    public let size: Int64
    public let checksum: LocalModelChecksum

    public init(
        repo: String,
        revision: String,
        remotePath: String,
        localPath: String,
        size: Int64,
        checksum: LocalModelChecksum
    ) {
        self.repo = repo
        self.revision = revision
        self.remotePath = remotePath
        self.localPath = localPath
        self.size = size
        self.checksum = checksum
    }

    /// Download URL. Pinned to `revision`, so the bytes never change under us.
    public var url: URL {
        var url = LocalModelFile.huggingFace
        for component in repo.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        url.appendPathComponent("resolve")
        url.appendPathComponent(revision)
        for component in remotePath.split(separator: "/") {
            url.appendPathComponent(String(component))
        }
        return url
    }

    private static let huggingFace = URL(string: "https://huggingface.co")!
}

/// Everything a model needs on disk.
public struct LocalModelManifest: Equatable, Sendable {
    public let files: [LocalModelFile]

    public init(files: [LocalModelFile]) {
        self.files = files
    }

    public var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.size }
    }
}

// MARK: - Models

/// Model family, as shown to the user.
public enum LocalModelFamily: String, Codable, Sendable {
    case whisper
    /// Text models used for dictation cleanup.
    case qwen

    public var displayName: String {
        switch self {
        case .whisper: return "OpenAI Whisper"
        case .qwen: return "Qwen 3.5"
        }
    }
}

/// How much compute a model needs per second of audio. Drives the Intel
/// recommendation: without a Neural Engine, heavy models run far slower than
/// real time even when they fit in memory.
public enum LocalModelComputeClass: Int, Comparable, Sendable {
    case light = 0
    case medium = 1
    case heavy = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Qualitative accuracy for one language, from OpenAI's published Whisper
/// word-error rates (FLEURS / Common Voice) for each model size.
public enum LocalLanguageQuality: Int, Comparable, Sendable {
    case basic = 0
    case fair = 1
    case good = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .basic: return "Basic"
        case .fair: return "Fair"
        case .good: return "Good"
        }
    }
}

/// A language the user asked to be supported well, with how this model does.
public struct LocalLanguageSupport: Equatable, Sendable {
    public let code: String
    public let name: String
    public let quality: LocalLanguageQuality

    public init(code: String, name: String, quality: LocalLanguageQuality) {
        self.code = code
        self.name = name
        self.quality = quality
    }
}

/// One downloadable on-device model.
public struct LocalModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let family: LocalModelFamily
    public let manifest: LocalModelManifest
    /// Memory the model takes while transcribing (approximate).
    public let memoryBytes: Int64
    /// Below this much installed RAM the model is "too heavy".
    public let minimumSystemMemoryBytes: UInt64
    /// From this much installed RAM up the model runs comfortably alongside
    /// other apps.
    public let comfortableSystemMemoryBytes: UInt64
    public let computeClass: LocalModelComputeClass
    /// Summary line, e.g. "99 languages".
    public let languageSummary: String
    /// Indonesian, English and Arabic, rated.
    public let highlightedLanguages: [LocalLanguageSupport]
    /// 1 (slowest) … 5 (fastest).
    public let speed: Int
    /// 1 (least accurate) … 5 (most accurate).
    public let accuracy: Int
    public let notes: String
    public let sourceURL: URL
    public let license: String

    public var downloadBytes: Int64 { manifest.totalBytes }

    public func quality(for languageCode: String) -> LocalLanguageQuality? {
        highlightedLanguages.first { $0.code == languageCode }?.quality
    }
}

public enum LocalModelCatalog {
    public static let gigabyte: UInt64 = 1 << 30

    private static let languageSummary = "99 languages, including Indonesian, English and Arabic"

    private static func languages(id: LocalLanguageQuality, en: LocalLanguageQuality, ar: LocalLanguageQuality) -> [LocalLanguageSupport] {
        [
            LocalLanguageSupport(code: "id", name: "Indonesian", quality: id),
            LocalLanguageSupport(code: "en", name: "English", quality: en),
            LocalLanguageSupport(code: "ar", name: "Arabic", quality: ar)
        ]
    }

    private static func source(_ folder: String) -> URL {
        URL(string: "https://huggingface.co/argmaxinc/whisperkit-coreml/tree/main/\(folder)")!
    }

    /// The models offered in Settings → Models, lightest first.
    public static let all: [LocalModel] = [
        LocalModel(
            id: "whisper-tiny",
            name: "Whisper Tiny",
            family: .whisper,
            manifest: .whisperTiny,
            memoryBytes: 300 << 20,
            minimumSystemMemoryBytes: 4 * gigabyte,
            comfortableSystemMemoryBytes: 4 * gigabyte,
            computeClass: .light,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .basic, en: .fair, ar: .basic),
            speed: 5,
            accuracy: 1,
            notes: "Smallest and fastest. Fine for quick English notes; often wrong on Indonesian and Arabic.",
            sourceURL: source("openai_whisper-tiny"),
            license: "Apache 2.0 weights, MIT Core ML conversion"
        ),
        LocalModel(
            id: "whisper-base",
            name: "Whisper Base",
            family: .whisper,
            manifest: .whisperBase,
            memoryBytes: 500 << 20,
            minimumSystemMemoryBytes: 4 * gigabyte,
            comfortableSystemMemoryBytes: 8 * gigabyte,
            computeClass: .light,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .basic, en: .fair, ar: .basic),
            speed: 5,
            accuracy: 2,
            notes: "Fast, and a step up from Tiny. Still rough for Indonesian and Arabic.",
            sourceURL: source("openai_whisper-base"),
            license: "Apache 2.0 weights, MIT Core ML conversion"
        ),
        LocalModel(
            id: "whisper-small-compressed",
            name: "Whisper Small",
            family: .whisper,
            manifest: .whisperSmallCompressed,
            memoryBytes: 900 << 20,
            minimumSystemMemoryBytes: 8 * gigabyte,
            comfortableSystemMemoryBytes: 8 * gigabyte,
            computeClass: .medium,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .fair, en: .good, ar: .fair),
            speed: 4,
            accuracy: 3,
            notes: "Compressed Small. Good English, usable Indonesian, workable Arabic.",
            sourceURL: source("openai_whisper-small_216MB"),
            license: "Apache 2.0 weights, MIT Core ML conversion"
        ),
        LocalModel(
            id: "whisper-large-v3-turbo-compressed",
            name: "Whisper Large v3 Turbo",
            family: .whisper,
            manifest: .whisperLargeV3TurboCompressed,
            memoryBytes: 1_600 << 20,
            minimumSystemMemoryBytes: 8 * gigabyte,
            comfortableSystemMemoryBytes: 16 * gigabyte,
            computeClass: .heavy,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .good, en: .good, ar: .good),
            speed: 3,
            accuracy: 4,
            notes: "Compressed Large v3 Turbo: near-Large accuracy at a third of the size. The best pick for Indonesian and Arabic on most Macs.",
            sourceURL: source("openai_whisper-large-v3-v20240930_turbo_632MB"),
            license: "Apache 2.0 weights, MIT Core ML conversion"
        ),
        LocalModel(
            id: "whisper-large-v3-turbo",
            name: "Whisper Large v3 Turbo (full)",
            family: .whisper,
            manifest: .whisperLargeV3Turbo,
            memoryBytes: 3_500 << 20,
            minimumSystemMemoryBytes: 16 * gigabyte,
            comfortableSystemMemoryBytes: 32 * gigabyte,
            computeClass: .heavy,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .good, en: .good, ar: .good),
            speed: 2,
            accuracy: 5,
            notes: "Uncompressed Large v3 Turbo. Highest accuracy; large download and memory use.",
            sourceURL: source("openai_whisper-large-v3-v20240930_turbo"),
            license: "Apache 2.0 weights, MIT Core ML conversion"
        )
    ]

    public static func model(id: String) -> LocalModel? {
        all.first { $0.id == id }
    }
}

// MARK: - Model families we looked at but cannot ship

/// A speech model family that was evaluated for the Local provider and left
/// out, with the reason, so Settings can say so instead of staying silent.
public struct UnavailableLocalModelFamily: Equatable, Sendable {
    public let name: String
    public let languages: String
    public let reason: String
    public let sourceURL: URL
}

public extension LocalModelCatalog {
    /// NVIDIA Nemotron / Parakeet. The only Swift runtime for them (FluidAudio)
    /// requires macOS 14 and Apple Silicon, and Swift packages cannot depend on
    /// a newer OS than the app itself targets (macOS 13).
    static let unavailableFamilies: [UnavailableLocalModelFamily] = [
        UnavailableLocalModelFamily(
            name: "NVIDIA Nemotron & Parakeet",
            languages: "Nemotron 3.5 ASR Streaming: about 40 languages including English and Arabic, but not Indonesian. Nemotron Speech Streaming and Parakeet TDT v2: English only. Parakeet TDT v3: 25 European languages.",
            reason: "Their Mac runtime (FluidAudio, Core ML) needs macOS 14 on Apple Silicon, while Alir still supports macOS 13 and Intel Macs. Planned once Alir can ship it without dropping those Macs.",
            sourceURL: URL(string: "https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b")!
        )
    ]
}
