# Changelog

Changes to the package's public API and behaviour, newest first. The package
has no release yet; the first tag will be `0.1.0`. Until then the public API
can change in any commit, and each change is listed here.

## Unreleased

- `PlusRFBBackend.InvitedViewer` starts a single view-only session on a
  pinned TLS connection. It waits for approval and requests fixed-size Raw
  updates, including partial changes and empty heartbeats. Its `Event`
  and `Failure` types expose frames and local status. The ordinary backend
  and its credential delegate keep their existing behaviour.

- `PlusRFB`: the account login of a Mac, security type 30
  (`docs/protocol/rfb.md` 15). The client now takes None, then type 30, then
  the VNC password; a host that offers type 30 is never answered with the VNC
  password. It reads the generator and the key size, refuses a key size
  outside 16 to 512 bytes before the prime is read, checks the prime and the
  host's value, and only then asks the delegate for a name and a password
  (`usernameAndPassword`); a password alone, no answer, or a name or a
  password of more than 63 UTF-8 bytes or with a zero byte in it ends the
  connection as an authentication failure before anything is sent. With no
  answer the sentence is "This host asks for an account name and a password,
  and they are not both saved for it.", which holds also for an owner that has
  a password and no name; for the VNC password it stays "No password is saved
  for this host." The arithmetic is `BigUInt`'s and runs on the connection's
  reading queue, where `disconnect()` stops it within one window of the
  exponent; its time does not count against the handshake's 20 seconds. The
  login is sent in a turn of its own after the computation, so that a host
  that closed meanwhile is reported as closed while waiting for the password,
  not as having refused it, and is sent nothing more. MD5 is CryptoKit's, AES
  and the random bytes are CommonCrypto's. Wiped after use: the name, the
  password, the private value, the secret, the client's own copy of the key
  and the plain block; the digest CryptoKit returns, which is the key as well,
  cannot be overwritten and is not. The private value is drawn again while a
  value it gives begins with a zero byte, up to 3 times, so that the two open
  questions of the specification about padding cannot matter; the limit also
  bounds what a host can make a login cost, since its values can make nearly
  every draw begin with zero: 8 powers where an ordinary login does 2. Tested
  against the worked example of the notes byte for byte, both ends in the
  tests, every refusal, through the whole client, by fuzzing (the handshake
  target takes the login; a new target, `login-values`, reads its values at
  their edges), and against a Mac played by the tests over loopback. One
  real Mac (macOS 27.3) has accepted every login (`docs/protocol/rfb.md`
  18.8). `LiveMacLoginTests` is the test for that, run by hand with a forward
  and an owner-only login file, and skipped otherwise.
- `PlusRFB`: `BigUInt`, our own small unsigned integer for the account login
  of a Mac (`docs/protocol/rfb.md` 15), `package` and not public. It reads
  and writes numbers of up to 512 bytes, compares them, and raises one to a
  power modulo an odd number by Montgomery's method with a fixed window of 4
  bits, reading the table under a mask; no division, no unsafe flag. A value
  never shows its digits, and `wipe()` overwrites it where it lies. Checked
  against Python's integers on 5,284 cases, 37 of which are in the tests;
  `docs/benchmarks.md` has its timings. Nothing uses it yet.
- `PlusRFB`: the whole picture comes first. A Mac answers only the latest
  update request it holds, and the incremental request the client sent
  behind its first request for everything took that request's place: on a
  Mac with macOS 27.3, in 5 of 6 logins no rectangle of the whole picture
  came in 20 seconds, only the places that changed. With a draft of this
  change the client got the whole picture in 8 of 8 logins on the same Mac,
  2.2 to 3.0 seconds after it was connected. The client now sends the
  request for everything alone, and after one it sends nothing but such a
  request until the area of the pixel rectangles that arrive (CopyRect
  included, pointer shapes not) reaches the area asked for; the request held
  back goes out at the header of the rectangle that completes it. An update
  that could answer the request and ends without the picture, such as the
  pointer's shape alone, brings the request for everything again, at most 3
  times for one picture, and what was counted stays counted. After a change
  of size the count starts again, and the request for everything leaves when
  the update that holds the change ends. In ordinary running one incremental
  request goes out at every update header, as before, and one is outstanding
  where there were two, until a change of size can make it two again
  (`docs/protocol/rfb.md` 3.11, 5.3, 8.2, 13.3 and 19, row 32; what the Mac
  showed is in 18.8). Against the test container, which
  merges requests, the first whole picture came as fast as before.
