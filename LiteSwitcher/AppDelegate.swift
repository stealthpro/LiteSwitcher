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
    private var instanceLock: AppInstanceLock?
    private let permission = AccessibilityMonitor()
    private var permissionWarningItem: NSMenuItem?
    private var permissionWarningSeparator: NSMenuItem?
    private var hotkeyWarningItem: NSMenuItem?
    private var hotkeyWarningSeparator: NSMenuItem?
    /// Converters by the ordered pair of layouts they work between, so the same pair is not translated again.
    private var converters: [LayoutPair: LayoutConverter] = [:]
    /// True while a press is reading the selection or the field's text, so a second press can't convert stale text.
    private var isConverting = false
    private let isSelfTest = ProcessInfo.processInfo.arguments.contains("--self-test")
    private var selfTestController: SelfTestController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isSelfTest {
            startSelfTest()
            return
        }
        guard acquireInstanceLock() else { return }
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
        monitor.diagnosticLog = { message in DebugLog.write(message) }
        // A trackpad app switch, Stage Manager, another space or sleep can move focus without an event the tap sees.
        // The remembered word belongs to the old context; convert nothing from it in the new one.
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: workspaceNotifications.publisher(for: NSWorkspace.activeSpaceDidChangeNotification))
            .merge(with: workspaceNotifications.publisher(for: NSWorkspace.willSleepNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self else { return }
                let buffer = self.monitor.typedWord
                self.monitor.resetContext()
                let activated = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleIdentifier ?? ""
                DebugLog.write {
                    "context reset (\(notification.name.rawValue)) app=\(activated) buffer=\(buffer.debugDescription)"
                }
            }
            .store(in: &subscriptions)

        setUpStatusItem()
        settings.$hotkeyNotice
            .sink { [weak self] notice in
                guard let self else { return }
                var wasReset = false
                if case .reset = notice { wasReset = true }
                self.hotkeyWarningItem?.isHidden = !wasReset
                self.hotkeyWarningSeparator?.isHidden = !wasReset
            }
            .store(in: &subscriptions)
        startPermissionMonitoring()
        startMonitoring()
        startCheckingForUpdates()
    }

    /// Runs the integration test from `--self-test`, using this app's Accessibility permission and event tap.
    private func startSelfTest() {
        let otherCopies = Bundle.main.bundleIdentifier.map { identifier in
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
        } ?? []
        guard otherCopies.isEmpty else {
            SelfTestController.failBeforeRunning("Quit every other copy of LiteSwitcher before running the self-test.")
        }

        if let directory = AppInstanceLock.defaultDirectory() {
            switch AppInstanceLock.acquire(in: directory) {
            case .acquired(let lock):
                instanceLock = lock
            case .heldByAnotherInstance:
                SelfTestController.failBeforeRunning("Quit the running copy of LiteSwitcher before running the self-test.")
            case .failed:
                break
            }
        }
        guard AXIsProcessTrusted() else {
            SelfTestController.failBeforeRunning("Grant Accessibility to LiteSwitcher in System Settings, then run the self-test again.")
        }
        guard monitor.start() else {
            SelfTestController.failBeforeRunning("The event tap could not be created. Check the Accessibility permission and run the self-test again.")
        }
        monitor.onHotkey = { [weak self] in self?.switchLayout() }
        monitor.diagnosticLog = { message in DebugLog.write(message) }
        let controller = SelfTestController(monitor: monitor)
        selfTestController = controller
        controller.start()
    }

    /// If another copy is already running, this one has nothing to add: it would only install a second event tap and
    /// fight the first over every press. Quit quietly; the running copy keeps the user's permission and settings.
    private func acquireInstanceLock() -> Bool {
        guard let directory = AppInstanceLock.defaultDirectory() else { return true }
        switch AppInstanceLock.acquire(in: directory) {
        case .acquired(let lock):
            instanceLock = lock
            return true
        case .heldByAnotherInstance:
            NSApp.terminate(nil)
            return false
        case .failed:
            return true
        }
    }

    /// Keeps the menu warning and the relaunch wait in step with the Accessibility permission.
    private func startPermissionMonitoring() {
        permission.$isGranted
            .sink { [weak self] granted in
                guard let self else { return }
                self.permissionWarningItem?.isHidden = granted
                self.permissionWarningSeparator?.isHidden = granted
                if !granted {
                    self.relaunchWhenTrusted()
                }
            }
            .store(in: &subscriptions)
        permission.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
        permissionTimer?.invalidate()
        permission.stop()
    }

    /// A recorder left running would suspend the shortcut after the user moved to another application.
    func applicationDidResignActive(_ notification: Notification) {
        settings.cancelRecordingHotkey()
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
        // A press that is still reading the selection or the field would fight with the next one over the same text.
        if isConverting {
            DebugLog.write { "press ignored: a conversion is still in flight" }
            return
        }
        let word = monitor.lastWord
        let generation = monitor.inputGeneration
        guard let source = KeyboardLayout.current() else {
            DebugLog.write { "press ignored: no current keyboard layout" }
            NSSound.beep()
            return
        }
        DebugLog.write {
            let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
            return "press app=\(app) selectionLikely=\(monitor.selectionLikely) source=\(source.id) buffer=\(monitor.typedWord.debugDescription) word=\(word.debugDescription)"
        }

        // Typed text is checked first even though a selection takes precedence in principle: a selection can only
        // exist when nothing was typed, because selecting needs a click or a key that clears the buffer. Asking
        // Accessibility only when there is no typed word keeps the common press off the slow path.
        if !word.isEmpty {
            convertTypedWord(word, from: source, generation: generation)
            return
        }

        // The selection is read off the main thread, because an app that answers slowly would otherwise stall the
        // event tap, and with it keyboard input. Apps that don't report their selection are read with ⌘C, but only
        // after a gesture that probably selected something: in an editor ⌘C with a bare cursor copies the line.
        let selectionLikely = monitor.takeSelectionLikely()
        isConverting = true
        SelectionReader.read(usingClipboardFallback: settings.readSelectionViaClipboard && selectionLikely) { [weak self] result in
            guard let self else { return }
            self.logSelectionRead(result, likely: selectionLikely)
            // The user typed, clicked or switched layouts while the selection was being read: the press is about text
            // that is no longer there, so leave it alone.
            guard self.isCurrent(layout: source, since: generation) else {
                DebugLog.write {
                    let layout = KeyboardLayout.current()?.id ?? "none"
                    return "selection abandoned: generation=\(self.monitor.inputGeneration) (pressed at \(generation)), layout=\(layout) (was \(source.id))"
                }
                self.isConverting = false
                return
            }
            guard let selection = result.text, !selection.isEmpty else {
                // The gesture is still the best evidence that the user wants the selection converted, so a retry can
                // use the clipboard fallback again. The next click or key clears it as usual.
                if selectionLikely {
                    self.monitor.restoreSelectionLikely()
                }
                self.isConverting = false
                NSSound.beep()
                return
            }
            guard let target = self.target(for: "", from: source) else {
                self.isConverting = false
                NSSound.beep()
                return
            }
            let converter = self.converter(from: source, to: target)
            let converted = converter.convert(selection)
            DebugLog.write {
                "selection \(converted.debugDescription), layout \(source.id) -> \(target.id)"
            }
            self.selectBeforeTyping(target)
            self.monitor.typedWord = ""
            // Replaces the selection, leaving the cursor at its end with nothing selected.
            KeyInjector.replace(deleting: 0, with: converted) { [weak self] in
                self?.isConverting = false
            }
        }
    }

    /// Writes why a selection read did or did not produce text, for a press that came up empty.
    private func logSelectionRead(_ result: SelectionReader.ReadResult, likely: Bool) {
        DebugLog.write {
            var line = "selection read app=\(result.app) likely=\(likely) allowed=\(result.clipboardFallbackAllowed) source=\(result.source.rawValue) ax=\(result.accessibilityDetail.debugDescription) (\(Int(result.accessibilityDuration * 1000)) ms)"
            if let clipboard = result.clipboard {
                let took = result.clipboardDuration.map { " (\(Int($0 * 1000)) ms)" } ?? ""
                line += " clipboard changed=\(clipboard.changed) polls=\(clipboard.polls) result=\(clipboard.text?.debugDescription ?? "nil")\(took)"
            } else {
                line += " clipboard=not tried"
            }
            return line
        }
    }

    /// Converts the word the user typed, replacing it on screen.
    ///
    /// The buffer of key presses is not always in step with the field, and a word converted with the wrong number of
    /// characters leaves its first letter in the other layout. The field is therefore asked for the word in front of
    /// its caret first, and its answer wins while it can be reconciled with the buffer. A press that waited for an app
    /// that doesn't answer would feel broken, so the buffer is used when the answer doesn't come quickly.
    private func convertTypedWord(_ word: String, from source: KeyboardLayout, generation: Int) {
        let deadline = 0.04
        isConverting = true
        var finished = false
        let pressedAt = Date()
        let convert: @MainActor (String, TypedTextReader.FieldWord?) -> Void = { [weak self] readSource, field in
            guard !finished, let self else { return }
            finished = true
            // A key, click or layout switch while the field was being read means this press is about text that has
            // moved on. Deleting anything now would remove characters the user did not mean to convert.
            guard self.isCurrent(layout: source, since: generation) else {
                DebugLog.write { "abandon (\(readSource)): the user moved on" }
                self.isConverting = false
                return
            }
            let chosen = TypedText.reconcile(buffer: word, onScreen: field?.word)
            guard let target = self.target(for: chosen, from: source) else {
                NSSound.beep()
                self.isConverting = false
                return
            }
            let converter = self.converter(from: source, to: target)
            let converted = converter.convert(chosen)
            DebugLog.write {
                let answer = field.map { "\($0.word.debugDescription)@\($0.caret) of \($0.before.debugDescription)" } ?? "none"
                let elapsed = Int(Date().timeIntervalSince(pressedAt) * 1000)
                return "convert (\(readSource), \(elapsed) ms) field=\(answer) chosen=\(chosen.debugDescription) -> \(converted.debugDescription), layout \(source.id) -> \(target.id)"
            }
            // Select the layout before the text is touched. Selecting it afterwards left a window in which the user's
            // next keystrokes used the old layout, and a selection that arrived late could override a layout the user
            // had switched to by hand in the meantime.
            self.selectBeforeTyping(target)
            // Keep the converted word, so pressing the shortcut again converts it back.
            self.monitor.rememberConversion(converted)
            self.replace(chosen, with: converted, field: field)
        }
        TypedTextReader.wordBeforeCaret { field in
            convert("field", field)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) {
            MainActor.assumeIsolated { convert("deadline", nil) }
        }
    }

    /// Deletes the word and types the converted one, making sure the word is really gone first: a posted Delete is
    /// occasionally dropped, and one character left behind is exactly the first letter of the word staying in the
    /// other layout while the next press stacks another converted letter in front of it.
    private func replace(
        _ word: String,
        with converted: String,
        field: TypedTextReader.FieldWord?
    ) {
        let finish: @MainActor () -> Void = { [weak self] in
            self?.isConverting = false
            DebugLog.write { "typed, layout now \(KeyboardLayout.current()?.id ?? "none")" }
        }
        // Without a caret there is nothing to check against, so the word is deleted and replaced in one go.
        guard let field, field.caret >= word.utf16.count else {
            DebugLog.write { "delete \(word.count) unchecked, field=\(field.map { "\($0.caret)" } ?? "none")" }
            KeyInjector.replace(deleting: word.count, with: converted, then: finish)
            return
        }
        let expected = field.caret - word.utf16.count
        let started = Date()
        KeyInjector.delete(count: word.count) { [weak self] in
            guard let self else { return }
            self.deleteLeftovers(after: expected, initial: field, of: word, looked: 0, repaired: 0, last: nil, started: started) {
                DebugLog.write { "type \(converted.debugDescription)" }
                KeyInjector.type(converted, then: finish)
            }
        }
    }

    /// Deletes what a dropped key press left in front of the caret.
    ///
    /// A look at the caret can come before the app has handled the deletes, and an app that is slow to answer reports
    /// both the caret and the text from before them. Only a reading that has stopped changing, and that no longer
    /// equals the field as it was before the deletes, says a press was really dropped: deleting anything sooner would
    /// remove characters that were about to go, and the ones in front of the word are not its characters at all.
    private func deleteLeftovers(
        after expected: Int,
        initial: TypedTextReader.FieldWord,
        of word: String,
        looked: Int,
        repaired: Int,
        last: TypedTextReader.FieldWord?,
        started: Date,
        then done: @escaping @MainActor () -> Void
    ) {
        guard looked < 8 else { done(); return }
        TypedTextReader.wordBeforeCaret { [weak self] reading in
            guard let self else { return }
            let step = DeletionCheck.step(
                reading: reading,
                initial: initial,
                last: last,
                word: word,
                expected: expected,
                repairs: repaired
            )
            DebugLog.write {
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                let answer = reading.map { "\($0.word.debugDescription)@\($0.caret) of \($0.before.debugDescription)" } ?? "none"
                return "look \(looked) (\(elapsed) ms) \(answer) expected=\(expected) step=\(step)"
            }
            switch step {
            case .done:
                done()
            case .wait:
                // Still moving, or read before the app handled the deletes. Look again shortly.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                    MainActor.assumeIsolated {
                        self.deleteLeftovers(
                            after: expected,
                            initial: initial,
                            of: word,
                            looked: looked + 1,
                            repaired: repaired,
                            last: reading,
                            started: started,
                            then: done
                        )
                    }
                }
            case .delete(let count):
                DebugLog.write { "repair \(count)" }
                KeyInjector.delete(count: count) {
                    self.deleteLeftovers(
                        after: expected,
                        initial: initial,
                        of: word,
                        looked: looked + 1,
                        repaired: repaired + 1,
                        last: nil,
                        started: started,
                        then: done
                    )
                }
            }
        }
    }

    /// The layout a press on `word` converts into, among the layouts after `source`.
    private func target(for word: String, from source: KeyboardLayout) -> KeyboardLayout? {
        KeyboardLayout.target(among: KeyboardLayout.following(source), converting: word) { [self] layout in
            converter(from: source, to: layout)
        }
    }

    /// Selects the target before the converted text is typed, so the user's next keystroke is already in the new layout
    /// and nothing changes the layout once the conversion is under way.
    private func selectBeforeTyping(_ target: KeyboardLayout) {
        let accepted = target.select()
        DebugLog.write {
            "select \(target.id) accepted=\(accepted), now \(KeyboardLayout.current()?.id ?? "none")"
        }
    }

    /// Whether a press started when the buffer was in `generation` and the layout was `layout` is still about what is
    /// on screen. Typing, clicking or switching the layout in the meantime makes it stale.
    private func isCurrent(layout: KeyboardLayout, since generation: Int) -> Bool {
        monitor.inputGeneration == generation && KeyboardLayout.current()?.id == layout.id
    }

    private func converter(from source: KeyboardLayout, to target: KeyboardLayout) -> LayoutConverter {
        let key = LayoutPair(source: source.id, target: target.id)
        if let cached = converters[key] { return cached }
        let converter = LayoutConverter(from: source, to: target)
        converters[key] = converter
        return converter
    }

    private func startMonitoring() {
        // Accessibility lets us watch key presses through the event tap, read selections, and type text.
        // No system prompt here: showPermissionAlert explains the step and opens the same settings pane.
        let trusted = AXIsProcessTrusted()
        if !monitor.start() || !trusted {
            showPermissionAlert()
        }
    }

    /// macOS applies an Accessibility grant only to processes started after it, so this one can't use the event tap.
    /// Watch for the grant, then restart the app.
    private func relaunchWhenTrusted() {
        guard permissionTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted() else { return }
                timer.invalidate()
                self?.permissionTimer = nil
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
        alert.messageText = String(localized: "LiteSwitcher needs permissions")
        alert.informativeText = String(
            localized: "Turn LiteSwitcher on under Accessibility in System Settings → Privacy & Security. If it is not in the list, add it with +. The app restarts by itself once it is allowed."
        )
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            AccessibilitySettings.open()
        }
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "LiteSwitcher")

        let menu = NSMenu()
        let permissionWarning = NSMenuItem(
            title: String(localized: "Accessibility Permission Needed…"),
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        permissionWarning.target = self
        permissionWarning.isHidden = permission.isGranted
        let warningSeparator = NSMenuItem.separator()
        warningSeparator.isHidden = permission.isGranted
        menu.addItem(permissionWarning)
        menu.addItem(warningSeparator)
        permissionWarningItem = permissionWarning
        permissionWarningSeparator = warningSeparator

        let hotkeyWarning = NSMenuItem(
            title: String(localized: "Shortcut Was Reset…"),
            action: #selector(showSettings),
            keyEquivalent: ""
        )
        hotkeyWarning.target = self
        hotkeyWarning.isHidden = true
        let hotkeyWarningSeparatorItem = NSMenuItem.separator()
        hotkeyWarningSeparatorItem.isHidden = true
        menu.addItem(hotkeyWarning)
        menu.addItem(hotkeyWarningSeparatorItem)
        hotkeyWarningItem = hotkeyWarning
        hotkeyWarningSeparator = hotkeyWarningSeparatorItem

        let versionItem = NSMenuItem(title: "LiteSwitcher \(versionText)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Check for Updates…"),
            action: #selector(checkForUpdates),
            keyEquivalent: ""
        ).target = self
        menu.addItem(
            withTitle: String(localized: "Settings…"),
            action: #selector(showSettings),
            keyEquivalent: ","
        ).target = self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit LiteSwitcher"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        item.menu = menu
        statusItem = item
    }

    private var versionText: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    @objc private func checkForUpdates() {
        updates.checkForUpdates(userInitiated: true)
    }

    @objc private func openAccessibilitySettings() {
        AccessibilitySettings.open()
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let hostingView = NSHostingView(
                rootView: SettingsView(settings: settings, updates: updates, permission: permission)
            )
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

    /// Leaving Settings while recording would suspend the shortcut with no window visible to end it.
    func windowDidResignKey(_ notification: Notification) {
        settings.cancelRecordingHotkey()
    }
}
