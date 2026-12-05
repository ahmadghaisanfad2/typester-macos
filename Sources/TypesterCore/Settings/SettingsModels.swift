import SwiftUI
import AppKit
import AVFoundation
import TypesterCore

// MARK: - Permissions

/// Microphone / Accessibility grant state, polled while Settings is open.
final class SettingsPermissionsModel: ObservableObject {
    @Published private(set) var microphoneGranted = false
    @Published private(set) var accessibilityGranted = false

    var allGranted: Bool { microphoneGranted && accessibilityGranted }

    func refresh() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = TextPaster.checkAccessibilityPermission()
        if mic != microphoneGranted { microphoneGranted = mic }
        if ax != accessibilityGranted { accessibilityGranted = ax }
    }

    func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.microphoneGranted = granted
            }
        }
    }
}

// MARK: - API key drafts

/// Unsaved API key text per provider. Lives with the window (not the pane) so
/// a half-typed key survives switching panes, as it always has.
final class APIKeyDrafts: ObservableObject {
    @Published var inputs: [STTProviderType: String] = [:]
    @Published var shown: [STTProviderType: Bool] = [:]
    /// The stored key once the user asks to see it, per provider: the field
    /// itself starts empty, so "has text" only means "there is something to
    /// save" once it differs from this.
    @Published var revealed: [STTProviderType: String] = [:]

    func input(for provider: STTProviderType) -> Binding<String> {
        Binding(
            get: { self.inputs[provider] ?? "" },
            set: { self.inputs[provider] = $0 }
        )
    }

    func isShown(for provider: STTProviderType) -> Binding<Bool> {
        Binding(
            get: { self.shown[provider] ?? false },
            set: { self.shown[provider] = $0 }
        )
    }

    func clear(_ provider: STTProviderType) {
        inputs[provider] = ""
        revealed[provider] = nil
    }
}

// MARK: - Updates

/// Manual update checks and in-app install, with the status line General shows.
final class SettingsUpdateController: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var isChecking = false

    func checkForUpdates() {
        isChecking = true
        status = "Checking for updates…"

        // Strong captures on purpose: the result (and its alert) must still
        // arrive if the Settings window closes while the check is running.
        UpdateChecker.shared.checkForUpdates { outcome in
            self.isChecking = false
            self.handleOutcome(outcome)
        }
    }

    /// The menu's "Install update" item: install the pending release, or look
    /// for one first.
    func handleInstallRequest() {
        if let pending = AppUpdater.shared.pending {
            confirmInstall(latest: pending.latest, dmgURL: pending.dmgURL, current: appVersion)
        } else {
            checkForUpdates()
        }
    }

    private func handleOutcome(_ outcome: UpdateCheckOutcome) {
        switch outcome {
        case .upToDate(let current, let latest):
            status = "You're up to date (\(current); latest \(latest))."
            presentAlert(
                title: "You're up to date",
                message: "Alir \(current) is the latest release."
            )

        case .updateAvailable(let current, let latest, let dmgURL, _):
            status = "Update \(latest) available."
            AppUpdater.shared.pending = PendingUpdate(latest: latest, dmgURL: dmgURL)
            confirmInstall(latest: latest, dmgURL: dmgURL, current: current)

        case .noRelease:
            status = "No releases found on GitHub yet."
            presentAlert(
                title: "No releases found",
                message: "This fork has no published GitHub releases yet. Build a DMG locally and publish with scripts/publish-release.sh."
            )

        case .noDMGAsset(let latest):
            status = "Release \(latest) has no DMG asset."
            presentAlert(
                title: "DMG not found",
                message: "Release \(latest) exists but has no .dmg asset. Open \(githubReleasesPageURL) to inspect the release."
            )

        case .failure(let message):
            status = "Update check failed."
            presentAlert(title: "Update check failed", message: message)
        }
    }

    /// In-app update: download, replace the running app, relaunch. Permissions
    /// and settings carry over because every build shares one signing identity.
    private func confirmInstall(latest: String, dmgURL: URL, current: String) {
        guard AppUpdater.shared.isUpdateSupportedForCurrentInstall() else {
            status = "Update \(latest) available — manual install needed."
            let alert = NSAlert()
            alert.messageText = "Update available"
            alert.informativeText = "Alir \(latest) is available (you have \(current)), but Alir is running from a folder it cannot update in place. Download the DMG and move Alir to /Applications."
            alert.alertStyle = .informational
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn, let url = URL(string: githubReleasesPageURL) {
                NSWorkspace.shared.open(url)
            }
            return
        }

        let alert = NSAlert()
        alert.messageText = "Update to Alir \(latest)?"
        if StableSigningMigration.crossesSigningIdentityBoundary(
            current: current,
            target: latest
        ) {
            alert.informativeText = "Alir downloads the update, installs it in place, and relaunches. This update introduces a stable signing identity, so the old authorization does not transfer automatically. \(StableSigningMigration.keychainAuthorizationGuidance) Then remove and re-add Alir in Privacy & Security → Accessibility. Future updates keep these grants."
        } else {
            alert.informativeText = "Alir downloads the update, installs it in place, and relaunches. Your settings and API keys stay on this Mac."
        }
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        guard alert.runModal() == .alertFirstButtonReturn else {
            status = "Update \(latest) available — postponed."
            return
        }
        installUpdate(from: dmgURL, latest: latest)
    }

    private func installUpdate(from url: URL, latest: String) {
        isChecking = true
        status = "Downloading update…"
        AppUpdater.shared.install(
            from: url,
            status: { text in
                self.status = text
            },
            completion: { result in
                self.isChecking = false
                switch result {
                case .success:
                    self.status = "Update \(latest) installed — relaunching…"
                case .failure(let error):
                    self.status = "Update failed."
                    self.presentAlert(
                        title: "Update failed",
                        message: error.localizedDescription + "\n\nYou can also install manually from the releases page."
                    )
                }
            }
        )
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
