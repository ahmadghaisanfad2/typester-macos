import SwiftUI
import TypesterCore

/// On-device models for the Local provider: this Mac's hardware, the catalog
/// sorted by how well each model suits it, and download / use / delete.
struct ModelsPane: View {
    @ObservedObject private var store = LocalModelStore.shared
    @ObservedObject private var cleanupStore = LocalModelStore.cleanup
    @ObservedObject private var settings = SettingsStore.shared
    @State private var pendingDelete: LocalModel?
    @State private var pendingCleanupDelete: LocalModel?

    var body: some View {
        thisMacGroup

        let assessments = store.assessments
        let fits = [LocalModelFit.recommended, .worksWell, .tooHeavy].filter { fit in
            assessments.contains { $0.fit == fit }
        }
        ForEach(fits, id: \.self) { fit in
            let items = assessments.filter { $0.fit == fit }
            SettingsGroup(
                fit.title,
                footer: footer(for: fit),
                anchor: fit == fits.first ? .localModels : nil
            ) {
                ForEach(items, id: \.model.id) { assessment in
                    LocalModelRow(
                        assessment: assessment,
                        state: store.state(for: assessment.model.id),
                        isActive: store.activeModelID == assessment.model.id,
                        showsDivider: assessment.model.id != items.last?.model.id,
                        onUse: { store.setActive(assessment.model.id) },
                        onDelete: { pendingDelete = assessment.model },
                        onDiscard: { store.discardPartial(assessment.model.id) }
                    )
                }
            }
        }

        ExistingModelsGroup(store: store)

        cleanupGroup
            .confirmationDialog(
                pendingCleanupDelete.map { "Delete \($0.name)?" } ?? "Delete model?",
                isPresented: Binding(
                    get: { pendingCleanupDelete != nil },
                    set: { if !$0 { pendingCleanupDelete = nil } }
                ),
                presenting: pendingCleanupDelete
            ) { model in
                Button("Delete", role: .destructive) {
                    cleanupStore.delete(model.id)
                    pendingCleanupDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingCleanupDelete = nil }
            } message: { model in
                Text(cleanupDeleteMessage(for: model))
            }

        unavailableGroup
            .onAppear {
                store.refresh()
                cleanupStore.refresh()
            }
            .confirmationDialog(
                pendingDelete.map { "Delete \($0.name)?" } ?? "Delete model?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { model in
                Button("Delete", role: .destructive) {
                    store.delete(model.id)
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { model in
                Text(deleteMessage(for: model))
            }
    }

    // MARK: This Mac

    private var thisMacGroup: some View {
        let hardware = store.hardware
        return SettingsGroup(
            "This Mac",
            footer: "Local runs Whisper on your Mac: free, private, and no API key. Text arrives after you stop speaking. Models are saved in Application Support.",
            anchor: .thisMac
        ) {
            SettingsCardContent {
                HStack(spacing: 8) {
                    BubbleChip(text: hardware.chip.displayName, systemImage: "cpu")
                    BubbleChip(text: "\(LocalModelRecommender.formatGB(hardware.memoryBytes)) memory", systemImage: "memorychip")
                    if let free = hardware.freeDiskBytes {
                        BubbleChip(text: "\(LocalModelRecommender.formatBytes(free)) free", systemImage: "internaldrive")
                    }
                    Spacer(minLength: 0)
                }
            }

            SettingsDivider()
            providerRow
        }
    }

    @ViewBuilder
    private var providerRow: some View {
        if settings.sttProvider == .local {
            SettingsRow(
                "Local transcription is on",
                subtitle: store.activeModelName.map { "Using \($0)." } ?? "Download a model below to start dictating offline.",
                systemImage: store.activeModelName == nil ? "exclamationmark.triangle" : "checkmark.seal",
                showsDivider: false
            ) {
                EmptyView()
            }
        } else {
            SettingsRow(
                "Use Local instead of \(settings.sttProvider.displayName)",
                subtitle: store.activeModelName == nil
                    ? "Download a model first, then switch here or in Provider."
                    : "Switch dictation to \(store.activeModelName ?? "the on-device model").",
                systemImage: "arrow.triangle.swap",
                showsDivider: false
            ) {
                Button("Use Local") { settings.sttProvider = .local }
                    .buttonStyle(.pillProminent)
                    .disabled(store.activeModelName == nil)
            }
        }
    }

    // MARK: Cleanup

    private var cleanupGroup: some View {
        let assessments = cleanupStore.assessments
        return SettingsGroup(
            "Cleanup",
            footer: "After Alir transcribes, a small language model on this Mac fixes punctuation, removes filler words and corrects obvious slips before the text is typed. It never translates. If it takes more than a few seconds or answers oddly, Alir types the transcript as is.",
            anchor: .cleanupModels
        ) {
            CleanupToggleRow(title: "Clean up on this Mac", subtitle: cleanupSubtitle)

            ForEach(assessments, id: \.model.id) { assessment in
                LocalModelRow(
                    assessment: assessment,
                    state: cleanupStore.state(for: assessment.model.id),
                    isActive: cleanupStore.activeModelID == assessment.model.id,
                    showsDivider: assessment.model.id != assessments.last?.model.id,
                    onUse: { cleanupStore.setActive(assessment.model.id) },
                    onDelete: { pendingCleanupDelete = assessment.model },
                    onDiscard: { cleanupStore.discardPartial(assessment.model.id) },
                    store: cleanupStore
                )
            }
        }
    }

    private var cleanupSubtitle: String {
        if !TranscriptCleanupService.isRuntimeAvailable {
            return "This build of Alir was made without the on-device language runtime (llama.cpp)."
        }
        guard let model = cleanupStore.activeModel else {
            return "Download a cleanup model below first."
        }
        switch settings.cleanupEngine {
        case .onDevice:
            return "On, with \(model.name). Adds about a second before each paste."
        case .cloud:
            return "Cleanup uses \(settings.cleanupCloudProvider.displayName) now. Turn on to use \(model.name) on this Mac instead."
        case .off:
            return "Off. Turn on to clean each transcript with \(model.name)."
        }
    }

    private func cleanupDeleteMessage(for model: LocalModel) -> String {
        var text = "This removes \(model.name) from this Mac. You can download it again later."
        if cleanupStore.activeModelID == model.id {
            if let next = cleanupStore.installedModels.filter({ $0.id != model.id }).max(by: { $0.accuracy < $1.accuracy }) {
                text += " Cleanup will switch to \(next.name)."
            } else if settings.cleanupEngine == .onDevice {
                text += " Dictation will be typed without cleanup until you download another model."
            }
        }
        return text
    }

    // MARK: Unavailable

    private var unavailableGroup: some View {
        SettingsGroup("Not available in Alir", anchor: .unavailableModels) {
            let families = LocalModelCatalog.unavailableFamilies
            ForEach(Array(families.enumerated()), id: \.offset) { index, family in
                SettingsCardContent(showsDivider: index < families.count - 1) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(family.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Codex.text)
                            SettingsBadge(text: "Unavailable", tint: Codex.textSecondary)
                        }
                        Text(family.languages)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        InlineNote(text: family.reason)
                        ExternalLinkButton(title: "Model card", url: family.sourceURL)
                    }
                }
            }
        }
    }

    // MARK: Text

    private func footer(for fit: LocalModelFit) -> String? {
        switch fit {
        case .recommended:
            return "The most accurate model that runs comfortably with this Mac's memory and chip."
        case .worksWell:
            return nil
        case .tooHeavy:
            return "You can still install these, but expect slow transcription or memory pressure on this Mac."
        }
    }

    private func deleteMessage(for model: LocalModel) -> String {
        var text = "This removes \(model.name) from this Mac. You can download it again later."
        if store.activeModelID == model.id {
            let others = store.installedModels.filter { $0.id != model.id }
            let nextExternal = store.externalModels.first { store.state(for: $0.id).isInstalled }
            if let next = others.max(by: { $0.accuracy < $1.accuracy }) {
                text += " Local transcription will switch to \(next.name)."
            } else if let nextExternal {
                text += " Local transcription will switch to \(nextExternal.displayName)."
            } else if settings.sttProvider == .local {
                text += " Local transcription will not work until you download another model."
            }
        }
        return text
    }
}
