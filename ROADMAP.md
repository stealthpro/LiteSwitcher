# Roadmap

Planned work and ideas for LiteSwitcher, in rough priority order. Nothing here is a commitment; an item can move,
change shape, or be dropped. Completed work is listed under Done; details live in the git history.

## Next

Nothing chosen yet; pick from Later after the current build has been checked.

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

## Done

- Reset the typing buffer on application, space and sleep changes.
- Diagnostics in Settings: Accessibility status, debug-log switch, reveal and copy.
- Guard against unsafe global shortcuts, with notices for refused recordings and reset saved shortcuts.
- English and Russian interface localization.
- A live `--self-test` exercising the event tap, field reads, input injection and selection conversion.
