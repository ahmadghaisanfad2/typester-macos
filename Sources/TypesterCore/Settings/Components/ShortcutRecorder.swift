import SwiftUI
import AppKit
import Carbon.HIToolbox
import TypesterCore

// MARK: - Captured value

/// What a recorder captured.
enum CapturedShortcut: Equatable {
    /// A lone modifier pressed and released (main dictation trigger only).
    case modifierTap(identity: String)
    /// A key with modifiers. Only ⌘ ⌥ ⌃ ⇧ are kept — Carbon ignores the rest,
    /// and dropping `.function`/`.numericPad` keeps equality checks honest.
    case combo(modifiers: NSEvent.ModifierFlags, keyCode: UInt16)
    /// Delete / Backspace while recording.
    case clear

    static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    var hotkeyBinding: HotkeyBinding? {
        guard case let .combo(modifiers, keyCode) = self else { return nil }
        return HotkeyBinding(modifiers: modifiers.rawValue, keyCode: keyCode)
    }
}

// MARK: - Recording coordination

/// Ensures one recorder records at a time and keeps `HotkeyManager` out of the
/// way while it does: registered Carbon combos are swallowed before they reach
/// the window, so the manager is suspended for the duration of a recording.
final class ShortcutRecordingCenter: ObservableObject {
    static let shared = ShortcutRecordingCenter()

    @Published private(set) var activeID: String?

    private init() {}

    func begin(_ id: String) {
        guard activeID != id else { return }
        if activeID == nil {
            HotkeyManager.shared.suspend()
        }
        activeID = id
    }

    func end(_ id: String) {
        guard activeID == id else { return }
        activeID = nil
        HotkeyManager.shared.resume()
    }

    func endAll() {
        guard activeID != nil else { return }
        activeID = nil
        HotkeyManager.shared.resume()
    }
}

/// Live view of which shortcuts macOS refused (another app owns the combo).
/// Re-read whenever `HotkeyManager` reports a registration change.
final class HotkeyRegistrationStatus: ObservableObject {
    @Published private(set) var failedActions: Set<HotkeyAction> = []
    @Published private(set) var mainShortcutFailed = false

    private var observers: [NSObjectProtocol] = []

    init() {
        refresh()
        // Registration changes are posted by the manager itself; binding
        // changes are re-read a tick later, after it has re-registered.
        for name in [Notification.Name.hotkeyRegistrationChanged, .hotkeyBindingsChanged, .settingsChanged] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    private func refresh() {
        let manager = HotkeyManager.shared
        // While a recorder holds the manager suspended nothing is registered;
        // keep the last known state instead of flashing "all clear".
        guard !manager.isSuspended else { return }
        if failedActions != manager.failedActions { failedActions = manager.failedActions }
        if mainShortcutFailed != manager.mainShortcutFailed { mainShortcutFailed = manager.mainShortcutFailed }
    }
}

// MARK: - Recorder control

/// Click-to-record shortcut field. Shows the current combo as a key token;
/// while recording it shows the modifiers being held. Esc cancels, Delete
/// clears, clicking elsewhere stops recording.
struct ShortcutRecorderControl: View {
    /// Unique per recorder (e.g. the action's raw value).
    let id: String
    /// Current shortcut for display, or nil when unbound.
    let display: String?
    /// Accessibility name of what is being bound.
    let accessibilityName: String
    var placeholder: String = "Record Shortcut"
    var allowsModifierTap: Bool = false
    var width: CGFloat = 136
    let onCapture: (CapturedShortcut) -> Void

    @ObservedObject private var center = ShortcutRecordingCenter.shared
    @State private var liveModifiers: NSEvent.ModifierFlags = []
    @State private var hovering = false

    private var isRecording: Bool { center.activeID == id }

