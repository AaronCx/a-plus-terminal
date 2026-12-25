# Monitor performance (VNC)

How fast the VNC Monitor receives, decodes and draws frames, before and after
PR A of 1.0.5, and how our own VNC client compares with the third-party one
(RoyalVNC) it replaced on 2026-12-21. Three kinds of numbers live here, and
the sections on RoyalVNC stay as they were measured:

- **Simulator numbers** (sections 2 to 4, and 7) come from a local test
  server. They show what the client can decode and draw. Every one is
  labelled "simulator".
- **Device numbers** (section 5) come from the iPhone and real servers. None
  exist yet. They were once the condition for removing RoyalVNC; the owner
  decided on the removal without them on 2026-12-21 (section 8).
- **Windows numbers** (section 8) come from a real Windows VNC server and both
  clients outside the app. No phone took part.

## 1. What this measures and how

### The overlay

- Settings → Diagnostics → **Monitor telemetry overlay**.
- Beta builds only. It is compiled into the TestFlight beta build (the
  `aPlusTerminal` scheme) and compiled out of the App Store build
  (`aPlusTerminalAppStore`).
- When it is on, a small panel on the Monitor screen shows the numbers for
  the last second. They are measured on the phone and nothing leaves it.
- **FPS counter**, the switch above it, shows only the panel's "presented fps",
  as one number. With both on, the Monitor shows the panel. On a still screen a
  Mac's video goes on with some 40 pictures a second, each like the one before,
  so a number below 60 is no fault there.
- The panel's last line shows the framebuffer size, the monitor's Quality preset and
  the backend that is running: `vnc`, or `screen-sharing` for a Mac monitor
  when Settings → Diagnostics → **Mac monitor backend** is Encrypted (new)
  (beta builds only; it applies at the next connect). Until build 80 it read
  `royalvnc` or `plusrfb`, and the logs of section 7 do.

### The test server

`scripts/vnc-perf/serve.sh` runs TigerVNC in a container on this Mac's
loopback, with no password, showing a fixed animation. Its
[README](../../scripts/vnc-perf/README.md) says what it does and what it does
not tell you. The animation loops two phases:

1. **Scroll, 10 seconds.** A browser-like page scrolls up at 720 pixels per
   second: text, photos and a code block.
2. **Drag, 10 seconds.** A window holding a photo, a third of the screen,
   moves in a circle over a desktop.

At 5120x2880 everything is drawn twice as large. The server cannot hold
60 fps there while a client is attached, so a phase lasts longer.

`--netem` shapes what the server sends. With `'delay 40ms rate 20mbit'` it
adds 40 ms to each round trip and caps the server's stream at 20 Mbit/s
(2.5 MB/s). This is an emulated link, not Tailscale.

### The test

`aPlusTerminalUITests/VNCPerfLiveUITests` seeds a monitor, opens it, turns the
overlay on and reads its numbers once a second. It reads them from the
overlay's accessibility value, which is one line of JSON. Each sample is
printed as a `VNCPERF: {…}` line. It only runs with `APLUSTERMINAL_LIVE_QA=1`,
so CI skips it.

```sh
scripts/vnc-perf/serve.sh start --port 5901
xcodebuild test -project aPlusTerminal.xcodeproj -scheme aPlusTerminal \
  -skipPackagePluginValidation \
  -only-testing:aPlusTerminalUITests/VNCPerfLiveUITests \
  -destination 'platform=iOS Simulator,id=<udid>' \
  APLUSTERMINAL_LIVE_QA=1 APLUSTERMINAL_VNC_PERF_SECONDS=42 \
  APLUSTERMINAL_TEST_VNC_SERVER='{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","quality":"balanced"}'
grep 'VNCPERF: {' <the xcodebuild log>
```

- `quality` is `sharp`, `balanced` or `fast`. Left out, it means Balanced.
- There is no `backend` field any more: a seed that has one is refused. The
  test fails unless every sample names the backend `vnc`.
- A server with a VNC password needs `"auth":"vncPassword"`: left out, the
  monitor signs in with an account, whose password is never sent for one.
- `"frameMarker":true` turns on the probe that reads this server's frame
  marker (below). Only against this test server: nothing else draws it.
- Use one monitor name per server port. The seed reuses a saved monitor of
  the same name, and keeps that monitor's port.

### The columns

