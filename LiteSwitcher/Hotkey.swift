import AppKit
import Carbon.HIToolbox

/// Why a shortcut would be a bad global shortcut.
enum HotkeyConflict: Equatable {
    /// The keys type characters (Option symbols, Shift capitals, or plain text), so capturing them would stop typing.
    case typesCharacters
    /// Applications use the combination for their own menu commands (Command without Control or Option).
    case menuShortcut
    /// macOS uses the combination itself.
    case systemShortcut
}

/// A global keyboard shortcut. Modifier-only shortcuts (such as ⌃⌘) have no key.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt16?
    var keyName: String?
    /// `NSEvent.ModifierFlags.rawValue`, limited to the shortcut modifiers.
    var modifiers: UInt

    static let defaultShortcut = Hotkey(
        keyCode: nil,
        keyName: nil,
        modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue
    )

    var flags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers)
    }

    var displayString: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + (keyName ?? "")
    }

    /// Why this shortcut would be a bad global shortcut, or nil when it looks safe.
    var conflict: HotkeyConflict? {
        guard let keyCode else { return nil }
        let flags = self.flags.intersection(.shortcutModifiers)
        if Hotkey.systemShortcuts.contains(where: { $0.keyCode == keyCode && $0.flags == flags }) {
            return .systemShortcut
        }
        if !flags.contains(.command), !flags.contains(.control) {
            return .typesCharacters
        }
        if flags.contains(.command), !flags.contains(.control), !flags.contains(.option) {
            return .menuShortcut
        }
        return nil
    }

    /// System shortcuts that are common enough to know and unsafe to capture. The list is deliberately small; there is
    /// no public API that lists every shortcut another application or macOS has claimed.
    private static let systemShortcuts: [(keyCode: UInt16, flags: NSEvent.ModifierFlags)] = [
        (UInt16(kVK_Space), [.control]),                       // previous input source
        (UInt16(kVK_Space), [.control, .command]),             // emoji and symbols
        (UInt16(kVK_ANSI_F), [.control, .command]),            // full screen
        (UInt16(kVK_ANSI_Q), [.control, .command]),            // lock screen
        (UInt16(kVK_ANSI_D), [.control, .command]),            // dictionary
        (UInt16(kVK_Escape), [.command, .option]),             // force quit
        (UInt16(kVK_ANSI_3), [.shift, .control, .command]),    // screenshot to the clipboard
        (UInt16(kVK_ANSI_4), [.shift, .control, .command]),
        (UInt16(kVK_ANSI_5), [.shift, .control, .command]),
        (UInt16(kVK_LeftArrow), [.control]),                   // move a space
        (UInt16(kVK_RightArrow), [.control]),
        (UInt16(kVK_UpArrow), [.control]),                     // Mission Control
        (UInt16(kVK_DownArrow), [.control]),                   // application windows
        (UInt16(kVK_ANSI_D), [.option, .command]),             // show or hide the Dock
        (UInt16(kVK_ANSI_8), [.option, .command]),             // zoom
        (UInt16(kVK_ANSI_Equal), [.option, .command]),         // zoom in
    ]
}

extension NSEvent.ModifierFlags {
    static let shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    /// Keeps only the shortcut modifiers from event-tap flags (drops caps lock, fn and device bits).
    init(cgFlags: CGEventFlags) {
        self = []
        if cgFlags.contains(.maskCommand) { insert(.command) }
        if cgFlags.contains(.maskControl) { insert(.control) }
        if cgFlags.contains(.maskAlternate) { insert(.option) }
        if cgFlags.contains(.maskShift) { insert(.shift) }
    }
}
