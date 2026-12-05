import SwiftUI
import AVFoundation
import TypesterCore

struct DictationPane: View {
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var cleanupModels = LocalModelStore.cleanup
    @EnvironmentObject private var navigator: SettingsNavigator
    /// OpenRouter id being typed; saved on Return or Save.
    @State private var customModelDraft = ""
    @State private var showsCustomModelField = false

    var body: some View {
        SettingsGroup("Trigger") {
            SettingsNavigationRow(
                title: "Dictation shortcut",
                subtitle: settings.activationMode == .pressToSpeak
                    ? "Hold the key and speak; release to paste."
                    : "Press to start recording; press again to stop.",
                systemImage: "command",
                value: triggerSummary,
                showsDivider: false
            ) {
                navigator.select(.shortcuts, anchor: .trigger)
            }
        }

        SettingsGroup(
            "Transcription",
            footer: settings.sttProvider.isBatchTranscription
                ? "Paste on pause is unavailable for batch providers (no live endpoints while recording)."
                : "Paste on pause off (recommended): keep streaming while you speak and paste only when you stop. On: paste each time a short pause is detected.",
            anchor: .transcription
        ) {
            SettingsToggleRow(
                title: "Paste on pause",
                subtitle: "Paste each utterance as soon as you pause.",
                systemImage: "pause.circle",
                isOn: $settings.pasteOnPause,
                disabled: settings.sttProvider.isBatchTranscription
            )
            SettingsToggleRow(
                title: "Copy transcript to clipboard",
                subtitle: "Keep each transcript on your clipboard so you can press ⌘V to paste it again — handy when no text field was focused.",
                systemImage: "doc.on.clipboard",
                isOn: $settings.copyTranscriptToClipboard
            )
            SettingsToggleRow(
                title: "Remove filler words",
                subtitle: "Strip hesitation sounds like “uh”, “um”, “you know” before pasting.",
                systemImage: "scissors",
                isOn: $settings.removeFillerWords
            )
            SettingsToggleRow(
                title: "Add a space after transcription",
                subtitle: "End each paste with a space so the next dictation starts as a new word. Off: nothing is added after the text.",
                systemImage: "space",
                isOn: $settings.addSpaceAfterTranscription
            )
            SettingsRow(
                "Punctuation",
                subtitle: "How much punctuation to keep. \(settings.transcriptStyle.helpText)",
                systemImage: "textformat",
                showsDivider: false
            ) {
                Picker("Punctuation", selection: $settings.transcriptStyle) {
                    ForEach(TranscriptStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }

        cleanupGroup

        SettingsGroup(
            "Voice focus",
            footer: "On: Soniox and Deepgram keep only the first speaker after you start dictating. Alir leaves the mic path untouched — Apple voice processing records silence on some Macs, so pick Voice Isolation under macOS mic mode when you want noise isolation.",
            anchor: .voiceFocus
        ) {
            SettingsToggleRow(
                title: "Focus on my voice",
                subtitle: "Reduce other people’s speech in dictation. Keeps only the first speaker after you start dictating (Soniox and Deepgram).",
                systemImage: "person.wave.2",
                isOn: $settings.focusOnMyVoice,
                showsDivider: settings.focusOnMyVoice
            )

            if settings.focusOnMyVoice {
                SettingsRow(
                    "macOS mic mode",
                    subtitle: "Voice Isolation in Control Center works best. Alir cannot turn it on for you.",
                    systemImage: "mic.badge.plus",
                    showsDivider: false
                ) {
                    HStack(spacing: 10) {
                        Text(activeMicrophoneModeLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(Codex.textSecondary)
                        Button("Mic Modes…") {
                            AVCaptureDevice.showSystemUserInterface(.microphoneModes)
                        }
                        .buttonStyle(.pill)
                        .help("Open the macOS microphone mode menu")
                    }
                }
            }
        }
    }

    private var triggerSummary: String {
        switch settings.activationMode {
        case .pressToSpeak:
            return "Hold \(settings.pressToSpeakKey.displayName)"
        case .hotkey:
            return KeyboardShortcutsPane.describe(settings.shortcutKeys)
        }
    }

    private var activeMicrophoneModeLabel: String {
        switch AVCaptureDevice.activeMicrophoneMode {
        case .voiceIsolation: return "Voice Isolation"
        case .wideSpectrum: return "Wide Spectrum"
        case .standard: return "Standard"
        @unknown default: return "Unknown"
        }
    }

    // MARK: Cleanup

    private static let customModelTag = "__custom__"

    private var cleanupGroup: some View {
        SettingsGroup(
            "Cleanup",
            footer: cleanupFooter,
            anchor: .cleanup
        ) {
            SettingsRow(
                "Clean up dictation",
                subtitle: "Fix punctuation, drop filler words and correct obvious slips, in the language you spoke. Never translates.",
                systemImage: "wand.and.stars",
                showsDivider: settings.cleanupEngine != .off
            ) {
                PillSegmentedControl(
                    options: CleanupEngine.allCases.map { ($0.displayName, $0) },
                    selection: engineBinding
                )
                .frame(width: 270)
                .accessibilityLabel("Cleanup engine")
            }

            switch settings.cleanupEngine {
            case .off:
                EmptyView()
            case .onDevice:
                SettingsNavigationRow(
                    title: "Cleanup model",
                    subtitle: onDeviceSubtitle,
                    systemImage: "text.badge.checkmark",
                    value: cleanupModels.activeModel?.name ?? "None",
                    showsDivider: false
                ) {
                    navigator.select(.models, anchor: .cleanupModels)
                }
            case .cloud:
                cloudRows
            }
        }
    }

    @ViewBuilder
    private var cloudRows: some View {
        let provider = settings.cleanupCloudProvider
        let hasKey = settings.hasAPIKey(for: provider.keyProvider)

        SettingsRow(
            "Provider",
            subtitle: "Uses the API key you saved for dictation.",
            systemImage: "cloud"
        ) {
            Picker("Provider", selection: $settings.cleanupCloudProvider) {
                ForEach(CloudCleanupProvider.allCases) { option in
                    Text(settings.hasAPIKey(for: option.keyProvider) ? option.displayName : "\(option.displayName) (no key)")
                        .tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }

        SettingsRow(
            "Model",
            subtitle: modelSubtitle(for: provider),
            systemImage: "cpu",
            showsDivider: true
        ) {
            Picker("Model", selection: modelBinding(for: provider)) {
                ForEach(provider.models) { model in
                    Text(model.name).tag(model.id)
                }
                if provider.acceptsCustomModelID {
                    Divider()
                    Text("Other model…").tag(Self.customModelTag)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }

        if provider.acceptsCustomModelID, isCustomModel(for: provider) {
            SettingsRow(
                "OpenRouter model id",
                subtitle: "Any chat model listed on openrouter.ai/models, for example vendor/model-name.",
                systemImage: "character.cursor.ibeam"
            ) {
                HStack(spacing: 6) {
                    TextField(provider.defaultModelID, text: $customModelDraft)
                        .textFieldStyle(.plain)
                        .font(.mono(12))
                        .autocorrectionDisabled()
                        .fieldCard()
                        .frame(width: 190)
                        .onSubmit { saveCustomModel(for: provider) }
                        .accessibilityLabel("OpenRouter model id")
                    Button("Save") { saveCustomModel(for: provider) }
                        .buttonStyle(.pill)
                        .fixedSize()
                        .disabled(customModelDraft.trimmingCharacters(in: .whitespaces).isEmpty
                            || customModelDraft == settings.cleanupCloudModelID(for: provider))
                }
            }
        }

        SettingsCardContent {
            VStack(alignment: .leading, spacing: 8) {
                if !hasKey {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        InlineNote(
                            text: "No \(provider.displayName) key is saved, so dictation is typed without cleanup. In Provider, choose \(provider.displayName) and paste your key; you can switch back to your speech provider afterwards.",
                            tone: .warning
                        )
                        Spacer(minLength: 0)
                        Button("Open Provider") { navigator.select(.provider, anchor: .apiKey) }
                            .buttonStyle(.pill)
                    }
                }
                InlineNote(text: privacyNote(for: provider))
                InlineNote(text: "Soniox and Deepgram keys can’t be used for cleanup: those services offer speech recognition only, no text model.")
            }
        }
        .onAppear { syncCustomModelDraft(for: provider) }
        .onChange(of: provider) { syncCustomModelDraft(for: $0) }
    }

    private var engineBinding: Binding<CleanupEngine> {
        Binding(
            get: { settings.cleanupEngine },
            set: { engine in
                if engine == .cloud, !settings.hasAPIKey(for: settings.cleanupCloudProvider.keyProvider),
                   let withKey = CloudCleanupProvider.allCases.first(where: { settings.hasAPIKey(for: $0.keyProvider) }) {
                    // Start from a provider that can actually clean.
                    settings.cleanupCloudProvider = withKey
                }
                settings.cleanupEngine = engine
                if engine == .onDevice { TranscriptCleanupService.shared.prewarm() }
            }
        )
    }

    private func modelBinding(for provider: CloudCleanupProvider) -> Binding<String> {
        Binding(
            get: { isCustomModel(for: provider) ? Self.customModelTag : settings.cleanupCloudModelID(for: provider) },
            set: { id in
                if id == Self.customModelTag {
                    showsCustomModelField = true
                } else {
                    showsCustomModelField = false
                    settings.setCleanupCloudModelID(id, for: provider)
                }
            }
        )
    }

    private func isCustomModel(for provider: CloudCleanupProvider) -> Bool {
        guard provider.acceptsCustomModelID else { return false }
        let id = settings.cleanupCloudModelID(for: provider)
        return showsCustomModelField || !provider.isListedModel(id)
    }

    private func saveCustomModel(for provider: CloudCleanupProvider) {
        settings.setCleanupCloudModelID(customModelDraft, for: provider)
        customModelDraft = settings.cleanupCloudModelID(for: provider)
        // A cleared field or a catalog id goes back to the menu.
        showsCustomModelField = !provider.isListedModel(customModelDraft)
    }

    private func syncCustomModelDraft(for provider: CloudCleanupProvider) {
        let id = settings.cleanupCloudModelID(for: provider)
        let isCustom = provider.acceptsCustomModelID && !provider.isListedModel(id)
        customModelDraft = isCustom ? id : ""
        showsCustomModelField = isCustom
    }

    private func modelSubtitle(for provider: CloudCleanupProvider) -> String {
        let model = provider.model(for: settings.cleanupCloudModelID(for: provider))
        guard let price = model.price else { return "Billed by OpenRouter at that model’s rate." }
        let recommended = model.id == provider.defaultModelID ? "Recommended. " : ""
        return "\(recommended)\(price) per million tokens in / out; a sentence uses a few hundred."
    }

    private func privacyNote(for provider: CloudCleanupProvider) -> String {
        let model = settings.cleanupCloudModelID(for: provider)
        let destination = provider == .openrouter
            ? "OpenRouter, which passes it to the provider of \(model)"
            : "\(provider.displayName) (\(model))"
        return "Each finished transcript is sent to \(destination) to be cleaned, and billed to your account. Only the text is sent, never audio."
    }

    private var onDeviceSubtitle: String? {
        if !TranscriptCleanupService.isRuntimeAvailable {
            return "This build of Alir was made without the on-device runtime."
        }
        return cleanupModels.activeModel == nil ? "Download one to use cleanup." : nil
    }

    private var cleanupFooter: String {
        switch settings.cleanupEngine {
        case .off:
            return "On-device runs a small model on this Mac. Cloud API sends the text to OpenAI, OpenRouter or xAI with the key you already saved."
        case .onDevice:
            return "Runs on this Mac after transcription and before the text is typed. If the model is slow or unsure, the transcript is typed as is."
        case .cloud:
            return "Runs after transcription and before the text is typed. If the provider is slow, fails or answers oddly, the transcript is typed as is."
        }
    }
}
