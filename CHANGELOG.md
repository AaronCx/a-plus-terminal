# Changelog

Notable user-facing changes per release. Versions map to App Store releases;
unreleased work accumulates at the top.

## Unreleased

In the first build after 86:

- **Monitor: a Mac's video on a Wi-Fi that loses packets** (TestFlight builds,
  with "Encrypted (new)"). When a lot is lost twice within half a minute, the app
  asks the Mac for a lower data rate, once, without ending the video. The picture
  is a little coarser while things move, and it stays so until you connect again.
  And when a single packet is lost, only the part of the picture it belongs to
  waits for the Mac to send it anew. The rest goes on. Before, the whole picture
  stood still each time. So far this was tried with a Mac as the receiver, and not
  with an iPhone.
- **Monitor telemetry overlay** (TestFlight builds, Settings, Diagnostics). It
  says "low rate" once the app has asked for the lower data rate, and counts the
  pictures in which an old part was left standing for a loss.

In the first build after 85, App Store and TestFlight alike:

- **Terminal: the Monitor's key bar.** The bar above the keyboard is now built
  like the Monitor's. Its keys stand on the keyboard's own columns, larger and
  in fixed places. Ten are always there: Esc, Tab, Ctrl, the four arrows,
  Dictate, Attach (a photo or a file) and the keyboard key. The others are on
  pages above them that you swipe: C-b, ^C, ^D, |, ~, -, /, Paste, Home, End,
  Page Up and Page Down. A phone held upright shows two rows. Where the screen
  is wide enough, all of it is one row. In the light theme the bar is light.
  The large keys of the iPhone Duo's laptop pose have the same colours now.
- **Terminal: hold an arrow key of the bar and it repeats**, until you lift the
  finger or slide off the key. C-b goes with the first one only.
- **Monitor: one tap on an arrow key above the keyboard is one arrow**, also
  when the app is busy at that moment. Such a tap could count twice, and after
  two quick ones the arrow could go on by itself. So far this was tried with
  made touches on a Mac, and not on an iPhone.
- **Settings, Customize key bar** now chooses the keys on the pages and their
  order. A bar you had changed keeps its keys and their order. If you never
  changed it, you get the new keys.
- **Monitor: bringing the keyboard back.** On an iPhone Duo the row of keys was
  left alone at the bottom of the screen after the keyboard had been put away,
  and the keyboard button then did not bring the keyboard back. What led there
  was not observed. iOS can reopen a keyboard by itself, and the app would not
  have noticed; that would explain it, and the app no longer lets iOS do that.
  And once iOS reports that the row of keys is alone, with no hardware keyboard
  attached, the button says "Show Keyboard" and a press asks iOS for the
  keyboard anew. So far this was tried in tests, and not on an iPhone.
- **Select and copy text in the terminal by the word, the sentence or the
  paragraph**, also in tmux and in Claude Code. A long press marks the word under
  the finger, both ends have a handle to drag, and the menu makes a sentence, a
  paragraph or a line of it. The text comes out without the indentation, the
  frames and the pane beside it, and a paragraph that a program broke into rows
  comes out as one. So far this was tried with made touches on a Mac, and not on
  an iPhone.
- **A finger that moves sideways no longer selects in tmux.** With the mouse on,
  tmux took it for a drag, copied whole rows and replaced what was on the
  clipboard. Now nothing happens. The border between two panes that stand side by
  side can still be dragged, also from a cell beside it, and a mouse or trackpad
  drags as before. A program's own upright line that is as long as the screen
  still counts as such a border.

In the first build after 84:

- **Monitor: a Mac's video keeps moving when much changes at once** (TestFlight
  builds, with "Encrypted (new)"). A Mac then leaves parts out of some pictures,
  mostly in the lower half. The app took each of them for a loss: it stood still
  until the Mac had sent a whole new picture. Now it goes on, and the part that
  was left out shows what was there before until the Mac sends it, in tests with
  a Mac within about half a second.
