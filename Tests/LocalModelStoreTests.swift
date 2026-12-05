import XCTest
@testable import TypesterCore

@MainActor
final class LocalModelStoreTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    /// One fixed suite, cleared around each test: macOS keeps an (empty)
    /// plist per suite name, so a fresh name per test litters Preferences.
    private let suiteName = "alir-store-tests"
    private let small = FakeModelFixture.make(id: "fake-small", accuracy: 2)
    private let large = FakeModelFixture.make(id: "fake-large", accuracy: 4)

    override func setUp() async throws {
        root = makeTemporaryDirectory("alir-store")
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeStore(_ transport: MockModelTransport, freeDisk: Int64? = 100 << 30) -> LocalModelStore {
        LocalModelStore(
            modelsDirectory: root,
            transport: transport,
            defaults: defaults,
            catalog: [small.model, large.model],
            retryDelay: { _ in },
            hardware: HardwareProfile(chip: .appleSilicon, memoryBytes: 16 << 30, freeDiskBytes: freeDisk)
        )
    }

    private func install(_ store: LocalModelStore, _ id: String) async {
        guard let task = store.install(id) else { return XCTFail("install did not start for \(id)") }
        await task.value
    }

    func testFreshStoreHasNothingInstalled() {
        let store = makeStore(MockModelTransport(fixtures: [small, large]))
        XCTAssertEqual(store.state(for: small.model.id), .notInstalled)
        XCTAssertNil(store.activeModelID)
        XCTAssertNil(store.activeModelFolder)
    }

    func testInstallMakesFirstModelActiveAndReportsSizeOnDisk() async {
        let store = makeStore(MockModelTransport(fixtures: [small, large]))
        await install(store, small.model.id)

        guard case .installed(let size) = store.state(for: small.model.id) else {
            return XCTFail("expected installed, got \(store.state(for: small.model.id))")
        }
        XCTAssertGreaterThan(size, 0)
        XCTAssertEqual(store.activeModelID, small.model.id)
        XCTAssertEqual(store.activeModelFolder, root.appendingPathComponent(small.model.id, isDirectory: true))
        XCTAssertEqual(defaults.string(forKey: "localActiveModelID"), small.model.id)

        // A second install does not steal "active".
        await install(store, large.model.id)
        XCTAssertEqual(store.activeModelID, small.model.id)
        store.setActive(large.model.id)
        XCTAssertEqual(store.activeModelID, large.model.id)
    }

    func testCleanupStoreKeepsItsOwnActiveModel() async {
        let transport = MockModelTransport(fixtures: [small, large])
        let speech = makeStore(transport)
        await install(speech, small.model.id)

        let cleanupRoot = root.appendingPathComponent("cleanup", isDirectory: true)
        let cleanup = LocalModelStore(
            modelsDirectory: cleanupRoot,
            transport: transport,
            defaults: defaults,
            catalog: [large.model],
            retryDelay: { _ in },
            hardware: HardwareProfile(chip: .appleSilicon, memoryBytes: 16 << 30, freeDiskBytes: 100 << 30),
            activeModelKey: "cleanupActiveModelID"
        )
        XCTAssertNil(cleanup.activeModelID, "the speech model must not leak into the cleanup store")
        guard let task = cleanup.install(large.model.id) else { return XCTFail("install did not start") }
        await task.value
        XCTAssertEqual(cleanup.activeModelID, large.model.id)
        XCTAssertEqual(defaults.string(forKey: "cleanupActiveModelID"), large.model.id)
        XCTAssertEqual(defaults.string(forKey: "localActiveModelID"), small.model.id)
        XCTAssertEqual(cleanup.activeModelFolder, cleanupRoot.appendingPathComponent(large.model.id, isDirectory: true))
    }

    func testStateSurvivesRelaunch() async {
        let transport = MockModelTransport(fixtures: [small, large])
        let store = makeStore(transport)
        await install(store, small.model.id)

        let relaunched = makeStore(transport)
        XCTAssertTrue(relaunched.state(for: small.model.id).isInstalled)
        XCTAssertEqual(relaunched.activeModelID, small.model.id)
    }

    func testDeletingTheActiveModelFallsBackWithoutCrashing() async {
        let store = makeStore(MockModelTransport(fixtures: [small, large]))
        await install(store, small.model.id)
        await install(store, large.model.id)
        store.setActive(large.model.id)
        let largeFolder = store.installedFolder(for: large.model.id)

        let removed = expectation(forNotification: .localModelsChanged, object: store) { note in
            (note.userInfo?["removedFolder"] as? URL) == largeFolder
        }
        store.delete(large.model.id)
        await fulfillment(of: [removed], timeout: 1)

        XCTAssertEqual(store.state(for: large.model.id), .notInstalled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: largeFolder.path))
        XCTAssertEqual(store.activeModelID, small.model.id, "falls back to the other installed model")
        XCTAssertEqual(store.activeModelFolder, store.installedFolder(for: small.model.id))

        // Deleting the last one leaves nothing active, and readers see nil.
        store.delete(small.model.id)
        XCTAssertNil(store.activeModelID)
        XCTAssertNil(store.activeModelFolder)
        XCTAssertNil(defaults.string(forKey: "localActiveModelID"))
        XCTAssertTrue(store.installedModels.isEmpty)

        // Deleting again, or something never installed, is harmless.
        store.delete(small.model.id)
        store.delete("does-not-exist")
    }

    func testClientWithDeletedModelReportsMissingModel() async {
        let store = makeStore(MockModelTransport(fixtures: [small, large]))
        await install(store, small.model.id)
        store.delete(small.model.id)

        let errorReceived = expectation(description: "error")
        let client = LocalWhisperClient(
            engine: FailingEngine(),
            modelFolder: { store.activeModelFolder },
            languageHints: { [] },
            promptTerms: { [] }
        )
        client.onError = { message in
            XCTAssertEqual(message, LocalTranscriptionError.noModelInstalled.localizedDescription)
            errorReceived.fulfill()
        }
        client.connect()
        await fulfillment(of: [errorReceived], timeout: 1)
        XCTAssertFalse(client.isConnected)
    }

    func testCancelPausesAndResumeFinishes() async throws {
        let transport = MockModelTransport(fixtures: [small])
        let hanging = small.model.manifest.files[1].remotePath
        transport.script(hanging, .hangUntilCancelled)
        let store = makeStore(transport)

        guard let task = store.install(small.model.id) else { return XCTFail("did not start") }
        XCTAssertTrue(store.state(for: small.model.id).isDownloading)
        XCTAssertNil(store.install(small.model.id), "a second install while running is ignored")
        while transport.requestCount < 2 { try await Task.sleep(nanoseconds: 2_000_000) }
        store.cancel(small.model.id)
        await task.value

        guard case .paused(let progress) = store.state(for: small.model.id) else {
            return XCTFail("expected paused, got \(store.state(for: small.model.id))")
        }
        XCTAssertEqual(progress.completedBytes, small.model.manifest.files[0].size)
        XCTAssertNil(store.activeModelID)

        await install(store, small.model.id)
        XCTAssertTrue(store.state(for: small.model.id).isInstalled)
        XCTAssertEqual(transport.resumeData(forRequest: 2), Data("resume:\(hanging)".utf8))
    }

    func testDiscardPartialStartsOver() async throws {
        let transport = MockModelTransport(fixtures: [small])
        transport.script(small.model.manifest.files[1].remotePath, .hangUntilCancelled)
        let store = makeStore(transport)

        guard let task = store.install(small.model.id) else { return XCTFail("did not start") }
        while transport.requestCount < 2 { try await Task.sleep(nanoseconds: 2_000_000) }
        store.cancel(small.model.id)
        await task.value

        store.discardPartial(small.model.id)
        XCTAssertEqual(store.state(for: small.model.id), .notInstalled)

        let before = transport.requestCount
        await install(store, small.model.id)
        XCTAssertEqual(transport.requestCount - before, small.model.manifest.files.count, "every file fetched again")
    }

    func testDeleteDuringDownloadLeavesNothingBehind() async throws {
        let transport = MockModelTransport(fixtures: [small])
        transport.script(small.model.manifest.files[1].remotePath, .hangUntilCancelled)
        let store = makeStore(transport)

        guard let task = store.install(small.model.id) else { return XCTFail("did not start") }
        while transport.requestCount < 2 { try await Task.sleep(nanoseconds: 2_000_000) }
        store.delete(small.model.id)
        await task.value

        XCTAssertEqual(store.state(for: small.model.id), .notInstalled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.installedFolder(for: small.model.id).path))
        XCTAssertNil(store.activeModelID)
    }

    func testFailureIsReportedAndRetryable() async {
        let transport = MockModelTransport(fixtures: [small])
        transport.script(small.model.manifest.files[0].remotePath, .httpStatus(403))
        let store = makeStore(transport)

        await install(store, small.model.id)
        guard case .failed(let message, _) = store.state(for: small.model.id) else {
            return XCTFail("expected failed, got \(store.state(for: small.model.id))")
        }
        XCTAssertTrue(message.contains("403"))

        await install(store, small.model.id)
        XCTAssertTrue(store.state(for: small.model.id).isInstalled)
    }

    func testRefusesToStartWithoutDiskSpace() {
        let store = makeStore(MockModelTransport(fixtures: [small]), freeDisk: 1024)
        XCTAssertNil(store.install(small.model.id))
        guard case .failed(let message, _) = store.state(for: small.model.id) else {
            return XCTFail("expected failed")
        }
        XCTAssertTrue(message.contains("disk space"))
    }

    func testIncompleteFolderIsNotTreatedAsInstalled() async throws {
        let transport = MockModelTransport(fixtures: [small])
        let store = makeStore(transport)
        await install(store, small.model.id)
        let file = store.installedFolder(for: small.model.id).appendingPathComponent(small.model.manifest.files[2].localPath)
        try FileManager.default.removeItem(at: file)

        store.refresh()
        XCTAssertFalse(store.state(for: small.model.id).isInstalled)
        XCTAssertNil(store.activeModelID)
    }
}

private final class FailingEngine: LocalTranscriptionEngine, @unchecked Sendable {
    func transcribe(samples: [Float], language: String?, prompt: String?, modelFolder: URL) async throws -> String {
        throw LocalTranscriptionError.engine("should not be called")
    }

    func prepare(modelFolder: URL) async {}
}
