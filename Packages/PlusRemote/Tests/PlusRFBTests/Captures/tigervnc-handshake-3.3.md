# tigervnc-handshake-3.3

- Recorded: 2026-12-13, with `scripts/rfbcap.swift`.
- Host: TigerVNC 1.13.1 ("Xvnc TigerVNC 1.13.1" in its own log): the test
  container, 800 by 600, depth 24, reached over loopback.
- Scenario: the server announces 3.8 and the client answers 3.3; security
  type None; ClientInit; ServerInit; then the client closes.
- On the screen: nothing of it is in the recording: no pixel was asked for.
- Login in the stream: none. The server offers the type None and no other.
- Replaced or cut: nothing. The desktop's name in ServerInit is the fixed
  one the test container gives itself.
- Seen in it: 13 bytes from the client, 62 from the server, 6 records.
  The server names the type itself, in four bytes.

To record it again, with the server's animation running:

```sh
swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
swift scripts/rfbcap.swift drive --port <port> --scenario handshake-3.3
```

size: 137
sha256: df44db571818cf4d33bcf7c7e206f29f035976557cd97c8df76a87da5893ea4d
