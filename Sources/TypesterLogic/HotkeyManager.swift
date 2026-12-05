import Cocoa
import Carbon.HIToolbox

public extension Notification.Name {
    /// Posted on main when the set of Carbon hotkeys that failed to register
    /// changes (read `HotkeyManager.shared.failedActions` /
    /// `mainShortcutFailed`). A failure almost always means another app owns
    /// the combo.
    static let hotkeyRegistrationChanged = Notification.Name("hotkeyRegistrationChanged")
}

public class HotkeyManager {
    public static let shared = HotkeyManager()

    /// "TYPS" — every Carbon hotkey this app registers carries this signature.
    static let carbonSignature = OSType(0x5459_5053)
    /// Carbon id of the main dictation trigger. `HotkeyAction` ids start at 100.
    static let mainHotkeyID: UInt32 = 1

    private var hotkeyRef: EventHotKeyRef?
    private var actionHotkeyRefs: [HotkeyAction: EventHotKeyRef] = [:]
    /// What is registered right now, so unrelated settings changes do not
    /// churn every hotkey (and its notifications) on each toggle.
    private var registeredMainCombo: CarbonCombo?
    private var registeredActionCombos: [HotkeyAction: CarbonCombo] = [:]

    // Modifier-tap tracking
    private var modifierPressTimestamps: [String: [Date]] = [:]
    private let tapWindow: TimeInterval = 0.5
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?
    private var localKeyDownMonitor: Any?
    private var globalKeyDownMonitor: Any?
    private var previousModifierFlags: NSEvent.ModifierFlags = []

    /// Armed single-tap: fire on release if not used as a chord modifier.
    private var pendingSingleTapIdentity: String?
    private var pendingSingleTapUsedAsModifier = false

    /// Main dictation trigger (key combo or modifier tap). Only fires in
    /// `.hotkey` activation mode.
    public var onHotkeyTriggered: (() -> Void)?

    /// A bound `HotkeyAction` fired. Called on main, in either activation mode.
    public var onActionTriggered: ((HotkeyAction) -> Void)?

    /// Actions whose combo RegisterEventHotKey refused — another app holds it
    /// (or the system reserved it). Settings shows "in use by another app".
    /// Actions skipped on purpose (unbound, invalid, same combo as the main
    /// trigger or as another action) are never listed here.
    public private(set) var failedActions: Set<HotkeyAction> = []

    /// The main key-combo trigger could not be registered.
    public private(set) var mainShortcutFailed = false

    /// True between `suspend()` and `resume()`.
    public private(set) var isSuspended = false

    private init() {
        installCarbonHandler()
        installModifierTapMonitors()
        NotificationCenter.default.addObserver(
            forName: .hotkeyBindingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.registerHotkey()
        }
    }

    // MARK: - Carbon hotkeys (works without accessibility permission)