- `PlusRFB` live tests: one more, which connects to the test container 120
  times and times the first whole picture, from the first surface to the end
  call by which every pixel has come, also for the connections whose first
  update holds the pointer's shape and no pixel. `ScriptedStream`, the
  tests' scripted host, can answer the client's update requests as they
  come, as a host that merges them or as one that keeps only the latest.
- `scripts/check-package.sh` requires `docs/protocol/ard.md`, the notes on
  Apple Screen Sharing that PlusARD is to be written from, as it requires
  `rfb.md`. `CLAUDE.md` says that the one write-up it names has been read
  for those notes and is closed again, lists the published standards that
  may be read, and has a table of the PlusRFB files that are to follow
  sections of `ard.md`. No code changes.
- `scripts/check-package.sh` checks the imports of the scripts in
  `scripts/` as well as those of the sources and tests. `CryptoKit`, which
  `scripts/rfbcap.swift` imports for its digests, joins the allowed list.
- `PlusRFBBackend`: after `disconnect()` the owner no longer hears
  `.connecting`, also when `connect()` was called in the same turn of the
  main actor. Documentation only: `PlusRFBBackend` says that whole updates
  received before a host ended the connection can still reach the frame sink
  after `.disconnected`, rule 5 of `RemoteFrameSink` allows a backend that,
  and `RemoteUpdateStats.duration` says that it does not count the time an
  update waited, received, behind the one before it.
- `PlusRFB`: a host that closes the connection while the owner is asked for
  a password ends the wait at once, also when it had sent bytes it had no
  reason to send yet. It is reported as closed while waiting for the
  password, and no longer as a refused password once the owner has answered.
  Bytes such a host sends meanwhile are kept unread, one piece's worth and no
  more (`docs/protocol/rfb.md` 3.12).
- `PlusRFB`: a host's text, a refusal's reason or the desktop's name, is
  shown with its format characters (a right-to-left override, a zero-width
  space, a byte-order mark) turned into spaces, as its control characters
  already were, so that the sentence a person reads cannot show other words,
  or another order, than the host sent (`docs/protocol/rfb.md` 2.2).
- `PlusRFB` fuzz tests: the target that runs the whole client also checks
  what the client writes in answer (its two opening messages, then update
  requests only, and no more of them than two and one for each update
  header) and is given many more changes of size, now and then several in a
  row. A new target, `framer-standard`, frames updates at the real limits of
  `docs/protocol/rfb.md` 19: sizes up to 16,384 and 40,000,000 pixels and
  places at their edges, in rectangles that carry next to no data.
- `PlusRFB`: a host that changes the size of the screen again and again
  costs the client one request and one surface. The request for everything
  that follows a change of size (`docs/protocol/rfb.md` 8.2) is now the next
  request that the limits of section 19, row 32 allow, and a further change
  asks for nothing more until it has left; changes of size with no pixel
  rectangle between them make one surface, of the last size, keeping only what
  every size of the run had; and the delegate hears the newest size, not
  every one. Before, 4,001 changes in one update of 48 KB cost 4,001
  requests, surfaces and calls on the main actor.
- `PlusRFB`: tests against a real server, and benchmarks of the decoders.
  `LiveServerTests` connect the whole client, over the system's TCP, to a VNC
  server on this machine's loopback address that `PLUSRFB_LIVE_SERVER`
  names, and to no other host; without it they are skipped. They know the
  picture of the test container of `docs/protocol/rfb.md`: at each pixel
  format, with Raw, Hextile and ZRLE alone and with the balanced list, the
  client has to stay connected, receive pixels and show a frame marker that
  is never torn; Hextile and ZRLE have to give Raw's picture of a region
  that stands still; the handshakes of 3.3 and 3.7, a slow screen, a refused
  port and a disconnect in the handshake and between updates are played; and
  over twenty seconds they count how many of the server's frames reached the
  screen. `DecoderBenchmarks` decode whole frames of 1920 by 1080 and 5120 by
  2880 through the real decoders into a real surface, and compare each with
  a yardstick timed in the same process: copying the bytes, moving the rows,
  inflating the same zlib stream and writing the picture once. An ordinary
  run decodes every case once at 64 by 64 and checks the picture; with
  `PLUSRFB_BENCH=1` in an optimised build the ratios are held against
  limits. `docs/benchmarks.md` has the figures. Neither changes the client.
