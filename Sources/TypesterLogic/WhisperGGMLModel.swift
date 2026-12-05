import Foundation
import CryptoKit

/// What the header of a whisper.cpp `ggml-*.bin` model says about it.
///
/// The format is ggml's legacy one, not GGUF: the magic `ggml` as a
/// little-endian `UInt32`, then eleven `Int32` hyper-parameters in the order
/// whisper.cpp's `whisper_model_load` reads them. Reading only the 48-byte
/// header is enough to tell a Whisper model from anything else with a `.bin`
/// extension (including whisper.cpp's own Silero VAD model, which shares the
/// magic) without loading hundreds of megabytes.
public struct WhisperGGMLModelInfo: Codable, Equatable, Sendable {
    public static let magic: UInt32 = 0x6767_6d6c // "ggml"
    public static let headerSize = 4 + 11 * 4

    public enum Size: String, Codable, Sendable {
        case tiny, base, small, medium, large, largeV3, largeV3Turbo

        public var displayName: String {
            switch self {
            case .tiny: return "Tiny"
            case .base: return "Base"
            case .small: return "Small"
            case .medium: return "Medium"
            case .large: return "Large"
            case .largeV3: return "Large v3"
            case .largeV3Turbo: return "Large v3 Turbo"
            }
        }
    }

    public let size: Size
    /// English-only (`.en`) models have one token fewer and no language tokens.
    public let isMultilingual: Bool
    /// ggml file type with the quantization version removed (`GGML_FTYPE_*`).
    public let fileType: Int32
    public let audioLayers: Int32
    public let textLayers: Int32
    public let melBands: Int32

    /// "F16", "Q5_1", …, or nil for a type this list does not know.
    public var quantization: String? {
        switch fileType {
        case 0: return "F32"
        case 1: return "F16"
        case 2: return "Q4_0"
        case 3: return "Q4_1"
        case 7: return "Q8_0"
        case 8: return "Q5_0"
        case 9: return "Q5_1"
        case 10: return "Q2_K"
        case 11: return "Q3_K"
        case 12: return "Q4_K"
        case 13: return "Q5_K"
        case 14: return "Q6_K"
        case 24: return "BF16"
        default: return nil
        }
    }

    /// "Whisper Small", "Whisper Base (English)", …
    public var displayName: String {
        "Whisper \(size.displayName)" + (isMultilingual ? "" : " (English)")
    }

    /// "Q5_1 · multilingual"
    public var detail: String {
        [quantization, isMultilingual ? "multilingual" : "English only"]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    public enum ReadError: Error, LocalizedError, Equatable {
        case unreadable(String)
        case tooShort
        case gguf
        case notGGML
        case notWhisper

        public var errorDescription: String? {
            switch self {
            case .unreadable(let reason):
                return "The file could not be read (\(reason))."
            case .tooShort:
                return "The file is too small to be a Whisper model."
            case .gguf:
                return "This is a GGUF file, the format llama.cpp uses for language models. Whisper models for whisper.cpp are ggml .bin files, such as ggml-small.bin."
            case .notGGML:
                return "This is not a whisper.cpp model. Choose a ggml .bin file, such as ggml-small.bin or ggml-small-q5_1.bin."
            case .notWhisper:
                return "This ggml file is not a Whisper speech model (it may be a voice-activity or other model)."
            }
        }
    }

    /// Reads and checks the header of the file at `url`.
    public static func read(from url: URL) throws -> WhisperGGMLModelInfo {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ReadError.unreadable(error.localizedDescription)
        }
        defer { try? handle.close() }
        let data: Data
        do {
            data = try handle.read(upToCount: headerSize) ?? Data()
        } catch {
            throw ReadError.unreadable(error.localizedDescription)
        }
        return try parse(header: data)
    }

