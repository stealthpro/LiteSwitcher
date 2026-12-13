# AGENTS.md

Guidance for AI coding agents when working in this repository.

## Commands

The Xcode project is `LiteSwitcher.xcodeproj` with two targets: the `LiteSwitcher` app and the `LiteSwitcherTests` unit-test bundle. The shared scheme `LiteSwitcher` builds the app and runs the tests. There is no linter.

```sh
# Debug build (Apple Silicon)
xcodebuild -project LiteSwitcher.xcodeproj -scheme LiteSwitcher -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/ls-build build
open /tmp/ls-build/Build/Products/Debug/LiteSwitcher.app

# Unit tests (139 cases, headless)
xcodebuild test -project LiteSwitcher.xcodeproj -scheme LiteSwitcher \
  -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO

# Release DMG at dist/LiteSwitcher.dmg (not notarized)
./make-dmg.sh
```

## Tests

`LiteSwitcherTests/` covers the logic that does not need a real session: the shortcut model, the typing buffer and modifier-combo state machines in `KeyboardMonitor`, `LayoutConverter`, the event chunking in `KeyInjector`, the clipboard snapshot the selection fallback restores, the word a press picks when the typing buffer and the field disagree, the characters a dropped key press leaves behind, `AppSettings` persistence and recording, version comparison, the release decision the updater makes, and the shell script that swaps bundles. Tests that read the installed layouts run against the real ones when the machine has the U.S. and a Russian layout, and skip otherwise.

The test bundle compiles the app's logic sources directly instead of hosting the app, so running tests never launches the menu bar app, installs an event tap, or asks for Accessibility permission. To keep that true, `main.swift`, `AppDelegate.swift`, `SettingsView.swift` and the asset catalog are excluded from the test target through the exception set on the `LiteSwitcher` file-system-synchronized group in `project.pbxproj`. A new logic file under `LiteSwitcher/` is picked up automatically; a new UI-only file needs an entry in that exception set.

Not covered, because they need a system session: reading the selection through Accessibility, posting synthetic events, and `TISSelectInputSource`. `KeyboardMonitor.handle`, `trackTyping` and `takeSelectionLikely`, `KeyboardMonitor.updateModifierCombo`, `AppSettings.record`, the `defaults`/`isSecureInputEnabled` inputs, `SelectionReader.substring(of:in:)`, `ClipboardSelection.read(_:)`, `TypedText.word(in:)`, `TypedText.reconcile(buffer:onScreen:)` and `TypedText.leftovers(caret:expected:of:)` exist as internal seams for the tests; keep them when refactoring.

The DMG window is styled by `dmgbuild` (`pip3 install dmgbuild`) and falls back to a plain window without it. The background it uses is committed in `dmg/`; regenerate it with `python3 dmg/make-background.py` (`pip3 install pillow`).

The version comes from `MARKETING_VERSION` in `LiteSwitcher.xcodeproj/project.pbxproj` (both build configurations), with `CURRENT_PROJECT_VERSION` as the build number. `Info.plist` is generated from the `INFOPLIST_KEY_*` build settings, so there is no plist file to edit. Settings shows `CFBundleShortVersionString` only, so the build number never appears in the UI.

The app is a menu bar app (`LSUIElement`): no Dock icon and no window. Quit it from its menu bar item or from the button in Settings.

## Commits

Commit messages describe the change and nothing else. Do not add `Co-Authored-By`, `Generated with`, session links, or any other tool or bot attribution trailer. This repository's history was rewritten once to strip them, so do not reintroduce them. Use the author's own name and email; never commit as a bot.

## Constraints