| Column | Overlay key | Meaning |
|---|---|---|
| updates/s | `updatesPerSec` | Framebuffer updates received. On TigerVNC this is not a frame rate: the server also sends small refresh updates that carry no new frame (see the README). |
| presented fps | `presentedPerSec` | New frames put on screen. |
| server frames/s | `serverFramesPerSec` | Distinct frames of the test server's animation put on screen, read from its frame marker at the end of each update (`"frameMarker":true` only; `tornMarkers` counts markers that were not whole). The same code for every backend. |
| decode | `decodeMeanMs` | Time per update spent decoding rectangles. It is the update's total time less socket wait and callback. |
| socket wait | `readWaitMeanMs` | Time per update spent waiting on the socket for the update's bytes. It grows on a slow link. |
| callback | `callbackMeanMs` | Time per update in the app's own code, called while the update is read. With the old renderer this is the full-frame redraw. |
| present wait | `presentWaitMeanMs` | Time per update to copy its changed area into the texture the screen shows, including any wait for a frame still being drawn. A.2 and later only; the old renderer reports none. |
| video in, shown | `videoDecodedPerSec`, `videoShownPerSec` | Pictures of a video stream that came from the decoder, and those that were on the glass. The shown ones count as presented frames too. The overlay has the video lines only once the connection has sent video. |
| video dropped, doubled | `videoDroppedPerSec`, `videoDoubledPerSec` | Pictures let go without being shown, and refreshes that showed a picture once more because the next one was late (not when the host sent none for more than a tenth of a second). |
| video age | `videoAgeMeanMs`, `videoAgeMaxMs` | From the arrival of a picture's first byte to the refresh that showed it. The simulator does not tell when that was: there it is the end of the GPU's work. |
| video delay, late | `videoDelayMs`, `videoLateMs`, `videoLateMaxMs` | How much longer than the quickest one every picture is made to take, so that uneven arrivals are shown evenly (`VNCVideoPacer`), and how late they come: the third latest of the last twenty quarters of a second, and the latest. (Where little moves these are longer than a quarter, a second at most, and none counts after ten seconds.) Pictures are lost where "late" is more than "delay", which is never more than about 128 ms, and less for a picture larger than 2560 by 1440. |
| video silence, jitter | `videoSilenceMs`, `videoSilenceMaxMs`, `videoJitterMs` | The longest time without a packet in the last second and since the connection began, and how unevenly the packets come, as RFC 3550 counts it. |
| video packets lost | `totalVideoPacketsLost` | Since the connection's video began, the sound's included. |
| key pictures | `videoKeyPicturesAskedPerSec`, `totalVideoKeyPicturesAsked`, `totalVideoKeyPicturesCame` | Whole new pictures asked for, by reason, and those that came. Each is large, and until it comes the video stands, but not for "left out". The overlay shows the three most frequent reasons: "lost" (packets), "unfinished" (the rest of a picture did not come in time), "end lost" (the last packets before the screen stood still), "left out" (the Mac left the same part out for a second; until build 84 any part of any picture), "decoder late", "decoder error", "unreadable" and "no beginning". |
| video pictures cut | `totalVideoPicturesCut` | Pictures that the Mac left a part out of, since the connection's video began; the overlay has the last second too. They are shown, with the old rows in the gap, and nothing is asked for. |
| bytes/s | `bytesPerSec` | Update data received. |
| encodings | `encodings` | Rectangles per encoding. The overlay shows the most common one. |
| backend | `backend` | The backend of the connection, named from the object that was built. |

The times are means over the last second, so a table cell is a median of
per-second means. `totalVideoDecoded`, `totalVideoShown`, `totalVideoDropped`
and `totalVideoDoubled` are the sums since the connection began.

## 2. Simulator results

### Setup

- **When:** 2026-12-11, in one sitting. The builds ran back to back.
- **Where:** iPhone 17 Pro simulator (iOS 26.5), Xcode 27.2, debug builds, on
  one Apple-silicon Mac. The test server ran on the same Mac, so server and
  client shared its CPUs.
- **Builds:**
  - **Old renderer:** `dfbc9e0`. A.1 only: the telemetry, on the 1.0.4
    renderer (CoreImage, capped at 15 fps and at 2560 pixels on the long
    edge).
  - **A.2:** `1ae80e6`. Metal, drawing straight from the framebuffer.
  - **A.3:** A.2 plus the Quality setting, at each preset (Sharp, Balanced,
    Fast).
  - The old renderer and A.2 send the kit's fixed JPEG quality 6 and
    compression 5. A.3 Balanced sends JPEG 6 and compression 6.
- **Runs:** 42 samples per run, one a second. The first 2 are skipped. Each
  row is two runs: one in the order old, A.2, Sharp, Balanced, Fast, and one
  in the reverse order. A cell is the median of both runs' samples together
  (80 samples). "presented fps, each run" gives each run's own median, to
  show the spread.
- **Links:** loopback, and the emulated link `--netem 'delay 40ms rate 20mbit'`.
  That is the link the Fast preset was chosen on.
- **Load:** other jobs shared the Mac. The 1-minute load average was 2.8 to
  15.9 when each kept run started. A spike (load 28 to 480) hit the second
  5120x2880 loopback round and the first two 5120x2880 emulated-link runs.
  Those were thrown away and run again once the load had settled.
- **Two kinds of average.** The medians are the usual figure. The drag phase
  brings several times the updates of the scroll phase, so a one-second
  median can land on either side. "whole run" is the steadier figure: total
  updates and frames over the 40 seconds.

### 1920x1080, loopback (simulator)

| Build | updates/s | presented fps | presented fps, each run | whole run: updates/s, fps | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings |
|---|---|---|---|---|---|---|---|---|---|---|
| Old renderer | 17.5 | 12.0 | 12.0, 12.0 | 22.6, 12.2 | 11.1 | 3.8 | 35.56 | none | 3.89 MB/s | tight 100% |
| A.2 | 51.0 | 35.0 | 37.5, 32.0 | 55.2, 34.7 | 11.9 | 4.1 | 0.06 | 0.81 | 8.32 MB/s | tight 100% |
| A.3 Sharp | 41.5 | 27.0 | 29.0, 27.0 | 52.3, 31.0 | 15.5 | 4.7 | 0.06 | 0.83 | 13.59 MB/s | tight 100% |
| A.3 Balanced | 41.5 | 32.0 | 34.5, 30.0 | 57.5, 35.2 | 15.2 | 5.1 | 0.07 | 0.80 | 8.21 MB/s | tight 100% |
| A.3 Fast | 48.0 | 33.5 | 32.0, 36.0 | 54.5, 36.4 | 12.3 | 4.3 | 0.07 | 0.80 | 4.87 MB/s | tight 100% |

### 1920x1080, emulated link (simulator)