    /// Checks a header the way whisper.cpp's loader would, plus the fixed
    /// context sizes every released Whisper model has.
    public static func parse(header data: Data) throws -> WhisperGGMLModelInfo {
        if data.count >= 4, data.prefix(4) == Data("GGUF".utf8) {
            throw ReadError.gguf
        }
        if data.count >= 4, word(data, 0) != magic {
            throw ReadError.notGGML
        }
        guard data.count >= headerSize else { throw ReadError.tooShort }

        func field(_ index: Int) -> Int32 { Int32(bitPattern: word(data, 4 + index * 4)) }
        let vocab = field(0)
        let audioContext = field(1)
        let audioLayers = field(4)
        let textContext = field(5)
        let textLayers = field(8)
        let mels = field(9)
        let fileType = field(10) % 1000 // GGML_QNT_VERSION_FACTOR

        guard (51_864...51_866).contains(vocab),
              audioContext == 1500,
              textContext == 448,
              mels == 80 || mels == 128,
              textLayers > 0, textLayers <= audioLayers,
              fileType >= 0
        else { throw ReadError.notWhisper }

        let size: Size
        switch audioLayers {
        case 4: size = .tiny
        case 6: size = .base
        case 12: size = .small
        case 24: size = .medium
        case 32 where mels == 128: size = textLayers <= 4 ? .largeV3Turbo : .largeV3
        case 32: size = .large
        default: throw ReadError.notWhisper
        }

        return WhisperGGMLModelInfo(
            size: size,
            isMultilingual: vocab >= 51_865,
            fileType: fileType,
            audioLayers: audioLayers,
            textLayers: textLayers,
            melBands: mels
        )
    }

    private static func word(_ data: Data, _ offset: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
    }
}

/// A whisper.cpp model file the user already had, used where it is: Alir
/// keeps only its path and never copies, moves or deletes it.
public struct LocalExternalModel: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let path: String
    public let info: WhisperGGMLModelInfo
    public let addedAt: Date

    public static let idPrefix = "file-"

    public init(fileURL: URL, info: WhisperGGMLModelInfo, addedAt: Date = Date()) {
        let path = fileURL.standardizedFileURL.path
        self.id = Self.id(forPath: path)
        self.path = path
        self.info = info
        self.addedAt = addedAt
    }

    /// Stable for a path, so adding the same file twice finds the first entry.
    public static func id(forPath path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return idPrefix + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func isExternalID(_ id: String) -> Bool {
        id.hasPrefix(idPrefix)
    }

    public var fileURL: URL { URL(fileURLWithPath: path, isDirectory: false) }
    public var fileName: String { fileURL.lastPathComponent }
    public var displayName: String { info.displayName }

    /// The folder shown in the UI, with the home folder written as `~`.
    public var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// Finds whisper.cpp models in the folders whisper.cpp and the tools built on
/// it usually download to, so Settings can offer them without a file dialog.
///
/// Looks only one level deep and only in folders macOS does not guard with a
/// privacy prompt (no Downloads, Documents or Desktop).
public enum LocalExternalModelScanner {
    public struct Candidate: Equatable, Identifiable, Sendable {
        public let url: URL
        public let info: WhisperGGMLModelInfo
        public let sizeBytes: Int64

        public var id: String { url.path }
    }

    /// Folders under the home folder that commonly hold `ggml-*.bin` models.
    public static let relativeFolders = [
        "whisper-models",
        "models",
        "whisper.cpp/models",
        ".cache/whisper.cpp",
        ".cache/hyperframes/whisper/models",
    ]

    public static func defaultFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        relativeFolders.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    /// Every readable Whisper ggml model in `folders`, folder by folder.
    public static func scan(folders: [URL], fileManager: FileManager = .default) -> [Candidate] {
        var seen = Set<String>()
        var found: [Candidate] = []
        for folder in folders {
            guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names.sorted() where name.lowercased().hasSuffix(".bin") {
                let url = folder.appendingPathComponent(name, isDirectory: false).standardizedFileURL
                guard seen.insert(url.resolvingSymlinksInPath().path).inserted,
                      let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                      attributes[.type] as? FileAttributeType != .typeDirectory,
                      let info = try? WhisperGGMLModelInfo.read(from: url)
                else { continue }
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                found.append(Candidate(url: url, info: info, sizeBytes: size))
            }
        }
        return found
    }
}
