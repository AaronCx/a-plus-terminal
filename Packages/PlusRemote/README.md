# PlusRemote

A remote desktop client stack in Swift for iOS and macOS, with no
dependencies beyond Apple's system frameworks. MIT licensed.

| Product | What it is | State |
|---|---|---|
| `RemoteCore` | The interface every backend is written against: connection state, input events, keysyms, frame surfaces, statistics. | In use by a+Terminal. |
| `PlusRFB` | Our own RFB (VNC) client. | Placeholder. No code yet. |
| `PlusARD` | Our own Apple Screen Sharing client. | Placeholder. Not started. |

The package stands alone. It builds and tests with nothing else checked out,
and it depends on no app that uses it: it imports no app module, names no
path outside its own folder and reads no app build setting.

## Building and testing

```sh
swift build
swift test
```

Both need Xcode's toolchain (not the command line tools alone). The package
also builds and tests for the iOS simulator:

```sh
xcodebuild -scheme PlusRemote-Package -destination 'platform=iOS Simulator,name=<an installed iPhone>' test
```

`scripts/check-package.sh` checks the package's own rules (no dependencies,
the allowed imports, this README's API list, no personal hosts). Run it
before every commit.

Requirements: Swift 6.2 or later, the macOS 26 or iOS 26 SDK or later.

## API

Everything public is in `RemoteCore`. Each declaration has a documentation
comment that states its contract; this is the list.

**The backend**

- `RemoteDesktopBackend` (protocol, main actor): one connection to one
  remote desktop. `connect()`, `disconnect()`, `key(_:down:)`,
  `pointer(x:y:buttons:)`, `scroll(x:y:dx:dy:)`, `sendClipboard(_:)`,
  `requestDisplay(size:)`, and the properties `delegate`, `capabilities`,
  `frameSink` and `statsSink`.
- `RemoteDesktopBackendDelegate` (protocol, main actor): the connection's
  events. State changes, a credential request, the framebuffer's size, the
  pointer's shape and position, clipboard text.
- `RemoteBackendCapabilities` (option set): the optional things a backend can
  do. `clipboardSend`, `clipboardReceive`, `displaySizeRequest`,
  `updateStatistics`. A backend without a capability returns false from the
  matching call and sends nothing.

**State, errors and credentials**

- `RemoteConnectionState`: `connecting`, `connected`, `disconnecting`,
  `disconnected(RemoteBackendError?)`.
- `RemoteBackendError`: a `category` (a `RemoteBackendError.Category`:
  `authentication` or `connection`) and a `message` a person can read.
- `RemoteCredentialRequest`: what the host wants. Its `form` (a
  `RemoteCredentialRequest.Form`) is `password` or `usernameAndPassword`.
- `RemoteCredential`: `password(_:)` or `usernamePassword(username:password:)`.
  It never shows what it holds: `description` and `debugDescription` give
  the name of the case and nothing else, and `customMirror` has no children,
  so `dump` and `Mirror` show no more.

**Input**

- `RemoteKeysym`: an X11 keysym, with the constants `backspace`, `tab`,
  `return` and `escape`.
- `RemotePointerButtons` (option set): `left`, `middle`, `right`.

**Frames**

- `RemoteFrameSurface` (protocol): the pixels of the remote screen, 32-bit
  BGRA, rows top-down.
- `RemoteFrameSink` (protocol): takes a backend's frames and puts them on
  screen. The frame calls come from the backend's decoding thread; a frame on
  screen is always one whole update.
- `RemotePixelSize`: a size in whole pixels.

**Statistics**

- `RemoteUpdateStats`: what a backend measured for one update.
- `RemoteStatsSink` (protocol): receives them, one call per update.

RemoteCore collects nothing and sends nothing anywhere: statistics go to the
sink the app supplies and no further.

## Where the protocol knowledge comes from

`docs/protocol/` holds every protocol fact the code relies on, in our own
words, each with its source. The rules about which sources may be read are in
`CLAUDE.md`. They are strict, and they apply to every contributor.

## Licence

MIT. Copyright (c) 2026 Aaron Character. See `LICENSE`.
