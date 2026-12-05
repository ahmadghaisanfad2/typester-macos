import Cocoa
import SwiftUI
import Carbon.HIToolbox
import AVFoundation
import CoreAudio
import ServiceManagement
import TypesterCore

/// A finished session's audio and target app, taken when the session ends so
/// its history entry is right even when the paste waits for cleanup.
private struct SessionRecording {
    let pcm: Data
    let appName: String
    let sampleRate: Double
}

/// What happens once a transcript is ready to paste.
private enum TranscriptDelivery {
    /// Live dictation; `saveHistory` ends the session. `targetApp` is set
    /// only when cleanup delays the paste: the app dictated into, so the text
    /// still lands there if the user switched apps while it was being cleaned.
    case dictation(saveHistory: Bool, recording: SessionRecording?, targetApp: pid_t?)
    /// A history entry transcribed again.
    case retranscription(entryID: UUID?)
}

public class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var teachWindow: NSWindow?
    private var permissionRecoveryWindow: NSWindow?
    private var didOfferPostUpdateRecovery = false

    private let audioRecorder = AudioRecorder()
    private let textPaster = TextPaster()
    private let automaticCorrectionMonitor = AutomaticCorrectionMonitor()
    private let historyStore = TranscriptHistoryStore.shared
    // The audio render thread reads this while a provider switch can replace it on main.
    private let sttProviderLock = NSLock()
    private var lockedSTTProvider: STTProvider!
    private var sttProvider: STTProvider! {
        get { sttProviderLock.withLock { lockedSTTProvider } }
        set { sttProviderLock.withLock { lockedSTTProvider = newValue } }
    }
    private var lastTranscript = ""

    private func createSTTProvider() -> STTProvider {
        switch SettingsStore.shared.sttProvider {
        case .soniox:
            switch SettingsStore.shared.sonioxMode {
            case .realtime:
                return SonioxClient()
            case .async:
                return SonioxAsyncClient()
            }
        case .deepgram:
            return DeepgramClient()
        case .openai:
            return OpenAIClient()
        case .openrouter:
            return OpenRouterClient()
        case .xai:
            switch SettingsStore.shared.xaiMode {
            case .realtime:
                return XaiClient()
            case .async:
                return XaiAsyncClient()
            }
        case .local:
            return LocalWhisperClient()
        }
    }

    private var isRecording = false
    private var sessionDiscarded = false
    private var accumulatedText = ""
    private var lastInterimText = ""
    private let transcriptAssembler = TranscriptSessionAssembler()
    private let sessionAudioPCM = AudioSessionBuffer()
    /// Audio since the last successful paste-on-pause checkpoint.
    private let uncommittedAudioPCM = AudioSessionBuffer()
    private var sessionAppName = ""
    /// The app the current session dictates into (see `TranscriptDelivery`).
    private var sessionAppPID: pid_t?
    private var sessionSampleRate: Double = 16_000
    /// Uptime when the press-to-speak key started the current recording.
    private var pressActivatedAt: TimeInterval?
    private var sessionPastedText = ""
    /// Finished transcripts on their way to the paste, in dictation order;
    /// some may still be with the cleanup model. Flushed whenever a session
    /// starts, is discarded or fails, so nothing waits across sessions.
    private lazy var deliveryQueue = TranscriptDeliveryQueue<TranscriptDelivery> { [weak self] text, delivery in
        self?.finishDelivery(text, delivery)
    }
    private var isRetranscribing = false
    private var retranscribeEntryID: UUID?
    private var pendingFinalizeWorkItem: DispatchWorkItem?
    /// When the last stop handed the session to the provider to finish.
    /// Starting again before that lands would cancel the finalize and lose the
    /// previous dictation, so starts wait for it — up to a grace period, so a
    /// provider that never answers can not lock dictation out.
    private var finalizeRequestedAt: Date?
    private static let finalizeGracePeriod: TimeInterval = 8
    private let recoveryLock = NSLock()
    private var recoveryPendingChunks: [Data] = []
    private var recoveryGeneration: UInt = 0
    private var recoveryAttempt = 0
    private var isRecoveringConnection = false
    private var recoveryWorkItem: DispatchWorkItem?
    private var recoveryTimeoutWorkItem: DispatchWorkItem?
    private var recoveryReplayWorkItem: DispatchWorkItem?
    private var stopRequestedDuringRecovery = false
    private var normalIcon: NSImage?
    private var recordingIcon: NSImage?
    private let subtitleOverlay = SubtitleOverlay.shared

    public override init() {
        super.init()
        subtitleOverlay.onCancel = { [weak self] in
            self?.cancelActiveTranscription()
        }
        textPaster.onPasteObserved = { [weak self] observation in
            guard SettingsStore.shared.automaticDictionaryLearningEnabled else { return }
            self?.automaticCorrectionMonitor.begin(observation)
        }
        automaticCorrectionMonitor.onCorrections = { corrections in
            var learned: [DetectedCorrection] = []
            for correction in corrections {
                if SettingsStore.shared.addAutomaticCorrection(
                    wrong: correction.wrong,
                    right: correction.right
                ) {
                    learned.append(correction)
                }
            }
            // Only confirm corrections that actually entered the dictionary;
            // duplicates stay silent. The toast itself is optional.
            guard !learned.isEmpty,
                  SettingsStore.shared.showLearningHUD else { return }
            LearningHUD.shared.show(corrections: learned)
        }
    }

    // MARK: - App lifecycle

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Before any window or the HUD exists, so nothing renders in the
        // wrong appearance first.
        AppearanceController.shared.start()
        // Create the Local model store on the main thread (its published state
        // only changes there) and pick up models installed in earlier runs.
        _ = LocalModelStore.shared
        _ = LocalModelStore.cleanup
        sttProvider = createSTTProvider()
        setupIcons()
        setupStatusItem()
        setupHotkey()
        setupEscapeInterceptor()
        setupPressKeyMonitor()
        setupAudioPipeline()
        setupPasteSuppression()
        setupAccessibilityTrustMonitoring()
        setupFloatingPill()
        // Folds any pre-1.25.6 per-provider Keychain items into the single
        // payload before anything asks whether a key is configured.
        SettingsStore.shared.migrateAPIKeyStorageIfNeeded()
        // Keys are stored but macOS would not hand them over: ask now, with the
        // dialog macOS wanted to show, instead of sending the user to Settings
        // to find a button.
        if SettingsStore.shared.shouldAutoPromptForKeychainAccess {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SettingsStore.shared.promptForKeychainAccessIfBlocked()
            }
        }

        if let latest = historyStore.entries.first(where: { $0.hasText }) {
            lastTranscript = latest.text
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged),
            name: .settingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(automaticDictionaryLearningChanged),
            name: .automaticDictionaryLearningChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(accessibilityTrustChanged(_:)),
            name: .accessibilityTrustChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(floatingPillVisibilityChanged),
            name: .floatingPillVisibilityChanged,
            object: nil
        )
        // HotkeyManager re-registers on binding changes itself; the menu only
        // needs to show the new (or newly refused) shortcuts.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hotkeyHintsChanged),
            name: .hotkeyBindingsChanged,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hotkeyHintsChanged),
            name: .hotkeyRegistrationChanged,
            object: nil
        )

        // Show onboarding when the provider has no API key, OR when mic /
        // Accessibility are still missing (reinstall keeps the key in Keychain
        // but TCC grants do not always survive). Users finish both permissions
        // in the front — not after a dead hotkey. Reading the existing key may
        // trigger macOS's one-time Keychain prompt after the stable-signing
        // migration; the follow-up notice explains that prompt.
        // QA-only environment hooks bypass that read so the migration notice
        // and paste-learning path can be verified without modifying Keychain.
        let environment = ProcessInfo.processInfo.environment
        let isQALaunch = environment["TYPESTER_FORCE_STABLE_SIGNING_MIGRATION_NOTICE"] == "1"
            || environment["TYPESTER_QA_PASTE"] != nil
        let hasConfiguredAPIKey = isQALaunch || isProviderConfigured()
        let microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let accessibilityGranted = TextPaster.checkAccessibilityPermission()
        let needsPermissionSetup = PermissionSetup.shouldShowOnboarding(
            hasAPIKey: hasConfiguredAPIKey,
            microphoneGranted: microphoneGranted,
            accessibilityGranted: accessibilityGranted
        )
        // Lost grant after an update → recovery panel (one click). Never
        // granted / incomplete first run → onboarding, which is clearer.
        let lostPreviouslyGrantedAccessibility =
            accessibilityGranted == false
            && PermissionRecovery.lastKnownAccessibilityTrusted()

        if !hasConfiguredAPIKey {
            showOnboarding()
        } else if needsPermissionSetup && !lostPreviouslyGrantedAccessibility {
            showOnboarding()
        } else {
            updateMonitoringMode()
            offerPermissionRecoveryAfterUpdateIfNeeded()
        }
        scheduleStableSigningMigrationNoticeIfNeeded(
            hasConfiguredAPIKey: hasConfiguredAPIKey
        )

        // Do not touch the activation policy at launch unless the Dock
        // setting requires promoting from the LSUIElement default. Flipping
        // the policy during applicationDidFinishLaunching (e.g. demoting
        // after onboarding promoted to .regular while its window is not yet
        // visible) leaves the status item rendering blank on macOS 27.
        if SettingsStore.shared.showInDock {
            updateActivationPolicy()
        }

        // Silent background check for a newer GitHub release (throttled).
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.autoCheckForUpdates()
        }

        // Typester → Alir rename housekeeping (login item, stale bundle).
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.finishLegacyBundleMigration()
        }

        applyDebugOverrides()
    }

    /// After the Typester → Alir rename: re-registers Launch at Login if the
    /// updater moved the bundle, and sends a leftover Typester.app next to
    /// this Alir.app to the Trash so only one copy with this bundle
    /// identifier remains. Grants are tied to the bundle identifier and code
    /// signature, not the path, so nothing needs re-approving.
    private func finishLegacyBundleMigration() {
        LegacyBundleMigration.refreshLoginItemIfNeeded()

        let running = Bundle.main.bundleURL
        guard let legacy = LegacyBundleMigration.legacySiblingToRetire(
            runningBundleURL: running,
            runningVersion: appVersion,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.typester.app"
        ) else { return }

        // Never pull the bundle out from under a copy that is still running.
        let legacyPath = legacy.standardizedFileURL.path
        let stillRunning = NSRunningApplication
            .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.typester.app")
            .contains { $0.bundleURL?.standardizedFileURL.path == legacyPath }
        guard !stillRunning else {
            Debug.log("legacy bundle \(legacyPath) is running; leaving it in place")
            return
        }

        // Launch at Login may still point at the old copy.
        if #available(macOS 13.0, *), SMAppService.mainApp.status == .enabled {
            UserDefaults.standard.set(true, forKey: LegacyBundleMigration.loginItemNeedsRefreshDefaultsKey)
        }
        do {
            try FileManager.default.trashItem(at: legacy, resultingItemURL: nil)
            Debug.log("moved legacy bundle \(legacyPath) to the Trash")
        } catch {
            Debug.log("could not trash legacy bundle \(legacyPath): \(error.localizedDescription)")
        }
        LegacyBundleMigration.refreshLoginItemIfNeeded()
    }

    private func autoCheckForUpdates() {
        guard UpdateCheckSchedule.shouldAutoCheck(lastCheck: UpdateCheckSchedule.lastCheck()) else {
            return
        }
        UpdateCheckSchedule.recordCheck()
        UpdateChecker.shared.checkForUpdates { outcome in
            guard case .updateAvailable(_, let latest, let dmgURL, _) = outcome else { return }
            Debug.log("Background update check found \(latest)")
            AppUpdater.shared.pending = PendingUpdate(latest: latest, dmgURL: dmgURL)
            self.rebuildMenu()
            NotificationCenter.default.post(name: .updateDiscovered, object: nil)
        }
    }

    // MARK: - Demo overrides (screenshot/verification aid)

    /// Environment-driven hooks used for automated visual checks:
    /// TYPESTER_APPEARANCE=dark|light, TYPESTER_FAKE_TRANSCRIPT=…,
    /// TYPESTER_DEMO=settings|onboarding|teach|pill, TYPESTER_PILL_MODE=live|start|processing|reconnecting|collapsed|hover,
    /// TYPESTER_PANE=<settings pane>, TYPESTER_SNAPSHOT=/path.png,
    /// TYPESTER_QA_PASTE=… (exercise the real paste/learning path after launch),
    /// TYPESTER_FORCE_STABLE_SIGNING_MIGRATION_NOTICE=1 (render the migration alert),
    /// TYPESTER_INSTALL_UPDATE=/path/to/Alir-x.y.z.dmg (self-update E2E test).
    private func applyDebugOverrides() {
        let env = ProcessInfo.processInfo.environment

        if let appearance = env["TYPESTER_APPEARANCE"] {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let fake = env["TYPESTER_FAKE_TRANSCRIPT"], !fake.isEmpty {
            lastTranscript = fake
        }
        if let qaPaste = env["TYPESTER_QA_PASTE"], !qaPaste.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.textPaster.paste(qaPaste, observeCorrections: true)
            }
        }
        if let dmgPath = env["TYPESTER_INSTALL_UPDATE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                Debug.log("TYPESTER_INSTALL_UPDATE: installing from \(dmgPath)")
                AppUpdater.shared.install(
                    from: URL(fileURLWithPath: dmgPath),
                    status: { Debug.log("update: \($0)") },
                    completion: { result in
                        if case .failure(let error) = result {
                            Debug.log("TYPESTER_INSTALL_UPDATE failed: \(error.localizedDescription)")
                        }
                    }
                )
            }
        }

        let snapshotPath = env["TYPESTER_SNAPSHOT"]
        switch env["TYPESTER_DEMO"] {
        case "settings":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.openSettings()
                if let snapshotPath { self.scheduleSnapshot(of: \.settingsWindow, to: snapshotPath) }
            }
        case "onboarding":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.showOnboarding()
                if let snapshotPath { self.scheduleSnapshot(of: \.onboardingWindow, to: snapshotPath) }
            }
        case "teach":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.openTeachDictionary()
                if let snapshotPath { self.scheduleSnapshot(of: \.teachWindow, to: snapshotPath) }
            }
        case "pill":
            let mode = env["TYPESTER_PILL_MODE"] ?? "live"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.demoPill(mode: mode) }
            if let snapshotPath {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    self.subtitleOverlay.snapshotContentForDebug(to: snapshotPath)
                    NSApp.terminate(self)
                }
            }
        default:
            break
        }
    }

    /// Renders a demo window's content view to PNG (no screen-recording permission needed).
    private func scheduleSnapshot(of keyPath: ReferenceWritableKeyPath<AppDelegate, NSWindow?>, to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let window = self[keyPath: keyPath] else { return }
            Self.snapshot(window: window, to: path)
            NSApp.terminate(self)
        }
    }

    static func snapshot(window: NSWindow, to path: String) {
        guard let contentView = window.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let bounds = contentView.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(bounds.width) * 2,
                pixelsHigh: Int(bounds.height) * 2,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else { return }
        rep.size = bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        contentView.cacheDisplay(in: bounds, to: rep)
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            Debug.log("Snapshot written to \(path)")
        }
    }

    /// Renders a SwiftUI view offscreen (no layer, so `cacheDisplay` draws it).
    static func snapshot<V: View>(view: V, size: CGSize, to path: String) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(bounds.width) * 2,
            pixelsHigh: Int(bounds.height) * 2,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = bounds.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        host.cacheDisplay(in: bounds, to: rep)
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            Debug.log("View snapshot written to \(path)")
        }
    }

    private func demoPill(mode: String) {
        if mode == "collapsed" {
            subtitleOverlay.demoCollapsedPill()
            return
        }
        let notesIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app")
        if mode == "hover" {
            // Reproduce the real flow: resting pill grows into the caption with
            // the hover actions showing.
            subtitleOverlay.demoCollapsedPill()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.subtitleOverlay.show(appName: "Notes", appIcon: notesIcon)
                self.subtitleOverlay.updateFinal("ship the release candidate tomorrow")
                self.subtitleOverlay.viewModel.isHovering = true
            }
            return
        }
        subtitleOverlay.show(appName: "Notes", appIcon: notesIcon)
        switch mode {
        case "processing":
            subtitleOverlay.showProcessing()
        case "reconnecting":
            subtitleOverlay.showReconnecting()
        case "start":
            // Just started: icon + app name, no words yet.
            subtitleOverlay.updateLevel(0.5)
        default:
            subtitleOverlay.updateLevel(0.5)
            subtitleOverlay.updateFinal("ship the ")
            subtitleOverlay.updateInterim("release candidate tomorrow")
        }
    }

    private func setupPasteSuppression() {
        textPaster.onPasteSimulationBegin = {
            PressKeyMonitor.shared.suppress()
        }
        textPaster.onPasteSimulationEnd = {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                PressKeyMonitor.shared.unsuppress()
            }
        }
    }

    /// Setup is done for the chosen provider: a saved key for the cloud
    /// providers. Choosing Local counts even before a model is downloaded, so
    /// onboarding does not come back on every launch; dictating then opens
    /// Settings → Models.
    private func isProviderConfigured() -> Bool {
        let provider = SettingsStore.shared.sttProvider
        return !provider.requiresAPIKey || SettingsStore.shared.hasAPIKey(for: provider)
    }

    /// The chosen provider can transcribe right now (key saved, or a Local
    /// model installed and active).
    private func isProviderReady() -> Bool {
        SettingsStore.shared.isProviderReady(SettingsStore.shared.sttProvider)
    }

    /// Settings, opened where the missing piece is set up: the Models pane for
    /// Local, the last pane (as before) otherwise.
    private func openSettingsForMissingProviderSetup() {
        if SettingsStore.shared.sttProvider.requiresAPIKey {
            openSettings()
        } else {
            showSettings(pane: .models)
        }
    }

    private func scheduleStableSigningMigrationNoticeIfNeeded(hasConfiguredAPIKey: Bool) {
        let defaults = UserDefaults.standard
        let forceNotice = ProcessInfo.processInfo.environment[
            "TYPESTER_FORCE_STABLE_SIGNING_MIGRATION_NOTICE"
        ] == "1"
        guard StableSigningMigration.shouldShowPostUpgradeNotice(
            hasConfiguredAPIKey: hasConfiguredAPIKey || forceNotice,
            accessibilityTrusted: forceNotice
                ? false
                : TextPaster.checkAccessibilityPermission(),
            noticeAlreadyShown: forceNotice
                ? false
                : defaults.bool(forKey: StableSigningMigration.noticeShownDefaultsKey)
        ) else { return }

        // Mark before scheduling so a second launch cannot enqueue a duplicate.
        if !forceNotice {
            defaults.set(true, forKey: StableSigningMigration.noticeShownDefaultsKey)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.showStableSigningMigrationNotice()
        }
    }

    private func showStableSigningMigrationNotice() {
        let alert = NSAlert()
        alert.messageText = "Finish the one-time \(AppBrand.name) upgrade"
        alert.informativeText = "\(AppBrand.name) (formerly \(AppBrand.legacyName)) now uses a stable signing identity, so the old authorization does not transfer automatically. \(StableSigningMigration.keychainAuthorizationGuidance) Then open Accessibility settings, remove the old \(AppBrand.legacyName) entry if present, add \(Bundle.main.bundlePath), turn it on, and relaunch \(AppBrand.name)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Later")

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .floating
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
        alert.window.orderFrontRegardless()

        if alert.runModal() == .alertFirstButtonReturn {
            TextPaster.openAccessibilitySettings()
        }
        updateActivationPolicy()
    }

    @objc private func settingsChanged() {
        HotkeyManager.shared.registerHotkey()
        updateMonitoringMode()
        updateSTTProvider()
        rebuildMenu()
        updateActivationPolicy()
        subtitleOverlay.refreshFloatingPresence()
    }

    @objc private func floatingPillVisibilityChanged() {
        subtitleOverlay.refreshFloatingPresence()
    }

    @objc private func hotkeyHintsChanged() {
        rebuildMenu()
    }

    // MARK: - Floating pill

    private func setupFloatingPill() {
        subtitleOverlay.onToggle = { [weak self] in
            self?.toggleRecording()
        }
        subtitleOverlay.onStop = { [weak self] in
            self?.stopRecording()
        }
        subtitleOverlay.onCancel = { [weak self] in
            self?.cancelActiveTranscription()
        }
        subtitleOverlay.refreshFloatingPresence()
    }

    // MARK: - Accessibility recovery

    private func setupAccessibilityTrustMonitoring() {
        AccessibilityTrustMonitor.shared.start()
        PermissionRecovery.resetSessionDismissal()
    }

    /// When Accessibility was trusted before and is missing now (post-update TCC reset),
    /// show the one-click recovery sheet instead of leaving the hotkey silently dead.
    private func offerPermissionRecoveryAfterUpdateIfNeeded() {
        guard !didOfferPostUpdateRecovery else { return }

        let currentlyTrusted = TextPaster.checkAccessibilityPermission()
        let lastKnownTrusted = PermissionRecovery.lastKnownAccessibilityTrusted()

        guard PermissionRecovery.shouldOfferRecoveryAfterUpdate(
            lastKnownTrusted: lastKnownTrusted,
            currentlyTrusted: currentlyTrusted
        ) else {
            PermissionRecovery.markAccessibilityTrusted(currentlyTrusted)
            return
        }

        // Keep lastKnownTrusted=true until access is restored so a quit-and-relaunch
        // without granting still surfaces the sheet (failed activation also recovers).
        didOfferPostUpdateRecovery = true
        PermissionRecovery.resetSessionDismissal()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.showPermissionRecovery()
        }
    }

    @objc private func accessibilityTrustChanged(_ note: Notification) {
        let trusted = (note.object as? Bool) ?? TextPaster.checkAccessibilityPermission()
        Debug.log("Accessibility trust changed trusted=\(trusted)")
        guard trusted else { return }
        // Re-arm event taps that need Accessibility without forcing a relaunch.
        DispatchQueue.main.async { [weak self] in
            self?.setupEscapeInterceptor()
            self?.updateMonitoringMode()
            self?.permissionRecoveryWindow?.close()
            self?.permissionRecoveryWindow = nil
        }
    }

    /// Blocks activation and surfaces recovery when Accessibility is missing.
    /// Returns false when the caller should not proceed.
    @discardableResult
    private func ensureAccessibilityForDictation() -> Bool {
        if TextPaster.checkAccessibilityPermission() {
            PermissionRecovery.markAccessibilityTrusted(true)
            return true
        }
        // Do not clear lastKnownTrusted here — a lost grant should keep offering
        // recovery on the next launch until the user restores access.
        Debug.log("Dictation blocked: Accessibility not trusted")
        if PermissionRecovery.shouldShowRecoveryOnFailedActivation(
            currentlyTrusted: false,
            alreadyDismissedThisSession: PermissionRecovery.recoveryDismissedForSession()
        ) {
            showPermissionRecovery()
        }
        return false
    }

    private func showPermissionRecovery() {
        if let window = permissionRecoveryWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = PermissionRecoveryView(
            onDismiss: { [weak self] in
                self?.permissionRecoveryWindow?.close()
                self?.permissionRecoveryWindow = nil
            },
            onRelaunch: {
                TextPaster.relaunchApp()
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Fix dictation access"
        // The view draws its own header, so hide the duplicate title bar text.
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        permissionRecoveryWindow = window
        presentUtilityWindow(window)
    }

    @objc private func automaticDictionaryLearningChanged() {
        if !SettingsStore.shared.automaticDictionaryLearningEnabled {
            automaticCorrectionMonitor.cancel()
        }
    }

    /// Keep the Dock presence in sync with the "Show in Dock" setting.
    /// The app launches as a menu-bar-only LSUIElement process; it must be
    /// .regular while any of its windows are open (text input needs it) or
    /// when the user opted into a permanent Dock icon.
    private func updateActivationPolicy() {
        let hasVisibleWindow = [settingsWindow, onboardingWindow, teachWindow]
            .contains { $0?.isVisible == true }
        let desired: NSApplication.ActivationPolicy =
            (SettingsStore.shared.showInDock || hasVisibleWindow) ? .regular : .accessory
        guard NSApp.activationPolicy() != desired else { return }
        if desired == .regular {
            setupMainMenu()
        }
        NSApp.setActivationPolicy(desired)
        // Reapply the icon after the policy flip: promoting an LSUIElement
        // process to .regular can leave the Dock tile rendering blank unless
        // the icon image is (re)set afterwards.
        if desired == .regular {
            setAppIcon()
        }
        // Policy flips can re-pin HUD windows to an old Space; ask overlays to reassert.
        SpaceFollowingWindow.notifyActivationPolicyDidChange()
    }

    private func updateSTTProvider() {
        // Keep the assembler's join style aligned with the active provider even
        // though the assembler is created once at launch.
        transcriptAssembler.updateJoinStyle(SettingsStore.shared.sttProvider.transcriptJoinStyle)

        switch SettingsStore.shared.sttProvider {
        case .soniox:
            switch SettingsStore.shared.sonioxMode {
            case .realtime:
                if sttProvider is SonioxClient { return }
            case .async:
                if sttProvider is SonioxAsyncClient { return }
            }
        case .deepgram:
            if sttProvider is DeepgramClient { return }
        case .openai:
            if sttProvider is OpenAIClient { return }
        case .openrouter:
            if sttProvider is OpenRouterClient { return }
        case .xai:
            switch SettingsStore.shared.xaiMode {
            case .realtime:
                if sttProvider is XaiClient { return }
            case .async:
                if sttProvider is XaiAsyncClient { return }
            }
        case .local:
            if sttProvider is LocalWhisperClient { return }
        }

        // Disconnect old provider
        sttProvider.disconnect()

        // Setup new provider with same callbacks
        sttProvider = createSTTProvider()
        setupSTTCallbacks()
        syncAudioSampleRate()
    }

    private func syncAudioSampleRate() {
        audioRecorder.targetSampleRate = SettingsStore.shared.sttProvider.audioSampleRate
    }

    private func setupSTTCallbacks() {
        sttProvider.onConnected = { [weak self] in
            Debug.log("STT connected, buffered audio flushed")
            self?.onSTTConnected()
        }

        sttProvider.onDisconnected = { [weak self] in
            guard let self = self else { return }
            if self.isRetranscribing {
                self.disarmEscapeCancel()
                self.subtitleOverlay.hide()
                self.audioRecorder.stopRecording()
                self.finishRetranscribe(success: false)
                return
            }
            if self.isConnectionRecoveryActive() {
                self.handleRecoveryDisconnect()
                return
            }
            if self.isRecording {
                self.beginConnectionRecovery()
            } else {
                self.disarmEscapeCancel()
                self.subtitleOverlay.hide()
                self.audioRecorder.stopRecording()
            }
        }

        sttProvider.onTranscript = { [weak self] text, isFinal in
            guard let self = self else { return }
            Debug.log("onTranscript: \"\(text)\" isFinal=\(isFinal)")
            if isFinal {
                self.transcriptAssembler.appendFinal(text)
                self.syncTranscriptState()
                if !self.isRetranscribing {
                    self.subtitleOverlay.updateFinal(text)
                }
            } else {
                self.transcriptAssembler.replaceInterim(text)
                self.syncTranscriptState()
                if !self.isRetranscribing {
                    self.subtitleOverlay.updateInterim(text)
                }
            }
        }

        sttProvider.onEndpoint = { [weak self] in
            guard let self = self else { return }
            // Default: keep accumulating through pauses; paste only on finalize (user stops).
            // Optional paste-on-pause pastes each endpoint utterance immediately.
            guard !self.isRetranscribing else { return }
            guard SettingsStore.shared.pasteOnPause else { return }
            self.pasteAccumulatedTranscript(saveHistory: false)
            self.subtitleOverlay.clearText()
        }

        sttProvider.onFinalized = { [weak self] in
            guard let self = self else { return }
            if self.sessionDiscarded {
                self.sessionDiscarded = false
                self.disarmEscapeCancel()
                self.subtitleOverlay.hide()
                self.sttProvider.disconnect()
                return
            }
            if self.isRetranscribing {
                self.handleRetranscribeFinalized()
                return
            }
            self.pasteAccumulatedTranscript(saveHistory: true)
            self.disarmEscapeCancel()
            self.subtitleOverlay.hide()
            self.sttProvider.disconnect()
        }

        sttProvider.onError = { [weak self] error in
            guard let self = self else { return }
            if self.isConnectionRecoveryActive() {
                self.handleRecoveryError(error)
                return
            }
            if self.sessionDiscarded {
                self.sessionDiscarded = false
                self.isRecording = false
                self.statusItem.button?.image = self.normalIcon
                self.disarmEscapeCancel()
                self.subtitleOverlay.hide()
                self.audioRecorder.stopRecording()
                self.sttProvider.disconnect()
                return
            }
            if self.isRetranscribing {
                self.finishRetranscribe(success: false)
                self.sttProvider.disconnect()
                self.showError(error)
                return
            }
            self.isRecording = false
            self.statusItem.button?.image = self.normalIcon
            self.disarmEscapeCancel()
            self.subtitleOverlay.hide()
            self.audioRecorder.stopRecording()
            // Earlier utterances of this session paste first (untouched if
            // still being cleaned) and count towards its history.
            self.deliveryQueue.flush()
            let current = TranscriptPastePayload.resolve(
                accumulatedText: self.accumulatedText,
                lastInterimText: self.lastInterimText
            ) ?? ""
            let historyText: String
            if self.sessionPastedText.isEmpty {
                historyText = current
            } else if current.isEmpty {
                historyText = self.sessionPastedText
            } else {
                historyText = self.sessionPastedText + " " + current
            }
            self.saveSessionToHistory(text: historyText, status: .failed)
            self.resetTranscriptSession()
            self.sessionPastedText = ""
            self.rebuildMenu()
            self.showError(error)
        }
    }

    private func onSTTConnected() {
        if isConnectionRecoveryActive() {
            replayRecoveredAudio()
            return
        }

        guard isRetranscribing, let id = retranscribeEntryID,
              let entry = historyStore.entries.first(where: { $0.id == id }),
              let url = historyStore.audioURL(for: entry),
              let pcm = try? Data(contentsOf: url), !pcm.isEmpty else {
            return
        }
        replayPCM(pcm, sampleRate: entry.sampleRate)
    }

    private func syncTranscriptState() {
        accumulatedText = transcriptAssembler.finalText
        lastInterimText = transcriptAssembler.interimText
    }

    private func resetTranscriptSession() {
        transcriptAssembler.reset()
        accumulatedText = ""
        lastInterimText = ""
    }

    // MARK: - Connection recovery

    private func isConnectionRecoveryActive() -> Bool {
        recoveryLock.withLock { isRecoveringConnection }
    }

    private func beginConnectionRecovery() {
        guard isRecording else { return }

        let shouldStart = recoveryLock.withLock { () -> Bool in
            guard !isRecoveringConnection else { return false }
            isRecoveringConnection = true
            recoveryAttempt = 0
            recoveryPendingChunks.removeAll(keepingCapacity: true)
            recoveryGeneration &+= 1
            stopRequestedDuringRecovery = false
            return true
        }

        recoveryReplayWorkItem?.cancel()
        recoveryTimeoutWorkItem?.cancel()
        if !shouldStart {
            scheduleRecoveryAttempt(after: 0.2)
            return
        }

        Debug.log("STT connection lost while recording; beginning recovery")
        subtitleOverlay.showReconnecting()
        // Clear the provider's old FIFO. The app-level PCM buffers are the
        // source of truth for replay, so the new socket starts at a known point.
        sttProvider.disconnect()
        scheduleRecoveryAttempt(after: 0.35)
    }

    private func scheduleRecoveryAttempt(after delay: TimeInterval) {
        guard isConnectionRecoveryActive() else { return }
        recoveryWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.attemptConnectionRecovery()
        }
        recoveryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func attemptConnectionRecovery() {
        guard isConnectionRecoveryActive() else { return }
        guard isRecording || recoveryStopWasRequested() else {
            cancelConnectionRecovery()
            return
        }

        let attempt = recoveryLock.withLock { () -> Int in
            recoveryAttempt += 1
            recoveryWorkItem = nil
            return recoveryAttempt
        }
        guard attempt <= 2 else {
            failConnectionRecovery("Connection recovery failed after two attempts. The captured audio was saved for re-transcription.")
            return
        }

        Debug.log("STT recovery attempt \(attempt)/2")
        sttProvider.disconnect()
        sttProvider.connect()

        recoveryTimeoutWorkItem?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.isConnectionRecoveryActive() else { return }
            self.handleRecoveryError("The speech service did not reconnect in time.")
        }
        recoveryTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    private func handleRecoveryDisconnect() {
        guard isConnectionRecoveryActive() else { return }
        recoveryReplayWorkItem?.cancel()
        recoveryReplayWorkItem = nil
        recoveryTimeoutWorkItem?.cancel()
        recoveryTimeoutWorkItem = nil
        recoveryLock.withLock {
            recoveryGeneration &+= 1
        }
        scheduleRecoveryAttempt(after: 0.25)
    }

    private func handleRecoveryError(_ message: String) {
        guard isConnectionRecoveryActive() else { return }
        let lowered = message.lowercased()
        let isPermanent = lowered.contains("api key")
            || lowered.contains("unauthorized")
            || lowered.contains("authentication")
            || lowered.contains("401")
            || lowered.contains("403")
        let attempt = recoveryLock.withLock { recoveryAttempt }
        if isPermanent || attempt >= 2 {
            failConnectionRecovery(message)
        } else {
            scheduleRecoveryAttempt(after: 0.35)
        }
    }

    private func replayRecoveredAudio() {
        guard isConnectionRecoveryActive() else { return }
        recoveryTimeoutWorkItem?.cancel()
        recoveryTimeoutWorkItem = nil
        recoveryReplayWorkItem?.cancel()

        let generation = recoveryLock.withLock { recoveryGeneration }
        let pcm = SettingsStore.shared.pasteOnPause
            ? uncommittedAudioPCM.snapshot()
            : sessionAudioPCM.snapshot()

        // Replay replaces the provider's old transcript state. This is what
        // prevents final text from the old socket being appended a second time.
        resetTranscriptSession()
        subtitleOverlay.clearText()
        if !recoveryStopWasRequested() {
            subtitleOverlay.clearProcessing()
        }

        guard !pcm.isEmpty else {
            finishRecoveredReplay(generation: generation)
            return
        }

        let bytesPerSecond = Int(sessionSampleRate) * MemoryLayout<Int16>.size
        let chunkSize = max(bytesPerSecond / 10, MemoryLayout<Int16>.size * 2)
        var offset = 0

        func sendNextChunk() {
            guard self.isRecoveryGenerationActive(generation) else { return }
            if offset >= pcm.count {
                self.finishRecoveredReplay(generation: generation)
                return
            }

            let end = min(offset + chunkSize, pcm.count)
            self.sttProvider.sendAudio(pcm.subdata(in: offset..<end))
            offset = end

            let workItem = DispatchWorkItem {
                sendNextChunk()
            }
            self.recoveryReplayWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: workItem)
        }

        sendNextChunk()
    }

    private func isRecoveryGenerationActive(_ generation: UInt) -> Bool {
        recoveryLock.withLock {
            isRecoveringConnection && recoveryGeneration == generation
        }
    }

    private func recoveryStopWasRequested() -> Bool {
        recoveryLock.withLock { stopRequestedDuringRecovery }
    }

    private func finishRecoveredReplay(generation: UInt) {
        guard isRecoveryGenerationActive(generation) else { return }
        recoveryReplayWorkItem = nil

        let shouldFinalize = recoveryLock.withLock { () -> Bool in
            let chunks = recoveryPendingChunks
            recoveryPendingChunks.removeAll(keepingCapacity: true)
            // Keep the recovery flag set while these chunks enter the
            // provider's admission FIFO. The audio callback blocks on the
            // same lock, so live audio cannot overtake the replay tail.
            for chunk in chunks {
                sttProvider.sendAudio(chunk)
            }
            let shouldFinalize = stopRequestedDuringRecovery
            isRecoveringConnection = false
            stopRequestedDuringRecovery = false
            return shouldFinalize
        }
        if shouldFinalize {
            subtitleOverlay.showProcessing()
            let workItem = DispatchWorkItem { [weak self] in
                self?.sttProvider.sendFinalize()
            }
            pendingFinalizeWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.finalizeGrace, execute: workItem)
        } else {
            subtitleOverlay.clearProcessing()
        }
    }

    private func failConnectionRecovery(_ message: String) {
        guard isConnectionRecoveryActive() else { return }
        recoveryLock.withLock {
            isRecoveringConnection = false
            recoveryGeneration &+= 1
            recoveryPendingChunks.removeAll(keepingCapacity: true)
            stopRequestedDuringRecovery = false
        }
        recoveryWorkItem?.cancel()
        recoveryTimeoutWorkItem?.cancel()
        recoveryReplayWorkItem?.cancel()
        recoveryWorkItem = nil
        recoveryTimeoutWorkItem = nil
        recoveryReplayWorkItem = nil

        audioRecorder.stopRecording()
        isRecording = false
        statusItem.button?.image = normalIcon
        disarmEscapeCancel()
        subtitleOverlay.hide()

        deliveryQueue.flush()
        let current = currentSessionText()
        let historyText: String
        if sessionPastedText.isEmpty {
            historyText = current
        } else if current.isEmpty {
            historyText = sessionPastedText
        } else {
            historyText = sessionPastedText + " " + current
        }
        saveSessionToHistory(text: historyText, status: .failed)
        resetTranscriptSession()
        sessionPastedText = ""
        rebuildMenu()
        sttProvider.disconnect()
        showError(message)
    }

    private func cancelConnectionRecovery() {
        recoveryLock.withLock {
            isRecoveringConnection = false
            recoveryGeneration &+= 1
            recoveryPendingChunks.removeAll(keepingCapacity: true)
            stopRequestedDuringRecovery = false
        }
        recoveryWorkItem?.cancel()
        recoveryTimeoutWorkItem?.cancel()
        recoveryReplayWorkItem?.cancel()
        recoveryWorkItem = nil
        recoveryTimeoutWorkItem = nil
        recoveryReplayWorkItem = nil
    }

    private func appendRecoveryAudio(_ data: Data) -> Bool {
        recoveryLock.withLock {
            guard isRecoveringConnection else { return false }
            recoveryPendingChunks.append(data)
            return true
        }
    }

    private func currentSessionText() -> String {
        TranscriptPastePayload.resolve(
            accumulatedText: accumulatedText,
            lastInterimText: lastInterimText
        ) ?? ""
    }

    // MARK: - Icons

    private func setupIcons() {
        setAppIcon()
        normalIcon = loadMenuBarIcon()
        recordingIcon = createRecordingIcon()
    }

    private func setAppIcon() {
        if let image = AssetLoader.loadImage(named: "AppIcon.icns") {
            NSApp.applicationIconImage = image
        }
    }

    /// Template status-bar glyph: 18×18 pt from MenuBarIcon.png (18 px) plus
    /// MenuBarIcon@2x.png (36 px) so it stays crisp on Retina displays.
    private func loadMenuBarIcon() -> NSImage {
        let pointSize = NSSize(width: 18, height: 18)
        let reps = ["MenuBarIcon.png", "MenuBarIcon@2x.png"]
            .compactMap { AssetLoader.loadImage(named: $0) }
            .flatMap(\.representations)
        if !reps.isEmpty {
            let image = NSImage(size: pointSize)
            for rep in reps {
                rep.size = pointSize
                image.addRepresentation(rep)
            }
            image.isTemplate = true
            Debug.log("menu bar icon loaded: reps=\(image.representations.count) template=\(image.isTemplate)")
            return image
        }
        Debug.log("menu bar icon NOT FOUND — using fallback glyph")
        return createFallbackIcon()
    }

    private func createRecordingIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.systemRed.setFill()
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
            circle.fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private func createFallbackIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 9, y: 4))
            path.line(to: NSPoint(x: 9, y: 14))
            path.move(to: NSPoint(x: 5, y: 10))
            path.appendArc(withCenter: NSPoint(x: 9, y: 10), radius: 4, startAngle: 180, endAngle: 0, clockwise: true)
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.image = normalIcon
            Debug.log("status item configured: icon=\(normalIcon != nil) reps=\(normalIcon?.representations.count ?? 0) size=\(String(describing: normalIcon?.size))")
        } else {
            Debug.log("status item has NO button")
        }

        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        // Dictate/Stop item
        let title = isRecording ? "Stop" : "Dictate"
        let recordItem = NSMenuItem(
            title: title,
            action: #selector(toggleRecording),
            keyEquivalent: ""
        )
        recordItem.target = self

        // Key equivalents in a status-item menu are display hints only: the
        // Carbon hotkeys do the real work. A main key combo renders like any
        // macOS shortcut; modifier taps and press-to-speak keys cannot be a
        // key equivalent, so they stay in the title and the optional
        // "Start / stop dictation" combo takes the shortcut column.
        let mainCombo = HotkeyManager.mainCombo(
            shortcut: SettingsStore.shared.shortcutKeys,
            activationMode: SettingsStore.shared.activationMode
        )
        if let mainCombo, HotkeyMenuEquivalent(binding: mainCombo) != nil {
            recordItem.applyHotkeyHint(mainCombo)
        } else {
            let shortcut = shortcutDisplayString()
            let attributed = NSMutableAttributedString(string: "\(title)  \(shortcut)")
            let shortcutRange = NSRange(location: title.count + 2, length: shortcut.count)
            attributed.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: shortcutRange)
            recordItem.attributedTitle = attributed
            recordItem.applyHotkeyHint(HotkeyManager.shared.effectiveBinding(for: .toggleDictation))
        }

        menu.addItem(recordItem)

        menu.addItem(.separator())

        // Microphone submenu
        let micMenu = NSMenu()
        let inputDevices = AudioInputDevices.all()
        let selectedMicUID = SettingsStore.shared.selectedMicrophoneUID
        let selectedMicMissing = selectedMicUID != nil && !inputDevices.contains { $0.uid == selectedMicUID }

        let defaultMicItem = NSMenuItem(title: "System default", action: #selector(selectMicrophone(_:)), keyEquivalent: "")
        defaultMicItem.target = self
        defaultMicItem.representedObject = nil
        defaultMicItem.state = selectedMicUID == nil ? .on : (selectedMicMissing ? .mixed : .off)
        micMenu.addItem(defaultMicItem)

        if selectedMicMissing {
            let note = NSMenuItem(title: "Saved microphone not connected — using system default", action: nil, keyEquivalent: "")
            note.isEnabled = false
            micMenu.addItem(note)
        }

        if !inputDevices.isEmpty {
            micMenu.addItem(.separator())
        }

        for device in inputDevices {
            let item = NSMenuItem(title: device.name, action: #selector(selectMicrophone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = selectedMicUID == device.uid ? .on : .off
            micMenu.addItem(item)
        }

        let micMenuItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        micMenuItem.submenu = micMenu
        menu.addItem(micMenuItem)

        // Languages submenu (Soniox / OpenAI / OpenRouter / xAI; Deepgram auto-detects)
        if SettingsStore.shared.sttProvider == .soniox
            || SettingsStore.shared.sttProvider == .openai
            || SettingsStore.shared.sttProvider == .openrouter
            || SettingsStore.shared.sttProvider == .xai {
            let langMenu = NSMenu()
            let selectedLangs = Set(SettingsStore.shared.languageHints)

            // Sort: selected languages first, then popular (in original order), then rest alphabetically
            let sortedLanguages = supportedLanguages.enumerated().sorted { a, b in
                let aSelected = selectedLangs.contains(a.element.code)
                let bSelected = selectedLangs.contains(b.element.code)
                if aSelected != bSelected { return aSelected }
                if a.element.isPopular != b.element.isPopular { return a.element.isPopular }
                // Popular languages: preserve original order; others: alphabetically
                if a.element.isPopular && b.element.isPopular { return a.offset < b.offset }
                return a.element.name < b.element.name
            }.map { $0.element }

            for lang in sortedLanguages {
                let item = NSMenuItem(
                    title: "\(lang.flag) \(lang.name)",
                    action: #selector(toggleLanguage(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = lang.code
                item.state = selectedLangs.contains(lang.code) ? .on : .off
                langMenu.addItem(item)
            }

            let langMenuItem = NSMenuItem(title: "Languages", action: nil, keyEquivalent: "")
            langMenuItem.submenu = langMenu
            menu.addItem(langMenuItem)
        }

        menu.addItem(.separator())

        menu.addItem(makeSoundsMenuItem())

        menu.addItem(makeRecentMenuItem())

        let teachItem = NSMenuItem(
            title: "Teach last transcript…",
            action: #selector(openTeachDictionary),
            keyEquivalent: ""
        )
        teachItem.target = self
        teachItem.isEnabled = !lastTranscript.isEmpty
        teachItem.applyHotkeyHint(HotkeyManager.shared.effectiveBinding(for: .teachLastTranscript))
        menu.addItem(teachItem)

        if let pending = AppUpdater.shared.pending {
            let updateItem = NSMenuItem(
                title: "Update to \(pending.latest)…",
                action: #selector(installUpdateFromMenu),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
        }

        let checkItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(checkForUpdatesFromMenu),
            keyEquivalent: ""
        )
        checkItem.target = self
        menu.addItem(checkItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = .command
        // The global combo replaces the in-menu ⌘, hint when one is bound.
        if let binding = HotkeyManager.shared.effectiveBinding(for: .openSettings) {
            settingsItem.applyHotkeyHint(binding)
        }
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(
            title: "Quit \(AppBrand.name)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: ""
        ))

        statusItem.menu = menu
    }

    private func makeSoundsMenuItem() -> NSMenuItem {
        let soundsMenu = NSMenu()

        let playItem = NSMenuItem(
            title: "Play sounds",
            action: #selector(toggleDictationSounds),
            keyEquivalent: ""
        )
        playItem.target = self
        playItem.state = SettingsStore.shared.playDictationSounds ? .on : .off
        soundsMenu.addItem(playItem)

        let volumeItem = NSMenuItem()
        volumeItem.view = makeDictationVolumeSliderView()
        soundsMenu.addItem(volumeItem)

        let soundsItem = NSMenuItem(title: "Sounds", action: nil, keyEquivalent: "")
        soundsItem.submenu = soundsMenu
        return soundsItem
    }

    private func makeDictationVolumeSliderView() -> NSView {
        // Knob draws outside the track; give the custom menu item enough height and disable clipping.
        let width: CGFloat = 220
        let height: CGFloat = 48
        let sliderHeight: CGFloat = 28
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        view.clipsToBounds = false
        view.wantsLayer = true
        view.layer?.masksToBounds = false

        let label = NSTextField(labelWithString: "Volume")
        label.font = .menuFont(ofSize: 13)
        label.textColor = .labelColor
        label.frame = NSRect(x: 14, y: (height - 16) / 2, width: 52, height: 16)

        let slider = NSSlider(
            value: Double(SettingsStore.shared.dictationSoundVolume),
            minValue: 0,
            maxValue: 1,
            target: self,
            action: #selector(dictationSoundVolumeChanged(_:))
        )
        slider.isContinuous = true
        slider.isEnabled = SettingsStore.shared.playDictationSounds
        slider.frame = NSRect(
            x: 68,
            y: (height - sliderHeight) / 2,
            width: width - 82,
            height: sliderHeight
        )

        view.addSubview(label)
        view.addSubview(slider)
        return view
    }

    @objc private func toggleDictationSounds() {
        SettingsStore.shared.playDictationSounds.toggle()
        rebuildMenu()
    }

    @objc private func dictationSoundVolumeChanged(_ sender: NSSlider) {
        SettingsStore.shared.dictationSoundVolume = Float(sender.doubleValue)
    }

    private func makeRecentMenuItem() -> NSMenuItem {
        let recentMenu = NSMenu()
        let entries = historyStore.entries

        if entries.isEmpty {
            let empty = NSMenuItem(title: "No recent transcriptions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
            recentMenu.addItem(.separator())
            let openFolderItem = NSMenuItem(
                title: "Open Recordings Folder",
                action: #selector(openRecordingsFolder),
                keyEquivalent: ""
            )
            openFolderItem.target = self
            recentMenu.addItem(openFolderItem)
        } else {
            // The "last transcript" shortcuts act on these entries, so their
            // items carry the hints.
            let lastTextEntryID = entries.first(where: { $0.hasText })?.id
            let lastAudioEntryID = entries.first(where: { historyStore.hasAudio(for: $0) })?.id
            for entry in entries {
                let item = NSMenuItem(title: entry.menuTitle, action: nil, keyEquivalent: "")
                let sub = NSMenu()

                let pasteItem = NSMenuItem(
                    title: "Paste",
                    action: #selector(pasteHistoryEntry(_:)),
                    keyEquivalent: ""
                )
                pasteItem.target = self
                pasteItem.representedObject = entry.id
                pasteItem.isEnabled = entry.hasText && !isRetranscribing
                if entry.id == lastTextEntryID {
                    pasteItem.applyHotkeyHint(HotkeyManager.shared.effectiveBinding(for: .pasteLastTranscript))
                }
                sub.addItem(pasteItem)

                let copyItem = NSMenuItem(
                    title: "Copy",
                    action: #selector(copyHistoryEntry(_:)),
                    keyEquivalent: ""
                )
                copyItem.target = self
                copyItem.representedObject = entry.id
                copyItem.isEnabled = entry.hasText
                if entry.id == lastTextEntryID {
                    copyItem.applyHotkeyHint(HotkeyManager.shared.effectiveBinding(for: .copyLastTranscript))
                }
                sub.addItem(copyItem)

                let retryItem = NSMenuItem(
                    title: isRetranscribing && retranscribeEntryID == entry.id
                        ? "Re-transcribing…"
                        : "Re-transcribe",
                    action: #selector(retranscribeHistoryEntry(_:)),
                    keyEquivalent: ""
                )
                retryItem.target = self
                retryItem.representedObject = entry.id
                retryItem.isEnabled = historyStore.hasAudio(for: entry)
                    && !isRecording
                    && !isRetranscribing
                if entry.id == lastAudioEntryID {
                    retryItem.applyHotkeyHint(HotkeyManager.shared.effectiveBinding(for: .retranscribeLast))
                }
                sub.addItem(retryItem)

                let revealItem = NSMenuItem(
                    title: "Show in Finder",
                    action: #selector(revealHistoryAudio(_:)),
                    keyEquivalent: ""
                )
                revealItem.target = self
                revealItem.representedObject = entry.id
                revealItem.isEnabled = historyStore.hasAudio(for: entry)
                sub.addItem(revealItem)

                item.submenu = sub
                recentMenu.addItem(item)
            }

            recentMenu.addItem(.separator())

            let openFolderItem = NSMenuItem(
                title: "Open Recordings Folder",
                action: #selector(openRecordingsFolder),
                keyEquivalent: ""
            )
            openFolderItem.target = self
            recentMenu.addItem(openFolderItem)

            let clearItem = NSMenuItem(
                title: "Clear Recent History…",
                action: #selector(clearRecentHistory),
                keyEquivalent: ""
            )
            clearItem.target = self
            clearItem.isEnabled = !isRetranscribing
            recentMenu.addItem(clearItem)
        }

        let recentItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        recentItem.submenu = recentMenu
        return recentItem
    }

    /// Hands the finished utterance (paste on pause) or session to the
    /// delivery queue. Everything that belongs to this session is captured
    /// now, so a paste that waits for cleanup still lands with its own audio
    /// and history even if a new dictation starts meanwhile.
    private func pasteAccumulatedTranscript(saveHistory: Bool) {
        let raw = TranscriptPastePayload.resolve(
            accumulatedText: accumulatedText,
            lastInterimText: lastInterimText
        )
        resetTranscriptSession()

        var text = ""
        if let raw {
            lastTranscript = raw
            text = SettingsStore.shared.applyReplacements(raw)
            // Only audio after this checkpoint needs replaying on a reconnect
            // when paste-on-pause is enabled.
            uncommittedAudioPCM.clear()
        }
        let recording = saveHistory ? takeSessionRecording() : nil
        let cleanup = cleanupStep(for: text)
        deliveryQueue.enqueue(
            text,
            payload: .dictation(saveHistory: saveHistory, recording: recording, targetApp: cleanup == nil ? nil : sessionAppPID),
            cleanup: cleanup
        )
    }

    /// The cleanup for one transcript (on-device or cloud), or `nil` to paste
    /// it as is (cleanup off, no model or key, or nothing to clean). Never fails: on timeout
    /// or error the transcript comes back untouched.
    private func cleanupStep(for text: String) -> TranscriptDeliveryQueue<TranscriptDelivery>.Cleanup? {
        guard !text.isEmpty, let cleaner = TranscriptCleanupService.shared.activeCleaner() else { return nil }
        return { text in await TranscriptCleanup.run(text, cleaner: cleaner).text }
    }

    private func finishDelivery(_ text: String, _ delivery: TranscriptDelivery) {
        switch delivery {
        case .dictation(let saveHistory, let recording, let targetApp):
            if !text.isEmpty {
                pasteDictatedText(text, targetApp: targetApp)
            }
            if saveHistory {
                let historyText = sessionPastedText.trimmingCharacters(in: .whitespacesAndNewlines)
                writeHistory(text: historyText, status: historyText.isEmpty ? .failed : .succeeded, recording: recording)
                sessionPastedText = ""
            }
            // After the paste, not before it (see `writeHistory`).
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.postPasteWorkDelay) { [weak self] in
                self?.rebuildMenu()
            }
        case .retranscription(let entryID):
            pasteRetranscribedText(text, entryID: entryID)
        }
    }

    private func pasteDictatedText(_ text: String, targetApp: pid_t? = nil) {
        // A later paste-on-pause chunk continues the sentence when the
        // previous chunk did not end one, so it must not open with a capital.
        let formatted = TranscriptFormatter.format(
            text,
            removeFillers: SettingsStore.shared.removeFillerWords,
            style: SettingsStore.shared.transcriptStyle,
            preservedTerms: SettingsStore.shared.sonioxTerms,
            continuesSentence: TranscriptFormatter.continuesSentence(after: sessionPastedText)
        )
        let pasteText = TranscriptPasteSpacing.pasteText(
            formatted,
            addTrailingSpace: SettingsStore.shared.addSpaceAfterTranscription,
            continuesSession: !sessionPastedText.isEmpty
        )
        pasteIntoTarget(targetApp, text: pasteText) { [weak self] in
            _ = self?.textPaster.paste(
                pasteText,
                observeCorrections: SettingsStore.shared.automaticDictionaryLearningEnabled
            )
        }
        let stored = pasteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if sessionPastedText.isEmpty {
            sessionPastedText = stored
        } else {
            sessionPastedText += " " + stored
        }
    }

    /// Pastes into `targetApp` when it is set and another app came to the front
    /// while cleanup ran: that app is brought back first, then the paste lands
    /// a moment later. If it has quit, the text goes to the clipboard instead,
    /// so it is never typed into the wrong app or lost. With no target (cleanup
    /// off), pastes right away into the front app, as before.
    private func pasteIntoTarget(_ targetApp: pid_t?, text: String, paste: @escaping () -> Void) {
        let app = targetApp.flatMap { NSRunningApplication(processIdentifier: $0) }
        switch DelayedPastePolicy.action(
            target: targetApp,
            frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            targetIsRunning: app.map { !$0.isTerminated } ?? false
        ) {
        case .pasteNow:
            paste()
        case .refocusThenPaste:
            app?.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: paste)
        case .copyToClipboard:
            Debug.log("Cleanup: dictated app has quit; transcript copied to the clipboard")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
        }
    }

    /// Takes the session's audio, app and sample rate for its history entry.
    private func takeSessionRecording() -> SessionRecording? {
        guard !sessionAudioPCM.isEmpty else { return nil }
        let recording = SessionRecording(
            pcm: sessionAudioPCM.take(),
            appName: sessionAppName,
            sampleRate: sessionSampleRate
        )
        uncommittedAudioPCM.clear()
        return recording
    }

    private func saveSessionToHistory(text: String, status: TranscriptEntryStatus) {
        writeHistory(text: text, status: status, recording: takeSessionRecording())
    }

    private func writeHistory(text: String, status: TranscriptEntryStatus, recording: SessionRecording?) {
        guard let recording else { return }
        // Written just after the paste lands: the audio file (~2 MB per minute)
        // and index are written synchronously, and the ⌘V paste path posts
        // its keystroke ~50 ms after this call, so writing now delayed it.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.postPasteWorkDelay) { [weak self] in
            guard let self else { return }
            do {
                _ = try self.historyStore.add(
                    text: text,
                    status: status,
                    appName: recording.appName,
                    sampleRate: recording.sampleRate,
                    audioPCM: recording.pcm
                )
            } catch {
                Debug.log("Failed to save transcript history: \(error.localizedDescription)")
            }
            self.rebuildMenu()
        }
    }

    /// Wait before sending finalize after stop; see `stopRecording`.
    private static let finalizeGrace: TimeInterval = 0.03
    /// Bookkeeping (history write, menu rebuild) waits until after the paste.
    private static let postPasteWorkDelay: TimeInterval = 0.15

    @objc private func pasteHistoryEntry(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let entry = historyStore.entries.first(where: { $0.id == id }),
              entry.hasText else { return }
        pasteStoredTranscript(entry.text)
    }

    @objc private func copyHistoryEntry(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let entry = historyStore.entries.first(where: { $0.id == id }),
              entry.hasText else { return }
        copyToClipboard(entry.text)
    }

    /// Re-pastes text that was already formatted when it was first pasted.
    private func pasteStoredTranscript(_ text: String) {
        let pasteText = TranscriptPasteSpacing.pasteText(
            text,
            addTrailingSpace: SettingsStore.shared.addSpaceAfterTranscription
        )
        textPaster.paste(
            pasteText,
            observeCorrections: SettingsStore.shared.automaticDictionaryLearningEnabled,
            keepsClipboardText: SettingsStore.shared.copyTranscriptToClipboard
        )
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @objc private func retranscribeHistoryEntry(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        startRetranscribe(entryID: id)
    }

    @objc private func revealHistoryAudio(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let entry = historyStore.entries.first(where: { $0.id == id }),
              let url = historyStore.audioURL(for: entry),
              FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openRecordingsFolder() {
        let directory = historyStore.directoryURL
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }

    @objc private func clearRecentHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear recent history?"
        alert.informativeText = "This permanently deletes the last transcriptions and their saved audio."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            try? historyStore.clearAll()
            lastTranscript = ""
            rebuildMenu()
        }
        updateActivationPolicy()
    }

    private func startRetranscribe(entryID: UUID) {
        guard !isRecording, !isRetranscribing else { return }
        guard isProviderReady() else {
            openSettingsForMissingProviderSetup()
            return
        }
        guard let entry = historyStore.entries.first(where: { $0.id == entryID }),
              historyStore.hasAudio(for: entry) else { return }

        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        // A cancelled dictation or retry leaves this set when the provider
        // never calls back after disconnect(). Left over, onFinalized would
        // drop this result and isRetranscribing would never clear, which
        // blocks dictation until relaunch.
        sessionDiscarded = false

        // Disconnect any prior socket before flipping the retranscribe flag so
        // onDisconnected does not treat this teardown as a failed re-transcribe.
        sttProvider.disconnect()

        isRetranscribing = true
        retranscribeEntryID = entryID
        resetTranscriptSession()
        rebuildMenu()

        let frontApp = NSWorkspace.shared.frontmostApplication
        subtitleOverlay.show(
            appName: frontApp?.localizedName ?? "Re-transcribe",
            appIcon: frontApp?.icon
        )
        subtitleOverlay.showProcessing()
        armEscapeCancel()

        sttProvider.connect()
    }

    private func replayPCM(_ pcm: Data, sampleRate: Double) {
        // Local transcribes the whole recording at once; tell it the
        // recording's rate (history may hold 24 kHz OpenAI audio).
        if let local = sttProvider as? LocalWhisperClient {
            local.inputSampleRate = Int(sampleRate)
            local.sendAudio(pcm)
            local.sendFinalize()
            return
        }
        // Async Soniox / xAI upload one buffer — skip chunked realtime replay.
        if sttProvider is SonioxAsyncClient || sttProvider is XaiAsyncClient {
            sttProvider.sendAudio(pcm)
            sttProvider.sendFinalize()
            return
        }

        let bytesPerSecond = Int(sampleRate) * MemoryLayout<Int16>.size
        let chunkSize = max(bytesPerSecond / 10, MemoryLayout<Int16>.size * 2) // ~100ms
        var offset = 0

        func sendNextChunk() {
            guard isRetranscribing else { return }
            if offset >= pcm.count {
                let workItem = DispatchWorkItem { [weak self] in
                    self?.sttProvider.sendFinalize()
                }
                pendingFinalizeWorkItem = workItem
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
                return
            }

            let end = min(offset + chunkSize, pcm.count)
            let chunk = pcm.subdata(in: offset..<end)
            offset = end
            sttProvider.sendAudio(chunk)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                sendNextChunk()
            }
        }

        sendNextChunk()
    }

    private func handleRetranscribeFinalized() {
        let raw = TranscriptPastePayload.resolve(
            accumulatedText: accumulatedText,
            lastInterimText: lastInterimText
        )
        resetTranscriptSession()

        guard let text = raw else {
            finishRetranscribe(success: false)
            sttProvider.disconnect()
            showError("Re-transcription produced no text. Audio was kept for another try.")
            return
        }

        lastTranscript = text
        let replaced = SettingsStore.shared.applyReplacements(text)
        deliveryQueue.enqueue(
            replaced,
            payload: .retranscription(entryID: retranscribeEntryID),
            cleanup: cleanupStep(for: replaced)
        )

        finishRetranscribe(success: true)
        sttProvider.disconnect()
    }

    private func pasteRetranscribedText(_ text: String, entryID: UUID?) {
        let formatted = TranscriptFormatter.format(
            text,
            removeFillers: SettingsStore.shared.removeFillerWords,
            style: SettingsStore.shared.transcriptStyle,
            preservedTerms: SettingsStore.shared.sonioxTerms
        )
        let pasteText = TranscriptPasteSpacing.pasteText(
            formatted,
            addTrailingSpace: SettingsStore.shared.addSpaceAfterTranscription
        )
        textPaster.paste(
            pasteText,
            observeCorrections: SettingsStore.shared.automaticDictionaryLearningEnabled,
            keepsClipboardText: SettingsStore.shared.copyTranscriptToClipboard
        )

        if let id = entryID,
           var entry = historyStore.entries.first(where: { $0.id == id }) {
            entry.text = pasteText.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.status = .succeeded
            try? historyStore.update(entry)
        }
    }

    private func finishRetranscribe(success: Bool) {
        guard isRetranscribing else { return }
        isRetranscribing = false
        retranscribeEntryID = nil
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil
        // Do not rely on the provider's disconnect callback to clean up the
        // processing pill. Some providers finalize before their socket emits
        // a disconnect event, which otherwise leaves the spinner on screen.
        disarmEscapeCancel()
        subtitleOverlay.hide()
        Debug.log("Re-transcribe finished success=\(success)")
        rebuildMenu()
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        SettingsStore.shared.selectedMicrophoneUID = sender.representedObject as? String
        audioRecorder.selectedInputDidChange()
        rebuildMenu()
    }

    @objc private func toggleLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        var hints = SettingsStore.shared.languageHints

        if hints.contains(code) {
            hints.removeAll { $0 == code }
        } else {
            hints.append(code)
        }

        SettingsStore.shared.languageHints = hints
        rebuildMenu()
    }

    // MARK: - Hotkey

    private func setupHotkey() {
        HotkeyManager.shared.onHotkeyTriggered = { [weak self] in
            self?.toggleRecording()
        }
        HotkeyManager.shared.onActionTriggered = { [weak self] action in
            self?.handleHotkeyAction(action)
        }
        HotkeyManager.shared.registerHotkey()
    }

    /// Global `HotkeyAction` shortcuts. They fire in any app and in either
    /// activation mode, so each one checks that the app is in a state where
    /// the action makes sense and otherwise does nothing.
    private func handleHotkeyAction(_ action: HotkeyAction) {
        Debug.log("Hotkey action \(action.rawValue) isRecording=\(isRecording) isRetranscribing=\(isRetranscribing)")
        switch action {
        case .toggleDictation:
            // Same path as the menu item and the pill; startRecording /
            // stopRecording already guard re-transcribe, permissions and keys.
            toggleRecording()
        case .pasteLastTranscript:
            pasteLastTranscriptFromHotkey()
        case .copyLastTranscript:
            guard let text = lastTranscriptForReuse() else { return hotkeyActionUnavailable() }
            copyToClipboard(text)
        case .retranscribeLast:
            retranscribeLastFromHotkey()
        case .toggleFloatingPill:
            // The setter posts floatingPillVisibilityChanged, which shows or
            // hides the pill.
            SettingsStore.shared.showFloatingPill.toggle()
        case .teachLastTranscript:
            guard !lastTranscript.isEmpty else { return hotkeyActionUnavailable() }
            openTeachDictionary()
        case .openSettings:
            openSettings()
        }
    }

    /// The text "paste / copy last transcript" reuse: the newest history entry
    /// with text — what was actually pasted, after replacements and
    /// formatting — falling back to the raw last transcript when the session
    /// was not saved (no audio captured).
    private func lastTranscriptForReuse() -> String? {
        if let entry = historyStore.entries.first(where: { $0.hasText }) {
            return entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let raw = lastTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    private func pasteLastTranscriptFromHotkey() {
        // Mid-session the dictation's own paste targets the same field; an
        // extra paste would interleave with it.
        guard !isRecording, !isRetranscribing else { return }
        guard let text = lastTranscriptForReuse() else { return hotkeyActionUnavailable() }
        performAfterModifiersReleased { [weak self] in
            self?.pasteStoredTranscript(text)
        }
    }

    private func retranscribeLastFromHotkey() {
        // The overlay stays active while a stopped dictation is still
        // finalizing; starting a retry then would cancel that finalize and
        // lose the dictation.
        guard !isRecording, !isRetranscribing, !subtitleOverlay.viewModel.isActive else {
            return hotkeyActionUnavailable()
        }
        guard let entry = historyStore.entries.first(where: { historyStore.hasAudio(for: $0) }) else {
            return hotkeyActionUnavailable()
        }
        startRetranscribe(entryID: entry.id)
    }

    /// Audible "nothing to do" for a global shortcut, which otherwise gives no
    /// feedback at all. Silent while recording so the beep is not captured.
    private func hotkeyActionUnavailable() {
        guard !isRecording else { return }
        NSSound.beep()
    }

    /// Carbon hotkeys fire on key-down, while the user still holds the
    /// shortcut's modifiers. Pasting then can reach the target app as e.g.
    /// ⌃⌥⌘V, so wait (briefly) until they are released.
    private func performAfterModifiersReleased(
        timeout: TimeInterval = 1.0,
        _ work: @escaping () -> Void
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            let held = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
            if held.isEmpty || Date() >= deadline {
                work()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { check() }
        }
        check()
    }

    /// Escape must be consumed via CGEvent tap — NSEvent monitors cannot swallow
    /// keys, and the subtitle overlay never becomes key (target app stays focused).
    private func setupEscapeInterceptor() {
        EscapeInterceptor.shared.onEscapePressed = { [weak self] in
            self?.cancelRecording()
        }
        EscapeInterceptor.shared.start()
    }

    private func armEscapeCancel() {
        EscapeInterceptor.shared.arm()
    }

    private func disarmEscapeCancel() {
        EscapeInterceptor.shared.disarm()
    }

    // MARK: - Press-to-speak key monitor

    private func setupPressKeyMonitor() {
        PressKeyMonitor.shared.onKeyPressed = { [weak self] in
            guard SettingsStore.shared.activationMode == .pressToSpeak else { return }
            // A shortcut recorder in Settings is capturing keys; holding the
            // push key there is configuration, not dictation.
            guard !HotkeyManager.shared.isSuspended else { return }
            guard let self else { return }
            let wasRecording = self.isRecording
            self.startRecording()
            // Only a press that started this recording is judged on release;
            // one started from the menu still stops and transcribes as before.
            self.pressActivatedAt = (!wasRecording && self.isRecording)
                ? ProcessInfo.processInfo.systemUptime
                : nil
        }

        PressKeyMonitor.shared.onKeyReleased = { [weak self] in
            guard SettingsStore.shared.activationMode == .pressToSpeak else { return }
            self?.releasePressToSpeak()
        }
    }

    /// Releasing the press-to-speak key. A tap, or a short press with no
    /// speech, is discarded like Escape: otherwise the provider turns the
    /// fraction of a second of room noise into a filler word ("ya") and it
    /// gets pasted. Covers the chord-cancel path too (⌘C while holding ⌘).
    private func releasePressToSpeak() {
        let activatedAt = pressActivatedAt
        pressActivatedAt = nil
        guard isRecording, let activatedAt else {
            stopRecording()
            return
        }
        let heldFor = ProcessInfo.processInfo.systemUptime - activatedAt
        let heardSpeech = PressToSpeakReleasePolicy.needsSpeechCheck(heldFor: heldFor)
            && VoiceActivity.containsSpeech(pcm16: sessionAudioPCM.snapshot(), sampleRate: sessionSampleRate)
        switch PressToSpeakReleasePolicy.decision(heldFor: heldFor, heardSpeech: heardSpeech) {
        case .transcribe:
            stopRecording()
        case .discard:
            Debug.log(String(format: "Press-to-speak released after %.2fs without speech; discarding", heldFor))
            cancelActiveTranscription()
        }
    }

    private func updateMonitoringMode() {
        switch SettingsStore.shared.activationMode {
        case .hotkey:
            PressKeyMonitor.shared.stop()
        case .pressToSpeak:
            setupPressKeyMonitor()
            PressKeyMonitor.shared.start()
        }
    }

    // MARK: - Audio pipeline

    private func setupAudioPipeline() {
        syncAudioSampleRate()
        // Recycle the audio engine after sleep/wake — a cached engine holding
        // a stale CoreAudio device crashes when restarted after wake.
        audioRecorder.installSleepWakeHandlers()

        audioRecorder.onAudioBuffer = { [weak self] data in
            guard let self, self.isRecording else { return }
            if !self.isRetranscribing {
                self.sessionAudioPCM.append(data)
                self.uncommittedAudioPCM.append(data)
                if self.appendRecoveryAudio(data) {
                    return
                }
            }
            self.sttProvider.sendAudio(data)
        }

        // Drives the overlay's gradient glow (the waveform bars are gone, so
        // no per-band spectrum is computed any more).
        audioRecorder.onAudioLevel = { [weak self] level in
            self?.subtitleOverlay.updateLevel(level)
        }

        audioRecorder.onError = { [weak self] message in
            self?.handleMicrophoneFailure(message)
        }

        setupSTTCallbacks()
    }

    private func handleMicrophoneFailure(_ message: String) {
        Debug.log("Microphone failure: \(message)")
        guard isRecording else { return }
        if !CaptureSilenceDetector.isSilent(pcm16: sessionAudioPCM.snapshot()) {
            // Real speech was captured: transcribe it. No alert — it would
            // steal focus from the app the transcript pastes into.
            stopRecording()
            return
        }
        cancelActiveTranscription()
        showError(message, title: "Microphone problem")
    }

    private func showError(_ message: String, title: String = "Transcription failed") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "OK")

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openSettings()
        }
        // Hand the decision back on every exit path. When openSettings()
        // presented its window first, updateActivationPolicy() keeps the app
        // .regular while that window is visible; otherwise it demotes to
        // .accessory so the Dock icon disappears again.
        updateActivationPolicy()
    }

    // MARK: - Recording control

    @objc func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        Debug.log("startRecording() called, isRecording=\(isRecording)")
        guard !isRecording else {
            Debug.log("startRecording() SKIPPED - already recording")
            return
        }
        guard !isRetranscribing else {
            Debug.log("startRecording() SKIPPED - re-transcribe in progress")
            return
        }
        if let requested = finalizeRequestedAt,
           subtitleOverlay.viewModel.isActive,
           Date().timeIntervalSince(requested) < Self.finalizeGracePeriod {
            Debug.log("startRecording() SKIPPED - previous dictation still finishing")
            NSSound.beep()
            return
        }

        // Paste and press-to-speak both need Accessibility. After an ad-hoc
        // update macOS drops the grant and the hotkey appears dead.
        guard ensureAccessibilityForDictation() else { return }

        // A stored key macOS would not hand over: ask for it directly, rather
        // than sending the user to Settings to find a button.
        let provider = SettingsStore.shared.sttProvider
        if provider.requiresAPIKey, !SettingsStore.shared.hasAPIKey(for: provider) {
            SettingsStore.shared.promptForKeychainAccessIfBlocked()
        }

        guard isProviderReady() else {
            Debug.log("startRecording() SKIPPED - \(provider) is not set up (API key or Local model)")
            openSettingsForMissingProviderSetup()
            return
        }

        Debug.log("Starting recording...")

        // Cancel any pending finalize from previous session
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil

        isRecording = true
        sessionDiscarded = false
        finalizeRequestedAt = nil
        cancelConnectionRecovery()
        statusItem.button?.image = recordingIcon
        // A previous dictation still being cleaned pastes now, as is, before
        // this session's state is reset.
        deliveryQueue.flush()
        TranscriptCleanupService.shared.prewarm()
        resetTranscriptSession()
        sessionAudioPCM.clear()
        uncommittedAudioPCM.clear()
        sessionPastedText = ""
        sessionSampleRate = SettingsStore.shared.sttProvider.audioSampleRate
        transcriptAssembler.updateJoinStyle(SettingsStore.shared.sttProvider.transcriptJoinStyle)
        rebuildMenu()

        FeedbackSoundPlayer.playStart()

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? ""
        let appIcon = frontApp?.icon
        sessionAppName = appName
        sessionAppPID = frontApp?.processIdentifier
        subtitleOverlay.show(appName: appName, appIcon: appIcon)
        armEscapeCancel()

        syncAudioSampleRate()
        // Start audio immediately - it will buffer while WebSocket connects
        audioRecorder.startRecording()
        sttProvider.connect()
    }

    private func stopRecording() {
        Debug.log("stopRecording() called, isRecording=\(isRecording)")
        guard isRecording else {
            Debug.log("stopRecording() SKIPPED - not recording")
            return
        }

        Debug.log("Stopping recording...")
        let isRecovering = isConnectionRecoveryActive()
        isRecording = false
        sessionDiscarded = false
        finalizeRequestedAt = Date()
        statusItem.button?.image = normalIcon
        rebuildMenu()

        FeedbackSoundPlayer.playStop()

        audioRecorder.stopRecording()

        // Compact spinner while any provider finishes (async upload, OpenAI commit, etc.).
        subtitleOverlay.showProcessing()

        if isRecovering {
            recoveryLock.withLock {
                stopRequestedDuringRecovery = true
            }
            // The reconnect path will replay the complete unpasted PCM and
            // issue finalize only after the replay and live tail are ordered.
            return
        }

        // Audio already sent and the finalize share one ordered queue, and the
        // audio gate closed above, so the only thing worth waiting for is a
        // tap callback already in flight (one buffer, ~20 ms). This used to be
        // 300 ms of dead time before every paste.
        let workItem = DispatchWorkItem { [weak self] in
            Debug.log("Sending finalize")
            self?.sttProvider.sendFinalize()
        }
        pendingFinalizeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finalizeGrace, execute: workItem)
    }

    /// Discard the current dictation without pasting (ESC).
    private func cancelRecording() {
        let overlayActive = subtitleOverlay.viewModel.isActive
        Debug.log(
            "cancelRecording() called, isRecording=\(isRecording), isRetranscribing=\(isRetranscribing), overlayActive=\(overlayActive)"
        )
        let decision = EscapeCancelPolicy.decision(
            isRecording: isRecording || isRetranscribing,
            isOverlayActive: overlayActive
        )
        guard decision.shouldCancel else { return }

        cancelActiveTranscription()
    }

    private func cancelActiveTranscription() {
        Debug.log("cancelActiveTranscription() called, isRecording=\(isRecording), isRetranscribing=\(isRetranscribing)")

        if isRetranscribing {
            // Re-use the discard guard so a late provider callback cannot paste
            // or save a result after the user has cancelled the retry.
            sessionDiscarded = true
            resetTranscriptSession()
            finishRetranscribe(success: false)
            sttProvider.disconnect()
            return
        }

        guard isRecording || subtitleOverlay.viewModel.isActive else { return }

        let wasRecording = isRecording
        pendingFinalizeWorkItem?.cancel()
        pendingFinalizeWorkItem = nil

        sessionDiscarded = true
        isRecording = false
        cancelConnectionRecovery()
        deliveryQueue.flush()
        resetTranscriptSession()
        sessionAudioPCM.clear()
        uncommittedAudioPCM.clear()
        sessionPastedText = ""
        statusItem.button?.image = normalIcon
        rebuildMenu()

        if wasRecording {
            FeedbackSoundPlayer.playStop()
        }
        audioRecorder.stopRecording()
        disarmEscapeCancel()
        subtitleOverlay.hide()
        sttProvider.disconnect()
    }

    // MARK: - Shortcut display

    private func shortcutDisplayString() -> String {
        if SettingsStore.shared.activationMode == .pressToSpeak {
            return SettingsStore.shared.pressToSpeakKey.displayName
        }

        let keys = SettingsStore.shared.shortcutKeys
        if keys.isTripleTap {
            return KeyboardUtils.formatModifierTapDisplay(
                modifier: keys.tapModifier ?? "command",
                tapCount: keys.tapCount
            )
        }

        let modifiers = NSEvent.ModifierFlags(rawValue: keys.modifiers)
        return KeyboardUtils.formatShortcutDisplay(modifiers: modifiers, keyCode: keys.keyCode)
    }

    @objc private func installUpdateFromMenu() {
        openSettings()
        // Give the Settings window a runloop tick to attach its observers.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NotificationCenter.default.post(name: .updateInstallRequested, object: nil)
        }
    }

    @objc private func checkForUpdatesFromMenu() {
        openSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NotificationCenter.default.post(name: .updateCheckRequested, object: nil)
        }
    }

    // MARK: - Settings

    @objc private func openSettings() {
        showSettings(pane: nil)
    }

    private func showSettings(pane: SettingsPane?) {
        if let pane {
            SettingsPaneRequest.request(pane)
        }
        if settingsWindow == nil {
            let hostingController = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: hostingController)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            // Hidden, but still names the window for Mission Control,
            // the Window menu and VoiceOver.
            window.title = "Alir Settings"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            // An empty unified toolbar gives the System Settings–height title
            // bar, so the traffic lights sit level with SettingsView's own
            // back/forward bar while the sidebar runs up underneath them.
            window.toolbar = NSToolbar(identifier: "AlirSettingsToolbar")
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            window.minSize = NSSize(width: 760, height: 560)
            window.setContentSize(NSSize(width: 860, height: 640))
            window.center()
            // New name: frames saved for the old, smaller layout would
            // otherwise restore below the new minimum size.
            window.setFrameAutosaveName("SettingsWindow.v2")
            window.delegate = self
            settingsWindow = window
            presentUtilityWindow(window)
            // AppKit focuses the first key view (the sidebar search field)
            // when a window first becomes key; open with nothing focused, as
            // System Settings does. ⌘F still jumps to search.
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
            return
        }

        presentUtilityWindow(settingsWindow)
    }

    @objc private func openTeachDictionary() {
        guard !lastTranscript.isEmpty else { return }

        // Replace an open Teach window instead of orphaning it: its
        // onSaved/onCancel close `teachWindow`, which would by then be the
        // new window, leaving the old one stuck on screen.
        teachWindow?.close()

        let transcript = lastTranscript
        let teachView = TeachDictionaryView(
            transcript: transcript,
            onSaved: { [weak self] in
                self?.teachWindow?.close()
                self?.teachWindow = nil
            },
            onCancel: { [weak self] in
                self?.teachWindow?.close()
                self?.teachWindow = nil
            }
        )

        let hostingController = NSHostingController(rootView: teachView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Teach Dictionary"
        window.styleMask = [.titled, .closable]
        window.center()
        window.delegate = self
        teachWindow = window

        presentUtilityWindow(window)
    }

    private func presentUtilityWindow(_ window: NSWindow?) {
        guard let window else { return }

        setupMainMenu()

        // Menu bar apps need .regular policy for text input to work
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            // Reapply the icon after promoting, or the Dock tile renders blank.
            setAppIcon()
        }

        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            window.level = .normal
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(
            title: "About \(AppBrand.name)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        ))
        appMenu.addItem(.separator())
        let settingsMenuItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit \(AppBrand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+C, Cmd+V, Cmd+A, etc.)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        let editMenuItem = NSMenuItem()
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    public func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === teachWindow {
            teachWindow = nil
        }

        // Reset to accessory policy when settings/onboarding/teach closes
        // (menu bar app behavior). The closing window itself still reports
        // isVisible == true inside willClose, so it must be excluded or the
        // Dock icon never hides.
        let closingWindow = notification.object as? NSWindow
        if let closingWindow, closingWindow === permissionRecoveryWindow {
            permissionRecoveryWindow = nil
        }
        let remainingWindows = [settingsWindow, onboardingWindow, teachWindow, permissionRecoveryWindow].compactMap { $0 }
        let stillOpen = remainingWindows.contains { $0.isVisible && $0 !== closingWindow }
        if !stillOpen {
            DispatchQueue.main.async { [weak self] in
                self?.updateActivationPolicy()
            }
        }
    }

    // MARK: - Onboarding

    private func showOnboarding() {
        if onboardingWindow == nil {
            let hasAPIKey = isProviderConfigured()
            let microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let accessibilityGranted = TextPaster.checkAccessibilityPermission()
            let startStep = PermissionSetup.startStep(
                hasAPIKey: hasAPIKey,
                microphoneGranted: microphoneGranted,
                accessibilityGranted: accessibilityGranted
            )
            let onboardingView = OnboardingView(initialStep: startStep.rawValue) {
                self.onboardingWindow?.close()
                self.onboardingWindow = nil
                // Re-arm hotkey / press-to-speak / Esc without requiring a relaunch.
                self.setupEscapeInterceptor()
                self.updateMonitoringMode()
                if TextPaster.checkAccessibilityPermission() {
                    PermissionRecovery.markAccessibilityTrusted(true)
                }
            }
            let hostingController = NSHostingController(rootView: onboardingView)
            let window = NSWindow(contentViewController: hostingController)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.center()
            window.delegate = self
            onboardingWindow = window
        }

        // Single promotion path shared with settings/teach: promotes to
        // .regular, reapplies the Dock icon, and lets windowWillClose hand
        // the policy decision back to updateActivationPolicy() on close.
        presentUtilityWindow(onboardingWindow)
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
