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
  layers. If your change legitimately needs network access, it belongs in an
  audited layer — or the allowlist grows in the same PR, where a reviewer
  sees both. The gate reads this repository; our own VNC clients live in
  [a-plus-vnc](https://github.com/AaronCx/a-plus-vnc).
- **Dependency policy is closed.** SwiftTerm, Citadel, swift-crypto, meshyy,
  a-plus-vnc and XcodeGen (build-time). Nothing is vendored. Proposing a new
  dependency is a design discussion, not a commit, and
  `scripts/check-deps.sh` fails the build on one.
  [a-plus-vnc](https://github.com/AaronCx/a-plus-vnc) (the package
  `PlusRemote`) is the project's own code with no dependencies, pinned to an
  exact version. Changes to it go there, under the rules in its `CLAUDE.md`,
  including which sources may be read.
- **SwiftTerm runs a small tool on the Mac that builds.** It is a build tool
  plugin of the package. Xcode asks once whether to trust it, and an
  `xcodebuild` that compiles needs `-skipPackagePluginValidation` (`make` and
  the workflows pass it). The flag skips the question for every package, so at
  each version bump look for new plugins and read this one again.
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
- **The Monitor's clients have one importer each.** PlusRFB, our own VNC
  client, runs every monitor in both app targets, and only
  `aPlusTerminal/VNC/VNCBackendFactory.swift` imports it. PlusARD, our own
  Apple Screen Sharing client, is beta-only like meshyy: Settings,
  Diagnostics, Mac monitor backend chooses it for Macs, and only
  `aPlusTerminal/VNC/VNCMacBackendChoice.swift` imports it, inside
  `#if MESHYY` from its first line to its last.
  `scripts/check-plusremote.sh` and `scripts/check-no-meshyy.sh` hold the App
  Store target to none of it.

## Building

```
make generate   # XcodeGen → project
make build      # first available iPhone simulator
make test       # full suite
make build-appstore test-appstore check-appstore   # App Store candidate (no meshyy)
make test-plusrfb-live     # PlusRFB against two TigerVNC test containers on loopback (needs Docker and a checkout of a-plus-vnc beside this one; by hand)
```

## Reporting bugs

Use the issue templates. For anything security-sensitive, see meshyy's
SECURITY.md model: a GitHub security advisory beats a public issue.