    var body: some View {
        Button {
            if isRecording {
                center.end(id)
            } else {
                liveModifiers = []
                center.begin(id)
            }
        } label: {
            HStack(spacing: 7) {
                if isRecording {
                    RecordingDot()
                    Text(liveModifierText ?? (allowsModifierTap ? "Press keys…" : "Type shortcut…"))
                        .font(liveModifierText == nil ? .system(size: 12) : .mono(12, .medium))
                        .foregroundStyle(liveModifierText == nil ? Codex.textSecondary : Codex.text)
                        .lineLimit(1)
                } else if let display {
                    KeyToken(text: display)
                } else {
                    Text(placeholder)
                        .font(.system(size: 12))
                        .foregroundStyle(Codex.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(width: width, height: 20, alignment: .leading)
            .contentShape(Rectangle())
        }
        .focuslessButton()
        .fieldCard(focused: isRecording)
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hovering && !isRecording ? Codex.hover : Color.clear)
                .allowsHitTesting(false)
        )
        .onHover { hovering = $0 }
        .background(
            KeyCaptureRepresentable(
                isRecording: isRecording,
                allowsModifierTap: allowsModifierTap,
                onEvent: handle
            )
        )
        .onDisappear { center.end(id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(accessibilityName) shortcut")
        .accessibilityValue(isRecording ? "Recording" : (display ?? "None"))
        .accessibilityHint(isRecording
            ? "Type the new shortcut. Escape cancels, Delete clears."
            : "Press to record a new shortcut.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { center.begin(id) }
    }

    private var liveModifierText: String? {
        let flags = liveModifiers.intersection(CapturedShortcut.shortcutModifiers)
        guard !flags.isEmpty else { return nil }
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text
    }

    private func handle(_ event: KeyCaptureNSView.Event) {
        switch event {
        case .modifiers(let flags):
            liveModifiers = flags
        case .cancel:
            center.end(id)
        case .captured(let shortcut):
            center.end(id)
            onCapture(shortcut)
        }
    }
}

/// Pulsing accent dot shown while recording (static under Reduce Motion).
private struct RecordingDot: View {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(Codex.accent)
            .frame(width: 6, height: 6)
            .opacity(dim ? 0.3 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    dim = true
                }
            }
    }
}

// MARK: - AppKit key capture

private struct KeyCaptureRepresentable: NSViewRepresentable {
    let isRecording: Bool
    let allowsModifierTap: Bool
    let onEvent: (KeyCaptureNSView.Event) -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        KeyCaptureNSView()
    }

    func updateNSView(_ view: KeyCaptureNSView, context: Context) {
        view.allowsModifierTap = allowsModifierTap
        view.onEvent = onEvent
        view.isRecording = isRecording
    }

    static func dismantleNSView(_ view: KeyCaptureNSView, coordinator: ()) {
        view.isRecording = false
    }
}

/// Captures key combos with a local event monitor while recording. Installed
/// only for the duration of a recording, so idle recorders cost nothing.
final class KeyCaptureNSView: NSView {
    enum Event {
        case modifiers(NSEvent.ModifierFlags)
        case captured(CapturedShortcut)
        case cancel
    }

    var allowsModifierTap = false
    var onEvent: ((Event) -> Void)?

    var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            isRecording ? startMonitoring() : stopMonitoring()
        }
    }

    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var pendingModifierIdentity: String?
    private var pendingUsedAsChord = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isRecording {
            emit(.cancel)
            isRecording = false
        }
    }

    private func startMonitoring() {
        stopMonitoring()
        pendingModifierIdentity = nil
        pendingUsedAsChord = false

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isRecording else { return event }
            return self.handleKey(event)
        }

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.isRecording else { return event }
            // Clicking outside the field stops recording; the click goes on.
            let inside = event.window === self.window
                && self.bounds.contains(self.convert(event.locationInWindow, from: nil))
            if !inside { self.emit(.cancel) }
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.emit(.cancel)
        }
    }

    private func stopMonitoring() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        mouseMonitor = nil
        resignObserver = nil
        pendingModifierIdentity = nil
        pendingUsedAsChord = false
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection(CapturedShortcut.shortcutModifiers)

        if event.type == .flagsChanged {
            emit(.modifiers(modifiers))
            guard allowsModifierTap,
                  let identity = HotkeyManager.modifierIdentity(keyCode: event.keyCode) else {
                return nil
            }
            if HotkeyManager.isIdentityDown(identity, flags: event.modifierFlags) {
                // Start a single-modifier capture; finalize on release if unused as a chord.
                pendingModifierIdentity = identity
                pendingUsedAsChord = false
            } else if pendingModifierIdentity == identity, !pendingUsedAsChord {
                pendingModifierIdentity = nil
                emit(.captured(.modifierTap(identity: identity)))
            } else {
                pendingModifierIdentity = nil
                pendingUsedAsChord = false
            }
            return nil
        }

        guard event.type == .keyDown else { return event }
        if event.isARepeat { return nil }
        pendingUsedAsChord = true
        pendingModifierIdentity = nil

        if modifiers.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape:
                emit(.cancel)
                return nil
            case kVK_Delete, kVK_ForwardDelete:
                emit(.captured(.clear))
                return nil
            default:
                break
            }
        }
        emit(.captured(.combo(modifiers: modifiers, keyCode: event.keyCode)))
        return nil
    }

    private func emit(_ event: Event) {
        onEvent?(event)
    }

    deinit {
        stopMonitoring()
    }
}
