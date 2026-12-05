import XCTest
@testable import TypesterCore

final class LocalModelInstallerTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = makeTemporaryDirectory("alir-installer")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func installer(_ transport: MockModelTransport, attempts: Int = 3) -> LocalModelInstaller {
        LocalModelInstaller(transport: transport, maxAttemptsPerFile: attempts, retryDelay: { _ in })
    }

    private var staging: URL { root.appendingPathComponent(".partial/fake") }
    private var destination: URL { root.appendingPathComponent("fake") }

    func testInstallsVerifiesAndReportsProgress() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        let recorder = ProgressRecorder()

        try await installer(transport).install(
            manifest: fixture.model.manifest,
            stagingDirectory: staging,
            destination: destination,
            metadata: Data("{}".utf8),
            progress: recorder.record
        )

        // Every file is in place with its bytes, plus the marker; staging is gone.
        for file in fixture.model.manifest.files {
            let data = try Data(contentsOf: destination.appendingPathComponent(file.localPath))
            XCTAssertEqual(data, fixture.contents[file.remotePath])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(LocalModelInstaller.metadataFileName).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent(LocalModelInstaller.ledgerFileName).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))

        // Progress only moves forward, verifies each file, and ends at 100 %.
        let values = recorder.all
        XCTAssertEqual(values.first?.completedBytes, 0)
        XCTAssertEqual(values.last?.fraction, 1)
        XCTAssertEqual(values.filter(\.isVerifying).count, fixture.model.manifest.files.count)
        let completed = values.map(\.completedBytes)
        XCTAssertEqual(completed, completed.sorted())
        XCTAssertTrue(values.allSatisfy { $0.totalBytes == fixture.model.downloadBytes })
    }

    func testCorruptFileIsRetriedThenSucceeds() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        let target = fixture.model.manifest.files[1].remotePath
        transport.script(target, .corrupt)

        try await installer(transport).install(
            manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
            metadata: Data(), progress: { _ in }
        )
        XCTAssertEqual(transport.requestedPaths().filter { $0 == target }.count, 2)
    }

    func testChecksumMismatchFailsAfterMaxAttemptsAndKeepsVerifiedFiles() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        let target = fixture.model.manifest.files[2].remotePath
        transport.script(target, .corrupt, .corrupt, .corrupt)

        do {
            try await installer(transport, attempts: 3).install(
                manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
                metadata: Data(), progress: { _ in }
            )
            XCTFail("expected a checksum failure")
        } catch let error as LocalModelDownloadError {
            XCTAssertEqual(error, .checksumMismatch(file: fixture.model.manifest.files[2].localPath))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        // The first two files are verified in the ledger and are not fetched again.
        let verified = fixture.model.manifest.files[0].size + fixture.model.manifest.files[1].size
        let inst = installer(transport)
        XCTAssertEqual(inst.verifiedBytes(manifest: fixture.model.manifest, stagingDirectory: staging), verified)

        let before = transport.requestCount
        try await inst.install(
            manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
            metadata: Data(), progress: { _ in }
        )
        XCTAssertEqual(Array(transport.requestedPaths()[before...]), [target])
    }

    func testInterruptedDownloadResumesWithResumeData() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        let target = fixture.model.manifest.files[0].remotePath
        transport.script(target, .interrupt)

        try await installer(transport).install(
            manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
            metadata: Data(), progress: { _ in }
        )
        XCTAssertEqual(transport.resumeData(forRequest: 0), nil)
        XCTAssertEqual(transport.resumeData(forRequest: 1), Data("resume:\(target)".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    func testPermanentHTTPErrorIsNotRetried() async {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        transport.script(fixture.model.manifest.files[0].remotePath, .httpStatus(404))
        var resume: LocalModelResumePoint? = LocalModelResumePoint(localPath: "x", data: Data())

        do {
            try await installer(transport).install(
                manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
                metadata: Data(), onResumePoint: { resume = $0 }, progress: { _ in }
            )
            XCTFail("expected HTTP 404")
        } catch {
            XCTAssertEqual(error as? LocalModelDownloadError, .httpStatus(404))
        }
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertNil(resume)
    }

    func testCancelStopsAndHandsBackAResumePoint() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        let target = fixture.model.manifest.files[1].remotePath
        transport.script(target, .hangUntilCancelled)
        let inst = installer(transport)
        let resumeBox = ResumeBox()

        let task = Task {
            try await inst.install(
                manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
                metadata: Data(), onResumePoint: { resumeBox.value = $0 }, progress: { _ in }
            )
        }
        while transport.requestCount < 2 { try await Task.sleep(nanoseconds: 2_000_000) }
        task.cancel()

        do {
            try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(resumeBox.value, LocalModelResumePoint(localPath: fixture.model.manifest.files[1].localPath, data: Data("resume:\(target)".utf8)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        // Resuming sends the resume data for the interrupted file only.
        let before = transport.requestCount
        try await inst.install(
            manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
            metadata: Data(), resumePoint: resumeBox.value, progress: { _ in }
        )
        let paths = Array(transport.requestedPaths()[before...])
        XCTAssertEqual(paths, [target, fixture.model.manifest.files[2].remotePath])
        XCTAssertEqual(transport.resumeData(forRequest: before), Data("resume:\(target)".utf8))
    }

    func testReinstallReplacesAnExistingDestination() async throws {
        let fixture = FakeModelFixture.make()
        let transport = MockModelTransport(fixtures: [fixture])
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: destination.appendingPathComponent("stale.bin"))

        try await installer(transport).install(
            manifest: fixture.model.manifest, stagingDirectory: staging, destination: destination,
            metadata: Data(), progress: { _ in }
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("stale.bin").path))
    }
}

private final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LocalModelResumePoint?

    var value: LocalModelResumePoint? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