- **Unsandboxed** (`ENABLE_APP_SANDBOX = NO`). The sandbox blocks the global event tap and posted key events.
- **Accessibility only.** The permission is checked at launch (`AppDelegate.startMonitoring`). The event tap does not need Input Monitoring. Permission is tied to the build's signature, so a rebuild can reset it: an ad-hoc signature is a hash of the code and changes with every build, while a certificate-based one names the certificate and stays the same. `make-dmg.sh` signs with the identity from `tools/make-signing-identity.sh` when it exists, and falls back to ad-hoc. When the permission is missing at launch, the app waits for it and restarts itself once it is granted (`AppDelegate.relaunchWhenTrusted`).
- **Threading.** Default actor isolation is `MainActor` (Swift 5.0). The event tap callback runs on the main run loop. `KeyInjector` posts events on its own queue, because `CGEvent.post` blocks until the window server accepts the event, and the window server waits on the main-thread tap. Posting from main can freeze all input. Keep any other code that touches the tap or TIS on the main thread.
- **The hot path is the event tap.** Everything it calls runs on the main thread, so anything slow there freezes keyboard input system-wide. `AppDelegate.switchLayout()` therefore converts the typed word before it looks at the selection, and the selection read runs on a background queue (`SelectionReader.read`), never on the main thread. Do not move the Accessibility query back in front of the typed-word check, and do not make the selection read synchronous again. The typed word is checked against the field's own text (`TypedTextReader`), but that read is off the main thread and the press gives up on it after 40 ms, so an app that doesn't answer delays one conversion instead of stalling input. The same goes for the looks that check the word is really deleted; they are bounded (six looks, two repairs) and skipped when the app reports no caret.
- **Deployment target macOS 14.0**, required by the two-parameter `onChange` in `SettingsView`.
- **Settings window sizing.** `AppDelegate.showSettings` sets the window height from `NSHostingView.fittingSize` instead of a literal, so a row added to `SettingsView` cannot leave empty space below the last control. `fittingSize` is correct after `layoutSubtreeIfNeeded()` and before the window is shown. Only the width (440) is fixed.
- **Grouped `Form` layout.** On macOS 26 the visible capsule of a `Button` inside a grouped `Form` row is centred in its frame, so an explicit width alone leaves a gap on the right. To right-align the shortcut button, use `.frame(minWidth: 110, alignment: .trailing)`. A button that should be centred in its row needs `HStack { Spacer(); …; Spacer() }`, not `.frame(maxWidth: .infinity)`.

## Behavior

The app converts text typed on one keyboard layout into what the same physical keys produce on the other (`ghbdtn` → `привет`). It never switches automatically. The user presses the hotkey, which defaults to ⌃⌘. A modifier-only shortcut fires when its first key is released, unless another key or modifier was used while holding it.

Once a day (and on demand from the menu) the app asks GitHub for its latest release. A newer version is offered in an alert that only names it and links to its release page for the notes, and installed in place: the disk image is downloaded and verified, and a shell helper swaps the bundle and reopens the app once this process exits. Whether macOS asks for Accessibility permission again depends on the signature: ad-hoc builds get a new one every time, a build signed with the local identity does not.

A press acts on the selection if there is one, otherwise on typed text:

- **Selected text** is converted, and the selection is cleared. Pressing the shortcut again finds nothing to convert and beeps. Each word is converted in the direction its letters belong to, so `привет hello` becomes `ghbdtn руддщ`. The text is read through Accessibility; apps that don't report a selection (Zed's editor, Chromium-based editors such as DeepSeek Harness) are read with ⌘C instead, after which the clipboard is put back. That fallback only runs after a gesture that probably selected something — a drag, a double or triple click, Shift-click, Shift with a caret key, or Select All — because in an editor ⌘C with a bare cursor copies the current line. It can be turned off with the `Convert selections in apps that don't report them` switch (`readSelectionViaClipboard`).
- **Typed text** is the text typed since the last click, Enter, Tab, Escape, navigation key, shortcut, or secure input. A press converts only the last word of it, plus any spaces after that word (`KeyboardMonitor.lastWord`), so `привет мир ` becomes `привет vibe `. The result is remembered so the next press converts it back. Typing after a conversion starts a new phrase, which leaves the converted text unconverted. The word on screen, read from the field in front of its caret, wins over the buffer when the two differ only at the start of the word: an app that drops a key, or a tap that misses one, would otherwise convert the word with a character too many or too few and leave that character in the other layout. The deletes are checked against the field's caret before the converted text is typed, because a posted Delete is dropped now and then (Spotlight loses one on every press): whatever is left of the word is deleted first, and only then is the new text typed over it.
- Otherwise the app beeps.

## Architecture

