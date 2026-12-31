# Remote keyboard, pointer modes and the Monitor's new layout: checklist for build N (N: to be filled in)

N is the first TestFlight build (the beta scheme) cut from `develop` after the
pull request that added this file has merged. Its number goes into the line
above and into the one message that asks Aaron to run the list. The Duo rows
(Q35, and Q37 to Q46 on the drawn keyboard of the laptop pose) need a build
with laptop mode compiled in; `docs/qa/duo-laptop-mode.md` says how to make
one.

Contents: [what the simulator showed](#what-the-simulator-showed),
[what the key harness showed](#what-the-key-harness-showed),
[the checklist](#the-checklist).

## What the simulator showed

Observed on 2026-12-12 and 2026-12-13 with Xcode 27.2, while this was built,
and for the laptop pose's drawn keyboard on 2026-12-16. Nothing here says
anything about a device, a real hardware keyboard, real fingers, a Mac or a
Windows host.

**Where.**

| Simulator | iOS | What it was used for |
|---|---|---|
| iPhone 17 Pro | 26.5 | The pill, the software keyboard with the key bar, the canvas's gestures: touches and text made by XCUITest |
| iPhone 17 | 26.5 | Hardware keys |
| iPhone 17 | 27.2 | Hardware keys, and the key bar alone at the bottom. This simulator showed no software keyboard in any run: it behaves as if a hardware keyboard were connected. The Monitor's UI tests also pass on it |
| iPhone Duo | 27.2 | The laptop pose and a real fold, in a build with the fold flag (`DUO_SDK`) |

**How.** A Debug build with the recording backend (`APLUSTERMINAL_TEST_VNC_RECORDER=1`),
which connects to nothing and lists what it was asked to send. The key views
write one line to the unified log for every call the system makes on them
(category `monitor.keys`, only with that backend). Taps, drags, pinches,
two-finger taps and typed text came from XCUITest. Two fingers travelling
together, three fingers, and fingers that land one after the other came from
a throwaway test that used XCTest's own, non-public way to make touches; it is
not in the repository. Hardware keys were keyboard HID events posted inside
the simulator by a small helper run with `simctl spawn`, not keys typed on the
Mac's keyboard through the Simulator app: the Mac's console was locked. The
presses arrived as `UIPress` objects with a `UIKey`, but a real keyboard on a
device may still differ.

### The answers

| # | Question | Seen | What followed |
|---|---|---|---|
| E1 | With the text view's traits, is a suggestion strip shown, and is anything but `insertText` and `deleteBackward` called? | iOS 26.5, software keyboard: no strip above the keys. Typed text and taps on the keyboard's own keys called `insertText` and `deleteBackward` and nothing else. The keyboard keeps its emoji key and its dictation key | Nothing |
| E2 | How do a Japanese or Chinese keyboard, and the keyboard's dictation, deliver text? | **Not observed.** No such keyboard was added to a simulator, and dictation needs a device | Nothing changes for either answer. The bar's Dictate key is the way to dictate meanwhile. Rows Q4 and Q7 |
| E3 | Is the bar inside SwiftUI's keyboard safe area, so that the canvas ends above it? | It is inside, but that area could not be used. A view that ignores the container's safe area ended 34 points below the bar's top edge in portrait and 20 in landscape (26.5). With the bar alone at the bottom, the area was stale after a rotation: the canvas ended 56 points above the bar, or 52 below it (27.2). UIKit's keyboard layout guide went through other frames and settled 34 points off. UIKit's keyboard notifications were right above a software keyboard, and carried empty or scaled frames with the bar alone | The bar reports where its own top edge is on the screen, and the screen ends the canvas, the status cards and the pill's room there (`RemoteKeyBarHost.onPlace`, `MonitorKeyboardFocus.barTop`). With that the canvas ended exactly at the bar's top edge in portrait, in landscape, after turning back, and after the keyboard went down and came up, on 26.5 above a software keyboard and on 27.2 with the bar alone |
| E4 | With a hardware keyboard, is the bar shown alone at the bottom? What are its insets? | Yes. Alone, its bottom inset is the home indicator's: the bar is 128 points tall in portrait (94 and 34) and 72 in landscape (52 and 20). Above a software keyboard it has none: 94 and 52. In landscape the keys start 62 points in, inside the side insets | Nothing: as the bar's container expects |
| E5 | Does the SwiftUI bar size itself in a `UIInputView`, across a rotation? Does a button style's pressed state change at touch-down? | Yes. A press of 1.2 seconds on the left arrow sent the key down at once, eight repeats and the release | Nothing |
| E6 | For a hardware key: the press, the key command, or both? Do Escape and Command-period reach the view? Does a press that is not passed on also arrive as `insertText`? | 26.5 and 27.2, both key views: for a letter, Command with C, V and Z, Shift-Command-Z, Tab, Shift-Tab, an arrow, Return, the delete key and Escape **only the press arrives**. No key command fired, and no `insertText` or `deleteBackward` came. Tab and Command-Z held for two seconds: one `pressesBegan`, no command; the keyboard layer repeats. Escape and Command-period reach the view and the Monitor stays open | Nothing. The eight key commands and their pairing with presses stay as a net. See "Command-period" below |
| E7 | Does a first responder that is not a text input get presses, and raise no keyboard? | Yes to both (26.5, 27.2), with one exception found later: see "A menu and a bare keyboard" below | Nothing |
| E8 | What do `characters` and `charactersIgnoringModifiers` hold? What does a dead key report? Do a modifier alone and Caps Lock produce presses? | US layout only: the simulator's hardware layout could not be switched to German from a script. Shift: the capital ("A", "&"). Control: a control character. Option: the composed symbol ("ç"), which is sent as Alt and the plain key. Command with Shift: `characters` is the **unshifted** key ("z", "5"). A modifier alone is a press with its flag, left and right keys apart. Caps Lock is a press, and every later press carries its flag; its own press carries the flag both when it switches on and when it switches off. A held key is one `pressesBegan`. **Dead key:** Option-E reports an empty `characters`, and the E after it reports "é", in both key views. See "Option accents" below for the rest | Under Command and Shift the US pair applies, which the keyboard layer already did. The rule that left a dead key and the key after it to the system was removed: the next key brings the composed letter by itself. An Option accent has gone to the host by then, so that letter is not what is sent: "Option accents" below. A layout whose accent key needs no Option is unobserved (row Q18) |
| E9 | Does a drag gesture on the whole pill let taps through to its buttons and menus? | 26.5: taps get through, but a press that starts on an item that opens a menu opens the menu at touch-down and never drags | The pill has a grip at its leading end, 32 points wide. The divider and the items that act on a tap drag it too (a tap on them still acts) |
| E10 | Two fingers on the canvas: who is asked whether the scroll view's own pinch may begin? Does allowing it take the touches from the pointer, and does refusing it leave the scroll running? Is the canvas asked which recognizers may run together? Can a scroll and a pinch, or a scroll and a drag, both run? | 26.5. **Trackpad mode:** both are asked, first the trackpad surface the touches hit, then the canvas, and both give the one answer. Allowed: the surface's touches are cancelled, the canvas zooms, and nothing reached the host. Refused (two fingers up by 131 points while moving apart by 24): the scroll ran on, eight wheel steps, no zoom. **Touch mode:** the canvas is asked, for its own five recognizers and for the scroll view's pan and pinch, and it is also who is asked which of them may run together, in both orders. Two fingers that land together and move on a slant: apart by 100 points and up by 40 was a zoom and no wheel step, up by 131 and apart by 24 a scroll and no zoom, in both modes. The second finger 150 ms after the first, then both moving: a scroll, with no left button. The first finger 44 points ahead before the second lands: a drag from start to finish, with no wheel step and no zoom (the canvas's pinch used to begin beside it). Three fingers that land one after the other could not be made: when the third landed, the touches XCTest makes had lifted one of the first two, so there were never three on the canvas. Whether `delaysContentTouches` changes how a pinch feels cannot be seen in a simulator (row Q27) | No fallback: the scroll view keeps its own pinch. Three pairs were added to those that never run together. The two-finger tap and the canvas's pinch: without it every pinch in Touch mode ended in a right click on the host. The tap and the long press: "A press that is held" below. The drag and the canvas's pinch, so that a pinch whose first finger moved early does not drag on the host while it zooms. And a pinch does not begin with three fingers down in Control mode |
| E11 | Does a key view keep first responder? | Through a rotation: yes. The text view through a pill menu, opened and closed: yes (27.2, and 26.5). To the Home screen and back: the text view is given up when the app stops being active and takes the keys again on return, and the keyboard comes back. A real fold on the Duo, flat to laptop and back, with the keyboard up: yes, and a locked Shift stayed locked. A pop-out: not observed, no simulator has Picture in Picture | Nothing for the text view. The view for hardware keys gives the keys up while a pill menu is open and takes them again after it: "A menu and a bare keyboard" below |
| E12 | In the Duo's laptop pose, where is the bar? | **Above the band.** The bar's frame was 52 points tall and ended exactly at the band's top edge; the keyboard's keys began below the band. The remote picture ended at the bar's top edge | Nothing then. Since then the pose draws its own keyboard below the fold, and neither the system keyboard nor the bar shows there: O1 to O11 below |
| E13 | Is `deleteBackward` called again and again while the keyboard's delete key is held? | **No**: a press of 2.5 seconds made by XCUITest called it once (26.5) | Nothing to change. A real finger on a device is still to be tried (row Q3) |
| E14 | How does XCUITest's typing arrive? | `typeText` arrives as one `insertText` per character, above a software keyboard and with the bar alone; its delete character arrives as `deleteBackward`. With the view for hardware keys in focus, `typeText` fails: XCUITest wants a text input. `typeKey` was not tried | The UI tests check the exact key events for typed text |
| E15 | Does secure typing take effect on the hidden view, without giving up the keys? | Yes. On 26.5 the system leaves the keyboard out of screenshots while it is on, which only a secure keyboard gets; the bar stays, every typed character arrives, and the view does not resign. Off again, the keyboard is back in screenshots. With the bar alone (27.2), hardware keys and typed text arrive in both states. Which keyboard the eye sees, a third-party keyboard and the dictation key need a device | Nothing: the Secure Typing key stays. Row Q13 |

### The drawn keyboard in the laptop pose (O1 to O11)

Observed on 2026-12-16 on the iPhone Duo simulator, iOS 27.2, in a Debug
build with the fold flag (`DUO_SDK`), folded with a hinge helper that moves
the simulator's own hinge (the laptop pose is the inner display in
landscape-left at 110 degrees). Touches came from XCUITest; where a row
says "seam", it ran on the iPhone 17 Pro simulator, iOS 26.5, with the Debug
fold seam (`APLUSTERMINAL_TEST_DUO_FOLD=laptop`), because XCTest's
non-public way to make several fingers at once reaches nothing on the Duo's
inner display. Temporary log lines, never committed, read the window's
insets, the touch times and the fold regions. Nothing here says anything
about a device or real fingers.

| # | Question | Seen | What followed |
|---|---|---|---|
| O1 | The window's safe-area insets in the pose, with and without the system keyboard up before the fold. Is the window 669 by 951 with the band at 455.5 both times? | Yes, both times: the window 669 by 951, the band (0, 455.5, 669, 40). The insets read top 82, left 0, bottom 34, right 0, and the keyboard never entered them: the pose began with the keyboard up. The top value is not one the deck reads. Turned to landscape-right at 110 degrees the app kept the same window, band and pose | Nothing |
| O2 | Where are the caps and the trackpad, in window coordinates? | Keys from (6, 503.67), 657 by 272; trackpad from (6, 783.67), 657 by 133.5. The design's numbers are 0.17 points higher: the simulator's band ends at 495.67 in XCUITest's frames | Nothing |
| O3 | Does a key right under the band get its touch, and is a touch on the band delivered to anything? | esc and the sixth place of the top row, tapped 9.5 points under the band, sent their keys. Two taps on the band reached nothing | Nothing |
| O4 | The time from a touch's own time stamp to the deck, for tab, Caps Lock, left ⇧ and fn against G, with the app deferring the system's edge gestures at the sides and without | With it 1.5 to 2.0 ms on average for each key (fn 4.5, its first touch 17.6); without it 1.8 to 3.1. No difference either way | Kept: synthesized touches may not meet the system's edge gate as a finger does, so the run cannot show what the deferral saves. Row D18 |
| O5 | A real fold with the system keyboard up, and back | The keyboard slid away over an empty lower pane and the drawn one appeared; the keys went to the drawn keyboard. Unfolded, the system keyboard came back with its bar. One connection, nothing held down | Nothing |
| O6 | A slow fold, 180 to 100 degrees over eight seconds, and back | The pose began once and ended once | Nothing |
| O7 | A real unfold with a key held, and with a trackpad drag held, zoomed in, and back | A held through an unfold: it repeated, came up at the unfold, and nothing came after; nothing held, one connection (two runs). A trackpad button held through a real unfold could not be made: on the Duo, XCUITest's tap and the touch after it arrive more than 0.35 seconds apart, and through the seam the multi-finger driver doubled touches, so whether the button came up at the unfold or at the lift is not known. **Zoom**, on our own test server in our own container (a 1280 by 800 screen), pinched to 2.40 flat, then a real fold, unfold and fold, the canvas's own numbers written to the log: with the pointer in the middle the zoom stayed 2.40, one remote pixel stayed 1.26 points on the glass, and the pixel in the middle stayed (640, 400), every time. With the pointer 408 points below the middle, the fold moved the picture up 229 points, which left the pointer 48 points above the fold, at the same zoom; the unfold kept that place, and the next fold came back to the same picture. Unfolded there, the lowest 202 points of the canvas showed the black below the picture, as keeping the place means. An upright screen, 1080 by 1920, at 2.40: 4.00 in the pose (the limit, so a pixel was 0.95 points where it had been 1.19), 1.92 unfolded at that same size, and the pixel (540, 960) in the middle throughout. In Touch mode, zoomed in the pose, the trackpad below the fold moved the pointer to the left and the picture followed it, 48 points inside the edge, until the picture's own edge. | Keys and zoom: nothing. The held button: row D21 |
| O8 | ⌘ held while another finger taps the trackpad and then the picture; two fingers on two keys (seam) | ⌘ went down before the first click and came up last; ⇧ and A in one event gave ⇧ around the A; two fingers on the trackpad a right click; A and S overlapping gave both in the order they landed. The driver doubled some touches; where it did not, the order was the designed one | Nothing |
| O9 | A pill menu in the pose, and the Dictate key's sheet: is there any keyboard? Does the sheet lie across the fold? | No keyboard and no bar with any menu; the keys came back to the drawn keyboard after it. The dictation sheet covers the lower pane from about the second row down and does not cross the fold; the system's speech prompt stands above the fold. The app did not stop this time | Reported: where the sheet stands is row D8 |
| O10 | How does XCUITest see a cap, and how long does reading all of them take? | A cap is an element of type key, labelled with its legend and found by its identifier. One snapshot gives all 78 in about 0.05 seconds; twenty quick taps typed all twenty letters in order. A point measured from the application's corner reaches nothing on the Duo simulator, one from the window's corner does | The UI tests touch from the window's corner |
| O11 | The fold region's margins, and is there an occlusion region? | The band (0, 455.5, 669, 40) has margins of 20 at top and bottom: the 40 points hold them. In the pose one inactive occlusion region at the left; flat, an active one at the top right, where the Standard layout's pill sits | Nothing for the pose |

### The gestures, one by one

What each gesture sent to the recording backend on the iPhone 17 Pro
simulator, iOS 26.5. All of them are synthesized touches: they land and lift
in the same instant and travel in straight lines, which fingers do not.

| Gesture | Trackpad mode | Touch mode |
|---|---|---|
| One finger moving | The pointer moves from where it was, slowly and fast, with no button | Left button down where the finger landed, moves, up where it lifted |
| Tap | Left click where the pointer is, also when the tap is in the black margin | Left click where tapped; nothing in the margin |
| Two taps | Two left clicks at the pointer | Two left clicks where tapped |
| Two-finger tap | Right click at the pointer | Right click under the middle of the two fingers, and no left click |
| Two fingers together | One wheel step per 16 points, at the pointer, upwards and to the right | The same under the middle of the fingers, upwards and to the left; nothing in the margin |
| Tap, then a touch 0.14 s later that travels | Click, then left button down, moves, up | Not tried as one gesture; its two halves are the rows above |
| One finger held still for 0.5 s or more | Nothing | Right click where pressed, and nothing when it lifts |
| Pinch | Zoom; nothing sent | Zoom; nothing sent |
| Three fingers that land together, zoomed in: moving up, apart, or towards each other | The picture pans and does not zoom; nothing sent | The same |
| Three fingers that land one after the other | Could not be made (see E10): only two of them were on the canvas | The same |

Zoomed in, Trackpad mode: the picture followed the pointer past the visible
part, with the keyboard down and with it up. Touch mode with the keyboard up:
two taps near an edge landed on one pixel and a drag near it did not move the
picture; raising the keyboard after a tap low on the screen brought the tapped
place back into view. In view-only, one finger panned the zoomed picture and
nothing was sent by any gesture.

Only a device can show: how casual fingers divide between scroll and zoom,
two-finger taps whose fingers do not land together, three fingers that land
one after the other, and how fast the pointer feels.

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
- **A menu and a bare keyboard.** On iOS 26.5, opening one of the pill's menus
  while the view for hardware keys was first responder brought up the system
  keyboard, light and without the key bar, for as long as the menu was open.
  With no first responder it does not come. So that view gives the keys up
  when a menu opens and takes them again when it closes. With the system
  keyboard already up nothing changes: it and its bar stay through a menu.
- **Option accents, hardware keyboard.** iOS composes an Option accent on the
  phone, and the host gets the accent key as Alt and its letter, so it has the
  accent too. Option-E and then E sent Alt-E **and** "é": two accents. Worse,
  a key the accent does not go with was lost: iOS then reports two characters
  ("´x"; "´&" for Shift-7), and nothing was sent for them. Now the key after an
  Option accent goes out as itself and the host composes, as it does for the
  key bar's ⌥. Posted as hardware keys on 27.2, in both key views: Option-E E
  sends Alt down, e, Alt up, e; with Shift the capital; Option-E X sends x;
  Option-E and a space sends a space; Option with U, N, I and the grave key the
  same. What a Mac makes of it is row Q18. On a host that makes nothing of
  Alt-E the plain letter arrives.
- **A shortcut that is let go of in pieces.** Command-Z held, and Command let
  go of first: the repeat went on as a plain "z", typed into the document. And
  a "w" held for text became Command-W when Command went down. A repeat now
  ends when ⌃, ⌥ or ⌘ changes. Posted as hardware keys on 27.2: neither
  happens.
- **A press that is held, Touch mode.** Presses of 0.6, 0.9 and 1.4 seconds
  sent the right click at half a second and then, when the finger lifted, a
  left click at the same place, on whatever the right click had opened. The
  tap recognizer accepts a press that short, and it was allowed to run
  together with the long press. It no longer is: presses of 0.7, 0.9, 1.3 and
  2.5 seconds each send the right click alone, and a quick tap still clicks.
  That is older than the pointer modes: the build before them sent the same.
- **A zoomed picture and a turn.** Zoomed in and then turned, the picture kept
  the layout of the old width: a strip, with black around it, until it was
  pinched back, and in Trackpad mode a part of the canvas that no finger could
  use. It is now laid out for the new width at the same zoom, around what was
  in the middle.
- **A resting pill over a white page.** The pill faded to light grey symbols on
  light grey, a contrast of 1.2 to 1, with the page's text running through it.
  It now keeps a dark ground at rest and only its symbols fade: 4.5 to 1
  measured over a light page of our test server's desktop, and at least 3 to 1
  over any background by calculation.
- **The key bar's page after a turn.** The strip went back to its first page
  and the dots still showed the old one. Now the strip goes to the page that
  holds the keys that were in view, and the dots say the page it shows, after
  a turn each way on 26.5 and on 27.2.
- **A menu whose item goes away.** The connection was cut while the Quality
  menu was open, so its item left the pill. UIKit closed the menu and said so,
  on 26.5 and on 27.2, and the hardware keys came back by themselves.
- **A picture that was pinched back.** Zoomed in, then the canvas changed size
  (the keyboard came up, the phone turned), then pinched back to the whole
  screen: the picture was fitted as far down as the old offset had been, up to
  entirely out of sight, until the next pinch. A rotation could do that before
  the keyboard could. It is now fitted to the canvas wherever the offset was.
- **A finger that was down when the mode changed.** Found by reading the code,
  not by a run: a finger still on the trackpad when the pointer mode changed or
  the phone folded, and lifted within a third of a second, would have clicked.
  It now does nothing until it has lifted.
- **A pill that took no touches.** A view at 35 percent opacity took no
  touches at all on iOS 26.5 (at 60 percent it did), so the resting pill is
  drawn faint by its colours and not by the view's opacity.
- **A menu that did not say it had closed.** SwiftUI's `Menu` reported the end
  of a menu 35 to 55 seconds late, which left the pill awake for good. The
  pill's menus are UIKit's.
- **The bar alone, turned to landscape** (26.2 and 26.5, not 27.2). With no
  software keyboard the bar kept the two rows of portrait, stretched, in the
  height of one: SwiftUI drew it just before the new layout was stored. The
  layout is now stored a moment later, and a UI test turns the phone with the
  keyboard left out. Worth a look with a real Bluetooth keyboard.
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
- **Pop Out Monitor.** No simulator has Picture in Picture, so the pill's last
  item was never on screen in a run.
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

## What the key harness showed

Simulator, with our own X host in our own container
(`scripts/vnc-perf/serve.sh start --role keys`): a real session and a real
VNC client against a TigerVNC server whose screen is a program that
writes down every key, button and pointer event it receives. It says nothing
about a Mac, about Windows or about a device. CI never runs it.

The rows below were written with the third-party client the app had until
2026-12-21 (RoyalVNC). The same tests (`RemoteKeysLiveTests`,
`RemoteKeysLiveUITests`) now run with the app's own client; no run of them
with it is recorded here yet.

| # | What was sent | What the host wrote down |
|---|---|---|
| L1 | "Hello, World!" as one piece of text | Exactly the 32 events of a US keyboard, with Shift around the H, the W and the "!"; the text; nothing left down |
| L2 | The 26 named keys and the eight modifier keys, one at a time | One press and one release each, under the number sent |
| L3, L4 | ⌘ for one letter; a click with ⌘ locked | Super around the "c"; a click that carries Super |
| L5 | The same with "⌘ sends Ctrl", and a hardware Command key | Control in place of Super |
| L6 | Every shortcut of the bar, for a Mac and for a PC | Modifiers down, key down and up, modifiers up |
| L7 | A line break, a tab, the delete key, "é", an emoji | Return, Tab, BackSpace, "é", the emoji |
| L8 | A hardware key held | Six presses and six releases, ending up |
| L9 | Wheel steps, also in the middle of a drag | The wheel's buttons; the drag keeps its button |
| L10 | A locked Shift, a held key and a drag, then each way out that keeps the connection | Button up, key up, Shift up, each time |
| L11 | A held button, then Disconnect. The same with the connection cut at once | Released. Cut at once, the button stayed down on the host until the next connection's first move: that is what the tenth of a second before a disconnect is for |
| L12 | Text on a German host; "É" and "Ä" on a US and on a German host | The text; the capitals; the host's Caps Lock never changed |
| L13 | Twenty seconds of pointer moves, keys and wheel steps together | Every key in order, each press with its release. Once more under the thread sanitizer: no report |
| L14 | 2,000 characters | The same, in order, typed out in 4.0 seconds |
| L15 | L1, L4 and L11 with 50 ms of delay on what the host sends | As without it. The delay is on one direction only, so it says little about a slow way to the host |
| L16, L17 | The 95 printable ASCII characters; "Ab" and "aB" under a locked Shift | The same, with their case |
| L18 | Every cap of the drawn keyboard, both pages, for a Mac and for "⌘ sends Ctrl", through the keyboard's own input; then the 47 character keys under a held right ⇧ and with Caps Lock | Exactly the keys of the caps table, a press and a release each, in order. Caps Lock and fn appear nowhere; the lock bit is clear; nothing left down |
| L19 | A held through five repeats; then a letter, ⇧, fn with Left and a drag, all held, and each way out in turn: the touches let go, the keyboard taken off screen, every finger cancelled, Control off; ⌘ locked, alone and behind 400 characters, when nothing shows it any more | Six presses and six releases. After each way out nothing held on the host, with the connection still up; the 400 characters with no ⌘ |
| L20 | ⇧ over three letters; ⌘ and C; ⌘ tapped alone; ⌘ held around a tap on the trackpad; ⇧ around a tap-and-drag; the same with "⌘ sends Ctrl" | Each modifier down before what it modifies and up after it; the click carries the modifier; nothing at all for the lone tap |

L1 to L17 passed on 2026-12-13, and so did the two tests that do L1, L3, L4
and L10 through the real controls: the pill, the key bar, typed text and taps
on the canvas. L18 to L20 passed on 2026-12-16 against a freshly started
recorder, for both kinds of host, and so did the two tests that go through
the running app in the laptop pose with synthesized touches (the Debug fold
seam on the iPhone 17 Pro simulator): every cap of a Mac's shortcuts page,
the function page's top row and a PC's top and bottom rows, as the caps table
says, repeats taken out; and A held for one and a half seconds, then the
Home button, with as many presses as releases and nothing left down.

## The checklist

**Everything below is unconfirmed on device until Aaron fills it in.** Until a
row has a build and a result, what it describes is "fixed in harness,
unconfirmed on device (build N)".

What you need: a Mac with Screen Sharing on, saved as a monitor with the
macOS login; Keyboard Viewer open on that Mac (it lights the modifiers a
client is holding); TextEdit. A hardware keyboard for Q14 to Q20, and a
second, non-US layout for Q18. A Windows PC with a VNC server, saved with a
VNC password, for Q22 to Q24.

**Start with Q21.** Everything with ⌘ and ⌥ on a Mac depends on it, and a
wrong answer there is fixed on its own, before anything else.

### A Mac host, Standard layout

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q1 | Open a Mac monitor. Touch the screen | The remote screen edge to edge, a small pill in a corner, no title bar. Nothing you touch reaches the Mac (view-only) | | |
| Q2 | Tap the pill's pointer item ("Enable Control", the crossed-out arrow), then its keyboard item | The pointer item shows Trackpad. The system keyboard with the modifier bar above it; the remote screen shrinks above the bar and stays whole | | |
| Q3 | In TextEdit type a paragraph with capitals, digits and punctuation. Then type quickly over LAN and over Tailscale. Hold the keyboard's delete key | Exactly what was typed. The Mac's Caps Lock light never changes. Note any lag or key out of order, and whether holding delete deletes more than one character | | |
| Q4 | Dictate a sentence with the bar's Dictate key, then with the keyboard's microphone key | The sentence once each. The keyboard comes back after the Dictate sheet. Note what the microphone key does | | |
| Q5 | Dictate three lines with Return. Dictate a long text and hide the keyboard half way | Three lines. The long text stops when the keyboard goes | | |
| Q6 | Type "é", "ü", "ß", "É", an emoji, a flag, a Chinese character | Note what arrives for each | | |
| Q7 | Add a Japanese keyboard and type a word | Note whether candidates are offered and what the Mac sees before the word is chosen | | |
| Q8 | Tap ⇧ then a letter. Tap ⌘ and wait a minute, then tap it again. Double-tap ⌘, look at the bar and at Keyboard Viewer, tap ⌘ | A capital, and ⇧ goes off. Nothing on the Mac during the minute. ⌘ shows locked and lights on the Mac, then off | | |
| Q9 | Tap ⌘, click one file, tap ⌘, click another. Then lock ⇧ and click a third | Two files selected, then the range. No file is opened | | |
| Q10 | Lock ⇧ and tap → five times; unlock. Hold → on the bar for three seconds in a long line | Five characters selected. The caret moves at a steady pace, once | | |
| Q11 | With a hardware keyboard hold "x" for three seconds, then ← | A steady stream of about ten a second that starts after a short pause and stops at once on release, never doubled. A host that repeats by itself shows as a burst in the first half second, before the steady stream, or as a stream much faster than ten a second. Say which: the app's own repeat is then switched off for that kind of host | | |
| Q12 | Shortcuts page: ⌘C then ⌘V; ⌘Space and type a name; ⌘Q; Mission Control; Screenshot. Lock ⌘, tap tab twice, unlock. fn then ←; swipe to F1 to F9 and tap one | Each does on the Mac what it does on a Mac keyboard; the application switcher stays up while ⌘ is locked; start of line. Note any that do nothing: they depend on the Mac's own settings (Mission Control is sent as Control-Up, Screenshot as ⌘⇧5) | | |
| Q13 | Lock the Mac's screen. Swipe the bar to its last page, turn Secure Typing on and type the password. Note which keyboard the phone shows while it is on. Hide the keyboard and bring it back | It unlocks. Secure Typing is off again when the keyboard comes back | | |

### A hardware keyboard

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q14 | Enable Control, do not tap the keyboard item, and type the paragraph of Q3. Open and close one of the pill's menus and type again | The same text, with nothing on screen. No keyboard comes up with the menu, and typing goes on after it. Then tap the keyboard item: the bar shows alone at the bottom | | |
| Q15 | Press Caps Lock and type | Capitals; the Mac's own Caps Lock light stays off | | |
| Q16 | ⌘C, ⌘V, ⌘Z, ⌘A, ⇧⌘Z, Tab, ⇧Tab, ⇧ with arrows, ⌥ with arrows, esc, ⌘-period. Then hold Tab, and hold ⌘Z, for two seconds each | Each reaches the Mac once, never twice, and neither esc nor ⌘-period closes the Monitor. ⌘-period does what it does on the Mac itself (it cancels a dialog). A held Tab or ⌘Z repeats at one steady pace, not two | | |
| Q17 | ⌘Tab, ⌘Space, ⌘H, ⌘⇧3 | Note which reach the Mac and which iOS keeps. For the ones iOS keeps, the bar's shortcuts page is the way | | |
| Q18 | ⌥ and a letter. Then a keyboard set to a layout other than US: text; shortcuts with and without ⇧ (on a German layout ⌘⇧7 is ⌘/); and an accent key that needs no ⌥ followed by a letter, with the keyboard item on and with it off. On a US layout ⌥E then E, ⌥N then N, ⌥U then U, and ⌥E then X. On a layout without Latin letters (Russian, Greek, Hebrew), ⌘C and ⌘V | Note what the Mac types and which shortcut it performs. Text keys type what is printed on them. An accent key without ⌥ and then a letter gives the accented letter, composed on the phone. **The ⌥ accents are the Mac's to compose: "é", "ñ", "ü" once each, never two accents.** If the bare letter arrives, the Mac does not compose them: write that down, with the layout of both. ⌥E then X gives "´x" or "x", and the x is never lost. ⌘C copies on every layout | | |
| Q19 | Hold a key and switch the keyboard off; hold ⇧ and open the app switcher, then come back; hold ⌘ and click | Nothing keeps repeating; no modifier is stuck on the Mac; a second item is selected | | |
| Q20 | Tap bar keys with the phone's keyboard clicks on, then off; lock a modifier | A light tap each time, a firmer one for a lock; a click only when clicks are on | | |

### Mapping, and a Windows host

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q21 | On the Mac, with Keyboard Viewer open: lock ⌘, then ⌥, then ⌃, then ⇧ | Each lights its own key. **This is the first row to run: everything with ⌘ and ⌥ depends on it.** If ⌘ lights Option, or nothing, write down what lit | | |
| Q22 | Open the Windows monitor ("⌘ sends Ctrl" on). The bar reads ctrl, alt, win. ^C and ^V from the shortcuts page; ⌘C on a hardware keyboard; ⌥ with F | Copy and paste; ⌘C copies; the File menu opens | | |
| Q23 | Start; alt-tab; alt-F4 on a spare window; ctrl-alt-del. Tap alt once and wait ten seconds; tap win once and tap it again a second later | Note what each does. The lone taps do nothing: no menu gets focus, Start does not open | | |
| Q24 | Type the paragraph of Q3 and the characters of Q6; hold a key; Screenshot | Note each result, and whether a held key repeats twice over | | |

### Pointer

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q25 | Trackpad mode: drag one finger slowly and fast; tap; two-finger tap; two-finger drag; tap then drag a window; tap twice | Precise and fast movement; click; context menu; scroll in the natural direction; a drag that ends on lift; double click | | |
| Q26 | Pick Touch in the pill's pointer menu: tap a button; drag a window; hold a finger on a file for about a second and lift, then for three seconds; two-finger tap; two-finger drag | It clicks where you tapped; the window moves; a context menu each time; the page scrolls. The menu of the short hold stays open when the finger lifts (the phone used to send a left click then) | | |
| Q27 | Pinch with two fingers; then drag two fingers together, casually, ten times. In Touch mode, land one finger, then the second, and drag both | Zoom and no scroll; scroll and no zoom. Count how many of the ten zoomed instead. Ten casual two-finger taps: count the context menus. The staggered one may scroll or may drag, and must never do both | | |
| Q28 | Zoomed in, drag three fingers: landed together, then landed one after the other; once view-only, once with Control on in each pointer mode | The picture pans. Landed together, nothing is sent to the host. Landed one after the other, note whether the pointer moved, the page scrolled or the picture zoomed first: no simulator could show it. Note any undo or redo banner of iOS | | |
| Q29 | Zoomed in, in Trackpad mode, move the pointer off the visible part, with the keyboard down and with it up. Then in Touch mode with the keyboard up: tap twice near an edge, drag near an edge, and raise the keyboard after tapping low on the screen | Trackpad: the picture follows the pointer. Touch: the picture stays still under the finger, the double tap lands on one place, and raising the keyboard brings the tapped place into view | | |

### Layouts and ways out

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q30 | Portrait, no keyboard. Swipe up from the bottom edge once, then again | The picture runs to the edges; nothing of the app's is over it but the pill (and, in a beta build with the diagnostics switch on, the frame numbers). The first swipe shows the home indicator, the second leaves the app | | |
| Q31 | Leave the pill alone for three seconds; tap its keyboard item; look at it over a white page and over a dark one; drag it to each corner, by the grip at its leading end and by the keyboard item; open another monitor | It fades, its symbols can still be read over both pages, and it works on the first tap; it snaps to each corner, never covers the Dynamic Island, and is in the same corner in the other monitor. A drag that starts on an item with a menu (Close, the pointer, Quality) opens the menu instead. Say whether the grip is easy to catch, and whether the resting pill is too strong | | |
| Q32 | Close, Back to Sessions; reopen; Close, Disconnect | The monitor is still connected in the list, and still in the mode you left it; then it is gone | | |
| Q33 | Keyboard up, then down, portrait. Once more zoomed in, and pinch back to the whole screen with the keyboard up | The picture resizes with no jump; a two-row bar whose keys line up with the keyboard's; pinched back, the whole remote screen above the bar | | |
| Q34 | Rotate to landscape with the keyboard up. Zoom in, type, move the pointer. Turn back to portrait, and to landscape again, still zoomed in | Full screen, the bar in one row; the view follows the pointer. After each turn the picture keeps its zoom and fills the screen, and the whole screen works as the trackpad; the key bar shows the keys it showed before | | |
| Q35 | iPhone Duo: closed, open flat, laptop pose. Open flat with the keyboard up and lock ⌘ on its bar; fold and unfold while typing and while that ⌘ is locked. (A ⌘ locked on the drawn keys and unfolded with no keyboard is D22 of `docs/qa/duo-laptop-mode.md`: it goes off.) | Standard layout closed and flat (a one-row bar when flat); in the laptop pose the drawn keyboard below the fold and the remote screen above it and not covered; no reconnect; text that was being typed goes on across a fold; the ⌘ locked on the bar is still locked, on the drawn keyboard and, after the unfold brings the keyboard back, on the bar, and on the Mac after it; no key or button that a finger was holding stays down; no key sits on the fold | | |
| Q36 | Lock ⌘, then: switch to another app; Disconnect; turn airplane mode on; force-quit the app. Start dragging a window and force-quit during the drag | After the first two the Mac's Keyboard Viewer shows nothing held. After the others note what it shows, and whether reconnecting and moving the pointer clears a stuck button | | |
| Q47 | No hardware keyboard; an iPhone Duo open, on its side. Bring the keyboard up with the pill's keyboard item and put it away again in three ways: with the pill's item, with the bar's Hide Keyboard key, and with the keyboard's own key for it (at the lower right, where there is one). After each, tap the pill's item once. Then the three again, folding and unfolding the phone before that tap; and the three again, going to the Home screen and back before it. Last, with the keyboard up, turn the phone upright and back, look at the pill's item after each turn, and tap it once | Each time the keyboard and the bar go together, and the pill's item shows the plain keyboard. One tap brings back the keyboard with the bar on top of it. The bar is never left alone at the bottom of the screen. Should it be, the item is to show the plain keyboard all the same, and a tap on it to raise the keyboard. It may also show the keyboard with the arrow, and the tap then takes the bar away. Write down which way led there, what the item shows, and what each tap does. After a turn with the keyboard up the item still shows the keyboard with the arrow, and the tap puts the keyboard away | | |

### The drawn keyboard, in the iPhone Duo's laptop pose

**The build for these rows must have laptop mode compiled in:** on the
phone, a build from `duo-archive.yml` (a `test/**` push with
`[duo-archive]` in the head commit), or a local build with
`DUO_SDK_CONDITION=DUO_SDK`; `docs/qa/duo-laptop-mode.md` says how to make
either. TestFlight builds cut the usual way, `make build` and CI's builds have
no laptop pose on a phone; a Debug build fakes one on any simulator through
the fold seam, which is for tests and not for these rows. Stand the Duo
half-folded on a table, open a Mac monitor and turn on Control below the
fold.

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| Q37 | TextEdit, the paragraph of Q3, twice, at your normal speed, with as many fingers as come naturally | What you typed. Count wrong, missing and doubled letters, and say whether the wrong ones are always the neighbour on the same side | | |
| Q38 | Hold ⇧ and type a word. Tap ⇧ and a letter. Tap ⌘ and wait, then tap it again. Double-tap ⌘, tap tab three times, tap ⌘. Type fast and brush ⌘ with the thumb, also so that the next letter lands before the thumb is off it. Type "The" and "I am" ten times, fast | Capitals; one capital; nothing on the Mac; the switcher stays up and moves on three. The brush does nothing and the letters after it are letters, unless the thumb rests on ⌘ for a third of a second: then it is held, as on a Mac. Never "tHe", and never "i am" where you pressed ⇧. Did a ⌘ you meant ever fail to light, or a shortcut right after a letter come out as a letter? | | |
| Q39 | Hold ⌘ and click two files with the trackpad, then one on the picture above the fold. Hold ⇧ and press → five times | Three files selected; five characters | | |
| Q40 | Hold X, then delete, then → for three seconds each; hold ⌘ and Z for two | One steady stream of about ten a second after a short pause, and it stops at once. Doubled: say so (Q11, now for every key) | | |
| Q41 | fn with each arrow, with delete, with 1. Tap fn, then F3. Tap F1–12 and press F5 | The legends change; line start and end, page up and down, forward delete; F3; F5 | | |
| Q42 | The feel of the keys for five minutes | A light tap on every key, a firmer one when a modifier locks. Right, too strong, or late? Is the missing click missed? | | |
| Q43 | Keyboard Viewer open: each modifier on each side, held; then Caps Lock and a word | Each lights its own key, left and right apart. Capitals, and the light on the cap; the Mac's own light stays off | | |
| Q44 | A Windows monitor: the bottom row; ⌘ and ctrl with C and V; alt with F; alt tapped alone; win tapped alone, then win and E; start | Copy and paste twice; the File menu; **nothing** for the two lone taps; the Explorer; the Start menu | | |
| Q45 | Hold ⇧ and, in turn: press the side button; take a call; switch the Mac's Wi-Fi off and on | Nothing held after the first two. After the last, note what Keyboard Viewer shows and whether ⇧ once clears it | | |
| Q46 | VoiceOver: find keys, activate ⇧ and a letter, use "Lock". Dictate a long paragraph and use "Lock" on ⌘ while it is still being typed, and again after. Open a monitor view-only and swipe from the picture into the lower pane | A capital; the cap says "locked". While the text is being typed "Lock" does nothing and nothing reaches the Mac; after it, ⌘ locks. View-only: note whether "Turn On Control" comes before or after the 78 dimmed keys, and how many swipes it takes to reach it | | |
