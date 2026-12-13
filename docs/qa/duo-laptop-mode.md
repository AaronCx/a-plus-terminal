# iPhone Duo laptop mode: device checklist

Laptop mode is for the Duo half-folded and standing on a table, with the fold
running across the inner display. The terminal sits above the fold, and the
key bar and the keyboard (or a key palette) sit below it. In the Monitor, the
remote screen sits above the fold and a trackpad (or, view-only, the
connection info) below it. Nothing you read or tap is on the fold itself.
Every other pose keeps the normal layout.

The app finds the pose from the fold region iOS 27.1 reports
(`reservedRegions(kind: .division)`). There is no posture API: a fold band
that is wider than tall means laptop, and taller than wide means book. That
code is compiled only with `DUO_SDK` (see `CLAUDE.md`), so test a build that
has it:

- a TEST build archived by `duo-archive.yml` (a `test/**` push with
  `[duo-archive]` in the head commit) and shipped with
  `scripts/ship-ci-archive.sh N <zip> <sha>` (no `--app-store`); or
- a local build with `DUO_SDK_CONDITION=DUO_SDK` on the `xcodebuild` line.

`make build`, `ship-testflight.sh` and `ci.yml` builds have no laptop mode.
On those, every pose gets the normal layout.

## What the simulator already showed

This is from the iPhone Duo simulator (iOS 27.2), folded with Device Hub's
hinge event, running a `DUO_SDK` build. Treat it as the expected result.
The device still has to confirm it.

- In the laptop pose the inner window is 669 x 951 pt. The fold band is
  40 pt across the middle (455.5 to 495.5 pt), with 20 pt of margin on each
  side of the fold line.
- **The system keyboard takes the whole lower half.** In the laptop pose its
  frame runs from the band's top edge to the bottom of the screen. That
  leaves no room for the key bar below the fold, so with the software
  keyboard up the key bar docks right above the fold instead: the terminal
  and the key bar above it, the keys below it, and nothing on the fold. The
  app does the same for any keyboard that starts on the fold or below it but
  covers the bar's place below the fold. A keyboard that reaches above the
  fold gets the normal layout, with the bar riding on it, so above the fold
  too. The key bar sits below the fold when the software keyboard is down,
  or with a hardware keyboard.
- The book pose and open flat use the inner display in landscape
  (951 x 669 pt). Closed uses the outer display. All three keep the normal
  layout.

## Setup

- A server with tmux, reachable from the phone.
- For section D: a monitor (VNC or Screen Sharing) whose screen you can see.
- Settings → Display → "Laptop layout when half-folded" is ON (the
  default).
- For section C: a Bluetooth keyboard paired with the phone.
- Write the build number at the top of your notes.

## A. Each pose, software keyboard

| # | Do this | Expected |
|---|---|---|
| A1 | Closed (outer display). Open a session. | Normal layout. The terminal fills the screen above the key bar, and the bar sits on the keyboard. "Toggle Keyboard" hides the keyboard, and the terminal grows by a few rows. |
| A2 | Open flat. | Normal layout on the inner display, using its full width with no letterboxing. No band or gap anywhere. |
| A3 | Fold like a book (fold running top to bottom). | Normal layout. The terminal spans the fold and the bar sits on the keyboard. The system may split the keyboard around the fold. |
| A4 | Fold like a laptop and stand it on a table. Keyboard up. | The terminal and key bar are above the fold, and the keys are below it. Nothing is drawn or tappable on the fold. |
| A5 | Laptop pose: tap "Toggle Keyboard" to hide the keyboard. | The terminal grows down to the fold and stops at it. An empty strip about the fold's width separates it from the key bar, which now sits just below the fold. The rest of the lower half is empty. |
| A6 | Laptop pose: tap "Toggle Keyboard" again. | The keyboard comes back below the fold, and the bar moves back to just above the fold. Nothing sits on the fold, not even the bar's edge. The session stays put. |
| A7 | Laptop pose: Settings → Display → turn "Laptop layout when half-folded" OFF, then go back to the session. | Today's layout: with the keyboard down, the terminal runs across the fold to the bar at the bottom of the screen. Turn it back ON: A5's layout returns. |
| A8 | Laptop pose: tap a key on the bar right below the fold (esc, the arrows, paste). | It works, and so does every key that is reachable in the other poses. |
| A9 | Laptop pose, keyboard down: turn Wi-Fi off (or stop the server) until "Reconnecting…" or "Connection Failed" shows, then turn it back on and reconnect. | The card sits above the fold, with nothing on the fold. The key bar is gone while disconnected, but the empty strip and the lower half stay, so the terminal keeps its size: the session comes back at the size it had, with no second resize after the reattach. |

## B. Folding mid-session

