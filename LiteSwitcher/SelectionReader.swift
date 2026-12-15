import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the text selected in the focused control.
///
/// Accessibility is the only way to read a selection without side effects, but not every app exposes it. Zed's editor
/// keeps its text out of the Accessibility tree, and Chromium (Electron apps, Chrome) keeps its tree off until an
/// assistive client asks for it and only reports a selection for an atomic text field, so a rich-text editor reports
/// nothing. Those apps do answer to ⌘C, so when the Accessibility read comes up empty the selection is copied, read
/// from the pasteboard, and the pasteboard is put back as it was.
enum SelectionReader {
    /// Seconds to wait for an app before giving up. The read runs on a background queue, so a slow app delays only the
    /// conversion: with the tap on the main thread, a blocking read there would freeze keyboard input system-wide.
    private nonisolated static let messagingTimeout: Float = 1

    /// What the read did, with enough detail for the debug log when it comes up empty.
    nonisolated struct ReadResult: Sendable {
        enum Source: String, Sendable {
            case accessibility
            case clipboard
            case none
        }

        let text: String?
        let source: Source
        let app: String
        let accessibilityDetail: String
        let clipboardFallbackAllowed: Bool
        let clipboard: ClipboardSelection.Outcome?
        let accessibilityDuration: TimeInterval
        let clipboardDuration: TimeInterval?
    }

    /// Reads the selection, calling back on the main thread with nil text when there is none.
    /// `usingClipboardFallback` is false unless the caller knows a selection is likely, because the clipboard path
    /// presses ⌘C and some editors copy the current line when nothing is selected.
    static func read(usingClipboardFallback: Bool, completion: @escaping @MainActor (ReadResult) -> Void) {
        let application = NSWorkspace.shared.frontmostApplication
        let pid = application?.processIdentifier
        let app = application.map { app in
            "\(app.bundleIdentifier ?? "?") (\(app.localizedName ?? "?"))"
        } ?? "none"
        DispatchQueue.global(qos: .userInitiated).async {
            let accessibilityStarted = Date()
            let accessibility = accessibilitySelection(fromApplication: pid)
            let accessibilityDuration = Date().timeIntervalSince(accessibilityStarted)
            var text = accessibility.text
            var source: ReadResult.Source = text == nil ? .none : .accessibility
            var clipboard: ClipboardSelection.Outcome?
            var clipboardDuration: TimeInterval?
            if text == nil, usingClipboardFallback {
                let started = Date()
                let outcome = ClipboardSelection.readOutcome()
                clipboardDuration = Date().timeIntervalSince(started)
                clipboard = outcome
                text = outcome.text
                if text != nil { source = .clipboard }
            }
            let result = ReadResult(
                text: text,
                source: source,
                app: app,
                accessibilityDetail: accessibility.detail,
                clipboardFallbackAllowed: usingClipboardFallback,
                clipboard: clipboard,
                accessibilityDuration: accessibilityDuration,
                clipboardDuration: clipboardDuration
            )
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(result) }
            }
        }
    }

    /// The selected text, asked through Accessibility only, and a short description of where it stopped.
    private nonisolated static func accessibilitySelection(fromApplication pid: pid_t?) -> (text: String?, detail: String) {
        guard let element = focusedElement(fromApplication: pid, timeout: messagingTimeout) else {
            return (nil, "no focused element")
        }
        let quick = selectedText(of: element)
        if let quick, !quick.isEmpty { return (quick, "selected text") }
        let range = selectedTextFromRange(of: element)
        let prefix = quick == nil ? "" : "empty selected text; "
        return (range.text, prefix + range.detail)
    }

    /// The focused control of the frontmost app, or of the app with `pid`. Shared with `TypedTextReader`, which needs
    /// the same element with a much shorter timeout.
    nonisolated static func focusedElement(fromApplication pid: pid_t?, timeout: Float) -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, timeout)
        if let element = copyElement(systemWide, kAXFocusedUIElementAttribute as CFString, timeout: timeout) {
            return element
        }
        // An app that answers slowly, or not through the system-wide element, still answers for itself.
        guard let pid else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        return copyElement(application, kAXFocusedUIElementAttribute as CFString, timeout: timeout)
    }

    private nonisolated static func copyElement(
        _ element: AXUIElement,
        _ attribute: CFString,
        timeout: Float
    ) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = value as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, timeout)
        return focused
    }

    private nonisolated static func selectedText(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    /// Some apps report where the selection is but not its text, or only report the whole text; both cases can be
    /// answered from the range.
    private nonisolated static func selectedTextFromRange(of element: AXUIElement) -> (text: String?, detail: String) {
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue,
              CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return (nil, "no selected range") }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return (nil, "unreadable selected range") }
        guard range.length > 0 else { return (nil, "empty selected range") }

        var stringValue: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeValue,
            &stringValue
        ) == .success, let text = stringValue as? String, !text.isEmpty {
            return (text, "selected range text")
        }

        var wholeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &wholeValue) == .success,
              let whole = wholeValue as? String else { return (nil, "range without text") }
        guard let sliced = substring(of: whole, in: range) else { return (nil, "range outside text") }
        return (sliced, "selected range from value")
    }

    /// Cuts `range` out of `text`. Accessibility ranges are in UTF-16 units, so a range that would split a character
    /// (a surrogate pair) is refused rather than returned broken.
    nonisolated static func substring(of text: String, in range: CFRange) -> String? {
        guard range.location >= 0, range.length > 0 else { return nil }
        let units = text.utf16
        guard let start = units.index(units.startIndex, offsetBy: range.location, limitedBy: units.endIndex),
              let end = units.index(start, offsetBy: range.length, limitedBy: units.endIndex) else { return nil }
        let slice = units[start..<end]
        guard let first = slice.first, let last = slice.last,
              !(0xDC00...0xDFFF).contains(first), !(0xD800...0xDBFF).contains(last) else { return nil }
        return String(decoding: slice, as: UTF16.self)
    }
}

