import SwiftUI
import TypesterCore

struct PermissionsPane: View {
    @ObservedObject var permissions: SettingsPermissionsModel

    var body: some View {
        SettingsGroup(
            "Privacy & Security",
            footer: "Alir records audio locally and streams it to your provider for transcription. Audio never touches any other server.",
            anchor: .permissions
        ) {
            SettingsRow(
                "Microphone",
                subtitle: "Needed to hear you speak.",
                systemImage: "mic.fill"
            ) {
                HStack(spacing: 8) {
                    if permissions.microphoneGranted {
                        grantedBadge
                    } else {
                        StatusDot(ok: false)
                        Button("Request Access") {
                            permissions.requestMicrophone()
                        }
                        .buttonStyle(.pillProminent)
                    }
                }
            }

            SettingsRow(
                "Accessibility",
                subtitle: permissions.accessibilityGranted
                    ? "Needed to paste text into other apps and to activate dictation. Later updates keep this grant."
                    : "Drag the Alir icon into Privacy & Security → Accessibility, then Relaunch. If the toggle is already on, remove Alir first and add it again — after an ad-hoc update macOS treats the app as new until this is fixed.",
                systemImage: "accessibility",
                showsDivider: !permissions.accessibilityGranted
            ) {
                if permissions.accessibilityGranted {
                    grantedBadge
                } else {
                    StatusDot(ok: false)
                }
            }

            if !permissions.accessibilityGranted {
                HStack(spacing: 10) {
                    DraggableAppIconTile()
                    Text("Drag me into the list")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textTertiary)
                    Spacer(minLength: 8)
                    Button("Open System Settings") {
                        TextPaster.openAccessibilitySettings()
                    }
                    .buttonStyle(.pill)
                    Button("Relaunch") {
                        TextPaster.relaunchApp()
                    }
                    .buttonStyle(.pillProminent)
                }
                .padding(.leading, SettingsRowMetrics.dividerInset(hasIcon: true))
                .padding(.trailing, Codex.Metrics.rowInset)
                .padding(.vertical, 12)
            }
        }
    }

    private var grantedBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Codex.green)
            Text("Granted")
                .foregroundStyle(Codex.textSecondary)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
    }
}
