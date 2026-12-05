import SwiftUI
import TypesterCore

struct DictionaryPane: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var showingAddTerm = false

    var body: some View {
        learningGroup
            .sheet(isPresented: $showingAddTerm) {
                AddTermView { term in
                    if !settings.dictionaryTerms.contains(term) {
                        settings.dictionaryTerms.append(term)
                    }
                }
            }

        switch settings.sttProvider {
        case .deepgram:
            providerNote(
                "Deepgram behavior",
                "Learned corrections still replace matching words locally before paste. Deepgram does not receive Alir dictionary hints."
            )
        case .xai:
            providerNote(
                "xAI behavior",
                "Dictionary terms are sent to xAI as key-term hints. Domain and topic are not used by xAI."
            )
            termsGroup
        default:
            contextGroup
            termsGroup
        }

        if !settings.correctionPairs.isEmpty {
            correctionsGroup
        }
    }

    // MARK: Groups

    private var learningGroup: some View {
        SettingsGroup(
            "Automatic learning",
            footer: "Alir watches only the text range it just pasted, for up to 30 seconds. Corrections stay on this Mac. Password and other secure fields are never observed.",
            anchor: .learning
        ) {
            SettingsToggleRow(
                title: "Learn from corrections",
                subtitle: "Automatically save short word or phrase corrections you make immediately after dictation.",
                systemImage: "brain",
                isOn: $settings.automaticDictionaryLearningEnabled,
                showsDivider: settings.automaticDictionaryLearningEnabled
            )

            if settings.automaticDictionaryLearningEnabled {
                SettingsToggleRow(
                    title: "Show learned toast",
                    subtitle: "Briefly show a small confirmation when a correction is saved.",
                    systemImage: "bubble.left",
                    isOn: $settings.showLearningHUD,
                    showsDivider: false
                )
            }
        }
    }

    private func providerNote(_ title: String, _ text: String) -> some View {
        SettingsGroup(title) {
            SettingsCardContent {
                HStack(alignment: .top, spacing: SettingsRowMetrics.iconSpacing) {
                    IconTile(systemImage: "info", size: SettingsRowMetrics.iconSize)
                    Text(text)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                }
            }
        }
    }

    private var contextGroup: some View {
        SettingsGroup(
            "Context",
            footer: settings.sttProvider == .openai
                ? "Optional domain and topic are sent as transcription context to OpenAI."
                : "Optional domain and topic help Soniox bias recognition toward your subject matter.",
            anchor: .context
        ) {
            SettingsRow("Domain", systemImage: "building.2") {
                TextField("e.g. Healthcare", text: $settings.contextDomain)
                    .textFieldStyle(.plain)
                    .fieldCard()
                    .frame(width: 240)
                    .accessibilityLabel("Domain")
            }
            SettingsRow("Topic", systemImage: "text.bubble", showsDivider: false) {
                TextField("e.g. Product standup", text: $settings.contextTopic)
                    .textFieldStyle(.plain)
                    .fieldCard()
                    .frame(width: 240)
                    .accessibilityLabel("Topic")
            }
        }
    }

    private var termsGroup: some View {
        SettingsGroup(
            "Dictionary terms",
            footer: "Add domain-specific words, names, or technical terms to improve recognition accuracy.",
            anchor: .terms,
            accessory: {
                Button {
                    showingAddTerm = true
                } label: {
                    Label("Add Term", systemImage: "plus")
                }
                .buttonStyle(.pill)
            },
            content: {
                if settings.dictionaryTerms.isEmpty {
                    SettingsCardContent {
                        Text("No terms yet. Add the names and jargon you dictate often.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Codex.textTertiary)
                    }
                } else {
                    ForEach(Array(settings.dictionaryTerms.enumerated()), id: \.element) { index, term in
                        termRow(term, showsDivider: index < settings.dictionaryTerms.count - 1)
                    }
                }
            }
        )
    }

    private var correctionsGroup: some View {
        let hasAutomatic = settings.correctionPairs.contains(where: { $0.source == .automatic })
        return SettingsGroup(
            "Corrections",
            footer: correctionFooter,
            anchor: .corrections,
            accessory: {
                if hasAutomatic {
                    Button("Clear Automatic") {
                        settings.clearAutomaticCorrections()
                    }
                    .buttonStyle(.pill)
                    .help("Remove every correction Alir learned automatically")
                }
            },
            content: {
                ForEach(Array(settings.correctionPairs.enumerated()), id: \.element.id) { index, pair in
                    correctionRow(pair, showsDivider: index < settings.correctionPairs.count - 1)
                }
            }
        )
    }

    private var correctionFooter: String {
        switch settings.sttProvider {
        case .openai:
            return "Words are replaced locally before paste; correct terms are also sent as OpenAI keywords."
        case .soniox:
            return "Words are replaced locally before paste; correct terms are also sent to Soniox."
        case .deepgram:
            return "Words are replaced locally before paste. Deepgram does not receive dictionary hints."
        case .openrouter:
            return "Words are replaced locally before paste. OpenRouter transcription does not receive dictionary hints."
        case .xai:
            return "Words are replaced locally before paste; correct terms are also sent to xAI as key-term hints."
        case .local:
            return "Words are replaced locally before paste; correct terms also prompt the on-device Whisper model."
        }
    }

    // MARK: Rows

    private func termRow(_ term: String, showsDivider: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(term)
                    .font(.mono(12.5))
                    .foregroundStyle(Codex.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)

                Spacer()

                IconButton(systemImage: "xmark", label: "Remove \(term)") {
                    settings.dictionaryTerms.removeAll { $0 == term }
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 8)

            if showsDivider { SettingsDivider() }
        }
    }

    private func correctionRow(_ pair: CorrectionPair, showsDivider: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(pair.wrong)
                        .strikethrough(true, color: Codex.textTertiary)
                        .foregroundStyle(Codex.textTertiary)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Codex.textTertiary)
                        .accessibilityLabel("becomes")
                    Text(pair.right)
                        .foregroundStyle(Codex.text)
                }
                .font(.mono(12.5))
                .lineLimit(1)

                Text(pair.source == .automatic ? "Automatic" : "Taught")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(pair.source == .automatic ? Codex.green : Codex.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(pair.source == .automatic ? Codex.green.opacity(0.12) : Codex.surfaceInset)
                    )

                Spacer()

                IconButton(systemImage: "xmark", label: "Remove correction \(pair.wrong) to \(pair.right)") {
                    settings.removeCorrection(id: pair.id)
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 8)

            if showsDivider { SettingsDivider() }
        }
    }
}

// MARK: - Add term

struct AddTermView: View {
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var term: String = ""
    @FocusState private var focused: Bool

    private var trimmed: String {
        term.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Add term")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Codex.text)

                TextField("Word or phrase", text: $term)
                    .textFieldStyle(.plain)
                    .font(.mono(12.5))
                    .fieldCard(focused: focused)
                    .focused($focused)
                    .onSubmit(save)
            }
            .padding(16)

            Rectangle()
                .fill(Codex.hairline)
                .frame(height: 1)

            HStack {
                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.pill)

                Button("Add") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.pillProminent)
                .disabled(trimmed.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 320)
        .background(Codex.background)
        .tint(Codex.accent)
        .onAppear {
            focused = true
        }
    }

    private func save() {
        if !trimmed.isEmpty {
            onSave(trimmed)
        }
        dismiss()
    }
}