- Recorded connections to a real server, and the tool that makes them.
  `scripts/rfbcap.swift` is one file run as a script: a relay on the loopback
  address that writes down every byte both ways, a scripted client that holds
  no credential, and commands that check, show, scrub and describe a
  recording. It shares no code with `PlusRFB` and decodes no pixel. The first
  five recordings are of TigerVNC 1.13.1: the handshakes of 3.3 and 3.7, and
  the same 128 by 64 pixels as Raw, Hextile, ZRLE and Raw at 32, 16 and 8
  bits. The tests play each to the whole client, cut four ways, and every
  encoding has to give the Raw picture; the fuzz tests change them. Rule 8 of
  `CLAUDE.md` says what a recording and its note have to be, and
  `scripts/check-package.sh` checks it.
- `PlusRFB`: fuzz tests for everything that reads what a host sends: the
  handshake, the framer, each decoder at each pixel format, one ZRLE tile,
  Hextile's lengths, the bounded inflate, pointer shapes, clipboard text, and
  the whole client. In this process, from fixed seeds and with a fixed number
  of cases, so a run can be had again. Each case asks for eight things, from
  "no store outside the pixels" to "the same picture as the plain decoder of
  the tests"; `Tests/PlusRFBTests/FuzzTests.swift` lists them. A file names the
  case that is running, and a watchdog ends one that does not end itself.
  In the client they have found nothing wrong so far; in the notes, the bound
  of section 19, row 25, which was one item too low.
- `PlusRFB`: a ledger of the memory the client asks for itself, internal to
  the package and only there for tests. `RFBLimits.memory` counts every
  buffer whose size follows from something a host sent (a field of the
  handshake, the framebuffer, a pointer shape) and the decoders' own, and
  `RFBLimits.worstCase(for:)` says how much that can be at any one moment for
  a connection's largest framebuffer. Without a ledger, which is how every
  connection runs, nothing is counted.
- `PlusRFB`: the client. New public types: `PlusRFBBackend`, a
  `RemoteDesktopBackend` that speaks RFB, and `PlusRFBConfiguration` with
  `PlusRFBConfiguration.Quality`. Rule 5 of `CLAUDE.md` now says that a client
  adds the type that makes it and that type's configuration to what is public.
  It signs in with no login or with a VNC password, reads Raw, CopyRect,
  Hextile, ZRLE, pointer shapes, changes of size and LastRect at 32 and 16
  bits a pixel, sends keys, the pointer and the wheel, and carries Latin-1
  clipboard text both ways. Two actors do the work, each on a serial queue of
  its own: one reads, frames and writes and never waits, the other decodes
  into one IOSurface and makes every call to the frame sink. So the sink only
  ever sees whole updates, nothing is written while it is inside its end call,
  and what is received and not yet decoded is bounded at 8 MiB and one piece
  whatever the host sends: then reading stops and TCP holds the host back.
  `.disconnected` is the last event a delegate gets, and a connection that is
  over leaves nothing alive.
- `RemoteCore`: comments on `RemoteUpdateStats` only. `duration` says what a
  backend reports that decodes parts of an update on other threads, and
  `rectangleEncodings` that rectangles without pixels are not listed.
- `PlusRFB`: the parts the client's two lanes will share, all internal to the
  package. `Inbox` is the first-in first-out queue between the reader and the
  decoder: it wakes the decoder only when no drain is under way, lets go of an
  item's bytes the moment the item is taken, and never refuses one, because a
  full queue is for the reader to notice. `LatestSlot` holds one value for the
  main actor, the newest. `InputEncoder` turns keys, the pointer and the wheel
  into messages (`docs/protocol/rfb.md`, sections 5.4 and 5.5), with the
  positions clamped, the wheel released at the end of every step, and the
  modifier keysyms of section 15.5, row 11 for a host that greets as a Mac
  does. `CutText` converts clipboard text to and from Latin-1 (section 14.2).
  `UpdateMeter` splits the time of an update into decoding, waiting for bytes
  and the owner's callbacks.
- `PlusRFB`: ZRLE and the bounded inflate, internal to the package.
  `Inflater` is one zlib stream of a connection, decompressed with the
  system's zlib into room the caller offers and never a byte more, which is
  the guard against data built to expand without end. `ZRLEDecoder` reads
  every kind of tile of `docs/protocol/rfb.md`, section 7.6, also those no
  server has been seen to send, from the connection's one stream: the
  decompressed bytes land in a fixed buffer of twice the largest tile, whole
  tiles are drawn from it, and every one of a rectangle's bytes goes through
  the decompressor, the flush after the last tile included. What a rectangle
  decodes to, and the failure a bad one ends in, depend on its bytes alone
  and never on the pieces they arrived in; section 7.7 of the notes now says
  why that needs care with zlib and has the vector. `InflateBlock`, for
  rectangles whose decompressed size is known beforehand, lets exactly that
  many bytes out. zlib joins the allowed imports.
