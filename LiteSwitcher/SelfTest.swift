import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import Foundation

/// The integration test run with `--self-test`: it types through the real event tap, presses a test shortcut in a text
/// view, and checks the converted text and the selected input source. It exits with 0 on success.
@MainActor
final class SelfTestController {
    static let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/LiteSwitcher-selftest.log")

    private nonisolated static let testKeyCode = UInt16(kVK_ANSI_K)
    private nonisolated static let testFlags: NSEvent.ModifierFlags = [.control, .command, .option]

    private let monitor: KeyboardMonitor
    private let originalHotkey: Hotkey
    private let initialLayout: KeyboardLayout?
    private var window: NSWindow?
    private var textView: NSTextView?
    private var results: [String] = []
    private var failures = 0

    init(monitor: KeyboardMonitor) {
        self.monitor = monitor
        originalHotkey = monitor.hotkey
        initialLayout = KeyboardLayout.current()
    }

    /// Reports a problem that stops the self-test before it can show a window, then exits with a failure status.
    static func failBeforeRunning(_ message: String) -> Never {
        let report = "LiteSwitcher self-test: FAIL\n\(message)\n"
        try? FileHandle.standardError.write(contentsOf: Data(report.utf8))
        try? report.write(to: logURL, atomically: true, encoding: .utf8)
        exit(1)
    }

    func start() {
        setUpWindow()
        monitor.hotkey = Hotkey(
            keyCode: Self.testKeyCode,
            keyName: "K",
            modifiers: Self.testFlags.rawValue
        )
        Task { await run() }
    }

