import SwiftUI
import AppKit
import TypesterCore

struct ProviderPane: View {
    @ObservedObject var drafts: APIKeyDrafts
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var openRouterModels = OpenRouterModelsStore.shared
    @ObservedObject private var localModels = LocalModelStore.shared
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        SettingsGroup(
            "Speech-to-text provider",
            footer: "Cloud providers are pay as you go: you pay the provider directly for what you dictate — Alir never sees your audio. Local runs on this Mac for free.",
            anchor: .provider
        ) {
            let order = STTProviderType.displayOrder
            ForEach(order, id: \.self) { provider in
                ProviderChoiceRow(
                    provider: provider,
                    isSelected: settings.sttProvider == provider,
                    isReady: settings.isProviderReady(provider),
                    showsDivider: provider != order.last
                ) {
                    settings.sttProvider = provider
                }
            }
        }
        .onChangeCompat(of: settings.sttProvider) { provider in
            if provider == .openrouter {
                openRouterModels.ensureLoaded()
            }
        }

        // Key before model: without a key nothing works, so its CTA stays
        // above the fold. Local needs no key.
        if settings.sttProvider.requiresAPIKey {
            apiKeyGroup
        }

        SettingsGroup(
            "\(settings.sttProvider.displayName) model",
            anchor: settings.sttProvider == .local ? .localModel : .model
        ) {
            modelRows
        }
    }

    // MARK: Model

    @ViewBuilder
    private var modelRows: some View {
        switch settings.sttProvider {
        case .openai:
            SettingsRow(
                "Model",
                subtitle: settings.openaiModel.rawValue,
                systemImage: "cpu",
                showsDivider: false
            ) {
                Picker("Model", selection: $settings.openaiModel) {
                    ForEach(OpenAITranscribeModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }

        case .soniox:
            SettingsRow(
                "Mode",
                subtitle: modeDescription(realtime: settings.sonioxMode == .realtime),
                systemImage: "dial.medium",
                showsDivider: true
            ) {
                Picker("Mode", selection: $settings.sonioxMode) {
                    ForEach(SonioxTranscribeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help("Real-time transcription costs more than Async.")
            }
            sonioxCustomModelRow

        case .deepgram:
            SettingsRow("Model", systemImage: "cpu", showsDivider: false) {
                KeyToken(text: settings.sttProvider.modelID)
            }

        case .openrouter:
            openRouterModelRow

        case .xai:
            SettingsRow(
                "Mode",
                subtitle: modeDescription(realtime: settings.xaiMode == .realtime),
                systemImage: "dial.medium",
                showsDivider: false
            ) {
                HStack(spacing: 8) {
                    KeyToken(text: settings.xaiMode.modelID)
                    Picker("Mode", selection: $settings.xaiMode) {
                        ForEach(XaiTranscribeMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .help("Real-time transcription costs more than Async.")
                }
            }

        case .local:
            localModelRows
        }
    }

    /// The installed model in use, a picker when there are several, and the
    /// way to the Models pane to download or delete them.
    @ViewBuilder
    private var localModelRows: some View {
        let installed = localModels.installedModels.map { (id: $0.id, name: $0.name) }
            + localModels.externalModels
                .filter { localModels.state(for: $0.id).isInstalled }
                .map { (id: $0.id, name: "\($0.displayName) · \($0.fileName)") }
        if installed.isEmpty {
            SettingsRow(
                "No model downloaded",
                subtitle: "Local transcription needs an on-device model. Pick one sized for this Mac in Models.",
                systemImage: "exclamationmark.triangle",
                showsDivider: true
            ) {
                Button("Get a Model") { navigator.select(.models, anchor: .localModels) }
                    .buttonStyle(.pillProminent)
            }
        } else {
            SettingsRow(
                "Model",
                subtitle: localModels.activeModel.map { "\($0.languageSummary)" }
                    ?? localModels.activeExternalModel.map { "whisper.cpp · \($0.info.detail)" },
                systemImage: "cpu",
                showsDivider: true
            ) {
                Picker("Model", selection: Binding(
                    get: { localModels.activeModelID ?? installed[0].id },
                    set: { localModels.setActive($0) }
                )) {
                    ForEach(installed, id: \.id) { model in
                        Text(model.name).tag(model.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }
        SettingsNavigationRow(
            title: "Manage on-device models",
            subtitle: "Download, switch, or delete Whisper models.",
            systemImage: "square.and.arrow.down",
            value: installed.isEmpty ? nil : "\(installed.count) installed",
            showsDivider: false
        ) {
            navigator.select(.models)
        }
    }

    private func modeDescription(realtime: Bool) -> String {
        realtime
            ? "Real-time streams live text while you speak."
            : "Async records locally, then transcribes after you stop (no live text)."
    }

    /// Lets the user point Typester at a newer Soniox model by name, without a
    /// code change. Blank uses the built-in default shown as the placeholder.
    private var sonioxCustomModelRow: some View {
        let mode = settings.sonioxMode
        let binding = mode == .realtime ? $settings.sonioxRealtimeModel : $settings.sonioxAsyncModel
        let isCustom = !binding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return SettingsRow(
            "Model name",
            subtitle: "Leave blank to use \(mode.defaultModelID). Type another Soniox model name (for example a newer release) to switch without updating Alir.",
            systemImage: "cpu",
            showsDivider: false
        ) {
            HStack(spacing: 6) {
                TextField(mode.defaultModelID, text: binding)
                    .textFieldStyle(.plain)
                    .font(.mono(12))
                    .autocorrectionDisabled()
                    .fieldCard()
                    .frame(width: 190)
                    .accessibilityLabel("Soniox model name")

                if isCustom {
                    Button("Reset") { binding.wrappedValue = "" }
                        .buttonStyle(.pill)
                        .help("Use the built-in default, \(mode.defaultModelID).")
                }
            }
        }
    }

    private var openRouterModelRow: some View {
        VStack(spacing: 0) {
            SettingsRow(
                "Model",
                subtitle: "Records locally, then transcribes after you stop (no live text). Models refresh automatically from OpenRouter.",
                systemImage: "cpu",
                showsDivider: false
            ) {
                HStack(spacing: 6) {
                    if openRouterModels.isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Picker("Model", selection: $settings.openrouterModelID) {
                        ForEach(openRouterModels.pickerModels) { model in
                            Text(model.name).tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    .disabled(openRouterModels.pickerModels.isEmpty)

                    IconButton(systemImage: "arrow.clockwise", label: "Refresh OpenRouter transcription models") {
                        openRouterModels.refresh(force: true)
                    }
                    .disabled(openRouterModels.isLoading)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                KeyToken(text: settings.openrouterModelID)
                if let error = openRouterModels.lastError, openRouterModels.models.isEmpty {
                    InlineNote(text: error, tone: .error)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, SettingsRowMetrics.dividerInset(hasIcon: true))
            .padding(.trailing, Codex.Metrics.rowInset)
            .padding(.bottom, 12)
        }
        .onAppear {
            openRouterModels.ensureLoaded()
        }
    }

    // MARK: API key

    /// Placeholder dots shown when a key is stored. A fixed run on purpose: the
    /// real length would mean reading the secret just to render the field.
    private static let maskedKeyPlaceholder = String(repeating: "•", count: 28)

    /// Everything the key field needs for the selected provider.
    private struct APIKeyFieldConfig {
        var provider: STTProviderType
        var hasSavedKey: Bool
        /// Reads the stored secret, only ever called when the user asks to see it.
        var loadStored: () -> String?
        var save: (String) -> Void
        var remove: () -> Void
    }

    private var apiKeyConfig: APIKeyFieldConfig {
        let provider = settings.sttProvider
        let saved = settings.hasAPIKey(for: provider)
        switch provider {
        case .soniox:
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: saved,
                loadStored: { settings.apiKey },
                save: { settings.apiKey = $0 }, remove: { settings.apiKey = nil }
            )
        case .deepgram:
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: saved,
                loadStored: { settings.deepgramApiKey },
                save: { settings.deepgramApiKey = $0 }, remove: { settings.deepgramApiKey = nil }
            )
        case .openai:
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: saved,
                loadStored: { settings.openaiApiKey },
                save: { settings.openaiApiKey = $0 }, remove: { settings.openaiApiKey = nil }
            )
        case .openrouter:
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: saved,
                loadStored: { settings.openrouterApiKey },
                save: { settings.openrouterApiKey = $0 }, remove: { settings.openrouterApiKey = nil }
            )
        case .xai:
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: saved,
                loadStored: { settings.xaiApiKey },
                save: { settings.xaiApiKey = $0 }, remove: { settings.xaiApiKey = nil }
            )
        case .local:
            // Never shown: the key group is hidden for providers without a key.
            return APIKeyFieldConfig(
                provider: provider, hasSavedKey: false,
                loadStored: { nil }, save: { _ in }, remove: {}
            )
        }
    }

    @ViewBuilder
    private var apiKeyGroup: some View {
        let config = apiKeyConfig
        let input = drafts.input(for: config.provider)
        let revealed = drafts.revealed[config.provider] ?? ""
        let isEditing = !input.wrappedValue.isEmpty && input.wrappedValue != revealed

        SettingsGroup(
            "\(config.provider.displayName) API key",
            footer: "Stored in your macOS Keychain — never leaves this Mac except to call the provider. If macOS asks for your login password, choose “Always Allow” and it will not ask again.",
            anchor: .apiKey
        ) {
                apiKeyField(config: config, isEditing: isEditing, revealed: revealed)

                SettingsDivider()
                getKeyRow(for: config.provider, hasSavedKey: config.hasSavedKey)

                if settings.keychainAccessBlocked {
                    SettingsDivider()
                    SettingsCardContent {
                        VStack(alignment: .leading, spacing: 8) {
                            InlineNote(
                                text: "A key is stored, but macOS has not authorised Alir to read it.",
                                tone: .warning
                            )
                            Button("Allow access to stored keys") {
                                settings.requestKeychainAccess()
                            }
                            .buttonStyle(.pill)
                        }
                    }
                }
        }
    }

    /// "Get a Soniox API key ↗" + Pricing: the way in for someone without a key.
    private func getKeyRow(for provider: STTProviderType, hasSavedKey: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            getKeyButtons(for: provider, hasSavedKey: hasSavedKey)
            if let hint = provider.costHint {
                InlineNote(text: hint)
            }
        }
        .padding(.leading, SettingsRowMetrics.dividerInset(hasIcon: true) - 4)
        .padding(.trailing, Codex.Metrics.rowInset)
        .padding(.vertical, 11)
    }

    private func getKeyButtons(for provider: STTProviderType, hasSavedKey: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                NSWorkspace.shared.open(provider.apiKeyURL)
            } label: {
                HStack(spacing: 4) {
                    Text(provider.getKeyTitle)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
            }
            .buttonStyle(PillButtonStyle(prominent: !hasSavedKey))
            .help(provider.apiKeyURL.absoluteString)
            .accessibilityHint("Opens \(provider.displayName) in your browser")

            Button {
                NSWorkspace.shared.open(provider.pricingURL)
            } label: {
                HStack(spacing: 3) {
                    Text("Pricing")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .font(.system(size: 12))
                .foregroundStyle(Codex.azure)
            }
            .focuslessButton()
            .help(provider.pricingURL.absoluteString)
            .accessibilityLabel("\(provider.displayName) pricing")
            .accessibilityHint("Opens in your browser")

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func apiKeyField(
        config: APIKeyFieldConfig,
        isEditing: Bool,
        revealed: String
    ) -> some View {
        let key = drafts.input(for: config.provider)
        let showKey = drafts.isShown(for: config.provider)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                IconTile(systemImage: "key.fill", size: SettingsRowMetrics.iconSize)

                ZStack {
                    if showKey.wrappedValue {
                        SingleLineTextField(text: key)
                    } else {
                        // A stored key is shown as a masked placeholder, not read:
                        // the field looks like it holds something without the
                        // Keychain being touched. The eye reveals the real value.
                        SecureField(
                            config.hasSavedKey && key.wrappedValue.isEmpty ? Self.maskedKeyPlaceholder : "Paste your API key",
                            text: key
                        )
                        .textFieldStyle(.plain)
                        .font(.mono(12.5))
                    }
                }
                .fieldCard()
                .accessibilityLabel("\(config.provider.displayName) API key")

                IconButton(
                    systemImage: showKey.wrappedValue ? "eye.slash" : "eye",
                    label: showKey.wrappedValue ? "Hide key" : "Show saved key",
                    size: 24
                ) {
                    if !showKey.wrappedValue, key.wrappedValue.isEmpty, config.hasSavedKey {
                        // Reveal the stored key on demand. The field starts empty
                        // by design, so without this the eye looked broken: it
                        // toggled a field with nothing in it.
                        let stored = config.loadStored() ?? ""
                        key.wrappedValue = stored
                        drafts.revealed[config.provider] = stored
                    }
                    showKey.wrappedValue.toggle()
                }

                // A stored key is never read back for display, so the tick is
                // what says "there is one" — no secret leaves the Keychain.
                if config.hasSavedKey && !isEditing {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Codex.green)
                        .help("Saved in your Keychain")
                        .accessibilityLabel("Saved in your Keychain")
                }
            }

            if isEditing {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") {
                        drafts.clear(config.provider)
                    }
                    .buttonStyle(.pill)

                    Button("Save") {
                        config.save(key.wrappedValue)
                        drafts.clear(config.provider)
                    }
                    .buttonStyle(.pillProminent)
                }
            } else if config.hasSavedKey {
                HStack(spacing: 8) {
                    Text(revealed.isEmpty
                         ? "Saved in your Keychain. Paste a new key to replace it."
                         : "This is your saved key. Paste a new one to replace it.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textSecondary)
                        .padding(.leading, SettingsRowMetrics.iconSize + 8)

                    Spacer()

                    Button("Remove") {
                        config.remove()
                        drafts.clear(config.provider)
                    }
                    .buttonStyle(.pill)
                }
            }
        }
        .padding(.horizontal, Codex.Metrics.rowInset)
        .padding(.vertical, 12)
    }
}

// MARK: - Provider choice

/// One provider in the picker list: radio mark, name (with a "Recommended"
/// badge on Soniox), tagline, and a key icon once a key is saved (a chip icon
/// once Local has a model).
private struct ProviderChoiceRow: View {
    let provider: STTProviderType
    let isSelected: Bool
    let isReady: Bool
    let showsDivider: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Button {
                if reduceMotion { action() } else { withAnimation(Codex.Motion.quick) { action() } }
            } label: {
                HStack(spacing: SettingsRowMetrics.iconSpacing) {
                    RadioMark(isOn: isSelected)
                        .frame(width: SettingsRowMetrics.iconSize)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(provider.displayName)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(Codex.text)
                            if provider.isRecommended {
                                SettingsBadge(text: "Recommended")
                            }
                            if !provider.requiresAPIKey {
                                SettingsBadge(text: "Offline", tint: Codex.green)
                            }
                        }
                        Text(provider.tagline)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if isReady {
                        Image(systemName: provider.requiresAPIKey ? "key.fill" : "cpu.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Codex.textTertiary)
                            .help(readyText)
                    }
                }
                .padding(.horizontal, Codex.Metrics.rowInset)
                .padding(.vertical, 10)
                .background(hovering && !isSelected ? Codex.hover : Color.clear)
                .contentShape(Rectangle())
            }
            .bubblePressButton(scale: 0.99)
            .onHover { hovering = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(provider.isRecommended ? "\(provider.displayName), recommended" : provider.displayName)
            .accessibilityValue(provider.tagline + (isReady ? ". \(readyText)" : ""))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)

            if showsDivider {
                SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: true))
            }
        }
    }

    private var readyText: String {
        provider.requiresAPIKey ? "API key saved" : "On-device model ready"
    }
}

/// Radio-style selection mark in the accent color (also used by the Models pane).
struct RadioMark: View {
    let isOn: Bool

    var body: some View {
        ZStack {
            if isOn {
                Circle().fill(Codex.accent)
                Circle().fill(Color.white).frame(width: 6, height: 6)
            } else {
                Circle().fill(Codex.surfaceInset)
                Circle().stroke(Codex.keycapEdge, lineWidth: 1)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

// MARK: - Key input

/// Plain AppKit text field for the revealed key: single line, SF Pro,
/// truncating at the head so the end of a long key stays visible.
struct SingleLineTextField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSTextField {
        let textField = NSTextField()
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.focusRingType = .none
        if let cell = textField.cell as? NSTextFieldCell {
            cell.usesSingleLineMode = true
            cell.isScrollable = true
            cell.lineBreakMode = .byTruncatingHead
        }
        textField.font = .systemFont(ofSize: 12.5)
        textField.textColor = .labelColor
        textField.placeholderString = "sk-…"
        textField.delegate = context.coordinator
        return textField
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SingleLineTextField

        init(_ parent: SingleLineTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            parent.text = textField.stringValue
        }
    }
}
