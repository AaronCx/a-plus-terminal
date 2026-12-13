# tigervnc-raw-hextile-zrle-8

- Recorded: 2026-12-13, with `scripts/rfbcap.swift`.
- Host: TigerVNC 1.13.1 ("Xvnc TigerVNC 1.13.1" in its own log): the test
  container, 800 by 600, depth 24, reached over loopback.
- Scenario: version 3.8, security type None; the 8-bit format of
  `docs/protocol/rfb.md` 4.4 (3, 3 and 2 bits). Four steps, each a
  SetEncodings and then requests, not incremental, for the 128 by 64 pixels
  at x 400, y 0 until they have been sent: Raw, Hextile, ZRLE, Raw. Cursor
  and LastRect are in every list.
- On the screen: the menu bar of a drawn desktop over a part of a landscape.
  All of it is made by a program from a fixed seed. A window moves on a
  circle below the region and now and then into it: a recording made while
  it does is thrown away.
- Login in the stream: none. The server offers the type None and no other.
- Replaced or cut: nothing. The desktop's name in ServerInit is the fixed
  one the test container gives itself.
- Seen in it: 148 bytes from the client, 20,432 from the server, 18 records.
  `verify` says identical, and `CaptureReplayTests` finds the same pixels in
  each of the four answers.
  Hextile carries a background and a foreground from tile to tile (masks 0,
  8, 12, 14, 24 and 26); ZRLE has two tiles, both of subencoding 172, a
  palette of 44 colours with runs. One of the five updates holds the
  pointer's empty shape and no pixel (`docs/protocol/rfb.md` 5.3).

To record it again, with the server's animation running:

```sh
swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
swift scripts/rfbcap.swift drive --port <port> --scenario raw-hextile-zrle-8
swift scripts/rfbcap.swift verify <file> --region 400,0,128,64
```

size: 20750
sha256: b73cb5a87c90a7ea666f3b2dab3fd40192414d1ab98f465e627241b0e0037e54
