import SwiftUI
import TypesterCore

// MARK: - State → control

extension DownloadProgressControl.Phase {
    /// The control's look for a model's install state.
    init(state: LocalModelInstallState, model: LocalModel) {
        switch state {
        case .notInstalled:
            self = .idle(label: "Get \(LocalModelRecommender.formatBytes(model.downloadBytes))")
        case .downloading(let progress):
            self = progress.isVerifying ? .verifying(fraction: progress.fraction) : .downloading(fraction: progress.fraction)
        case .paused(let progress):
            self = .paused(fraction: progress.fraction)
        case .failed:
            self = .failed
        case .installed:
            self = .done
        }
    }
}

/// Download / pause / resume / retry for one model, as a single morphing
/// control. Used by the Models pane and onboarding.
struct LocalModelDownloadButton: View {
    let model: LocalModel
    @ObservedObject var store: LocalModelStore = .shared

    var body: some View {
        DownloadProgressControl(
            phase: .init(state: store.state(for: model.id), model: model),
            onStart: { _ = store.install(model.id) },
            onStop: { store.cancel(model.id) }
        )
    }
}

// MARK: - Model row

/// One catalog model in a bubble card: what it is, how it suits this Mac,
/// and the controls to get, use, pause or delete it.
struct LocalModelRow: View {
    let assessment: LocalModelAssessment
    let state: LocalModelInstallState
    let isActive: Bool
    var showsDivider: Bool = true
    let onUse: () -> Void
    let onDelete: () -> Void
    let onDiscard: () -> Void
    /// The store the model belongs to (speech or cleanup).
    var store: LocalModelStore = .shared

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var model: LocalModel { assessment.model }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: SettingsRowMetrics.iconSpacing) {
                leadingMark
                    .frame(width: SettingsRowMetrics.iconSize, height: 20)

                VStack(alignment: .leading, spacing: 7) {
                    header
                    chips
                    languages
                    HStack(spacing: 14) {
                        BubbleMeter(label: "Speed", value: model.speed)
                        BubbleMeter(label: "Accuracy", value: model.accuracy, tint: Codex.green)
                    }
                    Text(model.notes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    notes
                    footerActions
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 8) {
                    LocalModelDownloadButton(model: model, store: store)
                    if state.isInstalled {
                        if isActive {
                            SettingsBadge(text: "In use", tint: Codex.green)
                        } else {
                            Button("Use", action: onUse)
                                .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                                .accessibilityLabel("Use \(model.name)")
                        }
                    }
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 12)
            .background(hovering ? Codex.hover : Color.clear)
            .onHover { hovering = $0 }
            .animation(Codex.Motion.quick, value: hovering)

            if showsDivider {
                SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: true))
            }
        }
    }

    // MARK: Pieces

    /// Radio for installed models (the active one is filled); a quiet model
    /// glyph otherwise.
    @ViewBuilder
    private var leadingMark: some View {
        if state.isInstalled {
            Button(action: onUse) {
                RadioMark(isOn: isActive)
                    .contentShape(Circle())
            }
            .bubblePressButton(scale: 0.85)
            .help(isActive ? "In use for \(usage)" : "Use this model")
            .accessibilityLabel(isActive ? "\(model.name), in use" : "Use \(model.name)")
        } else {
            IconTile(systemImage: model.family == .whisper ? "waveform" : "text.badge.checkmark", size: 20)
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Text(model.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Codex.text)
            if assessment.fit == .recommended {
                SettingsBadge(text: "Recommended")
            }
        }
    }

    private var chips: some View {
        HStack(spacing: 6) {
            BubbleChip(text: LocalModelRecommender.formatBytes(model.downloadBytes), systemImage: "arrow.down.circle")
                .help("Download size")
            BubbleChip(text: "~\(LocalModelRecommender.formatBytes(model.memoryBytes)) RAM", systemImage: "memorychip")
                .help("Memory the model uses while it runs")
            if case .installed(let size) = state {
                BubbleChip(text: "\(LocalModelRecommender.formatBytes(size)) on disk", systemImage: "internaldrive", tint: Codex.green)
                    .help("Space this model takes on this Mac")
            }
        }
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                ForEach(model.highlightedLanguages, id: \.code) { language in
                    HStack(spacing: 4) {
                        Text(language.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Codex.text)
                        Text(language.quality.label)
                            .font(.system(size: 11))
                            .foregroundStyle(qualityColor(language.quality))
                    }
                }
            }
            Text(model.languageSummary)
                .font(.system(size: 11))
                .foregroundStyle(Codex.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var notes: some View {
        if let warning = assessment.warning {
            InlineNote(text: warning, tone: .warning)
        }
        if !state.isInstalled, let diskWarning = assessment.diskWarning {
            InlineNote(text: diskWarning, tone: .warning)
        }
        if case .failed(let message, _) = state {
            InlineNote(text: message, tone: .error)
        }
        if case .downloading(let progress) = state {
            Text(progressText(progress))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Codex.textSecondary)
        }
        if case .paused(let progress) = state {
            Text("Paused at \(progressText(progress))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Codex.textSecondary)
        }
    }

    private var footerActions: some View {
        HStack(spacing: 12) {
            ExternalLinkButton(title: "Source", url: model.sourceURL)

            Text(model.license)
                .font(.system(size: 11))
                .foregroundStyle(Codex.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 0)

            switch state {
            case .installed:
                Button("Delete…", action: onDelete)
                    .buttonStyle(TactileButtonStyle(kind: .destructive, compact: true))
                    .accessibilityLabel("Delete \(model.name)")
            case .paused, .failed(_, .some):
                Button("Discard", action: onDiscard)
                    .buttonStyle(TactileButtonStyle(kind: .secondary, compact: true))
                    .help("Delete the partly downloaded files")
            default:
                EmptyView()
            }
        }
    }

    private var usage: String {
        model.family == .whisper ? "Local transcription" : "dictation cleanup"
    }

    private func progressText(_ progress: LocalModelDownloadProgress) -> String {
        let done = LocalModelRecommender.formatBytes(progress.completedBytes)
        let total = LocalModelRecommender.formatBytes(progress.totalBytes)
        let percent = Int((progress.fraction * 100).rounded(.down))
        return progress.isVerifying ? "Verifying… \(done) of \(total)" : "\(done) of \(total) (\(percent)%)"
    }

    private func qualityColor(_ quality: LocalLanguageQuality) -> Color {
        switch quality {
        case .good: return Codex.green
        case .fair: return Codex.amber
        case .basic: return Codex.textTertiary
        }
    }
}