| Build | updates/s | presented fps | presented fps, each run | whole run: updates/s, fps | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings |
|---|---|---|---|---|---|---|---|---|---|---|
| Old renderer | 5.5 | 7.5 | 7.5, 8.0 | 6.5, 7.9 | 15.1 | 50.7 | 44.67 | none | 1.12 MB/s | tight 100% |
| A.2 | 8.0 | 8.0 | 8.0, 8.0 | 8.2, 8.2 | 23.4 | 44.9 | 0.07 | 0.98 | 1.43 MB/s | tight 100% |
| A.3 Sharp | 4.0 | 4.0 | 4.5, 4.0 | 5.9, 5.9 | 32.0 | 139.0 | 0.08 | 1.15 | 1.72 MB/s | tight 100% |
| A.3 Balanced | 6.5 | 6.5 | 8.0, 6.5 | 8.1, 8.1 | 23.3 | 56.0 | 0.07 | 1.02 | 1.49 MB/s | tight 100% |
| A.3 Fast | 9.5 | 9.5 | 9.5, 9.5 | 9.5, 9.5 | 20.1 | 21.5 | 0.06 | 0.96 | 1.10 MB/s | tight 100% |

### 5120x2880, loopback (simulator)

| Build | updates/s | presented fps | presented fps, each run | whole run: updates/s, fps | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings |
|---|---|---|---|---|---|---|---|---|---|---|
| Old renderer | 2.0 | 10.0 | 8.5, 12.0 | 3.5, 10.4 | 70.3 | 15.1 | 0.03 | none | 2.09 MB/s | tight 100% |
| A.2 | 6.0 | 6.0 | 5.0, 6.0 | 7.6, 6.8 | 115.7 | 23.1 | 0.15 | 1.81 | 5.77 MB/s | tight 100% |
| A.3 Sharp | 7.0 | 5.0 | 5.0, 7.5 | 8.0, 6.6 | 111.5 | 19.5 | 0.14 | 1.81 | 11.64 MB/s | tight 100% |
| A.3 Balanced | 8.5 | 8.0 | 6.0, 9.0 | 9.6, 7.6 | 88.0 | 15.7 | 0.12 | 1.74 | 6.05 MB/s | tight 100% |
| A.3 Fast | 7.0 | 5.5 | 4.5, 7.5 | 7.4, 6.4 | 108.5 | 20.0 | 0.15 | 1.83 | 3.39 MB/s | tight 100% |

### 5120x2880, emulated link (simulator)

| Build | updates/s | presented fps | presented fps, each run | whole run: updates/s, fps | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings |
|---|---|---|---|---|---|---|---|---|---|---|
| Old renderer | 1.0 | 6.0 | 5.0, 13.0 | 0.8, 8.0 | 118.3 | 209.7 | 132.85 | none | 1.02 MB/s | tight 100% |
| A.2 | 2.0 | 2.0 | 2.0, 2.5 | 2.3, 2.3 | 134.5 | 195.5 | 0.16 | 1.80 | 2.06 MB/s | tight 100% |
| A.3 Sharp | 1.0 | 1.0 | 1.0, 1.0 | 0.9, 0.9 | 247.0 | 692.5 | 0.20 | 2.28 | 2.47 MB/s | tight 100% |
| A.3 Balanced | 2.0 | 2.0 | 2.0, 2.0 | 2.2, 2.2 | 161.7 | 322.8 | 0.16 | 1.79 | 2.00 MB/s | tight 100% |
| A.3 Fast | 4.0 | 4.0 | 4.0, 4.0 | 3.8, 3.8 | 107.1 | 49.1 | 0.14 | 1.79 | 1.73 MB/s | tight 100% |

The old renderer's 5120x2880 medians are too low. In 28 of its 80 seconds on
loopback, and 32 on the emulated link, no update finished, and those seconds
count as zero. Over the whole run it spent 131 ms per update in its own
redraw on loopback, and 711 ms on the emulated link.

### What the numbers say

All of this is simulator, on one Mac.

- **A.2 is the big step.** At 1920x1080 on loopback the Monitor went from
  12 to about 35 presented fps over the whole run. The app's own time per
  update fell from 36 ms to under 0.1 ms: the old renderer redrew the whole
  frame on the thread that reads the socket. The 15 fps cap is gone.
- **Presented fps stays below updates/s on this server.** TigerVNC also sends
  small refresh updates that carry no new frame (see the server README).
- **Decoding is now the limit in the simulator:** 10 to 16 ms per update at
  1920x1080, 80 to 115 ms at 5120x2880. A phone decodes at its own speed, so
  only the device runs can say how fast it is there.
- **Present wait is small:** under 1 ms per update at 1920x1080, about 2 ms
  at 5120x2880.
- **Quality on loopback** hardly changes the frame rate, because decoding
  limits it. It changes the data: at 1920x1080 Sharp used 13.6 MB/s,
  Balanced 8.2 and Fast 4.9. At 5120x2880 Fast did not beat Balanced; its
  two runs gave 4.5 and 7.5 fps.
- **Quality on the emulated link matters.** Fast presents the most at both
  sizes. Over the whole run, at 1920x1080: Fast 9.5 fps, Balanced 8.1,
  Sharp 5.9. At 5120x2880: Fast 3.8, Balanced 2.2, Sharp 0.9. Fast's updates
  are smaller, so its socket wait per update is the shortest. Sharp at
  5120x2880 is close to a slideshow: in 13 of its 80 seconds no update
  finished.
- **The link was seldom full.** At 1920x1080 every build stayed at 1.1 to
  1.8 MB/s, under the 2.5 MB/s cap: each update's data starts 40 ms after
  the request, and the link idles in between. At 5120x2880 Sharp filled it
  (2.4 MB/s).
- **A.2 and A.3 Balanced** differ only in compression level (5 and 6). Their
  numbers are within run-to-run spread of each other.
