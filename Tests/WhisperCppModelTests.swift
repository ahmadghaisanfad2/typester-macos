import XCTest
@testable import TypesterCore

/// A whisper.cpp ggml header with the hyper-parameters of a real model.
func whisperGGMLHeader(
    vocab: Int32 = 51_865,
    audioLayers: Int32 = 12,
    textLayers: Int32 = 12,
    mels: Int32 = 80,
    fileType: Int32 = 1009,
    audioContext: Int32 = 1500,
    textContext: Int32 = 448,
    magic: UInt32 = WhisperGGMLModelInfo.magic
) -> Data {
    var data = Data()
    func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    append(magic)
    let state: Int32 = 768
    let heads: Int32 = 12
    for value in [vocab, audioContext, state, heads, audioLayers, textContext, state, heads, textLayers, mels, fileType] {
        append(UInt32(bitPattern: value))
    }
    return data
}

/// Writes a fake model: a valid header followed by padding.
@discardableResult
func writeFakeWhisperModel(at url: URL, header: Data = whisperGGMLHeader(), padding: Int = 1024) throws -> URL {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (header + Data(repeating: 0, count: padding)).write(to: url)
    return url
}

final class WhisperGGMLModelInfoTests: XCTestCase {
    func testReadsSmallQuantizedMultilingualModel() throws {
        let info = try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader())
        XCTAssertEqual(info.size, .small)
        XCTAssertTrue(info.isMultilingual)
        XCTAssertEqual(info.fileType, 9)
        XCTAssertEqual(info.quantization, "Q5_1")
        XCTAssertEqual(info.displayName, "Whisper Small")
        XCTAssertEqual(info.detail, "Q5_1 · multilingual")
    }

    func testTellsModelSizesApart() throws {
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(audioLayers: 4, textLayers: 4)).size, .tiny)
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(audioLayers: 6, textLayers: 6)).size, .base)
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(audioLayers: 24, textLayers: 24)).size, .medium)
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(audioLayers: 32, textLayers: 32)).size, .large)
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(vocab: 51_866, audioLayers: 32, textLayers: 32, mels: 128)).size, .largeV3)
        XCTAssertEqual(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(vocab: 51_866, audioLayers: 32, textLayers: 4, mels: 128)).size, .largeV3Turbo)
    }

    func testEnglishOnlyModel() throws {
        let info = try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(vocab: 51_864, audioLayers: 6, textLayers: 6, fileType: 1))
        XCTAssertFalse(info.isMultilingual)
        XCTAssertEqual(info.displayName, "Whisper Base (English)")
        XCTAssertEqual(info.detail, "F16 · English only")
    }

    func testRejectsGGUFWithAHelpfulMessage() {
        let gguf = Data("GGUF".utf8) + Data(repeating: 3, count: 60)
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: gguf)) { error in
            XCTAssertEqual(error as? WhisperGGMLModelInfo.ReadError, .gguf)
            XCTAssertTrue(error.localizedDescription.contains("GGUF"))
        }
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(magic: 0x1234_5678))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .notGGML)
        }
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader().prefix(20))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .tooShort)
        }
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: Data("hello, not a model at all — just text".utf8).prefix(20))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .notGGML)
        }
    }

    func testRejectsGGMLFilesThatAreNotWhisperSpeechModels() {
        // Same magic, other hyper-parameters (e.g. whisper.cpp's Silero VAD).
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(vocab: 4, audioContext: 64))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .notWhisper)
        }
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(audioLayers: 7, textLayers: 7))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .notWhisper)
        }
        XCTAssertThrowsError(try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader(mels: 64))) {
            XCTAssertEqual($0 as? WhisperGGMLModelInfo.ReadError, .notWhisper)
        }
    }

    func testReadsFromFileAndReportsUnreadableFiles() throws {
        let root = makeTemporaryDirectory("alir-ggml")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try writeFakeWhisperModel(at: root.appendingPathComponent("ggml-small-q5_1.bin"))
        XCTAssertEqual(try WhisperGGMLModelInfo.read(from: url).size, .small)

        XCTAssertThrowsError(try WhisperGGMLModelInfo.read(from: root.appendingPathComponent("missing.bin"))) { error in
            guard case .unreadable = error as? WhisperGGMLModelInfo.ReadError else {
                return XCTFail("expected unreadable, got \(error)")
            }
        }
    }

    func testExternalModelIDIsStablePerPath() throws {
        let info = try WhisperGGMLModelInfo.parse(header: whisperGGMLHeader())
        let a = LocalExternalModel(fileURL: URL(fileURLWithPath: "/tmp/models/../models/ggml-small.bin"), info: info)
        let b = LocalExternalModel(fileURL: URL(fileURLWithPath: "/tmp/models/ggml-small.bin"), info: info)
        let c = LocalExternalModel(fileURL: URL(fileURLWithPath: "/tmp/models/ggml-base.bin"), info: info)
        XCTAssertEqual(a.id, b.id)
        XCTAssertNotEqual(a.id, c.id)
        XCTAssertTrue(LocalExternalModel.isExternalID(a.id))
        XCTAssertFalse(LocalExternalModel.isExternalID("openai_whisper-small"))
        XCTAssertEqual(a.path, "/tmp/models/ggml-small.bin")
    }
}

