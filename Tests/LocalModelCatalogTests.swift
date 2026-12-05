import XCTest
@testable import TypesterCore

final class LocalModelCatalogTests: XCTestCase {
    func testIDsAreUniqueAndLookupWorks() {
        let ids = LocalModelCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for model in LocalModelCatalog.all {
            XCTAssertEqual(LocalModelCatalog.model(id: model.id)?.id, model.id)
        }
        XCTAssertNil(LocalModelCatalog.model(id: "nope"))
    }

    func testEveryModelHasACompleteManifest() {
        for model in LocalModelCatalog.all {
            let files = model.manifest.files
            XCTAssertFalse(files.isEmpty, model.id)
            XCTAssertEqual(model.downloadBytes, files.reduce(0) { $0 + $1.size }, model.id)
            XCTAssertGreaterThan(model.downloadBytes, 50_000_000, model.id)

            let paths = files.map(\.localPath)
            XCTAssertEqual(Set(paths).count, paths.count, "duplicate local paths in \(model.id)")
            // WhisperKit loads the tokenizer from the model folder when these
            // two are present; without them it would try the network.
            XCTAssertTrue(paths.contains("tokenizer.json"), model.id)
            XCTAssertTrue(paths.contains("tokenizer_config.json"), model.id)
            // The three Core ML stages.
            for stage in ["MelSpectrogram.mlmodelc", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"] {
                XCTAssertTrue(paths.contains { $0.hasPrefix(stage + "/") }, "\(model.id) misses \(stage)")
            }
            for file in files {
                XCTAssertGreaterThan(file.size, 0, file.localPath)
                XCTAssertFalse(file.localPath.hasPrefix("/"), file.localPath)
                XCTAssertFalse(file.localPath.contains(".."), file.localPath)
            }
        }
    }

    func testDownloadsArePinnedAndChecksummed() {
        for model in LocalModelCatalog.all {
            for file in model.manifest.files {
                XCTAssertEqual(file.revision.count, 40, "\(model.id) \(file.localPath) is not pinned to a commit")
                let url = file.url.absoluteString
                XCTAssertTrue(url.hasPrefix("https://huggingface.co/\(file.repo)/resolve/\(file.revision)/"), url)
                switch file.checksum {
                case .sha256(let hex):
                    XCTAssertEqual(hex.count, 64, file.localPath)
                case .gitBlobSHA1(let hex):
                    XCTAssertEqual(hex.count, 40, file.localPath)
                }
            }
        }
    }

    func testLanguagesAndScalesAreRated() {
        for model in LocalModelCatalog.all {
            for code in ["id", "en", "ar"] {
                XCTAssertNotNil(model.quality(for: code), "\(model.id) has no rating for \(code)")
            }
            XCTAssertTrue((1...5).contains(model.speed), model.id)
            XCTAssertTrue((1...5).contains(model.accuracy), model.id)
            XCTAssertLessThanOrEqual(model.minimumSystemMemoryBytes, model.comfortableSystemMemoryBytes, model.id)
            XCTAssertEqual(model.sourceURL.host, "huggingface.co", model.id)
            XCTAssertFalse(model.license.isEmpty, model.id)
        }
    }

    func testCatalogIsLightestFirstAndAccuracyGrows() {
        let models = LocalModelCatalog.all
        XCTAssertEqual(models.first?.id, "whisper-tiny")
        XCTAssertEqual(models.map(\.accuracy), models.map(\.accuracy).sorted())
    }

    func testChecksumHelperAcceptsBothKinds() throws {
        let data = Data("hello alir\n".utf8)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alir-checksum-\(UUID().uuidString)")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertTrue(try LocalModelInstaller.checksumMatches(fileAt: url, size: Int64(data.count), expected: .sha256(TestChecksums.sha256(data))))
        XCTAssertTrue(try LocalModelInstaller.checksumMatches(fileAt: url, size: Int64(data.count), expected: .gitBlobSHA1(TestChecksums.gitBlobSHA1(data))))
        XCTAssertFalse(try LocalModelInstaller.checksumMatches(fileAt: url, size: Int64(data.count), expected: .sha256(String(repeating: "0", count: 64))))
    }

    func testNemotronIsListedAsUnavailableNotOffered() {
        XCTAssertFalse(LocalModelCatalog.all.contains { $0.name.localizedCaseInsensitiveContains("nemotron") })
        let unavailable = LocalModelCatalog.unavailableFamilies
        XCTAssertTrue(unavailable.contains { $0.name.contains("Nemotron") })
        for family in unavailable {
            XCTAssertFalse(family.reason.isEmpty)
            XCTAssertFalse(family.languages.isEmpty)
        }
    }
}
