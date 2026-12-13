import ApplicationServices
import Carbon.HIToolbox

/// Types on the user's behalf. Events are tagged so `KeyboardMonitor` doesn't record them as typing.
enum KeyInjector {
    nonisolated static let marker: Int64 = 0x4C53 // "LS"

    /// Posting blocks until the window server accepts the event, and the window server waits for our event tap, which
    /// runs on the main thread. Posting from the main thread could therefore deadlock and freeze all input, so events
    /// are posted on this queue instead.
    private nonisolated static let queue = DispatchQueue(label: "LiteSwitcher.KeyInjector")

    /// Deletes `count` characters before the cursor, replacing the current selection if there is one. `done` runs on
    /// the main thread after the events have been posted.
    static func delete(count: Int, then done: @escaping @MainActor () -> Void) {
        queue.async {
            for _ in 0..<count {
                postKey(CGKeyCode(kVK_Delete))
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
    }

    /// Types `text` at the cursor, replacing the current selection if there is one.
    static func type(_ text: String, then done: @escaping @MainActor () -> Void) {
        queue.async {
            for chunk in chunks(of: text) {
                postText(chunk)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done() } }
        }
    }

    /// Deletes `count` characters before the cursor, then types `text`.
    static func replace(deleting count: Int, with text: String, then done: @escaping @MainActor () -> Void) {
        delete(count: count) { type(text, then: done) }
    }

    /// Splits text into pieces one keyboard event can carry: an event holds at most a short run of UTF-16 units.
    /// Characters are never split, so a single character longer than `maxUTF16` stays whole.
    static func chunks(of text: String, maxUTF16: Int = 16) -> [String] {
        var result: [String] = []
        var chunk = ""
        for character in text {
            // The `isEmpty` check keeps a character that is longer than the limit from producing an empty chunk.
            if !chunk.isEmpty, chunk.utf16.count + character.utf16.count > maxUTF16 {
                result.append(chunk)
                chunk = ""
            }
            chunk.append(character)
        }
        if !chunk.isEmpty {
            result.append(chunk)
        }
        return result
    }

    /// Presses ⌘C so the frontmost app writes its selection to the pasteboard. The caller reads and restores the
    /// pasteboard; see `ClipboardSelection`.
    nonisolated static func copySelection() {
        postKey(CGKeyCode(kVK_ANSI_C), flags: [.maskCommand])
    }

    private nonisolated static func postText(_ text: String) {
        let units = Array(text.utf16)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: keyDown)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            post(event, flags: [])
        }
    }

    private nonisolated static func postKey(_ key: CGKeyCode, flags: CGEventFlags = []) {
        for keyDown in [true, false] {
            post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: keyDown), flags: flags)
        }
    }

    private nonisolated static func post(_ event: CGEvent?, flags: CGEventFlags) {
        guard let event else { return }
        // The shortcut's Control and Command may still be physically held; `flags` replaces them so the app sees only what we intend.
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cgSessionEventTap)
    }
}
