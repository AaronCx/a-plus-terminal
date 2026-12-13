# tigervnc-raw-hextile-zrle-32

- Recorded: 2026-12-13, with `scripts/rfbcap.swift`.
- Host: TigerVNC 1.13.1 ("Xvnc TigerVNC 1.13.1" in its own log): the test
  container, 800 by 600, depth 24, reached over loopback.
- Scenario: version 3.8, security type None; the 32-bit format of
  `docs/protocol/rfb.md` 4.4 (8 bits a colour). Four steps, each a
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
- Seen in it: 158 bytes from the client, 103,125 from the server, 20 records.
  `verify` says identical, and `CaptureReplayTests` finds the same pixels in
  each of the four answers.
  Hextile has raw tiles, solid ones and coloured subrectangles (masks 0, 1,
  24 and 26); ZRLE has two tiles, both of subencoding 0. Two of the six
  updates hold the pointer's empty shape and no pixel (`docs/protocol/rfb.md`
  5.3).

To record it again, with the server's animation running:

```sh
swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
swift scripts/rfbcap.swift drive --port <port> --scenario raw-hextile-zrle-32
swift scripts/rfbcap.swift verify <file> --region 400,0,128,64
```

size: 103471
sha256: 4dc6346b9fc4d2407eb83c2fecd8e280c153e258bf144f3074cccdc95575a57f
