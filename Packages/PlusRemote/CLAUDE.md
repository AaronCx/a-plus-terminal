# PlusRemote: rules for anyone, human or agent, who works in this folder

This folder is one Swift package with three products: `RemoteCore` (the
backend interface), `PlusRFB` (our own VNC client) and `PlusARD` (our own
Apple Screen Sharing client). It is written to stand alone: it can sit inside
an app's repository as a folder or be a repository of its own, and nothing in
it may depend on which. Write everything here as if it were its own
repository.

## Clean-room rule (hard rule, no exceptions)

This code is written from documents and from our own observation, never from
another project's code.

**You may read:**

- RFC 6143 (the RFB protocol) and the community RFB protocol specification,
  as prose.
- Apple's public developer documentation.
- Our own observation: packet captures, logs, and the behaviour of real Macs
  and real VNC servers.
- Facts, and only facts, from the reverse-engineered protocol write-up
  `docs/apple_vnc_rfc.md` in the iShareScreen project, read as a document.
  **Read, and closed again:** Aaron said yes to this one file on 2026-12-13.
  It was read for the notes in `docs/protocol/ard.md` and for nothing else.
  PlusARD's code is written from those notes, and whoever writes it does not
  open the write-up. If the notes lack something, stop and ask Aaron. The yes
  covers no other file of that project.
- These published standards, as prose, which Aaron allowed on 2026-12-13:
  RFC 5054 and RFC 2945 (SRP), RFC 3526 (the groups for key exchange),
  RFC 8017 and RFC 8018 (RSA padding and PBKDF2); and for High Performance
  and sound RFC 3550, RFC 3551, RFC 3711, RFC 7714, RFC 4585, RFC 5104,
  RFC 7798, RFC 4566 and RFC 3640. What PlusARD takes from them is written
  in `docs/protocol/ard.md` first, like every other fact. Any other
  standard is allowed only once Aaron has said yes to it;
  `docs/protocol/ard.md`, section 36, lists the ones that wait.

**You may not open, fetch, search for or copy from the implementation code of
any other VNC or screen-sharing project.** By name:

- LibVNCClient and LibVNCServer (LibVNC)
- TigerVNC
- noVNC
- UltraVNC
- Marionette, any part of it, including its Apache-licensed packages
- iShareScreen: its `src/`, its `tools/` and its tests
- Pippin
- OrchardScreen
- OpenScreens
- Screens

The list names the projects we know of. The rule covers every other one too.

Also forbidden: copying another project's prose, tables of constants or test
vectors wholesale, and pasting text from the iShareScreen write-up into this
repository.

The former exception for the MIT-licensed RoyalVNCKit shipped by earlier
versions has ended. Its citations in the protocol notes preserve the origin
of earlier observations. Do not open, fetch, search for or copy its
implementation for new work. Use the allowed sources above.

If you are not sure whether a source is allowed, it is not. Stop and ask
Aaron.

## Every protocol fact has a written source

Before code relies on a protocol fact, the fact is written in our own words
in `docs/protocol/` (`rfb.md`, `ard.md`) with where it came from: the
section of the RFC, the section of the write-up, or our own capture. Test
vectors are our own. `docs/protocol/README.md` says how to write a source
note.

## PlusRFB files that follow `ard.md`

PlusARD is to be built on PlusRFB: one link, one framer, one decoder and one
input encoder for both clients, which PlusARD reaches through `package`
declarations and fills with Apple's knowledge. No file of PlusRFB names an
Apple message type, an Apple encoding number, login type 33 or the records'
digest. Three Apple facts are in PlusRFB, and no others: the greeting
3.889 (`HandshakeMachine.isAppleHost`), the four modifier keysyms
(`AppleKeyMap`), and login type 30, whose number it knows and whose login it
is to have. Beyond them, some mechanisms are to exist in PlusRFB only
because Apple's protocol needs them, so a change to the section of
`docs/protocol/ard.md` that one follows changes a PlusRFB file. A pull
request that changes one of these sections of the notes is reviewed together
with the PlusRFB file it moves.