- **Monitor telemetry overlay** (TestFlight builds, Settings, Diagnostics). It
  also counts the pictures that a Mac left a part out of.

In the first build after 83:

- **Monitor: hear the Mac** (TestFlight builds, with "Encrypted (new)"). While
  a Mac's screen arrives as video, the controls menu has a speaker. It is off
  in every monitor you open, until you tap it. The Mac's sound then plays on
  the iPhone, along with whatever else is playing there, for one monitor at a
  time. It pauses during a call, while you dictate, while the monitor's pop-out
  is paused, and in the background unless a pop-out is up, and then comes back.
  When you unplug your headphones it goes off, and so it does when iOS never
  reports the end of a call. The sound is played and nothing else: it is never
  recorded, stored or sent.
- **Monitor: a Mac's video on an uneven network** (TestFlight builds, with
  "Encrypted (new)"). On a weak Wi-Fi nothing arrives for about a tenth of a
  second, again and again, and then everything at once. The app then skipped
  about one picture in five and showed the others at an uneven pace. Now it
  holds them back a little and shows them at the pace at which the Mac took
  them. What you do shows up to about 0.12 seconds later for it, while the
  network is that uneven and for up to ten seconds afterwards. So far this was
  tried on recordings of two sessions, and not on an iPhone.
- **Monitor telemetry overlay** (TestFlight builds, Settings, Diagnostics). For a
  Mac's video it now also says how long pictures are held back, how late they
  come, the longest silence of the network, how many packets were lost, and how
  often a whole new picture was asked for, and why.

In the first build after 81, App Store and TestFlight alike:

- **Monitor: a Mac's picture no longer freezes.** In build 81 it could stand
  still for good after a second or two, when the Mac's pictures came faster than
  the network could carry them. When a computer falls silent the app now asks
  again by itself, and at once when you type or touch. (In TestFlight builds
  this was the setting "Same as other monitors".)
- **Monitor: a Mac's screen as video, at up to 60 pictures a second**
  (TestFlight builds, with "Encrypted (new)"). On the same network the app asks
  a Mac for what Apple calls High Performance: the ordinary picture comes
  first, and a moment later the encrypted video takes over. Where it cannot,
  over a tunnel or with a Mac that does not offer it, the ordinary picture
  stays. After a short gap in the network, or when the Mac's display slept, the
  video goes on by itself. Quality "Fast" shows no video. The request says
  nothing about your phone: no model, no iOS version, no name.
