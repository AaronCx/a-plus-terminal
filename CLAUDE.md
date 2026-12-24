# a+Terminal — CC environment notes

Privacy-first iOS SSH terminal. Spec: `~/Documents/github/relay-ios-terminal-spec.md`.

## Build rules

- The Xcode project is **generated**: always run `make generate` after editing `project.yml`. Never edit `aPlusTerminal.xcodeproj` directly (it is gitignored).
- Xcode is not the system default toolchain on this Mac — the Makefile exports `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Prefix any raw `xcodebuild`/`xcrun` call with it.
- Build: `make build` (picks the first available iPhone simulator; locally that is iPhone 17 Pro). Tests: `make test`.
- Signing, device deploys, and App Store Connect / StoreKit Connect setup are human-in-Xcode steps — stop and ask.

## meshyy is beta-only (`MESHYY` compilation condition)

- Two app targets share one template in `project.yml`: **`aPlusTerminal`** (beta/TestFlight; links the Meshyy package and sets `MESHYY` at target level) and **`aPlusTerminalAppStore`** (App Store candidate; no Meshyy package, no `MESHYY`, same bundle id, Info.plist, entitlements and widget). `make build`/`make test`, Run and CI's main steps use the beta scheme.
- Every meshyy entry point is wrapped in `#if MESHYY`. New meshyy code (and the scroll-trace diagnostics that exist to debug it) must be gated too, or the App Store build breaks or ships it. Never set `MESHYY` at project level (it would drop Debug's `DEBUG`) and never on the widget.
- Check the candidate with `make build-appstore test-appstore check-appstore` (CI runs all three); `scripts/check-no-meshyy.sh <app>` is the binary proof.

## iPhone Duo laptop mode is SDK-gated (`DUO_SDK` compilation condition)

- The fold APIs laptop mode reads (`reservedRegions`, iOS 27.1) exist only in
  the iOS 27.1+ SDK. This Mac has had Xcode 27.2 (iOS 27.2 SDK) since
  2026-12-10, so it can compile them, but `ci.yml` still builds with Xcode 26
  and the iOS 26 SDK, where they don't exist. So every 27.1 call sits inside
  `#if DUO_SDK` and `if #available(iOS 27.1, *)`; outside it the fold reads
  as flat.
- `DUO_SDK_CONDITION` stays empty in `project.yml`, always.
  `duo.yml` and `duo-archive.yml` pass `DUO_SDK_CONDITION=DUO_SDK` to
  `xcodebuild`, which adds `DUO_SDK` to both app targets and the three test
  targets, never the widget. Never set `SWIFT_ACTIVE_COMPILATION_CONDITIONS`
  on the command line instead: it replaces `DEBUG`, `MESHYY` and
  `AGENT_NOTIFY`.
- `make build`/`make test` (like `ci.yml`) don't pass it, and
  `scripts/ship-testflight.sh` passes it only with `--duo` (a test build), so
  their other builds have no laptop mode. Build the gated path
  locally with
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project aPlusTerminal.xcodeproj -scheme aPlusTerminal -destination 'platform=iOS Simulator,name=iPhone Duo' -skipPackagePluginValidation DUO_SDK_CONDITION=DUO_SDK build`
  (and `-scheme aPlusTerminalAppStore`). Every `xcodebuild` that compiles needs
  `-skipPackagePluginValidation`: SwiftTerm brings a build tool plugin, which
  Xcode otherwise wants approved by hand.
- No local build catches a 27.1 call left outside `#if DUO_SDK`. Xcode 27.2
  is the only Xcode here and its SDK has the fold APIs with or without
  `DUO_SDK`, so `make build` compiles such a call; only `ci.yml` (Xcode 26)
  fails on it. Before pushing, run
  `grep -rnE --include='*.swift' 'reservedRegions|ReservedRegion|onHingeChange|DeviceHinge|UIHinge' aPlusTerminal*`
  and check that every hit sits inside a `#if DUO_SDK` block. `make build`
  proves only the other half: the code outside `#if DUO_SDK` compiles
  without it.
- The Duo simulator folds from Device Hub's hinge slider (hold Option). On
  any simulator, the DEBUG seam `APLUSTERMINAL_TEST_DUO_FOLD=laptop|book|flat`
  fabricates a fold band (`TestSeed`). The device checklist is
  `docs/qa/duo-laptop-mode.md`.
- `scripts/ship-ci-archive.sh` refuses an archive whose binary doesn't import
  the fold API, so a Duo candidate can't ship without laptop mode.

## Branch & release policy (2026-08-19)

- **`develop` is the integration branch.** Feature branches base on `develop`;
  open PRs with `--base develop` (the global pr-base-main reminder is
  satisfied by any explicit base). CI runs on all PRs.
- **`main` = latest App Store–approved release only** (currently 1.0.4,
  build 78). Never push app code to `main`; it moves via a `release/vX.Y.Z`
  PR after Apple approves — full process in `RELEASING.md`. A server-side
  ruleset enforces PR-only, no force pushes.