    private func setUpWindow() {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 460, height: 180))
        textView.isEditable = true
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.importsGraphics = false
        textView.font = NSFont.systemFont(ofSize: 16)
        textView.textContainerInset = NSSize(width: 8, height: 8)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LiteSwitcher Self-Test"
        window.contentView = textView
        window.isReleasedWhenClosed = false
        window.center()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        NSApp.activate()

        self.textView = textView
        self.window = window
    }

    private func run() async {
        await pause(0.4)
        let becameFrontmost = await waitUntilFrontmost(timeout: 5)
        guard becameFrontmost else {
            finish(with: "The test window did not become frontmost. Run the self-test from Terminal and click the test window if it does not come to the front.")
            return
        }
        guard let abc = KeyboardLayout.available().first(where: { $0.id == "com.apple.keylayout.ABC" }) else {
            finish(with: "The ABC keyboard layout is not enabled.")
            return
        }
        let candidates = KeyboardLayout.following(abc)
        guard let typedTarget = KeyboardLayout.target(among: candidates, converting: "ghbdtn", using: { layout in
            LayoutConverter(from: abc, to: layout)
        }), let selectionTarget = candidates.first else {
            finish(with: "At least one more keyboard layout is needed.")
            return
        }
        let expected = LayoutConverter(from: abc, to: typedTarget).convert("ghbdtn")
        guard expected != "ghbdtn" else {
            finish(with: "No enabled layout converts 'ghbdtn'.")
            return
        }
        let changingKeys = Self.changingKeys(from: abc, to: typedTarget)
        guard !changingKeys.isEmpty else {
            finish(with: "The target layout has no letter key that differs from ABC.")
            return
        }
        let expectedSelection = LayoutConverter(from: abc, to: selectionTarget).convert("ghbdtn hello")

        guard await select(abc) else {
            finish(with: "The ABC layout could not be selected.")
            return
        }
        await pause(0.2)

        _ = await testTypedWord(
            abc: abc,
            target: typedTarget,
            expected: expected,
            changingKeys: changingKeys
        )
        await pause(0.25)
        _ = await testSelection(abc: abc, target: selectionTarget, expected: expectedSelection)
        finish(with: nil)
    }

    private func testTypedWord(
        abc: KeyboardLayout,
        target: KeyboardLayout,
        expected: String,
        changingKeys: [(keyCode: UInt16, character: String)]
    ) async -> Bool {
        guard await focusForTest("typing") else { return false }
        let startedInABC = KeyboardLayout.current()?.id == abc.id
        record("The typing test starts in ABC", startedInABC)
        guard startedInABC else { return false }
        monitor.resetContext()
        textView?.string = ""
        await pause(0.05)

        await postTypedText("ghbdtn")
        let typed = await waitForText("ghbdtn", timeout: 2)
        record("Typing reaches the text view", typed)
        guard typed else { return false }

        await pressTestHotkey()
        let converted = await waitForText(expected, timeout: 3)
        record("The typed word becomes \(expected)", converted)
        let switched = await waitForLayout(target.id, timeout: 1)
        record("The layout switches to \(target.id)", switched)
        guard converted, switched else { return false }

        let appended = changingKeys.map(\.character).joined()
        for key in changingKeys {
            await postPhysicalKey(key.keyCode)
        }
        let inNewLayout = await waitForText(expected + appended, timeout: 1.5)
        record("The next keys use the new layout", inNewLayout)
        return inNewLayout
    }

    private func testSelection(abc: KeyboardLayout, target: KeyboardLayout, expected: String) async -> Bool {
        guard await select(abc) else {
            record("The ABC layout could be selected for the selection test", false)
            return false
        }
        guard await focusForTest("selection") else { return false }
        monitor.resetContext()

        let original = "ghbdtn hello"
        textView?.string = original
        window?.makeFirstResponder(textView)
        textView?.setSelectedRange(NSRange(location: 0, length: (original as NSString).length))
        await pause(0.1)

        await pressTestHotkey()
        let converted = await waitForText(expected, timeout: 3)
        record("The selected text becomes \(expected)", converted)
        let switched = await waitForLayout(target.id, timeout: 1)
        record("The layout switches to \(target.id)", switched)
        let cleared = textView?.selectedRange().length == 0
        record("The selection is cleared", cleared)
        return converted && switched && cleared
    }

    private func focusForTest(_ name: String) async -> Bool {
        focusTextView()
        await pause(0.15)
        let frontmost = await waitUntilFrontmost(timeout: 1)
        record("The test window is frontmost for \(name)", frontmost)
        return frontmost
    }

    private func waitUntilFrontmost(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isOurAppFrontmost { return true }
            focusTextView()
            await pause(0.1)
        }
        return isOurAppFrontmost
    }

    private var isOurAppFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private func focusTextView() {
        NSApp.activate()
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textView)
    }

    private func select(_ layout: KeyboardLayout) async -> Bool {
        guard layout.select() else { return false }
        return await waitForLayout(layout.id, timeout: 1)
    }

    private func waitForLayout(_ id: String, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if KeyboardLayout.current()?.id == id { return true }
            await pause(0.02)
        }
        return KeyboardLayout.current()?.id == id
    }

    private func waitForText(_ expected: String, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if textView?.string == expected { return true }
            await pause(0.03)
        }
        return textView?.string == expected
    }

    private func postTypedText(_ text: String) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                for character in text {
                    Self.postUnicode(String(character))
                }
                continuation.resume()
            }
        }
    }

    private func pressTestHotkey() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                Self.postKey(Self.testKeyCode, flags: [.maskControl, .maskCommand, .maskAlternate])
                continuation.resume()
            }
        }
    }

    private func postPhysicalKey(_ keyCode: UInt16) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                Self.postKey(keyCode, flags: [])
                continuation.resume()
            }
        }
    }

    private nonisolated static func postUnicode(_ text: String) {
        let units = Array(text.utf16)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: keyDown)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event?.flags = []
            event?.post(tap: .cgSessionEventTap)
        }
    }

    private nonisolated static func postKey(_ keyCode: UInt16, flags: CGEventFlags) {
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown)
            event?.flags = flags
            event?.post(tap: .cgSessionEventTap)
        }
    }

    private static func changingKeys(
        from source: KeyboardLayout,
        to target: KeyboardLayout
    ) -> [(keyCode: UInt16, character: String)] {
        var result: [(keyCode: UInt16, character: String)] = []
        for keyCode in UInt16(0)..<UInt16(32) {
            guard let sourceText = source.character(keyCode: keyCode, modifiers: 0),
                  let targetText = target.character(keyCode: keyCode, modifiers: 0),
                  sourceText.count == 1, targetText.count == 1,
                  let sourceCharacter = sourceText.first, let targetCharacter = targetText.first,
                  sourceCharacter.isLetter, targetCharacter.isLetter,
                  sourceCharacter != targetCharacter else { continue }
            result.append((keyCode, targetText))
            if result.count == 2 { break }
        }
        return result
    }

    private func record(_ name: String, _ passed: Bool) {
        if passed {
            results.append("PASS \(name)")
        } else {
            failures += 1
            results.append("FAIL \(name)")
        }
    }

    private func finish(with error: String?) {
        if let error {
            failures += 1
            results.append("FAIL \(error)")
        }

        monitor.hotkey = originalHotkey
        if let initialLayout, !initialLayout.select() {
            failures += 1
            results.append("FAIL restoring the original keyboard layout")
        }

        window?.orderOut(nil)
        let header = "LiteSwitcher self-test: \(failures == 0 ? "PASS" : "FAIL")"
        let report = ([header] + results).joined(separator: "\n") + "\n"
        try? FileHandle.standardOutput.write(contentsOf: Data(report.utf8))
        try? report.write(to: Self.logURL, atomically: true, encoding: .utf8)
        exit(failures == 0 ? 0 : 1)
    }

    private func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