A press flows through `KeyboardMonitor` (event tap, hotkey match, typing buffer, selection gesture) to `AppDelegate.switchLayout()` (chooses selection or typed text), then through `LayoutConverter` (`KeyboardLayout.swift`), then through `KeyInjector` (`TextInput.swift`), which deletes and retypes the text and then selects the target layout. The selection is read asynchronously by `SelectionReader` and the conversion is finished from its callback, which is why `switchLayout` can hold a press while a read is in flight.

- `KeyboardMonitor.swift`: owns the tap. Clears the typing buffer on shortcuts, navigation keys, Enter/Tab/Escape, mouse clicks, and secure input. Ignores its own injected events.
- `KeyboardLayout.swift`: reads layouts through TIS and `UCKeyTranslate`, and builds `LayoutConverter`. The converter maps only unmodified and Shift strokes. Option layers are left out because on Cyrillic layouts they hold Latin letters (Option+ф is `d`), which would convert text in both directions. Characters outside both layouts (digits, emoji, Option symbols) pass through unchanged.
- `TypedText.swift`: `TypedText` picks the word a press converts (`word(in:)` and the reconciliation above) and counts the characters a dropped delete left behind (`leftovers`). `TypedTextReader` asks Accessibility for the word in front of the caret, off the main thread and with a 50 ms timeout, and returns the caret's offset with it, which is what the deletion check needs. Apps that report no caret or no text answer with nothing, and the buffer is used.
- `TextInput.swift`: `KeyInjector` types text, keeps a selection (Shift+Left) when asked, and presses ⌘C for the clipboard fallback.
- `SelectionReader.swift`: reads the selection off the main thread. It asks Accessibility for the focused element's selected text, falls back to its selected range (cut out of the value when the app reports no text), and finally copies the selection with ⌘C when the caller allows it. It does not force Chromium's accessibility tree on: that would make every Electron app the user converts text in pay for a tree it may never need, and the clipboard path covers those apps anyway. `ClipboardSelection` holds the wait-and-restore logic, with the pasteboard and the wait injected so it can be tested. It rebuilds the saved clipboard items from their data instead of writing back the items it read: an `NSPasteboardItem` taken from a pasteboard is already associated with it and `writeObjects` raises for it, which aborted the app.
- `UpdateChecker.swift`, `AppVersion.swift`: ask the GitHub API for the latest release, compare its tag with `CFBundleShortVersionString`, and decide whether it is worth offering. `outcome(for:currentVersion:)` is pure, so the decision is tested without a network.
- `UpdateInstaller.swift`: downloads the disk image from the release, mounts it, checks that it holds this app in the offered version, stages it in the temporary folder, and starts a shell helper that waits for this process to exit, swaps the bundles (rolling back if the copy fails) and reopens the app. `UpdateController.swift` owns the daily check, the alert (a name, a one-line promise that settings survive, and the release page behind `Release Notes`), and the Settings status.
- `AppDelegate.swift`: menu bar item ("Check for Updates…"), permission alert, and conversion orchestration. `switchLayout()` converts the typed word first (with `convertTypedWord`, which waits at most 40 ms for the field's own word, then deletes it and checks it is gone) and only reads the selection when there is none, passing the clipboard fallback only when `KeyboardMonitor` saw a selection gesture; it caches the last `LayoutConverter` for the current layout pair and guards against a second press while a read is in flight. `main.swift` creates the delegate and runs the application.
- `Hotkey.swift`: the shortcut model. `AppSettings.swift`: preferences stored as JSON in `UserDefaults` under `switchHotkey`, shortcut recording, and `LaunchAtLogin` (`SMAppService`, where a login item that still needs approval counts as on). `SettingsView.swift`: the Settings window — launch-at-login toggle with an approval hint, shortcut recorder with a `Reset` button, the clipboard-selection switch with a note about its one caveat, the automatic-update switch with the version and a `Check Now` button, and a Quit button. Escape cancels shortcut recording, and closing the window cancels it too so the global shortcut is never left suspended.

**Loop prevention:** `KeyInjector` tags each posted event with `KeyInjector.marker` in `eventSourceUserData`. `KeyboardMonitor` ignores tagged events, so injected text is never treated as typing.