- `PlusRFB`: the framebuffer and the first decoders, all internal to the
  package. `RFBFramebuffer` is the remote screen as one IOSurface in exactly
  the layout `RemoteFrameSurface` asks for, with its size checked against
  `docs/protocol/rfb.md`, section 19, row 5, before anything is allocated.
  It starts as opaque black, and every pixel is stored with 255 in its
  fourth byte, because a reader that goes through Core Image takes that byte
  for alpha. `PixelCanvas` is the only code that stores into pixel memory: a
  decoder asks it for a row, a fill or a move inside its own rectangle, and
  the numbers are checked before memory is touched. Raw, CopyRect and
  Hextile decode straight into the surface from bytes that arrive in pieces
  of any size, at 32, 16 and 8 bits a pixel, and the Cursor rectangle
  becomes a premultiplied picture; each decoder counts what it consumed
  against what the framer passed on. The loops that touch pixels carry the
  compiler's own no-allocation annotation, so a loop that allocates does not
  build. Nothing drives the decoders yet outside the tests, which compare
  them, pixel for pixel, with a second decoder written from the notes alone.
- `PlusRFB`: what stands between the socket and the decoders, all internal
  to the package. The framer finds where each of the server's messages ends:
  it reads type bytes, headers, counts and lengths, checks every one against
  its row of `docs/protocol/rfb.md`, section 19, before it is used, and
  passes the bytes between them on as slices of the pieces they arrived in,
  with a plan for each rectangle so that no decoder reads a length again. It
  frames the four core messages and Raw, CopyRect, Hextile, ZRLE, Cursor,
  DesktopSize and LastRect; anything else ends the connection with a failure
  that names it. Received bytes are counted at the whole size of the piece
  they arrived in for as long as anything refers to them, which is what lets
  a reader bound memory. Hextile's lengths come from two functions the
  decoder will share. The flow controller decides when to ask for more: the
  next request at each update's header, at most two outstanding, none while
  two updates wait to be shown, at most 120 a second. Its half for
  continuous updates is written and tested and cannot be reached yet: no
  message that leads there is accepted.
- `PlusRFB`: the handshake, internal to the package, as a state machine with
  no socket and no clock: versions 3.3, 3.7 and 3.8 (a greeting above 3.8,
  such as a Mac's 3.889, is answered with 3.8), security types None and VNC
  authentication, ClientInit and ServerInit, with every length of
  `docs/protocol/rfb.md`, section 19, rows 1, 2 and 5 checked before a byte
  is kept. The VNC password response is DES through CommonCrypto with each
  key byte mirrored (section 3.7 of the notes has the vectors). A
  credential's bytes live in a buffer that is wiped after its one use and
  never shown. The login by account (type 30) is not built yet, and until it
  is nothing is taken from a host that offers it: such a host's VNC password
  challenge is never answered, so an account's password cannot leave as a
  response whose key can be searched for offline. CommonCrypto joins the
  allowed imports.
- `PlusRFB`: the byte stream the client will read and write, and its first
  carrier, both internal to the package. `RemoteByteStream` is the seam
  between the client and whatever carries its bytes: bytes arrive only when
  they are asked for, one piece for each request, which is how a client that
  is behind holds a host back. `NetworkByteStream` carries them over one TCP
  connection of the system's network stack, to the host and port it is
  given, with every keep-alive figure set so that a path that died is
  noticed in about 45 seconds. It is the only source file of the package
  that imports Network. Nothing connects yet: no code of the module makes a
  stream.
- `PlusRFB`: the first pieces of the client, written from
  `docs/protocol/rfb.md` and all internal: the client's limits (section 19 of
  those notes, one value a test can lower), its closed list of failures with
  the sentence each one shows, the protocol's numbers, a bounds-checked
  reader of the wire's basic types, the six core messages the client sends,
  and the three pixel formats with their CPIXEL and TPIXEL sizes and colour
  tables. The module still does nothing by itself and has no public API. The
  placeholder type that said so is gone.
