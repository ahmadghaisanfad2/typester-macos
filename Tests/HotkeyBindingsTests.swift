import XCTest
import AppKit
import Carbon.HIToolbox
@testable import TypesterCore

final class HotkeyBindingsTests: XCTestCase {
    private let controlOption = NSEvent.ModifierFlags([.control, .option]).rawValue
    private let command = NSEvent.ModifierFlags.command.rawValue

    private func binding(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Int) -> HotkeyBinding {
        HotkeyBinding(modifiers: modifiers.rawValue, keyCode: UInt16(keyCode))
    }

    private func roundTrip(_ bindings: HotkeyBindings) throws -> HotkeyBindings {
        let data = try JSONEncoder().encode(bindings)
        return try JSONDecoder().decode(HotkeyBindings.self, from: data)
    }

    // MARK: - Defaults

    func testFreshBindingsUseShippedDefaults() {
        let bindings = HotkeyBindings()
        for action in HotkeyAction.allCases {
            XCTAssertEqual(bindings.binding(for: action), action.defaultBinding, action.rawValue)
            XCTAssertTrue(bindings.isDefault(action), action.rawValue)
        }
        XCTAssertEqual(bindings.binding(for: .pasteLastTranscript), binding([.control, .option], kVK_ANSI_V))
        XCTAssertEqual(bindings.binding(for: .toggleFloatingPill), binding([.control, .option], kVK_ANSI_P))
        XCTAssertEqual(bindings.binding(for: .openSettings), binding([.control, .option], kVK_ANSI_Comma))
        XCTAssertNil(bindings.binding(for: .toggleDictation))
        XCTAssertNil(bindings.binding(for: .copyLastTranscript))
        XCTAssertNil(bindings.binding(for: .retranscribeLast))
        XCTAssertNil(bindings.binding(for: .teachLastTranscript))
    }

    func testShippedDefaultsAreValidAndDistinct() {
        let defaults = HotkeyAction.allCases.compactMap(\.defaultBinding)
        XCTAssertEqual(Set(defaults).count, defaults.count)
        for binding in defaults {
            XCTAssertTrue(binding.isValidGlobalShortcut, binding.displayString)
        }
    }

    // MARK: - Override / clear / reset

    func testOverrideClearAndResetRoundTripThroughJSON() throws {
        var bindings = HotkeyBindings()
        let custom = binding([.command, .shift], kVK_ANSI_D)
        bindings.set(custom, for: .toggleDictation)
        bindings.set(nil, for: .pasteLastTranscript) // clear a default

        XCTAssertEqual(bindings.binding(for: .toggleDictation), custom)
        XCTAssertNil(bindings.binding(for: .pasteLastTranscript))
        XCTAssertFalse(bindings.isDefault(.toggleDictation))
        XCTAssertFalse(bindings.isDefault(.pasteLastTranscript))

        let decoded = try roundTrip(bindings)
        XCTAssertEqual(decoded, bindings)
        XCTAssertEqual(decoded.binding(for: .toggleDictation), custom)
        // A cleared binding must stay cleared, not fall back to the default.
        XCTAssertNil(decoded.binding(for: .pasteLastTranscript))
        XCTAssertFalse(decoded.isDefault(.pasteLastTranscript))
        XCTAssertEqual(decoded.binding(for: .openSettings), HotkeyAction.openSettings.defaultBinding)

        var reset = decoded
        reset.reset(.pasteLastTranscript)
        XCTAssertEqual(reset.binding(for: .pasteLastTranscript), HotkeyAction.pasteLastTranscript.defaultBinding)
        XCTAssertTrue(reset.isDefault(.pasteLastTranscript))

        reset.resetAll()
        XCTAssertEqual(reset, HotkeyBindings())
        XCTAssertEqual(try roundTrip(reset), HotkeyBindings())
    }

    func testSettingTheDefaultValueDropsTheOverride() {
        var bindings = HotkeyBindings()
        bindings.set(binding([.command], kVK_ANSI_K), for: .openSettings)
        XCTAssertFalse(bindings.isDefault(.openSettings))
        bindings.set(HotkeyAction.openSettings.defaultBinding, for: .openSettings)
        XCTAssertTrue(bindings.isDefault(.openSettings))
        XCTAssertEqual(bindings, HotkeyBindings())
    }

