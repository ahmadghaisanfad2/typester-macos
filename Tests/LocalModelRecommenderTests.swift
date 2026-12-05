import XCTest
@testable import TypesterCore

final class LocalModelRecommenderTests: XCTestCase {
    private let gb = LocalModelCatalog.gigabyte
    private let plentyOfDisk: Int64 = 500 << 30

    private func fits(_ chip: MacChip, _ ramGB: UInt64, disk: Int64? = nil) -> [String: LocalModelFit] {
        let profile = HardwareProfile(chip: chip, memoryBytes: ramGB * gb, freeDiskBytes: disk ?? plentyOfDisk)
        return Dictionary(uniqueKeysWithValues: LocalModelRecommender.assess(on: profile).map { ($0.model.id, $0.fit) })
    }

    private func recommended(_ chip: MacChip, _ ramGB: UInt64) -> [String] {
        fits(chip, ramGB).filter { $0.value == .recommended }.map(\.key)
    }

    func testAppleSilicon8GB() {
        let result = fits(.appleSilicon, 8)
        XCTAssertEqual(recommended(.appleSilicon, 8), ["whisper-small-compressed"])
        XCTAssertEqual(result["whisper-tiny"], .worksWell)
        XCTAssertEqual(result["whisper-base"], .worksWell)
        XCTAssertEqual(result["whisper-large-v3-turbo-compressed"], .worksWell)
        XCTAssertEqual(result["whisper-large-v3-turbo"], .tooHeavy)
    }

    func testAppleSilicon16GB() {
        let result = fits(.appleSilicon, 16)
        XCTAssertEqual(recommended(.appleSilicon, 16), ["whisper-large-v3-turbo-compressed"])
        XCTAssertEqual(result["whisper-large-v3-turbo"], .worksWell)
        XCTAssertFalse(result.values.contains(.tooHeavy))
    }

    func testAppleSilicon32GB() {
        XCTAssertEqual(recommended(.appleSilicon, 32), ["whisper-large-v3-turbo"])
        XCTAssertFalse(fits(.appleSilicon, 32).values.contains(.tooHeavy))
    }

    func testIntel8And16GBAvoidLargeModels() {
        for ram: UInt64 in [8, 16, 32] {
            let result = fits(.intel, ram)
            XCTAssertEqual(recommended(.intel, ram), ["whisper-base"], "Intel \(ram) GB")
            XCTAssertEqual(result["whisper-small-compressed"], .worksWell, "Intel \(ram) GB")
            XCTAssertEqual(result["whisper-large-v3-turbo-compressed"], .tooHeavy, "Intel \(ram) GB")
            XCTAssertEqual(result["whisper-large-v3-turbo"], .tooHeavy, "Intel \(ram) GB")
        }
    }

    func testTooHeavyModelsCarryAReason() {
        let profile = HardwareProfile(chip: .intel, memoryBytes: 8 * gb, freeDiskBytes: plentyOfDisk)
        let assessments = LocalModelRecommender.assess(on: profile)
        for assessment in assessments {
            if assessment.fit == .tooHeavy {
                XCTAssertNotNil(assessment.warning, assessment.model.id)
            } else {
                XCTAssertNil(assessment.warning, assessment.model.id)
            }
        }
        let intelWarning = assessments.first { $0.model.id == "whisper-large-v3-turbo-compressed" }?.warning ?? ""
        XCTAssertTrue(intelWarning.contains("Neural Engine"))
    }

    func testSmallMacs() {
        // 4 GB: only Tiny is comfortable.
        XCTAssertEqual(recommended(.appleSilicon, 4), ["whisper-tiny"])
        // Below every model's minimum: all too heavy, nothing recommended
        // (each is still installable from the "Too heavy" group).
        XCTAssertTrue(recommended(.appleSilicon, 2).isEmpty)
        XCTAssertTrue(fits(.appleSilicon, 2).values.allSatisfy { $0 == .tooHeavy })
    }

    func testDiskSpaceIsReportedSeparately() {
        let profile = HardwareProfile(chip: .appleSilicon, memoryBytes: 16 * gb, freeDiskBytes: 300 << 20)
        let assessments = LocalModelRecommender.assess(on: profile)
        // Hardware fit is unchanged by a full disk…
        XCTAssertEqual(assessments.first { $0.fit == .recommended }?.model.id, "whisper-large-v3-turbo-compressed")
        // …but every model needs more than 300 MB plus headroom.
        for assessment in assessments {
            XCTAssertFalse(assessment.hasEnoughDisk, assessment.model.id)
            XCTAssertNotNil(assessment.diskWarning, assessment.model.id)
        }

        let unknownDisk = HardwareProfile(chip: .appleSilicon, memoryBytes: 16 * gb, freeDiskBytes: nil)
        XCTAssertTrue(LocalModelRecommender.assess(on: unknownDisk).allSatisfy(\.hasEnoughDisk))
    }

    func testCurrentHardwareIsReadable() {
        let profile = HardwareProfile.current(storageURL: FileManager.default.temporaryDirectory)
        XCTAssertGreaterThan(profile.memoryBytes, 0)
        XCTAssertNotNil(profile.freeDiskBytes)
    }

    func testFormatGB() {
        XCTAssertEqual(LocalModelRecommender.formatGB(16 * gb), "16 GB")
        XCTAssertEqual(LocalModelRecommender.formatGB(gb + gb / 2), "1.5 GB")
    }
}
