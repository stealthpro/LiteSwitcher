import AppKit
import Carbon.HIToolbox
import XCTest

@MainActor
final class AppSettingsTests: XCTestCase {
    /// A throwaway preferences domain, so the tests never touch the user's own settings.
    private struct TempDefaults {
        let name = "com.av85.LiteSwitcherTests." + UUID().uuidString
        let defaults: UserDefaults

        init() {
            defaults = UserDefaults(suiteName: name)!
            defaults.removePersistentDomain(forName: name)
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: name)
        }
    }

    private let hotkeyKey = "switchHotkey"

    private func keyDown(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    private func flagsChanged(_ modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 0
        )!
    }

    private func startRecording(_ settings: AppSettings) {
        _ = NSApplication.shared
        settings.beginRecordingHotkey()
        XCTAssertTrue(settings.isRecordingHotkey)
    }

    // MARK: - Stored shortcut

    func testUsesTheDefaultShortcutWhenNothingIsSaved() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        XCTAssertEqual(AppSettings(defaults: temp.defaults).hotkey, .defaultShortcut)
    }

    func testRestoresASavedShortcut() throws {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let saved = Hotkey(keyCode: 40, keyName: "K", modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue)
        temp.defaults.set(try JSONEncoder().encode(saved), forKey: hotkeyKey)

        let settings = AppSettings(defaults: temp.defaults)
        XCTAssertEqual(settings.hotkey, saved)
        XCTAssertNil(settings.hotkeyNotice)
    }

    func testFallsBackToTheDefaultWhenTheSavedDataIsCorrupt() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        temp.defaults.set(Data("not json".utf8), forKey: hotkeyKey)

        XCTAssertEqual(AppSettings(defaults: temp.defaults).hotkey, .defaultShortcut)
    }

    func testChangingTheShortcutPersistsIt() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        let changed = Hotkey(
            keyCode: 1,
            keyName: "S",
            modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue
        )

        settings.hotkey = changed

        XCTAssertEqual(AppSettings(defaults: temp.defaults).hotkey, changed)
    }

    // MARK: - Selection fallback

    func testReadingSelectionsWithTheClipboardIsOnByDefault() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        XCTAssertTrue(AppSettings(defaults: temp.defaults).readSelectionViaClipboard)
    }

    func testTurningTheClipboardFallbackOffPersistsIt() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)

        settings.readSelectionViaClipboard = false

        XCTAssertFalse(AppSettings(defaults: temp.defaults).readSelectionViaClipboard)
        XCTAssertEqual(temp.defaults.object(forKey: "readSelectionViaClipboard") as? Bool, false)
    }

    // MARK: - Updates

    func testAutomaticUpdateChecksAreOnByDefault() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        XCTAssertTrue(settings.automaticallyChecksForUpdates)
        XCTAssertNil(settings.lastUpdateCheck)
    }

    func testTurningAutomaticUpdateChecksOffPersistsIt() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)

        settings.automaticallyChecksForUpdates = false

        XCTAssertFalse(AppSettings(defaults: temp.defaults).automaticallyChecksForUpdates)
    }

    // MARK: - Diagnostics

    func testDebugLoggingIsOffByDefault() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        XCTAssertFalse(AppSettings(defaults: temp.defaults).debugLogging)
    }

    func testTurningDebugLoggingOnPersistsIt() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)

        settings.debugLogging = true

        XCTAssertTrue(AppSettings(defaults: temp.defaults).debugLogging)
        XCTAssertEqual(temp.defaults.object(forKey: "debugLog") as? Bool, true)
    }

    func testTheLastUpdateCheckIsRemembered() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        let checked = Date(timeIntervalSince1970: 1_800_000_000)

        settings.lastUpdateCheck = checked

        XCTAssertEqual(AppSettings(defaults: temp.defaults).lastUpdateCheck, checked)

        settings.lastUpdateCheck = nil
        XCTAssertNil(AppSettings(defaults: temp.defaults).lastUpdateCheck)
    }

    // MARK: - Recording

    func testRecordsAKeyCombinationAndStopsRecording() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        XCTAssertNil(settings.record(keyDown(40, "k", modifiers: [.command, .control])))

        XCTAssertEqual(settings.hotkey.keyCode, 40)
        XCTAssertEqual(settings.hotkey.keyName, "K")
        XCTAssertEqual(settings.hotkey.flags, [.command, .control])
        XCTAssertFalse(settings.isRecordingHotkey)
    }

    func testRecordedKeyNameIsUppercased() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(keyDown(1, "s", modifiers: [.control, .option]))

        XCTAssertEqual(settings.hotkey.keyName, "S")
        XCTAssertEqual(settings.hotkey.displayString, "⌃⌥S")
    }

    func testEscapeCancelsRecordingWithoutChangingTheShortcut() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        XCTAssertNil(settings.record(keyDown(UInt16(kVK_Escape), "\u{1B}", modifiers: [])))

        XCTAssertFalse(settings.isRecordingHotkey)
        XCTAssertEqual(settings.hotkey, .defaultShortcut)
    }

    func testAKeyWithoutCommandControlOrOptionIsRejected() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        XCTAssertNil(settings.record(keyDown(0, "a", modifiers: [])))

        XCTAssertTrue(settings.isRecordingHotkey, "recording continues so the user can try again")
        XCTAssertEqual(settings.hotkey, .defaultShortcut)
    }

    func testASingleModifierIsNotEnoughForAModifierOnlyShortcut() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(flagsChanged([.control]))
        _ = settings.record(flagsChanged([]))

        XCTAssertEqual(settings.hotkey, .defaultShortcut)
        XCTAssertTrue(settings.isRecordingHotkey)
    }

    func testTwoModifiersAreRecordedOnRelease() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(flagsChanged([.control]))
        _ = settings.record(flagsChanged([.control, .command]))
        _ = settings.record(flagsChanged([]))

        XCTAssertNil(settings.hotkey.keyCode)
        XCTAssertNil(settings.hotkey.keyName)
        XCTAssertEqual(settings.hotkey.flags, [.control, .command])
        XCTAssertFalse(settings.isRecordingHotkey)
    }

    /// A modifier that was released before another was pressed was never held together with it, so it must not end
    /// up in the shortcut.
    func testModifiersThatWereNeverHeldTogetherAreNotAShortcut() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(flagsChanged([.control]))
        _ = settings.record(flagsChanged([.control, .command]))
        _ = settings.record(flagsChanged([.command]))
        _ = settings.record(flagsChanged([.command, .option]))
        _ = settings.record(flagsChanged([.option]))
        _ = settings.record(flagsChanged([]))

        XCTAssertEqual(settings.hotkey, .defaultShortcut)
        XCTAssertTrue(settings.isRecordingHotkey, "the user can still record a real combination")
    }

    func testCancellingWithoutAKeyLeavesTheShortcutAlone() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        settings.cancelRecordingHotkey()

        XCTAssertFalse(settings.isRecordingHotkey)
        XCTAssertEqual(settings.hotkey, .defaultShortcut)
    }

    // MARK: - Refusing dangerous shortcuts

    private let commandC = Hotkey(
        keyCode: UInt16(kVK_ANSI_C),
        keyName: "C",
        modifiers: NSEvent.ModifierFlags([.command]).rawValue
    )

    func testARefusedShortcutDoesNotReplaceTheSavedOneAndRecordingContinues() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(keyDown(UInt16(kVK_ANSI_C), "c", modifiers: [.command]))

        XCTAssertEqual(settings.hotkey, .defaultShortcut)
        XCTAssertTrue(settings.isRecordingHotkey, "the user can try another combination")
        XCTAssertEqual(settings.hotkeyNotice, .rejected(commandC, .menuShortcut))

        _ = settings.record(keyDown(40, "k", modifiers: [.command, .control]))

        XCTAssertEqual(settings.hotkey.keyCode, 40)
        XCTAssertFalse(settings.isRecordingHotkey)
        XCTAssertNil(settings.hotkeyNotice, "a valid recording clears the warning")
    }

    func testAnOptionOnlyShortcutIsRefusedBecauseItTypesCharacters() {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        let settings = AppSettings(defaults: temp.defaults)
        startRecording(settings)

        _ = settings.record(keyDown(UInt16(kVK_ANSI_S), "s", modifiers: [.option]))

        let refused = Hotkey(
            keyCode: UInt16(kVK_ANSI_S),
            keyName: "S",
            modifiers: NSEvent.ModifierFlags([.option]).rawValue
        )
        XCTAssertEqual(settings.hotkey, .defaultShortcut)
        XCTAssertEqual(settings.hotkeyNotice, .rejected(refused, .typesCharacters))
    }

    func testASavedDangerousShortcutIsResetToTheDefault() throws {
        let temp = TempDefaults()
        defer { temp.cleanUp() }
        temp.defaults.set(try JSONEncoder().encode(commandC), forKey: hotkeyKey)

        let settings = AppSettings(defaults: temp.defaults)

        XCTAssertEqual(settings.hotkey, .defaultShortcut)
        XCTAssertEqual(settings.hotkeyNotice, .reset(commandC, .menuShortcut))
        XCTAssertNil(temp.defaults.data(forKey: hotkeyKey), "the refused value is not loaded again")
    }
}