    func testClearingAnUnboundDefaultIsANoOp() {
        var bindings = HotkeyBindings()
        bindings.set(nil, for: .copyLastTranscript)
        XCTAssertTrue(bindings.isDefault(.copyLastTranscript))
        XCTAssertNil(bindings.binding(for: .copyLastTranscript))
    }

    func testDecodingIgnoresUnknownActions() throws {
        let json = #"{"someFutureAction":{"modifiers":1048576,"keyCode":40},"copyLastTranscript":{"modifiers":1048576,"keyCode":8}}"#
        let decoded = try JSONDecoder().decode(HotkeyBindings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.binding(for: .copyLastTranscript), binding([.command], kVK_ANSI_C))
        var expected = HotkeyBindings()
        expected.set(binding([.command], kVK_ANSI_C), for: .copyLastTranscript)
        XCTAssertEqual(decoded, expected)
    }

    // MARK: - Conflicts

    func testConflictsListOtherActionsWithTheSameCombo() {
        var bindings = HotkeyBindings()
        let pasteDefault = HotkeyAction.pasteLastTranscript.defaultBinding!
        bindings.set(pasteDefault, for: .copyLastTranscript)

        XCTAssertEqual(bindings.conflicts(for: pasteDefault, excluding: .copyLastTranscript), [.pasteLastTranscript])
        XCTAssertEqual(bindings.conflicts(for: pasteDefault, excluding: .pasteLastTranscript), [.copyLastTranscript])
        XCTAssertEqual(
            Set(bindings.conflicts(for: pasteDefault, excluding: .teachLastTranscript)),
            [.pasteLastTranscript, .copyLastTranscript]
        )
        XCTAssertTrue(bindings.conflicts(for: binding([.command, .option], kVK_ANSI_J), excluding: .openSettings).isEmpty)
    }

    // MARK: - HotkeyBinding

    func testInitDropsDeviceDependentModifierBits() {
        // 0x20 is the left-Option device bit that NSEvent adds alongside .option.
        let raw = NSEvent.ModifierFlags.option.rawValue | 0x20
        let b = HotkeyBinding(modifiers: raw, keyCode: UInt16(kVK_ANSI_A))
        XCTAssertEqual(b.modifiers, NSEvent.ModifierFlags.option.rawValue)
        XCTAssertEqual(b, binding([.option], kVK_ANSI_A))
    }

    func testIsValidGlobalShortcut() {
        XCTAssertTrue(binding([.command], kVK_ANSI_K).isValidGlobalShortcut)
        XCTAssertTrue(binding([.option], kVK_ANSI_K).isValidGlobalShortcut)
        XCTAssertTrue(binding([.control], kVK_ANSI_K).isValidGlobalShortcut)
        XCTAssertTrue(binding([.control, .option, .shift], kVK_ANSI_K).isValidGlobalShortcut)
        // Bare keys and ⇧ alone would eat ordinary typing.
        XCTAssertFalse(binding([], kVK_ANSI_K).isValidGlobalShortcut)
        XCTAssertFalse(binding([.shift], kVK_ANSI_K).isValidGlobalShortcut)
        XCTAssertFalse(binding([.shift], kVK_Space).isValidGlobalShortcut)
        // Function keys are fine on their own.
        XCTAssertTrue(binding([], kVK_F5).isValidGlobalShortcut)
        XCTAssertTrue(binding([.shift], kVK_F13).isValidGlobalShortcut)
        XCTAssertTrue(binding([], kVK_F20).isValidGlobalShortcut)
    }

    func testDisplayStringUsesStandardModifierOrder() {
        XCTAssertEqual(binding([.command, .shift, .option, .control], kVK_F5).displayString, "⌃⌥⇧⌘F5")
    }

    // MARK: - Carbon ids

