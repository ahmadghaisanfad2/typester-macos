import Foundation

// MARK: - Dictation cleanup models

/// Small instruct LLMs that tidy a finished transcript on this Mac: punctuation,
/// capitalisation, filler words and obvious recognition slips, without changing
/// what was said. They run through llama.cpp (see `LlamaCleanupEngine`).
///
/// Chosen in December 2026 for Indonesian + English + Arabic in a download
/// under ~1.5 GB: Qwen 3.5 (Feb 2026, Apache 2.0) is trained on 201 languages
/// and dialects, and its 0.8B and 2B instruct models are the smallest current
/// models that cover all three. Gemma 4 E2B (3.3 GB) and Tiny Aya (~2 GB) are
/// too large; LFM3 1.7B and MiniCPM5 2B do not cover Indonesian and Arabic.
///
/// Language ratings: Qwen publishes no per-language scores for these sizes.
/// The 0.8B ratings come from running it on Indonesian, English and Arabic
/// dictation (M1, 8 GB: 0.5-0.7 s per sentence): reliable punctuation,
/// capitals and English fillers; Indonesian fillers like "anu" often stay;
/// Arabic punctuation works but it may drop a word. The 2B ratings are one
/// step up on the languages 0.8B is weak at, as expected from a model 2.5×
/// its size, and were not measured by Alir.
public enum CleanupModelCatalog {
    private static let gigabyte = LocalModelCatalog.gigabyte

    private static let languageSummary = "201 languages and dialects, including Indonesian, English and Arabic. Never translates."

    private static func languages(id: LocalLanguageQuality, en: LocalLanguageQuality, ar: LocalLanguageQuality) -> [LocalLanguageSupport] {
        [
            LocalLanguageSupport(code: "id", name: "Indonesian", quality: id),
            LocalLanguageSupport(code: "en", name: "English", quality: en),
            LocalLanguageSupport(code: "ar", name: "Arabic", quality: ar)
        ]
    }

    /// File name of the model inside its installed folder.
    public static let modelFileName = "model.gguf"

    /// Lightest first, like the speech catalog.
    public static let all: [LocalModel] = [
        LocalModel(
            id: "cleanup-qwen3.5-0.8b",
            name: "Qwen 3.5 0.8B",
            family: .qwen,
            manifest: .qwen35_0_8B,
            memoryBytes: 800_000_000,
            minimumSystemMemoryBytes: 4 * gigabyte,
            comfortableSystemMemoryBytes: 4 * gigabyte,
            computeClass: .light,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .fair, en: .good, ar: .basic),
            speed: 5,
            accuracy: 2,
            notes: "Lightest and fastest: about half a second per sentence on an M1. Reliable for punctuation, capitals and English fillers; often keeps Indonesian fillers like “anu”, and may drop a word in Arabic. Also runs on Intel Macs.",
            sourceURL: URL(string: "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF")!,
            license: "Apache 2.0 (Qwen 3.5, Unsloth GGUF)"
        ),
        LocalModel(
            id: "cleanup-qwen3.5-2b",
            name: "Qwen 3.5 2B",
            family: .qwen,
            manifest: .qwen35_2B,
            memoryBytes: 1_600_000_000,
            minimumSystemMemoryBytes: 8 * gigabyte,
            comfortableSystemMemoryBytes: 8 * gigabyte,
            computeClass: .medium,
            languageSummary: languageSummary,
            highlightedLanguages: languages(id: .good, en: .good, ar: .fair),
            speed: 4,
            accuracy: 4,
            notes: "The larger sibling of 0.8B, for fewer missed fillers and slips, especially in Indonesian and Arabic. Roughly twice as slow, still well inside the few-second limit on Apple Silicon.",
            sourceURL: URL(string: "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF")!,
            license: "Apache 2.0 (Qwen 3.5, Unsloth GGUF)"
        )
    ]

    public static func model(id: String) -> LocalModel? {
        all.first { $0.id == id }
    }
}

extension LocalModelManifest {
    /// unsloth/Qwen3.5-0.8B-GGUF, Q4_K_M, pinned. Size and SHA-256 as Hugging
    /// Face publishes them for that revision.
    static let qwen35_0_8B = LocalModelManifest(files: [
        LocalModelFile(
            repo: "unsloth/Qwen3.5-0.8B-GGUF",
            revision: "6ab461498e2023f6e3c1baea90a8f0fe38ab64d0",
            remotePath: "Qwen3.5-0.8B-Q4_K_M.gguf",
            localPath: CleanupModelCatalog.modelFileName,
            size: 532_517_120,
            checksum: .sha256("bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517")
        )
    ])

    /// unsloth/Qwen3.5-2B-GGUF, Q4_K_M, pinned.
    static let qwen35_2B = LocalModelManifest(files: [
        LocalModelFile(
            repo: "unsloth/Qwen3.5-2B-GGUF",
            revision: "f6d5376be1edb4d416d56da11e5397a961aca8ae",
            remotePath: "Qwen3.5-2B-Q4_K_M.gguf",
            localPath: CleanupModelCatalog.modelFileName,
            size: 1_280_835_840,
            checksum: .sha256("aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223")
        )
    ])
}
