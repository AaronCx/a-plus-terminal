# Protocol notes

These files are the specification our code is written from. Every protocol
fact the code relies on is written here first, in our own words, with where
it came from. If a fact is not here, the code may not rely on it.

| File | Covers | State |
|---|---|---|
| `rfb.md` | RFB, the protocol VNC uses | Key and pointer events: how they are carried, the value of every key and character `RemoteCore` sends, what the RFC asks of a client, and what one real server was seen to do. The handshake and the encodings are written before the code that needs them. |
| `ard.md` | Apple Screen Sharing | Not written. Waits for a decision on sources (see `CLAUDE.md` at the root of the package). |

## How to write a fact

1. State the fact in your own words. Do not paste text from a source.
2. Give the source in brackets at the end of the paragraph, in one of these
   forms:
   - `[RFC 6143, section 7.5.4]`
   - `[community RFB specification, "KeyEvent"]`
   - `[Apple developer documentation, <page title>]`
   - `[write-up, section <n>]` (only once that source is allowed)
   - `[own capture, <date>, <kind of host and its version>]`
3. If a fact came from our own observation, say what was observed and how to
   observe it again. Never name a host, an address, an account or a password.
4. Test vectors are our own: made by us, or cut from our own captures after
   scrubbing. Never copied from another project.
5. If two sources disagree, record both and say which one the code follows
   and why.

Which sources may be read at all is not decided here. `CLAUDE.md` at the root
of the package has the rule and the list of forbidden sources by name.