- **Monitor: stronger colours from a Mac** (TestFlight builds, with "Encrypted
  (new)"). A Mac sends its colours for a wide-colour screen; the app now shows
  them that way instead of a little dull.
- **SwiftTerm 1.21.0.** The terminal inside the app moves up from 1.13.0, with
  the fixes for the advisories its author published on 2026-12-01:
  GHSA-9jmh-5x69-6m2p, GHSA-45h2-xwcc-qjvw, GHSA-5f3c-w4m7-9mfw,
  GHSA-ggcc-64xw-85x4 and GHSA-4fp8-c22g-v2h2. One of them let a few bytes of
  output, from a server or in a file you looked at, end the app. Requests for a
  checksum of the screen are now refused.
- **Paste keeps several lines together.** When the program at the other end
  asks for it, as zsh, newer versions of bash, vim and coding agents do, the
  Paste key now marks the text as a paste, as Command-V and Paste in the edit
  menu already did. A shell shows the lines and waits for Return, where it used
  to run them one by one. **A line that you paste with its line end does not run
  by itself any more either.** Control characters stay out of such a paste, so
  pasted text cannot pass itself off as typing. Programs that do not ask get the
  text as before.
- **Scrolled up, you stay there.** New output no longer pulls the terminal back
  to the newest line. Typing, a key of the key bar, Paste and dictation do, and
  so do a new text size and opening the terminal again. One exception: after you
  scroll by a page with VoiceOver, new output still takes you back.
- **A tap is a left click** in programs that use the mouse, such as tmux, vim
  and htop. It used to arrive as a click of the middle button.
- **A swipe in a split tmux** scrolls the half under your finger, also when there
  is history above the screen.
- **More columns at some font sizes,** the standard size among them, because the
  width of a character is no longer always rounded up.
- **What you see:** the character under the cursor can be read, where it was
  gray on gray before; text in reverse video, such as the selected line of a
  menu, shows its bar; text can blink (not with Reduce Motion); symbols that
  were drawn as emoji are drawn as text.
- **Copying from a program to the iPhone** (OSC 52) works with more programs.
  No program can read your clipboard.
- **Hardware keyboard:** F10, F12 and Insert work, and Shift, Control and Option
  reach the program together with the arrow and function keys. Option with ← or →
  still jumps a word. Page Up and Page Down still do with Shift, Control, Option
  or Command what they do alone, and so does Command with an arrow, Home, End,
  Escape, Tab, forward delete or a function key, but once: they no longer repeat
  while you hold them.

In build 81, App Store and TestFlight alike:

- **Claude Code usage above the keyboard.** A line above the key bar shows how
  much of your five-hour and weekly limits is used, how full the context is,
  the model and the cost, and warns you from 90%. The numbers come from your
  own host: switch on "Claude Code usage" in the server's edit screen and add
  the short text from its set-up page to your status line script. Off by
  default, for each server. In tmux it follows the active pane. Where the app
  cannot tell which Claude Code is on screen, it can show the limits of another
  one, marked "Other session" and without a warning. An icon in the Live
  Activity can warn you too, if you allow it in Settings.
- **Monitor: a VNC client of our own.** Every monitor now connects with the
  app's own client in place of the third-party one. At Sharp and Balanced
  the colours are exact, where the old one could be slightly off. Pictures
  took 2.5 to 5 times the data of before in the one comparison so far, against
  a Windows server, so choose Fast on a slow connection; better compression
  is to come. Fast now shows fewer colours (16 bits a pixel, where it had 24
  before).
- **"This Computer Is" in the monitor form.** A new monitor asks whether the
  computer is a Mac or another computer (VNC). A Mac signs in with its user
  account and has no sign-in method to choose any more; for a Mac that you
  reach with a VNC password, choose Other computer (VNC). Monitors you have
  already saved keep their sign-in method.
- **The host's own pointer:** the old client followed the pointer when the
  host reported where it was. The new one does not read that report. The
  pointer still follows what you do here, and an SSH server linked to the
  monitor for its cursor still moves it when somebody moves the mouse over
  there. Few hosts send the report, and a Mac does not.
- **Very large screens:** a host whose whole screen has more than 40 million
  pixels, for example two 6K displays side by side, is refused with a message.
  The old client had no such limit.
- **Hosts that offer only MS-Logon II or only Tight's own sign-in** can no
  longer sign in: the old client knew these two, the new one does not. The
  Monitor says that the host offers no sign-in this app supports. Choose
  another sign-in method in the server's settings, for example a VNC password.
- **Your account's password stays home.** When the only sign-in the app can
  use with a host is a VNC password, and the monitor signs in with a name and
  a password, the app does not send that password any more. That includes a
  host that offers MS-Logon II beside its VNC password. The Monitor says so,
  and tells you what to choose in Edit Monitor if the saved password is a VNC
  password.
- **Monitor: one quiet reconnect, also when the host hangs up.** A host that
  closes a running session is reconnected to once. If it closes the new one
  soon after, the Monitor says so and waits for your Retry.
- **Monitor: Quality on a Mac.** After a change of quality, or when you open
  the same Mac again right away, the app waits up to a second before it
  connects. A Mac could hang up on an earlier connection, and the change of
  quality then ended in an error.
- **Preview:** the list of detected ports keeps refreshing when the host stops
  answering for a moment. It used to stop until you closed the sheet.

In the first build after 79, App Store and TestFlight alike:

- **Monitor: a live keyboard.** What you type reaches the remote computer as
  you press it, in place of the "Type on" sheet with its Send button. Above the
  keyboard sits a key bar: esc, tab, the arrows and ⌃ ⌥ ⌘ ⇧ (tap one for the
  next key or click, tap it twice to lock it), and pages of shortcuts, F1 to
  F12, navigation keys, secure typing for passwords, and Dictate. A hardware
  keyboard types straight into the remote computer too. Held keys repeat, and
  nothing stays pressed over there when you leave.
- **Monitor: trackpad or touch.** With Control on, the screen is now a trackpad
  for a monitor that signs in with the macOS login: a finger moves the pointer
  from where it is, and a tap clicks where the pointer is, **not where you tap,
  as it did before**. Touch, which clicks where you tap, is one choice away in
  the pointer menu and stays the default for other computers. In both, two
  fingers tap to right-click and drag to scroll, and a pinch zooms. Zoomed in,
  the picture follows the trackpad's pointer.
- **Monitor: the whole screen.** The title bar is gone. A small pill floats in
  a corner, fades after three seconds, and can be dragged to another corner. It
  holds Back to Sessions and Disconnect, the keyboard, Control and
  the pointer mode, Quality, and the pop-out. A monitor still opens view-only.
- **Windows and Linux monitors:** "⌘ sends Ctrl" in the monitor's edit screen,
  on by default unless it signs in with the macOS login. The key bar then shows
  Ctrl, Alt and a Windows key, and Ctrl shortcuts.
- **iPhone Duo laptop mode: a keyboard in the Monitor.** Half-folded on a
  table, the Monitor draws a full Mac keyboard below the fold, with a trackpad
  under it: a row of shortcuts that turns into F1 to F12, the number row, the
  letters, and fn, ⌃, ⌥, ⌘, the space bar and the arrows. Keys go down and up
  with your fingers and repeat while held. A modifier you hold works with the
  keys and the trackpad; tap it for the next key, tap it twice to lock it. The
  system keyboard never covers it, and the pill has no keyboard item there. A
  Windows monitor gets ctrl, alt and a Windows key. View-only, the keys are
  dimmed and "Turn On Control" sits in the trackpad's place. Folding and
  unfolding keep the zoom and the place in the picture; with the pointer low
  on the picture, the fold moves the picture just enough to keep it in view.
  A remote screen taller than it is wide can need more than the largest zoom
  in the half-height pose; it then shows a little smaller there, and stays
  that size when you unfold.

The rest is compiled out of the 1.0.4 and 1.0.5 App Store builds; TestFlight
builds from `develop` carry it.

- **Monitor: encrypted Screen Sharing for Macs (diagnostics).** Settings →
  Diagnostics → Mac monitor backend → Encrypted (new) asks a Mac for Apple's
  own Screen Sharing sign-in and an encrypted session. A computer that has
  never proved who it is may not offer them: the Monitor may then go on with
  plain VNC, not encrypted, your password goes to that computer, and the
  Monitor says so. Session → Standard in Edit Monitor rules that out. Off by
  default; TestFlight (beta) builds only.

- **Monitor: FPS counter (diagnostics).** Settings → Diagnostics → FPS counter
  shows in a corner of the Monitor how many new pictures a second reach your
  screen. A computer sends pictures only when something changes there, so a
  still screen shows 0. Off by default; TestFlight (beta) builds only.

- **Scroll trace (diagnostics):** Settings → Diagnostics → Scroll trace
  records, on this iPhone only, how each recent swipe was routed and what it
  sent, so a scroll that goes dead can be shared (share sheet or your
  server's inbox) and diagnosed. TestFlight (beta) builds only, on by
  default there; compiled out of App Store builds along with meshyy. (#155)
- **meshyy transport (opt-in, beta):** a session can run over meshyy, a
  clean-room resumable terminal transport — a dropped connection resumes
  where it left off instead of reconnecting into a fresh shell. Typing
  `exit` closes the tab like a real terminal, and a resumed terminal
  re-learns the running program's input modes after an auto-resume. While
  an agent waits, a one-tap palette answers it, and tapping an agent
  notification no longer races a meshyy connect into a crash. Off by
  default. (#135, #137, #138, #142, #145; first tried in #131 and #132,
  which #133 reverted)
- **Agent notifications:** the phone tells you when an agent asks for
  you — only when the agent itself signals it (the terminal bell, or an
  OSC 9 / OSC 777 / OSC 7501 notification sequence), never by guessing
  from its output, so leaving the app no longer produces a notification.
  Claude Code needs one setting on the server, which a one-time card
  (also in Settings → Notifications) shows with a Copy button; Settings
  also sends a test notification. A ring you have already seen stays
  quiet until you answer, and a custom agent's bell or notification
  sequence reaches your phone like a built-in's. Notifications arrive only
  while a+Terminal is still running: briefly after you leave it, or while a
  pop-out keeps it running. A pop-out of a session's terminal mutes that
  session, since you are already watching it. Claude Code's "finished"
  ring comes about a minute after a turn, so it usually arrives only while
  a pop-out keeps the app running. (#139, #143, #149, #160, #161)

## 1.0.5 (build 79) — in TestFlight, not yet submitted

- **Smoother Monitor:** the remote screen is drawn with Metal straight from
  the received picture, at your display's rate, so it keeps up with
  scrolling and dragging on the remote machine instead of lagging behind,
  and a frame never shows half of one update and half of the next. Zooming
  in stays sharp, up to full resolution on a 5K screen. (#168)
- **Quality per monitor:** each monitor has a Quality setting (Sharp,
  Balanced or Fast) in its edit screen. Sharp uses more data for a crisper
  picture; Fast suits slow connections. Changing it on an open monitor
  reconnects it with the new setting. (#168)
- **iPhone Duo laptop mode:** set an iPhone Duo on a table half-folded and
  a+Terminal turns into a laptop. In a terminal, the session sits above the
  fold and the keyboard below; with a hardware keyboard, a key palette (esc,
  tab, ctrl, C-b, Dictate and the arrows) replaces the software keyboard.
  In the Monitor, the remote screen sits above the fold and a trackpad
  below: drag to move the pointer, tap to click, two-finger tap to
  right-click, two-finger drag to scroll, and tap then drag to drag.
  Settings → Display → "Laptop layout when half-folded" turns it off.
  (#170, which includes the trackpad despite its title)

## 1.0.4 (build 78) — 2026-10-25

- **Custom agents:** Settings → Agents lets you create your own agent for
  any command-line tool, with its own icon from Photos or Files: a+Terminal
  recognizes it from the command name or what it prints when it starts, and
  shows it on the session, the Live Activity and the Dynamic Island like a
  built-in. Agents export and import as JSON; your icons stay on your
  device. (#161)
- **Agent icons:** agents get icons on session rows, the Live Activity and
  the Dynamic Island, with an original doodle-style set as the default.
  Any agent's icon can be replaced with your own image, including files
  still in iCloud Drive, and it is sized to fit the Dynamic Island. A
  toggle in Settings turns the icons off. (#143, #144, #145, #146, #147,
  #148, #161)
- **Agent status at a glance:** the session list says when an agent is
  waiting for you, and each server shows how many are waiting. Agents are
  recognized from what is on screen, so Claude Code is now named inside
  tmux, and Claude Code's busy footer ("esc to interrupt") keeps a silent
  tool call from reading as waiting. (#140, #143, #160, #161)
- **Sessions widget:** a Home Screen widget that lists live sessions and
  saved servers: it opens exactly the session it shows, or starts a session
  on a saved server in one tap. (#135, #136)
- **Live Activity order:** with several sessions open, the Live Activity
  lists them in the order you opened them, first at the top, and tapping
  the compact Dynamic Island opens that first session. (#135)
- **iPhone Duo:** built with Xcode 27.1 and the iOS 27.1 SDK, which iPhone
  Duo needs to run an app full screen; 1.0.3 was built with the iOS 26 SDK.
  (d4f42a9, 5ddf139)
- **Fixes:** returning from a preview refocuses the terminal program
  (#136); a swipe near the bottom of the screen no longer switches tmux
  windows (#147); dictation's Insert + Return, and auto-send after
  silence, now press Return, so dictated answers submit in agent prompts
  and other full-screen apps (#135); closing a session while it is still
  connecting also closes the SSH connection it was opening (#135).

## 1.0.3 (build 43) — 2026-08-01

- **Preview pop-out and console:** a preview can now be popped out into the
  same floating window the Monitor uses — which is also the only way to keep
  it running while you're in another app, since the tunnel lives only as long
  as a+Terminal does. And because a phone has no developer tools, Settings →
  Preview can mirror the page's `console.log` into a pane inside the sheet.
  That one is off by default: it's the only part of Preview that injects
  anything into your page. Captured lines stay in memory and are discarded
  when the sheet closes.
- **In-app localhost preview:** a dev server running on the machine you're
  SSH'd into can now be viewed inside a+Terminal. Tap a `http://localhost:…`
  link in the terminal, or pick a port from the preview sheet — a+Terminal
  detects them from what your server printed and from what's actually
  listening — and the port is forwarded over the SSH connection you already
  have. Hot reload and WebSockets work, because the tunnel carries raw bytes
  instead of rewriting the page. Previously such a link opened in Safari,
  where `localhost` meant the phone and the load simply failed.
  Loopback-only and foreground-only by design: the listener on the phone is
  bound to `127.0.0.1` so nothing else on your network can reach it, the
  preview refuses to navigate anywhere that isn't loopback, and it keeps no
  cookies or site data.
- **Floating pop-out (Picture-in-Picture):** pop a Monitor (VNC) screen out
  into a small floating window to keep watching your Mac while you use other
  apps — the window shows live video of the screen. Tap it to jump back in;
  the system pause button freezes it. (A connected terminal session can also
  be popped out as a view-only surface.) Off by default (Settings →
  Pop-Out), with an optional auto pop-out on app switch. Never interrupts
  your music.
- **Monitor cursor bridge:** link a monitor to the same machine's saved SSH
  server and the remote pointer's real position streams over SSH — the
  cursor now tracks the physical mouse and anything running on the Mac, not
  just your own taps (macOS screen sharing reports nothing about the cursor,
  so this is the only way to show it). Optional; nothing changes if unlinked.
- **Monitor Control mode:** an opt-in toggle turns the view-only monitor
  into a remote control — tap to click, drag to drag, long-press to
  right-click, plus a keyboard sheet (secure text entry, Return/Esc/Tab/
  Delete) that can type a password into a locked Mac's login screen.
  View-only remains the default; nothing is ever sent until you enable it.
- Monitor (VNC): the remote mouse cursor is now visible, drawn by the app
  at the position your touches drive (macOS never draws a cursor into
  screen-sharing streams — verified against a real host; servers that
  report cursor position are also supported).
- **Monitor (VNC, beta):** a view-only window onto your own computer's screen
  sharing. macOS (ARD) authentication lands straight on the desktop; classic
  VNC password and no-auth servers are supported too. Pinch-zoom and pan;
  the same pop-out monitoring works on the remote screen. No keyboard,
  pointer, or clipboard data is ever sent to the host, and the connection
  goes only to the host you enter (use Tailscale or an SSH tunnel as
  transport — classic VNC's own encryption is weak).

## 1.0.2 (build 29) — 2026-07-13

- Settings shows the app version and build.
- Live Activity: recovers from system-ended activities without an app
  restart; proactive background wind-down no longer races the expiration
  watchdog.
- Discovered servers connect over VPN/LTE via candidate-host fallback.

## 1.0.1 (build 22) — 2026-07-04

- Live Activity persists paused sessions until the session closes.
- Path-aware reconnect, host-key review + explicit re-pin flow, Bonjour
  hostname support, App Intents ("Connect to Server", "Wake Server"),
  ECDSA key import/auth/export.

## 1.0 (build 18) — 2026-06-27

- Initial App Store release.
