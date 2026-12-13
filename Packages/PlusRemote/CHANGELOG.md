# Changelog

Changes to the package's public API and behaviour, newest first. The package
has no release yet; the first tag will be `0.1.0`. Until then the public API
can change in any commit, and each change is listed here.

## Unreleased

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