- `/ship N` (scripts/ship-testflight.sh) builds TestFlight uploads from
  `develop`. App Store candidates: `scripts/ship-testflight.sh N --app-store`
  (archives `aPlusTerminalAppStore`, meshyy compiled out).
- Exception: the iPhone Duo candidate is archived on CI with the pinned
  Xcode 27.1 release and laptop mode compiled in (`duo-archive.yml`,
  `[duo-archive]` in the head commit of a `test/**` push), and
  `scripts/ship-ci-archive.sh N <zip> <sha> --app-store` signs and uploads it.
  See `RELEASING.md`.
- On approval: tag `vX.Y.Z` at the commit the approved build was archived
  from (the bump merge on `develop`, or the `test/**` commit for a
  CI-archived Duo candidate), GitHub release titled "X.Y.Z (build N)", then
  merge `main` back into `develop`.

## Constraints

- Dependency policy: SwiftTerm, Citadel, swift-crypto, XcodeGen (build-time), Aaron's own meshyy and a-plus-vnc — nothing else, and nothing vendored: every package is remote and pinned. `scripts/check-deps.sh` enforces the list, the version keys, a lockfile pin for each package, and that no vendored folder, C-family file or built library is anywhere in the tree (CI and `make test`). A changed version in `project.yml` goes in with its resolved `Package.resolved`, or CI fails.
- The package `PlusRemote` is Aaron's own remote desktop stack (`RemoteCore`, the interface the Monitor talks to; `PlusRFB`, our own VNC client; `PlusARD`, our own Apple Screen Sharing client). It lives in its own public repository, <https://github.com/AaronCx/a-plus-vnc>, with its own tests, gates and rules, among them a clean-room rule about which sources may be read at all: read `CLAUDE.md` there before touching it, and change it there, never here. `project.yml` pins it to an exact version, like meshyy; to try a change of it in the app, put `path: ../a-plus-vnc` in that entry and do not commit it. It has zero dependencies and never sees `MESHYY`, `AGENT_NOTIFY` or `DUO_SDK`.
- The Monitor talks to `RemoteCore`'s `RemoteDesktopBackend`, and each client behind it has one importer in the app. **PlusRFB** runs every monitor in both app targets: `project.yml` links it in the shared template, and only `aPlusTerminal/VNC/VNCBackendFactory.swift` imports it. **PlusARD** is beta-only until 6f makes it the Mac's default: linked in the `aPlusTerminal` target's own list, never in the template, and imported only by `aPlusTerminal/VNC/VNCMacBackendChoice.swift`, which is wholly inside `#if MESHYY`: the switch in Settings, Diagnostics, Mac monitor backend ("Same as other monitors" by default, or "Encrypted (new)"), read for every connect a person starts; the one quiet retry after a drop rebuilds the backend that dropped. In the App Store target a Mac connects with PlusRFB and no switch exists. The unit tests compile against both with `link: false`. `scripts/check-plusremote.sh` holds the importers and the links to that, and `scripts/check-no-meshyy.sh` refuses `plusard`, `vncMacBackend`, the switch's label and what only PlusARD can bring on screen (the pill's Displays menu and its speaker, the end card's plain VNC offer) in the App Store binary. That state and its views are inside `#if MESHYY` too. No setting or text names a client to a person: say what a choice does. The third-party client of 1.0.4 (RoyalVNCKit) is gone, and both gates refuse its return.
- An account's password is never the answer to a host that asks for a VNC password only: the monitor's saved sign-in method decides (`Server.vncPasswordIsAnAccounts`), not what the host offers. `VNCPasswordRequestTests` holds every case.
- The Mac's host record PlusARD learns is kept with the monitor at once (`ServerStore.saveMacHostRecord`), and only the store writes it. The Monitor's live keyboard is `RemoteCore`'s `RemoteKeyboard`, which picks every keysym itself. `make test-plusrfb-live` runs the package's live tests (a checkout beside this one, or `APLUS_VNC=<folder>`) against this repository's test container (Docker), by hand.
- Zero data collection: no analytics, no crash SDKs, no third-party network calls. Only user-initiated SSH traffic and on-device dictation.
- The usage chip's numbers come from two texts that run on the person's host: `Resources/ClaudeUsageSnippet.sh` (they paste it into their status line script) and `Resources/ClaudeUsageLook.txt` (the one fixed command the app runs, and only for a server in `AppSettings.claudeUsageServers`). Change either only together with `scripts/check-claude-usage.sh` (real shells, a real tmux; CI runs it). The README shows the snippet, and the check fails when the two differ. A new field in them is a change to the privacy policy (both copies).
- iOS 26.0+, iPhone only.

## "Fixed" means Aaron confirmed it on a device

Never report a user-visible bug as fixed, resolved or "gone" on the strength of
tests, the simulator or CI. Those prove the theory you tested, not the bug he
hit. Until Aaron confirms on a named TestFlight build, the status is:
"fixed in harness, unconfirmed on device (build N)". Every report names the
build number and what he should try.
