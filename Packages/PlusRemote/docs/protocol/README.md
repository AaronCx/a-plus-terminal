# Protocol notes

These files are the specification our code is written from. Every protocol
fact the code relies on is written here first, in our own words, with where
it came from. If a fact is not here, the code may not rely on it.

| File | Covers | State |
|---|---|---|
| `rfb.md` | RFB, the protocol VNC uses | Written for the first version of PlusRFB. Section 1: key events, with the value of every key and character `RemoteCore` sends, what the RFC asks of a client, and what one real server was seen to do. Sections 2 to 20: framing, the handshake and its logins, pixel formats, every message, the encodings and extensions the client lists, what is known about Apple hosts, our own observations, the client's limits and our own test vectors. What still needs our own observation of a Mac or of a Windows host is listed in it, and nothing there is described as known. |
| `ard.md` | Apple Screen Sharing | Not written. Waits for a decision on sources (see `CLAUDE.md` at the root of the package). |

## How to write a fact

1. State the fact in your own words. Do not paste text from a source.
2. Give the source in brackets at the end of the paragraph, or of the table
   row, in one of the forms below. A fact with several sources names them in
   one pair of brackets, with a semicolon between them. A note may say which
   part of the sentence it covers ("for the two limits").

   What a document says:
   - `[RFC 6143, section 7.5.4]`
   - `[community RFB specification, "KeyEvent"]`: the community-maintained
     RFB specification, read as prose, cited by the title of its section.
   - `[Apple developer documentation, <page title>]`
   - `[Apple SDK header, <name>]`: a header or an interface file of Apple's
     SDK. Give the lines and the SDK's version where a line matters.
   - `[write-up, section <n>]` (only once that source is allowed)

   What we saw or computed ourselves:
   - `[own capture, <date>, <kind of host and its version>]`: what a real
     host did, written down by a program of ours as it happened.
   - `[own observation, <date>, <kind of host and its version>]`: what a
     client of ours saw a real host do, where no capture was kept.
   - `[scratch check, <date>]`: a computation we ran ourselves, such as
     decoding a test vector or computing the same bytes in two ways.

   What somebody else's code or notes say. Neither is a protocol fact by
   itself:
   - `[the vendored RoyalVNCKit <release>, <file name>, lines <n>: as the
     vendored kit has it, to be confirmed by our own observation]`: what the
     one implementation that may be read does (`CLAUDE.md` says why it may).
     The caveat after the colon is part of the form and is never left out.
     The notes that use the form say once which release and which upstream
     commit they mean, and the sentence beside each such note says in words
     what the code does, so that the note still means something when the
     vendored copy is gone.
   - `[field note of the first app, <date>]`: something the app that first
     used this package recorded about its own measurements or settings. None
     of that app's documents travels with the package, so the fact is
     restated in full. Add "not repeated by us" unless we repeated it.

   What is ours:
   - `[inferred]`: our own reasoning from the cited sources, where no source
     says it in so many words. Say from what ("inferred from the layout").
   - `[our choice]`: a decision of ours where the sources leave one open. It
     is not a protocol fact, and it can change without contradicting a
     source.
   - `[both sources are silent]`: neither specification says anything. It
     goes with an `[our choice]` or an `[inferred]`.
   - `[needs our own observation]`: nobody we may read says, and we have not
     seen it. Such a statement is never worded as known, and the file lists
     every one of them in one place.

   A note may also point at another section of the same file
   (`[section 4.1]`), or at a file of this package with its lines, where the
   fact is that our own interface says so.
3. If a fact came from our own observation, say what was observed and how to
   observe it again. Never name a host, an address, an account or a password.
4. Test vectors are our own: made by us, or cut from our own captures after
   scrubbing. Never copied from another project. A vector is checked by a
   program that reads the bytes from the file as it stands; whoever changes
   a byte string in a file runs such a check again.
5. If two sources disagree, record both and say which one the code follows
   and why.

Which sources may be read at all is not decided here. `CLAUDE.md` at the root
of the package has the rule and the list of forbidden sources by name.
