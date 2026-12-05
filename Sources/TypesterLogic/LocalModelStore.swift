import Foundation
import Combine

public extension Notification.Name {
    /// Posted on the main thread when a Local model is installed, deleted, or
    /// made active. `userInfo["removedFolder"]` holds a deleted model's folder.
    static let localModelsChanged = Notification.Name("localModelsChanged")
}

/// Where one catalog model stands on this Mac.
public enum LocalModelInstallState: Equatable, Sendable {
    case notInstalled
    case downloading(LocalModelDownloadProgress)
    /// Stopped by the user with part of the model on disk; installing again
    /// continues from here.
    case paused(LocalModelDownloadProgress)
    case failed(message: String, progress: LocalModelDownloadProgress?)
    case installed(sizeOnDisk: Int64)

    public var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }

    public var progress: LocalModelDownloadProgress? {
        switch self {
        case .downloading(let progress), .paused(let progress): return progress
        case .failed(_, let progress): return progress
        case .notInstalled, .installed: return nil
        }
    }
}

/// Installed Local models: download, verify, delete, and which one is active.
///
/// Besides the catalog, the speech store tracks whisper.cpp model files the
/// user already had ("Add existing model…"). Those are referenced where they
/// are, by path: never copied, moved or deleted. Removing one only forgets it.
///
/// Models live in `~/Library/Application Support/Typester/models/<id>`, next
/// to the transcript history. Partial downloads stay in `models/.partial/<id>`
/// until they finish; deleted models are first renamed into `models/.trash`
/// (atomic) and then removed in the background, so a model being read while
/// it is deleted keeps working until the reader lets go.
///
/// Published state changes on the main thread. `activeModelFolder` may be read
/// from any thread. (`@unchecked Sendable`: every mutable property is touched
/// on the main thread only, except the lock-guarded active-folder snapshot.)
public final class LocalModelStore: ObservableObject, @unchecked Sendable {
    /// Speech models for the Local provider.
    public static let shared = LocalModelStore()

    /// Text models for dictation cleanup, kept apart from the speech models
    /// (own folder, own active model).
    public static let cleanup = LocalModelStore(
        modelsDirectory: defaultModelsDirectory(folderName: "cleanup-models"),
        catalog: CleanupModelCatalog.all,
        activeModelKey: "cleanupActiveModelID",
        externalModelsKey: nil
    )

    @Published public private(set) var states: [String: LocalModelInstallState] = [:]
    @Published public private(set) var activeModelID: String?
    @Published public private(set) var hardware: HardwareProfile
    /// whisper.cpp model files added from disk, in the order they were added.
    @Published public private(set) var externalModels: [LocalExternalModel] = []

    public let catalog: [LocalModel]
    public let modelsDirectory: URL

    private let installer: LocalModelInstaller
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private var tasks: [String: Task<Void, Never>] = [:]
    private var resumePoints: [String: LocalModelResumePoint] = [:]
    private var lastProgressPublish: [String: TimeInterval] = [:]
    /// Downloads the user deleted or discarded while they were running. If one
    /// still completes (the cancel lost the race), its result is thrown away.
    private var abandoned: Set<String> = []

    private let snapshotLock = NSLock()
    private var activeFolderSnapshot: URL?

    private let activeModelKey: String
    /// Where the external models are remembered; nil for stores without them.
    private let externalModelsKey: String?
    /// Seconds between progress updates sent to SwiftUI.
    private static let progressInterval: TimeInterval = 1.0 / 15

    public init(
        modelsDirectory: URL? = nil,
        transport: LocalModelTransport = URLSessionModelTransport(),
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        catalog: [LocalModel] = LocalModelCatalog.all,
        retryDelay: @escaping @Sendable (Int) async -> Void = { attempt in
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
        },
        hardware: HardwareProfile? = nil,
        activeModelKey: String = "localActiveModelID",
        externalModelsKey: String? = "localExternalModels"
    ) {
        let directory = modelsDirectory ?? Self.defaultModelsDirectory(fileManager: fileManager)
        self.modelsDirectory = directory
        self.installer = LocalModelInstaller(transport: transport, fileManager: fileManager, retryDelay: retryDelay)
        self.defaults = defaults
        self.fileManager = fileManager
        self.catalog = catalog
        self.hardware = hardware ?? HardwareProfile.current(storageURL: directory)
        self.fixedHardware = hardware != nil
        self.activeModelKey = activeModelKey
        self.externalModelsKey = externalModelsKey
        self.activeModelID = defaults.string(forKey: activeModelKey)
        self.externalModels = Self.loadExternalModels(defaults: defaults, key: externalModelsKey)
        emptyTrash()
        refresh()
    }

