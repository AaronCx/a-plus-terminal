# PlusRemote

A remote desktop client stack in Swift for iOS and macOS, with no
dependencies beyond Apple's system frameworks. MIT licensed.

| Product | What it is | State |
|---|---|---|
| `RemoteCore` | The interface every backend is written against: connection state, input events, keysyms, the keyboard layer, frame surfaces, statistics. | In use by a+Terminal. |
| `PlusRFB` | Our own RFB (VNC) client. | A whole client, written from `docs/protocol/rfb.md`. In a+Terminal's test builds, behind a switch; not in an App Store build yet. It has: no login, the VNC password, and the account login of a Mac (security type 30, with our own small integer arithmetic); Raw, CopyRect, Hextile and ZRLE; pointer shapes; changes of size; the clipboard. Still to come: Tight with JPEG, continuous updates, and asking a host for a size. |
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
the allowed imports, this README's API list, no personal hosts, the recorded
connections and their notes). Run it before every commit.

Three kinds of test run only when asked. `LiveServerTests` connect to a VNC
server on this machine's loopback address that `PLUSRFB_LIVE_SERVER` names,
and are skipped without it. `LiveMacLoginTests` sign in to a Mac through a
forward to this machine's loopback address that `PLUSRFB_LIVE_MAC` names,
with the account in an owner-only file that `PLUSRFB_LIVE_MAC_LOGIN` names,
and are skipped without both; the same probe runs against a Mac played by
the tests in every run. `DecoderBenchmarks` and the timings in
`BigUIntTests` run when `PLUSRFB_BENCH=1` is set, in an optimised build;
`docs/benchmarks.md` has the last figures. `CLAUDE.md` gives the commands.

`scripts/rfbcap.swift` records a connection to a VNC server for the tests,
and checks, scrubs and describes such recordings. Its first lines say how.

Requirements: Swift 6.2 or later, the macOS 26 or iOS 26 SDK or later.

## API

`RemoteCore` holds the interface that every client is written against, and
almost everything public is there. A client adds two types and no more: the
one that makes it, and that type's configuration. Every public type has a
documentation comment that states its contract. This is the list: every
public type, one list item each, with its members.

**The backend**

- `RemoteDesktopBackend` (protocol, main actor): one connection to one
  remote desktop. `connect()`, `disconnect()`, `key(_:down:)`,
  `pointer(x:y:buttons:)`, `scroll(x:y:dx:dy:)`, `sendClipboard(_:)`,
  `requestDisplay(size:)`, and the properties `delegate`, `capabilities`,
  `frameSink` and `statsSink`. `sendClipboard(_:)` and
  `requestDisplay(size:)` have default implementations that return false.
- `RemoteDesktopBackendDelegate` (protocol, main actor): the connection's
  events. `backend(_:didChangeState:)`, `backend(_:didRequest:completion:)`
  (a credential request, answered through `completion`),
  `backend(_:didChangeFramebufferSize:)`,
  `backend(_:didUpdateCursorShape:hotspot:)`, `backend(_:didMovePointerTo:)`
  and `backend(_:didReceiveClipboard:)`, which has a default implementation
  that ignores the text.
- `RemoteBackendCapabilities` (option set, its `rawValue` a `UInt32`): the
  optional things a backend can do. `init(rawValue:)`, and the options
  `clipboardSend`, `clipboardReceive`, `displaySizeRequest` and
  `updateStatistics`. A backend without a capability returns false from the
  matching call and sends nothing.

**State, errors and credentials**

- `RemoteConnectionState`: `connecting`, `connected`, `disconnecting`,
  `disconnected(RemoteBackendError?)`.
- `RemoteBackendError` (an `Error`): `init(_:message:)`, a `category` (a
  `RemoteBackendError.Category`: `authentication` or `connection`) and a
  `message` a person can read, which is also its `errorDescription`.
- `RemoteCredentialRequest`: what the host wants. `init(form:)`; its `form`
  (a `RemoteCredentialRequest.Form`) is `password` or `usernameAndPassword`.
