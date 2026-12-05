import Foundation

// MARK: - Hardware

public enum MacChip: Equatable, Sendable {
    case appleSilicon
    case intel

    public var displayName: String {
        switch self {
        case .appleSilicon: return "Apple Silicon"
        case .intel: return "Intel"
        }
    }
}

/// What the recommendation needs to know about this Mac.
public struct HardwareProfile: Equatable, Sendable {
    public var chip: MacChip
    /// Installed RAM.
    public var memoryBytes: UInt64
    /// Free space on the volume models are stored on; `nil` when unknown.
    public var freeDiskBytes: Int64?

    public init(chip: MacChip, memoryBytes: UInt64, freeDiskBytes: Int64?) {
        self.chip = chip
        self.memoryBytes = memoryBytes
        self.freeDiskBytes = freeDiskBytes
    }

    /// Reads this Mac's chip, RAM, and free space on the volume holding `storageURL`.
    public static func current(storageURL: URL) -> HardwareProfile {
        HardwareProfile(
            chip: currentChip(),
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            freeDiskBytes: freeDiskSpace(at: storageURL)
        )
    }

    /// Apple Silicon even when this (x86_64) build runs under Rosetta:
    /// Core ML still reaches the Neural Engine there.
    public static func currentChip() -> MacChip {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0, value == 1 {
            return .appleSilicon
        }
        return .intel
    }

    public static func freeDiskSpace(at url: URL) -> Int64? {
        // The models folder may not exist yet; ask about its nearest ancestor.
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
            probe.deleteLastPathComponent()
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? probe.resourceValues(forKeys: keys) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return values.volumeAvailableCapacity.map(Int64.init)
    }
}

// MARK: - Recommendation

/// How well a model suits this Mac.
public enum LocalModelFit: Int, Comparable, Sendable {
    /// The single best pick for this Mac.
    case recommended = 0
    /// Runs fine; not the top pick.
    case worksWell = 1
    /// Still installable, but expect it to be slow or to squeeze memory.
    case tooHeavy = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .recommended: return "Recommended for your Mac"
        case .worksWell: return "Works well"
        case .tooHeavy: return "Too heavy for this Mac"
        }
    }
}

public struct LocalModelAssessment: Equatable, Sendable {
    public let model: LocalModel
    public let fit: LocalModelFit
    /// Why the model is too heavy (empty otherwise).
    public let warning: String?
    /// False when the download would not fit on disk right now.
    public let hasEnoughDisk: Bool
    public let diskWarning: String?
}

/// Sorts the catalog into "Recommended for your Mac", "Works well" and "Too
/// heavy for this Mac".
///
/// Thresholds (installed RAM, per model, see `LocalModelCatalog`):
/// - Too heavy: RAM below the model's minimum, or a heavy (Large-class) model
///   on an Intel Mac, which has no Neural Engine.
/// - Comfortable: RAM at or above the model's comfortable level. On Intel only
///   light models count as comfortable.
/// - Recommended: the most accurate comfortable model (ties go to the smaller
///   download). When nothing is comfortable, the lightest model that is not
///   too heavy.
/// - Works well: everything else.
///
/// Disk space is reported separately: a model that does not fit is still
/// categorised by hardware, but `hasEnoughDisk` is false.
public enum LocalModelRecommender {
    /// Space to leave free after a download, so a model never fills the disk.
    public static let diskHeadroomBytes: Int64 = 1 << 30

    public static func assess(
        _ models: [LocalModel] = LocalModelCatalog.all,
        on profile: HardwareProfile
    ) -> [LocalModelAssessment] {
        let heavyOnIntel: (LocalModel) -> Bool = {
            profile.chip == .intel && $0.computeClass == .heavy
        }
        let tooHeavy: (LocalModel) -> Bool = {
            profile.memoryBytes < $0.minimumSystemMemoryBytes || heavyOnIntel($0)
        }
        let comfortable: (LocalModel) -> Bool = { model in
            guard !tooHeavy(model), profile.memoryBytes >= model.comfortableSystemMemoryBytes else { return false }
            return profile.chip == .appleSilicon || model.computeClass == .light
        }

        let candidates = models.filter(comfortable)
        let recommended: LocalModel? = candidates.max { lhs, rhs in
            if lhs.accuracy != rhs.accuracy { return lhs.accuracy < rhs.accuracy }
            return lhs.downloadBytes > rhs.downloadBytes
        } ?? models.filter { !tooHeavy($0) }.min { $0.downloadBytes < $1.downloadBytes }

        return models.map { model in
            let fit: LocalModelFit
            var warning: String?
            if tooHeavy(model) {
                fit = .tooHeavy
                if heavyOnIntel(model) {
                    warning = "Intel Macs have no Neural Engine, so this model transcribes much slower than you speak."
                } else {
                    warning = "Needs at least \(formatGB(model.minimumSystemMemoryBytes)) of memory; this Mac has \(formatGB(profile.memoryBytes)). It may be slow or make other apps sluggish."
                }
            } else if model.id == recommended?.id {
                fit = .recommended
            } else {
                fit = .worksWell
            }

            let needed = model.downloadBytes + diskHeadroomBytes
            let enoughDisk = profile.freeDiskBytes.map { $0 >= needed } ?? true
            let diskWarning = enoughDisk ? nil : "Needs \(formatBytes(needed)) free (download plus headroom); \(formatBytes(profile.freeDiskBytes ?? 0)) available."

            return LocalModelAssessment(
                model: model,
                fit: fit,
                warning: warning,
                hasEnoughDisk: enoughDisk,
                diskWarning: diskWarning
            )
        }
    }

    public static func formatGB(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / Double(LocalModelCatalog.gigabyte)
        return gb.rounded() == gb ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
