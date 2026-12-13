# tigervnc-raw-hextile-zrle-16

- Recorded: 2026-12-13, with `scripts/rfbcap.swift`.
- Host: TigerVNC 1.13.1 ("Xvnc TigerVNC 1.13.1" in its own log): the test
  container, 800 by 600, depth 24, reached over loopback.
- Scenario: version 3.8, security type None; the 16-bit format of
  `docs/protocol/rfb.md` 4.4 (5, 6 and 5 bits). Four steps, each a
  SetEncodings and then requests, not incremental, for the 128 by 64 pixels
  at x 400, y 0 until they have been sent: Raw, Hextile, ZRLE, Raw. Cursor
  and LastRect are in every list.
- On the screen: the toolbar of a drawn browser: three coloured discs and
  a part of two text fields. All of it is made by a program from a fixed
  seed, and the toolbar stands still while the page under it scrolls.
- Login in the stream: none. The server offers the type None and no other.
- Replaced or cut: nothing. The desktop's name in ServerInit is the fixed
  one the test container gives itself.
- Seen in it: 158 bytes from the client, 37,033 from the server, 21 records.
  `verify` says identical, and `CaptureReplayTests` finds the same pixels in
  each of the four answers.
  Hextile has no raw tile here, and carries a background and a foreground
  from tile to tile (masks 0, 12, 14, 24 and 26); ZRLE has two tiles, both of
  subencoding 0. Two of the six updates hold the pointer's empty shape and no
  pixel (`docs/protocol/rfb.md` 5.3).

To record it again, with the server's animation running:

```sh
swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
swift scripts/rfbcap.swift drive --port <port> --scenario raw-hextile-zrle-16
swift scripts/rfbcap.swift verify <file> --region 400,0,128,64
```

size: 37388
sha256: a9292c6b7d9c408e7bd8ef316b8ebfe2e426ecebdcf5bcd40881636eb70fc04b
