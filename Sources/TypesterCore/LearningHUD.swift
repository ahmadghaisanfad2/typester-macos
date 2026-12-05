import SwiftUI
import AppKit

/// Tiny transient toast confirming an automatically-learned correction.
/// Appears near the bottom of the screen (like the subtitle pill) and fades
/// out on its own; never takes focus or input. All entry points hop to the
/// main thread internally, so it is callable from any context.
final class LearningHUD {
    static let shared = LearningHUD()

    private var window: NSWindow?
    private var hideWorkItem: DispatchWorkItem?
    private var presentationID = UUID()
    private let visibleDuration: TimeInterval = 2.2
    private let dismissalDuration: TimeInterval = 0.28
    private let spaceObserver = SpaceFollowingWindow.SpaceObserver()

    private init() {}

    func show(corrections: [DetectedCorrection]) {
        guard !corrections.isEmpty else { return }
        let label: String
        if corrections.count == 1 {
            label = "Learned “\(corrections[0].right)”"
        } else {
            label = "Learned \(corrections.count) corrections"
        }
        show(text: label)
    }

    func show(text: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hideWorkItem?.cancel()
            let presentationID = UUID()
            self.presentationID = presentationID

            let hosting = NSHostingView(rootView: LearningHUDView(text: text))

            let window: NSWindow
            if let existing = self.window {
                window = existing
                window.contentView = hosting
            } else {
                window = NSWindow(
                    contentRect: .zero,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                SpaceFollowingWindow.configure(window)
                window.ignoresMouseEvents = true
                window.contentView = hosting
                self.window = window
            }

            window.alphaValue = 0
            SpaceFollowingWindow.reaffirmWithTransitionPasses(window) { [weak self] in
                guard let self else { return }
                self.reposition(window: window, hosting: hosting)
            }
            self.beginSpaceFollowing()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                window.animator().alphaValue = 1
            }

            let hide = DispatchWorkItem { [weak self] in
                self?.dismiss(presentationID: presentationID)
            }
            self.hideWorkItem = hide
            DispatchQueue.main.asyncAfter(deadline: .now() + self.visibleDuration, execute: hide)
        }
    }

    private func reposition(window: NSWindow, hosting: NSHostingView<LearningHUDView>) {
        let fitting = hosting.fittingSize
        guard fitting.width > 0, fitting.height > 0,
              let screen = NSScreen.main else { return }
        let frame = NSRect(
            x: screen.frame.midX - fitting.width / 2,
            y: screen.frame.minY + 110,
            width: fitting.width,
            height: fitting.height
        )
        window.setFrame(frame, display: true)
    }

    private func beginSpaceFollowing() {
        spaceObserver.start(
            shouldReassert: { [weak self] in
                self?.window?.isVisible == true
            },
            handler: { [weak self] in
                guard let self, let window = self.window,
                      let hosting = window.contentView as? NSHostingView<LearningHUDView> else { return }
                SpaceFollowingWindow.reaffirmWithTransitionPasses(window) {
                    self.reposition(window: window, hosting: hosting)
                }
            }
        )
    }

    private func dismiss(presentationID: UUID) {
        guard presentationID == self.presentationID, let window else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = dismissalDuration
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self, presentationID] in
            guard let self, presentationID == self.presentationID else { return }
            self.spaceObserver.stop()
            window.orderOut(nil)
        })
    }
}

private struct LearningHUDView: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    /// Same capsule language as the dictation HUD, so both follow the theme.
    private var palette: HUDPalette { HUDPalette(isDark: colorScheme == .dark) }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Codex.green)

            Text(text)
                .font(.mono(11, .medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(palette.shellGradient)
                .overlay(Capsule(style: .continuous).strokeBorder(palette.rimGradient, lineWidth: 1))
                .shadow(color: palette.ambientShadow, radius: 12, y: 4)
        )
        .fixedSize()
    }
}