    private let fixedHardware: Bool

    public static func defaultModelsDirectory(folderName: String = "models", fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport
            .appendingPathComponent("Typester", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    // MARK: Paths

    public func installedFolder(for id: String) -> URL {
        modelsDirectory.appendingPathComponent(id, isDirectory: true)
    }

    private func stagingFolder(for id: String) -> URL {
        modelsDirectory.appendingPathComponent(".partial", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    private var trashDirectory: URL {
        modelsDirectory.appendingPathComponent(".trash", isDirectory: true)
    }

    // MARK: Queries

    public func state(for id: String) -> LocalModelInstallState {
        states[id] ?? .notInstalled
    }

    public var installedModels: [LocalModel] {
        catalog.filter { state(for: $0.id).isInstalled }
    }

    /// The active model when it comes from the catalog.
    public var activeModel: LocalModel? {
        activeModelID.flatMap { id in catalog.first { $0.id == id } }
    }

    /// The active model when it is a file the user added.
    public var activeExternalModel: LocalExternalModel? {
        activeModelID.flatMap(externalModel(for:))
    }

    /// Name of the active model, catalog or added.
    public var activeModelName: String? {
        activeModel?.name ?? activeExternalModel?.displayName
    }

    public func externalModel(for id: String) -> LocalExternalModel? {
        externalModels.first { $0.id == id }
    }

    /// What the engines are given for a model: the folder of a catalog model,
    /// the file itself for an added whisper.cpp model.
    public func modelLocation(for id: String) -> URL {
        externalModel(for: id)?.fileURL ?? installedFolder(for: id)
    }

    /// Folder of the active, installed model. Safe from any thread.
    public var activeModelFolder: URL? {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return activeFolderSnapshot
    }

    public var assessments: [LocalModelAssessment] {
        LocalModelRecommender.assess(catalog, on: hardware)
    }

    // MARK: Refresh

    /// Re-reads what is on disk and the Mac's free space. Leaves running
    /// downloads alone.
    public func refresh() {
        if !fixedHardware {
            hardware = HardwareProfile.current(storageURL: modelsDirectory)
        }
        var updated = states
        for model in catalog where tasks[model.id] == nil {
            updated[model.id] = diskState(for: model)
        }
        for model in externalModels {
            updated[model.id] = diskState(for: model)
        }
        states = updated
        reconcileActiveModel()
    }

    private func diskState(for model: LocalModel) -> LocalModelInstallState {
        let folder = installedFolder(for: model.id)
        if isComplete(model: model, at: folder) {
            return .installed(sizeOnDisk: Self.allocatedSize(of: folder, fileManager: fileManager))
        }
        let verified = installer.verifiedBytes(manifest: model.manifest, stagingDirectory: stagingFolder(for: model.id))
        if verified > 0 || resumePoints[model.id] != nil {
            return .paused(LocalModelDownloadProgress(completedBytes: verified, totalBytes: model.downloadBytes))
        }
        return .notInstalled
    }

    /// An added file counts as installed while it is still where it was and
    /// still reads as a Whisper model.
    private func diskState(for model: LocalExternalModel) -> LocalModelInstallState {
        guard let size = (try? fileManager.attributesOfItem(atPath: model.path)[.size] as? NSNumber)?.int64Value else {
            return .failed(message: "File not found at \(model.abbreviatedPath). Move it back or remove it here.", progress: nil)
        }
        guard (try? WhisperGGMLModelInfo.read(from: model.fileURL)) != nil else {
            return .failed(message: "\(model.fileName) no longer reads as a Whisper model.", progress: nil)
        }
        return .installed(sizeOnDisk: size)
    }

    /// Installed means the marker is there and every file has its size.
    /// Checksums were verified at download time; re-hashing gigabytes at every
    /// launch would cost more than it protects.
    private func isComplete(model: LocalModel, at folder: URL) -> Bool {
        guard fileManager.fileExists(atPath: folder.appendingPathComponent(LocalModelInstaller.metadataFileName).path) else {
            return false
        }
        return model.manifest.files.allSatisfy { file in
            let path = folder.appendingPathComponent(file.localPath).path
            let size = (try? fileManager.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
            return size == file.size
        }
    }

    /// Keeps the active model pointing at something installed: falls back to
    /// the most accurate installed model, or none.
    private func reconcileActiveModel() {
        var active = activeModelID
        if let id = active, !state(for: id).isInstalled {
            active = nil
        }
        if active == nil {
            active = installedModels.max { $0.accuracy < $1.accuracy }?.id
                ?? externalModels.first { state(for: $0.id).isInstalled }?.id
        }
        setActiveID(active)
    }

    private var hasUsableActiveModel: Bool {
        activeModelID.map { state(for: $0).isInstalled } ?? false
    }

    private func setActiveID(_ id: String?) {
        if activeModelID != id {
            activeModelID = id
        }
        if let id {
            defaults.set(id, forKey: activeModelKey)
        } else {
            defaults.removeObject(forKey: activeModelKey)
        }
        let folder = id.map(modelLocation(for:))
        snapshotLock.lock()
        activeFolderSnapshot = folder
        snapshotLock.unlock()
    }

    // MARK: Actions

    /// Makes an installed model the one Local transcription uses.
    public func setActive(_ id: String) {
        guard state(for: id).isInstalled else { return }
        setActiveID(id)
        NotificationCenter.default.post(name: .localModelsChanged, object: self)
    }

    /// Starts (or resumes) downloading a model. Returns the running task so
    /// callers (tests) can wait for it; `nil` when nothing was started.
    @discardableResult
    public func install(_ id: String) -> Task<Void, Never>? {
        guard let model = catalog.first(where: { $0.id == id }), tasks[id] == nil else { return nil }
        if state(for: id).isInstalled { return nil }

        let staging = stagingFolder(for: id)
        let alreadyVerified = installer.verifiedBytes(manifest: model.manifest, stagingDirectory: staging)
        if !fixedHardware {
            hardware = HardwareProfile.current(storageURL: modelsDirectory)
        }
        let needed = model.downloadBytes - alreadyVerified + LocalModelRecommender.diskHeadroomBytes
        if let free = hardware.freeDiskBytes, free < needed {
            let error = LocalModelDownloadError.insufficientDisk(needed: needed, available: free)
            states[id] = .failed(message: error.localizedDescription, progress: nil)
            return nil
        }

        let initial = LocalModelDownloadProgress(completedBytes: alreadyVerified, totalBytes: model.downloadBytes)
        states[id] = .downloading(initial)
        let destination = installedFolder(for: id)
        let resumePoint = resumePoints.removeValue(forKey: id)
        let metadata = Self.metadata(for: model)
        let installer = self.installer

        let task = Task { [weak self] in
            var lastResumePoint: LocalModelResumePoint?
            let outcome: Result<Void, Error>
            do {
                try await installer.install(
                    manifest: model.manifest,
                    stagingDirectory: staging,
                    destination: destination,
                    metadata: metadata,
                    resumePoint: resumePoint,
                    onResumePoint: { lastResumePoint = $0 },
                    progress: { progress in
                        DispatchQueue.main.async { self?.publishProgress(progress, for: id) }
                    }
                )
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
            let resume = lastResumePoint
            guard let store = self else { return }
            await MainActor.run {
                store.finishInstall(id: id, model: model, outcome: outcome, resumePoint: resume)
            }
        }
        tasks[id] = task
        return task
    }

    /// Stops a download, keeping what was fetched so it can resume.
    public func cancel(_ id: String) {
        tasks[id]?.cancel()
    }

    /// Throws away a partial download.
    public func discardPartial(_ id: String) {
        if let task = tasks[id] {
            abandoned.insert(id)
            task.cancel()
        }
        resumePoints[id] = nil
        moveToTrash(stagingFolder(for: id))
        if !state(for: id).isInstalled, tasks[id] == nil {
            states[id] = .notInstalled
        }
    }

    /// Deletes an installed model. If it was active, another installed model
    /// (or none) becomes active first, and anything still using its files
    /// keeps working: the folder is renamed away before it is removed.
    public func delete(_ id: String) {
        // Never trash a file the user added: forgetting it is all "delete" means.
        if externalModel(for: id) != nil || LocalExternalModel.isExternalID(id) {
            removeExternalModel(id)
            return
        }
        if let task = tasks[id] {
            abandoned.insert(id)
            task.cancel()
        }
        let folder = installedFolder(for: id)
        let wasActive = activeModelID == id
        states[id] = .notInstalled
        resumePoints[id] = nil
        if wasActive {
            setActiveID(nil)
        }
        moveToTrash(folder)
        moveToTrash(stagingFolder(for: id))
        reconcileActiveModel()
        NotificationCenter.default.post(
            name: .localModelsChanged,
            object: self,
            userInfo: ["removedFolder": folder]
        )
    }

    // MARK: Existing models

    /// Adds a whisper.cpp model file the user already has. The file is
    /// referenced in place. Adding the same file again returns the entry it
    /// already has. Becomes the active model when none is.
    @discardableResult
    public func addExistingModel(at url: URL) throws -> LocalExternalModel {
        guard externalModelsKey != nil else {
            throw WhisperGGMLModelInfo.ReadError.notWhisper
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw WhisperGGMLModelInfo.ReadError.unreadable("no file at \((url.path as NSString).abbreviatingWithTildeInPath)")
        }
        let info = try WhisperGGMLModelInfo.read(from: url)
        var model = LocalExternalModel(fileURL: url, info: info)
        if let index = externalModels.firstIndex(where: { $0.id == model.id }) {
            model = LocalExternalModel(fileURL: url, info: info, addedAt: externalModels[index].addedAt)
            externalModels[index] = model
        } else {
            externalModels.append(model)
        }
        saveExternalModels()
        states[model.id] = diskState(for: model)
        if !hasUsableActiveModel {
            setActiveID(model.id)
        }
        NotificationCenter.default.post(name: .localModelsChanged, object: self)
        return model
    }

    /// Forgets an added model. The file itself stays where it is.
    public func removeExternalModel(_ id: String) {
        guard let index = externalModels.firstIndex(where: { $0.id == id }) else { return }
        let model = externalModels.remove(at: index)
        saveExternalModels()
        states[id] = nil
        if activeModelID == id {
            setActiveID(nil)
        }
        reconcileActiveModel()
        NotificationCenter.default.post(
            name: .localModelsChanged,
            object: self,
            userInfo: ["removedFolder": model.fileURL]
        )
    }

    private static func loadExternalModels(defaults: UserDefaults, key: String?) -> [LocalExternalModel] {
        guard let key, let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([LocalExternalModel].self, from: data)) ?? []
    }

    private func saveExternalModels() {
        guard let key = externalModelsKey else { return }
        if externalModels.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(externalModels) {
            defaults.set(data, forKey: key)
        }
    }

    // MARK: Internals

    private func publishProgress(_ progress: LocalModelDownloadProgress, for id: String) {
        guard state(for: id).isDownloading else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let last = lastProgressPublish[id] ?? 0
        let isEdge = progress.isVerifying || progress.completedBytes >= progress.totalBytes
        guard isEdge || now - last >= Self.progressInterval else { return }
        lastProgressPublish[id] = now
        states[id] = .downloading(progress)
    }

    private func finishInstall(id: String, model: LocalModel, outcome: Result<Void, Error>, resumePoint: LocalModelResumePoint?) {
        tasks[id] = nil
        lastProgressPublish[id] = nil
        let lastProgress = state(for: id).progress
        if abandoned.remove(id) != nil {
            resumePoints[id] = nil
            moveToTrash(stagingFolder(for: id))
            if case .success = outcome {
                moveToTrash(installedFolder(for: id))
            }
            states[id] = .notInstalled
            return
        }

        switch outcome {
        case .success:
            resumePoints[id] = nil
            states[id] = diskState(for: model)
            if !hasUsableActiveModel {
                setActiveID(id)
            }
            NotificationCenter.default.post(name: .localModelsChanged, object: self)
        case .failure(let error):
            resumePoints[id] = resumePoint
            if error is CancellationError {
                // A delete or discard during the download already set the state.
                guard state(for: id).isDownloading else { return }
                let verified = installer.verifiedBytes(manifest: model.manifest, stagingDirectory: stagingFolder(for: id))
                let progress = LocalModelDownloadProgress(
                    completedBytes: max(verified, lastProgress?.completedBytes ?? 0),
                    totalBytes: model.downloadBytes
                )
                states[id] = (verified > 0 || resumePoint != nil) ? .paused(progress) : .notInstalled
            } else {
                Debug.log("Local model \(id) install failed: \(error.localizedDescription)")
                states[id] = .failed(message: error.localizedDescription, progress: lastProgress)
            }
        }
    }

    private func moveToTrash(_ url: URL) {
        guard fileManager.fileExists(atPath: url.path) else { return }
        let target = trashDirectory.appendingPathComponent("\(url.lastPathComponent)-\(UUID().uuidString)")
        do {
            try fileManager.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
            try fileManager.moveItem(at: url, to: target)
        } catch {
            Debug.log("Local model: could not move \(url.lastPathComponent) aside (\(error.localizedDescription)); removing in place")
            try? fileManager.removeItem(at: url)
            return
        }
        emptyTrash()
    }

    private func emptyTrash() {
        let trash = trashDirectory
        DispatchQueue.global(qos: .utility).async {
            let fileManager = FileManager()
            guard let items = try? fileManager.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil) else { return }
            for item in items {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    private static func metadata(for model: LocalModel) -> Data {
        let info: [String: Any] = [
            "id": model.id,
            "family": model.family.rawValue,
            "files": model.manifest.files.count,
            "bytes": model.downloadBytes,
            "installedAt": ISO8601DateFormatter().string(from: Date())
        ]
        return (try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    static func allocatedSize(of folder: URL, fileManager: FileManager) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }
}