- `RemoteCredential`: `password(_:)` or `usernamePassword(username:password:)`.
  It never shows what it holds: `description` and `debugDescription` give
  the name of the case and nothing else, and `customMirror` has no children,
  so `dump` and `Mirror` show no more.

**Input**

- `RemoteKeysym`: an X11 keysym. `rawValue` (a `UInt32`), `init(rawValue:)`,
  `init(_:)`, and the constants `backspace`, `tab`, `return`, `escape`,
  `insert`, `forwardDelete`, `home`, `end`, `pageUp`, `pageDown`,
  `leftArrow`, `upArrow`, `rightArrow`, `downArrow`, `shiftLeft`,
  `shiftRight`, `controlLeft`, `controlRight`, `altLeft`, `altRight`,
  `superLeft` and `superRight`. `docs/protocol/rfb.md` has the value of each
  and where it comes from.
- `RemotePointerButtons` (option set, its `rawValue` a `UInt8`):
  `init(rawValue:)`, and the buttons `left`, `middle` and `right`.

**Keyboard values**

Plain values for what a person did on a keyboard and for what goes to the
host, so that no user-interface framework is needed to describe either.

- `RemoteKeyEvent`: one key going down or coming up on the host. `keysym`,
  `down` and `init(keysym:down:)`.
- `RemoteModifier`: the modifiers of a keyboard, by what the key is called
  on the client: `control`, `option`, `shift`, `command`, `windows` and
  `function`. Its `rawValue` is a `String`, and `allCases` lists them.
- `RemoteModifierState`: a modifier as a key bar shows it: `off`, `armed`
  (it applies to the next key or click) or `locked`.
- `RemoteModifierFlags` (option set, its `rawValue` a `UInt8`): the modifier
  state a hardware keyboard reports with a key press. `init(rawValue:)`, and
  the options `capsLock`, `shift`, `control`, `option`, `command` and
  `numericPad`.
- `RemoteNamedKey`: a key that has a name and no character. `escape`, `tab`,
  `return`, `backspace`, `forwardDelete`, `insert`, `home`, `end`, `pageUp`,
  `pageDown`, `leftArrow`, `upArrow`, `rightArrow`, `downArrow` and `f1` to
  `f12`. Its `rawValue` is a `String`, and `allCases` lists them.
- `RemoteKey`: the key of a key bar or of a shortcut: `character(_:)` or
  `named(_:)`.
- `RemoteKeyPress`: one physical key going down, named by its USB key number
  (a position on the keyboard, not a character).
  `init(source:usage:characters:charactersIgnoringModifiers:modifiers:)`,
  `id`, `characters`, `charactersIgnoringModifiers` and `modifiers`. Its
  `RemoteKeyPress.Source` is `hardware` (the two strings and the flags are
  what the system reported) or `drawn` (a key an app drew, which has a
  position only). Its `RemoteKeyPress.ID` names the key for its release:
  `source`, `usage` and `init(source:usage:)`. `functionKeyUsage` is the
  key number of an fn key an app draws, the package's own and above every
  USB key number: while such a drawn key is down the fn layer is on, and
  nothing is sent for the key itself.
- `RemoteShortcut`: a key combination sent as one action. `init(_:_:)`,
  `modifiers` and `key`, which is nil for the modifiers alone.

**The keyboard layer**

