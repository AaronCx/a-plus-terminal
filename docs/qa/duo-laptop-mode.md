# iPhone Duo laptop mode: device checklist

Laptop mode is for the Duo half-folded and standing on a table, with the fold
running across the inner display. The terminal sits above the fold, and the
key bar and the keyboard (or a key palette) sit below it. Nothing you read or
tap is on the fold itself. Every other pose keeps the normal layout.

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

## D. Monitor (VNC): after PR A

The Monitor's laptop layout (B.3: the remote screen above the fold, a
trackpad below it) is built on top of PR A's Metal view and is not in this
build. Skip these rows until it lands.

| # | Do this | Expected |
|---|---|---|
| D1 | After PR A: Monitor open, Control on, fold to laptop. | The remote screen is aspect-fit above the fold, with a trackpad surface below it. |
| D2 | After PR A: trackpad gestures. | One-finger drag moves the pointer, tap is a left click, two-finger tap a right click, two-finger drag scrolls, tap-and-drag drags. |
| D3 | After PR A: view-only, laptop pose. | Below the fold: the connection info and Enable Control, not a dead trackpad. |
| D4 | After PR A: fold mid-session in the Monitor, with and without a hardware keyboard. | The connection stays up and the zoom and cursor overlay stay aligned. |

## Report

For each row: pass or fail, the build number, and a screenshot of any
failure. For A4 and A5, a photo of the phone standing on the table shows
where the fold sits relative to the bar better than a screenshot does.