- `RemoteCore`: `RemoteKeyboard.releaseStickyModifiers(at:)` lets go of the
  sticky modifiers alone, for an owner whose key bar or drawn keyboard has
  left the screen. A locked modifier comes up, an armed one goes off with
  nothing sent, and a modifier tap that still waits behind text is forgotten, so
  it can never arrive later as a lone tap. Text that is being typed, keys
  that are down and Caps Lock are not touched, and a modifier that a held
  key or a click is using goes off with it. `docs/keyboard.md` (section 10)
  has the row.
- `RemoteCore`: a drawn fn key. `RemoteKeyPress.functionKeyUsage` is the
  key number of an fn key an app draws, the package's own, above every USB
  key number. While a drawn key with it is down, `RemoteKeyboard`'s fn layer
  is on, as it is while `RemoteModifier.function` is armed or locked; nothing
  is sent for the key, it never repeats and it uses no armed modifier up. A
  hardware key that reports the number is not fn. `docs/keyboard.md`
  (section 6, item 7) and `docs/protocol/rfb.md` (section 1.8) say so.
- `RemoteCore`: four corrections to `RemoteKeyboard`. No public declaration
  changed. An accent made with Option on a hardware keyboard is composed
  once, by the host, which has the accent as an Alt chord: the letter after
  it is sent as itself, where the composed letter was sent as well, and a key
  that does not combine with an accent is typed, where it was lost. A held
  key stops repeating when Control, Alt or Super goes down or comes up: it
  went on as another combination, such as a plain "z" after Command-Z. A
  shortcut on a layout without Latin letters sends the Latin letter of the
  key's position. A letter in a shortcut never carries an accent the system
  put on it, while a digit on a key that is a letter without Shift (French)
  stays a digit, in a shortcut and after an accent. `docs/keyboard.md` has the
  rules and what is open, and now says what the pace of
  typed text bounds: characters in one call, not key events.
- `RemoteCore`: `RemoteKeyboard`, the keyboard layer, with
  `RemoteKeyboard.Configuration`. It turns text, key bar taps, sticky
  modifiers, shortcuts and physical keys (a hardware keyboard, or keys an app
  draws) into key events with real timing: a character is sent the way a US
  keyboard sends it, with Shift made to agree with it; Caps Lock is applied
  and never sent; a held key repeats as an up and a down (a setting); text of
  several characters is typed literally and at a pace; armed and locked
  modifiers, a click under an armed modifier, and releasing everything. A
  value with no clock: every call takes the time, and `nextDeadline` says
  when to call `advance(to:)`. `docs/keyboard.md` gives its rules. Rule 5 of
  `CLAUDE.md` now names the keyboard layer among what is public.
- `RemoteCore`: the keysym table and the values of a keyboard.
  `RemoteKeysym` gains `insert`, `forwardDelete`, `home`, `end`, `pageUp`,
  `pageDown`, `leftArrow`, `upArrow`, `rightArrow`, `downArrow`, and the
  left and right Shift, Control, Alt and Super keys (`shiftLeft` to
  `superRight`). New value types: `RemoteKeyEvent`, `RemoteModifier`,
  `RemoteModifierState`, `RemoteModifierFlags`, `RemoteNamedKey`,
  `RemoteKey`, `RemoteKeyPress` (with `RemoteKeyPress.Source` and
  `RemoteKeyPress.ID`) and `RemoteShortcut`. Not public: the rule from a
  character to its keysym and to the Shift a US keyboard holds for it, and
  the map from USB key numbers. `docs/protocol/rfb.md` now records the value
  and the source of every key and character, with our own capture for the
  values the RFC does not have.
- `RemoteCore`: `RemoteCredential` is `CustomReflectable`, and its mirror has
  no children. `dump` now writes one line for a credential, the one it takes
  from `debugDescription`, and no longer lists under it what the credential
  holds. A `Mirror` of a credential has no children.
- `RemoteCore`: the first version of the backend interface.
  `RemoteDesktopBackend` and `RemoteDesktopBackendDelegate`; connection state
  and errors (`RemoteConnectionState`, `RemoteBackendError`); credentials
  (`RemoteCredentialRequest`, `RemoteCredential`); capabilities
  (`RemoteBackendCapabilities`); input (`RemoteKeysym`,
  `RemotePointerButtons`); frames (`RemoteFrameSurface`, `RemoteFrameSink`,
  `RemotePixelSize`); statistics (`RemoteUpdateStats`, `RemoteStatsSink`).
- `PlusRFB` and `PlusARD`: placeholder targets with no public API.
