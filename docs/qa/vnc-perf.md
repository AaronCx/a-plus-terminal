# Monitor performance (VNC)

How fast the VNC Monitor receives, decodes and draws frames, before and after
PR A of 1.0.5. Two kinds of numbers live here:

- **Simulator numbers** (sections 2 to 4) come from a local test server. They
  show what the client can decode and draw. Every one is labelled
  "simulator".
- **Device numbers** (section 5) come from the iPhone and real servers. None
  exist yet.

## 1. What this measures and how

### The overlay

- Settings → Diagnostics → **Monitor telemetry overlay**.
- Beta builds only. It is compiled into the TestFlight beta build (the
  `aPlusTerminal` scheme) and compiled out of the App Store build
  (`aPlusTerminalAppStore`).
- When it is on, a small panel on the Monitor screen shows the numbers for
  the last second. They are measured on the phone and nothing leaves it.
- Its last line shows the framebuffer size and the monitor's Quality preset.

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
  -only-testing:aPlusTerminalUITests/VNCPerfLiveUITests \
  -destination 'platform=iOS Simulator,id=<udid>' \
  APLUSTERMINAL_LIVE_QA=1 APLUSTERMINAL_VNC_PERF_SECONDS=42 \
  APLUSTERMINAL_TEST_VNC_SERVER='{"name":"perf-5901","host":"127.0.0.1","port":5901,"username":"","quality":"balanced"}'
grep 'VNCPERF: {' <the xcodebuild log>
```

- `quality` is `sharp`, `balanced` or `fast`. Left out, it means Balanced.
- Use one monitor name per server port. The seed reuses a saved monitor of
  the same name, and keeps that monitor's port.

### The columns

| Column | Overlay key | Meaning |
|---|---|---|
| updates/s | `updatesPerSec` | Framebuffer updates received. On TigerVNC this is not a frame rate: the server also sends small refresh updates that carry no new frame (see the README). |
| presented fps | `presentedPerSec` | New frames put on screen. |
| decode | `decodeMeanMs` | Time per update spent decoding rectangles. It is the update's total time less socket wait and callback. |
| socket wait | `readWaitMeanMs` | Time per update spent waiting on the socket for the update's bytes. It grows on a slow link. |
| callback | `callbackMeanMs` | Time per update in the app's own code, called while the update is read. With the old renderer this is the full-frame redraw. |
| present wait | `presentWaitMeanMs` | Time per update to copy its changed area into the texture the screen shows, including any wait for a frame still being drawn. A.2 and later only; the old renderer reports none. |
| bytes/s | `bytesPerSec` | Update data received. |
| encodings | `encodings` | Rectangles per encoding. The overlay shows the most common one. |

The times are means over the last second, so a table cell is a median of
per-second means.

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

- Every build also lists LastRect, ContinuousUpdates, ExtendedDesktopSize,
  DesktopSize, DesktopName, Cursor and PointerPos. None lists Fence.
- JPEG quality and compression are RFB levels, 0 to 9. They are sent as
  pseudo-encodings at the end of the list.
- A.3 leaves CoRRE out. The kit decodes it with its RRE decoder, which reads
  the wrong field sizes, so a server that picked it would break the stream.
- Fast was planned at 16-bit colour. At 16-bit the kit drops Tight, so there
  is no JPEG, and the test server fell back to Hextile. While A.3 was built,
  that drew 0 to 2 frames in 40 seconds (simulator, both links). Fast is
  24-bit for that reason; the measurement is in a comment next to the preset.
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

The Windows PC has no VNC server yet. TightVNC Server is the choice: it sends
Tight with JPEG, the encoding PR A tunes, and the app's VNC kit decodes it.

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
   `<windows-pc-address-on-lan>`, port `5900`, authentication **VNC
   Password** with the password from step 3, Quality **Balanced**. Save.
8. Run the scenario from section 5 and fill in the Windows row. Note the
   overlay's encoding line for section 4.

The VNC password and the picture travel unencrypted. Keep this server to the
home network.
