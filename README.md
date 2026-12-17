# Marquee

A macOS menu-bar screenshot tool (Swift/AppKit).

Hotkey → drag a region → on mouse-up it is copied to the clipboard, saved to
`~/Pictures/Screenshots/Screenshot <date> at <time>.png`, and opens in a small editor
(rectangle, highlight, arrow, pen, crop, rotate, undo). Edits are re-copied and re-saved automatically.

- Build + install + launch: `./install.sh`
- App icon: `swift scripts/make-icon.swift` regenerates `Resources/AppIcon.icns`.
- Cleanup: every 30 days (only if something is stale) a reminder offers to move screenshots older than 30 days
  to the Trash. Switch the reminder off in the menu (**Remind Me to Clean Up…**); the manual
  **Clean Up Old Screenshots…** action is always available.
- Triggers (editable in `~/Library/Application Support/Marquee/config.json`):
  Cmd+Shift+S, F13 (Print Screen key), and the stock Cmd+Shift+3/4/5.
- Unknown key? Menu bar icon → **Key Detector…**, press the key, click "Use this key".
- Optional: `./scripts/system-shortcuts.sh off` disables the stock macOS screenshot shortcuts (`on` restores).
- Permissions (menu bar → Permissions): Accessibility + Input Monitoring (capture the keys), Screen Recording (capture pixels).
- Editor shortcuts: ⌘Z undo, ⌘C copy, Esc/Return/⌘W close.

## License

MIT, see [LICENSE](LICENSE).