    func testCarbonIDsAreUniqueAndAvoidTheMainTrigger() {
        let ids = HotkeyAction.allCases.map(\.carbonID)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains(HotkeyManager.mainHotkeyID))
        XCTAssertTrue(ids.allSatisfy { $0 >= 100 })
    }

    func testActionForCarbonIDRoundTrips() {
        for action in HotkeyAction.allCases {
            XCTAssertEqual(HotkeyAction.action(forCarbonID: action.carbonID), action)
        }
        XCTAssertNil(HotkeyAction.action(forCarbonID: HotkeyManager.mainHotkeyID))
        XCTAssertNil(HotkeyAction.action(forCarbonID: 0))
        XCTAssertNil(HotkeyAction.action(forCarbonID: 99))
        XCTAssertNil(HotkeyAction.action(forCarbonID: 100 + UInt32(HotkeyAction.allCases.count)))
    }

    // MARK: - Registration plan

    func testPlanRegistersValidDefaults() {
        let plan = HotkeyManager.plannedActionBindings(bindings: HotkeyBindings(), mainShortcut: nil)
        XCTAssertEqual(Set(plan.keys), [.pasteLastTranscript, .toggleFloatingPill, .openSettings])
    }

    func testPlanSkipsInvalidAndCleared() {
        var bindings = HotkeyBindings()
        bindings.set(binding([.shift], kVK_ANSI_K), for: .copyLastTranscript)
        bindings.set(nil, for: .openSettings)
        let plan = HotkeyManager.plannedActionBindings(bindings: bindings, mainShortcut: nil)
        XCTAssertNil(plan[.copyLastTranscript])
        XCTAssertNil(plan[.openSettings])
        XCTAssertNotNil(plan[.pasteLastTranscript])
    }

    func testPlanLetsTheMainTriggerWin() {
        let main = binding([.control, .option], kVK_ANSI_V)
        let plan = HotkeyManager.plannedActionBindings(bindings: HotkeyBindings(), mainShortcut: main)
        XCTAssertNil(plan[.pasteLastTranscript])
        XCTAssertNotNil(plan[.toggleFloatingPill])
    }

    func testPlanComparesOnlyWhatCarbonMatches() {
        // The recorder reports .function on F-keys; Carbon ignores it, so
        // these are the same combo.
        let main = binding([.control], kVK_F6)
        var bindings = HotkeyBindings()
        bindings.set(binding([.control, .function], kVK_F6), for: .retranscribeLast)
        let plan = HotkeyManager.plannedActionBindings(bindings: bindings, mainShortcut: main)
        XCTAssertNil(plan[.retranscribeLast])
    }

    func testPlanKeepsOnlyTheFirstOfDuplicateActions() {
        var bindings = HotkeyBindings()
        bindings.set(HotkeyAction.pasteLastTranscript.defaultBinding, for: .copyLastTranscript)
        let plan = HotkeyManager.plannedActionBindings(bindings: bindings, mainShortcut: nil)
        XCTAssertNotNil(plan[.pasteLastTranscript])
        XCTAssertNil(plan[.copyLastTranscript])
    }

    func testMainComboOnlyForLiveKeyCombos() {
        let combo = ShortcutKeys(modifiers: command, keyCode: UInt16(kVK_ANSI_D), isTripleTap: false)
        XCTAssertEqual(
            HotkeyManager.mainCombo(shortcut: combo, activationMode: .hotkey),
            binding([.command], kVK_ANSI_D)
        )
        XCTAssertNil(HotkeyManager.mainCombo(shortcut: combo, activationMode: .pressToSpeak))
        XCTAssertNil(HotkeyManager.mainCombo(shortcut: .defaultTripleCmd, activationMode: .hotkey))
    }

    // MARK: - Menu key equivalents

    func testMenuEquivalentForSpecialKeys() {
        let f5 = HotkeyMenuEquivalent(binding: binding([.control, .function], kVK_F5))
        XCTAssertEqual(f5?.keyEquivalent, String(Character(UnicodeScalar(NSF5FunctionKey)!)))
        XCTAssertEqual(f5?.modifierMask, [.control])

        XCTAssertEqual(HotkeyMenuEquivalent(binding: binding([.command], kVK_Return))?.keyEquivalent, "\r")
        XCTAssertEqual(HotkeyMenuEquivalent(binding: binding([.option], kVK_Space))?.keyEquivalent, " ")
        XCTAssertEqual(
            HotkeyMenuEquivalent(binding: binding([.command], kVK_LeftArrow))?.keyEquivalent,
            String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        )
    }

    func testMenuEquivalentLettersAreLowercase() throws {
        // Depends on the current keyboard layout; every Latin layout maps
        // this key to a letter.
        guard let equivalent = HotkeyMenuEquivalent(binding: binding([.control, .option, .shift], kVK_ANSI_V)) else {
            throw XCTSkip("No keyboard layout data available")
        }
        XCTAssertEqual(equivalent.keyEquivalent, equivalent.keyEquivalent.lowercased())
        XCTAssertEqual(equivalent.modifierMask, [.control, .option, .shift])
    }
}
