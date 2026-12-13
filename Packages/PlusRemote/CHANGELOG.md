# Changelog

Changes to the package's public API and behaviour, newest first. The package
has no release yet; the first tag will be `0.1.0`. Until then the public API
can change in any commit, and each change is listed here.

## Unreleased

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