- **The old renderer's presented count is not comparable.** It redrew up to
  15 times a second while an update was still arriving, so it counted
  partly drawn pictures. At 5120x2880 that puts its presented fps above its
  update rate: 10.4 fps from 3.5 updates/s on loopback. Compare its
  updates/s instead.
- **Caveats.** Debug builds. Server and simulator shared the Mac's CPUs. At
  5120x2880 the server could not hold its own 60 fps animation while a
  client was attached (about 31 to 60 fps per phase in these runs).

Logs: every run's `VNCPERF` lines, xcodebuild log and server log were kept
outside the repo, in the 1.0.5 work folder under `a3-measure/runs/`, named
`<resolution>-<link>-r<round>-<build>`.

## 3. Tearing and zoom (A.2, simulator)

A.3 does not change the renderer, so these were not recorded again for A.3.

### Tearing

- **Method.** The simulator's screen was recorded during a perf run. A script
  read the test server's frame marker in every recorded frame: the stripe
  down the left edge and the four colour cells. A frame is torn when the
  stripe shows two colours, or when stripe and cells disagree. Frames where
  the picture was still sliding in were skipped.
- **Controls.** A synthetic torn clip was flagged 16 of 16. An untorn clip was
  flagged 0 of 16.

| Recording (simulator) | Frames checked | Torn |
|---|---|---|
| A.2, 1920x1080 | 1504 (903 drag, 601 scroll) | 0 |
| A.2, 5120x2880 | 362 (169 drag) | 0 |
| Old renderer, 1920x1080 | 348 | 1 |

- The old renderer's torn frame is real: the stripe is white over red, and a
  band of text is displaced.
- In three A.2 frames the stripe and the cells disagreed. They were checked
  by hand: the screen was still sliding in, and the marker itself was
  consistent.
- The old renderer's 5120x2880 zoom series tore heavily. That fits its
  trailing redraw, which read the framebuffer while the next update was
  being decoded into it.
- A.2 copies a frame only when an update has been fully decoded, so the
  screen never shows half of one.

### Zoom

- **Method.** A UI test pinched the Monitor to its 4x maximum on the
  5120x2880 server and took a series of screenshots, on the old renderer and
  on A.2.
- **Result.** The old renderer is visibly soft at 4x: it scaled the picture
  down to 2560 pixels on the long edge. A.2 is sharp: it draws the full
  5120x2880 framebuffer.

Evidence, kept outside the repo in the 1.0.5 work folder under `a2/`:
recordings `perf2-1080.mp4`, `perf2-5k-rec.mp4` and `old-1080.mp4`; results
`tear/result-1080.txt`, `tear/result-5k-annotated.txt` and
`tear/result-old-1080.txt`; the old torn frame `tear/old-396.png`; the zoom
comparison `zoom-compare-text.png`, with the full sets in `zoom-new2/` and
`zoom-old2/`.

## 4. What each server negotiates

### What the app asks for

The client sends its pixel format and a list of encodings once, at connect.
The server picks from that list.

| Build | Pixel format | Encodings, in order | JPEG quality | Compression |
|---|---|---|---|---|
| Old renderer, A.2 | 24-bit (32 bpp) | CopyRect, Tight, Zlib, ZRLE, Hextile, CoRRE, RRE, Raw | 6 | 5 |
| A.3 Sharp | 24-bit (32 bpp) | CopyRect, Tight, Zlib, ZRLE, Hextile, RRE, Raw | 8 | 2 |
| A.3 Balanced | 24-bit (32 bpp) | as Sharp | 6 | 6 |
| A.3 Fast | 24-bit (32 bpp) | as Sharp | 4 | 9 |
| Our own client, Sharp (since 2026-12-21) | 24-bit (32 bpp) | CopyRect, ZRLE, Hextile, Raw | none | 2 |
| Our own client, Balanced | 24-bit (32 bpp) | as Sharp | none | 6 |
| Our own client, Fast | 16-bit | as Sharp | none | 9 |

- Our own client also lists Cursor, DesktopSize and LastRect. It does not read
  Tight, and so no JPEG, yet: the known gap (section 8).
- It does not list PointerPos (-232), so a host's report of where its pointer
  is no longer moves the pointer the app draws. No source the package may use
  gives its layout (docs/protocol/rfb.md 8.5 in a-plus-vnc). Every build before
  it listed it. The owner has not decided yet whether that stays.
- The rest of this list is about the builds before it. Every one of them also
  lists LastRect, ContinuousUpdates, ExtendedDesktopSize, DesktopSize,
  DesktopName, Cursor and PointerPos. None lists Fence.
- JPEG quality and compression are RFB levels, 0 to 9. They are sent as
  pseudo-encodings at the end of the list.
- A.3 leaves CoRRE out. The kit decodes it with its RRE decoder, which reads
  the wrong field sizes, so a server that picked it would break the stream.
- Fast was planned at 16-bit colour. At 16-bit the kit drops Tight, so there
  is no JPEG, and the test server fell back to Hextile. While A.3 was built,
  that drew 0 to 2 frames in 40 seconds (simulator, both links). Fast is
  24-bit for that reason.
- The table was measured here (simulator) with a loopback relay between the
  app and the test server that logs these two messages.

### TigerVNC (the test server, measured here, simulator)

- **Pixel format:** 24-bit (32 bpp) in every run.
- **Encoding:** Tight in every run of every build and preset. In the
  server's per-connection totals, 79 to 91% of the pixels went as Tight
  JPEG. The rest went as Tight solid fill and palette rectangles. No other
  encoding appeared. There is no CopyRect, because the test server's window
  is drawn, not moved.
