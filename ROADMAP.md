# Roadmap

Planned work and ideas for LiteSwitcher, in rough priority order. Nothing here is a commitment; an item can move,
change shape, or be dropped. Completed work lives in the git history.

## Next

- **Reset the typing buffer when the active application or window changes.** A click and most shortcuts already
  clear it, but switching apps through a trackpad gesture, Stage Manager, or another path that never reaches the
  event tap can leave the previous application's word in the buffer. Clear the buffer and the selection gesture
  when activation or focus changes.
- **Diagnostics in Settings.** Show whether Accessibility is granted and offer to open the settings pane; add a
  debug-log switch, buttons to reveal and copy the log, and a warning in the menu or Settings when permission is
  revoked while the app is running.
- **Reject or warn about dangerous shortcuts when recording.** A shortcut such as ⌘C, ⌘V, ⌘X, ⌘Z, or ⌘Q would be
  swallowed in every application. Refuse or require confirmation for those, both while recording and when a saved
  shortcut is loaded.
- **Localize the interface.** English and Russian first, with user-facing strings kept apart from the views so
  another language can be added later.
- **Integration tests with a real text field.** A test mode or small fixture that types text, presses the shortcut,
  and checks the text and the selected input source, exercising the event tap, Accessibility reads, and event
  injection together.

## Later

- **Convert the whole typed phrase, not only the last word.** The buffer already holds the text since the last
  click, Enter, Tab, navigation key, or shortcut, but only its last word is converted. Add a mode or a second
  shortcut for the whole phrase, with the field check and the deletion verification extended to it.
- **Undo the last conversion.** Converting typed text back is already the second press; a converted selection is
  lost. Remember the last operation and offer Undo Conversion from the menu or a shortcut while the text and the
  focus have not changed since.
- **Per-application exceptions.** Do not convert in terminals, games, remote desktops, or other apps where
  injected events misbehave, and allow the clipboard fallback to be turned off for particular applications.
- **Layout control.** Add a setting to leave the layout alone after a conversion, and an action that switches the
  layout when there is no text to convert (today that press only beeps).
- **Match the layout to the result of a selection conversion.** The layout is currently chosen as the next one in
  the list, although words in a mixed selection can convert in opposite directions. Pick the layout of the last or
  the majority of the converted words, or leave it alone when the result has both scripts.
- **Optional automatic conversion on space.** Convert a word that looks like it was typed in the wrong layout
  after a space, in the spirit of Punto Switcher. This is a larger change and conflicts with the current "never
  switches on its own" promise, so it would be off by default, need dictionaries or heuristics, have per-application
  exceptions, and be easy to undo.
- **More entry points.** A Convert Clipboard command, a Services-menu item, Shortcuts support, and an optional
  current-layout indicator or short HUD after a conversion.
- **Update and distribution polish.** A Skip This Version choice, optional automatic installation, release notes
  shown in the app, a Developer ID and notarization for a clean first launch on other Macs, and possibly Sparkle or
  Homebrew Cask.
