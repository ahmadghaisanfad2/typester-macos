import SwiftUI
import AppKit
import TypesterCore

struct KeyboardShortcutsPane: View {
    @ObservedObject var status: HotkeyRegistrationStatus
    @ObservedObject private var settings = SettingsStore.shared

    /// Last rejected capture per recorder ("needs ⌘ ⌥ or ⌃"), shown inline
    /// until the next attempt.
    @State private var rejections: [String: String] = [:]

    private static let triggerRecorderID = "dictation-trigger"
    private static let invalidComboHint = "Add ⌘, ⌥ or ⌃ — a global shortcut without one would steal normal typing. Function keys work alone."

    var body: some View {
        triggerGroup
        actionsGroup
    }

    // MARK: Dictation trigger

    private var triggerGroup: some View {
        SettingsGroup(
            "Dictation trigger",
            footer: settings.activationMode == .pressToSpeak
                ? nil
                : "Tip: a lone modifier such as Right ⌥ works as a shortcut too. Delete resets it to triple ⌘.",
            anchor: .trigger
        ) {
            SettingsRow("Activation", systemImage: "hand.tap") {
                PillSegmentedControl(
                    options: [
                        (label: "Hold key", value: ActivationMode.pressToSpeak),
                        (label: "Shortcut", value: ActivationMode.hotkey)
                    ],
                    selection: $settings.activationMode
                )
                .frame(width: 200)
            }

            if settings.activationMode == .pressToSpeak {
                SettingsRow(
                    "Push key",
                    subtitle: "Hold this key and speak; release to paste.",
                    systemImage: "keyboard",
                    showsDivider: false
                ) {
                    Picker("Push key", selection: $settings.pressToSpeakKey) {
                        ForEach(PressToSpeakKey.allCases, id: \.self) { key in
                            Text(key.displayName).tag(key)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
            } else {
                triggerShortcutRow
            }
        }
    }

    private var triggerShortcutRow: some View {
        let keys = settings.shortcutKeys
        let isDefault = keys == .defaultTripleCmd
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: SettingsRowMetrics.iconSpacing) {
                IconTile(systemImage: "mic.fill", size: SettingsRowMetrics.iconSize)
                VStack(alignment: .leading, spacing: 3) {
                    SettingsRowLabel(
                        title: "Shortcut",
                        subtitle: "Press to start recording; press again to stop."
                    )
                    ForEach(triggerNotes, id: \.text) { note in
                        InlineNote(text: note.text, tone: note.tone)
                    }
                }
                Spacer(minLength: 12)
                ShortcutRecorderControl(
                    id: Self.triggerRecorderID,
                    display: Self.describe(keys),
                    accessibilityName: "Dictation",
                    allowsModifierTap: true
                ) { captured in
                    captureTrigger(captured)
                }
                trailingSlot {
                    if !isDefault {
                        IconButton(systemImage: "arrow.counterclockwise", label: "Reset to triple ⌘") {
                            settings.shortcutKeys = .defaultTripleCmd
                        }
                    }
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 10)
            .frame(minHeight: 46)
        }
    }

    private var triggerNotes: [(text: String, tone: InlineNote.Tone)] {
        var notes: [(String, InlineNote.Tone)] = []
        if let rejection = rejections[Self.triggerRecorderID] {
            notes.append((rejection, .error))
        }
        if status.mainShortcutFailed {
            notes.append(("Another app is using this shortcut, so it may not reach Alir.", .warning))
        }
        if let main = mainCombo {
            let clashing = HotkeyAction.allCases.filter {
                settings.hotkeyBinding(for: $0).map { Self.sameCombo($0, main) } ?? false
            }
            if let first = clashing.first {
                notes.append(("Also assigned to “\(first.title)”. The dictation trigger takes priority.", .warning))
            }
        }
        return notes.map { (text: $0.0, tone: $0.1) }
    }

    private func captureTrigger(_ captured: CapturedShortcut) {
        rejections[Self.triggerRecorderID] = nil
        switch captured {
        case .modifierTap(let identity):
            settings.shortcutKeys = ShortcutKeys(
                modifiers: 0,
                keyCode: 0,
                isTripleTap: true,
                tapModifier: identity,
                tapCount: 1
            )
        case .combo(let modifiers, let keyCode):
            guard let binding = captured.hotkeyBinding, binding.isValidGlobalShortcut else {
                rejections[Self.triggerRecorderID] = Self.invalidComboHint
                return
            }
            settings.shortcutKeys = ShortcutKeys(
                modifiers: modifiers.rawValue,
                keyCode: keyCode,
                isTripleTap: false,
                tapModifier: nil,
                tapCount: 1
            )
        case .clear:
            settings.shortcutKeys = .defaultTripleCmd
        }
    }

    // MARK: Actions

    private var actionsGroup: some View {
        SettingsGroup(
            "Actions",
            footer: "These work in any app, in either activation mode, without Accessibility permission. Esc always cancels a dictation in progress.",
            anchor: .actions,
            accessory: {
                Button("Reset All") {
                    var bindings = settings.hotkeyBindings
                    bindings.resetAll()
                    settings.hotkeyBindings = bindings
                    rejections = rejections.filter { $0.key == Self.triggerRecorderID }
                }
                .buttonStyle(.pill)
                .disabled(HotkeyAction.allCases.allSatisfy { settings.hotkeyBindings.isDefault($0) })
                .help("Restore every action's default shortcut")
            },
            content: {
                ForEach(HotkeyAction.allCases) { action in
                    actionRow(action)
                }
                cancelRow
            }
        )
    }

    private func actionRow(_ action: HotkeyAction) -> some View {
        let binding = settings.hotkeyBinding(for: action)
        let isDefault = settings.hotkeyBindings.isDefault(action)
        let notes = actionNotes(for: action, binding: binding)

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: SettingsRowMetrics.iconSpacing) {
                IconTile(systemImage: action.systemImage, size: SettingsRowMetrics.iconSize)
                VStack(alignment: .leading, spacing: 3) {
                    SettingsRowLabel(title: action.title, subtitle: action.subtitle)
                    ForEach(notes, id: \.text) { note in
                        InlineNote(text: note.text, tone: note.tone)
                    }
                }
                Spacer(minLength: 12)
                ShortcutRecorderControl(
                    id: action.rawValue,
                    display: binding?.displayString,
                    accessibilityName: action.title
                ) { captured in
                    capture(captured, for: action)
                }
                trailingSlot {
                    if binding != nil {
                        IconButton(systemImage: "xmark", label: "Clear shortcut for \(action.title)") {
                            rejections[action.rawValue] = nil
                            settings.setHotkeyBinding(nil, for: action)
                        }
                    }
                }
                trailingSlot {
                    if !isDefault {
                        IconButton(
                            systemImage: "arrow.counterclockwise",
                            label: "Reset to \(action.defaultBinding?.displayString ?? "no shortcut")"
                        ) {
                            rejections[action.rawValue] = nil
                            var bindings = settings.hotkeyBindings
                            bindings.reset(action)
                            settings.hotkeyBindings = bindings
                        }
                    }
                }
            }
            .padding(.horizontal, Codex.Metrics.rowInset)
            .padding(.vertical, 10)
            .frame(minHeight: 50)

            SettingsDivider(leading: SettingsRowMetrics.dividerInset(hasIcon: true))
        }
    }

