# Changelog

Changes to the package's public API and behaviour, newest first. The package
has no release yet; the first tag will be `0.1.0`. Until then the public API
can change in any commit, and each change is listed here.

## Unreleased

- `RemoteCore`: `RemoteCredential` is `CustomReflectable`. `dump` and
  `Mirror` now show the name of its case and nothing it holds, as
  `description` and `debugDescription` already did.
- `RemoteCore`: the first version of the backend interface.
  `RemoteDesktopBackend` and `RemoteDesktopBackendDelegate`; connection state
  and errors (`RemoteConnectionState`, `RemoteBackendError`); credentials
  (`RemoteCredentialRequest`, `RemoteCredential`); capabilities
  (`RemoteBackendCapabilities`); input (`RemoteKeysym`,
  `RemotePointerButtons`); frames (`RemoteFrameSurface`, `RemoteFrameSink`,
  `RemotePixelSize`); statistics (`RemoteUpdateStats`, `RemoteStatsSink`).
- `PlusRFB` and `PlusARD`: placeholder targets with no public API.
