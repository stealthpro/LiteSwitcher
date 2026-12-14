import AppKit
import ApplicationServices

/// The text a press converts when nothing is selected, and the check that keeps it in step with the field.
///
/// `KeyboardMonitor` remembers the characters of every key press, and a press converts the last word of that buffer.
/// The buffer can drift from what the field holds: an app that was busy drops a key it never inserted, or the tap
/// misses one that the app did insert. The word is then converted with one character too many or too few, which is
/// how the first letter of a word ends up left in the other layout, or a converted letter appears in front of it.
/// When the field reports where its caret is and what is in front of it, the field wins over the buffer.
enum TypedText {
    /// The last word of `text`, plus the spaces after it: the part of a buffer a press converts.
    nonisolated static func word(in text: String) -> String {
        guard let end = text.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        let start = text[..<end].lastIndex(where: { $0.isWhitespace }).map { text.index(after: $0) } ?? text.startIndex
        return String(text[start...])
    }

    /// The word a press converts: the one on screen when it and the buffer differ only in characters in front of the
    /// word, otherwise the buffer's. A difference anywhere else means the field is showing other text — it is not the
    /// field the user typed in — and the buffer stays in charge.
    nonisolated static func reconcile(buffer: String, onScreen: String?) -> String {
        guard let onScreen, !onScreen.isEmpty, !buffer.isEmpty else { return buffer }
        guard onScreen != buffer else { return buffer }
        let typed = trimmedEnd(buffer)
        let shown = trimmedEnd(onScreen)
        guard !typed.isEmpty, !shown.isEmpty else { return buffer }
        if shown == typed {
            // Only the spaces after the word differ. Whichever side has more of them has seen more typing: a field
            // that is ahead by a space means the tap missed that key, while the buffer is ahead when the field has
            // not yet caught up. Either way the longer one is the one that was typed.
            return onScreen.count > buffer.count ? onScreen : buffer
        }
        // The sides missed different characters of the same word, or the field has characters the buffer missed.
        // A field lagging behind the app can only be missing characters at the end, never showing extra ones. A
        // difference of more than a couple of characters is more likely another word than a key the tap missed.
        if shown.hasSuffix(typed) || typed.hasSuffix(shown) { return onScreen }
        if shown.hasPrefix(typed), shown.count - typed.count <= 2 { return onScreen }
        if typed.count >= 2, isSubsequence(typed, of: shown), shown.count - typed.count <= 2 { return onScreen }
        // The field is missing characters at the end: the buffer may just be ahead of a lagging read, so the buffer
        // stays in charge. Characters missing anywhere else mean the app dropped a key, and the field is the word.
        if typed.hasPrefix(shown) { return buffer }
        if shown.count >= 2, isSubsequence(shown, of: typed), typed.count - shown.count <= 2 { return onScreen }
        return buffer
    }

    /// How many characters a deletion left in front of the caret, given where the caret was expected to end up. A
    /// posted key press is occasionally dropped, and the characters it was meant to remove stay where they were.
    /// `count` is in UTF-16 units, the unit the caret is reported in.
    nonisolated static func leftovers(caret: Int, expected: Int, of count: Int) -> Int {
        min(max(0, caret - expected), count)
    }

    /// How many characters of `word` a dropped key press can have left in front of the caret.
    ///
    /// The caret on its own is not enough: an app that reports it late, before it has handled the deletes, shows the
    /// caret where the word still ends, and an app that reports the caret *and* the text late shows the word still
    /// there. Deleting that many then eats the text in front of the word — the word before it, and the space
    /// between them — which is what a press that leaves the first word of a phrase half erased looks like. The
    /// characters in front of the caret give that away: what a delete leaves behind is always made of the word's own
    /// characters, so a tail that holds anything else is not a leftover of this word, however far back the caret is.
    /// Returns the number of characters to delete, since a Delete key removes one character wherever its bytes are.
    nonisolated static func leftoverCount(of word: String, in text: String, caret: Int, expected: Int) -> Int {
        let units = leftovers(caret: caret, expected: expected, of: word.utf16.count)
        guard units > 0, text.utf16.count >= units else { return 0 }
        let suffix = text.utf16.suffix(units)
        // A suffix that starts with the second half of a surrogate pair is not a character; don't delete from it.
        guard let first = suffix.first, let last = suffix.last,
              !(0xDC00...0xDFFF).contains(first), !(0xD800...0xDBFF).contains(last) else { return 0 }
        let remaining = String(decoding: suffix, as: UTF16.self)
        // Deletes are taken from the end, so what a dropped delete leaves is a prefix of the word. Requiring that,
        // rather than just characters the word contains, keeps a stale reading of an earlier word from counting.
        guard word.hasPrefix(remaining) else { return 0 }
        return remaining.count
    }

