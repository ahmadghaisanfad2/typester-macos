import SwiftUI

// MARK: - Panes

enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case appearance
    case shortcuts
    case provider
    case models
    case dictation
    case dictionary
    case permissions
    case support

    var id: String { rawValue }

    /// `TYPESTER_PANE` values: the raw value, plus a few friendly aliases.
    init?(environmentValue: String) {
        let value = environmentValue.lowercased()
        if let pane = SettingsPane(rawValue: value) {
            self = pane
            return
        }
        switch value {
        case "keyboard", "hotkeys", "keyboardshortcuts", "keyboard-shortcuts": self = .shortcuts
        case "theme": self = .appearance
        case "donate", "donation", "sponsor": self = .support
        case "local", "local-models", "downloads": self = .models
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .shortcuts: return "Keyboard Shortcuts"
        case .provider: return "Provider"
        case .models: return "Models"
        case .dictation: return "Dictation"
        case .dictionary: return "Dictionary"
        case .permissions: return "Permissions"
        case .support: return "Support Alir"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "circle.lefthalf.filled"
        case .shortcuts: return "command"
        case .provider: return "waveform"
        case .models: return "cpu.fill"
        case .dictation: return "mic.fill"
        case .dictionary: return "text.book.closed.fill"
        case .permissions: return "hand.raised.fill"
        case .support: return "heart.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .general: return Codex.Tile.gray
        case .appearance: return Codex.Tile.indigo
        case .shortcuts: return Codex.Tile.teal
        case .provider: return Codex.Tile.purple
        case .models: return Codex.Tile.green
        case .dictation: return Codex.Tile.red
        case .dictionary: return Codex.Tile.orange
        case .permissions: return Codex.Tile.blue
        case .support: return Codex.Tile.pink
        }
    }

    var group: SettingsPaneGroup {
        switch self {
        case .general, .appearance, .shortcuts: return .app
        case .provider, .models, .dictation, .dictionary: return .dictation
        case .permissions, .support: return .system
        }
    }
}

/// Sidebar sections, in display order.
enum SettingsPaneGroup: CaseIterable {
    case app
    case dictation
    case system

    /// Small grey header above the group; the first group has none.
    var title: String? {
        switch self {
        case .app: return nil
        case .dictation: return "Dictation"
        case .system: return "System"
        }
    }

    var panes: [SettingsPane] {
        SettingsPane.allCases.filter { $0.group == self }
    }
}

// MARK: - Anchors

/// Scroll targets inside panes, used by search to jump to a specific group.
enum SettingsAnchor: String, Hashable {
    // General
    case about, startup, sounds
    // Appearance
    case theme, floatingPill, liveCaptions
    // Keyboard Shortcuts
    case trigger, actions
    // Provider
    case provider, model, apiKey, localModel
    // Models
    case thisMac, localModels, existingModels, cleanupModels, unavailableModels
    // Dictation
    case transcription, cleanup, voiceFocus
    // Dictionary
    case learning, context, terms, corrections
    // Permissions
    case permissions
    // Support
    case supportAbout, donateQRIS, donateLinks
}

private struct SettingsHighlightedAnchorKey: EnvironmentKey {
    static let defaultValue: SettingsAnchor? = nil
}

extension EnvironmentValues {
    /// The group search just jumped to; its card flashes an accent ring.
    var settingsHighlightedAnchor: SettingsAnchor? {
        get { self[SettingsHighlightedAnchorKey.self] }
        set { self[SettingsHighlightedAnchorKey.self] = newValue }
    }
}

// MARK: - Pane requests

/// Lets code outside the Settings window (the app delegate) open a specific
/// pane: kept until a Settings view picks it up, and broadcast for one that
/// is already open.
enum SettingsPaneRequest {
    private(set) static var pending: SettingsPane?

    static func request(_ pane: SettingsPane) {
        pending = pane
        NotificationCenter.default.post(name: .settingsPaneRequested, object: nil)
    }

    static func take() -> SettingsPane? {
        defer { pending = nil }
        return pending
    }
}

extension Notification.Name {
    static let settingsPaneRequested = Notification.Name("settingsPaneRequested")
}

// MARK: - Navigator

/// Current pane plus back/forward history (like a browser), and pending
/// "scroll to this group" requests from search.
final class SettingsNavigator: ObservableObject {
    struct ScrollRequest: Equatable {
        let id = UUID()
        let anchor: SettingsAnchor
    }

    @Published private(set) var current: SettingsPane
    @Published private(set) var backStack: [SettingsPane] = []
    @Published private(set) var forwardStack: [SettingsPane] = []
    @Published private(set) var scrollRequest: ScrollRequest?
    @Published private(set) var highlightedAnchor: SettingsAnchor?

    private var highlightWork: DispatchWorkItem?

    init(initial: SettingsPane = .general) {
        current = initial
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func select(_ pane: SettingsPane, anchor: SettingsAnchor? = nil) {
        if pane != current {
            backStack.append(current)
            forwardStack.removeAll()
            current = pane
        }
        if let anchor { reveal(anchor) }
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(current)
        current = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(current)
        current = next
    }

    private func reveal(_ anchor: SettingsAnchor) {
        scrollRequest = ScrollRequest(anchor: anchor)
        highlightWork?.cancel()
        highlightedAnchor = anchor
        let work = DispatchWorkItem { [weak self] in self?.highlightedAnchor = nil }
        highlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }
}
