import Foundation
import CryptoKit

// MARK: - Progress and errors

public struct LocalModelDownloadProgress: Equatable, Sendable {
    public var completedBytes: Int64
    public var totalBytes: Int64
    /// True while a just-downloaded file is being checksummed.
    public var isVerifying: Bool

    public init(completedBytes: Int64, totalBytes: Int64, isVerifying: Bool = false) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.isVerifying = isVerifying
    }

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }
}

public enum LocalModelDownloadError: Error, Equatable, LocalizedError {
    /// Network trouble partway through; `resumeData` continues the file.
    case interrupted(resumeData: Data?, message: String)
    /// The user (or the task) cancelled.
    case cancelled(resumeData: Data?)
    case httpStatus(Int)
    case sizeMismatch(file: String, expected: Int64, actual: Int64)
    case checksumMismatch(file: String)
    case insufficientDisk(needed: Int64, available: Int64)
    case fileSystem(String)

    public var errorDescription: String? {
        switch self {
        case .interrupted(_, let message):
            return "The download was interrupted: \(message)"
        case .cancelled:
            return "The download was cancelled."
        case .httpStatus(let code):
            return "The model server answered with HTTP \(code)."
        case .sizeMismatch(let file, let expected, let actual):
            return "\(file) is \(actual) bytes, expected \(expected)."
        case .checksumMismatch(let file):
            return "\(file) did not match its published checksum."
        case .insufficientDisk(let needed, let available):
            return "Not enough disk space: needs \(LocalModelRecommender.formatBytes(needed)), \(LocalModelRecommender.formatBytes(available)) available."
        case .fileSystem(let message):
            return "Could not write the model: \(message)"
        }
    }

    /// Worth another attempt without asking the user.
    var isRetryable: Bool {
        switch self {
        case .interrupted, .sizeMismatch, .checksumMismatch:
            return true
        case .httpStatus(let code):
            return code == 429 || (500...599).contains(code)
        case .cancelled, .insufficientDisk, .fileSystem:
            return false
        }
    }

    var resumeData: Data? {
        switch self {
        case .interrupted(let data, _), .cancelled(let data): return data
        default: return nil
        }
    }
}

/// Where a cancelled or failed download left off inside one file.
public struct LocalModelResumePoint: Equatable, Sendable {
    public let localPath: String
    public let data: Data

    public init(localPath: String, data: Data) {
        self.localPath = localPath
        self.data = data
    }
}

// MARK: - Transport

/// Fetches one file. Abstracted so tests never touch the network.
public protocol LocalModelTransport: AnyObject, Sendable {
    /// Downloads `url` (continuing from `resumeData` when given) to a
    /// temporary file the caller then owns. `progress` receives the bytes of
    /// this file received so far.
    ///
    /// Throws `LocalModelDownloadError`: `.cancelled` when the surrounding
    /// task is cancelled, `.interrupted` for network failures (both carry
    /// resume data when the server allows it), `.httpStatus` otherwise.
    func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> URL
}

// MARK: - Installer

/// Downloads a manifest into a staging folder, verifying every file, then
/// moves the finished folder into place in one step.
///
/// Files that were already downloaded and verified are recorded in a ledger
/// inside the staging folder, so a cancelled or failed install resumes where
/// it stopped instead of starting over.
public final class LocalModelInstaller: @unchecked Sendable {
    public static let ledgerFileName = ".verified.json"
    public static let metadataFileName = "alir-model.json"

    private let transport: LocalModelTransport
    private let fileManager: FileManager
    private let maxAttemptsPerFile: Int
    private let retryDelay: @Sendable (Int) async -> Void

    public init(
        transport: LocalModelTransport,
        fileManager: FileManager = .default,
        maxAttemptsPerFile: Int = 3,
        retryDelay: @escaping @Sendable (Int) async -> Void = { attempt in
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
        }
    ) {
        self.transport = transport
        self.fileManager = fileManager
        self.maxAttemptsPerFile = max(1, maxAttemptsPerFile)
        self.retryDelay = retryDelay
    }