    /// Esc is wired to the dictation itself and cannot be rebound.
    private var cancelRow: some View {
        HStack(alignment: .center, spacing: SettingsRowMetrics.iconSpacing) {
            IconTile(systemImage: "escape", size: SettingsRowMetrics.iconSize)
            SettingsRowLabel(title: "Cancel dictation", subtitle: "Stops recording and discards the text")
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                KeyToken(text: "esc")
                Spacer(minLength: 0)
                Image(systemName: "lock.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Codex.textTertiary)
            }
            .frame(width: 136, height: 20)
            .fieldCard()
            .opacity(0.75)
            .help("Esc always cancels a dictation in progress")
            trailingSlot { EmptyView() }
            trailingSlot { EmptyView() }
        }
        .padding(.horizontal, Codex.Metrics.rowInset)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cancel dictation shortcut, Escape. Not editable.")
    }

    private func actionNotes(for action: HotkeyAction, binding: HotkeyBinding?) -> [(text: String, tone: InlineNote.Tone)] {
        var notes: [(text: String, tone: InlineNote.Tone)] = []
        if let rejection = rejections[action.rawValue] {
            notes.append((rejection, .error))
        }
        guard let binding else { return notes }

        if !binding.isValidGlobalShortcut {
            notes.append(("Needs ⌘, ⌥ or ⌃ to work in other apps.", .warning))
        }
        if let main = mainCombo, Self.sameCombo(binding, main) {
            notes.append(("Same as the dictation shortcut, which takes priority.", .warning))
        }
        let others = settings.hotkeyBindings.conflicts(for: binding, excluding: action)
        if let other = others.first {
            notes.append(("Also assigned to “\(other.title)”.", .warning))
        }
        if status.failedActions.contains(action) {
            notes.append(("Another app is using this shortcut. Pick a different one.", .warning))
        }
        return notes
    }

    private func capture(_ captured: CapturedShortcut, for action: HotkeyAction) {
        rejections[action.rawValue] = nil
        switch captured {
        case .clear:
            settings.setHotkeyBinding(nil, for: action)
        case .combo:
            guard let binding = captured.hotkeyBinding, binding.isValidGlobalShortcut else {
                rejections[action.rawValue] = Self.invalidComboHint
                return
            }
            settings.setHotkeyBinding(binding, for: action)
        case .modifierTap:
            break // Recorder only captures combos for actions.
        }
    }

    // MARK: Helpers

    /// Fixed-width slot so recorders line up whether or not a row shows
    /// clear / reset buttons.
    private func trailingSlot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        // ZStack keeps the slot's width even when `content` is empty.
        ZStack { Color.clear; content() }
            .frame(width: 22, height: 22)
    }

    /// The main trigger as a live key combo (nil for modifier taps and in
    /// hold-key mode, where it is not registered).
    private var mainCombo: HotkeyBinding? {
        HotkeyManager.mainCombo(shortcut: settings.shortcutKeys, activationMode: settings.activationMode)
    }

    /// Carbon matches on ⌘⌥⌃⇧ + key only.
    static func sameCombo(_ a: HotkeyBinding, _ b: HotkeyBinding) -> Bool {
        let mask = CapturedShortcut.shortcutModifiers
        return a.keyCode == b.keyCode
            && a.modifierFlags.intersection(mask) == b.modifierFlags.intersection(mask)
    }

    static func describe(_ keys: ShortcutKeys) -> String {
        if keys.isTripleTap {
            return KeyboardUtils.formatModifierTapDisplay(
                modifier: keys.tapModifier ?? "command",
                tapCount: keys.tapCount
            )
        }
        let modifiers = NSEvent.ModifierFlags(rawValue: keys.modifiers)
        return KeyboardUtils.formatShortcutDisplay(modifiers: modifiers, keyCode: keys.keyCode)
    }
}