    /// Drops the spaces after the word. Both sides carry the same ones in the case above, and comparing without them
    /// keeps a trailing space that only one of the two has counted from looking like a difference in the letters.
    private nonisolated static func trimmedEnd(_ word: String) -> String {
        guard let end = word.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(word[...end])
    }

    /// Whether `shorter` is contained, in order, in `longer`. Used to tell a word the app dropped a middle character
    /// from (or that the tap missed) from a different word entirely.
    private nonisolated static func isSubsequence(_ shorter: String, of longer: String) -> Bool {
        var remaining = longer[...]
        for character in shorter {
            guard let found = remaining.firstIndex(of: character) else { return false }
            remaining = remaining[remaining.index(after: found)...]
        }
        return !shorter.isEmpty
    }
}

/// What to do about a look at the field after the deletes were posted.
enum DeletionCheck {
    enum Step: Equatable {
        case done
        case wait
        case delete(Int)
    }

    /// `initial` is the field reading the deletion was planned from and `last` the previous look.
    ///
    /// A reading that still equals `initial` is either stale or comes from an app that has not handled the deletes
    /// yet. It never justifies more deletes: its characters may be the whole word rather than a remainder of it, and
    /// the text in front of the word is not the word's at all.
    nonisolated static func step(
        reading: TypedTextReader.FieldWord?,
        initial: TypedTextReader.FieldWord,
        last: TypedTextReader.FieldWord?,
        word: String,
        expected: Int,
        repairs: Int
    ) -> Step {
        guard let reading else { return .done }
        let left = TypedText.leftoverCount(of: word, in: reading.before, caret: reading.caret, expected: expected)
        guard left > 0 else { return .done }
        guard reading != initial else { return .wait }
        guard reading != last else { return repairs < 2 ? .delete(left) : .done }
        return .wait
    }
}

/// Asks Accessibility for the word in front of the caret.
///
/// The read happens off the main thread and with a short timeout: it is an extra step in front of a conversion, so an
/// app that doesn't answer must not hold the press up for long. Apps that don't report a caret or their text (Zed's
/// editor, Chromium's rich editors) answer with nothing and the buffer is used as before.
enum TypedTextReader {
    /// How much text in front of the caret is read. The typing buffer holds at most 1000 characters, so this covers
    /// the whole word even when every character takes a surrogate pair; reading more than a word is still cheap.
    nonisolated static let window = 4096
    /// Seconds to wait for the app, well under the second the selection read allows: this read delays the very
    /// conversion it is there to correct.
    nonisolated static let messagingTimeout: Float = 0.05

    /// The word in front of the caret, where the caret is (in UTF-16 units of the element's text), and the text the
    /// word was taken from. The text is what tells a caret that is being read late from one that stopped short.
    nonisolated struct FieldWord: Equatable {
        let word: String
        let caret: Int
        let before: String
    }

    /// Reads the word in front of the caret, calling back on the main thread with nil when the app doesn't report it.
    static func wordBeforeCaret(completion: @escaping @MainActor (FieldWord?) -> Void) {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let word = read(fromApplication: pid)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(word) }
            }
        }
    }

    private nonisolated static func read(fromApplication pid: pid_t?) -> FieldWord? {
        guard let element = SelectionReader.focusedElement(fromApplication: pid, timeout: messagingTimeout),
              let caret = caretLocation(of: element),
              let text = text(before: caret, of: element) else { return nil }
        return FieldWord(word: TypedText.word(in: text), caret: caret, before: text)
    }

    /// Where the caret is, in UTF-16 units of the element's text. A range with a length is a selection, which a press
    /// converts through `SelectionReader` instead.
    private nonisolated static func caretLocation(of element: AXUIElement) -> Int? {
        guard let value = value(of: element, kAXSelectedTextRangeAttribute) else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range), range.length == 0, range.location >= 0 else { return nil }
        return range.location
    }

    /// The text up to `window` characters in front of the caret.
    private nonisolated static func text(before caret: Int, of element: AXUIElement) -> String? {
        let range = CFRange(location: max(0, caret - window), length: min(caret, window))
        guard range.length > 0 else { return nil }
        if let text = text(of: element, in: range), !text.isEmpty {
            return text
        }
        // An app that doesn't answer for a range still reports its whole text, which is cut here.
        var whole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &whole) == .success,
              let text = whole as? String else { return nil }
        return SelectionReader.substring(of: text, in: range)
    }

    private nonisolated static func text(of element: AXUIElement, in range: CFRange) -> String? {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return nil }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            value,
            &text
        ) == .success else { return nil }
        return text as? String
    }

    private nonisolated static func value(of element: AXUIElement, _ attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}