final class WhisperCppTextTests: XCTestCase {
    func testJoinsSegmentsAndDropsNonSpeechAnnotations() {
        XCTAssertEqual(WhisperCppText.join([" Hello there.", " [BLANK_AUDIO]", " How are you?"]), "Hello there. How are you?")
        XCTAssertEqual(WhisperCppText.join([" [MUSIC]", "  "]), "")
        // Bracketed words the speaker said stay.
        XCTAssertEqual(WhisperCppText.join([" Press [Enter] now."]), "Press [Enter] now.")
        XCTAssertEqual(WhisperCppText.join([" [OK]"]), "")
        XCTAssertEqual(WhisperCppText.join([" [ok]"]), "[ok]")
    }
}

final class LocalExternalModelScannerTests: XCTestCase {
    func testFindsWhisperModelsInTheGivenFoldersOnly() throws {
        let root = makeTemporaryDirectory("alir-scan")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("whisper-models", isDirectory: true)
        let second = root.appendingPathComponent(".cache/hyperframes/whisper/models", isDirectory: true)
        try writeFakeWhisperModel(at: first.appendingPathComponent("ggml-small-q5_1.bin"))
        try writeFakeWhisperModel(at: second.appendingPathComponent("ggml-small.bin"), header: whisperGGMLHeader(fileType: 1))
        try writeFakeWhisperModel(at: second.appendingPathComponent("ggml-silero-vad.bin"), header: whisperGGMLHeader(vocab: 4, audioContext: 64))
        try Data("not a model".utf8).write(to: first.appendingPathComponent("notes.bin"))
        try FileManager.default.createDirectory(at: first.appendingPathComponent("folder.bin"), withIntermediateDirectories: true)
        try writeFakeWhisperModel(at: first.appendingPathComponent("nested/ggml-base.bin"))

        let found = LocalExternalModelScanner.scan(folders: [first, second, root.appendingPathComponent("missing")])
        XCTAssertEqual(found.map { $0.url.lastPathComponent }, ["ggml-small-q5_1.bin", "ggml-small.bin"])
        XCTAssertEqual(found.map(\.info.quantization), ["Q5_1", "F16"])
        XCTAssertTrue(found.allSatisfy { $0.sizeBytes > 0 })
    }

    func testDefaultFoldersStayOutOfPrivacyProtectedFolders() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let paths = LocalExternalModelScanner.defaultFolders(home: home).map(\.path)
        XCTAssertTrue(paths.contains("/Users/someone/whisper-models"))
        XCTAssertTrue(paths.contains("/Users/someone/.cache/hyperframes/whisper/models"))
        for protected in ["Downloads", "Documents", "Desktop"] {
            XCTAssertFalse(paths.contains { $0.hasPrefix("/Users/someone/\(protected)") }, protected)
        }
    }
}

@MainActor
final class LocalModelStoreExternalModelTests: XCTestCase {
    private var root: URL!
    private var userFiles: URL!
    private var defaults: UserDefaults!
    private let suiteName = "alir-store-external-tests"
    private let catalogModel = FakeModelFixture.make(id: "fake-small", accuracy: 2)

    override func setUp() async throws {
        root = makeTemporaryDirectory("alir-store-external")
        userFiles = makeTemporaryDirectory("alir-user-models")
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: userFiles)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore(externalModelsKey: String? = "localExternalModels") -> LocalModelStore {
        LocalModelStore(
            modelsDirectory: root,
            transport: MockModelTransport(fixtures: [catalogModel]),
            defaults: defaults,
            catalog: [catalogModel.model],
            retryDelay: { _ in },
            hardware: HardwareProfile(chip: .appleSilicon, memoryBytes: 16 << 30, freeDiskBytes: 100 << 30),
            externalModelsKey: externalModelsKey
        )
    }

    private func userModel(_ name: String = "ggml-small-q5_1.bin") throws -> URL {
        try writeFakeWhisperModel(at: userFiles.appendingPathComponent(name))
    }

