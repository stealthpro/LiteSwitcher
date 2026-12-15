# LiteSwitcher

LiteSwitcher is a macOS menu bar app that fixes text typed with the wrong keyboard layout. Type `ghbdtn` while the US layout is active, press a shortcut, and it becomes `привет`. It works the other way too.

It never switches layouts or rewrites text on its own. You press the shortcut when you want a conversion.

## Features

- **Convert a selection.** Select text and press the shortcut. The text is converted and the selection is cleared. Each word is converted to the other layout, so mixed-language text converts in both directions. Apps that keep the selected text to themselves (Zed, Chromium-based editors such as DeepSeek Harness) are handled by copying the selection with ⌘C and putting your clipboard back.
- **Convert typed text.** With no selection, the shortcut converts the text you typed since your last click, Enter, Tab, Escape, navigation key, or shortcut. The result is remembered, so pressing the shortcut again converts it back.
- **Switch layout.** After each conversion, the app selects the other keyboard layout.
- **Customizable shortcut.** The default is ⌃⌘ (Control + Command). You can record a different shortcut in Settings, including modifier-only shortcuts. The recorder refuses combinations that would intercept normal typing or standard menu commands.
- **Diagnostics.** Settings shows whether Accessibility is granted, offers to open System Settings, and can write a debug log that you can show or copy into a bug report.
- **Start on login.** Optional, set in Settings.
- **Updates without reinstalling.** The app checks its GitHub releases once a day (a menu item checks on demand). When a newer version exists, it downloads the disk image, replaces itself and reopens. Settings has the switch for automatic checks.
- **English and Russian interface**, following the system language.

Conversion maps the keys of one layout to the keys of the next layout in your enabled input sources. Digits, punctuation that is the same on both layouts, emoji, and Option-key symbols pass through unchanged.

## Requirements

- macOS 14.0 or later
- Xcode, to build from source
- Accessibility permission (the app asks for it at first launch)

LiteSwitcher is not sandboxed. The sandbox blocks the global keyboard event tap and posted key events that it needs.

## Install

### Download a build

