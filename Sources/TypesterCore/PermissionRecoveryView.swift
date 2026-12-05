import SwiftUI
import TypesterCore

/// One-click recovery when Accessibility was reset (typically after an ad-hoc signed update).
///
/// Goal: no hunting through System Settings. Open the pane (this panel docks
/// beside it), drag the icon, relaunch.
struct PermissionRecoveryView: View {
    var onDismiss: () -> Void
    var onRelaunch: () -> Void

    @StateObject private var docking = SystemSettingsDocking()
    @State private var accessibilityGranted = TextPaster.checkAccessibilityPermission()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            VStack(alignment: .leading, spacing: 14) {
                Text(accessibilityGranted
                     ? "Access is back. Relaunch once so \(AppBrand.name) picks it up and listens for your shortcut again."
                     : "macOS reset Accessibility after this update, so the shortcut and paste stopped working. Fix it once — later updates keep the grant.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Codex.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !accessibilityGranted {
                    AccessibilityDragDemo(scale: 0.84, showsCaptions: false)
                        .frame(maxWidth: .infinity)
                }

                actionCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)

            Rectangle()
                .fill(Codex.hairline)
                .frame(height: 1)

            HStack(spacing: 8) {
                if !accessibilityGranted {
                    Text("If macOS asks you to quit and reopen \(AppBrand.name), go ahead.")
                        .font(.system(size: 11))
                        .foregroundStyle(Codex.textTertiary)
                }
                Spacer()
                Button("Later") {
                    PermissionRecovery.markRecoveryDismissedForSession()
                    docking.undock(restoreFrame: false, activate: false)
                    onDismiss()
                }
                .controlSize(.small)

                if accessibilityGranted {
                    Button("Relaunch \(AppBrand.name)") { onRelaunch() }
                        .buttonStyle(BrandButtonStyle(minWidth: 110))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(width: 480)
        .background(Codex.background)
        .background(WindowAccessor { docking.attach($0) })
        .animation(OnboardingMotion.snappy, value: accessibilityGranted)
        .onAppear {
            accessibilityGranted = TextPaster.checkAccessibilityPermission()
        }
        .onDisappear {
            docking.undock(restoreFrame: false, activate: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .accessibilityTrustChanged)) { note in
            update((note.object as? Bool) ?? TextPaster.checkAccessibilityPermission())
        }
        .onReceive(Timer.publish(every: 0.75, on: .main, in: .common).autoconnect()) { _ in
            update(TextPaster.checkAccessibilityPermission())
        }
    }

    private func update(_ trusted: Bool) {
        guard trusted != accessibilityGranted else { return }
        accessibilityGranted = trusted
        if trusted {
            OnboardingHaptics.success()
            docking.undock(restoreFrame: true, activate: true)
        }
    }

    private var actionCard: some View {
        HStack(spacing: 14) {
            if accessibilityGranted {
                SuccessBurst(size: 40)
                Text("\(AppBrand.name) is allowed again")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Codex.text)
            } else {
                DraggableAppIconTile(size: 52, invitesDrag: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Drag this icon into the list")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Codex.text)
                    Text(AlirAppIcon.runsFromAppBundle
                         ? "No plus button, no file picker. Already listed? Switch it on."
                         : "Install \(AppBrand.bundleFileName), then drag it into the Accessibility list.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Codex.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            if !accessibilityGranted {
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Open System Settings") {
                        TextPaster.openAccessibilitySettings()
                        docking.dockBesideSystemSettings()
                        update(TextPaster.checkAccessibilityPermission())
                    }
                    .controlSize(.small)

                    Button("Check again") {
                        AccessibilityTrustMonitor.shared.poll()
                        update(TextPaster.checkAccessibilityPermission())
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Codex.Metrics.cardRadius, style: .continuous).fill(Codex.surface))
        .overlay(HairlineBorder(cornerRadius: Codex.Metrics.cardRadius, color: accessibilityGranted ? Codex.green.opacity(0.5) : Codex.cardBorder))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Codex.amber))

            Text("Fix dictation access")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Codex.text)

            Spacer()

            Button {
                PermissionRecovery.markRecoveryDismissedForSession()
                docking.undock(restoreFrame: false, activate: false)
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Codex.textTertiary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focuslessButton()
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }
}