    func testAddingAFileReferencesItInPlaceAndMakesItActive() throws {
        let store = makeStore()
        let file = try userModel()
        let model = try store.addExistingModel(at: file)

        XCTAssertEqual(store.externalModels, [model])
        XCTAssertEqual(model.path, file.standardizedFileURL.path)
        XCTAssertTrue(store.state(for: model.id).isInstalled)
        XCTAssertEqual(store.activeModelID, model.id)
        XCTAssertEqual(store.activeModelFolder, model.fileURL)
        XCTAssertEqual(store.activeModelName, "Whisper Small")
        XCTAssertNil(store.activeModel)
        XCTAssertEqual(store.activeExternalModel, model)
        // Nothing was copied into the models folder.
        let copied = (try? FileManager.default.contentsOfDirectory(atPath: root.path))?.filter { !$0.hasPrefix(".") } ?? []
        XCTAssertEqual(copied, [])
    }

    func testAddedModelsSurviveARelaunch() throws {
        let model = try makeStore().addExistingModel(at: try userModel())
        let relaunched = makeStore()
        XCTAssertEqual(relaunched.externalModels.map(\.id), [model.id])
        XCTAssertEqual(relaunched.activeModelID, model.id)
        XCTAssertEqual(relaunched.activeModelFolder, model.fileURL)
    }

    func testAddingTheSameFileTwiceKeepsOneEntry() throws {
        let store = makeStore()
        let file = try userModel()
        let first = try store.addExistingModel(at: file)
        let second = try store.addExistingModel(at: file)
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(store.externalModels.count, 1)
    }

    func testInvalidFilesAreRejected() throws {
        let store = makeStore()
        let text = userFiles.appendingPathComponent("readme.bin")
        try Data("not a model, just some text in a file".utf8).write(to: text)
        XCTAssertThrowsError(try store.addExistingModel(at: text))
        XCTAssertThrowsError(try store.addExistingModel(at: userFiles))
        XCTAssertThrowsError(try store.addExistingModel(at: userFiles.appendingPathComponent("missing.bin")))
        XCTAssertEqual(store.externalModels, [])
        XCTAssertNil(store.activeModelID)
    }

    func testRemovingForgetsTheModelButLeavesTheFile() throws {
        let store = makeStore()
        let file = try userModel()
        let model = try store.addExistingModel(at: file)

        let removed = expectation(forNotification: .localModelsChanged, object: store) { note in
            (note.userInfo?["removedFolder"] as? URL) == model.fileURL
        }
        store.removeExternalModel(model.id)
        wait(for: [removed], timeout: 1)

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.externalModels, [])
        XCTAssertNil(store.activeModelID)
        XCTAssertNil(store.activeModelFolder)
        XCTAssertEqual(makeStore().externalModels, [])
    }

    func testDeleteOnAnAddedModelNeverTouchesTheFile() throws {
        let store = makeStore()
        let file = try userModel()
        let model = try store.addExistingModel(at: file)
        store.delete(model.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.externalModels, [])
    }

    func testAMovedFileIsReportedAndStopsBeingActive() throws {
        let store = makeStore()
        let file = try userModel()
        let model = try store.addExistingModel(at: file)
        try FileManager.default.removeItem(at: file)

        store.refresh()
        guard case .failed(let message, _) = store.state(for: model.id) else {
            return XCTFail("expected failed, got \(store.state(for: model.id))")
        }
        XCTAssertTrue(message.contains("File not found"))
        XCTAssertNil(store.activeModelID)
        XCTAssertNil(store.activeModelFolder)
        XCTAssertEqual(store.externalModels.count, 1, "kept so the user can see what went missing")

        // Putting it back makes it usable again.
        try writeFakeWhisperModel(at: file)
        store.refresh()
        XCTAssertTrue(store.state(for: model.id).isInstalled)
        XCTAssertEqual(store.activeModelID, model.id)
    }

    func testCatalogAndAddedModelsShareOneActiveChoice() async throws {
        let store = makeStore()
        guard let task = store.install(catalogModel.model.id) else { return XCTFail("install did not start") }
        await task.value
        XCTAssertEqual(store.activeModelID, catalogModel.model.id)

        let model = try store.addExistingModel(at: try userModel())
        XCTAssertEqual(store.activeModelID, catalogModel.model.id, "adding does not take over a working model")

        store.setActive(model.id)
        XCTAssertEqual(store.activeModelFolder, model.fileURL)
        XCTAssertEqual(defaults.string(forKey: "localActiveModelID"), model.id)

        store.removeExternalModel(model.id)
        XCTAssertEqual(store.activeModelID, catalogModel.model.id)
        XCTAssertEqual(store.activeModelFolder, root.appendingPathComponent(catalogModel.model.id, isDirectory: true))
    }

    func testStoresWithoutExternalModelsRefuseThem() throws {
        let store = makeStore(externalModelsKey: nil)
        XCTAssertThrowsError(try store.addExistingModel(at: try userModel()))
        XCTAssertEqual(store.externalModels, [])
    }
}