- **JPEG level:** the server's compression ratio for its JPEG rectangles
  (raw pixels to bytes sent, loopback runs, mean of both):

  | Build | 1920x1080 | 5120x2880 |
  |---|---|---|
  | Old renderer | 1:13.5 | 1:27.1 |
  | A.2 | 1:13.5 | 1:25.8 |
  | A.3 Sharp | 1:8.0 | 1:13.0 |
  | A.3 Balanced | 1:13.9 | 1:24.6 |
  | A.3 Fast | 1:25.3 | 1:42.1 |

- **Continuous Updates: not in use.** TigerVNC offers them only to a client
  that also lists Fence, and the app does not.
  - A probe that sent the app's Balanced list got no unsolicited message in
    3 seconds.
  - The same list plus Fence got a Fence, then EndOfContinuousUpdates, at
    once.
  - So the app stays on request and reply. Turning Continuous Updates on
    needs Fence support in the kit. That is a follow-up.

### Mac Screen Sharing

To be filled from a device. Record the overlay's encoding line at each
Quality preset, and whether the picture changes between presets.

### Windows

To be filled from a device, with the server from section 6. Record the same
as for the Mac.

## 5. Device runs (pending)

For Aaron. The overlay only exists in beta builds (TestFlight, beta scheme),
not in the App Store build.

**Scenario.** Scroll a long page in the browser for 10 seconds. Then drag a
window around in circles for 10 seconds.

**Steps.**

1. Install the newest beta build from TestFlight. Its build number goes in
   the Build column.
2. Settings → Diagnostics → turn on **Monitor telemetry overlay**.
3. Edit the monitor and set **Quality**. Saving reconnects it if it is open.
4. Start the phone's screen recording, then open the Monitor.
5. On the computer, run the scenario.
6. Stop the recording. Read the overlay from it: a typical value for each
   phase.

Run Balanced on every row, and Fast as well over Tailscale. For Tailscale,
set the monitor's host to the Mac's Tailscale address
(`<mac-tailscale-address>`); for LAN, to its LAN address
(`<mac-address-on-lan>`).

| Server and link | Quality | Build | Phone | Scroll: updates/s, presented fps | Drag: updates/s, presented fps | decode ms | socket wait ms | bytes/s | encoding |
|---|---|---|---|---|---|---|---|---|---|
| Mac Screen Sharing, LAN | Balanced | build N, not yet run | | | | | | | |
| Mac Screen Sharing, Tailscale | Balanced | build N, not yet run | | | | | | | |
| Mac Screen Sharing, Tailscale | Fast | build N, not yet run | | | | | | | |
| Windows, LAN | Balanced | build N, not yet run | | | | | | | |

## 6. Windows server setup (a human step)

The Windows PC has no VNC server of its own. TightVNC Server is the choice: our
client was measured against it (section 8), and it can send Tight with JPEG
once our client reads that.

1. On the Windows PC, download TightVNC from tightvnc.com (the 64-bit
   installer for Windows).
2. Run the installer and choose the Typical setup. Keep the option that
   registers the server as a system service on.
3. When it asks for passwords, set a **password for remote access**. TightVNC
   uses only its first 8 characters. Also set an administrative password,
   which protects the server's settings.
4. Allow the server through the Windows firewall for private networks only:
   Windows Security → Firewall & network protection → Allow an app through
   firewall → Change settings. On the TightVNC entry, tick **Private** and
   clear **Public**.
5. Check that the home network is private: Settings → Network & internet →
   your Wi-Fi or Ethernet network → Network profile type → **Private**.
6. Note the PC's LAN address: in Command Prompt run `ipconfig` and read the
   IPv4 Address of the active adapter (`<windows-pc-address-on-lan>`).
7. In a+Terminal, tap **+** → **Add Monitor (VNC)**. Host
   `<windows-pc-address-on-lan>`, port `5900`, **Other computer (VNC)**,
   **VNC Password** with the password from step 3, Quality **Balanced**. Save.
8. Run the scenario from section 5 and fill in the Windows row. Note the
   overlay's encoding line for section 4.

The VNC password and the picture travel unencrypted. Keep this server to the
home network.

## 7. PlusRFB beside RoyalVNC (PR 4c, simulator)

The first side-by-side numbers of our own client, PlusRFB, against RoyalVNC.
Both backends are in one beta build (Settings → Diagnostics → **Monitor VNC
backend**), so a pair is the same binary, the same server instance and the
same few minutes.

**Not like for like, and not a verdict.** PlusRFB does not have Tight yet
(PR 4e of step 4): it asks for ZRLE, Hextile, CopyRect and Raw, and the test
server sends it ZRLE. RoyalVNC gets Tight with JPEG. ZRLE is lossless, so the
server compresses every pixel of every frame, which costs the server more
time and the link more bytes than JPEG does. Both builds are Debug builds
in the simulator, where our own decoding loops run unoptimised and the
system's zlib and image decoders do not. These rows show that PlusRFB works
in the app and what it costs today; the like-for-like table comes with
Tight.

*Note, 2026-12-21:* this paragraph used to end with Aaron's device numbers
(section 5) as the condition for replacing RoyalVNC. On that day he decided on
the removal without them. A measurement from the same day is in section 8.

### Setup

- **When:** 2026-12-16, in one sitting, at `0a523b9` of
  `feat/plusrfb-beta-switch`.
- **Where:** iPhone 17 Pro simulator (iOS 26.5), Xcode 27.2, Debug builds,
  on one Apple-silicon Mac. The test server ran in a container on the same
  Mac. **Another track built on this Mac the whole time**: each run waited
  until the one-minute load average was below 20 before it started (below
  25 for the later runs; at most 15 minutes), and the load still rose
  during runs; each table gives the range of the load at the start and end
  of its runs.
