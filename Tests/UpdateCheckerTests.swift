import XCTest
@testable import TypesterCore

final class UpdateCheckerTests: XCTestCase {

    func testNormalizeTagStripsPrefix() {
        XCTAssertEqual(UpdateVersioning.normalizeTag("v1.5.0"), "1.5.0")
        XCTAssertEqual(UpdateVersioning.normalizeTag("V1.5.0"), "1.5.0")
        XCTAssertEqual(UpdateVersioning.normalizeTag(" 1.5.0 "), "1.5.0")
    }

    func testCompareVersions() {
        XCTAssertEqual(UpdateVersioning.compare("1.4.0", "1.5.0"), .ascending)
        XCTAssertEqual(UpdateVersioning.compare("1.5.0", "1.5.0"), .same)
        XCTAssertEqual(UpdateVersioning.compare("1.5.1", "1.5.0"), .descending)
        XCTAssertEqual(UpdateVersioning.compare("1.5", "1.5.0"), .same)
        XCTAssertEqual(UpdateVersioning.compare("v1.4.0", "1.5.0"), .ascending)
    }

    func testIsNewer() {
        XCTAssertTrue(UpdateVersioning.isNewer(latest: "1.5.0", than: "1.4.0"))
        XCTAssertFalse(UpdateVersioning.isNewer(latest: "1.5.0", than: "1.5.0"))
        XCTAssertFalse(UpdateVersioning.isNewer(latest: "1.4.0", than: "1.5.0"))
    }

    func testStableSigningMigrationBoundary() {
        XCTAssertTrue(
            StableSigningMigration.crossesSigningIdentityBoundary(
                current: "1.15.2",
                target: "1.16.1"
            )
        )
        XCTAssertFalse(
            StableSigningMigration.crossesSigningIdentityBoundary(
                current: "1.16.0",
                target: "1.16.1"
            )
        )
        XCTAssertFalse(
            StableSigningMigration.crossesSigningIdentityBoundary(
                current: "1.15.2",
                target: "1.15.3"
            )
        )
    }

    func testStableSigningPostUpgradeNoticeRequiresConfiguredKeyAndMissingAccess() {
        XCTAssertTrue(
            StableSigningMigration.shouldShowPostUpgradeNotice(
                hasConfiguredAPIKey: true,
                accessibilityTrusted: false,
                noticeAlreadyShown: false
            )
        )
        XCTAssertFalse(
            StableSigningMigration.shouldShowPostUpgradeNotice(
                hasConfiguredAPIKey: false,
                accessibilityTrusted: false,
                noticeAlreadyShown: false
            )
        )
        XCTAssertFalse(
            StableSigningMigration.shouldShowPostUpgradeNotice(
                hasConfiguredAPIKey: true,
                accessibilityTrusted: true,
                noticeAlreadyShown: false
            )
        )
        XCTAssertFalse(
            StableSigningMigration.shouldShowPostUpgradeNotice(
                hasConfiguredAPIKey: true,
                accessibilityTrusted: false,
                noticeAlreadyShown: true
            )
        )
    }

    func testStableSigningGuidanceIncludesObservedKeychainActions() {
        XCTAssertTrue(
            StableSigningMigration.keychainAuthorizationGuidance.contains("Mac login password")
        )
        XCTAssertTrue(
            StableSigningMigration.keychainAuthorizationGuidance.contains("Always Allow")
        )
        XCTAssertTrue(
            StableSigningMigration.keychainAuthorizationGuidance.contains("not Allow Once")
        )
    }

    func testParseReleasePrefersTypesterDMG() {
        let json: [String: Any] = [
            "tag_name": "v1.5.0",
            "html_url": "https://github.com/ahmadghaisanfad2/alir/releases/tag/v1.5.0",
            "assets": [
                [
                    "name": "notes.txt",
                    "browser_download_url": "https://example.com/notes.txt"
                ],
                [
                    "name": "Other.dmg",
                    "browser_download_url": "https://example.com/Other.dmg"
                ],
                [
                    "name": "Typester-1.5.0.dmg",
                    "browser_download_url": "https://example.com/Typester-1.5.0.dmg"
                ]
            ]
        ]

        let release = GitHubReleaseInfo.parse(json: json)
        XCTAssertEqual(release?.tagName, "v1.5.0")
        XCTAssertEqual(release?.dmgDownloadURL?.absoluteString, "https://example.com/Typester-1.5.0.dmg")
    }