final class LocalTranscriptionRouterTests: XCTestCase {
    func testFoldersGoToWhisperKitAndFilesToWhisperCpp() throws {
        let root = makeTemporaryDirectory("alir-router")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try writeFakeWhisperModel(at: root.appendingPathComponent("ggml-small.bin"))
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: root), .whisperKit)
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: URL(fileURLWithPath: root.path)), .whisperKit)
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: file), .whisperCpp)
        // Not on disk: the URL's own shape decides.
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: URL(fileURLWithPath: "/nope/model", isDirectory: true)), .whisperKit)
        XCTAssertEqual(LocalTranscriptionRouter.kind(for: URL(fileURLWithPath: "/nope/ggml.bin", isDirectory: false)), .whisperCpp)
    }

    func testRoutesAndReleasesTheEngineNoLongerInUse() async throws {
        let root = makeTemporaryDirectory("alir-router")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("openai_whisper-small", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try writeFakeWhisperModel(at: root.appendingPathComponent("ggml-small.bin"))
        let kit = FakeEngine(name: "kit")
        let cpp = FakeEngine(name: "cpp")
        let router = LocalTranscriptionRouter(whisperKit: kit, whisperCpp: cpp)

        let first = try await router.transcribe(samples: [0.1], language: "id", prompt: nil, modelFolder: folder)
        XCTAssertEqual(first, "kit")
        XCTAssertEqual(cpp.releases, 0)

        await router.prepare(modelFolder: file)
        XCTAssertEqual(kit.releases, 1)
        XCTAssertEqual(cpp.prepared, [file])
        let second = try await router.transcribe(samples: [0.1], language: nil, prompt: "Alir", modelFolder: file)
        XCTAssertEqual(second, "cpp")
        XCTAssertEqual(kit.releases, 1, "only released when the engine changes")

        _ = try await router.transcribe(samples: [0.1], language: nil, prompt: nil, modelFolder: folder)
        XCTAssertEqual(cpp.releases, 1)
    }

    func testBuildsWithoutWhisperCppSayWhy() async throws {
        let router = LocalTranscriptionRouter(whisperKit: FakeEngine(name: "kit"), whisperCpp: nil)
        do {
            _ = try await router.transcribe(samples: [0.1], language: nil, prompt: nil, modelFolder: URL(fileURLWithPath: "/nope/ggml.bin"))
            XCTFail("expected an error")
        } catch let error as LocalTranscriptionError {
            XCTAssertEqual(error, .engine(WhisperCppRuntime.unavailableMessage))
        }
    }
}

private final class FakeEngine: LocalTranscriptionEngine, @unchecked Sendable {
    let name: String
    private let lock = NSLock()
    private var _releases = 0
    private var _prepared: [URL] = []

    init(name: String) { self.name = name }

    var releases: Int { locked { _releases } }
    var prepared: [URL] { locked { _prepared } }

    func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String { name }
    func prepare(modelFolder: URL) async { locked { _prepared.append(modelFolder) } }
    func releaseModel() async { locked { _releases += 1 } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

#if TYPESTER_WHISPERCPP
final class WhisperCppEngineTests: XCTestCase {
    func testMissingAndInvalidFilesFailBeforeWhisperCppLoadsAnything() async throws {
        let root = makeTemporaryDirectory("alir-whispercpp")
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = WhisperCppEngine()

        do {
            _ = try await engine.transcribe(samples: [0.1], language: nil, prompt: nil, modelFolder: root.appendingPathComponent("missing.bin"))
            XCTFail("expected an error")
        } catch let error as LocalTranscriptionError {
            XCTAssertEqual(error, .noModelInstalled)
        }

        let text = root.appendingPathComponent("not-a-model.bin")
        try Data("plain text, not a whisper model at all".utf8).write(to: text)
        do {
            _ = try await engine.transcribe(samples: [0.1], language: nil, prompt: nil, modelFolder: text)
            XCTFail("expected an error")
        } catch let error as LocalTranscriptionError {
            guard case .engine = error else { return XCTFail("expected engine error, got \(error)") }
        }

        do {
            _ = try await engine.transcribe(samples: [], language: nil, prompt: nil, modelFolder: text)
            XCTFail("expected an error")
        } catch let error as LocalTranscriptionError {
            XCTAssertEqual(error, .emptyAudio)
        }
    }

    func testRuntimeIsAvailableInThisBuild() {
        XCTAssertTrue(WhisperCppRuntime.isAvailable)
    }
}
#endif
