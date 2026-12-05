import Cocoa
import Carbon.HIToolbox

/// Global actions that can be bound to a key combo, in addition to the main
/// dictation trigger (`SettingsStore.shortcutKeys` / `pressToSpeakKey`) and the
/// fixed Escape-to-cancel.
///
/// Each case is registered as its own Carbon hotkey, so these work without
/// Accessibility permission and regardless of the activation mode. Raw values
/// are persisted — never rename one; add new cases instead.
public enum HotkeyAction: String, CaseIterable, Codable, Identifiable {
    /// Start / stop dictation (works in either activation mode).
    case toggleDictation
    /// Paste the most recent transcript into the frontmost app again.
    case pasteLastTranscript
    /// Copy the most recent transcript to the clipboard.
    case copyLastTranscript
    /// Re-send the last recording to the provider.
    case retranscribeLast
    /// Show or hide the floating pill.
    case toggleFloatingPill
    /// Open the "Teach last transcript" window.
    case teachLastTranscript
    /// Open Settings.
    case openSettings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .toggleDictation: return "Start / stop dictation"
        case .pasteLastTranscript: return "Paste last transcript"
        case .copyLastTranscript: return "Copy last transcript"
        case .retranscribeLast: return "Re-transcribe last recording"
        case .toggleFloatingPill: return "Show / hide floating pill"
        case .teachLastTranscript: return "Teach last transcript"
        case .openSettings: return "Open Settings"
        }
    }

    public var subtitle: String {
        switch self {
        case .toggleDictation: return "A second trigger that works alongside press-to-speak"
        case .pasteLastTranscript: return "Types the previous dictation again at the cursor"
        case .copyLastTranscript: return "Puts the previous dictation on the clipboard"
        case .retranscribeLast: return "Sends the saved audio to your provider again"
        case .toggleFloatingPill: return "Turns the always-on-top pill on or off"
        case .teachLastTranscript: return "Fix words the provider got wrong"
        case .openSettings: return "Opens this window from anywhere"
        }
    }

    /// SF Symbol for settings rows.
    public var systemImage: String {
        switch self {
        case .toggleDictation: return "mic.fill"
        case .pasteLastTranscript: return "doc.on.clipboard"
        case .copyLastTranscript: return "doc.on.doc"
        case .retranscribeLast: return "arrow.clockwise"
        case .toggleFloatingPill: return "capsule"
        case .teachLastTranscript: return "graduationcap"
        case .openSettings: return "gearshape"
        }
    }

    /// Carbon hotkey id. Id 1 is the main dictation trigger, so actions start at 100.
    public var carbonID: UInt32 {
        UInt32(100 + (Self.allCases.firstIndex(of: self) ?? 0))
    }

    public static func action(forCarbonID id: UInt32) -> HotkeyAction? {
        allCases.first { $0.carbonID == id }
    }

    /// Shipped defaults. ⌃⌥ combos are rarely claimed by other apps.
    public var defaultBinding: HotkeyBinding? {
        let controlOption = NSEvent.ModifierFlags([.control, .option]).rawValue
        switch self {
        case .pasteLastTranscript:
            return HotkeyBinding(modifiers: controlOption, keyCode: UInt16(kVK_ANSI_V))
        case .toggleFloatingPill:
            return HotkeyBinding(modifiers: controlOption, keyCode: UInt16(kVK_ANSI_P))
        case .openSettings:
            return HotkeyBinding(modifiers: controlOption, keyCode: UInt16(kVK_ANSI_Comma))
        case .toggleDictation, .copyLastTranscript, .retranscribeLast, .teachLastTranscript:
            return nil
        }
    }
}

/// A plain key combo (modifiers + key). Modifier-only taps are reserved for the
/// main dictation trigger.
public struct HotkeyBinding: Codable, Equatable, Hashable {
    /// `NSEvent.ModifierFlags` raw value (device-independent bits only).
    public var modifiers: UInt
    public var keyCode: UInt16

    public init(modifiers: UInt, keyCode: UInt16) {
        self.modifiers = modifiers & NSEvent.ModifierFlags.deviceIndependentFlagsMask.rawValue
        self.keyCode = keyCode
    }

    public var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers)
    }

    /// e.g. "⌃⌥V".
    public var displayString: String {
        KeyboardUtils.formatShortcutDisplay(modifiers: modifierFlags, keyCode: keyCode)
    }

    /// A global combo needs at least one of ⌘ ⌥ ⌃ (⇧ alone would eat typing),
    /// except for function keys, which are safe on their own.
    public var isValidGlobalShortcut: Bool {
        let flags = modifierFlags.intersection([.command, .option, .control])
        return !flags.isEmpty || Self.functionKeyCodes.contains(Int(keyCode))
    }

    private static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ]
}

/// User's bindings, persisted as `[rawValue: HotkeyBinding]`. A missing key means
/// "use the default"; an explicit `nil` entry (stored as the `unbound` sentinel)
/// means the user cleared it.
public struct HotkeyBindings: Codable, Equatable {
    private var overrides: [String: HotkeyBinding?]

    public init() { overrides = [:] }

    public func binding(for action: HotkeyAction) -> HotkeyBinding? {
        if let override = overrides[action.rawValue] { return override }
        return action.defaultBinding
    }

    public mutating func set(_ binding: HotkeyBinding?, for action: HotkeyAction) {
        if binding == action.defaultBinding {
            overrides.removeValue(forKey: action.rawValue)
        } else {
            overrides[action.rawValue] = .some(binding)
        }
    }

    public mutating func reset(_ action: HotkeyAction) {
        overrides.removeValue(forKey: action.rawValue)
    }

    public mutating func resetAll() { overrides = [:] }

    public func isDefault(_ action: HotkeyAction) -> Bool {
        overrides[action.rawValue] == nil
    }

    /// Other actions already using `binding`.
    public func conflicts(for binding: HotkeyBinding, excluding action: HotkeyAction) -> [HotkeyAction] {
        HotkeyAction.allCases.filter { $0 != action && self.binding(for: $0) == binding }
    }

    // Optional values inside a dictionary do not round-trip through Codable
    // cleanly, so cleared bindings are stored with a sentinel key code.
    private static let unboundKeyCode: UInt16 = .max

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: HotkeyBinding].self)
        var result: [String: HotkeyBinding?] = [:]
        for (key, value) in raw where HotkeyAction(rawValue: key) != nil {
            result[key] = value.keyCode == Self.unboundKeyCode ? .some(nil) : .some(value)
        }
        overrides = result
    }

    public func encode(to encoder: Encoder) throws {
        var raw: [String: HotkeyBinding] = [:]
        for (key, value) in overrides {
            raw[key] = value ?? HotkeyBinding(modifiers: 0, keyCode: Self.unboundKeyCode)
        }
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

/// Window / overlay appearance chosen in Settings.
public enum AppAppearance: String, CaseIterable, Codable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
}
