import AppKit
import Carbon.HIToolbox

/// Watches every key press and mouse click system-wide. It remembers the word being typed so it can be
/// converted later, and calls `onHotkey` when the switch shortcut is pressed.
@MainActor
final class KeyboardMonitor {
    var hotkey: Hotkey
    /// Ignores the shortcut while it is being re-recorded in Settings.
    var isSuspended = false
    /// Text typed since the last click or navigation key, as it appears on screen.
    var typedWord = ""
    /// True right after a conversion, when `typedWord` holds the converted text rather than typing.
    private var typedWordIsConverted = false
    /// True when the last thing the user did probably selected text: a drag, a double or triple click, Shift with a
    /// caret key or with a click, or Select All. The selection itself cannot be read in every app, and the fallback
    /// for those presses ⌘C, which in some editors copies the current line when nothing is selected. Keeping track of
    /// the gesture keeps that fallback off a bare cursor.
    private(set) var selectionLikely = false
    /// Bumped for every key press or click the user makes. Work that a press starts asynchronously compares it
    /// before touching the text: a key or click in the meantime means the press is no longer about what is on screen.
    private(set) var inputGeneration = 0
    var onHotkey: (() -> Void)?
    /// The app delegates this to the debug log; tests leave the default no-op so they never write the user's log.
    var diagnosticLog: (() -> String) -> Void = { _ in }
    /// Whether a password field has secure input on. A closure so tests can state the answer themselves.
    var isSecureInputEnabled: () -> Bool = { IsSecureEventInputEnabled() }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var modifierComboHeld = false
    private var modifierComboUsedByKey = false
    /// Extra modifiers that were already down when the shortcut was armed.
    private var modifierComboExtras: NSEvent.ModifierFlags = []

    init(hotkey: Hotkey) {
        self.hotkey = hotkey
    }