| # | Do this | Expected |
|---|---|---|
| B1 | With the keyboard up in tmux (or `top`), fold slowly from flat to laptop, then back. | The session stays connected, with no "Reconnecting". tmux redraws for the final size, not for every step of the fold (watch the status line: one redraw per settled pose, not a flicker of sizes). |
| B2 | Right after B1, type without touching the screen. | The keystrokes reach the shell. Keyboard focus survived the fold. |
| B3 | In a plain shell, run `seq 1 2000` and scroll up about 300 lines. Fold flat → laptop → flat. | The same lines stay in view each time. The view does not jump to the newest line. (New output arriving afterwards does jump to it, as before.) |
| B4 | Close the phone (fold shut) mid-session, then open it again. | Same session, still connected. The terminal fills the outer display and then the inner one. No stray keyboard over the session list. |
| B5 | Laptop pose: open Dictate from the bar and say something. | The dictation sheet opens, and the text lands in the terminal. |

## C. Hardware keyboard (Bluetooth)

| # | Do this | Expected |
|---|---|---|
| C1 | Laptop pose, keyboard connected, session open. | No software keyboard. Below the fold: the key bar, then a key palette in the lower half with esc, tab, ctrl, C-b, Dictate and the four arrows. |
| C2 | Tap the palette's ctrl (it lights up), then press `c` on the hardware keyboard while `sleep 100` runs. | The sleep is interrupted (Ctrl-C), and ctrl goes dark again. |
| C3 | Tap C-b, then press `c` on the hardware keyboard in tmux. | tmux opens a new window. |
| C4 | Tap the palette's up arrow at a shell prompt, then esc in `vi`. | The previous command comes back, and vi leaves insert mode. |
| C5 | Tap Dictate on the palette. | The same dictation sheet as the bar's mic button. |
| C6 | Turn the keyboard off (disconnect). | The palette disappears. "Toggle Keyboard" brings up the software keyboard, as in A4. |
| C7 | Keyboard connected, in each other pose: closed, flat, book. | Normal layout, no palette. The bar sits at the bottom of the screen. |
| C8 | Keyboard connected, session open in tmux, laptop pose with the palette showing. Fold to flat, close, then reopen to laptop, typing a command on the hardware keyboard after each step. | Still connected, no "Reconnecting". The palette is gone in flat and closed and back in laptop. Each keystroke reaches the shell without tapping the screen. tmux redraws once per settled pose. |

## D. Monitor (VNC)

In the laptop pose the Monitor puts the remote screen above the fold and,
below it, a trackpad (Control on) or the connection info (view-only). Every
other pose, and the setting off, keeps the Monitor's normal layout. You need a
monitor whose host you can watch: a Mac with Screen Sharing, or any VNC server
with a desktop. The trackpad moves the host's pointer relatively, like a
laptop's trackpad, not to where you touch. The remote screen above the fold
takes touches too, in the monitor's own pointer mode (Trackpad or Touch).

The Monitor has no title bar: a small pill in a corner of the remote screen
holds the way out, the keyboard, the pointer item (Control, and the pointer
mode) and Quality. The keyboard types straight into the host, with a key bar
above it. In this pose the system keyboard covers the trackpad while it is up;
that is how it is until the laptop pose gets a keyboard of its own.
`docs/qa/remote-keyboard.md` is the checklist for the keyboard itself.

What the simulator showed, against a TigerVNC test server logging the X
input it received. Simulator touches are synthesized, so none of this says
how real fingers land:

