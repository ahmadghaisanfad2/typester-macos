import Cocoa
import Carbon.HIToolbox

/// `NSMenuItem.keyEquivalent` + mask for a `HotkeyBinding`, so menu items can
/// show the global shortcut the way macOS renders any other shortcut.
public struct HotkeyMenuEquivalent: Equatable {
    public let keyEquivalent: String
    public let modifierMask: NSEvent.ModifierFlags

    /// Nil when the key has no menu representation (the item then simply
    /// shows no shortcut).
    public init?(binding: HotkeyBinding) {
        guard let key = Self.keyEquivalent(for: binding.keyCode) else { return nil }
        keyEquivalent = key
        modifierMask = binding.modifierFlags.intersection([.command, .option, .control, .shift])
    }

    /// Menus expect the unshifted, lowercase character (an uppercase letter
    /// would add an implicit ⇧) or an AppKit function-key code point.
    static func keyEquivalent(for keyCode: UInt16) -> String? {
        if let scalar = specialKeys[Int(keyCode)], let unicode = UnicodeScalar(scalar) {
            return String(Character(unicode))
        }
        guard let character = KeyboardUtils.keyCodeToCharacter(keyCode),
              !character.isEmpty,
              !character.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return character.lowercased()
    }

    private static let specialKeys: [Int: Int] = [
        kVK_Return: 0x0D,
        kVK_ANSI_KeypadEnter: NSEnterCharacter,
        kVK_Tab: 0x09,
        kVK_Space: 0x20,
        kVK_Delete: NSBackspaceCharacter,
        kVK_Escape: 0x1B,
        kVK_ForwardDelete: NSDeleteFunctionKey,
        kVK_LeftArrow: NSLeftArrowFunctionKey,
        kVK_RightArrow: NSRightArrowFunctionKey,
        kVK_UpArrow: NSUpArrowFunctionKey,
        kVK_DownArrow: NSDownArrowFunctionKey,
        kVK_Home: NSHomeFunctionKey,
        kVK_End: NSEndFunctionKey,
        kVK_PageUp: NSPageUpFunctionKey,
        kVK_PageDown: NSPageDownFunctionKey,
        kVK_F1: NSF1FunctionKey,
        kVK_F2: NSF2FunctionKey,
        kVK_F3: NSF3FunctionKey,
        kVK_F4: NSF4FunctionKey,
        kVK_F5: NSF5FunctionKey,
        kVK_F6: NSF6FunctionKey,
        kVK_F7: NSF7FunctionKey,
        kVK_F8: NSF8FunctionKey,
        kVK_F9: NSF9FunctionKey,
        kVK_F10: NSF10FunctionKey,
        kVK_F11: NSF11FunctionKey,
        kVK_F12: NSF12FunctionKey,
        kVK_F13: NSF13FunctionKey,
        kVK_F14: NSF14FunctionKey,
        kVK_F15: NSF15FunctionKey,
        kVK_F16: NSF16FunctionKey,
        kVK_F17: NSF17FunctionKey,
        kVK_F18: NSF18FunctionKey,
        kVK_F19: NSF19FunctionKey,
        kVK_F20: NSF20FunctionKey
    ]
}

public extension NSMenuItem {
    /// Shows `binding` as this item's shortcut, or clears it when nil.
    func applyHotkeyHint(_ binding: HotkeyBinding?) {
        guard let binding, let equivalent = HotkeyMenuEquivalent(binding: binding) else {
            keyEquivalent = ""
            keyEquivalentModifierMask = []
            return
        }
        keyEquivalent = equivalent.keyEquivalent
        keyEquivalentModifierMask = equivalent.modifierMask
    }
}
