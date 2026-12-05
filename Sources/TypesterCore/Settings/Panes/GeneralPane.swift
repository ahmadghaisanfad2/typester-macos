import SwiftUI
import AppKit
import TypesterCore

struct GeneralPane: View {
    @ObservedObject var updates: SettingsUpdateController
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        identityCard

        SettingsGroup("Startup", anchor: .startup) {
            SettingsToggleRow(
                title: "Open at login",
                subtitle: "Start Alir automatically when you sign in.",
                systemImage: "power",
                isOn: $settings.launchAtLogin
            )
            SettingsToggleRow(
                title: "Show in Dock",
                subtitle: "Keep the Alir icon in the Dock. Turn off to run from the menu bar only.",
                systemImage: "dock.rectangle",
                isOn: $settings.showInDock,
                showsDivider: false
            )
        }

        SettingsGroup("Sounds", anchor: .sounds) {
            SettingsToggleRow(
                title: "Dictation sounds",
                subtitle: "Short tones when a dictation starts and stops.",
                systemImage: "speaker.wave.2.fill",
                isOn: $settings.playDictationSounds
            )
            SettingsRow("Sound volume", systemImage: "slider.horizontal.3", showsDivider: false) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { Double(settings.dictationSoundVolume) },
                            set: { settings.dictationSoundVolume = Float($0) }
                        ),
                        in: 0...1
                    )
                    .controlSize(.small)
                    .frame(width: 140)
                    .accessibilityLabel("Sound volume")

                    Text("\(Int((settings.dictationSoundVolume * 100).rounded()))%")
                        .font(.mono(11))
                        .foregroundStyle(Codex.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                }
                .disabled(!settings.playDictationSounds)
            }
            .opacity(settings.playDictationSounds ? 1 : 0.55)
        }
    }

    // MARK: Identity

    /// App icon, name and version with the update button — the header of
    /// General, where System Settings shows the account.
    private var identityCard: some View {
        SettingsGroup(anchor: .about) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Alir")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Codex.text)
                    Text("Version \(appVersion)")
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textSecondary)
                    if let status = updates.status {
                        Text(status)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Codex.textTertiary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: 12)

                Button {
                    updates.checkForUpdates()
                } label: {
                    HStack(spacing: 6) {
                        if updates.isChecking {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                                .frame(width: 12, height: 12)
                        }
                        Text(updates.isChecking ? "Checking…" : "Check for Updates")
                    }
                }
                .buttonStyle(.pill)
                .disabled(updates.isChecking)
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 14)

            SettingsDivider()

            SettingsNavigationRow(
                title: "Release Notes",
                systemImage: "sparkles",
                isExternal: true
            ) {
                open(githubReleasesPageURL)
            }
            SettingsNavigationRow(
                title: "Alir on GitHub",
                systemImage: "chevron.left.forwardslash.chevron.right",
                isExternal: true,
                showsDivider: false
            ) {
                open(githubURL)
            }
        }
    }

    private func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
