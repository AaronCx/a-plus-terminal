# Contributing

Thanks for looking. This is a solo-maintained project with CI doing the
reviewing a second person would; the bar for merging is the bar the CI
encodes.

## Ground rules

- **Branch off `develop`, PR back to `develop`.** `main` tracks the latest
  App Store–approved release and only receives release merges — see
  RELEASING.md.
- **Zero data collection is enforced, not aspirational.**
  `scripts/check-network-surface.sh` fails the build if a network-capable
  symbol appears outside the audited SSH / meshyy / VNC / local-network
  layers. The VNC layer includes PlusRFB, our own client in
  `Packages/PlusRemote`: its sources; its tests, which open loopback sockets
  only; and the package's scripts, whose capture relay, run by hand, listens
  on loopback only and connects to the one upstream host its operator names.
  The rest of that package, `RemoteCore` included, is outside the list. If your change legitimately needs network
  access, it belongs in an audited layer — or the allowlist grows in the same
  PR, where a reviewer sees both.
- **Dependency policy is closed.** SwiftTerm, Citadel, swift-crypto, meshyy,
  XcodeGen (build-time), and the vendored RoyalVNCKit. Proposing a new
  dependency is a design discussion, not a commit, and
  `scripts/check-deps.sh` fails the build on one. `Packages/PlusRemote` is
  the project's own code with no dependencies; it has its own rules in
  `Packages/PlusRemote/CLAUDE.md`, including which sources may be read.
- **The Xcode project is generated.** Edit `project.yml`, run
  `make generate`; never commit `aPlusTerminal.xcodeproj` edits.
- **Tests ride with the change.** Live meshyy tests skip cleanly on machines
  without a local daemon (`./scripts/meshyy-repro-setup.sh` sets one up).
- **meshyy is beta-only and compiled out of App Store builds.** Code that
  touches it, and the scroll-trace diagnostics that exist to debug it, goes
  inside `#if MESHYY`. The `aPlusTerminal` scheme (beta, TestFlight) sets the
  condition and links the package; the `aPlusTerminalAppStore` scheme (App
  Store candidate) does neither. CI builds both, runs the App Store Settings
  UI test, and fails if `scripts/check-no-meshyy.sh` finds meshyy or the
  scroll trace in the App Store binary.
- **So is PlusRFB, our own VNC client, until it becomes the default.** The
  beta target links it, and Settings, Diagnostics, Monitor VNC backend
  chooses between it and RoyalVNC (RoyalVNC by default). Only
  `aPlusTerminal/VNC/VNCBackendChoice.swift` imports it, inside `#if MESHYY`
  from its first line to its last; `scripts/check-plusremote.sh` and
  `scripts/check-no-meshyy.sh` hold the App Store target to none of it.

## Building

```
make generate   # XcodeGen → project
make build      # first available iPhone simulator
make test       # full suite
make build-appstore test-appstore check-appstore   # App Store candidate (no meshyy)
make test-plusremote       # Packages/PlusRemote alone: swift build, swift test, a type-check of its capture tool (also part of make test)
make test-plusremote-release # the same tests in an optimised build (CI runs it)
make test-plusremote-ios   # the same package, built and tested for the iOS simulator
make test-plusrfb-live     # PlusRFB against two TigerVNC test containers on loopback (needs Docker; by hand)
make bench-plusremote      # the package's decoder benchmarks, optimised (by hand)
```

## Reporting bugs

Use the issue templates. For anything security-sensitive, see meshyy's
SECURITY.md model: a GitHub security advisory beats a public issue.