- `RemoteKeyboard`: turns what a person does on a keyboard into key events
  for the host, with real timing. A value with no clock and no timer: every
  call takes the time and returns the `RemoteKeyEvent`s to send, in order.
  `init(configuration:)` and `configuration`. The sources:
  `insertText(_:at:)`, `tap(_:at:)`, `keyDown(_:at:)`, `keyUp(_:at:)`,
  `tapModifier(_:at:)` and `perform(_:at:)`. Around a click:
  `pointerButtonsWillGoDown(at:)` and `pointerButtonsDidGoUp(at:)`. Time:
  `nextDeadline` (when to call `advance(to:)` next, or nil) and
  `advance(to:)`. Letting go: `releaseKeys(from:at:)`,
  `releaseStickyModifiers(at:)`, `releaseAll(at:)`, `reset()` and
  `setConfiguration(_:at:)`. What a key bar shows:
  `state(of:)`, `isCapsLockOn` and `pendingTextCount`. Its
  `RemoteKeyboard.Configuration` holds `commandSendsControl`,
  `repeatsHeldKeys`, `repeatDelay`, `repeatInterval`, `doubleTapWindow`,
  `textBurst`, `textSlice`, `textInterval` and `maximumTextLength`, and has
  `init()` for the defaults. `docs/keyboard.md` gives its rules and the
  reasons for them.

**Frames**

- `RemoteFrameSurface` (protocol): the pixels of the remote screen, 32-bit
  BGRA, rows top-down. `pixelWidth`, `pixelHeight`, `ioSurface` and
  `withReadAccess(_:)`.
- `RemoteFrameSink` (protocol): takes a backend's frames and puts them on
  screen. `attach(source:)`, `framebufferDidChange(_:source:)`,
  `framebufferDidUpdate(_:x:y:width:height:source:)`,
  `framebufferUpdateDidEnd(source:)` and `detach(source:)`. The frame calls
  come from the backend's decoding thread; a frame on screen is always one
  whole update.
- `RemotePixelSize`: a size in whole pixels. `init(width:height:)`, `width`
  and `height`.

**Statistics**

- `RemoteUpdateStats`: what a backend measured for one update.
  `rectangleEncodings`, `duration`, `readWait`, `callbackTime`, `byteCount`
  and `framebufferSize`, all set through
  `init(rectangleEncodings:duration:readWait:callbackTime:byteCount:framebufferSize:)`.
- `RemoteStatsSink` (protocol): receives them, one call per update, as
  `backendDidFinishUpdate(_:)`.

RemoteCore collects nothing and sends nothing anywhere: statistics go to the
sink the app supplies and no further.

**The RFB (VNC) client**

In the module `PlusRFB`:

- `PlusRFBBackend` (class, main actor): a `RemoteDesktopBackend` that speaks
  RFB. One object is one connection. `init(configuration:)`, and the
  interface's own members and no others: `connect()`, `disconnect()`,
  `key(_:down:)`, `pointer(x:y:buttons:)`, `scroll(x:y:dx:dy:)`,
  `sendClipboard(_:)` (false for a text of more than 1 MiB),
  `requestDisplay(size:)` (always false: this client does not ask a host for
  a size yet), `delegate`, `capabilities` (`updateStatistics` from the start,
  `clipboardSend` and `clipboardReceive` as well while the connection is up),
  `frameSink` and `statsSink`. It never calls
  `backend(_:didMovePointerTo:)`: section 8.5 of `docs/protocol/rfb.md` says
  why.
- `PlusRFBConfiguration`: where the connection goes and what the host is asked
  for. `init(host:port:quality:)`, with port 5900 and the balanced quality as
  defaults, and `host`, `port` and `quality`. Its
  `PlusRFBConfiguration.Quality` is `sharp`, `balanced` or `fast`; its
  `rawValue` is a `String`, and `allCases` lists them. The credential is not
  part of it: the delegate is asked for one when the host wants it, a
  password alone (`password`) for the VNC password, a name and a password
  (`usernameAndPassword`) for the account login of a Mac. A host that offers
  the account login is never answered with the VNC password.

## Where the protocol knowledge comes from

`docs/protocol/` holds every protocol fact the code relies on, in our own
words, each with its source. `docs/keyboard.md` gives the rules of the
keyboard layer that rest on them. The rules about which sources may be read
are in `CLAUDE.md`. They are strict, and they apply to every contributor.

## Licence

MIT. Copyright (c) 2026 Aaron Character. See `LICENSE`.