    func testParseReleasePrefersAlirDMG() {
        let json: [String: Any] = [
            "tag_name": "v1.26.0",
            "assets": [
                ["name": "Alir-1.26.0.dmg", "browser_download_url": "https://example.com/Alir-1.26.0.dmg"],
                ["name": "Other.dmg", "browser_download_url": "https://example.com/Other.dmg"],
            ]
        ]
        XCTAssertEqual(
            GitHubReleaseInfo.parse(json: json)?.dmgDownloadURL?.absoluteString,
            "https://example.com/Alir-1.26.0.dmg"
        )
    }

    /// Typester ≤1.25.16 picked the first `typester*` DMG, else the last DMG.
    /// Releases after the rename ship exactly one DMG named Alir-x.y.z.dmg
    /// (plus non-DMG assets), which those clients must still select.
    func testLegacyClientRuleStillSelectsTheRenamedDMG() {
        func legacyPick(_ names: [String]) -> String? {
            var picked: String?
            for name in names where name.lowercased().hasSuffix(".dmg") {
                picked = name
                if name.lowercased().hasPrefix("typester") { break }
            }
            return picked
        }
        let assets = ["Install Alir.txt", "Alir-1.26.0.dmg", "checksums.txt"]
        XCTAssertEqual(legacyPick(assets), "Alir-1.26.0.dmg")

        let json: [String: Any] = [
            "tag_name": "v1.26.0",
            "assets": assets.map { ["name": $0, "browser_download_url": "https://example.com/\($0)"] }
        ]
        XCTAssertEqual(
            GitHubReleaseInfo.parse(json: json)?.dmgDownloadURL?.lastPathComponent,
            legacyPick(assets)
        )
    }

    func testOutcomeUpToDate() throws {
        let payload: [String: Any] = [
            "tag_name": "v1.5.0",
            "html_url": "https://example.com/release",
            "assets": [
                [
                    "name": "Typester-1.5.0.dmg",
                    "browser_download_url": "https://example.com/Typester-1.5.0.dmg"
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let outcome = UpdateChecker.outcome(
            data: data,
            response: HTTPURLResponse(
                url: URL(string: "https://api.github.com")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ),
            error: nil,
            currentVersion: "1.5.0"
        )

        guard case .upToDate(let current, let latest) = outcome else {
            return XCTFail("Expected upToDate, got \(outcome)")
        }
        XCTAssertEqual(current, "1.5.0")
        XCTAssertEqual(latest, "1.5.0")
    }

    func testOutcomeUpdateAvailable() throws {
        let payload: [String: Any] = [
            "tag_name": "v1.6.0",
            "html_url": "https://example.com/release",
            "assets": [
                [
                    "name": "Typester-1.6.0.dmg",
                    "browser_download_url": "https://example.com/Typester-1.6.0.dmg"
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let outcome = UpdateChecker.outcome(
            data: data,
            response: HTTPURLResponse(
                url: URL(string: "https://api.github.com")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            ),
            error: nil,
            currentVersion: "1.5.0"
        )

        guard case .updateAvailable(let current, let latest, let dmgURL, _) = outcome else {
            return XCTFail("Expected updateAvailable, got \(outcome)")
        }
        XCTAssertEqual(current, "1.5.0")
        XCTAssertEqual(latest, "1.6.0")
        XCTAssertEqual(dmgURL.absoluteString, "https://example.com/Typester-1.6.0.dmg")
    }

    func testOutcomeNoRelease() {
        let outcome = UpdateChecker.outcome(
            data: Data(),
            response: HTTPURLResponse(
                url: URL(string: "https://api.github.com")!,
                statusCode: 404,
                httpVersion: nil,
                headerFields: nil
            ),
            error: nil,
            currentVersion: "1.5.0"
        )
        XCTAssertEqual(outcome, .noRelease)
    }

    func testGithubConstantsPointAtFork() {
        XCTAssertTrue(githubURL.contains("ahmadghaisanfad2/alir"))
        XCTAssertTrue(githubReleasesAPIURL.contains("ahmadghaisanfad2/alir/releases/latest"))
    }
}
