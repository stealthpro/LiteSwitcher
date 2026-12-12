import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings()
    private lazy var monitor = KeyboardMonitor(hotkey: settings.hotkey)
    private lazy var updates = UpdateController(settings: settings)
    private var updateTimer: Timer?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var subscriptions = Set<AnyCancellable>()
    private var permissionTimer: Timer?
    /// The last converter that was built. Building one translates every key of both layouts, which is wasted
    /// work when the same pair is used again.
    private var cachedConverter: (source: String, target: String, converter: LayoutConverter)?
    /// True while a press is reading the selection or the field's text, so a second press can't convert stale text.
    private var isConverting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.$hotkey
            .sink { [weak self] in self?.monitor.hotkey = $0 }
            .store(in: &subscriptions)
        settings.$isRecordingHotkey
            .sink { [weak self] recording in
                guard let self else { return }
                self.monitor.isSuspended = recording
                // Keys pressed while recording are not typing, so they must not end up in the remembered word.
                if recording { self.monitor.typedWord = "" }
            }
            .store(in: &subscriptions)
        monitor.onHotkey = { [weak self] in self?.switchLayout() }

        setUpStatusItem()
        startMonitoring()
        startCheckingForUpdates()
    }

    /// A daily check, so a released fix arrives without the user downloading the disk image again. The first check is
    /// delayed: an app that just started has no reason to hit the network before it is idle.
    private func startCheckingForUpdates() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.updates.checkAutomaticallyIfDue()
        }
        let timer = Timer(timeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updates.checkAutomaticallyIfDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    /// Converts the typed word, or the selection, to the other keyboard layout.
    private func switchLayout() {
        // A press that is still reading the selection would fight with the next one over the same text.
        guard !isConverting else { return }
        guard let source = KeyboardLayout.current(),
              let target = KeyboardLayout.next(after: source) else {
            NSSound.beep()
            return
        }
        let converter = converter(from: source, to: target)
        let word = monitor.lastWord

        // Typed text is checked first even though a selection takes precedence in principle: a selection can only
        // exist when nothing was typed, because selecting needs a click or a key that clears the buffer. Asking
        // Accessibility only when there is no typed word keeps the common press off the slow path.
        if !word.isEmpty {
            convertTypedWord(word, using: converter, then: target)
            return
        }

        // The selection is read off the main thread, because an app that answers slowly would otherwise stall the
        // event tap, and with it keyboard input. Apps that don't report their selection are read with ⌘C, but only
        // after a gesture that probably selected something: in an editor ⌘C with a bare cursor copies the line.
        let selectionLikely = monitor.takeSelectionLikely()
        isConverting = true
        SelectionReader.read(usingClipboardFallback: settings.readSelectionViaClipboard && selectionLikely) { [weak self] selection in
            guard let self else { return }
            self.isConverting = false
            guard let selection, !selection.isEmpty else {
                NSSound.beep()
                return
            }
            self.monitor.typedWord = ""
            // Replaces the selection, leaving the cursor at its end with nothing selected.
            KeyInjector.replace(deleting: 0, with: converter.convert(selection)) { target.select() }
        }
    }

    /// Converts the word the user typed, replacing it on screen.
    ///
    /// The buffer of key presses is not always in step with the field, and a word converted with the wrong number of
    /// characters leaves its first letter in the other layout. The field is therefore asked for the word in front of
    /// its caret first, and its answer wins while it can be reconciled with the buffer. A press that waited for an app
    /// that doesn't answer would feel broken, so the buffer is used when the answer doesn't come quickly.
    private func convertTypedWord(_ word: String, using converter: LayoutConverter, then target: KeyboardLayout) {
        let deadline = 0.04
        isConverting = true
        var finished = false
        let convert: @MainActor (String) -> Void = { [weak self] word in
            guard !finished, let self else { return }
            finished = true
            self.isConverting = false
            let converted = converter.convert(word)
            // Keep the converted word, so pressing the shortcut again converts it back.
            self.monitor.rememberConversion(converted)
            KeyInjector.replace(deleting: word.count, with: converted) { target.select() }
        }
        TypedTextReader.wordBeforeCaret { onScreen in
            convert(TypedText.reconcile(buffer: word, onScreen: onScreen))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) {
            MainActor.assumeIsolated { convert(word) }
        }
    }

    private func converter(from source: KeyboardLayout, to target: KeyboardLayout) -> LayoutConverter {
        if let cached = cachedConverter, cached.source == source.id, cached.target == target.id {
            return cached.converter
        }
        let converter = LayoutConverter(from: source, to: target)
        cachedConverter = (source.id, target.id, converter)
        return converter
    }

    private func startMonitoring() {
        // Accessibility lets us watch key presses through the event tap, read selections, and type text.
        // No system prompt here: showPermissionAlert explains the step and opens the same settings pane.
        let trusted = AXIsProcessTrusted()
        if !monitor.start() || !trusted {
            if !trusted { relaunchWhenTrusted() }
            showPermissionAlert()
        }
    }

    /// macOS applies an Accessibility grant only to processes started after it, so this one can't use the event tap.
    /// Watch for the grant, then restart the app.
    private func relaunchWhenTrusted() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                self?.relaunch()
            }
        }
        // Common modes, so the watch keeps running while the permission alert is open.
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    /// Starts a helper that waits for this process to exit, then opens the app again.
    private func relaunch() {
        let script = "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\""
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? helper.run()
        NSApp.abortModal() // ends the permission alert if it is still open
        NSApp.terminate(nil)
    }

    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "LiteSwitcher needs permissions"
        alert.informativeText = "Turn LiteSwitcher on under Accessibility in System Settings → Privacy & Security. If it is not in the list, add it with +. The app restarts by itself once it is allowed."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "LiteSwitcher")

        let menu = NSMenu()
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit LiteSwitcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func checkForUpdates() {
        updates.checkForUpdates(userInitiated: true)
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let hostingView = NSHostingView(rootView: SettingsView(settings: settings, updates: updates))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.title = "LiteSwitcher"
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Size the window to the SwiftUI content, so there is no empty space below the last control.
            hostingView.layoutSubtreeIfNeeded()
            let fitted = hostingView.fittingSize
            if fitted.height > 1 {
                window.setContentSize(NSSize(width: 440, height: fitted.height))
            }
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Closing Settings while recording would leave the shortcut suspended and the app deaf to it, so stop recording.
    func windowWillClose(_ notification: Notification) {
        settings.cancelRecordingHotkey()
    }
}