1. Download `LiteSwitcher.dmg` from [Releases](https://github.com/stealthpro/LiteSwitcher/releases/latest), open it, and drag LiteSwitcher into **Applications**.
2. Open LiteSwitcher from Applications. The build is not notarized, so the first launch is stopped by Gatekeeper with a message that Apple cannot check it for malicious software. Go to **System Settings → Privacy & Security**, click **Open Anyway** next to LiteSwitcher, confirm with your password or Touch ID, then click **Open** in the dialog that follows. This is once per Mac; updates don't ask again.
3. LiteSwitcher has no Dock icon: it appears as a keyboard icon in the menu bar. Because it has no Accessibility permission yet, it shows its own alert; click **Open System Settings**.
4. In **Privacy & Security → Accessibility**, turn LiteSwitcher on (if it is not in the list, add it with **+** and pick it from Applications) and confirm with your password or Touch ID. The app notices the grant and restarts itself.
5. Optional: open Settings from the menu bar item to start LiteSwitcher at login or to record a different shortcut.

Updates arrive through the app itself, so this is a one-time setup.

### Build from source

Open `LiteSwitcher.xcodeproj` in Xcode and run the `LiteSwitcher` scheme, or build from the command line:

```sh
xcodebuild -project LiteSwitcher.xcodeproj -scheme LiteSwitcher -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/ls-build build
open /tmp/ls-build/Build/Products/Debug/LiteSwitcher.app
```

To package a release DMG at `dist/LiteSwitcher.dmg`:

```sh
./make-dmg.sh
```

To run the unit tests:

```sh
xcodebuild test -project LiteSwitcher.xcodeproj -scheme LiteSwitcher \
  -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO
```

The unit tests need no Accessibility permission and never launch the app: the test bundle compiles the conversion logic directly.

The DMG opens into a styled Finder window (big icons, the app on the left, Applications on the right, and an arrow between them over a custom background). That layout is produced by `dmgbuild` — install it once with `pip3 install dmgbuild`. Without it, `make-dmg.sh` still works but falls back to a plain window. The background artwork lives in `dmg/` (`background.png` and `background@2x.png`) and can be regenerated with `python3 dmg/make-background.py`, which needs Pillow (`pip3 install pillow`).

## Live self-test

For an end-to-end check of the typing path, quit every running copy of LiteSwitcher and run the self-test:

```sh
"/Applications/LiteSwitcher.app/Contents/MacOS/LiteSwitcher" --self-test
```

It needs Accessibility permission, the ABC keyboard layout and at least one more enabled layout. It opens a test window, types `ghbdtn`, presses a temporary shortcut, checks that the word and the following keystrokes use the target layout, and then checks a selection conversion. It restores the original layout and exits with status 0 on success. The report is printed and written to `~/Library/Logs/LiteSwitcher-selftest.log`. If the test window does not come to the front, click it.

## Granting Accessibility permission

LiteSwitcher needs Accessibility access to watch keystrokes and insert converted text. On first launch, an alert offers to open System Settings. Enable LiteSwitcher under **Privacy & Security → Accessibility**. The app then restarts itself.

Accessibility permission is tied to the app's code signature. A build signed ad-hoc has a different signature every time, so macOS treats each update as a new app and the grant has to be given again. Signing the app with a certificate keeps the signature, and the grant, stable; `tools/make-signing-identity.sh` creates a local certificate for exactly that (see below).

## Keeping the permission across updates

macOS binds an Accessibility grant to the app's code signature. Updates built with an ad-hoc signature, which is what a plain `xcodebuild` produces, therefore need the permission again after every update.

Run this once:

```sh
./tools/make-signing-identity.sh
```

It creates a local, self-signed code-signing certificate in a keychain of its own (`~/Library/Keychains/LiteSwitcher-Signing.keychain-db`), leaves the login keychain alone, and stores the keychain password in `~/Library/Application Support/LiteSwitcher/signing-password`. From then on `make-dmg.sh` signs the app with it and prints the resulting requirement, which names the certificate instead of a build hash:

```
designated => identifier "com.av85.LiteSwitcher" and certificate leaf = H"..."
```

Grant Accessibility once to a build signed that way, and later updates keep the grant. The certificate is local: it does not make the app notarized, and it means nothing on another Mac.

## Usage

1. Type text with the wrong layout active, or select it.
2. Press the shortcut (⌃⌘ by default).
3. To convert typed text back, press it again. A converted selection can't be converted back this way.

The menu bar item shows the app's menu with its version, Check for Updates…, Settings and Quit. LiteSwitcher has no Dock icon and no window. The Settings window also shows the app version and has its own Quit button.

Settings has a **Convert selections in apps that don't report them** switch, on by default. Those apps are read with ⌘C and your clipboard is restored. The ⌘C fallback only runs after a gesture that likely selected something — a drag, a double or triple click, Shift-click, Shift or ⌘⇧ with a caret key, or Select All — because in an editor ⌘C with a bare cursor copies the current line. If a read finds nothing, the gesture is kept for a retry. The switch is there if you would rather the fallback never ran.

Settings also shows whether Accessibility is granted and can open System Settings. Its **Diagnostics** section has a switch for the debug log, a button to show the log and one to copy a report (app version, macOS version, permission and the end of the log) for a bug report. The log is off by default and can contain typed text.

The shortcut recorder refuses three kinds of key combination: one that would type characters with Option, a Command-only combination used by standard menus, or a combination macOS itself uses, such as ⌃Space or ⌘⌥Esc. A saved shortcut of that kind from an earlier version is reset to ⌃⌘ with a note in Settings and the menu.

The interface is available in English and Russian and follows the system language. macOS can choose it per app in **System Settings → General → Language & Region → Applications**.

## Project layout

| File | Purpose |
| --- | --- |
| `LiteSwitcher/AppDelegate.swift` | Menu bar item, warnings, permission alert, conversion flow, and the self-test entry |
| `LiteSwitcher/AppInstanceLock.swift` | Keeps a second copy of the app from running |
| `LiteSwitcher/AccessibilityMonitor.swift` | Watches the Accessibility permission and opens its settings pane |
| `LiteSwitcher/Diagnostics.swift` | Builds the report copied from Settings |
| `LiteSwitcher/SelfTest.swift` | The live test run with `--self-test` |
| `LiteSwitcher/main.swift` | Entry point; creates the app delegate |
| `LiteSwitcher/KeyboardMonitor.swift` | Event tap, shortcut matching, and the typing buffer |
| `LiteSwitcher/KeyboardLayout.swift` | Reads layouts through Text Input Sources and builds the converter |
| `LiteSwitcher/TextInput.swift` | Types replacement text and presses ⌘C for the clipboard fallback |
| `LiteSwitcher/SelectionReader.swift` | Reads the selection: Accessibility first, then ⌘C, off the main thread |
| `LiteSwitcher/DebugLog.swift` | Opt-in log of the steps a press takes, for explaining a problem on a specific machine |
| `LiteSwitcher/UpdateChecker.swift` | Asks GitHub for the latest release and decides whether it is newer |
| `LiteSwitcher/UpdateInstaller.swift` | Downloads, verifies, swaps and reopens the app |
| `LiteSwitcher/UpdateController.swift` | Daily check, update alert, and Settings status |
| `LiteSwitcher/AppVersion.swift` | Version parsing and comparison |
| `LiteSwitcher/Hotkey.swift` | Shortcut model and the rules for unsafe global shortcuts |
| `LiteSwitcher/AppSettings.swift` | Saved preferences, shortcut recording, and launch-at-login |
| `LiteSwitcher/SettingsView.swift` | Settings window, diagnostics, version, and Quit |
| `LiteSwitcher/Localizable.xcstrings` | English and Russian interface strings |
| `LiteSwitcherTests/` | Unit tests for the converter, buffer, selection, updates, shortcuts, settings, diagnostics and localization |
| `make-dmg.sh` | Release build, signing with the local identity, and DMG packaging |
| `tools/make-signing-identity.sh` | Creates the local signing certificate used to keep Accessibility across updates |
| `dmg/settings.py` | dmgbuild window layout for the installer |
| `dmg/make-background.py` | Draws the installer background (needs Pillow) |

Release builds are written to `dist/`, which is git-ignored.

`AGENTS.md` has more detail on threading and architecture for contributors. `ROADMAP.md` lists planned work and ideas.

## License

No license has been specified yet.
