import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement

/// Saved preferences, plus the state of the shortcut recorder in Settings.
@MainActor
final class AppSettings: ObservableObject {
    private static let hotkeyKey = "switchHotkey"
    private static let clipboardSelectionKey = "readSelectionViaClipboard"
    private static let automaticUpdatesKey = "automaticallyChecksForUpdates"
    private static let lastUpdateCheckKey = "lastUpdateCheck"

    @Published var hotkey: Hotkey {
        didSet {
            if let data = try? JSONEncoder().encode(hotkey) {
                defaults.set(data, forKey: Self.hotkeyKey)
            }
        }
    }
    /// Whether a selection that Accessibility can't report may be read with ⌘C. On by default: without it, selections
    /// in apps that keep their text out of Accessibility (Zed, Chromium-based editors) are not converted at all.
    @Published var readSelectionViaClipboard: Bool {
        didSet {
            defaults.set(readSelectionViaClipboard, forKey: Self.clipboardSelectionKey)
        }
    }
    /// Whether the app looks for a new release once a day.
    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            defaults.set(automaticallyChecksForUpdates, forKey: Self.automaticUpdatesKey)
        }
    }
    @Published private(set) var isRecordingHotkey = false

    /// When the last update check ran, so the daily check survives a relaunch. Not `@Published`: nothing displays it.
    var lastUpdateCheck: Date? {
        get { defaults.object(forKey: Self.lastUpdateCheckKey) as? Date }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.lastUpdateCheckKey)
            } else {
                defaults.removeObject(forKey: Self.lastUpdateCheckKey)
            }
        }
    }

    private let defaults: UserDefaults
    private var recordingMonitor: Any?
    private var heldModifiers: NSEvent.ModifierFlags = []

    /// `defaults` is a parameter so tests can use a throwaway suite instead of the user's preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.hotkeyKey),
           let saved = try? JSONDecoder().decode(Hotkey.self, from: data) {
            hotkey = saved
        } else {
            hotkey = .defaultShortcut
        }
        readSelectionViaClipboard = defaults.object(forKey: Self.clipboardSelectionKey) as? Bool ?? true
        automaticallyChecksForUpdates = defaults.object(forKey: Self.automaticUpdatesKey) as? Bool ?? true
    }

    func beginRecordingHotkey() {
        guard recordingMonitor == nil else { return }
        isRecordingHotkey = true
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.record(event)
        }
    }

    func cancelRecordingHotkey() {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
        }
        recordingMonitor = nil
        heldModifiers = []
        isRecordingHotkey = false
    }

    /// Escape cancels. A key needs Control, Option or Command. A modifier-only shortcut needs two modifiers (e.g. ⌃⌘).
    /// Internal so tests can feed events without a window.
    func record(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection(.shortcutModifiers)

        if event.type == .keyDown {
            if Int(event.keyCode) == kVK_Escape {
                cancelRecordingHotkey()
                return nil
            }
            guard !modifiers.intersection([.command, .control, .option]).isEmpty else {
                NSSound.beep()
                return nil
            }
            let letter = event.charactersIgnoringModifiers?.uppercased() ?? ""
            hotkey = Hotkey(
                keyCode: event.keyCode,
                keyName: letter.isEmpty ? "Key \(event.keyCode)" : letter,
                modifiers: modifiers.rawValue
            )
            cancelRecordingHotkey()
            return nil
        }

        // flagsChanged: collect modifiers while they are held, and commit once all of them are released.
        // The event carries the whole held set, so it replaces the previous one: only modifiers held together count.
        if modifiers.isEmpty {
            if heldModifiers.rawValue.nonzeroBitCount >= 2 {
                hotkey = Hotkey(keyCode: nil, keyName: nil, modifiers: heldModifiers.rawValue)
                cancelRecordingHotkey()
            }
            heldModifiers = []
        } else {
            heldModifiers = modifiers
        }
        return nil
    }
}

/// "Start on login" via the system login-item service (macOS 13+).
enum LaunchAtLogin {
    /// Registered login items count as on even before the user approves them in System Settings.
    static var isEnabled: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval: true
        default: false
        }
    }

    /// True while the login item still needs the user's approval.
    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
