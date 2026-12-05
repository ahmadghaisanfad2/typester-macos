import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TypesterCore

/// whisper.cpp model files the user already has: the ones added, the ones
/// found in the usual folders, and "Add existing model…" for anything else.
/// Files are used where they are; removing one here only forgets it.
struct ExistingModelsGroup: View {
    @ObservedObject var store: LocalModelStore = .shared
    @State private var found: [LocalExternalModelScanner.Candidate] = []
    @State private var addError: String?

    private var runtimeAvailable: Bool { WhisperCppRuntime.isAvailable }

    var body: some View {
        SettingsGroup(
            "Your whisper.cpp models",
            footer: "Already downloaded Whisper for whisper.cpp or another app? Add its ggml .bin file (such as ggml-small-q5_1.bin) instead of downloading again. Alir reads it where it is and never copies, moves or deletes it.",
            anchor: .existingModels
        ) {
            ForEach(store.externalModels) { model in
                ExistingModelRow(
                    model: model,
                    state: store.state(for: model.id),
                    isActive: store.activeModelID == model.id,
                    onUse: { store.setActive(model.id) },
                    onRemove: { store.removeExternalModel(model.id) }
                )
            }

            let suggestions = found.filter { candidate in
                !store.externalModels.contains { $0.path == candidate.url.path }
            }
            ForEach(suggestions) { candidate in
                foundRow(candidate)
            }

            if !runtimeAvailable {
                SettingsCardContent(showsDivider: true) {
                    InlineNote(text: WhisperCppRuntime.unavailableMessage, tone: .warning)
                }
            }
            if let addError {
                SettingsCardContent(showsDivider: true) {
                    InlineNote(text: addError, tone: .error)
                }
            }

            SettingsRow(
                "Add existing model…",
                subtitle: "Choose a Whisper ggml .bin file on this Mac.",
                systemImage: "plus.circle",
                showsDivider: false
            ) {
                Button("Choose File…", action: chooseFile)
                    .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                    .disabled(!runtimeAvailable)
            }
        }
        .task { await scan() }
    }

    private func foundRow(_ candidate: LocalExternalModelScanner.Candidate) -> some View {
        SettingsRow(
            "\(candidate.info.displayName) · \(candidate.info.detail)",
            subtitle: "Found at \((candidate.url.path as NSString).abbreviatingWithTildeInPath) · \(LocalModelRecommender.formatBytes(candidate.sizeBytes))",
            systemImage: "doc.badge.plus",
            showsDivider: true
        ) {
            Button("Add") { add(candidate.url) }
                .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                .disabled(!runtimeAvailable)
                .accessibilityLabel("Add \(candidate.url.lastPathComponent)")
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Add a whisper.cpp model"
        panel.message = "Choose a Whisper ggml .bin file. Alir uses it where it is."
        panel.prompt = "Add"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.data]
        panel.showsHiddenFiles = true
        if let folder = found.first?.url.deletingLastPathComponent() ?? store.externalModels.last?.fileURL.deletingLastPathComponent() {
            panel.directoryURL = folder
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        add(url)
    }

    private func add(_ url: URL) {
        do {
            try store.addExistingModel(at: url)
            addError = nil
        } catch {
            addError = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func scan() async {
        let folders = LocalExternalModelScanner.defaultFolders()
        let results = await Task.detached(priority: .utility) {
            LocalExternalModelScanner.scan(folders: folders)
        }.value
        found = results
    }
}

/// One added model file: what the header says it is, where it lives, and
/// use / remove.
private struct ExistingModelRow: View {
    let model: LocalExternalModel
    let state: LocalModelInstallState
    let isActive: Bool
    let onUse: () -> Void
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: SettingsRowMetrics.iconSpacing) {
                Group {
                    if state.isInstalled {
                        Button(action: onUse) {
                            RadioMark(isOn: isActive)
                                .contentShape(Circle())
                        }
                        .bubblePressButton(scale: 0.85)
                        .help(isActive ? "In use for Local transcription" : "Use this model")
                        .accessibilityLabel(isActive ? "\(model.displayName), in use" : "Use \(model.displayName)")
                    } else {
                        IconTile(systemImage: "exclamationmark.triangle", size: 20)
                    }
                }
                .frame(width: SettingsRowMetrics.iconSize, height: 20)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Text(model.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Codex.text)
                        SettingsBadge(text: "whisper.cpp", tint: Codex.textSecondary)
                    }
                    HStack(spacing: 6) {
                        BubbleChip(text: model.info.detail, systemImage: "waveform")
                        if case .installed(let size) = state {
                            BubbleChip(text: LocalModelRecommender.formatBytes(size), systemImage: "internaldrive", tint: Codex.green)
                                .help("Size of the file")
                        }
                    }
                    Text(model.abbreviatedPath)
                        .font(.system(size: 11).monospaced())
                        .foregroundStyle(Codex.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.path)
                    if case .failed(let message, _) = state {
                        InlineNote(text: message, tone: .error)
                    }
                    HStack(spacing: 12) {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.fileURL])
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .disabled(!state.isInstalled)
                        Spacer(minLength: 0)
                        Button("Remove", action: onRemove)
                            .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                            .help("Stop using this file in Alir. The file stays where it is.")
                            .accessibilityLabel("Remove \(model.displayName) from Alir")
                    }
                }

                Spacer(minLength: 8)

                if state.isInstalled {
                    if isActive {
                        SettingsBadge(text: "In use", tint: Codex.green)
                    } else {
                        Button("Use", action: onUse)
                            .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                            .accessibilityLabel("Use \(model.displayName)")
                    }
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 12)
            .background(hovering ? Codex.hover : Color.clear)
            .onHover { hovering = $0 }
            .animation(Codex.Motion.quick, value: hovering)

            SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: true))
        }
    }
}
