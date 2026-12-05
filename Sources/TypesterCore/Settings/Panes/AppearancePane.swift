import SwiftUI
import TypesterCore

struct AppearancePane: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        SettingsGroup("Theme", anchor: .theme) {
            ThumbnailPicker(
                options: AppAppearance.allCases.map { (label: $0.title, value: $0) },
                selection: $settings.appearance
            ) { appearance in
                AppearanceThumbnail(appearance: thumbnailStyle(for: appearance))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .padding(.bottom, 14)

            SettingsDivider()

            SettingsRow(
                "Theme",
                subtitle: "System follows your Mac, including Auto at sunset.",
                showsDivider: false
            ) {
                Picker("Theme", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Label(appearance.title, systemImage: appearance.systemImage)
                            .tag(appearance)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
        }

        SettingsGroup(
            "Floating pill",
            footer: "A small always-on-top pill you can click to start or stop dictation. While dictating it expands into the live caption bar. Its position always clears the Dock.",
            anchor: .floatingPill
        ) {
            FloatingPillPreview(edge: settings.pillEdge, visible: settings.showFloatingPill)
                .padding(Codex.Metrics.rowInset)

            SettingsDivider()

            SettingsToggleRow(
                title: "Show floating pill",
                subtitle: "Keep a clickable pill on screen as an alternative to the hotkey.",
                systemImage: "capsule",
                isOn: $settings.showFloatingPill,
                showsDivider: settings.showFloatingPill
            )

            if settings.showFloatingPill {
                SettingsRow(
                    "Position",
                    subtitle: "Edge the pill rests against, centered along it.",
                    systemImage: "rectangle.dashed",
                    showsDivider: false
                ) {
                    Picker("Position", selection: $settings.pillEdge) {
                        ForEach(PillEdge.allCases, id: \.self) { edge in
                            Text(edge.displayName).tag(edge)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }

        SettingsGroup("Live captions", anchor: .liveCaptions) {
            SettingsToggleRow(
                title: "Live preview",
                subtitle: "Stream interim text in the caption pill while you speak.",
                systemImage: "captions.bubble",
                isOn: $settings.showStreamPreview,
                showsDivider: false
            )
        }
    }

    private func thumbnailStyle(for appearance: AppAppearance) -> AppAppearanceThumbnailStyle {
        switch appearance {
        case .system: return .split
        case .light: return .light
        case .dark: return .dark
        }
    }
}