- **Runs:** 42 samples per run, one a second, the first 2 skipped. Each
  cell is two runs: one with RoyalVNC first, one with PlusRFB first. A cell
  is the median of both runs' samples together (80 samples), in every
  column: a second in which no update arrived counts as zero in each time
  column, present wait included. The seed sets
  `"frameMarker":true`, and `VNCPerfLiveUITests` checked that every sample
  came from the backend it asked for. One pair was run again at the end,
  on a new instance of the same server: 1920x1080, loopback, Sharp,
  RoyalVNC first, whose first run had started at a load of 55 and whose
  samples a broken script did not keep.
- **Links:** loopback, and `--netem 'delay 40ms rate 20mbit'`.
- **Columns** as in section 2, with the backend first and two more:
  **server frames/s**, distinct frames of the server's animation put on
  screen (section 1), and **torn markers**, markers that were not whole at
  the end of an update, over both runs.

### 1920x1080, loopback (simulator)

| Backend | Quality | updates/s | presented fps | server frames/s | server frames/s, each run | whole run: updates/s, fps, server frames/s | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings | torn markers |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RoyalVNC | Sharp | 47.5 | 30.5 | 29.5 | 29.5, 30.0 | 52.7, 31.7, 30.8 | 14.3 | 3.3 | 0.04 | 1.00 | 12.85 MB/s | tight 100% | 0 |
| PlusRFB | Sharp | 17.5 | 17.5 | 17.5 | 18.0, 17.0 | 16.2, 16.2, 16.2 | 19.0 | 23.9 | 0.21 | 1.13 | 20.53 MB/s | zrle 100% | 0 |
| RoyalVNC | Balanced | 45.0 | 30.5 | 29.5 | 29.5, 32.5 | 51.5, 34.8, 32.7 | 14.0 | 3.9 | 0.05 | 0.96 | 7.40 MB/s | tight 100% | 0 |
| PlusRFB | Balanced | 18.0 | 18.0 | 18.0 | 18.0, 16.0 | 16.2, 16.2, 16.2 | 18.4 | 23.5 | 0.21 | 1.15 | 19.56 MB/s | zrle 100% | 0 |
| RoyalVNC | Fast | 41.0 | 28.0 | 27.0 | 35.0, 26.5 | 54.2, 34.1, 32.1 | 16.6 | 4.6 | 0.06 | 0.93 | 3.94 MB/s | tight 100% | 0 |
| PlusRFB | Fast | 13.0 | 13.0 | 13.0 | 13.0, 13.5 | 13.4, 13.4, 13.4 | 18.5 | 39.2 | 0.21 | 1.06 | 6.44 MB/s | zrle 100% | 0 |

Load average (one minute) at the start and end of these runs: 8.0 to 57.5.

### 1920x1080, emulated link (simulator)

| Backend | Quality | updates/s | presented fps | server frames/s | server frames/s, each run | whole run: updates/s, fps, server frames/s | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings | torn markers |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RoyalVNC | Sharp | 5.0 | 5.0 | 3.0 | 3.0, 3.5 | 6.2, 6.2, 4.0 | 24.1 | 106.7 | 0.07 | 1.00 | 1.74 MB/s | tight 100% | 0 |
| PlusRFB | Sharp | 2.0 | 2.0 | 2.0 | 2.0, 2.0 | 1.7, 1.7, 1.7 | 31.2 | 586.7 | 0.41 | 1.23 | 2.22 MB/s | zrle 100% | 0 |
| RoyalVNC | Balanced | 8.0 | 8.0 | 4.5 | 4.0, 5.0 | 8.2, 8.2, 5.6 | 20.0 | 41.9 | 0.07 | 1.11 | 1.49 MB/s | tight 100% | 0 |
| PlusRFB | Balanced | 2.0 | 2.0 | 2.0 | 1.5, 2.0 | 1.7, 1.7, 1.7 | 28.7 | 591.9 | 0.34 | 1.10 | 2.29 MB/s | zrle 100% | 0 |
| RoyalVNC | Fast | 10.0 | 10.0 | 6.0 | 6.0, 6.0 | 9.6, 9.5, 6.6 | 19.2 | 21.3 | 0.06 | 1.05 | 1.00 MB/s | tight 100% | 0 |
| PlusRFB | Fast | 5.0 | 5.0 | 5.0 | 5.0, 5.0 | 5.1, 5.1, 5.1 | 20.1 | 166.1 | 0.23 | 1.09 | 2.56 MB/s | zrle 100% | 0 |

Load average (one minute) at the start and end of these runs: 17.9 to 58.1.

### 5120x2880, loopback (simulator)

| Backend | Quality | updates/s | presented fps | server frames/s | server frames/s, each run | whole run: updates/s, fps, server frames/s | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings | torn markers |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RoyalVNC | Sharp | 5.0 | 4.0 | 4.0 | 4.0, 5.0 | 6.5, 5.7, 5.5 | 174.1 | 29.7 | 0.21 | 1.92 | 11.81 MB/s | tight 100% | 0 |
| PlusRFB | Sharp | 3.0 | 3.0 | 3.0 | 3.0, 2.0 | 2.8, 2.8, 2.8 | 117.7 | 220.2 | 0.81 | 2.05 | 20.42 MB/s | zrle 100% | 0 |
| RoyalVNC | Balanced | 5.0 | 5.0 | 5.0 | 5.0, 5.0 | 7.8, 6.6, 6.5 | 141.8 | 29.6 | 0.23 | 1.79 | 7.29 MB/s | tight 100% | 0 |
| PlusRFB | Balanced | 3.0 | 3.0 | 3.0 | 3.0, 2.0 | 2.6, 2.6, 2.6 | 124.5 | 238.0 | 0.82 | 2.15 | 20.31 MB/s | zrle 100% | 0 |
| RoyalVNC | Fast | 7.0 | 6.0 | 6.0 | 7.0, 5.0 | 8.2, 6.8, 6.7 | 109.2 | 20.1 | 0.15 | 1.83 | 3.78 MB/s | tight 100% | 0 |
| PlusRFB | Fast | 2.0 | 2.0 | 2.0 | 2.0, 2.0 | 2.1, 2.1, 2.1 | 106.0 | 337.7 | 0.35 | 2.10 | 5.42 MB/s | zrle 100% | 0 |

