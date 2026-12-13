# Remote keyboard: what was observed, and what a device still has to show

The Monitor's live keyboard: the key bar above the system keyboard, hardware
keys, and the keyboard layer (`RemoteKeyboard` in `Packages/PlusRemote`) that
turns both into key events for the host.

This file starts with what the simulator showed when the key views were first
run. The manual checklist for a device, a Mac and a Windows PC is not written
yet; until it is, and until its rows are filled in on a named build, every
statement about a device or a real host is unconfirmed.

## What the simulator showed

Observed on 2026-12-13 with Xcode 27.2, before the compose sheet was deleted.
Nothing here says anything about a device, a real hardware keyboard, a Mac or
a Windows host.

**Where.**

| Simulator | iOS | What it was used for |
|---|---|---|
| iPhone 17 Pro | 26.5 | The software keyboard with the key bar: touches and text typed by XCUITest |
| iPhone 17 | 26.5 | Hardware keys |
| iPhone 17 | 27.2 | Hardware keys, and the key bar alone at the bottom. This simulator showed no software keyboard in any run: it behaves as if a hardware keyboard were connected |
| iPhone Duo | 27.2 | The laptop pose and a real fold, in a build with the fold flag (`DUO_SDK`) |

**How.** A Debug build with the recording backend (`APLUSTERMINAL_TEST_VNC_RECORDER=1`),
which connects to nothing and lists what it was asked to send. The key views
write one line to the unified log for every call the system makes on them
(category `monitor.keys`, only with that backend). Touches and typed text came
from XCUITest. Hardware keys were keyboard HID events posted inside the
simulator by a small helper run with `simctl spawn`, not keys typed on the
Mac's keyboard through the Simulator app: the Mac's console was locked. The
presses arrived as `UIPress` objects with a `UIKey`, but a real keyboard on a
device may still differ.

### The answers

| # | Question | Seen | What followed |
|---|---|---|---|
| E1 | With the text view's traits, is a suggestion strip shown, and is anything but `insertText` and `deleteBackward` called? | iOS 26.5, software keyboard: no strip above the keys. Typed text and taps on the keyboard's own keys called `insertText` and `deleteBackward` and nothing else. The keyboard keeps its emoji key and its dictation key | Nothing |
| E2 | How do a Japanese or Chinese keyboard, and the keyboard's dictation, deliver text? | **Not observed.** No such keyboard was added to a simulator, and dictation needs a device | Nothing changes for either answer. The bar's Dictate key is the way to dictate meanwhile |
| E3 | Is the bar inside SwiftUI's keyboard safe area, so that the canvas ends above it? | It is inside, but that area could not be used. A view that ignores the container's safe area ended 34 points below the bar's top edge in portrait and 20 in landscape (26.5). With the bar alone at the bottom, the area was stale after a rotation: the canvas ended 56 points above the bar, or 52 below it (27.2). UIKit's keyboard layout guide went through other frames and settled 34 points off. UIKit's keyboard notifications were right above a software keyboard, and carried empty or scaled frames with the bar alone | The bar reports where its own top edge is on the screen, and the screen ends the canvas, the status cards and the pill's room there (`RemoteKeyBarHost.onPlace`, `MonitorKeyboardFocus.barTop`). With that the canvas ended exactly at the bar's top edge in portrait, in landscape, after turning back, and after the keyboard went down and came up, on 26.5 above a software keyboard and on 27.2 with the bar alone |
| E4 | With a hardware keyboard, is the bar shown alone at the bottom? What are its insets? | Yes. Alone, its bottom inset is the home indicator's: the bar is 128 points tall in portrait (94 and 34) and 72 in landscape (52 and 20). Above a software keyboard it has none: 94 and 52. In landscape the keys start 62 points in, inside the side insets | Nothing: as the bar's container expects |
| E5 | Does the SwiftUI bar size itself in a `UIInputView`, across a rotation? Does a button style's pressed state change at touch-down? | Yes. A press of 1.2 seconds on the left arrow sent the key down at once, eight repeats and the release | Nothing |
| E6 | For a hardware key: the press, the key command, or both? Do Escape and Command-period reach the view? Does a press that is not passed on also arrive as `insertText`? | 26.5 and 27.2, both key views: for a letter, Command with C, V and Z, Shift-Command-Z, Tab, Shift-Tab, an arrow, Return, the delete key and Escape **only the press arrives**. No key command fired, and no `insertText` or `deleteBackward` came. Tab and Command-Z held for two seconds: one `pressesBegan`, no command; the keyboard layer repeats. Escape and Command-period reach the view and the Monitor stays open | Nothing. The eight key commands and their pairing with presses stay as a net. See "Command-period" below |
| E7 | Does a first responder that is not a text input get presses, and raise no keyboard? | Yes to both (26.5, 27.2) | Nothing |
| E8 | What do `characters` and `charactersIgnoringModifiers` hold? What does a dead key report? Do a modifier alone and Caps Lock produce presses? | US layout only: the simulator's hardware layout could not be switched to German from a script. Shift: the capital ("A", "&"). Control: a control character. Option: the composed symbol ("ç"), which is sent as Alt and the plain key. Command with Shift: `characters` is the **unshifted** key ("z", "5"). A modifier alone is a press with its flag, left and right keys apart. Caps Lock is a press, and every later press carries its flag; its own press carries the flag both when it switches on and when it switches off. A held key is one `pressesBegan`. **Dead key:** Option-E reports an empty `characters`, and the E after it reports "é", in both key views | Under Command and Shift the US pair applies, which the keyboard layer already did. The rule that left a dead key and the key after it to the system was removed: the next key brings the composed letter by itself. That is known for the US layout's Option accents only; a layout whose accent key needs no Option is unobserved |
| E9 | Does a drag gesture on the whole pill let taps through to its buttons and menus? | Seen when the pill was built (26.5): taps do get through, but a press that starts on an item that opens a menu opens the menu at touch-down and never drags | The pill is dragged by a grip of 20 points at its leading end |
| E11 | Does a key view keep first responder? | Through a rotation: yes. With a pill menu open and closed (Close, Quality): yes. To the Home screen and back: the text view is given up when the app stops being active and takes the keys again on return, and the keyboard comes back. A real fold on the Duo, flat to laptop and back, with the keyboard up: yes, and a locked Shift stayed locked. A pop-out: not observed, no simulator has Picture in Picture | Nothing |
| E12 | In the Duo's laptop pose, where is the bar? | **Above the band.** The bar's frame was 52 points tall and ended exactly at the band's top edge; the keyboard's keys began below the band. The remote picture ended at the bar's top edge | Nothing: the strip above the band is what the rule was written for |
| E13 | Is `deleteBackward` called again and again while the keyboard's delete key is held? | **No**: a press of 2.5 seconds made by XCUITest called it once (26.5) | Nothing to change. A real finger on a device is still to be tried |
| E14 | How does XCUITest's typing arrive? | `typeText` arrives as one `insertText` per character, above a software keyboard and with the bar alone; its delete character arrives as `deleteBackward`. With the view for hardware keys in focus, `typeText` fails: XCUITest wants a text input. `typeKey` was not tried | The UI tests check the exact key events for typed text |
| E15 | Does secure typing take effect on the hidden view, without giving up the keys? | Yes. On 26.5 the system leaves the keyboard out of screenshots while it is on, which only a secure keyboard gets; the bar stays, every typed character arrives, and the view does not resign. Off again, the keyboard is back in screenshots. With the bar alone (27.2), hardware keys and typed text arrive in both states. Which keyboard the eye sees, a third-party keyboard and the dictation key need a device | Nothing: the Secure Typing key stays |

