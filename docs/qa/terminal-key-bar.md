# The terminal's key bar: checklist for the phone

The terminal has the Monitor's key bar with keys of its own. Ten keys are
always there: esc, tab, ctrl, the four arrows, Dictate, Attach and the
keyboard key. The keys chosen in Settings are on pages: above the ten in two
rows on a narrow screen, and to the right of them in one row from 616 points
on.

The laptop pose of an iPhone Duo has its own list, `docs/qa/duo-laptop-mode.md`
(A4 to A8, C1). The Monitor's bar is in `docs/qa/remote-keyboard.md`.

## What was seen without a phone

The app's unit tests, run on a Mac:

- which keys the bar has and where, at widths from 320 to 951 points, and the
  bytes that each one sends, also when the program asks for application cursor
  keys;
- what a stored bar becomes, and when a held arrow repeats and stops;
- the height of the bar, and that the terminal ends where the bar begins;
- made touches on the bar (`TerminalKeyBarTouchTests`): the user's keys on the
  strip; an arrow held, lifted, slid off and cancelled, and one held while the
  app leaves the front or the bar goes; taps that come all at once because the
  app was busy; the strip beside the safe area of a phone on its side; the
  order of the keys in a right-to-left language;
- the two entries of the Attach menu and the picker that each one opens. The
  menu was not opened by a touch, and no photo or file was chosen.

Pictures of the bar, drawn on a Mac at seven widths, light and dark. And made
touches in a throwaway test that is not in the repository: a tap on esc, tab,
ctrl, the arrows and Dictate, and on each key of the first page but Paste; a
swipe across the strip.

None of this says how a finger feels on the keys, what the haptics are like,
or how the bar moves with the real keyboard.

## The checklist

**Everything below is unconfirmed on a device until a row has a build and a
result.** You need a server with tmux, a photo and a file on the phone, and a
hardware keyboard for K14.

### Keys

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| K1 | Open a session, phone upright | Two rows above the keyboard. Below: esc, tab, ctrl, ← ↓ ↑ →, Dictate, Attach, the keyboard key. Above: C-b, ^C, ^D, \|, ~, -, /, Paste, home, end, and two dots. Each key stands over a key of the keyboard's top row | | |
| K2 | Tap each key of the lower row at typing speed, then each of the upper row | One key for each tap, none missed and no neighbour hit. A light tap is felt each time. No keyboard click | | |
| K3 | At a prompt with a long line, hold ← for three seconds, then → | One at once, then after a short pause a steady run, about twelve a second. It stops when you lift, with nothing after it. Note whether the pace is right | | |
| K4 | Hold ↑ in the shell's history and slide the finger off the key. Hold it again and swipe up to the Home Screen, then come back | It stops both times, and does not go on when you come back | | |
| K4a | While much text runs through the terminal (`yes`, or a long build log), tap ← and → quickly, some of them twice in a row. Then C-b and one arrow in tmux. Then the same arrows on the Monitor's bar while its picture changes a lot | One arrow for each tap, however late it comes, and none goes on by itself | | |
| K5 | Tap ctrl, tap it again. Tap ctrl, then c on the keyboard while `sleep 100` runs | Lit, then dark. Then the sleep ends and ctrl goes dark | | |
| K6 | In tmux: C-b, then c on the keyboard. With two panes side by side: C-b, then tap ←. Then C-b, and hold ← | A new window. The pane on the left. Held, tmux may go on changing panes: it takes arrows that follow within half a second for repeats of the first (its `repeat-time`). Note whether that is in the way | | |
| K7 | Swipe the upper row, starting on a key. Swipe back | The other page: page up and page down. Neither swipe types anything. The dots follow | | |
| K8 | Open `vim` or `less`: the arrows, home, end, page up, page down, esc | Each does what it does there | | |

### Dictate, Attach, Paste, the keyboard

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| K9 | Tap Dictate and say a sentence | The dictation sheet, and the sentence in the terminal | | |
| K10 | Tap Attach, choose Photo Library and a photo. Again with Files and a file | A menu with both, then the picker. The path arrives in the terminal each time | | |
| K11 | Copy a text of two lines in another app and tap Paste | Both lines arrive once | | |
| K12 | Tap the keyboard key, then again | The keyboard goes and the bar stays at the bottom, above the home indicator, on its page. The terminal grows and nothing is hidden behind the bar. The keyboard comes back with the bar on it | | |
| K13 | Go to the second page. Turn the phone sideways, then upright | One row with a hairline between the ten keys and the pages; the terminal ends above it. The last key of the page ends where the terminal ends: nothing is drawn beside it, and a tap there does nothing. The keys you were looking at stay in view. Upright: two rows again | | |
| K14 | Connect a hardware keyboard. Type, and tap keys of the bar in between | The bar alone at the bottom. Both work, and the hardware keyboard needs no tap on the terminal afterwards | | |

### Looks and Settings

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| K15 | Settings, theme: light, dark. Then open a monitor and show its keyboard | The terminal's bar follows the theme and every key can be read. The Monitor's bar is dark in both. In the dark theme the two look alike | | |
| K16 | On the first build with this bar, on a phone whose bar was never changed: open Customize key bar | C-b, ^C, ^D, \|, ~, -, /, Paste, Home, End, Page Up, Page Down | | |
| K17 | The same on a phone whose bar had been changed | The keys chosen there in their order, without the ten that are always there | | |
| K18 | Customize key bar: move Paste to the front, remove ~, go back to the session. Quit the app and open it | The bar has both changes at once, from its first page, and still after the restart | | |
| K19 | Remove every key, look at the bar, then Reset to default | The ten keys alone in one row. Then both rows again | | |
| K20 | TestFlight builds, a meshyy session: an agent waits for an answer that the app offers as buttons | The buttons are above the bar. Neither covers the other or the terminal | | |

### VoiceOver and large text

| # | Do this | Expected | Build | Result |
|---|---|---|---|---|
| K21 | VoiceOver on: go through the bar, double-tap an arrow, ctrl, Attach | Each name from `docs/qa/voiceover-checklist.md`. One arrow. Ctrl is said to be selected. The menu opens and is read | | |
| K22 | VoiceOver on: the dots, then a swipe with three fingers on the upper row | "Key Page, 1 of 2", then 2 of 2 | | |
| K23 | An accessibility text size: hold a finger on ^C and on Dictate, then lift. Then hold ← | The keys keep their size. The key and its name show large in the middle of the screen. Note whether ← still repeats | | |