    /// Returns false if the system refused the event tap, which means permissions are missing.
    func start() -> Bool {
        let events: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<KeyboardMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated { monitor.handle(type, event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Returns the event to pass on, or nil to swallow it. Internal so tests can drive it without a real tap.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout:
            diagnosticLog { "event tap disabled by timeout; re-enabling" }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }

        case .tapDisabledByUserInput:
            diagnosticLog { "event tap disabled by user input; re-enabling if trusted" }
            // Taps are disabled this way when permission is revoked. Re-enabling a revoked tap repeats the cycle and stalls input.
            if AXIsProcessTrusted(), let tap { CGEvent.tapEnable(tap: tap, enable: true) }

        case .keyDown where event.getIntegerValueField(.eventSourceUserData) != KeyInjector.marker:
            // A held key repeats keyDown; only the first one counts, so the shortcut does not fire again and again.
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let modifiers = NSEvent.ModifierFlags(cgFlags: event.flags)
            if !isRepeat, modifierComboHeld { modifierComboUsedByKey = true }
            if !isSuspended, let key = hotkey.keyCode, key == keyCode, modifiers == hotkey.flags {
                if !isRepeat { fireHotkey() }
                return nil // swallow the shortcut, repeats included, so the app underneath doesn't receive it
            }
            trackTyping(keyCode: keyCode, modifiers: modifiers, event: event)

        case .flagsChanged:
            let held = NSEvent.ModifierFlags(cgFlags: event.flags)
            if hotkey.keyCode == nil, !held.isDisjoint(with: hotkey.flags) || modifierComboHeld {
                diagnosticLog {
                    "flags held=\(held.rawValue) target=\(hotkey.flags.rawValue) comboHeld=\(modifierComboHeld)"
                }
            }
            if hotkey.keyCode == nil, updateModifierCombo(held) {
                fireHotkey()
            }

        case .leftMouseDown:
            inputGeneration += 1
            // The click may have moved the cursor, so the remembered word is no longer before it.
            typedWord = ""
            // A second or third click selects a word or a paragraph, and Shift-click extends the selection.
            let clicks = event.getIntegerValueField(.mouseEventClickState)
            selectionLikely = clicks >= 2 || event.flags.contains(.maskShift)

        case .leftMouseDragged:
            inputGeneration += 1
            // Dragging over text selects it. The tap never sees the drag itself, only that it happened.
            selectionLikely = true

        case .rightMouseDown, .otherMouseDown:
            inputGeneration += 1
            // A right click opens a menu without moving the caret, so it leaves a selection alone.
            typedWord = ""

        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    /// Modifier-only shortcuts fire when the first of their keys is released, as long as no other key was pressed
    /// or extra modifier added while holding them. A modifier that was already down when the shortcut was pressed does
    /// not stop it. Returns true when the shortcut has just completed. Internal so tests can drive it directly.
    func updateModifierCombo(_ held: NSEvent.ModifierFlags) -> Bool {
        let target = hotkey.flags
        guard !target.isEmpty else { return false }
        let extras = held.subtracting(target)
        let targetsHeld = held.intersection(target)

        if modifierComboHeld {
            if targetsHeld == target {
                // An extra modifier pressed after the shortcut was armed cancels it; one that was already held does not.
                if !extras.isSubset(of: modifierComboExtras) {
                    if !modifierComboUsedByKey {
                        diagnosticLog { "modifier combo cancelled by a new modifier" }
                    }
                    modifierComboUsedByKey = true
                }
                // Forget extras that were released, so pressing one again counts as a new one.
                modifierComboExtras = extras
            } else {
                modifierComboHeld = false
                modifierComboExtras = []
                let fire = !modifierComboUsedByKey && !isSuspended
                if !fire {
                    diagnosticLog {
                        "modifier combo suppressed: usedByKey=\(modifierComboUsedByKey) suspended=\(isSuspended)"
                    }
                }
                return fire
            }
        } else if targetsHeld == target {
            modifierComboHeld = true
            modifierComboUsedByKey = false
            modifierComboExtras = extras
            diagnosticLog { "modifier combo armed, extras=\(extras.rawValue)" }
        }
        return false
    }

    /// The word a press converts: the last word typed, plus any spaces after it.
    var lastWord: String { TypedText.word(in: typedWord) }

    /// Remembers converted text, so pressing the shortcut again right away converts it back.
    func rememberConversion(_ converted: String) {
        typedWord = converted
        typedWordIsConverted = true
    }

    /// Whether the last gesture probably selected text. Reading it clears the flag, so one gesture justifies one press;
    /// a read that finds nothing can put it back so a retry may use the clipboard fallback.
    func takeSelectionLikely() -> Bool {
        defer { selectionLikely = false }
        return selectionLikely
    }

    /// Puts the selection gesture back after a read found nothing. The caller checks that no input has arrived since
    /// the press; the next click or key clears the flag as usual.
    func restoreSelectionLikely() {
        selectionLikely = true
    }

    /// Clears the remembered text after focus moves somewhere the event tap cannot see, such as another application,
    /// another space, or sleep. Work a press started before the move compares `inputGeneration` and is abandoned.
    func resetContext() {
        typedWord = ""
        typedWordIsConverted = false
        selectionLikely = false
        inputGeneration += 1
    }

    private func fireHotkey() {
        // Run after the event callback returns, so the tap never waits on the work below.
        DispatchQueue.main.async { [weak self] in
            self?.onHotkey?()
        }
    }

    private func trackTyping(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, event: CGEvent) {
        trackTyping(keyCode: keyCode, modifiers: modifiers, text: event.unicodeString)
    }

    /// Internal so tests can feed text without building a `CGEvent`. The text is an autoclosure because reading it
    /// copies the event's characters, which is wasted for the keys that only move the cursor or delete.
    func trackTyping(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, text: @autoclosure () -> String) {
        inputGeneration += 1
        // Keys pressed while the shortcut is being recorded belong to Settings, not to the text the user is typing.
        if isSuspended {
            typedWord = ""
            selectionLikely = false
            return
        }
        // Select All is the one shortcut that creates a selection instead of ending one.
        if modifiers.contains(.command), Int(keyCode) == kVK_ANSI_A {
            typedWord = ""
            selectionLikely = true
            return
        }
        // Command+Shift with a caret key selects to a line or document boundary, just as Shift with one extends a
        // selection. Treating it as a shortcut would throw away the one gesture that lets the fallback copy.
        if modifiers.contains(.command), modifiers.contains(.shift), Self.caretKeyCodes.contains(Int(keyCode)) {
            typedWord = ""
            selectionLikely = true
            return
        }
        // Shortcuts and secure input (passwords) are never remembered.
        if !modifiers.isDisjoint(with: [.command, .control]) || isSecureInputEnabled() {
            typedWord = ""
            selectionLikely = false
            return
        }
        switch Int(keyCode) {
        case kVK_Delete:
            if !typedWord.isEmpty { typedWord.removeLast() }
            selectionLikely = false
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            typedWord = ""
            // Shift with a caret key extends the selection; without it the caret only moves and nothing is selected.
            selectionLikely = modifiers.contains(.shift)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab, kVK_Escape, kVK_ForwardDelete:
            typedWord = ""
            selectionLikely = false
        default:
            let typed = text()
            guard !typed.isEmpty else { return } // dead keys produce nothing until the next key
            // Spaces stay in the text so `lastWord` can keep the spaces after a word; control characters (such as Return) end the text.
            if typed.unicodeScalars.contains(where: { $0.value < 0x20 }) {
                typedWord = ""
                selectionLikely = false
            } else {
                // Typing after a conversion starts a new phrase, so the converted text is left out of it.
                if typedWordIsConverted { typedWord = "" }
                typedWordIsConverted = false
                typedWord += typed
                selectionLikely = false
                // Keep the buffer bounded without copying it on every key press.
                if typedWord.count > 1000 { typedWord = String(typedWord.suffix(1000)) }
            }
        }
    }

    private static let caretKeyCodes: Set<Int> = [
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
    ]
}

private extension CGEvent {
    /// The text this key press produces with the current layout and modifiers.
    var unicodeString: String {
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        keyboardGetUnicodeString(maxStringLength: characters.count, actualStringLength: &length, unicodeString: &characters)
        return String(utf16CodeUnits: characters, count: length)
    }
}
