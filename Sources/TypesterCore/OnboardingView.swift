import TypesterCore
import SwiftUI
import AVFoundation

/// First-run setup: Welcome → Provider & key → Microphone → Accessibility → Done.
///
/// Permission steps detect their grant on their own (polling, app
/// activation, and `AccessibilityTrustMonitor`'s notification) and move on
/// with a short success state; the manual buttons stay as a fallback.
struct OnboardingView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var openRouterModels = OpenRouterModelsStore.shared
    @ObservedObject private var localModels = LocalModelStore.shared
    @StateObject private var docking = SystemSettingsDocking()

    @State private var step: OnboardingStep
    @State private var movingForward = true
    @State private var apiKeyInput = ""
    @State private var micStatus: AVAuthorizationStatus
    @State private var accessibilityGranted: Bool
    @State private var micPromptShown = false
    @State private var accessibilityPromptShown = false
    @State private var accessibilitySucceeded = false
    @State private var manualCheckFailed = false
    @FocusState private var isApiKeyFocused: Bool

    var onComplete: () -> Void

    // Tall enough for six providers plus the key (or Local model) section.
    static let windowSize = CGSize(width: 600, height: 690)

    init(initialStep: Int = 1, onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
        let clamped = min(max(initialStep, 1), 3)
        _step = State(initialValue: OnboardingDebug.forcedStep ?? OnboardingStep(initialStep: clamped))
        let state = Self.readPermissions()
        _micStatus = State(initialValue: state.mic)
        _accessibilityGranted = State(initialValue: state.accessibility)
    }

    // MARK: Derived state

    private var hasApiKey: Bool {
        settings.hasAPIKey(for: settings.sttProvider)
    }

    /// Key saved, or (for Local) a model installed.
    private var providerReady: Bool {
        settings.isProviderReady(settings.sttProvider)
    }

    private var needsKey: Bool { settings.sttProvider.requiresAPIKey }

    private var micGranted: Bool { micStatus == .authorized }

    private var micState: PermissionState {
        switch micStatus {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        default: return .waiting
        }
    }

    private var canContinue: Bool {
        switch step {
        case .welcome, .done: return true
        // Local never blocks setup: the model can be downloaded later.
        case .provider: return !needsKey || hasApiKey || !apiKeyInput.isEmpty
        case .microphone: return micGranted
        case .accessibility: return accessibilityGranted
        }
    }

    private func isComplete(_ step: OnboardingStep) -> Bool {
        switch step {
        case .provider: return providerReady
        case .microphone: return micGranted
        case .accessibility: return accessibilityGranted
        case .welcome, .done: return false
        }
    }

    /// Forward navigation skips permission steps that are already granted.
    private func nextStep(after step: OnboardingStep) -> OnboardingStep {
        switch step {
        case .welcome: return .provider
        case .provider: return micGranted ? nextStep(after: .microphone) : .microphone
        case .microphone: return accessibilityGranted ? .done : .accessibility
        case .accessibility, .done: return .done
        }
    }

    private func previousStep(before step: OnboardingStep) -> OnboardingStep? {
        switch step {
        case .welcome, .done: return nil
        case .provider: return .welcome
        case .microphone: return .provider
        case .accessibility: return .microphone
        }
    }

    // MARK: Body

    var body: some View {
        if OnboardingDebug.previewsRecoveryPanel {
            PermissionRecoveryView(onDismiss: {}, onRelaunch: {})
        } else {
            setupFlow
        }
    }

    private var setupFlow: some View {
        VStack(spacing: 0) {
            topBar
                .frame(height: 52)

            ZStack {
                stepContent
                    .id(step)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(x: movingForward ? 26 : -26)),
                            removal: .opacity
                        )
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()

            footer
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background(Codex.background)
        .background(WindowAccessor { docking.attach($0) })
        .onAppear {
            if !STTProviderType.displayOrder.contains(where: { settings.isProviderReady($0) }),
               settings.sttProvider != .recommended {
                settings.sttProvider = .recommended
            }
            clearApiKeyInputForProvider()
            enter(step)
        }
        .onDisappear {
            docking.undock(restoreFrame: false, activate: false)
        }
        .onChangeCompat(of: settings.sttProvider) { provider in
            clearApiKeyInputForProvider()
            if provider == .openrouter {
                openRouterModels.ensureLoaded()
            }
        }
        .onChangeCompat(of: step) { newStep in
            enter(newStep)
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityTrustChanged)) { note in
            guard OnboardingDebug.fakedGrants == nil else { return }
            updateAccessibility((note.object as? Bool) ?? TextPaster.checkAccessibilityPermission())
        }
    }

    // MARK: Top bar

    @ViewBuilder
    private var topBar: some View {
        if OnboardingStep.setupSteps.contains(step) {
            OnboardingProgressHeader(current: step, isComplete: isComplete)
                .padding(.top, 14)
                .transition(.opacity)
        } else {
            Color.clear
        }
    }

    // MARK: Steps

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome: welcomeStep
        case .provider: providerStep
        case .microphone: microphoneStep
        case .accessibility: accessibilityStep
        case .done: doneStep
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            DictationHeroAnimation()
                .frame(height: 190)

            Text("Welcome to \(AppBrand.name)")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Codex.text)
                .padding(.top, 22)

            Text("Speak, and your words flow into any app —\nright where your cursor is.")
                .font(.system(size: 14))
                .foregroundStyle(Codex.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.top, 8)

            HStack(spacing: 22) {
                welcomeFeature("waveform", "Live captions")
                welcomeFeature("text.cursor", "Types into any app")
                welcomeFeature("key.fill", "Your own API key")
            }
            .padding(.top, 28)

            Spacer(minLength: 0)

            Text("\(AppBrand.name) means “flow” in Indonesian.")
                .font(.system(size: 11))
                .foregroundStyle(Codex.textTertiary)
        }
        .padding(.horizontal, 36)
        .padding(.top, -20)
    }

    private func welcomeFeature(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(colors: [Codex.glowStops[0], Codex.glowStops[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Codex.textSecondary)
        }
    }

    private var providerStep: some View {
        VStack(spacing: 16) {
            OnboardingTitle(
                title: "Connect a transcription provider",
                subtitle: needsKey
                    ? "You pay the provider directly — \(AppBrand.name) never sees your audio."
                    : "Local transcribes on this Mac — your audio never leaves it."
            )
            .padding(.top, 10)

            ProviderPicker(selection: $settings.sttProvider) { settings.isProviderReady($0) }

            if needsKey {
                apiKeySection
            } else {
                localModelSection
            }
        }
        .padding(.horizontal, 36)
    }

    @ViewBuilder
    private var apiKeySection: some View {
        let provider = settings.sttProvider
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if hasApiKey {
                    HStack(spacing: 7) {
                        PermissionStatusGlyph(state: .granted, size: 15)
                        Text("Your \(provider.displayName) key is saved in the Keychain.")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Codex.text)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Codex.green.opacity(0.1)))
                } else {
                    SecureField("Paste your \(provider.displayName) API key", text: $apiKeyInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.vertical, 2)
                        .fieldCard(focused: isApiKeyFocused)
                        .focused($isApiKeyFocused)
                        .onSubmit { if canContinue { goForward() } }
                        .accessibilityLabel("\(provider.displayName) API key")
                }

                Link(destination: provider.apiKeyURL) {
                    HStack(spacing: 4) {
                        Text(provider.getKeyTitle)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Codex.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Codex.accent.opacity(0.1)))
                    .fixedSize()
                }
                .focuslessButton()
                .help(provider.apiKeyURL.absoluteString)
            }

            if let costHint = provider.costHint {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Codex.accent)
                    Text(costHint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Codex.accent.opacity(0.06)))
                .accessibilityElement(children: .combine)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hasApiKey
                     ? "Change or remove it any time in Settings."
                     : "Stored in your macOS Keychain. If macOS asks for your login password, choose “Always Allow” and it will not ask again.")
                    .font(.system(size: 11))
                    .foregroundStyle(Codex.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Link("Pricing", destination: provider.pricingURL)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Codex.accent)
            }

            providerOptions
        }
    }

    /// Local needs no key: offer the model recommended for this Mac, which
    /// can also be fetched later in Settings → Models.
    @ViewBuilder
    private var localModelSection: some View {
        let recommended = localModels.assessments.first { $0.fit == .recommended }?.model
        let active = localModels.activeModel
        VStack(alignment: .leading, spacing: 9) {
            if active == nil, let external = localModels.activeExternalModel {
                HStack(spacing: 10) {
                    IconTile(systemImage: "cpu.fill", style: .filled(Codex.Tile.green), size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(external.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Codex.text)
                        Text("Your whisper.cpp model, ready. Dictation stays on this Mac.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                .padding(12)
                .background(BubbleSurface(cornerRadius: 14, elevation: 8))
            } else if let model = active ?? recommended {
                HStack(spacing: 10) {
                    IconTile(systemImage: "cpu.fill", style: .filled(Codex.Tile.green), size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(model.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Codex.text)
                            if active == nil {
                                SettingsBadge(text: "Recommended for this Mac")
                            }
                        }
                        Text(active == nil
                             ? "\(LocalModelRecommender.formatBytes(model.downloadBytes)) download · \(model.languageSummary)"
                             : "Installed and ready. Dictation stays on this Mac.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    LocalModelDownloadButton(model: model)
                }
                .padding(12)
                .background(BubbleSurface(cornerRadius: 14, elevation: 8))
            }

            Text("Local runs Whisper on your Mac: free, private, no API key. Text arrives after you stop speaking. You can continue now and download or switch models later in Settings → Models.")
                .font(.system(size: 11))
                .foregroundStyle(Codex.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { localModels.refresh() }
    }

    /// Provider-specific model / mode picker (same settings as before).
    @ViewBuilder
    private var providerOptions: some View {
        switch settings.sttProvider {
        case .openai:
            optionRow("Model") {
                Picker("Model", selection: $settings.openaiModel) {
                    ForEach(OpenAITranscribeModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
            }
        case .soniox:
            optionRow("Mode") {
                Picker("Mode", selection: $settings.sonioxMode) {
                    ForEach(SonioxTranscribeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .help("Real-time transcription costs more than Async.")
            }
        case .openrouter:
            optionRow("Model") {
                HStack(spacing: 8) {
                    Picker("Model", selection: $settings.openrouterModelID) {
                        ForEach(openRouterModels.pickerModels) { model in
                            Text(model.name).tag(model.id)
                        }
                    }
                    .disabled(openRouterModels.pickerModels.isEmpty)
                    if openRouterModels.isLoading {
                        ProgressView().controlSize(.small)
                    }
                }
                .onAppear { openRouterModels.ensureLoaded() }
            }
        case .xai:
            optionRow("Mode") {
                Picker("Mode", selection: $settings.xaiMode) {
                    ForEach(XaiTranscribeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .help("Real-time transcription costs more than Async.")
            }
        case .deepgram, .local:
            EmptyView()
        }
    }

    private func optionRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Codex.textSecondary)
            content()
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            Spacer(minLength: 0)
        }
    }

    private var microphoneStep: some View {
        VStack(spacing: 0) {
            OnboardingTitle(
                title: "Let \(AppBrand.name) hear you",
                subtitle: "\(AppBrand.name) only listens while you dictate. Audio goes straight to your provider."
            )
            .padding(.top, 10)

            MicrophoneArt(state: micState)
                .padding(.top, 26)

            PermissionStatusPill(
                state: micState,
                waitingText: micPromptShown ? "Waiting for your answer in the macOS prompt…" : "Microphone access needed",
                grantedText: "Microphone allowed",
                deniedText: "Microphone access is off"
            )
            .padding(.top, 18)

            Group {
                switch micState {
                case .waiting:
                    Button("Allow Microphone Access") { requestMicrophone() }
                        .controlSize(.large)
                case .denied:
                    VStack(spacing: 10) {
                        Text("macOS won’t ask again. Turn on \(AppBrand.name) under Privacy & Security → Microphone, then come back — this page updates by itself.")
                            .font(.system(size: 12))
                            .foregroundStyle(Codex.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 420)
                        Button("Open Microphone Settings") { openMicrophoneSettings() }
                            .controlSize(.large)
                    }
                case .granted:
                    Text("Nice — on to the last step.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Codex.textSecondary)
                }
            }
            .padding(.top, 18)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
    }

    private var accessibilityStep: some View {
        VStack(spacing: 0) {
            OnboardingTitle(
                title: "Let \(AppBrand.name) type for you",
                subtitle: "Drag \(AppBrand.name) into the Accessibility list in System Settings. It switches on by itself and setup moves on."
            )
            .padding(.top, 6)

            AccessibilityDragDemo()
                .padding(.top, 16)

            accessibilityActionCard
                .padding(.top, 16)

            accessibilityFootnote
                .padding(.top, 10)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 40)
    }

    private var accessibilityActionCard: some View {
        HStack(spacing: 14) {
            if accessibilityGranted {
                SuccessBurst(size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(AppBrand.name) can type for you now")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Codex.text)
                    Text("Access granted — later updates keep it.")
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textSecondary)
                }
                .transition(.opacity)
            } else {
                DraggableAppIconTile(size: 56, invitesDrag: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AlirAppIcon.runsFromAppBundle ? "Drag this icon into the list" : "Install \(AppBrand.bundleFileName) first")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Codex.text)
                    Text(AlirAppIcon.runsFromAppBundle
                         ? "Already listed? Just switch \(AppBrand.name) on."
                         : "Then drag it into the Accessibility list.")
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 8) {
                PermissionStatusPill(
                    state: accessibilityGranted ? .granted : .waiting,
                    waitingText: "Waiting for access",
                    grantedText: "Allowed"
                )
                if !accessibilityGranted {
                    Button("Open System Settings") { openAccessibilitySettings(prompt: true) }
                        .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Codex.Metrics.cardRadius, style: .continuous).fill(Codex.surface))
        .overlay(HairlineBorder(cornerRadius: Codex.Metrics.cardRadius, color: accessibilityGranted ? Codex.green.opacity(0.5) : Codex.cardBorder))
        .animation(OnboardingMotion.snappy, value: accessibilityGranted)
    }

    @ViewBuilder
    private var accessibilityFootnote: some View {
        if !accessibilityGranted {
            VStack(spacing: 6) {
                if manualCheckFailed {
                    HStack(spacing: 6) {
                        Text("Still not detected? macOS sometimes only notices after \(AppBrand.name) reopens.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textSecondary)
                        Button("Quit & Reopen") { TextPaster.relaunchApp() }
                            .buttonStyle(.link)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                } else {
                    HStack(spacing: 4) {
                        Text("Switched it on but nothing happened?")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textTertiary)
                        Button("Check again") { manualAccessibilityCheck() }
                            .buttonStyle(.link)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                Text("If macOS asks you to quit and reopen \(AppBrand.name), go ahead — setup continues where you left off.")
                    .font(.system(size: 11))
                    .foregroundStyle(Codex.textTertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var doneStep: some View {
        VStack(spacing: 0) {
            SuccessBurst(size: 72)
                .padding(.top, 34)

            OnboardingTitle(
                title: "You’re all set",
                subtitle: "\(AppBrand.name) lives in your menu bar. Try it in any text field."
            )
            .padding(.top, 22)

            VStack(spacing: 0) {
                doneRow(symbol: "keyboard", title: "Hold") {
                    KeyToken(text: settings.pressToSpeakKey.displayName)
                    Text("and speak")
                }
                Rectangle().fill(Codex.hairline).frame(height: 1).padding(.leading, 48)
                doneRow(symbol: "text.cursor", title: "Release") {
                    Text("to paste where your cursor is")
                }
                Rectangle().fill(Codex.hairline).frame(height: 1).padding(.leading, 48)
                doneRow(symbol: "gearshape", title: "Change") {
                    Text("your shortcut or provider any time in Settings")
                }
            }
            .background(RoundedRectangle(cornerRadius: Codex.Metrics.cardRadius, style: .continuous).fill(Codex.surface))
            .overlay(HairlineBorder(cornerRadius: Codex.Metrics.cardRadius, color: Codex.cardBorder))
            .frame(maxWidth: 440)
            .padding(.top, 28)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
    }

    private func doneRow<Trailing: View>(symbol: String, title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [Codex.glowStops[0], Codex.glowStops[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .padding(.trailing, 4)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Codex.text)
            trailing()
                .font(.system(size: 13))
                .foregroundStyle(Codex.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Codex.Metrics.rowInset)
        .frame(height: 46)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let previous = previousStep(before: step) {
                Button {
                    go(to: previous, forward: false)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("Back")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Codex.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .focuslessButton()
            }

            Spacer()

            primaryButton

            if step == .welcome || step == .done {
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var primaryButton: some View {
        Button(primaryTitle) { primaryAction() }
            .buttonStyle(BrandButtonStyle(minWidth: step == .welcome || step == .done ? 180 : 120))
            .keyboardShortcut(.defaultAction)
            .disabled(!canContinue)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get Started"
        case .done: return "Start Using \(AppBrand.name)"
        default: return "Continue"
        }
    }

    private func primaryAction() {
        if step == .done {
            onComplete()
        } else {
            goForward()
        }
    }

    // MARK: Navigation

    private func goForward() {
        guard canContinue else { return }
        if step == .provider, needsKey, !hasApiKey, !apiKeyInput.isEmpty {
            saveApiKeyInput()
        }
        go(to: nextStep(after: step), forward: true)
    }

    private func go(to target: OnboardingStep, forward: Bool) {
        guard target != step else { return }
        if step == .accessibility {
            docking.undock(restoreFrame: true, activate: false)
        }
        movingForward = forward
        withAnimation(OnboardingMotion.page) { step = target }
    }

    /// Side effects of arriving on a step: focus, system prompts, docking.
    private func enter(_ step: OnboardingStep) {
        switch step {
        case .provider:
            if needsKey, !hasApiKey {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { isApiKeyFocused = true }
            }
        case .microphone:
            if !micGranted, !micPromptShown, micStatus == .notDetermined {
                requestMicrophone()
            }
        case .accessibility:
            if !accessibilityGranted, !accessibilityPromptShown {
                accessibilityPromptShown = true
                openAccessibilitySettings(prompt: true)
            }
        case .welcome, .done:
            break
        }
    }

    // MARK: Key saving

    /// Same storage path as before the redesign: each provider's setter
    /// writes its Keychain item. Nothing here reads a stored secret.
    private func saveApiKeyInput() {
        switch settings.sttProvider {
        case .soniox:
            settings.apiKey = apiKeyInput
        case .deepgram:
            settings.deepgramApiKey = apiKeyInput
        case .openai:
            settings.openaiApiKey = apiKeyInput
        case .openrouter:
            settings.openrouterApiKey = apiKeyInput
        case .xai:
            settings.xaiApiKey = apiKeyInput
        case .local:
            break
        }
    }

    /// The field never shows a stored secret, so switching provider costs no
    /// Keychain read — which is what used to raise a password prompt here.
    private func clearApiKeyInputForProvider() {
        apiKeyInput = ""
    }

    // MARK: Permissions

    private static func readPermissions() -> (mic: AVAuthorizationStatus, accessibility: Bool) {
        if let fake = OnboardingDebug.fakedGrants {
            return (fake.contains("mic") ? .authorized : .notDetermined, fake.contains("ax"))
        }
        return (AVCaptureDevice.authorizationStatus(for: .audio), TextPaster.checkAccessibilityPermission())
    }

    private func refreshPermissions() {
        let state = Self.readPermissions()
        updateMicrophone(state.mic)
        updateAccessibility(state.accessibility)
    }

    private func updateMicrophone(_ status: AVAuthorizationStatus) {
        guard status != micStatus else { return }
        withAnimation(OnboardingMotion.snappy) { micStatus = status }
        guard status == .authorized, step == .microphone else { return }
        OnboardingHaptics.success()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if step == .microphone { go(to: nextStep(after: .microphone), forward: true) }
        }
    }

    private func updateAccessibility(_ granted: Bool) {
        guard granted != accessibilityGranted else { return }
        withAnimation(OnboardingMotion.snappy) { accessibilityGranted = granted }
        guard granted, step == .accessibility, !accessibilitySucceeded else { return }
        accessibilitySucceeded = true
        OnboardingHaptics.success()
        // Slide back from beside System Settings and bring Alir forward.
        docking.undock(restoreFrame: true, activate: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if step == .accessibility { go(to: .done, forward: true) }
        }
    }

    private func requestMicrophone() {
        guard !OnboardingDebug.suppressSideEffects else { return }
        micPromptShown = true
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            DispatchQueue.main.async {
                updateMicrophone(AVCaptureDevice.authorizationStatus(for: .audio))
            }
        }
    }

    private func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    /// System prompt (registers Alir in the list) + the exact Privacy pane,
    /// with this window docked beside it so the icon can be dragged across.
    private func openAccessibilitySettings(prompt: Bool) {
        guard !OnboardingDebug.suppressSideEffects else { return }
        if prompt {
            TextPaster.requestAccessibilityPermission()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            TextPaster.openAccessibilitySettings()
            docking.dockBesideSystemSettings()
        }
    }

    private func manualAccessibilityCheck() {
        AccessibilityTrustMonitor.shared.poll()
        let trusted = TextPaster.checkAccessibilityPermission()
        updateAccessibility(trusted)
        if !trusted {
            withAnimation(OnboardingMotion.snappy) { manualCheckFailed = true }
        }
    }
}