Load average (one minute) at the start and end of these runs: 22.1 to 95.3.

### 5120x2880, emulated link (simulator)

| Backend | Quality | updates/s | presented fps | server frames/s | server frames/s, each run | whole run: updates/s, fps, server frames/s | decode ms | socket wait ms | callback ms | present wait ms | bytes/s | encodings | torn markers |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RoyalVNC | Sharp | 1.0 | 1.0 | 1.0 | 1.0, 1.0 | 0.9, 0.9, 0.9 | 231.9 | 642.4 | 0.18 | 2.33 | 2.43 MB/s | tight 100% | 0 |
| PlusRFB | Sharp | 0.0 | 0.0 | 0.0 | 0.0, 0.0 | 0.2, 0.2, 0.2 | 0.0 | 0.0 | 0.00 | 0.00 | 0 kB/s | zrle 100% | 0 |
| RoyalVNC | Balanced | 2.0 | 2.0 | 2.0 | 2.0, 2.0 | 2.0, 2.0, 1.9 | 184.7 | 460.7 | 0.18 | 1.96 | 2.05 MB/s | tight 100% | 0 |
| PlusRFB | Balanced | 0.0 | 0.0 | 0.0 | 0.0, 0.0 | 0.2, 0.2, 0.2 | 0.0 | 0.0 | 0.00 | 0.00 | 0 kB/s | zrle 100% | 0 |
| RoyalVNC | Fast | 4.0 | 4.0 | 4.0 | 4.0, 3.5 | 3.8, 3.8, 3.3 | 126.9 | 46.5 | 0.15 | 1.85 | 1.92 MB/s | tight 100% | 0 |
| PlusRFB | Fast | 1.0 | 1.0 | 1.0 | 1.0, 1.0 | 0.6, 0.6, 0.6 | 144.7 | 971.0 | 0.80 | 5.56 | 3.21 MB/s | zrle 100% | 0 |

Load average (one minute) at the start and end of these runs: 21.8 to 66.1.

The 5120x2880 rows on the emulated link are too sparse for medians: an update
there took seconds, so most one-second samples saw none and count as zero,
in every time column. Over the whole of both runs (simulator): PlusRFB
received 18 updates at Sharp, 19 at Balanced and 49 at Fast, of 10.9, 10.0
and 4.1 MB each, decoded in 240, 233 and 244 ms per update, at 2.4 to
2.5 MB/s, which is the link's cap; RoyalVNC received 75, 162 and 305 updates
of 2.5, 1.1 and 0.5 MB each, decoded in 235, 145 and 115 ms. Over only the
seconds in which an update was copied to the screen, the median present
wait was 16.5, 14.6 and 9.6 ms for PlusRFB and 5.5, 2.0 and 1.9 ms for
RoyalVNC.

### One pair optimised (simulator)

Both backends in one build of the beta scheme with the optimiser on for the
app and every package (`SWIFT_OPTIMIZATION_LEVEL=-O`, `GCC_OPTIMIZATION_LEVEL=s`;
still the Debug configuration, because the seed that opens the monitor is
DEBUG-only), 1920x1080, loopback, Balanced, RoyalVNC then PlusRFB, one run
each (load 22.7 to 51.5 at the start and end).

| Backend | updates/s | presented fps | server frames/s | whole run: updates/s, fps, server frames/s | decode ms | socket wait ms | present wait ms | bytes/s | encodings | torn markers |
|---|---|---|---|---|---|---|---|---|---|---|
| RoyalVNC | 55.0 | 38.5 | 37.5 | 58.5, 40.2, 39.5 | 10.1 | 4.6 | 0.91 | 10.49 MB/s | tight 100% | 0 |
| PlusRFB | 18.0 | 18.0 | 18.0 | 16.9, 16.9, 16.9 | 7.3 | 29.8 | 1.13 | 21.52 MB/s | zrle 100% | 0 |

### Tearing (PlusRFB, simulator)

The method of section 3, on a screen recording of the first PlusRFB Balanced
run on loopback at each size (the analysis script is the one of section 3,
with the marker's scale taken from the framebuffer's height; its torn and
whole control clips were flagged 16 of 16 and 0 of 16 again).

| Recording (simulator) | Frames checked | Torn |
|---|---|---|
| PlusRFB, 1920x1080, Balanced | 1727 (758 drag, 969 scroll), 728 distinct frames (357 drag, 371 scroll) | 0 |
| PlusRFB, 5120x2880, Balanced | 570 (373 drag, 197 scroll), 133 distinct frames (131 drag, 2 scroll) | 0 |

At 5120x2880 the server's scroll phase moved through only 2 of its frames
while the recording ran: the 197 scroll frames checked show two pictures, so
nearly all of that row's evidence is the drag phase, and a tear while the
page scrolls at that size is not covered by it. Why the scroll phase
advanced so little was not measured (the server slows its animation rather
than skip frames, section 1).

In one 5120x2880 frame the stripe and the cells disagreed. It was checked by
hand: it is a frame of the Monitor sliding up as it opens, before the first
update, with the overlay's text where the picture will be. The in-app probe
counted no torn marker at the end of any update of any run above.

### What the numbers say