- iPhone Duo simulator, iOS 27.2, real fold, with the final trackpad code.
  One-finger drags (slow and fast, stopping at the screen's edges), a tap,
  a double tap (two clicks), two-finger scrolls in all four directions and
  tap-and-drag reached the server as expected. Two-finger taps
  right-clicked with both fingers landing together and with the second
  finger 10 ms or 20 ms late. A tap followed straight away by a two-finger
  tap or scroll sent a click, then the right click or the wheel, with no
  left button held. Turning Control off, unfolding or closing the phone in
  the middle of a tap-and-drag released the button. A touch on the
  view-only panel sent nothing.
- On the same run, one connection, with Control on, lasted through flat,
  laptop, flat, laptop, closed, book, laptop and flat, and the remote screen
  kept updating after each fold.
- The live keyboard, iPhone Duo simulator, iOS 27.2, real fold: the key bar
  sat above the fold, its lower edge on the band's upper edge, and the remote
  screen ended above the bar. The keys were below the band and covered the
  trackpad, and hiding the keyboard brought the trackpad back. Folded flat and
  back with the keyboard up, the keyboard stayed and a locked Shift stayed
  locked.

So D5's casual two-finger taps are the row to watch.

| # | Do this | Expected |
|---|---|---|
| D1 | Laptop pose, open a monitor, leave it view-only. | Above the fold: the remote screen, whole and aspect-fit. On the fold: nothing. Below it: the monitor's name, address, user (if it has one), the remote resolution, "Connected since" and a "Turn On Control" button. No trackpad. |
| D2 | Tap "Turn On Control" below the fold. | The lower half becomes a grey trackpad with a keyboard button in its corner. The pill on the remote screen gets a keyboard item, and its pointer item shows the pointer mode instead of the crossed-out arrow. |
| D3 | Drag one finger slowly across the trackpad, then quickly. | The host's pointer follows: a slow drag moves it a short, precise distance, a quick one across most of the screen. It stops at the screen's edges. The pointer drawn on the remote screen above the fold moves with it. |
| D4 | Tap the trackpad once. | A left click where the pointer is (not where you tapped). Tap twice quickly: a double click (select a word). |
| D5 | Tap with two fingers, casually, ten times, without trying to land both fingers at once. Then tap once with one finger and, straight after, tap with two. | A right click at the pointer every time: the host's context menu opens. Note how many of the ten did nothing or left-clicked. After the single tap: a left click, then the context menu, with nothing dragged or selected. |
| D6 | Drag two fingers up, then down, in a long page. Then tap once with one finger and straight away drag two fingers. | The page scrolls like a page on the phone: fingers up shows what is below. Drag two fingers left and right in something wide (a spreadsheet): it scrolls sideways the same way. After the single tap the page only scrolls: nothing is selected or dragged. |
| D7 | Tap, then within a moment touch again and drag (tap-and-drag), over a window's title bar or across text. | The window moves, or the text is selected, until you lift the finger. The button goes down once the finger has moved a little, where the pointer was when you touched. Lifting releases it: the window stays where you left it. |
| D8 | Tap the trackpad's keyboard button, type a few words, then tap ⌘ on the key bar and A on the keyboard. Then hide the keyboard with the bar's last key, or with the pill's keyboard item. | The keyboard comes up below the fold and covers the trackpad; its key bar sits just above the fold, with nothing on the fold, and the remote screen ends above the bar. Every key reaches the host as you press it: there is no sheet and no Send. With the keyboard hidden the trackpad is back and works at once. The pill's keyboard item does the same as the button. |
| D9 | Start a tap-and-drag (D7) across text and, with that finger still down, choose View Only from the pill's pointer item. Lift, then touch the lower half. Turn Control back on, drag one finger, then tap. | The drag ends where it was: the selection stops growing when Control goes off. The connection info is back, and nothing you touch there reaches the host. Back in Control, the drag only moves the pointer (nothing is selected) and the tap clicks. |
| D10 | Settings → Display → turn "Laptop layout when half-folded" OFF, then reopen the monitor in the laptop pose. | Today's Monitor: the remote screen fills the screen across the fold, no trackpad. Turn it back ON: D1's layout returns. |

### Folding mid-session in the Monitor

| # | Do this | Expected |
|---|---|---|
| D11 | Control on, laptop pose. Unfold to flat, then fold back to laptop. | No "Reconnecting". Control stays on. Flat: the remote screen fills the screen as today, no trackpad. Laptop again: the trackpad is back and works at once. The remote screen keeps updating throughout (watch something that moves). |
| D12 | Zoom into the remote screen (pinch, above the fold), then unfold to flat. | The whole remote screen again, fitted to the new size, with the pointer drawn where the host's pointer is. Pinch-zoom works again. Same folding back. |
| D13 | Keyboard up, ⌘ locked on the key bar (tap it twice), then fold or unfold in the middle of typing. | The keyboard stays up and typing goes on in the new pose. ⌘ is still locked on the bar, and on the host, until you tap it again. Nothing you typed is lost or typed twice. |
| D14 | View-only, laptop pose: fold flat and back. | View-only stays. The connection info returns below the fold. |

### Hardware keyboard in the Monitor

| # | Do this | Expected |
|---|---|---|
| D15 | Bluetooth keyboard connected, laptop pose, Control on. Type without tapping anything. Then tap the trackpad's keyboard button. | The same trackpad below the fold (the Monitor has no key palette), and every key you press reaches the host at once, with no keyboard on screen. The button brings up the key bar alone, with no software keyboard. Note where the bar sits and whether the trackpad stays usable. |
| D16 | Keyboard connected: fold flat and back, typing after each step, with the key bar hidden, then with it up. | As D11 and D13. Every key reaches the host without touching the screen. |

## Report

For each row: pass or fail, the build number, and a screenshot of any
failure. For A4 and A5, a photo of the phone standing on the table shows
where the fold sits relative to the bar better than a screenshot does.
