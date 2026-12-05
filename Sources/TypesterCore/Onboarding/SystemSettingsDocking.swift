import AppKit
import CoreGraphics
import SwiftUI

/// Keeps a setup window visible next to System Settings while the user drags
/// Alir into Privacy & Security → Accessibility.
///
/// Only public API is used: System Settings' window bounds come from
/// `CGWindowListCopyWindowInfo` (bounds and owner PID need no Screen
/// Recording permission), and we move *our* window, never Settings'.
/// If Settings' window can't be found the setup window just floats above.
@MainActor
final class SystemSettingsDocking: ObservableObject {
    private weak var window: NSWindow?
    private var savedFrame: NSRect?
    private var generation = 0
    @Published private(set) var isActive = false

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        window.isMovableByWindowBackground = true
    }

    /// Float above other apps and slide beside System Settings once its window
    /// shows up (it takes a moment to launch and navigate).
    func dockBesideSystemSettings() {
        guard let window, !OnboardingDebug.suppressSideEffects else { return }
        generation += 1
        isActive = true
        window.level = .floating
        if savedFrame == nil { savedFrame = window.frame }
        attemptPlacement(generation: generation, remaining: 20)
    }

    /// Back to a normal window, return to where it was, and bring Alir forward.
    func undock(restoreFrame: Bool = true, activate: Bool = true) {
        generation += 1
        guard let window, isActive else { return }
        isActive = false
        window.level = .normal
        if restoreFrame, let savedFrame, savedFrame != window.frame {
            window.setFrame(savedFrame, display: true, animate: true)
        }
        savedFrame = nil
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func attemptPlacement(generation: Int, remaining: Int) {
        guard generation == self.generation, let window else { return }
        if let settingsFrame = SystemSettingsWindowLocator.windowFrame() {
            let screen = NSScreen.screens.first { $0.frame.intersects(settingsFrame) } ?? window.screen
            if let visible = screen?.visibleFrame {
                let target = DockingLayout.frame(
                    for: window.frame.size,
                    beside: settingsFrame,
                    in: visible
                )
                if target.integral != window.frame.integral {
                    window.setFrame(target, display: true, animate: true)
                }
            }
            // Settings may still be animating in; settle once more.
            if remaining > 14 {
                schedule(generation: generation, remaining: 14, after: 0.6)
            }
            return
        }
        guard remaining > 0 else { return }
        schedule(generation: generation, remaining: remaining - 1, after: 0.25)
    }

    private func schedule(generation: Int, remaining: Int, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.attemptPlacement(generation: generation, remaining: remaining)
        }
    }
}

/// Pure placement math (Cocoa coordinates, origin bottom-left).
enum DockingLayout {
    static func frame(
        for size: CGSize,
        beside settings: CGRect,
        in visible: CGRect,
        gap: CGFloat = 14,
        margin: CGFloat = 10
    ) -> CGRect {
        // Align tops with System Settings, kept on screen.
        let topAlignedY = settings.maxY - size.height
        let y = min(max(topAlignedY, visible.minY + margin), visible.maxY - size.height - margin)

        let x: CGFloat
        if visible.maxX - settings.maxX >= size.width + gap + margin {
            x = settings.maxX + gap                       // right, no overlap
        } else if settings.minX - visible.minX >= size.width + gap + margin {
            x = settings.minX - gap - size.width          // left, no overlap
        } else {
            // Not enough room: hug the left edge. Settings' list sits on the
            // right of its window, so overlapping from the left covers its
            // sidebar first and leaves the drop target visible.
            x = visible.minX + margin
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

enum SystemSettingsWindowLocator {
    static let bundleIdentifier = "com.apple.systempreferences"

    /// Frame of System Settings' main window in Cocoa screen coordinates.
    static func windowFrame() -> CGRect? {
        let pids = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
                .map(\.processIdentifier)
        )
        guard !pids.isEmpty,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }

        let candidates: [CGRect] = info.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (entry[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width > 300, bounds.height > 200 else { return nil }
            return bounds
        }
        guard let quartz = candidates.max(by: { $0.width * $0.height < $1.width * $1.height }),
              let primary = NSScreen.screens.first else { return nil }
        // Quartz: origin top-left of the primary display. Cocoa: bottom-left.
        return CGRect(
            x: quartz.minX,
            y: primary.frame.maxY - quartz.maxY,
            width: quartz.width,
            height: quartz.height
        )
    }
}
