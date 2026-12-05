import SwiftUI
import TypesterCore

/// The dictation-cleanup switch, shared by the Dictation and Models panes.
/// Locked off while there is no model to clean with (but always switchable
/// off), and starts loading the model as soon as it is turned on.
struct CleanupToggleRow: View {
    let title: String
    let subtitle: String
    var showsDivider: Bool = true

    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var cleanupModels = LocalModelStore.cleanup

    var body: some View {
        SettingsToggleRow(
            title: title,
            subtitle: subtitle,
            systemImage: "wand.and.stars",
            isOn: Binding(
                get: { settings.cleanupEnabled },
                set: { on in
                    settings.cleanupEnabled = on
                    if on { TranscriptCleanupService.shared.prewarm() }
                }
            ),
            showsDivider: showsDivider,
            disabled: !TranscriptCleanupService.isRuntimeAvailable
                || (cleanupModels.activeModel == nil && !settings.cleanupEnabled)
        )
    }
}