### Also seen

- **Command-period.** iOS reports it as the period key with the characters of
  Escape and **without the Command flag**; with Shift held too, only
  `charactersIgnoringModifiers` names Escape. Handed on like that, the
  keyboard layer takes Command for released: the host got Command down and
  up, and neither a period nor Escape. The app now gives the press its period
  and its Command back (`RemoteKeyPress.hardware`). Posted again as hardware
  keys, on 26.5 and on 27.2 and in both key views, Command-period sent Command
  down, period down, period up, Command up; with Shift it sent the period
  key's shifted character under both; held, it repeated. The Escape key and a
  plain period arrived as before.
- **Caps Lock's dot.** Because the Caps Lock key's own press still carries the
  flag when it switches off, the dot on the bar's Shift key stays on until the
  next hardware key.
- **One resignation, asked twice.** UIKit calls a text input's
  `resignFirstResponder` twice for one resignation, and answers yes for a view
  that has no focus. The key views tell their owner once, and only of a real
  one.
- **The keyboard's own columns.** At 402 points wide the keyboard's top row
  starts 6⅔ points in from each side. The bar's two-row grid stands in by the
  same amount, so each key sits over the key in its column. Other widths were
  not measured.
- **The Dictate key.** The sheet came up, the keys' focus was given up and a
  locked modifier was released. The app then stopped inside the dictation
  engine's start (the audio input unit timed out), on this Mac's simulator,
  where no audio input answers. That the keyboard comes back after the sheet
  was not seen in a run; it is covered by a unit test of the focus rule only.
- **A hardware keyboard remembered.** After hardware keys had been posted,
  the simulator showed no software keyboard and the bar was alone at the
  bottom. On the Duo, flat, the software keyboard also went away after
  XCUITest had typed a character.
- **Paging the strip in a test.** A swipe that starts on a key does not page
  it; a slow drag across it does.
- **A simulator that stops turning.** After the app had stopped under the
  system's speech recognition prompt (the Dictate key, above), the iOS 26.5
  simulator turned no app at all, whatever orientation it was given, until
  it was restarted. The UI test of the one-row bar fails in that state.
