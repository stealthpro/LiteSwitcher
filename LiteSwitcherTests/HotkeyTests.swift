import AppKit
import Carbon.HIToolbox
import XCTest

final class HotkeyTests: XCTestCase {
    func testDefaultShortcutIsControlCommandWithoutAKey() {
        let hotkey = Hotkey.defaultShortcut
        XCTAssertNil(hotkey.keyCode)
        XCTAssertNil(hotkey.keyName)
        XCTAssertEqual(hotkey.flags, [.control, .command])
        XCTAssertEqual(hotkey.displayString, "⌃⌘")
    }

    func testDisplayStringListsModifiersInAFixedOrder() {
        let hotkey = Hotkey(keyCode: 40, keyName: "K", modifiers: NSEvent.ModifierFlags.shortcutModifiers.rawValue)
        XCTAssertEqual(hotkey.displayString, "⌃⌥⇧⌘K")
    }

    func testDisplayStringShowsOnlyTheKeyWhenThereAreNoModifiers() {
        let hotkey = Hotkey(keyCode: 0, keyName: "A", modifiers: 0)
        XCTAssertEqual(hotkey.displayString, "A")
    }

    func testDisplayStringFallsBackToModifiersWhenThereIsNoKeyName() {
        let hotkey = Hotkey(keyCode: 40, keyName: nil, modifiers: NSEvent.ModifierFlags([.option]).rawValue)
        XCTAssertEqual(hotkey.displayString, "⌥")
    }

    func testCodableRoundTripKeepsEveryField() throws {
        let hotkey = Hotkey(keyCode: 40, keyName: "K", modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue)
        let data = try JSONEncoder().encode(hotkey)
        XCTAssertEqual(try JSONDecoder().decode(Hotkey.self, from: data), hotkey)
    }

    func testCodableRoundTripOfTheModifierOnlyDefault() throws {
        let data = try JSONEncoder().encode(Hotkey.defaultShortcut)
        XCTAssertEqual(try JSONDecoder().decode(Hotkey.self, from: data), .defaultShortcut)
    }

    func testCGEventsKeepOnlyTheShortcutModifiers() {
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: []), [])
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: [.maskCommand]), [.command])
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: [.maskControl]), [.control])
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: [.maskAlternate]), [.option])
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: [.maskShift]), [.shift])
        XCTAssertEqual(
            NSEvent.ModifierFlags(cgFlags: [.maskCommand, .maskControl, .maskAlternate, .maskShift]),
            NSEvent.ModifierFlags.shortcutModifiers
        )
    }

    func testCGEventsDropCapsLockAndFunction() {
        XCTAssertEqual(NSEvent.ModifierFlags(cgFlags: [.maskCommand, .maskAlphaShift, .maskSecondaryFn]), [.command])
    }

    func testShortcutModifiersAreTheFourThatGetRecorded() {
        XCTAssertEqual(NSEvent.ModifierFlags.shortcutModifiers, [.command, .control, .option, .shift])
    }

    // MARK: - Shortcuts that must not be captured globally

    private func key(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) -> Hotkey {
        Hotkey(keyCode: UInt16(keyCode), keyName: nil, modifiers: flags.rawValue)
    }

    func testCommandShortcutsUsedByMenusAreRefused() {
        for keyCode in [kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_Q] {
            XCTAssertEqual(key(keyCode, [.command]).conflict, .menuShortcut)
        }
        XCTAssertEqual(key(kVK_ANSI_C, [.command, .shift]).conflict, .menuShortcut)
        XCTAssertEqual(key(kVK_Tab, [.command]).conflict, .menuShortcut)
        XCTAssertEqual(key(kVK_Space, [.command]).conflict, .menuShortcut)
    }

    func testShortcutsThatWouldTypeCharactersAreRefused() {
        for flags: NSEvent.ModifierFlags in [[], [.shift], [.option], [.option, .shift]] {
            XCTAssertEqual(key(kVK_ANSI_S, flags).conflict, .typesCharacters, "\(flags)")
        }
    }

    func testShortcutsUsedByMacOSAreRefused() {
        XCTAssertEqual(key(kVK_Space, [.control]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_Space, [.control, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_F, [.control, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_Q, [.control, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_Escape, [.command, .option]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_RightArrow, [.control]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_3, [.shift, .control, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_5, [.shift, .control, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_D, [.option, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_8, [.option, .command]).conflict, .systemShortcut)
        XCTAssertEqual(key(kVK_ANSI_Equal, [.option, .command]).conflict, .systemShortcut)
    }

    func testModifierOnlyAndCombinedShortcutsCanBeUsed() {
        XCTAssertNil(Hotkey.defaultShortcut.conflict)
        XCTAssertNil(key(kVK_ANSI_K, [.control, .command]).conflict)
        XCTAssertNil(key(kVK_ANSI_K, [.control, .option]).conflict)
        XCTAssertNil(key(kVK_ANSI_K, [.command, .option]).conflict)
        XCTAssertNil(key(kVK_ANSI_K, [.control]).conflict)
    }
}