All of this is simulator, on one loaded Mac, with Debug builds unless a row
says otherwise.

- **PlusRFB works in the app on every row**: it connected, every sample came
  from it, every marker it put on screen was whole, and no recording shows a
  torn frame.
- **It shows fewer of the server's frames than RoyalVNC today.** At
  1920x1080 on loopback, 13 to 18 server frames a second against 27 to 33.
  The gap is not decoding: optimised, PlusRFB decodes an update in 7.3 ms
  against RoyalVNC's 10.1, and still shows 17 frames a second. It waits 24
  to 39 ms per update for the server's bytes, where RoyalVNC waits 3 to 5.
  ZRLE sends every pixel losslessly, about 1.2 MB a server frame at
  1920x1080 (0.5 MB at 16-bit Fast) against 0.1 to 0.4 MB of Tight, and the
  server has to compress all of it; that the server's ZRLE encoding is the
  limit is inferred, not measured. On the emulated link PlusRFB fills the
  2.5 MB/s cap with ZRLE.
- **Presented fps against server frames.** RoyalVNC presents more often
  than it shows new server frames (refresh updates, as in section 2);
  PlusRFB's presents are nearly all new frames. The headline column is
  server frames a second.
- **Fast is 16-bit on PlusRFB** and cuts its bytes a second by about two
  thirds; on the
  emulated link at 1920x1080 it shows 5 frames a second against 2 at Sharp
  and Balanced.
- **Not yet comparable**: the like-for-like table comes when PlusRFB has
  Tight with JPEG (PR 4e of step 4).

Logs: every run's `VNCPERF` lines (`perf/<size>-<link>-<quality>-<backend>-r<round>.jsonl`),
xcodebuild log with the load at its start and end, the server logs and the two
recordings were kept outside the repo, in the PR 4c work folder under
`switch/`.

## 8. Against a Windows VNC server, and the decision (2026-12-21)

RoyalVNC was removed on 2026-12-21, by the owner's decision. Until then the
device numbers of section 5 were the condition for it; they still do not
exist. This measurement is from the same day.

- **What:** both clients, one at a time, against TightVNC 2.8.91 on a Windows
  PC, through an SSH tunnel. 1920x1080, with a card of 960x640 moving over
  the desktop. Six seconds a run.
- **Not the app and not a phone:** the clients ran in a test program on a Mac.
- "Pictures a second" are the distinct pictures of the card that arrived,
  counted by a number drawn into it. Balanced was run three times, the others
  once.

| Quality | Our client: pictures a second | RoyalVNC: pictures a second | Our client: MB in 6 s | RoyalVNC: MB in 6 s |
|---|---|---|---|---|
| Sharp | 21.0 | 16.5 | 26.8 | 10.5 |
| Balanced | 5.4, 16.2, 19.4 | 10.8, 10.3, 15.5 | 11 to 31 | 4.5 to 6.6 |
| Fast | 25.0 | 21.5 | 19.0 | 4.0 |

- **Our client showed more pictures a second at Sharp and Fast,** and in two of
  the three Balanced runs. The first Balanced run, 5.4, was half of
  RoyalVNC's. Why was not looked into.
- **It needs 2.5 to 5 times the data.** Compression is the known gap: it asks
  for ZRLE, which is lossless, where RoyalVNC got Tight with JPEG. On a slow
  link that will show; Tight with JPEG in our own client closes it.
- **Signing in** with a VNC password works. The colours are exact at Sharp
  and Balanced (Fast is 16-bit by choice); RoyalVNC's were off by up to 3 of
  255, from JPEG.
- **Not covered:** the keyboard and the mouse on Windows, a phone, a Mac, and
  a slow link.

## 9. A Mac's video: what only a phone shows

The tests decide when the glass refreshes, which drawable it shows and which it
skips. What a real screen does is left to these checks, with the overlay on:

- **The time on the glass:** "video shown" is not 0 while video moves. If it
  is, the phone reports no presented time; then "dropped" and "age" mean
  nothing either.
- **An uneven network:** on a weak Wi-Fi, drag a window for a minute. It moves
  evenly. "delay" goes up to the size of "late" within two seconds, and is back
  below 40 ms some eight seconds after the network got better, or ten if you
  only type or click. One screenshot of the overlay says what holds the rest
  back: "video in" (the Mac or the network sends no more), "dropped" (the app),
  "late" above "delay" (longer pauses than can be evened out), or key pictures
  and their reason.
- **The hand:** the same with a window that follows the finger, and then with
  typing: a letter waits less than 70 ms when nothing else moves. Is the delay
  in the way? Compare with build 83, which held back one picture at most.
- **The last place wins:** zoomed in, move the pointer to the edge and stop.
  The picture stands where the pointer and the taps say it is, and stays there.
- **No wait:** the same while video moves: "shown" stays at 60, and the pointer
  does not lag.
- **The turns:** from updates to video and back there is no flash of black and
  no older picture for a moment.
- **Moves:** a pinch past both ends, a rotation, a fold and the keyboard's way
  up and down show no black strip that stays and no stretched picture.
- **Low Power Mode:** a window dragged slowly moves evenly. Zoomed in, a fast
  pan shows no black edge, with Low Power Mode on and off.
- **Colours:** a strong red looks the same before and after a turn, and like
  the red on the Mac. That a Mac's updates are Display P3 as its video is was
  measured at one Mac (Q37 in the package's docs/protocol/ard.md);
  `VNCMacBackendChoice.surfaceColourSpace` is the line to change.
- **Memory:** after video ends, and after the Monitor is closed, Xcode's memory
  gauge goes back to where it was before.
- **Text and heat:** small text is sharp at its usual zoom, and ten minutes of
  video leave the phone no more than warm.
