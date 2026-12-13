# VNC performance test server

A reproducible VNC server for measuring the Monitor (PR A in the 1.0.5 work):
TigerVNC in a container, showing a deterministic animation, reachable only on
this machine's loopback, with no password and no account behind it. It exists
so that frame telemetry and capture checks can be repeated without a real
desktop, a console session or a credential.

It is a stand-in. Read [What it does not tell you](#what-it-does-not-tell-you)
before quoting a number from it.

The same server has a second role for the remote keyboard's live tests: with
`--role keys` it runs a key recorder in place of the animation. See
[Key recorder role](#key-recorder-role). Everything else in this file is
about the default role, `perf`.

## Commands

Docker has to be running. Nothing else is installed on the host.

```sh
scripts/vnc-perf/serve.sh start                 # 1920x1080 on 127.0.0.1:5901
scripts/vnc-perf/serve.sh start --geometry 5120x2880 --port 5902 --name aplus-vnc-perf-5k
scripts/vnc-perf/serve.sh status
scripts/vnc-perf/serve.sh logs                  # add --name NAME, -f to follow
scripts/vnc-perf/serve.sh stop                  # the default instance
scripts/vnc-perf/serve.sh stop --name aplus-vnc-perf-5k
scripts/vnc-perf/serve.sh stop --all            # every instance this script made
```

`start` options:

| Option | Default | Meaning |
|---|---|---|
| `--geometry WxH` | `1920x1080` | Framebuffer size. |
| `--port N` | `5901` | Port on `127.0.0.1`. |
| `--name NAME` | `aplus-vnc-perf` | Container name; one per instance. |
| `--frame-rate HZ` | `60` | TigerVNC's frame clock (`-FrameRate`). See [Frame clock](#frame-clock-60-or-120). |
| `--netem '<args>'` | off | `tc netem` arguments for the container's `eth0`. An empty or blank value means off. See [Emulated link](#emulated-link). |
| `--role perf\|keys` | `perf` | What the server shows: the animation, or the key recorder. See [Key recorder role](#key-recorder-role). |
| `--control-port N` | `--port` plus 1000 | Role `keys` only: the key recorder's control port on `127.0.0.1`. |

What `start` does:

- Builds the image `aplus-vnc-perf:latest` if it is missing or if `Dockerfile`,
  `entrypoint.sh`, `workload.py` or `keyrecorder.py` changed since it was
  built. Both roles run from the one image.
- Runs the container detached with the RFB port published on `127.0.0.1` only,
  and checks afterwards that Docker really bound it there.
- Returns once the port answers with an RFB banner (`RFB 003.008`) and the
  workload has logged that it is running. If that does not happen within about
  60 seconds it prints the container's log, removes the container and exits 1.
- Run again with the same options, it reports "already running" and changes
  nothing. Run with different options, it replaces the instance.

The script only touches containers that carry its own label
(`aplus-vnc-perf=1`). A container of the same name that it did not create makes
`start`, `stop` and `logs` fail without touching it.

An instance stops by itself when the server or the workload exits. `status`
then lists it as `exited`, published `nowhere`, and its log ends with the
reason:

```
$ scripts/vnc-perf/serve.sh status
aplus-vnc-perf: exited, 1920x1080 at 60 Hz, published nowhere, banner none, netem off
$ scripts/vnc-perf/serve.sh logs | tail -1
entrypoint: a process exited (status 143); stopping
```

To connect a client: host `127.0.0.1`, port `5901`, no credentials. The server
offers only RFB security type 1 (None). The iOS Simulator shares the Mac's
network stack, so the same address works from an app running in it.

## What the workload shows

`workload.py` is the only X client: no window manager, no desktop
environment. It loops two phases of 600 frames each, which is 10 seconds each
at its 60 Hz target:

1. **Scroll** (frames 0 to 599). A browser-like window with a static toolbar.
   Under it a long article scrolls up by a fixed 12 pixels per frame (720
   pixels per second): dense anti-aliased text, wide photographs, a
   photograph beside a text column, and a monospaced code block.
2. **Drag** (frames 600 to 1199). A desktop with a photographic wallpaper, a
   menu bar, a dock and icons, all static. A window (title bar and a
   photograph, 66% by 50% of the screen, so a third of its area) moves on a
   circle, one turn every 150 frames.

The photographs are generated in the script from a fixed seed: gradients,
colour waves, hard-edged ridges and grain, with far more than 256 colours in
any strip. Nothing is downloaded.

At 2160 rows and above everything is drawn at twice the size (24 pixels per
frame, 30-pixel body text), so the 5120x2880 instance has crisp text for the
zoom-sharpness check.

The picture depends on the frame index only, not on the clock. If the server
cannot keep up, the animation slows down; it never skips. The achieved rate is
logged once per phase:

```
$ scripts/vnc-perf/serve.sh logs | grep 'workload: loop' | tail -2
workload: loop 2 scroll: 600 frames in 10.00 s = 60.0 fps, longest frame 27.1 ms
workload: loop 2 drag: 600 frames in 10.00 s = 60.0 fps, longest frame 26.2 ms
```

### Frame marker

Top-left corner. Sizes are for 1920x1080; double them at 5120x2880.

| Element | Where | Meaning |
|---|---|---|
| Stripe | x 0 to 7, full height | Colour = lowest octal digit of the frame index. |
| Four cells | 24 px squares at x 14, 44, 74, 104; y 6 to 29 | The four octal digits of the index, most significant first. |
| Number | right of the cells | The index in decimal, 0000 to 1199, then the phase name and the loop count. |

A digit is a colour whose red, green and blue are fully on or fully off:
red = 4, green = 2, blue = 1. So 0 is black, 1 blue, 2 green, 3 cyan, 4 red,
5 magenta, 6 yellow, 7 white. To decode a pixel from a lossy capture,
threshold each channel at half.

Both scenes and the marker are items of one Tk canvas, and Tk puts a redrawn
canvas on screen with a single X request. The VNC server cannot sample half of
it. So in every update the server sends, the stripe has one colour from top to
bottom, and stripe, cells and picture belong to the same frame. That gives two
checks on a capture of the client:

- **Tear:** the stripe shows two colours along its height, or the stripe, the
  cells and the picture disagree. The client presented a framebuffer update
  that it had only partly applied.
- **Skipped frame:** consecutive captured frames differ by more than one index.
  This one needs care, because the server skips some itself; see the next
  section.

## Frame clock: 60 or 120

TigerVNC samples the screen on its own clock and sends what changed since the
last sample. With `-FrameRate 60` that clock is not synchronised with the
workload's 60 Hz, and when the encoder is busy a sample is late and picks up
two workload frames at once. The client then never receives the first of the
two. Measured on loopback at 1920x1080 with one full-screen Tight client: the
server delivered between 56 and 60 frames per second in the scroll phase and
59 to 60 in the drag phase, depending on the run.

`--frame-rate 120` makes the server sample twice per workload frame. The
update rate stays 60 per second, because the workload only changes 60 times a
second, but almost no frame is merged (3 of 656 in one run, against 38 of 562
in a comparable run at 60).

Use the default for a server that behaves like a stock TigerVNC. Use
`--frame-rate 120` when the check is "the client shows every frame the
workload drew".

## Which encodings were used

TigerVNC picks encodings from the client's `SetEncodings` list; no server flag
forces one. A client that lists Tight and a JPEG quality level gets Tight with
JPEG rectangles for this content. The server proves it itself: when a client
disconnects it logs per-encoding totals for that connection.

```
$ scripts/vnc-perf/serve.sh logs | grep -A14 'Framebuffer updates'
 EncodeManager: Framebuffer updates: 9412
 EncodeManager:   Tight:
 EncodeManager:     Solid: 50.217 krects, 91.2596 Mpixels
 EncodeManager:            784.641 KiB (1:455.076 ratio)
 EncodeManager:     Bitmap RLE: 979 rects, 5.25618 Mpixels
 EncodeManager:                 33.3809 KiB (1:615.426 ratio)
 EncodeManager:     Indexed RLE: 15.277 krects, 18.3775 Mpixels
 EncodeManager:                  3.50905 MiB (1:20.028 ratio)
 EncodeManager:   Tight (JPEG):
 EncodeManager:     Full Colour: 38.518 krects, 1.17032 Gpixels
 EncodeManager:                  384.606 MiB (1:11.6089 ratio)
 EncodeManager:   Total: 104.991 krects, 1.28521 Gpixels
 EncodeManager:          388.914 MiB (1:12.6092 ratio)
```

How to read it:

- `Tight (JPEG): Full Colour` counts the Tight rectangles sent as JPEG. If
  that block is missing, the client did not send a JPEG quality level or did
  not list Tight.
- `Tight: Solid` is Tight fill. `Bitmap RLE` and `Indexed RLE` are Tight
  palette rectangles compressed with zlib.
- A block headed `Raw`, `ZRLE`, `Hextile` or `CopyRect` means the client
  negotiated something else.

With JPEG on, TigerVNC sends almost all of this workload as JPEG, text
included: it switches a strip to JPEG as soon as it holds more than 96
colours, and anti-aliased text does.

## Numbers measured while building this

One Apple-silicon Mac, Docker Desktop, loopback. The client was a throwaway
script, not the app: it did the None handshake, sent the part of the app's
encoding list that changes what TigerVNC sends (CopyRect, Tight, Raw, LastRect,
Cursor, compression level 5, JPEG quality 6), asked for the next update as soon
as it had read the previous one, and skipped the payloads without decoding
them. Its rectangle counts matched TigerVNC's own totals exactly.

| Instance | Phase | Frames delivered per second | Pixels per frame update | Stream | Container CPU |
|---|---|---|---|---|---|
| 1920x1080, 60 Hz clock | scroll | 56 to 60 | 1.3 Mpixel, about 550 kB | 31 to 33 MB/s | 55 to 59% of one core |
| 1920x1080, 60 Hz clock | drag | 59 to 60 | 0.7 Mpixel, about 105 kB | 7.5 MB/s | 26 to 54% |
| 5120x2880, 60 Hz clock | scroll | 18 to 19 | 8.8 Mpixel, about 1.9 MB | 33 to 37 MB/s | about 90% |
| 5120x2880, 60 Hz clock | drag | 25 to 31 | 5.0 Mpixel, about 510 kB | 13 to 16 MB/s | about 90% |

- At 1920x1080 the workload itself held 60.0 fps in every run, with and
  without a client.
- At 5120x2880 it holds 60 fps with no client attached. With a full-screen
  client the server's single thread is saturated and the animation slows to
  about 30 fps in the scroll phase and 47 in the drag phase, so a phase lasts
  longer than 10 seconds. The 5K instance is for sharpness and as a stress
  case, not a 60 Hz source.
- Memory: about 200 MiB at 1920x1080, about 1 GiB at 5120x2880.

### Updates are not frames on this server

After it has sent a region as JPEG, TigerVNC re-sends the parts that stopped
changing at top JPEG quality ("lossless refresh"), in very small updates,
whenever a request arrives and no new frame is ready. A client that requests
again immediately therefore receives several hundred tiny extra updates per
second: in the runs above, about 180 per second in the scroll phase and 575 in
the drag phase at 1920x1080, on top of the 60 that carry a frame.

So a count of `FramebufferUpdate` messages per second is not a frame rate
here. The updates that carry a new frame are the ones with a rectangle
touching the stripe (x below 8, or below 16 at 5K). There is no server option
to turn the refresh off.

## Emulated link

```sh
scripts/vnc-perf/serve.sh start --name aplus-vnc-perf-slow --port 5903 \
  --netem 'delay 40ms rate 20mbit'
```

This works on Docker Desktop. The container gets `NET_ADMIN` and the script
runs `tc qdisc replace dev eth0 root netem <args>` in it. Checked with
`delay 40ms rate 20mbit`: the banner took 87 ms to arrive instead of 1 ms, a
request-and-reply loop dropped from 60 to 23 round trips per second, and the
Tight stream was held to about 2 MB/s.

What it shapes, and what it does not:

- Only what the container sends, so server to client. `delay 40ms` adds 40 ms
  to the round trip, not 80. Requests and input events from the client are not
  delayed.
- The shaped hop is inside Docker's virtual machine. The client's own TCP
  connection still ends at Docker's port forwarder on loopback, so packet loss
  shows up as stalls in the byte stream, never as loss on the client's socket.
- With a delay, TigerVNC's small refresh updates compete with frames for the
  client's requests, and the frame rate falls further than the delay alone
  explains (9 frames per second in the drag phase in the check above).

## Key recorder role

`--role keys` starts the same server with `keyrecorder.py` as its only X
client, in place of the workload. It is for the remote keyboard: a test sends
key and pointer events through a VNC client and then asks the recorder what an
X program on the host received. Nothing in CI starts it.

```sh
scripts/vnc-perf/serve.sh start --role keys --name aplus-vnc-keys --port 5902 --geometry 1280x800
scripts/vnc-perf/serve.sh stop --name aplus-vnc-keys
```

Give it a `--name` and a `--port` of its own, as above: with the defaults it
would replace a running `perf` instance.

The recorder opens one full-screen window (plain dark grey: that is the whole
picture a client sees), takes the keyboard focus, and records every key press
and release, every button press and release and every pointer motion. It is
our own program against the X library that the image already has; nothing is
installed for it. `start` returns once the RFB banner is there, the log says
`keyrecorder: running` and the control port answers.

### Control port

A second port, published on `127.0.0.1` only and checked like the first:
`--control-port N`, by default the VNC port plus 1000 (6902 above). Inside the
container it is 5999.

One command per connection. Send one line, then read until the recorder
closes the connection. Every line of a reply is one JSON object, and the last
one has `"ok"`: `true`, or `false` with an `"error"`.

```
$ printf 'STATE\n' | nc 127.0.0.1 6902
{"ok":true,"keys_down":[],"key_names":[],"pointer":{"x":640,"y":400,"buttons":[]},"mask":0,"lock":false,"indicators":0,"layout":null,"size":[1280,800],"events":0,"dropped":0}
```

| Command | Does | Reply |
|---|---|---|
| `RESET` | Empties the record. | `{"ok":true,"reset":N}`, N being how many entries it forgot. |
| `MARK <text>` | Puts a marker into the record, so that a test can tell its steps apart. | `{"ok":true,"n":N}`, the marker's number. |
| `DUMP` | Returns the record so far. | One object per entry, oldest first, then `{"ok":true,"count":N,"dropped":D}`. |
| `STATE` | Asks the X server what is down now. | One object; its fields are below. |
| `LAYOUT <name>` | Gives the X server another keyboard layout, with `setxkbmap`. The name must be `us`, `de`, `fr` or `gb`. | `{"ok":true,"layout":"de"}` |

Anything else is answered with `"ok":false`: an unknown command, an argument
where none belongs, a layout off the list, a line longer than 4096 bytes. A
client that sends no whole line within five seconds is dropped.

An entry of the record:

| Field | In | Meaning |
|---|---|---|
| `n` | every entry | Its number, from 1 after a `RESET`. |
| `ev` | every entry | `KeyPress`, `KeyRelease`, `ButtonPress`, `ButtonRelease`, `Motion` or `Mark`. |
| `time` | events | The X server's time stamp, in milliseconds. |
| `x`, `y` | events | Where the pointer was, in screen pixels. |
| `state` | events | The modifier and button bits just before the event. |
| `keycode` | key events | The server's key code. |
| `keysym`, `name`, `text` | key events | What an X program makes of the event: the keysym (a string such as `"0xffe1"`), the X library's name for it (`Shift_L`), and the text the key types. |
| `map` | key events | The keysyms the server's key map holds for that key code, read when the event was. |
| `button` | button events | 1 left, 2 middle, 3 right, 4 and 5 the wheel up and down, 6 and 7 the wheel left and right. |
| `text` | `Mark` | The marker's text. |

`STATE` answers with `keys_down` (the key codes the server holds as pressed),
`key_names` (the first keysym of each, by name), `pointer` (`x`, `y` and the
`buttons` that are down, of 1 to 5), `mask` (the modifier and button bits as
the server reports them), `lock` (the Lock bit of `mask`, which is Caps Lock
on this server), `indicators` (the keyboard's indicator bits; bit 0 followed
Caps Lock in every check), `layout` (the last `LAYOUT`, or `null` for the
server's own default), `size`, `events` (entries in the record) and `dropped`.
The record keeps the newest 200,000 entries.

Bits of `state` and `mask`, as this server was seen to set them: Shift 1,
Lock 2, Control 4, Alt 8, and buttons 1 to 5 as 256, 512, 1024, 2048 and 4096.
For any other modifier, press it alone and read which bit appears.

### Using it in a test

- **Wait for what you sent.** Events travel from the VNC client to the server
  and from the server to the recorder. A command answers with everything the
  server had delivered by then, which need not yet include what a client
  wrote a moment ago. The server handles one client's messages in order, so a
  dependable way is to send a pointer move to a position used for nothing
  else after the keys, and to poll `DUMP` until that motion is the newest one.
- **Two layers.** `keycode` and `state` are what the server delivered.
  `keysym`, `name` and `text` are what an X program makes of it. Assert on
  the second for "what was typed" and on the first for "nothing made up by
  the server": this server corrects a client by pressing keys of its own, and
  those presses are in the record like any other. A capital letter sent with
  no Shift, for one, arrives behind a `Caps_Lock` press and release that the
  client never sent, and leaves `lock` set.
- **Start a fresh instance for each run.** For a keysym its layout lacks, the
  server adds a key to its key map and keeps it. It has room for about twenty
  (seen once, with 300 different characters: the first 20 arrived and the
  rest were dropped). `RESET` empties the record, not the key map.
- **The key map changes under the recorder.** It follows every change the
  server announces before it looks the next key up, so the first press of a
  newly added key has its keysym, name and text like any other.
- **Send one ordinary key first.** When the very first key event of a freshly
  started server is a keysym its layout lacks, the key arrives with no keysym
  at all (`"keysym":"0x0"` and an empty `map`): the server logs that it added
  a key, and its key map does not hold it. An X program types nothing for
  it. Any key event before it cures that (a tap of Shift is enough; a button
  click is not), and so does sending the keysym a second time. Seen in each
  of seven fresh starts that began with such a key, for a Latin-1 value and
  for a Unicode keysym alike, and in none of eight that began with an
  ordinary key.
- It says nothing about a Mac, about Windows or about a device.

## What it does not tell you

- **It is not Safari and not a real window drag.** The scroll is a canvas
  moving at constant speed and the "window" is a rectangle in the same canvas.
  A real page has video, animations, momentum and a compositor.
- **It is not macOS Screen Sharing and not TightVNC on Windows.** Those
  servers choose other encodings, pace updates differently and do not send
  refresh updates. Numbers for them come from them.
- **There is no CopyRect.** The dragged window is not an X window, so TigerVNC
  sees changed pixels, not a move.
- **Loopback numbers.** The Simulator shares the Mac's network stack, so a run
  from the Simulator has no Wi-Fi, no router and no tunnel in it. It measures
  what the client can decode and present on an unconstrained link, with
  Docker's port forwarder in the path. Label such numbers "simulator,
  loopback".
- **An emulated link is not Tailscale.** `--netem` has no WireGuard, no relay
  fallback, no MTU change and no radio. Label its numbers "emulated link" and
  give the arguments.
- **Ten seconds is nominal.** A phase is 600 frames. It lasts 10 seconds only
  while the workload holds 60 fps; check the log.
- **The server skips frames too.** See [Frame clock](#frame-clock-60-or-120).
  A missing index in a capture is the client's fault only if the server
  delivered it.
- **The pointer is in the picture.** The server draws its pointer, a black
  arrow with a white outline about 10 by 16 pixels, into the picture it
  sends. It starts at the centre of the screen and moves to wherever a
  client's PointerEvent puts it.
  - A client that asks for the Cursor pseudo-encoding (the app does) is sent
    an empty cursor shape and still gets the arrow in its picture. Once that
    client has sent a PointerEvent of its own, anywhere, the arrow is gone
    from its picture, and the cursor shape is still empty: there is nothing
    for a client-side cursor overlay to draw on this server.
  - A client that does not ask for Cursor always gets the arrow.
  - The first update of a connection sometimes comes without the arrow (3 of
    12 connections in one check), so a first frame can differ in that patch
    from a later frame with the same index.

  So a view-only client has the arrow over the middle of its picture. Keep
  that in mind when judging sharpness there, or send one PointerEvent first.
- **Raw at 5120x2880 does not work.** TigerVNC 1.13 closes the connection
  when one update needs more than 32 MiB (`BufferedOutStream overrun` in the
  log). A full 5120x2880 frame is 59 MB at 32 bits per pixel, so a client
  that negotiated Raw is disconnected on its first full-screen update. The
  app is not affected: it lists Tight, and its 5K updates are about 2 MB. A
  capture tool that decodes pixels the simple way has to list Tight as well,
  or ask for part of the screen (the left 2048 columns, 23.6 MB, work).

## Safety

- No password: anything running on this Mac can connect while an instance is
  up. Nothing off this Mac can, because the port is bound to `127.0.0.1`.
- The container holds no secret, no SSH and no other service. It runs as an
  unprivileged user with every capability dropped, except `NET_ADMIN` when
  `--netem` is used.
- Keyboard and pointer events from clients are accepted. Nothing in the
  workload reacts to them. The key recorder writes them down and does
  nothing else with them.
- The key recorder's control port is as open as the VNC port: anything on
  this Mac can use it while an instance runs, and nothing off this Mac can.
  It carries no secret and does five things: empty the record, mark it,
  return it, report what is down, and pick one of four keyboard layouts.

## Files

| File | Role |
|---|---|
| `serve.sh` | Start, stop, status, logs. The only file to run. |
| `Dockerfile` | Ubuntu 24.04 with `tigervnc-standalone-server`, `python3-tk`, DejaVu fonts and `iproute2`. |
| `entrypoint.sh` | Runs inside the container: starts `Xtigervnc`, then the role's one X client. |
| `workload.py` | Role `perf`: the animation and the frame marker. |
| `keyrecorder.py` | Role `keys`: the key recorder and its control port. |

A rebuild leaves the previous image untagged. `docker image prune` removes
those.
