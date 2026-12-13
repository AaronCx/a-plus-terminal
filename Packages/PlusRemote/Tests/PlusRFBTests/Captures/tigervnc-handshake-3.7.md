# tigervnc-handshake-3.7

- Recorded: 2026-12-13, with `scripts/rfbcap.swift`.
- Host: TigerVNC 1.13.1 ("Xvnc TigerVNC 1.13.1" in its own log): the test
  container, 800 by 600, depth 24, reached over loopback.
- Scenario: the server announces 3.8 and the client answers 3.7; security
  type None; ClientInit; ServerInit; then the client closes.
- On the screen: nothing of it is in the recording: no pixel was asked for.
- Login in the stream: none. The server offers the type None and no other.
- Replaced or cut: nothing. The desktop's name in ServerInit is the fixed
  one the test container gives itself.
- Seen in it: 14 bytes from the client, 60 from the server, 6 records.
  The server lists its types, the client picks, and no SecurityResult
  follows.

To record it again, with the server's animation running:

```sh
swift scripts/rfbcap.swift relay --listen <port> --upstream <host:port> --out <file>
swift scripts/rfbcap.swift drive --port <port> --scenario handshake-3.7
```

size: 136
sha256: 40d2445d8fb609fe102d4a29fa2c8aaaf3efcca0c426b967aed92104bc86ad22