This table is a plan: the declarations it names come with the next pull
request that changes PlusRFB for PlusARD, each with a comment that names its
section of `ard.md`, and `scripts/check-package.sh` is then to check that
`Sources/PlusRFB` holds none of Apple's encoding numbers. Until then, of
the declarations in the table only `AppleKeyMap` exists, without that
comment.

| Section of `ard.md` | PlusRFB file that follows it |
|---|---|
| 3.2 rules 1 to 4 (where records begin), 5.2 (one piece) | `Sources/PlusRFB/Session/RFBLink.swift`: `finished`, `sendAlone` |
| 9.5, 10.2, 10.3 (records and messages, skipping, misaligned messages) | `Sources/PlusRFB/Session/ServerMessageFramer.swift`: `consumeRecord` and its rules, `MessageShape.wholeRecord`, `Delivery.skip(fullRequestAfter:)` |
| 11.2, 11.4 (automatic updates cannot be stopped; reading limits hold the Mac back) | `Sources/PlusRFB/Session/FlowController.swift`: `hostDrivesUpdates(canStop:)` |
| 17.1 (the layout sets the framebuffer's size) | `Sources/PlusRFB/Session/ServerMessageFramer.swift`: `framebufferSize`, `ResizeCause.layout` |
| 11.3 (every DesktopSize counts) | `Sources/PlusRFB/Session/ServerMessageFramer.swift`: `reportsEveryDesktopSize` |
| 5.7, 32 row 87 (arithmetic off the link, its time not counted) | `Sources/PlusRFB/Session/RFBLink.swift`: the login queue |
| 15.2 (pointer space) | `Sources/PlusRFB/Input/InputEncoder.swift`: `pointerSpace` |
| 14.2 (modifier keysyms) | `Sources/PlusRFB/Input/InputEncoder.swift`: `AppleKeyMap` |

## Package rules

`scripts/check-package.sh` checks what a script inside this folder can. A
repository that hosts the folder checks the rest (rules 1 and 9 need the
host's own names) and says how in its own documents, never in these.

1. **Nothing from a host.** No import of an app module and no path that
   leaves this folder (none that climbs to a parent folder, none that names
   a host's file), in any file: source, test, script, document or fixture.
   No `#if` on a flag that only an app's build settings define. Such a flag
   is never defined when a package is compiled, so the code inside it would
   silently never run. Beta-only code stays in the app.
2. **Zero dependencies.** Apple system frameworks and the Swift standard
   library only: no swift-crypto (use CryptoKit and CommonCrypto), no
   BigInt package (we write our own small one). `dependencies:` in
   `Package.swift` stays empty, and the manifest has no binary target, no
   system library target and no plugin.
3. **Builds alone.** `swift build` and `swift test` pass in this folder with
   nothing else checked out, on macOS, and the package builds for the iOS
   simulator. Guard any use of UIKit with `#if canImport(UIKit)`. A
   framework is imported, by a source, a test or a script of `scripts/`,
   only once it is on the list in `scripts/check-package.sh`; add it there
   in the commit that needs it.
4. **Old toolchains count.** The manifest stays at swift-tools-version 6.2
   and the code uses nothing newer than Swift 6.2 and the macOS 26 and
   iOS 26 SDKs, until every CI toolchain that builds it has moved on. A
   newer Xcode on your machine will not warn you.
5. **Public API is deliberate.** Only the backend interface, input events
   and the keyboard layer that produces them, frames and statistics, and for
   each client the one type that constructs it with that type's
   configuration, are `public`. Everything else is `internal` or
   `package`. When the public API changes, the API section of `README.md`
   and `CHANGELOG.md` change in the same commit. That section gives every
   public type a list item of its own, with its members. The script finds a
   new public type or top-level declaration that has no such item, and a
   nested type the section does not name. It refuses what it could not
   check: a public extension of a type from elsewhere, and `public` at the
   end of a line with its declaration on the next. A new public member of
   an existing type is yours to add to the README.
6. **No unsafe flags and no dynamic products** in `Package.swift`.
7. **Commits that touch this folder touch only this folder**, where
   practical, so its history can be split out cleanly.
8. **No secrets and no personal hosts** in tests, captures or documents: no
   host names (a name on a home network ends in `.local` as often as not),
   addresses, account names or passwords. Captured streams are scrubbed
   before they are committed.
   A recorded connection is a file named `.rfbcap`, made with
   `scripts/rfbcap.swift`, in a folder named `Captures` of a test target, and
   beside it is a note of the same name ending in `.md`: what was recorded
   and against what kind of host and version, what the screen showed and that
   it was generated, whether a login is in the stream, everything that was
   replaced or cut, how to record it again, and the lines `size:` and
   `sha256:`. The script refuses a recording without its note, a note whose
   size or digest is not the file's, a recording above 128 KiB, more than 2
   MiB of them together, and any other file in such a folder. Nothing can
   recognise a private pixel: what a recorded screen shows is staged before
   the recording. A recording is made once and left alone, because git keeps
   every version of it for good.
   The script finds private and tailnet
   addresses, home folders and mounted volumes, local host names, and an
   account at a host in an ssh command. It cannot recognise a bare host
   name, an account name anywhere else, or a password, and in a file that
   is not text it does not look for a home folder written with a tilde
   (among compressed bytes that shape turns up by chance). A Swift member named
   `local` or `lan` that is read through a dot looks like a local host name
   to it, and has to be given another name.
9. **Names that ship.** Everything in a library product is compiled into
   every app that links it, including an App Store build. Do not name a type,
   a symbol or a string after a beta-only feature of an app.

## Checks

In this folder, needing nothing outside it:

```sh
scripts/check-package.sh      # rules 2, 3 (the import list), 4 (the tools version), 5, 6, 8 and its recordings, the layout, the clean-room list
swift build && swift test     # rule 3, on macOS
xcodebuild -scheme PlusRemote-Package -destination 'platform=iOS Simulator,name=<an installed iPhone>' test
```

By hand, before a change to a client's lanes, its decoders or anything the
two share, the same tests twice more:

```sh
swift test -c release -Xswiftc -enable-testing    # the optimiser moves Swift's own run-time checks, and what ships is optimised
swift test --sanitize=thread
```

By hand, before a change to anything that reads what a host sends:

```sh
PLUSRFB_FUZZ_CASES=500000 swift test --filter FuzzTests    # so many inputs for each target, where an ordinary run tries a few thousand
swift test --sanitize=address
```

A fuzz test makes its inputs from fixed seeds, so every run tries the same
ones. One that fails prints its name, `<target>:<seed>:<case>`, and
`PLUSRFB_FUZZ_ONLY=<target>:<seed>:<case> swift test --filter FuzzTests` runs
that input again and prints it. After a crash the name is in the file the run
named at its start. Whatever is found is cut down by hand and becomes a named
test of the part that was wrong, beside the fix.

By hand, before a change to a decoder, optimised; the lines it prints that
begin `bench-row:` replace the table in `docs/benchmarks.md`:

```sh
PLUSRFB_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter DecoderBenchmarks
```

By hand, against a real server: the test container of `docs/protocol/rfb.md`
on this machine's loopback address, and if there is one a second instance
behind a slowed-down link. The tests know that container's picture, so they
are for it alone. Without the first variable they are skipped, and a skip is
not a pass; an address that is not a loopback address is refused.

```sh
PLUSRFB_LIVE_SERVER=127.0.0.1:<port> PLUSRFB_LIVE_SERVER_LINK=127.0.0.1:<port> swift test --filter LiveServerTests
```

By hand, against a real Mac, by its owner or with the owner's leave: the
account login of a Mac through a forward from this machine's loopback
address to the Mac's screen sharing port, with the account's name and
password in a file of two lines that belongs to the user who runs the test
and that nobody else may read (mode 600). It sends no key, no pointer event
and no clipboard text, never prints the name, the password or the desktop's
name, and prints what the Mac offered and sent in lines that begin
`live-mac:`. Without both variables it is skipped; an address that is not a
loopback address is refused.

```sh
PLUSRFB_LIVE_MAC=127.0.0.1:<port> PLUSRFB_LIVE_MAC_LOGIN=<path of the file> swift test --filter LiveMacLoginTests
```