    /// Bytes already verified in `stagingDirectory` for `manifest`.
    public func verifiedBytes(manifest: LocalModelManifest, stagingDirectory: URL) -> Int64 {
        let verified = loadLedger(in: stagingDirectory, manifest: manifest)
        return manifest.files.filter { verified.contains($0.localPath) }.reduce(0) { $0 + $1.size }
    }

    /// Installs `manifest` at `destination`.
    ///
    /// - Parameters:
    ///   - resumePoint: Partial data for one file from a previous attempt.
    ///   - onResumePoint: Called with where to continue from when the install
    ///     stops early (cancelled or failed), or `nil` when there is nothing to
    ///     continue inside a file.
    public func install(
        manifest: LocalModelManifest,
        stagingDirectory: URL,
        destination: URL,
        metadata: Data,
        resumePoint: LocalModelResumePoint? = nil,
        onResumePoint: @escaping (LocalModelResumePoint?) -> Void = { _ in },
        progress: @escaping @Sendable (LocalModelDownloadProgress) -> Void
    ) async throws {
        do {
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        } catch {
            throw LocalModelDownloadError.fileSystem(error.localizedDescription)
        }

        var verified = loadLedger(in: stagingDirectory, manifest: manifest)
        let total = manifest.totalBytes
        var completed = manifest.files.filter { verified.contains($0.localPath) }.reduce(0) { $0 + $1.size }
        progress(LocalModelDownloadProgress(completedBytes: completed, totalBytes: total))

        for file in manifest.files where !verified.contains(file.localPath) {
            var attempt = 0
            var resumeData = resumePoint?.localPath == file.localPath ? resumePoint?.data : nil

            while true {
                if Task.isCancelled {
                    onResumePoint(resumeData.map { LocalModelResumePoint(localPath: file.localPath, data: $0) })
                    throw CancellationError()
                }
                do {
                    let base = completed
                    let size = file.size
                    let temporary = try await transport.download(from: file.url, resumeData: resumeData) { written in
                        progress(LocalModelDownloadProgress(
                            completedBytes: base + min(max(0, written), size),
                            totalBytes: total
                        ))
                    }
                    progress(LocalModelDownloadProgress(completedBytes: base + size, totalBytes: total, isVerifying: true))
                    try verify(temporary, against: file)
                    try place(temporary, at: stagingDirectory.appendingPathComponent(file.localPath))
                    verified.insert(file.localPath)
                    saveLedger(verified, in: stagingDirectory)
                    completed += file.size
                    progress(LocalModelDownloadProgress(completedBytes: completed, totalBytes: total))
                    break
                } catch let error as LocalModelDownloadError {
                    if case .cancelled(let data) = error {
                        onResumePoint((data ?? resumeData).map { LocalModelResumePoint(localPath: file.localPath, data: $0) })
                        throw CancellationError()
                    }
                    attempt += 1
                    // A corrupt file must start over; a broken connection continues.
                    resumeData = error.resumeData
                    guard error.isRetryable, attempt < maxAttemptsPerFile else {
                        onResumePoint(resumeData.map { LocalModelResumePoint(localPath: file.localPath, data: $0) })
                        throw error
                    }
                    Debug.log("Local model: \(file.localPath) attempt \(attempt) failed (\(error.localizedDescription)); retrying")
                    await retryDelay(attempt)
                } catch is CancellationError {
                    onResumePoint(resumeData.map { LocalModelResumePoint(localPath: file.localPath, data: $0) })
                    throw CancellationError()
                } catch {
                    onResumePoint(nil)
                    throw LocalModelDownloadError.interrupted(resumeData: nil, message: error.localizedDescription)
                }
            }
        }

        if Task.isCancelled {
            onResumePoint(nil)
            throw CancellationError()
        }

        do {
            try metadata.write(to: stagingDirectory.appendingPathComponent(Self.metadataFileName), options: .atomic)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: stagingDirectory, to: destination)
            // Only now: if the move above fails, the ledger stays in staging and
            // the next attempt resumes from the verified files instead of
            // downloading everything again.
            try? fileManager.removeItem(at: destination.appendingPathComponent(Self.ledgerFileName))
        } catch {
            throw LocalModelDownloadError.fileSystem(error.localizedDescription)
        }
        onResumePoint(nil)
    }

    // MARK: Verification

    private func verify(_ url: URL, against file: LocalModelFile) throws {
        let actualSize = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard actualSize == file.size else {
            try? fileManager.removeItem(at: url)
            throw LocalModelDownloadError.sizeMismatch(file: file.localPath, expected: file.size, actual: actualSize)
        }
        guard (try? Self.checksumMatches(fileAt: url, size: file.size, expected: file.checksum)) == true else {
            try? fileManager.removeItem(at: url)
            throw LocalModelDownloadError.checksumMismatch(file: file.localPath)
        }
    }

    /// Streams the file through the hash, so large weights never sit in memory.
    public static func checksumMatches(fileAt url: URL, size: Int64, expected: LocalModelChecksum) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let chunk = 4 << 20

        switch expected {
        case .sha256(let hex):
            var hasher = SHA256()
            while let data = try handle.read(upToCount: chunk), !data.isEmpty {
                hasher.update(data: data)
            }
            return hexString(hasher.finalize()) == hex.lowercased()
        case .gitBlobSHA1(let hex):
            var hasher = Insecure.SHA1()
            hasher.update(data: Data("blob \(size)\0".utf8))
            while let data = try handle.read(upToCount: chunk), !data.isEmpty {
                hasher.update(data: data)
            }
            return hexString(hasher.finalize()) == hex.lowercased()
        }
    }

    private static func hexString<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private func place(_ temporary: URL, at target: URL) throws {
        do {
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: target.path) {
                try fileManager.removeItem(at: target)
            }
            try fileManager.moveItem(at: temporary, to: target)
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw LocalModelDownloadError.fileSystem(error.localizedDescription)
        }
    }

    // MARK: Ledger

    /// Verified files whose bytes are still on disk at the expected size.
    private func loadLedger(in staging: URL, manifest: LocalModelManifest) -> Set<String> {
        let url = staging.appendingPathComponent(Self.ledgerFileName)
        guard let data = try? Data(contentsOf: url),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        let sizes = Dictionary(manifest.files.map { ($0.localPath, $0.size) }, uniquingKeysWith: { first, _ in first })
        return Set(paths.filter { path in
            guard let expected = sizes[path] else { return false }
            let size = (try? fileManager.attributesOfItem(atPath: staging.appendingPathComponent(path).path)[.size] as? NSNumber)?.int64Value
            return size == expected
        })
    }

    private func saveLedger(_ verified: Set<String>, in staging: URL) {
        guard let data = try? JSONEncoder().encode(verified.sorted()) else { return }
        try? data.write(to: staging.appendingPathComponent(Self.ledgerFileName), options: .atomic)
    }
}

