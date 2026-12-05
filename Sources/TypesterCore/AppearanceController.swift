import AppKit
import TypesterCore

/// Applies `SettingsStore.appearance` app-wide by setting `NSApp.appearance`.
///
/// Every window — Settings, onboarding and the floating HUD — inherits its
/// effective appearance from the application, so SwiftUI's `colorScheme`
/// follows this one switch with no per-view plumbing. `nil` means "follow the
/// system", which also tracks the menu-bar Auto (sunset) setting live.
final class AppearanceController {
    static let shared = AppearanceController()

    private var token: NSObjectProtocol?

    private init() {}

    /// Call once at launch.
    func start() {
        apply()
        guard token == nil else { return }
        token = NotificationCenter.default.addObserver(
            forName: .appearanceChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.apply()
        }
    }

    private func apply() {
        NSApp.appearance = Self.nsAppearance(for: SettingsStore.shared.appearance)
    }

    static func nsAppearance(for appearance: AppAppearance) -> NSAppearance? {
        switch appearance {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
