# VoiceOver pass — Settings & core flows

Status from the PR 12 audit. Re-verify on device with VoiceOver on
(Settings → Accessibility → VoiceOver) before each release.

## Audited and labeled in code

| Element | Label | Where |
|---|---|---|
| Add server `+` | "Add Server" | TerminalTabView toolbar |
| Session close ✕ | "Close Session" | SessionRow |
| Ctrl sticky key | "Control" + selected trait when armed | KeyAccessoryBar |
| tmux prefix key | "tmux prefix Control-B" + selected trait when armed | KeyAccessoryBar |
| Arrow keys | "Arrow Left", "Arrow Down", "Arrow Up", "Arrow Right"; a double tap sends one | KeyAccessoryBar |
| Paste key | "Paste" | KeyAccessoryBar |
| Mic | "Dictate" | KeyAccessoryBar |
| Attach menu | "Attach image or file", with "Photo Library" and "Files" | KeyAccessoryBar |
| Keyboard toggle | "Toggle Keyboard" | KeyAccessoryBar |
| The other keys | The key's name in Settings, such as "Ctrl-C (^C)" or "Page Up" | KeyAccessoryBar |
| Dots above the keys | "Key Page", "1 of 2" | KeyAccessoryBar, RemoteKeyBar |
| Waveform | "Microphone level" | DictationSheet |
| Font sliders | Visible text labels via `Slider(label:)` | SettingsScreen |
| Terminal preview | "Terminal font preview" | SettingsScreen |
| tmux hint dismiss | "Dismiss Hint" | TmuxMouseHintBanner |

## Reads correctly via visible text (no extra labels needed)

- Settings toggles (Toggle uses its title), theme picker, legal links,
  support link, tip product buttons (name + price),
  server rows (name + user@host), session rows (name + start time).

## Known limitations (V1)

- The terminal canvas itself is SwiftTerm's `TerminalView`, and VoiceOver
  support for terminal content is upstream's domain. Since 1.21.0 the canvas is
  one element that can be read by line and scrolled by page. Not checked on a
  device yet: that it reads the lines on screen, that speech survives output
  that keeps coming, and that a page scroll at the very top is harmless.
- Dictation transcript preview is plain `Text` and is readable, but live
  updates announce only on focus change.