// MARK: - URLSession transport

/// Downloads with a delegate-based `URLSession`, so progress is reported in
/// bytes and cancelled or broken transfers hand back resume data.
public final class URLSessionModelTransport: NSObject, LocalModelTransport, URLSessionDownloadDelegate, @unchecked Sendable {
    private final class Transfer: @unchecked Sendable {
        let lock = NSLock()
        var task: URLSessionDownloadTask?
        var continuation: CheckedContinuation<URL, Error>?
        var progress: (@Sendable (Int64) -> Void)?
        var resumeOffset: Int64 = 0
        var downloadedFile: URL?
        var httpStatus: Int?
        /// Set when we asked the task to stop; the resume data then arrives
        /// through the cancel callback.
        var cancelRequested = false

        func finish(_ result: Result<URL, Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "Alir model downloads"
        return queue
    }()
    private var sessionStorage: URLSession?

    /// Created on first use (it needs `self` as its delegate). Guarded by
    /// `lock`, since two models can start downloading from different tasks.
    /// The session keeps this transport alive; the transport lives as long
    /// as its store, which for the app is the whole process.
    private var session: URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session = sessionStorage { return session }
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        sessionStorage = session
        return session
    }

    public override init() {
        super.init()
    }

    public func download(
        from url: URL,
        resumeData: Data?,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> URL {
        let transfer = Transfer()
        transfer.progress = progress

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
                transfer.lock.lock()
                transfer.continuation = continuation
                transfer.task = task
                transfer.lock.unlock()
                lock.lock()
                transfers[task.taskIdentifier] = transfer
                lock.unlock()
                task.resume()
                if Task.isCancelled { cancel(transfer) }
            }
        } onCancel: {
            cancel(transfer)
        }
    }

    private func cancel(_ transfer: Transfer) {
        transfer.lock.lock()
        // Before the task exists there is nothing to stop; the body checks
        // `Task.isCancelled` again once it has created the task.
        guard let task = transfer.task, !transfer.cancelRequested else {
            transfer.lock.unlock()
            return
        }
        transfer.cancelRequested = true
        transfer.lock.unlock()
        task.cancel { [weak self] data in
            self?.removeTransfer(for: task.taskIdentifier)
            transfer.finish(.failure(LocalModelDownloadError.cancelled(resumeData: data)))
        }
    }

    private func transfer(for task: URLSessionTask) -> Transfer? {
        lock.lock()
        defer { lock.unlock() }
        return transfers[task.taskIdentifier]
    }

    private func removeTransfer(for identifier: Int) {
        lock.lock()
        transfers.removeValue(forKey: identifier)
        lock.unlock()
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didResumeAtOffset fileOffset: Int64,
        expectedTotalBytes: Int64
    ) {
        guard let transfer = transfer(for: downloadTask) else { return }
        transfer.lock.lock()
        transfer.resumeOffset = fileOffset
        let progress = transfer.progress
        transfer.lock.unlock()
        progress?(fileOffset)
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let transfer = transfer(for: downloadTask) else { return }
        transfer.lock.lock()
        let offset = transfer.resumeOffset
        let progress = transfer.progress
        transfer.lock.unlock()
        // Depending on the OS, a resumed task counts from zero or from the offset.
        progress?(totalBytesWritten < offset ? offset + totalBytesWritten : totalBytesWritten)
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let transfer = transfer(for: downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        // The system deletes `location` when this method returns.
        let kept = FileManager.default.temporaryDirectory
            .appendingPathComponent("alir-model-\(UUID().uuidString)")
        var moved: URL?
        if status.map({ (200...299).contains($0) }) ?? true {
            do {
                try FileManager.default.moveItem(at: location, to: kept)
                moved = kept
            } catch {
                moved = nil
            }
        }
        transfer.lock.lock()
        transfer.httpStatus = status
        transfer.downloadedFile = moved
        transfer.lock.unlock()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = transfer(for: task) else { return }
        transfer.lock.lock()
        let cancelRequested = transfer.cancelRequested
        let file = transfer.downloadedFile
        let status = transfer.httpStatus
        transfer.lock.unlock()

        if let error {
            let nsError = error as NSError
            let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            if nsError.code == NSURLErrorCancelled {
                // Our own cancel finishes from its callback, which carries the
                // resume data; anything else that cancelled us finishes here.
                guard !cancelRequested else { return }
                removeTransfer(for: task.taskIdentifier)
                transfer.finish(.failure(LocalModelDownloadError.cancelled(resumeData: resumeData)))
                return
            }
            removeTransfer(for: task.taskIdentifier)
            transfer.finish(.failure(LocalModelDownloadError.interrupted(resumeData: resumeData, message: error.localizedDescription)))
            return
        }

        // Our cancel lost the race to a finished download: the cancel callback
        // reports the result, so only the kept temp file needs cleaning up.
        if cancelRequested {
            if let file { try? FileManager.default.removeItem(at: file) }
            return
        }

        removeTransfer(for: task.taskIdentifier)
        if let status, !(200...299).contains(status) {
            if let file { try? FileManager.default.removeItem(at: file) }
            transfer.finish(.failure(LocalModelDownloadError.httpStatus(status)))
        } else if let file {
            transfer.finish(.success(file))
        } else {
            transfer.finish(.failure(LocalModelDownloadError.interrupted(resumeData: nil, message: "The downloaded file could not be kept.")))
        }
    }
}
