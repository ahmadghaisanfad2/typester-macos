import Foundation
import CryptoKit
@testable import TypesterCore

enum TestChecksums {
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func gitBlobSHA1(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// A tiny fake model: real bytes, real checksums, no network.
struct FakeModelFixture {
    let model: LocalModel
    /// Contents served for each file, by remote path.
    let contents: [String: Data]

    static func make(id: String = "fake-model", accuracy: Int = 3, fileCount: Int = 3) -> FakeModelFixture {
        var files: [LocalModelFile] = []
        var contents: [String: Data] = [:]
        for index in 0..<fileCount {
            let data = Data((0..<(200 + index * 50)).map { UInt8(($0 * 7 + index) % 251) })
            let remote = "\(id)/part\(index).bin"
            contents[remote] = data
            files.append(LocalModelFile(
                repo: "test/repo",
                revision: String(repeating: "a", count: 40),
                remotePath: remote,
                localPath: index == 0 ? "Weights.mlmodelc/weight.bin" : "part\(index).bin",
                size: Int64(data.count),
                checksum: index.isMultiple(of: 2) ? .sha256(TestChecksums.sha256(data)) : .gitBlobSHA1(TestChecksums.gitBlobSHA1(data))
            ))
        }
        let model = LocalModel(
            id: id,
            name: "Fake \(id)",
            family: .whisper,
            manifest: LocalModelManifest(files: files),
            memoryBytes: 1 << 20,
            minimumSystemMemoryBytes: 1,
            comfortableSystemMemoryBytes: 1,
            computeClass: .light,
            languageSummary: "test",
            highlightedLanguages: [],
            speed: 3,
            accuracy: accuracy,
            notes: "",
            sourceURL: URL(string: "https://huggingface.co/test/repo")!,
            license: "test"
        )
        return FakeModelFixture(model: model, contents: contents)
    }
}

/// Serves fixture bytes. Scripted failures let tests exercise retry, resume
/// and cancel without a network.
final class MockModelTransport: LocalModelTransport, @unchecked Sendable {
    enum Behavior {
        case serve
        /// Serve bytes that do not match the checksum (same length).
        case corrupt
        /// Fail mid-transfer with resume data after reporting half the bytes.
        case interrupt
        /// Report half the bytes, then wait until the task is cancelled.
        case hangUntilCancelled
        case httpStatus(Int)
    }

    private let lock = NSLock()
    private var contents: [String: Data] = [:]
    private var scripted: [String: [Behavior]] = [:]
    private(set) var requests: [(path: String, resumeData: Data?)] = []

    init(fixtures: [FakeModelFixture] = []) {
        for fixture in fixtures {
            contents.merge(fixture.contents) { $1 }
        }
    }

    /// Queues behaviors for a remote path; once used up, it serves normally.
    func script(_ remotePath: String, _ behaviors: Behavior...) {
        lock.lock()
        scripted[remotePath, default: []].append(contentsOf: behaviors)
        lock.unlock()
    }

    var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requests.count
    }

    func requestedPaths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests.map(\.path)
    }

    func resumeData(forRequest index: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return requests[index].resumeData
    }

    func download(from url: URL, resumeData: Data?, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        // url = https://huggingface.co/test/repo/resolve/<rev>/<remotePath>
        let components = url.pathComponents
        guard let resolve = components.firstIndex(of: "resolve") else {
            throw LocalModelDownloadError.httpStatus(404)
        }
        let remote = components[(resolve + 2)...].joined(separator: "/")

        let (behavior, data) = lock.withLock { () -> (Behavior, Data?) in
            requests.append((remote, resumeData))
            let behavior = scripted[remote]?.isEmpty == false ? scripted[remote]!.removeFirst() : .serve
            return (behavior, contents[remote])
        }

        guard let data else { throw LocalModelDownloadError.httpStatus(404) }
        if Task.isCancelled { throw LocalModelDownloadError.cancelled(resumeData: nil) }

        switch behavior {
        case .serve:
            progress(Int64(data.count / 2))
            progress(Int64(data.count))
            return try write(data)
        case .corrupt:
            var bad = data
            bad[0] ^= 0xFF
            progress(Int64(bad.count))
            return try write(bad)
        case .interrupt:
            progress(Int64(data.count / 2))
            throw LocalModelDownloadError.interrupted(resumeData: Data("resume:\(remote)".utf8), message: "network lost")
        case .hangUntilCancelled:
            progress(Int64(data.count / 2))
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            throw LocalModelDownloadError.cancelled(resumeData: Data("resume:\(remote)".utf8))
        case .httpStatus(let code):
            throw LocalModelDownloadError.httpStatus(code)
        }
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("alir-mock-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }
}

/// Thread-safe collector for progress callbacks.
final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [LocalModelDownloadProgress] = []

    func record(_ progress: LocalModelDownloadProgress) {
        lock.lock()
        values.append(progress)
        lock.unlock()
    }

    var all: [LocalModelDownloadProgress] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

func makeTemporaryDirectory(_ name: String = "alir-test") -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
