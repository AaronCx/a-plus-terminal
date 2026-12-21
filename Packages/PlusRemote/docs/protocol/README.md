# Protocol notes

These files are the specification our code is written from. Every protocol
fact the code relies on is written here first, in our own words, with where
it came from. If a fact is not here, the code may not rely on it.

| File | Covers | State |
|---|---|---|
| `rfb.md` | RFB, the protocol VNC uses | Written for the first version of PlusRFB. Section 1: key events, with the value of every key and character `RemoteCore` sends, what the RFC asks of a client, and what one real server was seen to do. Sections 2 to 20: framing, the handshake and its logins, pixel formats, every message, the encodings and extensions the client lists, the zlib picture that PlusARD lists, what is known about Apple hosts, our own observations, the client's limits and our own test vectors. What still needs our own observation of a Mac or of a Windows host is listed in it, and nothing there is described as known. |
| `ard.md` | Apple Screen Sharing | Written before PlusARD, for all five of its stages, from the one write-up that `CLAUDE.md` names, the published SRP standards it allows, Apple's SDK headers and our own observations. Sections 3 to 9: the login and the encrypted session; section 5.12 sets the login beside the SRP standard. Sections 10 to 17: Standard mode, input, clipboard and displays. Section 18: a display of our own size. Sections 19 to 28: High Performance and sound. Sections 29 to 34: errors, limits, our own checks and test vectors. Section 33 has what we have seen on real Macs: the greeting and the list of logins on two, and on one of them whole logins of types 30 and 33, twenty encrypted sessions of our own, among them three that were sent a moving picture and nine that started as our client is to start, whose pictures were decoded in memory, and one whole Standard session of Apple's own viewer, read in the clear by a relay of ours. Every other fact says how sure its source is. Sections 35 to 37 list what is open: the questions with the experiments that settle them, the standards that still have to be read, and what the owner has to decide. None of the questions stops the first stage any more; section 35.2 has a table of what the second one still waits for. High Performance cannot be written yet. |

Section 21 of `rfb.md` defines the separate APV1 invitation profile. Its
outer channel and restrictions are our design. The inner messages use the
RFB sections cited there.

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
   - `[write-up, section <n>]`: the reverse-engineered write-up that
     `CLAUDE.md` names. Only `ard.md` cites it. A part of it that has no
     number is cited by its title. A word in round brackets in front of the
     note says how the write-up's authors know: (seen), (read), (done),
     (stated) or (gap). `ard.md`, section 1.2, has their meaning.
   - `[RFC <number>, section <n>]`: a published standard that `CLAUDE.md`
     allows, in the form of `[RFC 6143, section 7.5.4]` above. An appendix
     is cited as `[RFC 5054, appendix A]`.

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
     vendored kit has it, to be confirmed by our own observation]` is a
     historical citation. The app once shipped that client and its source
     could then be consulted to explain earlier behaviour. Keep the release,
     commit, file, lines, caveat and the description beside each citation.
     The old exception has ended. Do not consult that implementation or
     use this source form for new work. See the package’s clean-room rule
     in `CLAUDE.md`.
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
   (`[section 4.1]`), at a section of the other notes file of this folder
   (`[rfb.md, section 7.2]`, `[ard.md, section 7.1]`), which gives the fact's
   own source there, or at a file of this package with its lines, where the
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
