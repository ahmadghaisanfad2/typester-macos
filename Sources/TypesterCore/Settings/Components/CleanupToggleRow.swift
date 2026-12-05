import SwiftUI
import TypesterCore

/// The on-device cleanup switch in the Models pane. On selects the on-device
/// engine (replacing Cloud API, if that was chosen); off turns cleanup off.
/// Locked off while there is no model to clean with (but always switchable
/// off), and starts loading the model as soon as it is turned on.
struct CleanupToggleRow: View {
    let title: String
    let subtitle: String
    var showsDivider: Bool = true

    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var cleanupModels = LocalModelStore.cleanup

    private var isOnDevice: Bool { settings.cleanupEngine == .onDevice }

    var body: some View {
        SettingsToggleRow(
            title: title,
            subtitle: subtitle,
            systemImage: "wand.and.stars",
            isOn: Binding(
                get: { isOnDevice },
                set: { on in
                    if on {
                        settings.cleanupEngine = .onDevice
                        TranscriptCleanupService.shared.prewarm()
                    } else if isOnDevice {
                        settings.cleanupEngine = .off
                    }
                }
            ),
            showsDivider: showsDivider,
            disabled: !TranscriptCleanupService.isRuntimeAvailable
                || (cleanupModels.activeModel == nil && !isOnDevice)
        )
    }
}
