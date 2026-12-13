# RFB (the protocol VNC uses)

This file will hold the full RFB notes before PlusRFB is written. Today it
holds only what `RemoteCore` already relies on: the values of the four keys
it names. `README.md` in this folder says how a fact and its source are
written.

## 1. Key events carry X11 keysyms

A client tells the server about a key with a number called a keysym, taken
from the X Window System's list of keys, and it does so whether or not either
end runs X. `RemoteCore.RemoteKeysym` is that number.
[RFC 6143, section 7.5.4]

### 1.1 The keys RemoteCore names

| Key | Keysym | Name in `RemoteKeysym` |
|---|---|---|
| BackSpace | `0xFF08` | `backspace` |
| Tab | `0xFF09` | `tab` |
| Return (Enter) | `0xFF0D` | `return` |
| Escape | `0xFF1B` | `escape` |

[RFC 6143, section 7.5.4, the table of commonly used keys]

How a character becomes a keysym is not written here yet, because nothing in
this package relies on it yet. It is written, with its source, before the
remote keyboard is.