    private func installCarbonHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                var hotkeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotkeyID
                )
                // Leave hotkeys we did not register to other handlers.
                guard status == noErr, hotkeyID.signature == HotkeyManager.carbonSignature else {
                    return OSStatus(eventNotHandledErr)
                }

                HotkeyManager.shared.handleCarbonHotkey(id: hotkeyID.id)
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
    }

    private func handleCarbonHotkey(id: UInt32) {
        if id == Self.mainHotkeyID {
            handleHotkey()
            return
        }
        guard let action = HotkeyAction.action(forCarbonID: id) else { return }
        // Extra actions are not tied to the activation mode: they are plain
        // shortcuts, not the dictation trigger.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isSuspended else { return }
            self.onActionTriggered?(action)
        }
    }

    private func handleHotkey() {
        guard SettingsStore.shared.activationMode == .hotkey else { return }
        // The shortcut recorder is capturing; a modifier tap must not start
        // dictation behind the Settings window.
        guard !isSuspended else { return }

        DispatchQueue.main.async { [weak self] in
            self?.onHotkeyTriggered?()
        }
    }

    /// (Re)registers the main dictation combo and every bound `HotkeyAction`.
    /// Safe to call often: unchanged registrations are kept as they are, and
    /// earlier failures are retried (the other app may have quit).
    public func registerHotkey() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isSuspended else { return }

        let settings = SettingsStore.shared
        let mainCombo = Self.mainCombo(
            shortcut: settings.shortcutKeys,
            activationMode: settings.activationMode
        )
        let planned = Self.plannedActionBindings(
            bindings: settings.hotkeyBindings,
            mainShortcut: mainCombo
        )
        let plannedCombos = planned.mapValues(CarbonCombo.init)
        let mainPlanned = mainCombo.map(CarbonCombo.init)

        let unchanged = mainPlanned == registeredMainCombo
            && plannedCombos == registeredActionCombos
            && failedActions.isEmpty
            && !mainShortcutFailed
        if unchanged { return }

        unregisterAll()

        var mainFailed = false
        if let combo = mainPlanned {
            // Not exclusive: keeps the main trigger registered the way it always was,
            // which users may already share with another app on purpose.
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.modifiers,
                EventHotKeyID(signature: Self.carbonSignature, id: Self.mainHotkeyID),
                GetApplicationEventTarget(),
                0,
                &hotkeyRef
            )
            if status == noErr {
                registeredMainCombo = combo
            } else {
                hotkeyRef = nil
                mainFailed = true
                Debug.log("Main hotkey registration failed status=\(status)")
            }
        }

        var failed: Set<HotkeyAction> = []
        for action in HotkeyAction.allCases {
            guard let combo = plannedCombos[action] else { continue }
            var ref: EventHotKeyRef?
            // Exclusive, so a combo another app already registered fails here
            // (and Settings can say so) instead of firing in both apps.
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.modifiers,
                EventHotKeyID(signature: Self.carbonSignature, id: action.carbonID),
                GetApplicationEventTarget(),
                OptionBits(kEventHotKeyExclusive),
                &ref
            )
            if status == noErr, let ref {
                actionHotkeyRefs[action] = ref
                registeredActionCombos[action] = combo
            } else {
                failed.insert(action)
                Debug.log("Hotkey \(action.rawValue) registration failed status=\(status)")
            }
        }

        updateFailures(actions: failed, main: mainFailed)
    }

    /// Unregisters every Carbon hotkey so the Settings shortcut recorder can
    /// see combos this app normally swallows. Idempotent; pair with `resume()`.
    /// Binding changes made meanwhile are applied on `resume()`.
    public func suspend() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isSuspended else { return }
        isSuspended = true
        pendingSingleTapIdentity = nil
        pendingSingleTapUsedAsModifier = false
        unregisterAll()
    }

    /// Re-registers everything after `suspend()`. Idempotent.
    public func resume() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isSuspended else { return }
        isSuspended = false
        registerHotkey()
    }

    func unregisterHotkey() {
        unregisterAll()
    }

    private func unregisterAll() {
        if let ref = hotkeyRef {
            UnregisterEventHotKey(ref)
            hotkeyRef = nil
        }
        for ref in actionHotkeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        actionHotkeyRefs.removeAll()
        registeredMainCombo = nil
        registeredActionCombos.removeAll()
    }

    private func updateFailures(actions: Set<HotkeyAction>, main: Bool) {
        guard actions != failedActions || main != mainShortcutFailed else { return }
        failedActions = actions
        mainShortcutFailed = main
        NotificationCenter.default.post(name: .hotkeyRegistrationChanged, object: self)
    }

    /// The combo that actually triggers `action` right now: bound, valid, not
    /// shadowed by the main trigger or another action, and not refused by
    /// macOS. Menus use this so they never advertise a dead shortcut.
    /// Computed from settings, so it stays stable while `suspend()`ed.
    public func effectiveBinding(for action: HotkeyAction) -> HotkeyBinding? {
        guard !failedActions.contains(action) else { return nil }
        let settings = SettingsStore.shared
        let planned = Self.plannedActionBindings(
            bindings: settings.hotkeyBindings,
            mainShortcut: Self.mainCombo(
                shortcut: settings.shortcutKeys,
                activationMode: settings.activationMode
            )
        )
        return planned[action]
    }

    // MARK: - Registration plan (pure; unit-tested)

    /// The main trigger as a key combo, when it is one and is live. In
    /// press-to-speak mode the combo cannot fire, so it is not registered and
    /// does not block an action from using the same keys.
    public static func mainCombo(shortcut: ShortcutKeys, activationMode: ActivationMode) -> HotkeyBinding? {
        guard activationMode == .hotkey, !shortcut.isTripleTap else { return nil }
        return HotkeyBinding(modifiers: shortcut.modifiers, keyCode: shortcut.keyCode)
    }

    /// Which actions get a Carbon hotkey. Skips unbound and invalid bindings,
    /// a binding equal to the main trigger (the trigger wins), and later
    /// duplicates of an earlier action's combo (Settings flags those as
    /// conflicts; registering them would only fail with "exists").
    public static func plannedActionBindings(
        bindings: HotkeyBindings,
        mainShortcut: HotkeyBinding?
    ) -> [HotkeyAction: HotkeyBinding] {
        var taken: Set<CarbonCombo> = []
        if let mainShortcut { taken.insert(CarbonCombo(mainShortcut)) }
        var result: [HotkeyAction: HotkeyBinding] = [:]
        for action in HotkeyAction.allCases {
            guard let binding = bindings.binding(for: action),
                  binding.isValidGlobalShortcut else { continue }
            let combo = CarbonCombo(binding)
            guard taken.insert(combo).inserted else { continue }
            result[action] = binding
        }
        return result
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        return modifiers
    }

    /// What Carbon actually matches on. Bindings can carry extra bits (the
    /// recorder sees `.function` on F-keys and arrows), so equality is
    /// decided here rather than on `HotkeyBinding`.
    struct CarbonCombo: Hashable {
        let keyCode: UInt32
        let modifiers: UInt32

        init(_ binding: HotkeyBinding) {
            keyCode = UInt32(binding.keyCode)
            modifiers = HotkeyManager.carbonModifiers(from: binding.modifierFlags)
        }
    }

    // MARK: - Modifier-tap monitors (single or multi tap)

    private func installModifierTapMonitors() {
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }

        // keyDown monitors only invalidate pending single-tap chords.
        // Escape cancel is handled by EscapeInterceptor (consuming CGEvent tap).
        globalKeyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.noteKeyDownWhilePending(keyCode: event.keyCode)
        }

        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.noteKeyDownWhilePending(keyCode: event.keyCode)
            return event
        }
    }

    private func noteKeyDownWhilePending(keyCode: UInt16) {
        guard pendingSingleTapIdentity != nil else { return }
        // Focused text fields often deliver keyDown for the modifier itself.
        // Only a real character key means ⌘+letter (or similar) — cancel then.
        guard KeyDownChordPolicy.shouldCancelPendingActivation(keyCode: Int64(keyCode)) else {
            return
        }
        pendingSingleTapUsedAsModifier = true
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let keys = SettingsStore.shared.shortcutKeys
        guard keys.isTripleTap, let configured = keys.tapModifier else {
            previousModifierFlags = event.modifierFlags
            return
        }

        guard let identity = Self.modifierIdentity(keyCode: event.keyCode) else {
            previousModifierFlags = event.modifierFlags
            return
        }

        let flags = event.modifierFlags
        let wasDown = Self.isIdentityDown(identity, flags: previousModifierFlags)
        let isDown = Self.isIdentityDown(identity, flags: flags)
        defer { previousModifierFlags = flags }

        let matches = Self.matchesConfigured(identity: identity, configured: configured)

        if keys.tapCount <= 1 {
            handleSingleTap(
                identity: identity,
                matches: matches,
                wasDown: wasDown,
                isDown: isDown
            )
            return
        }

        // Multi-tap (legacy triple-tap): count presses within the window.
        guard matches, isDown, !wasDown else { return }

        let now = Date()
        var timestamps = modifierPressTimestamps[configured] ?? []
        timestamps.append(now)
        timestamps = timestamps.filter { now.timeIntervalSince($0) < tapWindow }
        modifierPressTimestamps[configured] = timestamps

        if timestamps.count >= keys.tapCount {
            modifierPressTimestamps[configured] = []
            handleHotkey()
        }
    }

    private func handleSingleTap(identity: String, matches: Bool, wasDown: Bool, isDown: Bool) {
        if matches, isDown, !wasDown {
            pendingSingleTapIdentity = identity
            pendingSingleTapUsedAsModifier = false
            return
        }

        if matches, !isDown, wasDown, pendingSingleTapIdentity == identity {
            let shouldFire = !pendingSingleTapUsedAsModifier
            pendingSingleTapIdentity = nil
            pendingSingleTapUsedAsModifier = false
            if shouldFire {
                handleHotkey()
            }
        }
    }

    /// Maps a flagsChanged keyCode to a side-specific modifier identity.
    public static func modifierIdentity(keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_Command: return "leftCommand"
        case kVK_RightCommand: return "rightCommand"
        case kVK_Option: return "leftOption"
        case kVK_RightOption: return "rightOption"
        case kVK_Control: return "leftControl"
        case kVK_RightControl: return "rightControl"
        case kVK_Shift: return "leftShift"
        case kVK_RightShift: return "rightShift"
        default: return nil
        }
    }

    public static func matchesConfigured(identity: String, configured: String) -> Bool {
        if identity == configured { return true }
        switch configured {
        case "command":
            return identity == "leftCommand" || identity == "rightCommand"
        case "option":
            return identity == "leftOption" || identity == "rightOption"
        case "control":
            return identity == "leftControl" || identity == "rightControl"
        case "shift":
            return identity == "leftShift" || identity == "rightShift"
        default:
            return false
        }
    }

    /// Side-aware down check using device-dependent modifier bits.
    public static func isIdentityDown(_ identity: String, flags: NSEvent.ModifierFlags) -> Bool {
        let raw = flags.rawValue
        switch identity {
        case "leftCommand": return raw & 0x00000008 != 0
        case "rightCommand": return raw & 0x00000010 != 0
        case "leftOption": return raw & 0x00000020 != 0
        case "rightOption": return raw & 0x00000040 != 0
        case "leftShift": return raw & 0x00000002 != 0
        case "rightShift": return raw & 0x00000004 != 0
        case "leftControl": return raw & 0x00000001 != 0
        case "rightControl": return raw & 0x00002000 != 0
        case "command": return flags.contains(.command)
        case "option": return flags.contains(.option)
        case "control": return flags.contains(.control)
        case "shift": return flags.contains(.shift)
        default: return false
        }
    }

    deinit {
        if let monitor = localEventMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalEventMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localKeyDownMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalKeyDownMonitor { NSEvent.removeMonitor(monitor) }
    }
}