/// Reads the selection by pressing ⌘C, for apps that don't report it through Accessibility.
enum ClipboardSelection {
    /// Polls of 10 ms to wait for the app to write the selection to the pasteboard.
    private nonisolated static let attempts = 40

    /// The inputs of the wait-and-restore logic, injectable so it can be tested without a pasteboard or real events.
    nonisolated struct Probe<Snapshot> {
        var copy: () -> Void
        var changeCount: () -> Int
        var string: () -> String?
        var save: () -> Snapshot
        var restore: (Snapshot) -> Void
        var wait: () -> Void
        var attempts: Int
    }

    /// What a copy attempt did, for the debug log: the copied text, whether the pasteboard changed at all, and how
    /// many polls it took to notice.
    nonisolated struct Outcome: Sendable {
        let text: String?
        let changed: Bool
        let polls: Int
    }

    nonisolated static func read<Snapshot>(_ probe: Probe<Snapshot>) -> String? {
        outcome(probe).text
    }

    nonisolated static func outcome<Snapshot>(_ probe: Probe<Snapshot>) -> Outcome {
        let before = probe.changeCount()
        let saved = probe.save()
        probe.copy()
        var copied: String?
        var changed = false
        var polls = 0
        for _ in 0..<probe.attempts {
            probe.wait()
            polls += 1
            if probe.changeCount() != before {
                changed = true
                copied = probe.string()
                break
            }
        }
        // The clipboard is only touched when the copy actually replaced it, so a press in an app with nothing to
        // copy leaves the user's clipboard alone.
        if changed {
            probe.restore(saved)
        }
        guard let copied, !copied.isEmpty else { return Outcome(text: nil, changed: changed, polls: polls) }
        return Outcome(text: copied, changed: changed, polls: polls)
    }

    /// What the clipboard held before the probe, so it can be put back afterwards.
    nonisolated struct ClipboardSnapshot {
        /// Fresh items built from the original data. An item taken from a pasteboard can't be written back:
        /// `NSPasteboard.writeObjects` raises for it, which used to abort the app on the first press.
        var items: [NSPasteboardItem]
        /// Whether the clipboard held anything at all, which is not the same as holding something readable.
        var hadItems: Bool
    }

    nonisolated static func snapshot(of pasteboard: NSPasteboard) -> ClipboardSnapshot {
        let originals = pasteboard.pasteboardItems ?? []
        let copies = originals.compactMap { item -> NSPasteboardItem? in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy.types.isEmpty ? nil : copy
        }
        return ClipboardSnapshot(items: copies, hadItems: !originals.isEmpty)
    }

    /// Sends ⌘C to the frontmost app, reads the pasteboard, and puts the previous contents back. All of this happens
    /// off the main thread: waiting there for an app to answer would freeze keyboard input, and the pasteboard can be
    /// used from any thread.
    nonisolated static func readOutcome() -> Outcome {
        let pasteboard = NSPasteboard.general
        let snapshot = snapshot(of: pasteboard)
        return outcome(Probe(
            copy: { KeyInjector.copySelection() },
            changeCount: { pasteboard.changeCount },
            string: { pasteboard.string(forType: .string) },
            save: { snapshot },
            restore: { saved in
                // Nothing in the clipboard before the copy: put the empty clipboard back.
                guard saved.hadItems else {
                    pasteboard.clearContents()
                    return
                }
                // Something was there but none of it could be read. Leaving the copied selection is better than
                // emptying the clipboard over it.
                guard !saved.items.isEmpty else { return }
                pasteboard.clearContents()
                pasteboard.writeObjects(saved.items)
            },
            wait: { Thread.sleep(forTimeInterval: 0.01) },
            attempts: attempts
        ))
    }
}
