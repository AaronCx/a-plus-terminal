# Apple Screen Sharing (the protocol between a Mac and its own viewer)

This file is the specification PlusARD is written from: every fact about
Apple's Screen Sharing protocol that our code relies on, in our own words,
each with where it came from. `README.md` in this folder says how a fact and
its source are written. `rfb.md` in this folder is taken as read. Apple's
protocol is RFB with logins, an encrypted layer and messages of its own, and
what is plain RFB is not repeated here.

The work goes in five stages, and the file follows them:

| Stage | What it brings | Sections |
|---|---|---|
| A1 | the login and the encrypted session | 3 to 9 |
| A2 | Standard mode: pictures, cursor, keyboard, pointer, clipboard, the choice of a display | 10 to 17, and the fixed display request in 18.2 and 18.3 |
| A3 | a display of our own size | 18 |
| A4 | High Performance: video over UDP | 19 to 27 |
| A5 | sound | 28 |

Sections 1 and 2 say what the notes rest on and what things are called.
Section 29 has errors and the way back, section 30 what the early stages must
leave room for, section 31 where the sources disagree, section 32 every limit
our client sets, section 33 our own observations and checks, and section 34
the test vectors. What is not known is in one place: section 35 lists the
questions and the experiments that answer them, section 36 the published
standards, read and still to be read, and section 37 what the owner of this
package has to decide.

**What can be built from these notes today, and what cannot:**

| Stage | Standing |
|---|---|
| A1 | Can be written, every message of it. Each step has worked on a real Mac: scratch programs of ours, made from these notes, logged in with type 33, opened the key change, read the Mac's records and had their requests answered (sections 33.6 to 33.8). That was seven accepted logins, the relay's own of section 33.8 among them, but all with one account on one Mac, and what Apple's viewer sends is known from one version of it. The SRP standard confirms the group and the shape of the arithmetic, and says what a client must check (section 5.12). What another macOS does differently is the open part (E2, E9) |
| A2 | Can be written, with the pictures plain VNC has. A picture that moves has come in ZRLE and in the zlib picture, by itself after the automatic updates message, in one compression stream for the session; the cursor has come as RFB's own shape and as Apple's; the first display layouts, the host scale and the order of a whole Standard session of Apple's viewer have been recorded (sections 33.7 and 33.8); and our own start, with our list, was sent to a Mac and brought the layout, Apple's cursor and pictures, whose ZRLE tiles were decoded in memory, with a compact pixel of 3 bytes and the bytes of red and blue moving as the format moves them; nobody looked at a picture (section 33.9). What has not been tried yet is everything the client sends when a person types, points or copies, a second display, and a Mac that locks (section 35.2 has the list). Apple's adaptive tiles (section 12.6), which Apple's viewer lives on in Standard mode, its three reduced pictures (section 12.5) and the message that asks for the clipboard (section 16.3) cannot be written: their layouts are not known |
| A3 | Can be written. Which sizes and shapes a Mac accepts is not known (section 18.4) |
| A4 | Cannot be written yet. The content of the proposals is not known (section 20.6), several published standards have to be read first (section 36), and nobody knows whether an iPhone can decode the video (section 25.2) |
| A5 | As A4, and the parameters of the sound are not known either (section 28.1) |

[inferred from the sections named]

## How to read these notes

Every paragraph and every table row ends with where its content came from, in
the forms of `README.md`. A note after a list or a table covers the whole list
or table, unless its items or rows carry notes of their own, and a note in the
sentence that introduces a list or a table covers the whole of it too.

- `[write-up, section N]`: the one document about Apple's protocol that we
  were allowed to take facts from. Section 1.1 says what it is. A word in
  round brackets in front of the note, such as (seen) or (read), says how its
  authors know. Section 1.2 has the five words.
- `[RFC 6143, section N]`, `[community RFB specification, "Section title"]`,
  `[Apple SDK header, name]`, `[own capture, date, kind of host and version]`,
  `[own observation, date, kind of host and version]`,
  `[scratch check, date]`, `[inferred]`, `[our choice]` and
  `[needs our own observation]` mean what they mean in `rfb.md`.
- `[RFC 5054, section N]`, and in the same form RFC 2945, RFC 3526, RFC 8017
  and RFC 8018: published standards that the owner of this package allowed
  as sources on 2026-12-13, read for section 5 on 2026-12-16. "Appendix A" in
  place of a section number is an appendix of the RFC. Section 36 says which
  other standards were allowed with them and wait for later stages.
- Ten notes of our own come up again and again.
  `[own capture, 2026-12-13, Apple's viewer and a Mac]` is the recording of a
  refused login in section 33.5, and
  `[own observation, 2026-12-13, a Mac asked for its key]` are the connections
  in the second half of that section.
  `[own capture, 2026-12-13, Apple's viewer logged in]`,
  `[own observation, 2026-12-13, our first session]` and
  `[own observation, 2026-12-13, a type 30 login]` are the three parts of
  section 33.6: Apple's viewer with the right login, a whole login and session
  of our own program, and a login of type 30.
  `[own observation, 2026-12-13, a whole screen]` are the two sessions of
  section 33.7, in which our program asked for the whole screen.
  `[own capture, 2026-12-16, Apple's viewer in a Standard session]` is the
  recording of section 33.8: a whole session of Apple's viewer, written down
  in the clear by a relay of ours that ends the login on both sides.
  `[own observation, 2026-12-16, our automatic updates]` are the three
  sessions of our own program in the same section, and
  `[own observation, 2026-12-16, login 33 offered alone]` is what Apple's
  viewer did when that relay offered it no other login.
  `[own observation, 2026-12-16, our start]` are the fourteen logins of
  section 33.9, in which our program started sessions as our client is to
  start them, or read what the Mac sends by itself for a list, and decoded
  the pictures in memory. All ten were made with the same Mac. Its macOS
  version was not read on 2026-12-13; on 2026-12-16 it ran macOS 27.3. Where
  one of them stands beside the write-up, both say the same. Where they
  differ, the text says so, and these notes follow the bytes.
- "rfb.md, section 15.3" is a section of that file. A bare "section 4.2" is a
  section of this one.
- "E5" is an experiment of section 35.2 and "Q5" a question of section 35.1. A
  number in round brackets behind a statement says which experiment confirms
  it, or which question it leaves open.
- "Waits for" names a published standard that had not been read when this was
  written: some are allowed and wait for their stage, others are not on this
  package's list of sources (section 36). What we believe about such a
  standard from memory is not written down as a fact anywhere in this file.
- **To be confirmed on a real Mac** marks a fact the code leans on heavily.
  Section 1.5 collects them.

SDK citations are to the iOS 27.2 SDK of Xcode 27.2, the only one on the
machine where this was written. Every call named in sections 21 to 28 is
marked there as available on iOS 26 or earlier.

## 1. What these notes rest on

### 1.1 One foreign document, and how far it goes

Apple has published nothing about this protocol. Many facts below come
from one document: a write-up by people outside Apple who recorded traffic,
watched Apple's programs run, took the Mac's server program apart, and wrote a
client that works against it. These notes call it the write-up and its makers
the authors. It is the file `docs/apple_vnc_rfc.md` of the iShareScreen
project, the one file of that project that `CLAUDE.md` at the root of this
package allows; the path is that project's, not this package's. The copy
that was read has 1,110 lines, and its SHA-256 digest begins
`6bd337c7bc40f0d7`. We took facts from it and nothing else, on 2026-12-13, and
the people who write our code do not read it. [write-up, "Status of This
Memo", "Abstract" and "Change Log"; scratch check, 2026-12-13, for the digest]

Four warnings hold for every statement that carries its name:

- Where the write-up says that something must be done, that is its authors'
  reading of one Mac and a few programs. It is not Apple's word, and Apple may
  change any of it in an update. [write-up, "Status of This Memo" and section
  2.1]
- The one login its authors recorded from start to finish is type 33. The
  other three they know from reading the Mac's program. [write-up, sections
  4.2.3, 4.2.5, 4.2.6 and 4.2.7]
- The sessions its authors watched were High Performance sessions. Section 1.4
  says what may be different in a Standard one. [write-up, sections 3.4 and
  10.2; inferred]
- On twelve points that we could check, a real Mac or Apple's own viewer did
  something else than it says: the group of login type 30 and its cipher mode
  (section 6.3); the moment at which the key request of login type 33 goes out
  (section 5.2), the frame around what the Mac sends in that login (section
  5.6) and how the generator goes into our proof (section 5.7); the fields of
  the viewer description (section 7.2), the place of SetEncodings (section
  3.2) and the duty to send a display request (section 3.4); the display named
  in the automatic updates message (section 11.2), the number of the sign of
  life (section 10.5), the order of the fields of a display's place (section
  17.1), and the bytes that end the adaptive tiles (section 12.6). So either
  the macOS its authors read is not the one we meet, or they misread it, or,
  for the points of 2026-12-16, a High Performance session differs from a
  Standard one. The same can hold for anything else below. [write-up,
  sections 4.2.3, 4.2.4.1, 4.2.4.4, 4.2.4.6, 5.5, 6.5, 8.2.1, 8.4, 8.9.4, 8.11
  and 11.1; own capture, 2026-12-13, Apple's viewer and a Mac; own capture,
  2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
  session; own observation, 2026-12-13, a type 30 login; own capture,
  2026-12-16, Apple's viewer in a Standard session; inferred]

What we have seen ourselves is little, and nearly all of it is from one Mac. Of
two Macs we know the greeting and the list of logins (section 33.1). The second
one also sent us its four values for type 30, and it accepted twelve type 30
logins: one of a program of ours, which was closed there, and eleven of our own
RFB client, PlusRFB, which went on in plain RFB and got ServerInit and ZRLE
updates in the clear (rfb.md, section 18.8). Apple's viewer logged in to it
three times through relays of ours with type 33: once refused, once accepted
with a recording that ends at the key change, and once accepted through a relay
that ends the login on both sides and so wrote down a whole Standard session in
the clear, 54 seconds of it, in which nobody typed or moved the pointer
(section 33.8). Programs of ours went through type 33 to an encrypted session
21 times, that relay's own login to the Mac among them. The first session asked
for 16 by 16 pixels and got them (section 33.6); two asked for the whole screen
and got it (section 33.7); three started as Apple's viewer does and were sent a
moving picture by themselves (section 33.8); and of fourteen more, nine started
as our client is to start and five only read what the Mac sends by itself for a
list (section 33.9). Pixels were decoded only in those nine starts, in memory
and by arithmetic: nobody has looked at a picture of ours. No key, pointer
event or clipboard has reached a Mac, from Apple's viewer or from us. [own
observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only; own
observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version
not read; own capture, 2026-12-13, Apple's viewer and a Mac; own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own observation,
2026-12-13, a type 30 login; own capture, 2026-12-16, Apple's viewer in a
Standard session; own observation, 2026-12-16, our automatic updates; own
observation, 2026-12-16, our start; rfb.md, section 18.8]

### 1.2 The words for how sure the write-up is

| Word | What it means |
|---|---|
| seen | the authors have it in recorded traffic or in a live session |
| read | the authors read it out of one of Apple's programs, and do not say that they saw it on the wire |
| done | the authors' own client does it, and they report that a Mac went along |
| stated | the write-up says it and gives no ground |
| gap | the write-up itself says that it does not know |

The word stands in round brackets in front of a source note, in the sentence
itself, in a column called "Basis", or in the words around a table. It always
speaks of the write-up and never of another source in the same note. A
statement that has only the note and no word is to be taken as stated. [our
choice for the words; write-up, "Status of This Memo" and section 2.1, for how
it was made]

### 1.3 What real Macs were seen to offer

| Mac | What it lists | Source |
|---|---|---|
| Apple silicon, macOS 27.2.1 (build 26B131), with the old VNC password login enabled | 30, 33, 36, 2, 35 | [own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only] |
| A second one, Apple silicon (M1), without that option as far as we know; macOS 27.3 on 2026-12-16, its version not read before | 30, 33, 36, 35, on both days | [own observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version not read; own capture, 2026-12-16, Apple's viewer in a Standard session] |
| The Mac of the write-up's recording | 30, 33, 36, 35 | (seen) [write-up, section 4.1.3] |

All three greet with `RFB 003.889`. (seen) [own observation, 2026-12-12, macOS
27.2.1 Screen Sharing, greeting only; own observation, 2026-12-13, macOS
Screen Sharing on an Apple silicon Mac, version not read; write-up, section
4.1.2]

The second Mac was also asked for its type 30 values. They contradict the
write-up; sections 6.3 and 33.1 have them. Apple's viewer and programs of
ours then logged in to the same Mac, and sections 33.5 to 33.8 have that. [own
observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version
not read; own capture, 2026-12-13, Apple's viewer and a Mac; own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-16, our
automatic updates]

### 1.4 What was only watched in High Performance sessions

The write-up is about High Performance sessions. It never uses the name
Standard for the mode that Apple's viewer offers under that name, and it never
describes a session that shows the Mac's own screen: every session in it sends
a display request (section 18). The recorded session of Apple's viewer moved
its picture to video over UDP. So the following may be different in a Standard
session, and the first logged-in experiments have to look at them. [write-up,
sections 3.4, 6.5, 8.9.4 and 10.2; inferred]

We now know of ten sessions that were not like that, and of fourteen more of
our own since (section 33.9). Our own asked for no video. Apple's viewer left
encoding 1010 out of its list in both of our
recordings with the right login, and the second of them, which our relay could
read to the end, never sent a media offer or a display request: that was a
Standard session, and section 33.8 has it message by message. [own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own capture,
2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates; own observation, 2026-12-16, our start;
inferred]

| Subject | What it rests on | What a Standard session showed |
|---|---|---|
| The start order (section 3.1) | seen, in a High Performance session, up to the list of encodings; the request for pictures and the automatic updates after it are seen and done | Apple's viewer sends SetEncodings in the clear and again in a record, no display request, and then the display choice, the pixel format, the host scale, the clipboard watch, a request and the automatic updates, in records (section 3.1) |
| The pictures (section 12) | no rectangle of the tile codec was seen. For the other picture encodings the write-up never says that one was seen | Apple's viewer got nothing but the adaptive tiles (1011) for its pictures: 272 rectangles in 50 seconds. Our own client got ZRLE and the zlib picture, also when the picture moved (section 33.8) |
| Arming again after each display layout (section 11.3) | seen and done | Apple's viewer sent the request and the automatic updates after the layout that answered its host scale. A request sent before such a layout was void in a session of ours (section 17.3) |
| The cursor (section 13) | read, seen and done | Apple's own shape (1104) came, after the automatic updates message, and RFB's own (-239) where 1104 was not listed; to our own client, which lists both, 1104 (section 33.9) |
| Changing the size in mid-session (section 18.5) | seen and done, with video over UDP running | a change by the host scale was seen: a layout with the new size, then pictures in it (section 17.3). A change of the display itself was not |
| Which of two sizes pointer positions are counted in (section 15.2) | stated, in the section about video | unknown. At the host scale that Apple's viewer chose the two sizes were equal |
| The largest size of a requested display (section 18.4) | seen on one Mac | not asked: no display request |

[write-up, sections 8.3, 8.4, 8.9.4, 8.11, 9.1 and 10.9, for the second
column; own capture, 2026-12-16, Apple's viewer in a Standard session, own
observation, 2026-12-16, our automatic updates and own observation,
2026-12-16, our start, for the third]

### 1.5 The facts the code leans on most

If one of these is wrong, the client does not work, or works and shows the
wrong thing. All of them are to be confirmed on a real Mac. Rows 1 to 10, 12,
13, 16, 21 and 35 have been, on one Mac and as far as the rows say, and rows
14, 15, 19, 20, 24 and 36 in part. [our choice for the list]

| # | Fact | Section | How sure the write-up is | Confirmed by |
|---|---|---|---|---|
| 1 | The arithmetic of login type 33: what is digested, in which order, what is lengthened first, and that the name stays out of it | 5.7 | stated; its authors could not check it against their recording, and one formula is not as they write it: the generator is lengthened in our proof too | done (sections 33.6 to 33.9); its shape is the SRP standard's, with the departures of section 5.12 |
| 2 | The login key is the first 16 bytes of the SHA-256 digest of K | 5.10 | read, and seen to open a recorded key change; for type 36 only read | done for type 33 (section 33.6); E7 for type 30 |
| 3 | The layouts of the messages of type 33 | 5.3 to 5.9 | seen. We have seen them too, to the end | done (sections 33.5 and 33.6) |
| 4 | The key request, the key reply, and that one type byte goes out before them, in one piece with the request | 5.2, 5.4 | done, without its bytes; read for the reply. All of it seen by us | done (sections 33.5 and 33.6) |
| 5 | The frame of what the Mac sends in this login | 5.6 | another one than on the wire; ours was seen in all three places | done for the challenge, the refusal and the Mac's proof (sections 33.5, 33.6 and 33.8) |
| 6 | The key change: where the two encrypted fields stand, and that each is opened with AES-128 in ECB mode under the login key | 8.1 | seen | done (section 33.6) |
| 7 | The key change answers the encryption request. A status notice can come before it, and the encryption follow-up goes out after it, in the clear | 3.2, 3.3 | seen, without the notice | done (sections 33.6 and 33.8); the notice came before both key changes of Apple's viewer that were recorded |
| 8 | The record: its layout, the chaining that never stops, the counters from 0, what the digest covers | 9 | seen in every recorded record, and read | done (sections 33.6 to 33.9): 386 records of the Mac's in the four sessions whose records were counted, 11 of Apple's viewer, and requests of ours that the Mac answered; then 15,689 records of the Mac's in the four starts of section 33.9 whose records were counted |
| 9 | The exact bytes of the encryption request and its follow-up | 7.3 | seen | done (section 33.6) |
| 10 | ClientInit is `c1` | 7.1 | seen | done (section 33.6) |
| 11 | After a type 30 login the MD5 digest of the secret is the login key | 6.4 | read | E7 |
| 12 | A session without a media offer keeps its pictures in framebuffer updates | 10.1 | seen for the switch; inferred by us for the rest | done, for a still screen and for one that moves (sections 33.7 and 33.8) |
| 13 | The order of the first messages after the key change | 3.1 | seen, in a High Performance session | done for a Standard session of Apple's viewer (section 33.8), and for our own list (section 33.9) |
| 14 | Automatic updates, and that they have to be asked for again after every display layout | 11.2, 11.3 | read, seen and done | done for the first part (section 33.8): changes came by themselves. E16 for a lock or a change of user |
| 15 | The fields of the display layout | 17.1 | the sizes seen, the rest read; that the two accounts fit together was our inference | done for one display (section 33.8), with one correction: a display's place has its height before its width. E21 for several displays |
| 16 | The framebuffer has the pixel size of the layout, and every later rectangle is in it | 17.1 | stated; that a layout has two sizes was seen | done (section 33.8): after a layout of 1440 by 900 pixels every picture came in that size; the same in our own starts (section 33.9) |
| 17 | Pointer positions are counted in the logical size. If not, every click on a Retina Mac lands off by a factor of two | 15.2 | stated, and against the RFC | E13. At the host scale Apple's viewer chose, the two sizes were equal (section 17.3) |
| 18 | Key and pointer events are RFB's own messages, one in a record | 14.1, 15.1 | stated | E5, E19 |
| 19 | The cursor shape: hot spot in the header, number, size, colours, then opacity; a size of 0 takes an earlier shape | 13 | read, seen and done | done in part (sections 33.8 and 33.9): number, size, the two blocks and the form without data. E15 for the rest |
| 20 | The zlib picture | 12.3 | read for what a Mac puts in it; the layout is the community specification's | done for the length and the zlib data behind it, also for a picture that moves, in one stream (sections 33.7 and 33.8); E11 for the pixels |
| 21 | A large message from the Mac runs over several records, and a small one has a record to itself. Our rule for skipping unknown messages rests on it | 10.2, 10.3 | stated | done: both were seen (sections 33.6 to 33.8) |
| 22 | The display request, its changeable form, and the 7 in its rotation field | 18.2, 18.3 | the sizes seen, the checks read, the 7 contradicted inside the write-up | E27, E28 |
| 23 | The Mac answers a display request with a layout that may be smaller than the wish | 18.5 | seen, with video running | E28 |
| 24 | The clipboard watch, and the layout of the pasteboard data | 16.3, 16.4 | read; stated, with examples | done for the bytes of the watch, which Apple's viewer sends (section 33.8); E17 for the rest |
| 25 | The layout of the media offer, and that its option bits have the least significant byte first | 20.3, 20.4 | read; one recorded message had the length the layout gives | E37 |
| 26 | The second key of each stream protects what comes down, the first what goes up | 20.5 | read, and seen | E37, E38 |
| 27 | How a 46-byte key is split, the cipher, the counter block, the tag and what it covers | 22 | seen: the authors decrypted recorded packets | E38 |
| 28 | The two UDP ports and the two payload types | 21.1 | seen | E36 |
| 29 | A 16-bit decoding number in every shape of payload | 23.2 | seen | E38 |
| 30 | Four strips from four sources, all for one decoder, key pictures only from the first | 24.2 | seen | E38 |
| 31 | HEVC, 4:4:4, 8 bits, full range | 24.1 | seen | E38; E40 for the phone |
| 32 | After a change of size the client has to send a new media offer, or the media stops | 27 | seen, and done | E45 |
| 33 | The sound block is not optional, and a very low bit rate silences it | 28.4 | seen, and read | E44 |
| 34 | The Mac takes both styles of reports about loss | 26.1 | seen for the older one, stated for the other | E39 |
| 35 | The host scale is answered by a display layout, or by DesktopSize when 1101 is not listed, and a request that reaches the Mac before that answer brings nothing | 17.3 | read for the scale; the write-up does not say what answers it | done (sections 33.8 and 33.9). With 1105 listed and 1101 not, DesktopSize came; with neither 1101 nor -223 listed, nothing told the client the new size |
| 36 | ZRLE's compact pixel has 3 bytes in our format, and the colours of ZRLE and Raw are where the pixel format puts them | 12.2 | the write-up says nothing; the RFC asks for 3 bytes at our depth of 24 | done in part (section 33.9): the 3 bytes, and that the bytes of red and blue move as the format moves them, in ZRLE as in Raw, by arithmetic. Which byte holds red nobody looked at. The Mac sent 3 bytes at a depth of 32 too, where the RFC asks for 4 |

[the sections named, for the facts and their sources]

## 2. Names and numbers

### 2.1 Words used throughout

- **The Mac** is the computer whose screen is shown, and **the client**, or
  "we", is our program. "The server's program" is the one on the Mac that
  speaks to the client; "the helper process" is a second one that runs in the
  session of the Mac's user and does what needs that session. **Apple's
  viewer** is Apple's own Screen Sharing app. "The authors' client" is what
  its name says.
- **In the clear** means not encrypted. **The control stream** is the TCP
  connection with its encrypted records. **Down** is from the Mac to the
  client and **up** the other way.
- The **logical size** of a display is the one its windows are laid out in.
  The **pixel size**, or size in pixels, is what is really drawn. On a Retina
  screen the second is twice the first, each way.
- **Standard** means pictures as rectangles in the control stream, and
  **media** means video and sound as packets over UDP. A **proposal** is the
  block of bytes that describes one media stream before it starts. A **strip**
  is one of the four horizontal parts the video picture is cut into.
- To **arm again** is to send the automatic updates message and a request for
  the whole screen (section 11.3).
- **The overlay** and **the log** are what the client reports on the phone
  itself, for the person who uses it. Nothing goes from there to a server.
- **The plain RFB client** is PlusRFB. "The first app", "the first version"
  and "the vendored kit" mean what they mean in `rfb.md`.

[our choice for the words; write-up, sections 5.7 and 8.4, for the two
programs and the two sizes]

### 2.2 Messages and encodings

The numbers are the protocol's. The names are ours, chosen to say what a thing
is for, and these notes use one name for each thing. [our choice]

| Number | Byte | Name in these notes | Direction | Section |
|---|---|---|---|---|
| message 8 | `08` | host scale | client to Mac | 17.3 |
| message 9 | `09` | automatic updates | client to Mac | 11.2 |
| message 10 | `0a` | control mode | client to Mac | 7.4 |
| message 11 | `0b` | clipboard request | client to Mac | 16.3 |
| message 13 | `0d` | display choice | client to Mac | 17.2 |
| message 16 | `10` | sealed input | client to Mac | 14.1 |
| message 18 | `12` | encryption request (its command 1) and encryption follow-up (its command 2) | client to Mac | 7.3 |
| message 20 | `14` | status notice | Mac to client | 10.5 |
| message 21 | `15` | clipboard watch | client to Mac | 16.3 |
| message 26 | `1a` | input source choice | client to Mac | 14.4 |
| message 28 | `1c` | media offer up, media answer down | both | 20 |
| message 29 | `1d` | display request | client to Mac | 18.2 |
| message 31 | `1f` | pasteboard data | Mac to client | 16.4 |
| message 33 | `21` | viewer description | client to Mac | 7.2 |
| encoding 6 | `00 00 00 06` | zlib picture | Mac to client | 12.3 |
| encoding 1000 | `00 00 03 e8` | 4-bit picture | Mac to client | 12.5 |
| encoding 1001 | `00 00 03 e9` | 8-bit picture | Mac to client | 12.5 |
| encoding 1002 | `00 00 03 ea` | 16-bit picture | Mac to client | 12.5 |
| encoding 1010 | `00 00 03 f2` | media announcement | Mac to client | 20.1 |
| encoding 1011 | `00 00 03 f3` | adaptive tiles | Mac to client | 12.6 |
| encoding 1100 | `00 00 04 4c` | pointer place | Mac to client | 13.3 |
| encoding 1103 | `00 00 04 4f` | key change | Mac to client | 8 |
| encoding 1104 | `00 00 04 50` | cursor shape | Mac to client | 13 |
| encoding 1105 | `00 00 04 51` | display layout | Mac to client | 17.1 |
| encoding 1107 | `00 00 04 53` | extra keysyms | Mac to client | 14.3 |
| encoding 1109 | `00 00 04 55` | host input source | Mac to client | 14.4 |
| encoding 1110 | `00 00 04 56` | host model | Mac to client | 10.6 |

[write-up, sections 5.5 to 5.7, 8.2, 8.2.1 and 8.13 and appendix A, for the
numbers; own capture, 2026-12-16, Apple's viewer in a Standard session, for
1100; our choice for the names]

### 2.3 Names for what has no number

| Our name | What it is | Section |
|---|---|---|
| login envelope | what every message of ours stands in during login type 33 | 5.3 |
| login frame | what the Mac's challenge and its proof stand in during the same login. An empty one is its refusal | 5.6, 5.9 |
| key request, key reply | how the client gets the Mac's RSA key | 5.4 |
| hello, challenge, our proof, the Mac's proof | the four steps of login type 33 | 5.5, 5.6, 5.8, 5.9 |
| login key | 16 bytes that come out of the login on both sides. They never travel | 5.10, 6.4 |
| session key, start block | 16 bytes each, inside the key change: what the records are encrypted with | 8.1 |
| record | the frame around everything after the key change | 9 |
| counter block | what the encryption of one media packet starts from. Not the same thing as the start block | 22.3 |

[our choice for the names]

### 2.4 How numbers and blocks are written

Bytes stand in code type and in hexadecimal, in the order they travel. Message
types, login types, encoding numbers and sizes are decimal. Two of them invite
a mistake: login type 33 and message type 33 are both the byte `21` and have
nothing to do with each other, and message type 21 is the byte `15`. A value
written with `0x` in front, such as a keysym or a flag, is a number and not a
row of bytes. [our choice]

Every number in the protocol has its most significant byte first, with two
exceptions: one field of the key reply, if the write-up reads it rightly
(section 5.4), and the option bits of the media offer (section 20.4).
Floating-point numbers are IEEE 754, most significant byte first. (stated)
[write-up, section 2.4; write-up, sections 4.2.4.1 and 10.3, for the
exceptions] We have seen three of them that way: 0.5 in the host scale of
Apple's viewer, and 2 and 1 in the display layout (sections 17.1 and 17.3).
[own capture, 2026-12-16, Apple's viewer in a Standard session]

The logins of types 33 and 36 are built from blocks that carry their own
length:

| Our name | Layout |
|---|---|
| long block | U16 length, then that many bytes |
| short block | U8 length, then that many bytes |

A text is a long block that holds UTF-8. (stated) [write-up, section 2.5]

### 2.5 Whose numbers these are

The community specification lists the encodings 1000 to 1002, 1011 and 1100 to
1105 as registered to Apple and says nothing more about them. 1010, 1107, 1109
and 1110 are not in its list. The two documents do not contradict each other.
[community RFB specification, "Encodings"; scratch check, 2026-12-13, for the
comparison]

**Only ever to a Mac.** The client message types 8, 9, 10, 11, 13, 16, 18 and
21 also have owners in the community specification's list, and they are other
projects with other meanings. So our client sends none of the messages above
before the host has greeted as a Mac does (section 4.1), and never in the
plain RFB client. [community RFB specification, "Client to Server Messages";
our choice]

## 3. The session from the greeting to the first picture

### 3.1 The steps

Sizes are in bytes. Up to and including step 10 everything travels in the
clear, except what a login itself encrypts. From step 11 on everything travels
in records, one message in one record. [write-up, sections 3.1, 5.1 and 6.4.6;
own capture, 2026-12-13, Apple's viewer logged in]

| Step | Sender | What | Size | What our client does | Source |
|---|---|---|---|---|---|
| 1 | Mac | greeting | 12 | checks that it is `RFB 003.889` | (seen) [write-up, section 4.1.2; own observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version not read] |
| 2 | we | the same 12 bytes back | 12 | section 4.1 | (seen) [write-up, section 4.1.2; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 3 | Mac | a count, then the login types | 1 + n | chooses (sections 4.4 and 4.5) | (seen) [write-up, section 4.1.3; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 4 | we | the type we chose, with the login's first message right behind it, for type 33 in one piece | 1 + ...; 15 for type 33 | sections 5.2 and 6 | (seen for type 33) [write-up, section 4.1.4; own capture, 2026-12-13, Apple's viewer and a Mac; own observation, 2026-12-13, our first session] |
| 5 | both | the rest of the login | by type | has the login key at the end, as the Mac has | (seen for type 33, read for the others) [write-up, section 4.2; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| 6 | Mac | SecurityResult, 0 for accepted | 4 | anything else ends the attempt | (seen for type 33) [write-up, sections 4.2.2 and 4.2.4.7; own capture, 2026-12-13, Apple's viewer and a Mac, for a refusal; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| 7 | we, then Mac | ClientInit, then ServerInit | 1; 24 + n | section 7.1 | (seen for ClientInit, stated for ServerInit) [write-up, sections 5.2 and 5.3; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| 8 | we | viewer description, encryption request, control mode, SetEncodings | 86 + 4n in all: 66, 12, 4, and 4 + 4n for a list of n numbers | writes the four in one piece as soon as ServerInit is in, with the list of section 12.1 | (seen for the first three; done without the control mode) [write-up, section 5.4; own capture, 2026-12-13, Apple's viewer logged in, for all four and their order; own observation, 2026-12-13, our first session; our choice for the one piece] |
| 9 | Mac | the key change: the Mac's last bytes in the clear. A status notice can come in front of it | 52; 8 for the notice | passes over the notice (section 3.3); has the session key and the start block (section 8.1) | (seen for the key change) [write-up, section 6.1; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session, for the key change] |
| 10 | we | encryption follow-up: our last bytes in the clear | 8 | writes it once the key change has been read (section 3.2) | (seen) [write-up, sections 3.3 and 5.4; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| 11 | both | from here on records, in each direction independently | 2 + 16m | section 9 | (seen) [write-up, sections 6.3 and 6.4; own observation, 2026-12-13, our first session] |
| 12 | Mac | display layout, extra keysyms, host input source and host model, unasked, as its records 0 to 3 | 94, 38, 48 and 63 in the recording | reads them whenever they come (sections 17.1, 14.3, 14.4 and 10.6); the layout gives the framebuffer its size. To our own list, which has 1101, the layout came about 0.01 seconds after the follow-up; to the same list without 1101 it never came, and DesktopSize gave the size (section 3.4). So step 15 waits for it, but not for long | [own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-13, our first session; own observation, 2026-12-16, our start; our choice] |
| 13 | we | display choice: all displays together | 8 | sends `0d 01 00 00 00 00 00 00`, as Apple's viewer did as its record 0 and our program did too. Stage A3 sends its display request (section 18) in front of it | [own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; our choice] |
| 14 | we | SetPixelFormat, 32 bits, then SetEncodings once more | 20, then 4 + 4n | sends the format of rfb.md, section 4.4, so that every picture comes in our format (section 12.2), and right behind it the list of step 8 again, as a record: 56 bytes for our list. Apple's viewer sends a format with a depth of 32 at this point, and SetEncodings again a little later. Our depth of 24 has been sent to a Mac, and ZRLE came in it as the RFC has it (section 12.2) | [rfb.md, section 5.1; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; own observation, 2026-12-16, our start; our choice] |
| 15 | we | host scale | 10 | only when the first layout names a display whose scale is above 1 and the quality setting asks for fewer pixels; waits for the first layout for at most 1 second (section 32, row 88), and it came in about 0.01 seconds to our list. Without a layout the display's scale is not known, and no host scale is sent. Then nothing more is sent until the answer has come: a layout or a DesktopSize with a new size in pixels, or a layout with this host scale in its display. The layout that answers the SetEncodings of step 14 can come in between, in the old size, and is not the answer (section 17.3) | [own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; own observation, 2026-12-16, our start; our choice] |
| 16 | we | clipboard watch | 8 | when the clipboard is on for this host (section 16.3) | [own capture, 2026-12-16, Apple's viewer in a Standard session; our choice] |
| 17 | we | FramebufferUpdateRequest for everything, not incremental, and then automatic updates | 10 and 16 | in the size of the newest layout or DesktopSize, or of ServerInit when neither has come; the same again after every later layout and DesktopSize (section 11.3) | (seen, done) [write-up, section 9.1; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; our choice] |
| 18 | Mac | pictures; then changes by themselves; the cursor shape and the pointer's place; status notices while nothing else is sent | | sections 10, 12 and 13. To our own start the first picture of at least half the screen came 0.64 seconds after the follow-up at the host scale 0.5 and 1.77 seconds without it, with the cursor shape (1104) and the pointer's place (1100) right behind it | [own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; own observation, 2026-12-16, our start] |

Apple's viewer did steps 13 to 17 in this order, with three things more: it
sent the pixel format three times, sent SetEncodings once more as a record
behind the host scale, and sent the request and the automatic updates message
a second time, 16 milliseconds after the first. The Mac answered each request
with a whole picture. Our own program left out the second and third pixel
format and the second request, and was answered; it did not leave out
SetEncodings: in all three of its sessions it sent the list once more as a
record, behind the host scale where it sent one. Our client does the same, and
sends SetEncodings once more right behind its pixel format (step 14). The first
layout came again after each SetEncodings of Apple's viewer (section 3.4). That
SetEncodings is not what brings a layout to a list that gets none: our own
program sent it twice with our list of twelve numbers, and no layout came;
with 1101 added, the layout came (Q18, section 3.4). [own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-16, our
automatic updates; own observation, 2026-12-16, our start; our choice]

**This start has been sent to a Mac** (section 33.9), on one Mac with one
display and macOS 27.3, without a key, a pointer event or the clipboard watch.
Four starts with the list of section 12.1 as it then stood, without 1101, at
the host scale 1 and 0.5 and each at our depth of 24 and at Apple's 32, all
brought the whole picture, changes by themselves, 1104 and 1100, but no
layout. Two more with 1101 at the end of the list, at our depth of 24, brought
the layout in 0.01 seconds and the first picture of at least half the screen
after 0.64 seconds at the host scale 0.5 and 1.77 seconds without it. The depth of 24 stays: ZRLE
came in it with the compact pixel the RFC gives it (section 12.2). [own
observation, 2026-12-16, our start; our choice]

The write-up gives the request and the automatic updates message in this
order for the start and the other way round for the repetition of section
11.3. Apple's viewer in a Standard session and our own program sent the
request first, at the start and after a new size, and were answered. Nothing
says that the order matters. [write-up, sections 8.4, 9.1 and 9.2; own
capture, 2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates; inferred]

**SetEncodings stands elsewhere in the write-up:** in a record, as the second
one, behind the display request (seen). Apple's viewer sent it in the clear in
our recording, right behind the control mode, and so did our own program; the
Mac went along with both. The write-up's recording was of a High Performance
session and ours was a Standard one (section 1.4), so each may be right for
its kind. In the Standard session of 2026-12-16 Apple's viewer sent the list
in the clear and the same list once more as a record. We follow ours (section
31, row 46). [write-up, sections 6.5 and 9.1; own capture, 2026-12-13, Apple's
viewer logged in; own observation, 2026-12-13, our first session; own capture,
2026-12-16, Apple's viewer in a Standard session; inferred for the two kinds]

### 3.2 From clear bytes to records

Twenty-four starts of a session are known: the one in the write-up's
recording, two of Apple's viewer in ours, the relay's own start towards the
Mac, and twenty of our own program. In all of them the Mac's key change
arrived before the client had sent the encryption follow-up, and the follow-up
then went out in the clear. (seen) [write-up, section 3.3; own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session; own observation,
2026-12-13, a whole screen; own capture, 2026-12-16, Apple's viewer in a
Standard session; own observation, 2026-12-16, our automatic updates; own
observation, 2026-12-16, our start]

In our recording of Apple's viewer one can see that this was no accident:

| Seconds after ServerInit | Sender | What |
|---|---|---|
| 0.000 | viewer | viewer description, encryption request and control mode in one piece, SetEncodings right behind them |
| 1.41 | Mac | a status notice, in the clear (section 3.3) |
| 1.81 | Mac | the key change |
| 1.81, less than a thousandth of a second later | viewer | the encryption follow-up, in the clear |
| 1.82 and after | both | records |

[own capture, 2026-12-13, Apple's viewer logged in]

For 1.8 seconds nothing kept the viewer from sending its follow-up, and it
sent it the moment the key change was there. So the follow-up waits for the
key change. [inferred from the times]

The Standard session of 2026-12-16 had the same shape: the status notice 1.25
seconds after ServerInit, the key change 0.50 seconds after the notice, and
the follow-up 6 thousandths of a second after the key change, which there
includes the time our relay took to pass the key change on. The Mac's first
record came 3 thousandths of a second after the follow-up. [own capture,
2026-12-16, Apple's viewer in a Standard session]

The write-up describes this as an overlap: the key change may arrive while the
client is still sending its clear messages. It draws two conclusions from it
that do not fit together: that these messages stay in the clear even so, and
that a client may put whatever it has not sent yet inside records. The first
is what was recorded, there and by us; for the second there is no ground
given. (seen for the first, stated for the second) [write-up, sections 3.3,
5.4 and 9.1; own capture, 2026-12-13, Apple's viewer logged in]

Nobody says how the Mac knows where our clear bytes end and our records begin.
That the encryption follow-up is the mark would fit all five starts: it was
the last clear message each time, and the Mac understood our record 0 right
behind it. (Q9, E5) [inferred; needs our own observation]

Our client follows the order that worked: [our choice, every item; own
capture, 2026-12-13, Apple's viewer logged in and own observation, 2026-12-13,
our first session, for the order]

1. As soon as ServerInit is in, it writes the whole of step 8 in one piece:
   the viewer description, the encryption request, the control mode and
   SetEncodings.
2. It writes nothing more until the key change has been read. A status notice
   that comes first is passed over (section 3.3).
3. Then it writes the encryption follow-up, in the clear. These 8 bytes are
   its last in the clear, and the next thing it writes is record 0.
4. Reading switches by itself, at the byte after the key change, even when
   that byte came in the same piece of the TCP stream: whatever follows is a
   record.
5. Nothing a person types, points at or copies is ever written before the
   switch. If no key change comes, the session fails (section 29.2). It is
   never continued in the clear.

To send the follow-up together with step 8, in front of the key change, is an
order that nobody has seen work, and it would save nothing: the client has to
wait for the key change in any case. By the write-up this message stops
encryption (section 7.3), so it may even do harm when the Mac has not begun
yet. E5 tries it once, to learn what the mark is. The client does not depend
on the answer. [inferred; our choice]

Rule 5 is what makes the clear steps harmless. Someone in the path can change
or drop the encryption request or the list of encodings, or slip in a status
notice, since nothing protects them. All that gives him is a session that does
not start, or one whose pictures come in another encoding that our client
reads anyway. [inferred]

### 3.3 Three departures from RFB

The key change is a FramebufferUpdate that answers no request and uses an
encoding the client never listed. Plain RFB forbids the first and has no room
for the second. A parser written from rfb.md alone would therefore refuse it.
(seen) [write-up, section 6.1; RFC 6143, sections 3 and 7.5.2; own capture,
2026-12-13, Apple's viewer logged in, for a list without 1103]

The third departure comes before it. In our recording of Apple's viewer the
Mac sent `14 00`, `00 04`, `00 01`, `00 04` in the clear, 0.40 seconds before
the key change. That is message 20 of section 10.5 with the notice 4. The same
8 bytes came again in the Standard session of 2026-12-16, 0.50 seconds before
the key change, and there 18 more notices 4 followed in records, one about
every 2.1 seconds while nothing else was sent: so it is most likely the Mac's
sign of life (section 10.5). Both sessions had the viewer description with bit
20 set. Our own program was ready for it and did not write down whether one
came. [own capture, 2026-12-13, Apple's viewer logged in; own capture,
2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-13,
our first session, for the last sentence; inferred for the sign of life]

So in step 9 our client reads the clear bytes with a reader of its own that
knows two messages: [our choice]

- **A status notice** (message 20) is read by its own 2-byte length and passed
  over. Nothing in it is acted on, because nothing protects it. The client
  accepts at most 16 of them, with at most 256 bytes each behind the length
  field (section 32, row 15), and the time for the key change goes on running
  (row 16 there).
- **The key change** ends the step.

Any other message ends the attempt (section 29.2). Section 34.4 has the notice
and the key change as one vector. [our choice]

### 3.4 What can be left out

The authors confirmed byte for byte ClientInit, the viewer description, both
encryption messages, the control mode and the first two records. (seen)
[write-up, section 9.1] What is known about leaving a message out:

| Message | Can it be left out? | Source |
|---|---|---|
| the request for the RSA key | yes, if the client has the key | (seen) [write-up, section 4.2.4.1] |
| viewer description | not known. Both clients the authors watched send it, and so did ours | (seen, done) [write-up, section 5.4; own observation, 2026-12-13, our first session] |
| encryption request | no: the key change is the Mac's answer to it | (seen) [write-up, sections 3.3 and 6.1; inferred] |
| control mode | for a picture, yes. The Mac decides who controls when it sends ServerInit, and its start of pictures does not wait for this message. Whether a Mac takes keys without it is not said in so many words, so we send it | (read, done) [write-up, sections 5.4 and 5.7; our choice] |
| encryption follow-up | not known. Every client that was watched sends it | (seen, done) [write-up, section 5.4; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| display request | yes, when the Mac's own screen is wanted. Apple's viewer sends none in a Standard session, and none of our twenty sessions had one; those that asked for a picture in a size the Mac had given them got it. The write-up counts the message, with SetEncodings behind it, among the duties of even its simplest kind of client, which sets up a display of its own (stated) | [own observation, 2026-12-13, our first session; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; own observation, 2026-12-16, our start; write-up, sections 6.5, 7.3 and 11.1] |
| SetEncodings | by the RFC a server without a list may still send Raw. A Mac has not been tried without one | [RFC 6143, section 7.5.2; needs our own observation] |
| SetPixelFormat | yes: none of our sessions of 2026-12-13 had one, and the Raw rectangle of the first had 4 bytes a pixel, as our format has (section 12.2). Apple's viewer sends it, three times. When it is sent inside records, the Mac follows it, also in the middle of a session (section 12.2) | [own observation, 2026-12-13, our first session; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our start] |
| FramebufferUpdateRequest, not incremental | no, by the RFC: no update without a request. In our first session no second picture came in about 90 seconds after the one that was asked for. In the other two a request for changes was waiting, and on a still screen it had no answer in about 12 seconds | [RFC 6143, section 3; own observation, 2026-12-13, our first session; own observation, 2026-12-13, a whole screen] |
| automatic updates | yes, for one picture that is asked for, also of the whole screen. No, if changes are to come by themselves, and no for the cursor: after this message changes came without another request, and the cursor came, as RFB's shape or Apple's; a session of ours that listed RFB's shape and did not send the message got none. Whether requests alone bring the changes of a picture that moves is not known, since they do in plain RFB | [own observation, 2026-12-13, our first session; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16, our automatic updates; write-up, sections 8.3 and 8.11; RFC 6143, section 3] |

**The smallest set that has brought a whole screen** is that of our two later
sessions: the four messages of step 8, with the list 6, 1, 0 in one of them
and 16, 1, 0, -239, -223 in the other; the encryption follow-up; and one
request that is not incremental, for the size in ServerInit. There was no
SetPixelFormat, no display request and no automatic updates message. So a
session that shows the Mac's own screen starts without any of the three. [own
observation, 2026-12-13, a whole screen]

**The set that has brought a picture that moves** is that of our three
sessions of 2026-12-16: the four messages of step 8 with the list 16, 1, 0,
-239, -223 or 6, 1, 0, -239, -223; the follow-up; and then in records the
display choice, a pixel format, in two of them the host scale, SetEncodings
once more, one request that is not incremental and the automatic updates
message. Changes came by themselves for 20 seconds. Our own start of section
3.1 is that set with our list and our pixel format, and it brought the same
(section 33.9). [own observation, 2026-12-16, our automatic updates; own
observation, 2026-12-16, our start]

**What brings the first display layout: 1101 on the list.** In the Standard
session of Apple's viewer the layout came unasked, as the Mac's record 0, 3
thousandths of a second after the follow-up and before any record of the
viewer's, and again after each SetEncodings and after the host scale. In our
first session of 2026-12-13 none came in about 90 seconds, although 1105 was on
its list. [own observation, 2026-12-13, our first session; own capture,
2026-12-16, Apple's viewer in a Standard session]

Our own program then sent a list at a time and read what the Mac sent by
itself within a second (section 33.9). The layout came for Apple's 13 numbers
and for our list with 1101 added; it did not come for our list alone, nor with
1011 or 1002 added, nor with 1105 put first, and in its place came DesktopSize.
So on this Mac 1101 on the list is what makes it send 1105, and 1105 then takes
the place of DesktopSize. What 1101 itself is stays unknown: no rectangle 1101
ever came. Our client lists 1101 (section 12.1) for what it brings, reads a
rectangle 1101 as section 10.3 says, and still does not wait long for a layout
that may not come on another Mac (section 3.1, step 15). That other Macs and
other versions of macOS do the same is not known. (Q18, Q26) [own observation,
2026-12-16, our start; inferred for "what makes it send"; our choice]

**A list without both 1101 and -223 tells the client no size.** With neither
on our list, the host scale was answered by nothing at all: no layout, no
DesktopSize. The rectangle 1100 moved to the halved place, which suggests that
the Mac had made its picture smaller, and no picture of at least half the old
size came within 10 seconds. So -223 stays on our list as well, for a Mac that
does not send 1105. [own observation, 2026-12-16, our start; inferred; our
choice]

That a Mac draws for a client that sends none of Apple's messages at all is
known in one case: the first app's shipped client, which speaks plain RFB, had
a live session with a Mac's Screen Sharing. [field note of the first app,
2026-07-24, as rfb.md, section 8.5 records it: not repeated by us]

### 3.5 When stage A1 is done

Stage A1 ends when the first record from the Mac has been read, its digest was
right, and the Mac has answered a message of ours. A scratch program of ours
has come that far (section 33.6), and PlusARD has to repeat it. The smallest
thing to send for it is SetEncodings with the number 0 in step 8 and then, as
record 0, one request, not incremental, for the top-left 16 by 16 pixels. By
the RFC the answer is an update that holds these pixels as Raw. If an update
arrives and can be read to its end, the Mac has understood our records and we
have understood its. A display layout or another rectangle of section 2.2 in
its place proves the same. Should nothing come at all on some other Mac, the
display request of session 1 of section 18.3 goes in front of the request.
[RFC 6143, sections 3 and 7.5.3; own observation, 2026-12-13, our first
session; our choice]

**The answer can be larger than the request.** Asked for 16 by 16 pixels, the
Mac sent one rectangle of 18 by 18, in encoding 0 (Raw). That is 4 bytes for
the head of the update, 12 for that of the rectangle and 18 times 18 times 4,
so 1,296, of pixels: 1,312 bytes in one record, with nothing left over. Where
the rectangle lay was not written down. So our client never compares what
comes with the area it asked for. It goes by the rectangle's own header, which
only has to lie inside the framebuffer (section 32, row 23). When the whole
screen was asked for, the rectangle had exactly the size of the request
(section 33.7). [own observation, 2026-12-13, our first session; own
observation, 2026-12-13, a whole screen; our choice]

## 4. The greeting, the list, and which login to take

### 4.1 What we answer to the greeting

PlusARD answers `RFB 003.889` and a line feed, the greeting it received. That
is what Apple's viewer was recorded doing, by the write-up's authors and by
us. (PlusRFB goes on answering 3.8, as rfb.md, section 3.3 says.) (seen)
[write-up, section 4.1.2; own capture, 2026-12-13, Apple's viewer and a Mac;
our choice]

The first Mac sent the same list to 3.7, 3.8 and 3.889, so the list does not
depend on the answer. Nor does the key reply of type 33: the second Mac gave
the same one after 3.8 and after 3.889. Whether anything later does is not
known: every whole session that was seen, by the write-up's authors or by us,
had agreed on 3.889. (Q58, E5) [own observation, 2026-12-12, macOS 27.2.1
Screen Sharing, greeting only; own observation, 2026-12-13, a Mac asked for
its key; own observation, 2026-12-13, our first session; needs our own
observation]

A host that greets with anything else is not a host for PlusARD. On a host
that has never accepted login 33 it goes to PlusRFB, on a new connection. On
one that has, the attempt ends with a sentence, and PlusRFB is the person's
choice (section 4.5, rule 2): the greeting travels in the clear, and anyone in
the path can rewrite it. [our choice]

### 4.2 The list

It is the list of rfb.md, section 3.4: a count and that many bytes. A count of
zero is a refusal. The write-up says only to close; we first read the reason
that the RFC puts after it, within the limits of rfb.md, section 19, row 1.
Types we do not implement are passed over. (stated) [write-up, sections 3.2
and 4.1.3; RFC 6143, section 7.1.2; our choice]

### 4.3 The five logins side by side

| | 33 | 36 | 30 | 35 | 2 |
|---|---|---|---|---|---|
| What it is | SRP, with the account name hidden under an RSA key | the same SRP, name in the clear | Diffie-Hellman, then name and password encrypted | Kerberos | the VNC password |
| What the user supplies | account name and password | the same | the same | nothing to type: a ticket | a password of its own, 8 characters that count |
| Can a phone do it | yes | yes | yes | no (section 6.5) | yes |
| Does the password leave the phone | no, only values computed from it | no | yes, encrypted for whoever is at the other end | no | no, but its answer can be searched offline |
| Who can see the name | whoever holds the private half of the RSA key the client was given | everyone on the path | whoever is at the other end | not stated | there is none |
| Does the Mac prove itself | yes: the final proof needs the account's stored value | not seen; expected, as in 33 | no | not stated | no |
| Login key | from the SRP key | the same way | from the shared secret | sent by the Mac | none |
| How well known | recorded, and done by us | message layouts incomplete | known from three sources, and one login of ours was accepted | incomplete | rfb.md, section 3.7 |
| Section | 5 | 6.1 | 6.2 | 6.5 | 6.5 |

(seen for 33, read for 30, gap for 35 and 36) [write-up, sections 4.2.3 to
4.2.6, 6.2.2, 13.1 and 13.2; rfb.md, sections 3.7 and 15.4 for types 2 and 30;
own observation, 2026-12-13, our first session and own observation,
2026-12-13, a type 30 login, for what we have done; inferred, from the message
layouts, for the rows on the password, the name and the proof]

### 4.4 Which one first, and why

**Our client takes type 33 first.** On the list a real Mac gave us (30, 33,
36, 35) the order of preference is 33, then 36, then 30, and 35 never. The
Mac's own order puts 30 first, and nothing obliges a client to follow it. [our
choice; rfb.md, section 15.1 for the last sentence] Apple's viewer does not
follow it either: given exactly this list it took 33, in the write-up's
recording and in all three of ours. What it takes when 33 is missing is not
known. (seen) [write-up, sections 4.1.3 and 4.1.4; own capture, 2026-12-13,
Apple's viewer and a Mac; own capture, 2026-12-13, Apple's viewer logged in;
own capture, 2026-12-16, Apple's viewer in a Standard session]

**Offered 33 alone, Apple's viewer did nothing.** Our relay first offered it a
list with the one type 33. For 59 seconds it chose no login and sent nothing;
then the connection was closed from the viewer's side, whether by a person or
by the viewer itself was not written down. Offered 30, 33, 36 and 35 a moment
later, it took 33 at once. So Apple's viewer does not take 33 whenever it is
there; what it looks for in the list is not known. For our client this changes
nothing. For a relay of ours it means: offer the viewer the Mac's own list.
[own observation, 2026-12-16, login 33 offered alone; own capture,
2026-12-16, Apple's viewer in a Standard session; inferred]

The reasons, each from the messages themselves [inferred, all five]:

1. **The password stays here.** Under 33 and 36 the phone sends a public value
   and a digest. Under 30 it sends the password itself, encrypted for whoever
   completed the exchange, and nothing shows who that is.
2. **The Mac has to prove something.** The final proof of type 33 can be
   computed only by a party that knows the SRP key, and that needs the value
   the Mac keeps for the account. Our client checks it before it sends
   anything else. Type 30 has nothing of the kind.
3. **An eavesdropper gets less.** Under 33 he sees which Mac it is, the salt
   and the round count of the account, two public values and two proofs, but
   not the name. Under 36 he sees the name as well. That he cannot test
   password guesses against what he recorded is what SRP claims for itself,
   against listening and against an active attacker alike [RFC 2945, sections
   1 and 4]. That claim is the standard's and not ours; section 5.12 says
   what of it holds for Apple's form.
4. **33 is the only one that was recorded to its end**, by the write-up's
   authors and by us, and our own program has logged in with it (section
   33.6). Type 36 cannot even be written yet: three of its message layouts are
   unknown.
5. **Type 30 is the weakest even by the write-up's own count**: MD5, and a key
   exchange that anyone in the path can answer. The write-up adds the small
   size of the group, which does not hold for the Mac we asked (section 6.3).
   (stated) [write-up, section 13.1]

### 4.5 Downgrade

The list arrives before anything is proved, so someone in the path can strike
33 and 36 from it and leave 30. The write-up's advice is to prefer the SRP
logins and not to accept 30 from a host that offered better before. (stated)
[write-up, section 13.3]

Our rules [our choice, every row]:

| # | Rule |
|---|---|
| 1 | With each saved host the client keeps the strongest login that has ever succeeded there (33 or 36 above 30) |
| 2 | A host with a stronger one on record is never given type 30. If 33 is missing from its list, or fails in a way that is not a plain refusal, the attempt ends with a sentence that says this Mac offered a better login before. The same holds when it greets with anything but `RFB 003.889`, and when its list offers only 1 or 2: such a host is never taken to a session that is not encrypted without the person's say. The greeting and the list travel in the clear, and in a session that is not encrypted whoever answers can show any picture, a lock screen that asks for the password among them |
| 3 | A host with nothing on record may be logged into with 30 when neither 33 nor 36 can be used. The app says so in one line: the password was sent encrypted, but to a host that did not prove who it is |
| 4 | A login that was refused is never tried again under another type with the same password, in either direction. A refusal means a wrong name or password, and repeating it under 30 hands the password to whoever refused |
| 5 | Type 2 is never a way round any of this (rfb.md, section 15.3, row 1) |

Rule 2 stands against the plan for this client, by which a stage that does not
work falls back to the one before and never ends in an error. Question 1 of
section 37 puts it to the owner of this package. [our choice]

### 4.6 Which macOS versions offer which login

The write-up does not say. It names its Mac only as running a recent build.
What we know is section 1.3: macOS 27.2.1 lists all four of Apple's types.
Whether macOS 14, 15 and 26 do is open. (Q14, E9) [write-up, "Change Log"; own
observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only; needs our
own observation]

### 4.7 What the login does not decide

The login type says nothing about what the session can do. By the write-up the
same kinds of session can be reached through more than one login, and it warns
against reading anything out of the type. Whether a Mac can offer High
Performance is found out later (section 19.3). (stated) [write-up, section 1]

## 5. Login type 33: SRP behind an RSA key

### 5.1 In short

The client fetches the Mac's RSA public key, encrypts the account name with
it, and sends it. The Mac answers with the numbers of an SRP exchange for that
account. The client stretches the password, computes the SRP key and sends a
proof that it has it. The Mac checks it and sends a proof of its own. Both
sides then hold the same key without its having travelled. (seen for the
messages, stated for the arithmetic) [write-up, sections 4.2.4.1 and 4.2.4.6;
own capture, 2026-12-13, Apple's viewer logged in, for the messages; own
observation, 2026-12-13, our first session, for both]

It needs an account name and a password of that Mac, the same two the type 30
login asks for. Which of an account's names is accepted (the short one, the
full one) is not stated. (Q16, E4) [write-up, section 4.2.4.3; needs our own
observation]

### 5.2 The messages in order

| # | Sender | Message | Size with the real group | Source |
|---|---|---|---|---|
| 1 | we | the byte `21`, in one piece with the next message | 1 | (seen) [write-up, section 4.1.4; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 2 | we | key request | 14 | (done) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac, for the size] |
| 3 | Mac | key reply | 11 + n; 305 for a 2,048-bit key | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 4 | we | hello: the encrypted name | 654 | (seen) [write-up, section 4.2.4.2; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 5 | Mac | challenge | 1,169 with a salt of 32 and a one-byte generator | [own capture, 2026-12-13, Apple's viewer and a Mac]; the write-up's frame would make it 1,168 (section 5.6) |
| 6 | we | our proof | 1,080 | (seen) [write-up, section 4.2.4.5; own capture, 2026-12-13, Apple's viewer and a Mac] |
| 7 | Mac | the Mac's proof, or a refusal | 102; a refusal 10 | (seen for the fields of the proof) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; own capture, 2026-12-13, Apple's viewer and a Mac, for the refusal] |
| 8 | Mac | SecurityResult | 4 | (seen) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; own capture, 2026-12-13, Apple's viewer and a Mac, for a refusal] |

Apple's viewer asks for the key when it has none. In the write-up's recording
it went straight from 1 to 4, because it had the key from an earlier time. In
ours it had none, and it asked. The authors' client sends message 2 every
time, and so does ours (section 5.11). (seen for the viewer, done for the
authors' client) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's
viewer and a Mac; our choice]

**There is one type byte, and it comes first.** The write-up puts the key
request in front of the step in which the byte `21` and the hello go out
together. Read to the letter, the Mac would receive a key request before any
type was chosen. On the wire it is not so: the type byte goes out with the key
request, the key reply comes, and then the hello follows without a second type
byte. We follow the wire (section 31, row 42). (stated) [write-up, section
4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac]

**The type byte and the key request have to leave in one piece, as far as one
failed try shows.** In a stream of bytes that should make no difference
(rfb.md, section 2.4). Here it does. The second Mac answered the 15 bytes
whenever they came in one piece: three times out of three when we only asked
for the key, and again in all four of our own logins of type 33. When the type
byte came alone and the right request behind it as a second piece, the Mac
closed the connection at once, without a byte of an answer. That was tried
once. Apple's viewer sent the 15 bytes in one piece in both of our recordings.
So the Mac seems to read the type and the request with one read, and to give
up when the request is not in it. [own observation, 2026-12-13, a Mac asked
for its key; own observation, 2026-12-13, our first session; own observation,
2026-12-13, a whole screen; own capture, 2026-12-13, Apple's viewer and a Mac;
own capture, 2026-12-13, Apple's viewer logged in; inferred for the last
sentence]

What our client has to do about it: [our choice, every item; the notes inside
are for the facts]

1. The login code builds the 15 bytes in one buffer and gives them out as one
   message. It must not do as PlusRFB's handshake does, which gives out the
   type byte as a message of its own.
   [`Sources/PlusRFB/Handshake/HandshakeMachine.swift`, line 461]
2. The stream hands that buffer to the system with one call of
   `NWConnection.send`. Two calls are not enough, also not inside `batch`,
   which its header describes as a hint. PlusRFB's stream has `noDelay` on, so
   that a small piece does not wait for the next one; a type byte with a call
   of its own would leave as a packet of its own. [Apple SDK header,
   Network/connection.h, lines 607 to 627, and Network/tcp_options.h, lines 56
   to 73, iOS 27.2 SDK; `Sources/PlusRFB/Transport/NetworkByteStream.swift`,
   line 56; inferred for the last sentence]
3. No header promises that one call becomes one packet. But 15 bytes are far
   less than a packet holds, so nothing on the phone has a reason to cut them.
   [inferred]
4. Something on the way, such as an SSH forward that copies the bytes on,
   could still cut them. So when the Mac closes before the first byte of its
   key reply, the client tries the same once more on a new connection (section
   29.2).
5. Two tests keep it so: a scripted stream that has to get the 15 bytes in one
   `send`, and a listener on loopback whose first read has to return all 15.

Whether the Mac minds a hello or a proof that comes in pieces was not tried.
Apple's viewer's arrived in one piece each, and each of ours goes out with one
call. In the other direction nothing changes: what the Mac sends can arrive
cut at any byte, and our reader never takes one read for one message. [own
capture, 2026-12-13, Apple's viewer and a Mac; rfb.md, section 2.4; our
choice]

### 5.3 The login envelope

Everything the client sends after the type byte is in this envelope. All three
messages of Apple's viewer have it in both of our recordings, with these
values, and the Mac accepted ours. (seen) [write-up, section 4.2.4.2; own
capture, 2026-12-13, Apple's viewer and a Mac; own capture, 2026-12-13,
Apple's viewer logged in; own observation, 2026-12-13, our first session]

| Offset | Size | Meaning | What we send | Source |
|---|---|---|---|---|
| 0 | 4 | how many bytes follow this field | 10 + the size of the content | (seen) [write-up, section 4.2.4.2] |
| 4 | 2 | version | `01 00` | (seen) [write-up, section 4.2.4.2] |
| 6 | 4 | a mark, ASCII `RSA1` | `52 53 41 31` | (seen) [write-up, section 4.2.4.2] |
| 10 | 2 | kind | 0 to ask for the key, 2 for both login messages | (seen for 2, done for 0) [write-up, sections 4.2.4.1 and 4.2.4.2; own capture, 2026-12-13, Apple's viewer and a Mac, for both] |
| 12 | 2 | how many bytes at the start of the content mean something | see each message | (seen, and read) [write-up, sections 4.2.4.2 and 4.2.4.5] |
| 14 | ... | content; what lies beyond the count at offset 12 is filler | see each message | (seen) [write-up, section 4.2.4.2] |

The field at offset 12 looks like a constant if one sees only the hello (it is
256 there). The authors are certain that it is a length: the Mac's program
takes it as one, and in the second message it has another value that fits.
(seen, and read) [write-up, sections 4.2.4.2 and 4.2.4.5] We checked the
second half of that. With a public value of 512 bytes, a proof of 64, an
option text of 80 and a random block of 16, the inner part of message 6 is 678
bytes, the field is 682 and the length in front is 1,076 when 384 bytes of
filler follow. Those are the three figures the write-up gives, and the three
that Apple's viewer sent in both of our recordings. [scratch check,
2026-12-13; own capture, 2026-12-13, Apple's viewer and a Mac; own capture,
2026-12-13, Apple's viewer logged in]

### 5.4 Asking for the Mac's public key

**The request** is an envelope of kind 0 with an empty content, 14 bytes. The
write-up calls it minimal and does not give its bytes; they come from our
recording of Apple's viewer, and the second Mac answered our own program when
it sent the same. (Q2, answered) (done, layout not given) [write-up, section
4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac; own observation,
2026-12-13, a Mac asked for its key]

| Form | Bytes | What came of it |
|---|---|---|
| A, the request | `00 00 00 0a`, `01 00`, `52 53 41 31`, `00 00`, `00 00` | Apple's viewer sends it. Answered every time it came in one piece with the type byte |
| B, wrong | `00 00 00 08`, `01 00`, `52 53 41 31`, `00 00` | the envelope without the field at offset 12, the other way to read the write-up. The Mac closed at once. It is here only so that nobody tries it again |

[own capture, 2026-12-13, Apple's viewer and a Mac; own observation,
2026-12-13, a Mac asked for its key]

**The reply:**

| Offset | Size | Meaning | What we check | Source |
|---|---|---|---|---|
| 0 | 4 | how many bytes follow this field: n + 7, so 301 for the real key | from 8 to 2,048; at least n + 6 | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac; our choice for the bounds] |
| 4 | 4 | the bytes `00 01 00 00`. The write-up takes them for 256 with the least significant byte first, which would be the only number of this login in that order | not checked, logged when different | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac, for the bytes; our choice] |
| 8 | 2 | n, the size of the key: 294 | at least 1 | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 10 | n | the public key in the DER form that also names the algorithm (SubjectPublicKeyInfo) | the system has to accept it as an RSA key of 2,048 to 4,096 bits | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 10 + n | 1 | a zero byte. It is counted in the first field | read and dropped, like anything else the first field still covers | (read) [write-up, section 4.2.4.1; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |

The four bytes at offset 4 can also be read as two numbers of 2 bytes, a 1 and
a 0. That may be the better reading; section 5.6 says why. Nothing depends on
it. [inferred]

A Mac makes its key pair once and keeps it; it does not change at a restart.
The size is 2,048 bits unless a preference on the Mac says otherwise. (read)
[write-up, section 4.2.4.2] The second Mac's key has 2,048 bits and the
exponent 65,537, and it was the same on three connections of one day. [own
observation, 2026-12-13, a Mac asked for its key]

With Apple's library: `SecKeyCreateWithData` takes this DER form for a public
RSA key as it stands, with `kSecAttrKeyTypeRSA` and `kSecAttrKeyClassPublic`;
no parser of ours is needed. `SecKeyGetBlockSize` then gives the key's size in
bytes. [Apple SDK header, Security/SecKey.h, lines 812 to 840, iOS 27.2 SDK]
On macOS the call accepted the second Mac's real key, with and without the
zero byte behind it, and gave its block size as 256. It also accepted the keys
of two throwaway pairs (2,048 bits in 294 bytes of DER, 4,096 bits in 550),
refused one that was cut short by a byte, and did not mind a byte too many.
None of this was tried on iOS (Q17). [scratch check, 2026-12-13]

### 5.5 The hello

**What is encrypted.** With a name of n UTF-8 bytes:

| Offset | Size | Meaning | What we send | Source |
|---|---|---|---|---|
| 0 | 4 | how many bytes follow this field | n + 7 | (seen) [write-up, section 4.2.4.3] |
| 4 | 4 | length of the name | n | (seen) [write-up, section 4.2.4.3] |
| 8 | n | the name, UTF-8 | | (seen) [write-up, section 4.2.4.3] |
| 8 + n | 2 | an empty long block | `00 00` | (seen) [write-up, section 4.2.4.3] |
| 10 + n | 1 | an empty short block | `00` | (seen) [write-up, section 4.2.4.3] |

For type 36 the write-up describes the same bytes another way: two zero bytes
and a two-byte length where this table has a four-byte length. For every name
we can send the bytes are the same. (gap) [write-up, section 4.2.6; inferred]

**The encryption** is RSA with the PKCS #1 version 1.5 padding. The result is
as long as the key: 256 bytes for 2,048 bits. (seen) [write-up, section
4.2.4.2] With Apple's library that is `SecKeyCreateEncryptedData` with
`kSecKeyAlgorithmRSAEncryptionPKCS1`, which does the padding and takes at most
the key's size less 11 bytes. The library needs nothing from us about the
padding, and we state nothing about it. [Apple SDK header, Security/SecKey.h,
lines 1048 to 1053 and 1513 to 1525, iOS 27.2 SDK] On macOS, 245 bytes were
taken and 246 refused for a 2,048-bit key, and a separate library decrypted
the hello of section 34.3 to the bytes we put in. [scratch check, 2026-12-13]
The standard of this padding says the same: a message of at most the key's
size less 11 bytes, padded with at least eight random bytes that are not
zero, so that the encrypted block is new every time and exactly as long as the
key. [RFC 8017, section 7.2.1] A name can therefore have up to 234 bytes.
[inferred: 245 less the 11 bytes around the name]

**The envelope:** kind 2; at offset 12 the size of the encrypted block, 256;
the content is 640 bytes, the encrypted block and then 384 zero bytes; so the
first field is 650. (seen) [write-up, section 4.2.4.2; own capture,
2026-12-13, Apple's viewer and a Mac] For a key of another size we keep the
content at 640 bytes, put the block's real size at offset 12 and fill up with
zeros. [inferred; nobody has seen it]

### 5.6 The login frame, and the challenge

What the Mac sends in this login after the key reply has a frame of its own:

| Offset | Size | Meaning | What we check | Source |
|---|---|---|---|---|
| 0 | 4 | how many bytes follow this field | from 6 to 4,096 | [own capture, 2026-12-13, Apple's viewer and a Mac; our choice for the bounds] |
| 4 | 4 | a number. It is 2 in all the frames we have seen: the challenge, the Mac's proof and the refusal | logged, not checked | [own capture, 2026-12-13, Apple's viewer and a Mac; own capture, 2026-12-13, Apple's viewer logged in; our choice] |
| 8 | 2 | c, how many bytes follow this field. In the refusal it is 0, and the frame ends here | exactly the first field less 6, so 0 only in a frame of 6 bytes | [own capture, 2026-12-13, Apple's viewer and a Mac; our choice for the bounds] |
| 10 | 4 | p, how many bytes follow this field | equal to c less 4 | [own capture, 2026-12-13, Apple's viewer and a Mac] |
| 14 | p | payload | | [own capture, 2026-12-13, Apple's viewer and a Mac] |

In the recorded challenge the three counts are 1,165, 1,159 and 1,155, and all
three end at its last byte. So each of them counts what follows it. [own
capture, 2026-12-13, Apple's viewer and a Mac] They did so in every frame we
have seen, so our client takes a frame whose counts end before its last byte
as a mismatch and not as a frame with something behind it: nothing tells what
that something would be. [own capture, 2026-12-13, Apple's viewer logged in;
own capture, 2026-12-16, Apple's viewer in a Standard session; our choice]

**The write-up has another frame** (section 31, row 43): a step number of one
byte, then two counts of 4 bytes, so 13 bytes in front of the payload where
the wire has 14. The recorded bytes cannot be read that way, because neither
of the two counts would then be the size of anything. These notes follow the
bytes. So there is no step number. The Mac's proof stands in the same frame as
the challenge, as it does in the write-up (section 5.9). (seen) [write-up,
sections 4.2.4.4 and 4.2.4.7; own capture, 2026-12-13, Apple's viewer and a
Mac; own capture, 2026-12-13, Apple's viewer logged in]

The frame has the places of our own envelope (section 5.3), without its
version and its mark: a count of everything, a kind, a 2-byte count, and
behind that, as in our proof, a 4-byte count in front of the blocks. The key
reply has the same places too. If the number at offset 4 is taken as two
numbers of 2 bytes, they are 1 and 0 in the key reply, and 0 and 2 in the
three login frames. The second would then be the kind of the message of ours
that is being answered. Nothing depends on this reading. [inferred from the
recordings]

The payload of the challenge, in this order. Nothing is left over behind the
last block. [own capture, 2026-12-13, Apple's viewer and a Mac, for the last
sentence]

| # | Block | Meaning | Seen | What we check | Source |
|---|---|---|---|---|---|
| 1 | one byte | control | `00` | 0; anything else ends the login | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 2 | long | N, the prime | 512 bytes, the prime below | exactly 512 bytes, and equal to that prime | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 3 | long | g, the generator | 5, in a block of one byte | 1 to 512 bytes whose value is 5 | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac, also for the size of the block; our choice] |
| 4 | short | salt | 32 bytes | 16 bytes or more | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 5 | long | B, the Mac's public value | 512 bytes, and inside the bounds beside this | at most 512 bytes, above 1 and below N less 1 | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |
| 6 | 8 bytes | how many rounds the password is stretched. It belongs to the account and differs between accounts | 19,417, for an account that does not exist; about 130,000, for a real one | 1 to 5,000,000 | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac and own capture, 2026-12-13, Apple's viewer logged in, for the values; our choice] |
| 7 | long | options, an ASCII text | 80 bytes, below | at most 1,024 bytes, with both items named below | (seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and a Mac; our choice] |

The option text is this, on one line and without a break:

```
mda=SHA-512,replay_detection,conf+int=ChaCha20-Poly1305,kdf=SALTED-SHA512-PBKDF2
```

(seen) [write-up, section 4.2.4.4; own capture, 2026-12-13, Apple's viewer and
a Mac]

It is a list with commas. We read two items from it, because they name the
arithmetic of section 5.7: `mda=SHA-512` and `kdf=SALTED-SHA512-PBKDF2`. If
either is missing or different, the Mac wants a computation we do not know,
and the login ends as a mismatch, before anything derived from the password
has been sent. The item about ChaCha20-Poly1305 is to be ignored: the authors
found that cipher in the Mac's program, in a layer the records never pass
through (section 9). (read) [write-up, sections 4.2.4.8 and 13.4; our choice]

**Why the prime is compared and not just used.** The prime decides whether the
values we send give anything away, and a hostile host would send a weak one.
Testing a 4,096-bit number for being a suitable prime at every login is slow;
comparing it is not. [inferred] The SRP standard asks the same of a client: a
group that is not on a list the client trusts is refused, because a prime that
is large enough can still be built so that its owner can compute discrete
logarithms, and that cannot be tested quickly. [RFC 5054, sections 2.5.3 and
3.2]

**The prime.** The client has these 512 bytes as a constant, most significant
byte first, as they stand in the challenge:

```
ff ff ff ff ff ff ff ff c9 0f da a2 21 68 c2 34
c4 c6 62 8b 80 dc 1c d1 29 02 4e 08 8a 67 cc 74
02 0b be a6 3b 13 9b 22 51 4a 08 79 8e 34 04 dd
ef 95 19 b3 cd 3a 43 1b 30 2b 0a 6d f2 5f 14 37
4f e1 35 6d 6d 51 c2 45 e4 85 b5 76 62 5e 7e c6
f4 4c 42 e9 a6 37 ed 6b 0b ff 5c b6 f4 06 b7 ed
ee 38 6b fb 5a 89 9f a5 ae 9f 24 11 7c 4b 1f e6
49 28 66 51 ec e4 5b 3d c2 00 7c b8 a1 63 bf 05
98 da 48 36 1c 55 d3 9a 69 16 3f a8 fd 24 cf 5f
83 65 5d 23 dc a3 ad 96 1c 62 f3 56 20 85 52 bb
9e d5 29 07 70 96 96 6d 67 0c 35 4e 4a bc 98 04
f1 74 6c 08 ca 18 21 7c 32 90 5e 46 2e 36 ce 3b
e3 9e 77 2c 18 0e 86 03 9b 27 83 a2 ec 07 a2 8f
b5 c5 5d f0 6f 4c 52 c9 de 2b cb f6 95 58 17 18
39 95 49 7c ea 95 6a e5 15 d2 26 18 98 fa 05 10
15 72 8e 5a 8a aa c4 2d ad 33 17 0d 04 50 7a 33
a8 55 21 ab df 1c ba 64 ec fb 85 04 58 db ef 0a
8a ea 71 57 5d 06 0c 7d b3 97 0f 85 a6 e1 e4 c7
ab f5 ae 8c db 09 33 d7 1e 8c 94 e0 4a 25 61 9d
ce e3 d2 26 1a d2 ee 6b f1 2f fa 06 d9 8a 08 64
d8 76 02 73 3e c8 6a 64 52 1f 2b 18 17 7b 20 0c
bb e1 17 57 7a 61 5d 6c 77 09 88 c0 ba d9 46 e2
08 e2 4f a0 74 e5 ab 31 43 db 5b fc e0 fd 10 8e
4b 82 d1 20 a9 21 08 01 1a 72 3c 12 a7 87 e6 d7
88 71 9a 10 bd ba 5b 26 99 c3 27 18 6a f4 e2 3c
1a 94 68 34 b6 15 0b da 25 83 e9 ca 2a d4 4c e8
db bb c2 db 04 de 8e f9 2e 8e fc 14 1f be ca a6
28 7c 59 47 4e 6b c0 5d 99 b2 96 4f a0 90 c3 a2
23 3b a1 86 51 5b e7 ed 1f 61 29 70 ce e2 d7 af
b8 1b dd 76 21 70 48 1c d0 06 91 27 d5 b0 5a a9
93 b4 ea 98 8d 8f dd c1 86 ff b7 dc 90 a6 c0 8f
4d f4 35 c9 34 06 31 99 ff ff ff ff ff ff ff ff
```

Their SHA-256 digest is
`4ee95187682bcb230ad26a95205f6920e84708f6251b3894329b09ec23919e33`. One Mac
sent them, in the challenge of type 33, and by the digest it sent the same
prime for login type 30 (section 33.1). It was the same for an account that
does not exist and for a real one. [own capture, 2026-12-13, Apple's viewer
and a Mac; own capture, 2026-12-13, Apple's viewer logged in; own observation,
2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version not read]

**The comparison.** Before it computes anything, the client compares the
challenge's second block with the constant, over all 512 bytes. If the size or
one bit differs, the login ends as a mismatch. Nothing derived from the
password has gone out by then. The log gets the size and the first 16 digits
of the digest of what came, so that a Mac with another group can be told from
a stream that is out of step. A test computes the digest of the constant. (Q3,
answered) [our choice]

**What the comparison costs on a Mac with another prime.** The constant comes
from one Mac, whose macOS version was not read. If another macOS sends another
prime, type 33 ends there as a mismatch every time. A host that once accepted
it then fails, and on a new host the client goes on to type 30 (section 29.2),
which sends the password, encrypted, to a host that has proved nothing. So the
prime of the first Mac, and that of the oldest macOS that can be had, should
be read early. That takes no password, and by what we saw not even a real
account: the Mac sends the whole challenge for a name that does not exist. If
a second prime turns up and it is one of the groups of the SRP standard's list
(next paragraph), the constant becomes a short list; the list has larger
groups too, of 6,144 and 8,192 bits, which our limit of 512 bytes would have
to grow for. A prime that is on no published list stays refused. (Q3, E2)
[inferred; own capture, 2026-12-13, Apple's viewer and a Mac, for the last
point but two; RFC 5054, appendix A and section 3.2; our choice]

**It is the published 4,096-bit group of the SRP standard.** The 512 bytes
above are, byte for byte, the 4,096-bit prime of the SRP standard's list of
groups, which gives 5 as its generator, as the Mac does. The same prime stands
in the older list of groups for key exchange, there with the generator 2. Both
documents also give the formula it was made from: 2 to the power 4,096, less 2
to the power 4,032, less 1, plus 2 to the power 64 times the sum of 240,904 and
the whole part of pi times 2 to the power 3,966. We computed that formula with
our own value of pi and got the same 512 bytes. So the number was taken from
the digits of pi and not chosen by whoever sent it, and the client's constant
is a value of the standard's list, the kind of group the standard says a client
should accept. [RFC 5054, appendix A and section 2.5.3; RFC 3526, section 5;
scratch check, 2026-12-16]

What we know about this number from our own tests: it has 4,096 bits. It
passes 40 rounds of the Miller-Rabin test with random bases, and so does half
of the number one below it, so it is a safe prime as far as that test can say.
Five, raised to that half, gives the prime less 1, so the powers of 5 run
through every number from 1 up to the prime less 1. The only small set of
powers among them is 1 and the prime less 1, and the bounds on B keep both out.
The write-up says it is the published one, which the standards now bear out.
(stated) [write-up, section 4.2.4.4; scratch check, 2026-12-13; inferred]

### 5.7 The computation

The write-up gives the formulas below and says two things about them: that
they are the standard ones, worked out from the sizes of the fields, and that
they cannot be checked against its recording, because the recording lacks the
secret number. (stated) [write-up, section 4.2.4.6]

**A Mac has confirmed them, with one correction.** A program of ours logged in
with the formulas of this table, and the Mac's proof was, byte for byte, the
one they give. The correction is the generator in our proof, which the
write-up has in another form than the Mac wants; the second bullet below the
table has that. The same formulas were accepted in six later logins, each with
new random numbers on both sides, and the Mac's proof was the computed one
each time. All of it was one account on one Mac. (Q4, answered for the
formulas) [own observation, 2026-12-13, our first session; own observation,
2026-12-13, a whole screen; own capture, 2026-12-16, Apple's viewer in a
Standard session, for the relay's own login; own observation, 2026-12-16, our
automatic updates]

SHA-512 is the only digest here until the last line. "Full" means a number
written in exactly as many bytes as the prime has, 512, with zero bytes in
front. (stated) [write-up, section 4.2.4.6]

| Value | How it is made | Size | Source |
|---|---|---|---|
| stretched password | PBKDF2 with HMAC-SHA-512 over the password, with the salt and the round count of the challenge | 128 | (stated) [write-up, section 4.2.4.6] |
| x | digest of: the salt; then the digest of (the byte `3a`, a colon, followed by the stretched password) | 64 | (stated) [write-up, section 4.2.4.6] |
| k | digest of: N full; g full | 64 | (stated) [write-up, section 4.2.4.6] |
| a | our secret number, random | 64 | [write-up, section 13.5, for random and fresh; our choice for the size] |
| A | g to the power a, modulo N | 512 | [inferred: the write-up names A and gives no formula] |
| u | digest of: A full; B full | 64 | (stated) [write-up, section 4.2.4.6] |
| S | (B less k times g to the power x), to the power (a plus u times x), modulo N | 512 | (stated) [write-up, section 4.2.4.6] |
| K | digest of: S full | 64 | (stated) [write-up, section 4.2.4.6] |
| our proof | digest of, in this order: (the digest of N, combined bit by bit by exclusive or with the digest of g full); the digest of nothing; the salt; A full; B full; K | 64 | (stated, with g, A and B not marked as lengthened) [write-up, section 4.2.4.6; own observation, 2026-12-13, our first session, for g full] |
| the Mac's proof | digest of: A full; our proof; K | 64 | (stated) [write-up, section 4.2.4.6] |
| login key | the first 16 bytes of the SHA-256 digest of K | 16 | (read, and seen to open the key change) [write-up, section 4.2.4.8] |

[own observation, 2026-12-13, our first session and own observation,
2026-12-13, a whole screen, for all the rows together: three logins that the
Mac accepted; four more on 2026-12-16, section 33.8]

The rows for k, u and S are the SRP standard's, with SHA-512 in place of SHA-1;
the rows for x, K and the two proofs depart from it. Section 5.12 has each
departure. [RFC 5054, section 2.6; RFC 2945, section 3; inferred from the
comparison]

Things that are easy to get wrong:

- **The name appears nowhere.** SRP has a place for it in two formulas. Here
  it is empty in both, which is why x starts with a bare colon and why our
  proof contains the digest of nothing. The Mac uses the name only to find the
  account. (stated) [write-up, section 4.2.4.6; own observation, 2026-12-13,
  our first session; inferred for the last sentence]
- **g in our proof is written in 512 bytes**, 511 zero bytes and then `05`, as
  in the formula for k. The write-up marks g as lengthened in the formula for
  k and not in the one for the proof, so that one who follows it to the letter
  digests the single byte `05`. We tried both with the same right password.
  The Mac refused the form with the one byte and accepted the other. A client
  that gets this wrong is refused at every login, and its user is told that
  the name or the password is wrong. That the Mac writes g in one byte on the
  wire says nothing about this. (section 31, row 44) [write-up, section
  4.2.4.6; own observation, 2026-12-13, our first session]
- **Digests used as numbers** (x, k and u) are read most significant byte
  first. The write-up does not say so. [own observation, 2026-12-13, our first
  session]
- **The subtraction in S** can go below zero. Add N until it does not. The
  exponent a + u·x is an ordinary sum and is not reduced. [inferred; own
  observation, 2026-12-13, our first session]
- **A and B in our proof** are written by the write-up without the note about
  lengthening too. For values that fill 512 bytes there is no difference. We
  make sure of it for A by drawing a again until A's first byte is not zero. B
  is the Mac's: about one login in 256 will have a B that begins with a zero
  byte. (stated) [write-up, section 4.2.4.6; inferred] The standard does not
  settle it for Apple's form. In the standard's proof every number is written
  in its shortest form, without zero bytes in front, and only u and k use the
  lengthened form; but by that rule g would be the one byte `05` in the proof,
  and the Mac wants it lengthened. [RFC 2945, sections 2 and 3; RFC 5054,
  section 2.1] So we use the full form for B, as the Mac does with g, and log
  that B began with a zero byte. Whether one of the accepted logins had such a
  B was not written down; in the relay's login of 2026-12-16 B did not.
  [our choice; own capture, 2026-12-16, Apple's viewer in a Standard session]
- **The password's bytes** are its UTF-8 form; the write-up does not say. An
  accented letter has two UTF-8 forms, and which of them the Mac stretched
  when the password was set is unknown. We send the composed form. (Q16, E4)
  [our choice; needs our own observation] The SRP standard prepares the name
  and the password with a profile of its own (SASLprep, RFC 4013), which is
  not among our sources; whether Apple prepares the password at all is not
  known. [RFC 5054, section 2.3]

**What a client must check.** The standard asks four things of a client, and
ours does all four: it refuses a B that is a multiple of N, which our range of
section 5.6 (above 1, below N less 1) covers and is stricter than; it accepts
only a group from a list it trusts, which the comparison with the constant
does; its secret number has at least 256 bits, and ours has 512; and it checks
the server's proof before it trusts the key. [RFC 5054, sections 2.5.3, 2.5.4,
3.1 and 3.2; RFC 2945, section 3] Checks of our own beyond the standard: a
login ends when u is zero, or when a cannot be drawn in 64 tries. Neither
standard asks for the first. [our choice]

a, our random block in the proof and the RSA padding have to be new for every
login and come from the system's generator (`CCRandomGenerateBytes`; the
padding is the library's work). A value of a that is used twice breaks the
login's secrecy. (stated) [write-up, section 13.5; Apple SDK header,
CommonCrypto/CommonRandom.h, lines 42 to 57, iOS 27.2 SDK]

Afterwards a, x, S, K and the stretched password are overwritten. [our choice,
as rfb.md, section 15.3, row 10]

**What it costs.** The stretching is one call of `CCKeyDerivationPBKDF` with
`kCCPBKDF2` and `kCCPRFHmacAlgSHA512`. It takes the round count as a 32-bit
number and cannot be interrupted, and the wire has 64 bits for it: the bound
of section 32, row 12, has to come first. [Apple SDK header,
CommonCrypto/CommonKeyDerivation.h, lines 39, 51 and 96 to 99, iOS 27.2 SDK] A
million rounds took 0.82 seconds on an M4 Mac, so the 130,000 or so of the one real
account we have seen would take about a ninth of a second there. A phone was
not measured. [scratch check, 2026-12-13; own capture, 2026-12-13, Apple's
viewer logged in, for the round count] The three exponentiations have
exponents of 512, 512 and about 1,024 bits, together less than the two of type
30 at the same size of prime. [inferred] The standard of PBKDF2 sets no upper
bound on the count and recommends at least 1,000, and up to 10,000,000 where
the time does not matter; both counts we have seen lie between. Our bound of 5
million keeps a login under about four seconds on an M4 Mac; a count that the
standard would allow above it is refused (section 32, row 12). [RFC 8018,
sections 4.2 and 5.2; our choice]

### 5.8 Our proof

The content of the envelope (kind 2). Both tables below are also what Apple's
viewer sent in our two recordings, to the last byte, and what our own program
sent when the Mac let it in. [own capture, 2026-12-13, Apple's viewer and a
Mac; own capture, 2026-12-13, Apple's viewer logged in; own observation,
2026-12-13, our first session]

| Offset in the content | Size | Meaning | Source |
|---|---|---|---|
| 0 | 4 | q, the size of the inner part. The write-up splits this field into two zero bytes and a two-byte length; the bytes are the same | (seen) [write-up, section 4.2.4.5] |
| 4 | q | the inner part, below | (seen) [write-up, section 4.2.4.5] |
| 4 + q | 384 | filler. We send zeros | (seen, there with other bytes) [write-up, section 4.2.4.5; inferred for the count; our choice] |

The envelope's field at offset 12 holds q + 4. (seen) [write-up, section
4.2.4.5]

| # | Block in the inner part | Content | Seen | Source |
|---|---|---|---|---|
| 1 | long | A, full | 512 bytes | (seen) [write-up, section 4.2.4.5] |
| 2 | short | our proof | 64 bytes | (seen) [write-up, section 4.2.4.5] |
| 3 | long | the option text, exactly the bytes the challenge had | 80 bytes | (seen) [write-up, sections 4.2.4.4 and 4.2.4.5] |
| 4 | short | random bytes of ours. What the Mac does with them is not stated | 16 bytes | (seen) [write-up, section 4.2.4.5] |

About the filler: in the hello the authors found 384 zero bytes after the part
that counts, and here 384 bytes that were not zero and that they consider
meaningless. Our recordings have the same two. Of the second 384 bytes 26 were
not zero in the first recording, all of them among the first 33, and 198 in
the second; in the third, of 2026-12-16, all 384 were zero, in the hello as in
the proof. They look like memory that nobody cleared. The Mac accepted our own
proof with 384 zero bytes there, so their content does not matter. Whether it
accepts a message without them nobody says, and we go on sending them. (seen)
[write-up, sections 4.2.4.2 and 4.2.4.5; own capture, 2026-12-13, Apple's
viewer and a Mac; own capture, 2026-12-13, Apple's viewer logged in; own
capture, 2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-13, our first session; inferred for what they look like; our choice]

### 5.9 The Mac's proof, and the result

A login frame (section 5.6) whose payload has four blocks. An accepted login
of Apple's viewer had it, and so had ours: p is 88, c is 92, the first field
is 98, and the whole message has 102 bytes. In our recording it came 24
thousandths of a second after the proof. (Q7, answered) [own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session, for the blocks]

| # | Block | Meaning | Seen | What we check | Source |
|---|---|---|---|---|---|
| 1 | short | the Mac's proof | 64 bytes | exactly 64 bytes, equal to the value we computed, compared in full | (seen) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session, for the value; our choice] |
| 2 | short | random bytes of the Mac's | 16 bytes | not used | (seen) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; our choice] |
| 3 | long | a text | empty | not used | (seen) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; our choice] |
| 4 | 4 bytes | a number | 0 | not used, logged when not 0 | (seen) [write-up, section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; our choice] |

Four bytes of SecurityResult follow, 0 for success (rfb.md, section 3.8). In
our recording they came 9 thousandths of a second later. (seen) [write-up,
section 4.2.4.7; own capture, 2026-12-13, Apple's viewer logged in; own
observation, 2026-12-13, our first session]

If the proof is wrong the host does not know the account's stored value. Our
client closes at once, even if the result after it would say 0, sends nothing
more, and tries no other login. [inferred; our choice]

**What a refusal looks like.** Apple's viewer tried to log in to the second
Mac with a made-up name and a made-up password. This is what followed its
proof: [own capture, 2026-12-13, Apple's viewer and a Mac]

| After the proof | From the Mac |
|---|---|
| 1.01 seconds | 10 bytes: `00 00 00 06`, `00 00 00 02`, `00 00`. This is the login frame of section 5.6 with nothing in it |
| 2.52 seconds | 4 bytes: `00 00 00 01`, the SecurityResult |
| for another 66 seconds, until the viewer closed | nothing. No reason text came, although RFB 3.8 has one here (rfb.md, section 3.8), and the Mac left the connection open |

**A wrong proof for a real account looks the same.** Our own program was
refused once with a real account and the right password, because it had the
generator in the wrong form (section 5.7). It got the same login frame with
nothing in it, 1.09 seconds after its proof. It closed there and did not wait
for the SecurityResult. A minute or more later the same account was let in.
[own observation, 2026-12-13, our first session]

**An unknown account is not told apart.** No account of the name typed into
Apple's viewer exists on the second Mac. All the same the Mac sent a whole
challenge, with a salt and a number of rounds, 40 thousandths of a second
after the hello, and refused only after the proof. So our client cannot say
which of the two was wrong, the name or the password, and does not try. [own
capture, 2026-12-13, Apple's viewer and a Mac; our choice]

This is one of the two ways the SRP standard allows a server: it may refuse an
unknown name at once, or go through the login as if the name existed and
refuse only at the proof, as for a wrong password. A server that does the
second is to give the same salt and group for the same unknown name every
time, and to take as long as for a real one. [RFC 5054, section 2.5.1.3] So a
Mac that follows the standard sends the same salt and the same rounds when the
same unknown name is tried twice. That was not tried (E2). The standard also
asks a server to check the client's proof and to refuse without an answer of
its own when it is wrong, and to limit how often guesses can be made. [RFC
2945, section 3; RFC 5054, section 3.3]

The one thing that did differ is the number of rounds: 19,417 for the name
that does not exist, about 130,000 for the one real account. So a real login can
keep the client stretching the password seven times as long as a made-up name
does. Whether the Mac makes up a number for a name it does not know, or every
account has one of its own, cannot be said from two names. Our client draws
nothing from the number: it checks it against its limit (section 32, row 12)
and does the work. [own capture, 2026-12-13, Apple's viewer and a Mac; own
capture, 2026-12-13, Apple's viewer logged in; inferred; our choice]

Not known: whether the time grows, or the Mac locks the account, after several
tries. (Q6, E4) [needs our own observation]

How our client reads what follows its proof: [our choice, every item]

- **A login frame with nothing in it is the refusal.** The client reports "the
  Mac refused the name or the password" and closes at once. It does not wait
  for the SecurityResult, because without the Mac's proof no result could make
  this a login.
- A first field below 6 cannot begin a login frame. 1 to 5 there is read as a
  SecurityResult that says no and comes without a frame, which nobody has
  seen. A 0 there would be an "accepted" without a proof. It is treated as a
  wrong proof: otherwise a false host could simply leave the proof out.
- **A proof that is not 64 bytes long is a wrong proof**, like one of 64 bytes
  that is not the value we computed.
- **Anything else that cannot be read is a mismatch, not a refusal:** a first
  field above 4,096, counts that do not fit, a block that runs over the end.
  Every refusal that was seen was the empty frame, so the client does not call
  the password wrong here. It says that it did not understand this Mac's
  answer. No other login is tried, because our proof has gone out (section
  29.1, rule 3).
- A connection that closes after our proof is reported as a refusal.
- **In place of the challenge**, so after the hello and before our proof, a
  login frame with nothing in it, a 1 to 5, or a closed connection is reported
  as "the Mac did not accept this account". Nobody has seen it, and the Mac we
  saw does not refuse an unknown name there, so the sentence does not say that
  the name is wrong. It is a refusal like the other one: no other login is
  tried. A first field of 0 is a mismatch there: before we have sent a proof,
  an "accepted" means nothing. A challenge that comes and does not parse is a
  mismatch too (section 29.2).

A Mac may also not answer at all. Section 29.2 has what follows then, and
section 32, row 87, how long our client waits. [our choice]

### 5.10 The login key

The 16 bytes of the last line of section 5.7. The authors read the step in the
Mac's program, and found that the key taken from a running session opened that
session's key change to the key the records were really encrypted with. (read,
and seen) [write-up, section 4.2.4.8] Our own sessions bear it out: the key
made this way opened the key change, and with what was in it 60 records in a
row had the right digest; in the relay's session of 2026-12-16 it was 309.
[own observation, 2026-12-13, our first session; own capture, 2026-12-16,
Apple's viewer in a Standard session]

### 5.11 Trusting the RSA key

The key arrives without a certificate, so nothing shows whose it is. The
authors advise to remember it at first use, or to set it by hand, and to take
a change as a possible attack. (stated) [write-up, section 13.2]

What somebody gains by putting his own key in place, from the formulas: the
account name. He can pass the SRP messages on untouched and both proofs will
be right, but he then does not know K, and so neither the login key nor
anything after it. The key is not part of any formula. It protects the name
and that is all it does. [inferred]

Our rules [our choice]:

1. The SHA-256 digest of the key is saved with the host, after the Mac's proof
   was found right, never before.
2. With a saved key the client still asks for the key, and compares. (Skipping
   the request, as Apple's viewer does, would save one exchange, and would
   fail on a Mac that was set up again.)
3. A different key is not fatal. The app says in one line that this Mac's key
   has changed, and the login goes on, because the Mac's proof decides. If the
   proof is right, the new key replaces the old.

Rule 3 gives the name to whoever sent the new key. Type 36 gives it to
everyone. Question 3 of section 37 asks about it. [inferred]

### 5.12 Apple's login beside the SRP standard

Apple's login is SRP in the version the standard for TLS describes, the one
with the multiplier k, but not that standard's messages. Where the two agree
and where they part, value by value: [RFC 5054, sections 2.1 to 2.6; RFC
2945, sections 2 and 3; section 5.7 for Apple's side; inferred from the
comparison]

| Value | The standard | Apple's login |
|---|---|---|
| digest | SHA-1 | SHA-512, and SHA-256 for the login key. The older standard allows other digests [RFC 2945, section 3.2] |
| the group | the 4,096-bit group of its list, generator 5, among others | that group, and only it was seen |
| the name in x | the name, a colon and the password, digested, then digested again with the salt in front | nothing in place of the name: a bare colon |
| the password in x | the password, prepared with SASLprep | the password stretched with PBKDF2 and HMAC-SHA-512 first, 128 bytes of it; whether it is prepared at all is not known |
| k | the digest of N and of g lengthened to N's size | the same |
| u | the digest of A and B, each lengthened | the same |
| S | (B less k times g to the power x) to the power (a plus u times x), modulo N | the same |
| K | in the standard for TLS there is no K: S goes into TLS. In the older standard K is made by digesting the even and the odd bytes of S apart, after its leading zero bytes are dropped | the digest of S lengthened to 512 bytes |
| our proof | the older standard's: the digest of N exclusive-or the digest of g, the digest of the name, the salt, A, B and K, every number in its shortest form | the same order, with the name empty, and g lengthened to 512 bytes, against the shortest form of the standard |
| the Mac's proof | the digest of A, our proof and K | the same |
| the name on the wire | in the clear, in the first message | encrypted with the Mac's RSA key (section 5.5) |
| u in the older standard | 32 bits of the digest of B alone | as in the newer one |

The two departures that matter to a client are the generator in our proof,
which the Mac wants lengthened (section 5.7), and K. A client built from the
standard alone would be refused at every login. [own observation, 2026-12-13,
our first session; inferred]

**The questions section 36.1 asked of the standards**, answered:

| # | Question | Answer |
|---|---|---|
| 1 | Whether the prime of section 5.6 is the published one | yes, the 4,096-bit group of the SRP standard (section 5.6) [RFC 5054, appendix A; scratch check, 2026-12-16] |
| 2 | How a number becomes bytes where the formulas do not say "full" | most significant byte first, in the shortest form, with no zero byte in front; lengthened with zero bytes in front only where the formula says so [RFC 5054, section 2.1; RFC 2945, section 2]. Apple lengthens in more places than that: g in our proof, and S before K |
| 3 | Whether A and B are lengthened in our proof when they begin with a zero byte | the standard says no; it says no for g too, and the Mac wants g lengthened, so the standard cannot settle it for B. Our client lengthens (section 5.7). Left open (Q4) |
| 4 | How large the secret number has to be | at least 256 random bits [RFC 5054, sections 2.5.4 and 3.1]. Ours has 512 |
| 5 | What a client must check | that B is not a multiple of N, that the group is one it trusts, and the server's proof [RFC 5054, sections 2.5.3 and 3.1; RFC 2945, section 3]. Section 5.7 has how ours does it |
| 6 | What the Mac keeps for an account and how it makes B | v, which is g to the power x modulo N; B is k times v plus g to the power b, modulo N, for a secret b of at least 256 bits [RFC 5054, sections 2.4 and 2.5.3]. Our example of section 34.2 is made that way; the standard's own test vectors, computed with the shapes of section 5.7, come out right [scratch check, 2026-12-16] |
| 7 | What SRP promises | that someone who listens cannot test password guesses against what he recorded, and that an active attacker gets no more, if the group is sound [RFC 2945, sections 1 and 4; RFC 5054, section 3.2]. Someone who has the Mac's stored v can pretend to be that Mac to the user and test guesses against v; and someone who can make many logins can guess one password a login, which only the server can slow down [RFC 5054, section 3.3]. Nothing in the standard was checked against Apple's departures: that the stretching and the empty name keep these promises is our inference |

The PBKDF2 step and the RSA padding are done by Apple's libraries, and the
two standards behind them agree with what section 5 says of them: the 128
bytes of the stretched password are the first two blocks of PBKDF2 with
HMAC-SHA-512, and the hello's limit is the key's size less 11 bytes. [RFC
8018, section 5.2; RFC 8017, section 7.2.1; Apple SDK header,
CommonCrypto/CommonKeyDerivation.h and Security/SecKey.h; scratch check,
2026-12-16]

## 6. The other logins

### 6.1 Type 36: the same without the RSA key

It needs what type 33 needs. What is known:

| What | How sure | Source |
|---|---|---|
| We send the byte `24`, then at once the bytes of section 5.5's first table, not encrypted and without the login envelope. We would send both in one piece, as section 5.2 says for type 33 | a gap by the authors' own word, although they give the bytes | (gap) [write-up, section 4.2.6; our choice for the one piece] |
| The Mac's challenge has the seven blocks of section 5.6, with the same group, digests, stretching and option text | read | (read) [write-up, section 4.2.6] |
| The login key is made as in section 5.10 | read | (read) [write-up, sections 4.2.6 and 6.2.2] |
| Then SecurityResult, ClientInit and the same records | read | (read) [write-up, section 4.2.6] |

What is missing: whether the challenge stands in the login frame, what our
proof is wrapped in (in type 33 it is the envelope with the mark `RSA1`), and
whether the Mac sends its proof. Without these three it cannot be built. Our
recording of type 33 answers none of them. (Q13, E3) [write-up, section 4.2.6;
inferred]

It is worth knowing about all the same. It is the natural second choice if a
Mac will not hand out its RSA key, and the first of the three answers costs
one connection with an account name and no password (E3). Its price is that
everybody on the path reads the account name. [inferred]

### 6.2 Type 30, against the open points of rfb.md

The exchange, our choices and a worked example are in rfb.md, sections 15.2 to
15.4. Sections 6.2 to 6.4 say only what the write-up adds and where it
differs. All of it is from reading the Mac's program; the authors have no
recording of this login. (read) [write-up, section 4.2.3] One login of ours,
made as rfb.md, section 15.3 says, was accepted by the second Mac, and later
eleven of PlusRFB's. [own observation, 2026-12-13, a type 30 login; rfb.md,
section 18.8]

| Point there | What the write-up says | Effect on our client |
|---|---|---|
| 15.2, 1: the byte order of the prime and the public values | most significant byte first | agrees with ours |
| 15.2, 2: the private value | random and fresh, no range | still open; 15.3, row 6 stays |
| 15.2, 3: whether our public value is padded | it has exactly as many bytes as the key size | agrees; "padded" is still only implied |
| 15.2, 4: whether the secret is hashed padded | not said | still open; 15.3, row 7 stays |
| 15.2, 5: names and passwords of 64 bytes or more | not said; each field is 64 bytes and ends with a zero byte | 15.3, row 8 stays |
| 15.2, 6 and 15.6, 1: key size and generator | always 1,024 bits and generator 2 | contradicted by a real Mac, next section |
| 15.2, 7: the name first, then the password | yes | agrees |
| 15.3: the cipher mode | not the one of the community specification | section 6.3 |
| 15.6, 3 and 4: padding, refusals, delays | nothing | still open |

(read) [write-up, sections 4.2.3 and 13.5]

### 6.3 Type 30: two contradictions

**The group.** The write-up says the Mac has one built-in prime of 1,024 bits
with generator 2, and builds its judgment of this login on that size. The Mac
we asked sent 4,096 bits and generator 5, the same prime on both connections.
So the write-up is wrong for that Mac, and may describe an older macOS. Our
client takes both values from the wire, within the limits of rfb.md, section
15.3, and needs no change. rfb.md, sections 15.3 and 15.4, now say both
that one Mac's prime has 4,096 bits and that those 512 bytes are also the
most rfb.md, section 15.3 accepts, so that a Mac that one day sends more
would be refused. The same Mac sends the same prime and generator in type 33
(section 5.6). (read) [write-up, sections 4.2.3 and 13.1; own observation,
2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version not read;
own capture, 2026-12-13, Apple's viewer and a Mac]

**The cipher mode.** The community specification says ECB, and so does the
vendored kit. The write-up says the Mac decrypts the 128 bytes in CBC mode
with a start block of zeros, because its program asks the system library for a
decryption with no options. Apple's header does say that no options means CBC,
and that a missing start block means zeros. But the write-up also calls the
same cipher ECB in a remark in the same section. (read) [write-up, sections
4.2.3 and 13.1; community RFB specification, "Diffie-Hellman Authentication";
rfb.md, section 15.5, row 7; Apple SDK header, CommonCrypto/CommonCryptor.h,
lines 146 to 155 and 272 to 280, iOS 27.2 SDK]

The two modes give the same first block and differ in all seven others. A Mac
that uses the other mode than we do reads the name correctly (if it is at most
15 bytes) and the password as garbage, and refuses. [scratch check,
2026-12-13, on the example of rfb.md, section 15.3]

**It is ECB, on the Mac we asked.** A program of ours logged in to it once
with type 30, a real account and AES in ECB mode, and the SecurityResult was
0. In the other mode the Mac would have seen a wrong password. So here too the
write-up is wrong for that Mac, and the community specification and our client
are right (section 31, row 2). (Q11, answered on one Mac) [own observation,
2026-12-13, a type 30 login; inferred]

The first app's history fits this. Its shipped client takes type 30 before
type 2 and encrypts in ECB mode, and it had a live session with a Mac's Screen
Sharing. [field note of the first app, 2026-07-24, as rfb.md, section 8.5
records it: not repeated by us; rfb.md, section 15.5, rows 1 and 7]

Should another macOS ever want the other mode, there is a block that both
readings take the same way. The filler in bytes 48 to 63 is ours to choose. If
it is the AES decryption of sixteen zero bytes, its encrypted form is all
zeros, and the block after it, the first of the password, then decrypts the
same in both modes. It works for a name of at most 15 bytes with a password of
at most 15. Our client does not do this now. [inferred; scratch check,
2026-12-13, which read the same name and password back in both modes; our
choice]

### 6.4 Type 30: what the write-up adds

Type 30 need not mean an open session. The 16 bytes that encrypted the name
and the password (MD5 over the secret) serve a second time, as the login key.
A client that goes on with section 7 after a type 30 login gets a key change
it can open with them, and records after that. (read) [write-up, sections
4.2.3 and 6.2.2] We have not seen it. Our first type 30 login was closed
before ClientInit. Eleven of PlusRFB's, on 2026-12-16, went on to ClientInit,
ServerInit and ZRLE updates, all in the clear; but PlusRFB sends none of the
messages of step 8 and so never asks for encryption, and nothing of Apple's
came by itself: each of the eleven sessions ended when its test closed it.
Whether a key change comes when a client asks for one after type 30 was not
tried. (Q12, E7) [own observation, 2026-12-13, a type 30 login; rfb.md,
section 18.8; inferred, for nothing of Apple's, from rfb.md, sections 2.4 and
6.5, which end a session at a message or a rectangle it does not know; needs
our own observation]

rfb.md, section 15.4 says that the session after type 30 is not encrypted.
That stays true for PlusRFB, which never asks, and the eleven sessions above
bore it out. PlusARD always asks. [inferred; rfb.md, section 18.8]

The protection of such a session is that of its login. Whoever answered in the
Mac's place holds the key. [inferred]

### 6.5 Types 35 and 2, which PlusARD does not offer

**Type 35, Kerberos.** In the write-up's account, all of it read from the
program or marked as a gap: the client sends the byte `23` and four zero
bytes; the Mac answers with four bytes; the client sends a Kerberos token with
a length in front, the Mac an answering token and a short wrapped one; then
comes a word of four zero bytes and after it the ordinary SecurityResult. The
login key is not computed from anything: the Mac draws 16 random bytes and
sends them through the channel that Kerberos protects. The size of the length
fields and the place of the four-byte words are open. (read, and gap)
[write-up, sections 4.2.5 and 6.2.2]

It asks for something a phone does not have: the first token is made from a
ticket for that Mac, and only a Kerberos server that both sides belong to
gives one out. An account name and a password in our app are not a ticket. The
client passes over 35 in the list. [inferred; our choice]

**Type 2, the VNC password.** The write-up does not mention it. It was on the
list of the one Mac that has the option for it turned on. Nothing says where a
login key would come from after it, so there is no encrypted session to ask
for. It is a login for PlusRFB alone, under the rules of rfb.md, section 15.3,
row 1, and the last resort of the app and not of PlusARD. [own observation,
2026-12-12, macOS 27.2.1 Screen Sharing, greeting only; inferred; our choice]

## 7. After the login: initialisation and the messages in the clear

### 7.1 ClientInit and ServerInit

**ClientInit** is one byte, `c1`. RFB has a flag there (rfb.md, section 3.9),
and by RFB's rule any value but zero means that other viewers stay connected.
Apple's viewer sets the two top bits beside the lowest. What the two mean is
not explained (Q8, E5); the authors' client sends the same value. We send
`c1`, and the Mac took it. (seen) [write-up, section 5.2; RFC 6143, section
7.3.1; own capture, 2026-12-13, Apple's viewer logged in; own observation,
2026-12-13, our first session; our choice]

**ServerInit** has the layout of rfb.md, section 3.10. The write-up names no
difference except that the Mac's name in it can be something Apple-specific,
without saying what. Read it with the limits of rfb.md, section 19, rows 2 and
5. The size in it is the Mac's before we have asked for a display of our own
(section 18). It travels in the clear, so the Mac's name and size are open to
everyone on the path, whatever the login. (stated) [write-up, section 5.3;
inferred]

The one we recorded says 2880 by 1800, then the pixel format
`20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00`, which is the 32-bit format
of rfb.md, section 4.4, then the length of the name field and the field.
Nothing follows it. [own capture, 2026-12-13, Apple's viewer logged in] On
2026-12-16 the same Mac sent the same 24 bytes, and the first display layout
after it gave 1440 by 900 as the logical size and 2880 by 1800 as the size in
pixels. So ServerInit has the size in pixels, on that Mac at least (Q60). [own
capture, 2026-12-16, Apple's viewer in a Standard session]

**The name field is not plain text there.** It begins with 22 bytes, of which
16 are zero and 6 are not, and only then comes the Mac's name, in UTF-8 and
without a closing zero, to the end of the field. What the 22 bytes are is not
known; the write-up's remark may mean them. A client that shows the whole field
shows rubbish in front of the name. Ours takes what stands behind the last zero
byte of the field, or the whole field when it has none. If that is empty or not
valid UTF-8, it shows the name that the person has given to this host. (Q60)
[own capture, 2026-12-13, Apple's viewer logged in; write-up, section 5.3; our
choice] On 2026-12-16 the same six of the 22 bytes were not zero, the sixth to
the eleventh, but they had other values than three days before. The Mac ran
macOS 27.3 that day; its version three days before was not read. So they are
not fixed for the Mac; whether they change with every connection or with a
restart was not looked at. They travel in the clear like the name, and our
client neither shows nor keeps them. [own capture, 2026-12-13, Apple's viewer
logged in; own capture, 2026-12-16, Apple's viewer in a Standard session; our
choice] After a type 30 login the same Mac sent PlusRFB, on the same day as
section 33.8, a name field 22 bytes shorter than the one there, with the same
size and pixel format. So, unless the name had changed, the 22 bytes come with
Apple's login and not with type 30, on that Mac. Our rule reads such a field as
it is: with no zero byte in it, the whole field is the name. [rfb.md, sections
3.10 and 18.8; inferred]

Then the four messages of step 8. Each starts with a type byte and one unused
byte, which we send as zero. SetEncodings, the last of them, is RFB's own
message (rfb.md, section 5.2), and section 12.1 has its list. (seen)
[write-up, sections 5.5 to 5.7; own capture, 2026-12-13, Apple's viewer logged
in]

### 7.2 The viewer description (message 33)

Apple's viewer sends 66 bytes. The authors saw the message too, but their
account of it leaves out two fields, so this table follows our recording:

| Offset | Size | Meaning | Apple's viewer sends | Source |
|---|---|---|---|---|
| 0 | 1 | type | `21` | (seen) [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in] |
| 1 | 1 | not used | 0 | (seen) [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in] |
| 2 | 2 | how many bytes follow this field | 62 | (seen) [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in] |
| 4 | 2 | version of the message | 1 | (seen) [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in] |
| 6 | 4 | a number, probably which viewer program this is | 2 | [own capture, 2026-12-13, Apple's viewer logged in; inferred for the meaning] |
| 10 | 12 | three numbers of 4 bytes, probably the program's version | 7, 1, 0 | [own capture, 2026-12-13, Apple's viewer logged in; inferred for the meaning] |
| 22 | 12 | three numbers of 4 bytes, probably the version of the viewer's macOS | 27, 2, 1 | [own capture, 2026-12-13, Apple's viewer logged in; inferred for the meaning] |
| 34 | 32 | 256 yes-or-no bits. Bit 0 is the top bit of the first byte | `b0 00 0c 03 90 00 00 00 00 00 40`, then 21 zero bytes | (seen, in part) [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in] |

It was seen twice, the same 66 bytes both times, from one version of the
viewer on one macOS. Section 34.5 has them as one vector. (Q1, answered) [own
capture, 2026-12-13, Apple's viewer logged in; own capture, 2026-12-16,
Apple's viewer in a Standard session]

**What the seven numbers mean is inferred**, on good grounds. The viewer ran
on macOS 27.2.1, and the Screen Sharing app of that system calls itself
version 7.1. Both stand in the message, in this order, each as three numbers.
That leaves the 2 in front for the program, of which the write-up says that
the message names it. [own observation, 2026-12-13, macOS 27.2.1 and its
Screen Sharing app; write-up, section 5.5; inferred]

The write-up has a 2-byte number for the program there and then texts with
versions, and gives neither a value nor a form for them (section 31, row 45).
On the wire there is no text. (seen, layout not given) [write-up, section 5.5;
own capture, 2026-12-13, Apple's viewer logged in]

**The bits.** Set are 0, 2 and 3; 20 and 21; 30, 31, 32 and 35; and 81. The
write-up lists the same ones without 21, in words that leave room for more.
(seen) Its authors found only bit 20 looked at in the Mac's programs: it says
whether the Mac may send its message of type 20 (read), and they take it for a
sign that a mode for watching only is supported. They could not explain the
others. They also say that the Mac's sign of life (section 10.5) depends on a
mask of the viewer's, without saying which mask that is (stated). [write-up,
sections 5.5 and 8.2.1; own capture, 2026-12-13, Apple's viewer logged in]

A reading that suggests itself is that **bit n says "I can read a message of
type n".** 0 is FramebufferUpdate, 2 is Bell and 3 is ServerCutText; 1, the
colour map, is not set, which fits a viewer that always asks for true colour.
20 is the status notice and 31 the pasteboard data, both of which the write-up
lists as messages of the Mac with exactly these numbers; and the effect it
reports for bit 20 is that the Mac sends message 20. The write-up does not say
any of this. Against it stands bit 21: the only message 21 we know, the
clipboard watch, goes from the client to the Mac (section 16.3). Either the
Mac has a message 21 too, or the reading is wrong, or it holds for some of the
bits only. For 30, 32, 35 and 81 we have no name at all. Nothing in our client
rests on it. (Q33, E23) [inferred from write-up, sections 5.5 and 8.2.1, and
RFC 6143, section 7.6; own capture, 2026-12-13, Apple's viewer logged in]

**What our client sends** is these 66 bytes as they stand, bits and numbers.
They are the only viewer description of which we know that a Mac goes on from
it to an encrypted session: our own programs sent them in all six of their
sessions, and no message came that these notes do not describe. The write-up
also recommends that a viewer send the whole seen set of bits (stated). The
price is that we announce ourselves as Apple's viewer of one version on one
macOS, and announce bits whose meaning we do not know; should one of them ever
bring a message we cannot read, the rule of section 10.3 covers it. [write-up,
section 5.5; own observation, 2026-12-13, our first session; own observation,
2026-12-13, a whole screen; own observation, 2026-12-16, our automatic updates;
our choice]

**Whether a Mac takes other numbers is not known.** No source says that it
looks at them, and only Apple's have been tried. To find out takes one login
for each of these, everything else left as it is (E5): [our choice; needs our
own observation]

1. The six version numbers changed to ones of our own, with the 2 in front
   kept.
2. The 2 in front changed as well, to a number Apple is not known to use.
3. Apple's numbers again, with the smaller set of bits that the reading above
   would give (0, 2, 3, 20 and 31).
4. No description at all.

A number is accepted when the key change comes and a request for the whole
screen is answered. But a Mac could also take the message and quietly send
less to a viewer it holds for an old one. So each of these sessions lists all
the numbers of section 12.1, and the messages and encodings that come are
compared with those of a session with Apple's numbers made just before. If the
first two sessions are no different, our client can give its own version, with
a number for the program that is not Apple's. Until then it sends Apple's.
Question 7 of section 37 asks whether it may. The message is built from a
table, so that the answer changes data and not code. [our choice; inferred for
what a Mac could do]

### 7.3 The encryption request and its follow-up (message 18)

The two messages as they were recorded, byte for byte:

| Message | Bytes | Source |
|---|---|---|
| encryption request | `12 00`, `00 01`, `00 01`, `00 01`, `00 00 00 01` | (seen) [write-up, section 5.6; own capture, 2026-12-13, Apple's viewer logged in] |
| encryption follow-up | `12 00`, `00 02`, `00 01`, `00 00` | (seen) [write-up, section 5.6; own capture, 2026-12-13, Apple's viewer logged in] |

We send exactly these, the first in step 8 and the second when the key change
is in (section 3.2). In both of our recordings of Apple's viewer they have the
same bytes as in the write-up's, and the Mac accepted them from our own
program. [own capture, 2026-12-13, Apple's viewer logged in; own capture,
2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-13,
our first session; our choice]

The field list the write-up puts beside the first one has only 8 of its 12
bytes. One layout fits both messages: type, zero byte, command (2 bytes), a
field that is 1 both times (2 bytes), a count (2 bytes), and then that many
method numbers of 4 bytes each, where method 1 is AES-128. The first message
lists one method, the second none. [inferred from the two byte strings]

The Mac looks through the list for method 1 and reports an error when it is
not there. No other number exists. (read) [write-up, section 5.6]

By the write-up, command 1 turns encryption on and command 2 turns it off. Yet
Apple's viewer sends command 2 at every start, as soon as the key change is
there, and the session is encrypted from there on. Both cannot be the whole
story. Section 3.2 has our guess, that it closes the part in the clear. Never
send command 2 at any other moment. (Q9) (read for the meaning, seen for the
order) [write-up, sections 5.6 and 9; own capture, 2026-12-13, Apple's viewer
logged in; inferred; our choice]

### 7.4 The control mode (message 10), and what control, observe and curtain are

Four bytes: `0a 00`, then `00 01` for a viewer that controls or `00 00` for
one that only watches. Apple's viewer sends `0a 00`, `00 01` between the two
messages of section 7.3 (seen), right behind the first of them and in the same
piece. On the Mac it changes one field of the server's record of this viewer
and passes the choice on to the helper process (read). It starts nothing: the
field already has a value from the moment of ServerInit, which is why the
authors' client can leave the message out and still gets a picture (done). In
step 8 we send it with the value 1, so that the bytes are the recorded ones.
[write-up, section 5.7; own capture, 2026-12-13, Apple's viewer logged in; our
choice]

| Mode | What we know | What our client does |
|---|---|---|
| control | the number 1. A session seems to be in this state without any message: the server sets the field at ServerInit, and the authors' client sends none. That keys then work is our conclusion | sends it in step 8 |
| observe | the number 0. That a Mac then ignores our input is our reading of the name | keeps "view only" on our side: it sends no input. Nothing has to be trusted to the Mac |
| curtain: the Mac's screen hidden while we work | **no message for it is known.** The write-up says that the Mac itself chooses between its login window and a blank screen: it looks at the session that is running, and at a setting of its own about a blank screen. The display request does not carry the choice (read) | not offered |

[write-up, sections 5.7 and 7.1; inferred for what the first two rows say
about input; our choice for the last column]

Not known: whether the message may be sent again in mid-session, inside a
record, to change from control to observe; and whether a Mac asks its user
before either. (Q32, E22) [needs our own observation]

Stage A2 was to have a curtain only if it is cheap. With this source it is
not: it would need our own observation of a Mac that does it (Q38; question 6
of section 37). What a requested display of our own (section 18) leaves
visible on the Mac's real screen is a separate question, and open too (section
18.7). [inferred]

## 8. The key change

### 8.1 The message, and what we do with it

It arrives as a FramebufferUpdate with one rectangle that has no size:

| Offset | Size | Meaning | What we check | Source |
|---|---|---|---|---|
| 0 | 1 | type 0, FramebufferUpdate | 0 | (seen) [write-up, section 6.1; RFC 6143, section 7.6.1; own capture, 2026-12-13, Apple's viewer logged in] |
| 1 | 1 | padding | nothing | [RFC 6143, section 7.6.1] |
| 2 | 2 | number of rectangles | 1 | (seen) [write-up, section 6.1; own capture, 2026-12-13, Apple's viewer logged in] |
| 4 | 8 | x, y, width and height | nothing; seen as zeros | (seen) [write-up, section 6.1; own capture, 2026-12-13, Apple's viewer logged in; our choice] |
| 12 | 4 | encoding | 1103: `00 00 04 4f` | (seen) [write-up, section 6.1; own capture, 2026-12-13, Apple's viewer logged in] |
| 16 | 4 | a number, 1 for the first key change of a session. Its meaning is not established | nothing; logged | (seen, and gap) [write-up, section 6.2; own capture, 2026-12-13, Apple's viewer logged in] |
| 20 | 16 | the session key, encrypted | | (seen) [write-up, section 6.2] |
| 36 | 16 | the start block, encrypted | | (seen) [write-up, section 6.2] |

In all 52 bytes, and the Mac we recorded sent exactly so many, with the number
1, on both days. A status notice can come in front of it (section 3.3). [own
capture, 2026-12-13, Apple's viewer logged in; own capture, 2026-12-16,
Apple's viewer in a Standard session]

What we do with it, in this order (seen for the first key change) [write-up,
sections 6.2.1, 6.3 and 6.4.4; own observation, 2026-12-13, our first session,
where all three steps worked]:

1. Decrypt the two 16-byte fields, each on its own, with AES-128 in ECB mode
   under the login key. The results are the session key and the start block.
2. Make two AES-128 CBC contexts, one to decrypt what comes and one to encrypt
   what goes. Both begin with the same key and the same start block.
3. Start two record counters at 0.

**Nothing in this step can fail.** Any 16 bytes decrypt to some 16 bytes, so a
wrong login key goes unnoticed here. The write-up asks the client to close
when the key cannot be used, but there is no way to see that before the first
record arrives and its digest is wrong. A digest that is wrong on record 0
therefore means "the login key is wrong", and the log should say so. (stated)
[write-up, sections 6.2.1 and 12; inferred]

### 8.2 Whether the key changes again

In what was recorded it never does. In one traced session of Apple's viewer,
with a change of resolution in it, the record keys were set up once. The Mac's
program could send a second key change. (seen for once, read for the
possibility, gap for what happens) (Q10, E8) [write-up, sections 6.2.1 and
10.9] None came in our sessions either, the longest of which lasted about 90
seconds, nor in the 54 seconds of Apple's viewer that our relay read, in which
the host scale changed the size once. [own observation, 2026-12-13, our first
session; own capture, 2026-12-16, Apple's viewer in a Standard session]

If one comes, it would come inside a record, as the rectangle above.
[inferred] Five things about it are then uncertain:

| # | Question | What the write-up has | Source |
|---|---|---|---|
| 1 | Which key opens it | two statements that exclude each other: that each session key becomes the key for opening the next change; and that the Mac encrypts every change with one lasting context and replaces only the two record contexts, which would be the login key every time | (read) [write-up, section 6.2.1] |
| 2 | Whether the chaining starts anew from the new start block | yes, in both directions | (read) [write-up, section 6.2.1] |
| 3 | Whether the counters go on | yes, but not seen | (gap) [write-up, sections 6.3 and 6.4.4] |
| 4 | Which record of the Mac's is the first under the new key | "immediately" after building the message. Whether the record that carries it is still under the old key is not said | (read) [write-up, section 6.2.1] |
| 5 | What becomes of our records that are on their way when the Mac switches | nothing | [needs our own observation] |

What our client does with a second key change [our choice]: the first version
does not follow it. It closes as after a bad record (section 9.4), writes to
the log that a second key change came, with its number and the counters, and
connects again. To follow one, the client would have to keep the login key
and the session key for the whole session, where it now wipes each after its
last use, and to guess rows 2 to 5 for what it sends itself. A record of a
session in which one came (E8) would let both candidates of row 1 be tried
afterwards, with nothing guessed on the wire.

The sealed input message (section 14.1) is one more use of these keys: it is
encrypted once more, in ECB mode. Which of the two keys it takes is the same
question as row 1. Our client does not send it. (read) [write-up, section 8.2]

## 9. Records

**If one fact in this section is wrong, the client cannot read a single
record.** The authors have all of it twice: they decrypted every record of
their recording this way, and they read it in the Mac's program. (seen, and
read) [write-up, sections 6.4.2 to 6.4.5] A real Mac has confirmed it to us as
well. A program of ours read 60 records from it in one session, every one with
the right digest, with one unbroken chain and the counter running from 0. And
the Mac answered what we had sent it in a record of our own. Two later
sessions added 17 records without a wrong digest. The largest content was
32,768 bytes. All three sessions were short, and what we sent in them were a
few requests of 10 bytes each. [own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen] In the Standard session
of 2026-12-16 our relay opened all 309 records of the Mac's and all 11 of
Apple's viewer, each with the right digest, every chain unbroken. [own
capture, 2026-12-16, Apple's viewer in a Standard session]

### 9.1 Layout

On the wire:

| Offset | Size | Meaning | Source |
|---|---|---|---|
| 0 | 2 | c, the size of the encrypted part. Never 0, always a multiple of 16. These two bytes are not encrypted | (seen) [write-up, section 6.4.1] |
| 2 | c | the encrypted part | (seen) [write-up, section 6.4.1] |

Inside, after decryption:

| Offset | Size | Meaning | Source |
|---|---|---|---|
| 0 | 2 | b, the size of the content | (seen) [write-up, section 6.4.2] |
| 2 | b | the content: RFB and Apple messages | (seen) [write-up, sections 6.4.2 and 8.1] |
| 2 + b | f | filler, as little as makes the total a multiple of 16: from 0 to 15 bytes | (seen) [write-up, section 6.4.2] |
| c - 20 | 20 | the SHA-1 digest of: the record's counter as 4 bytes; then everything in front of this field | (seen, and read) [write-up, section 6.4.5] |

So c is b + 22 rounded up to the next multiple of 16, and f is what the
rounding added. [inferred]

| b | f | c |
|---|---|---|
| 1 | 9 | 32 |
| 4 | 6 | 32 |
| 8 | 2 | 32 |
| 10 | 0 | 32 |
| 11 | 15 | 48 |
| 65,498 | 0 | 65,520 |

The last row is the largest record the two length bytes can describe.
[inferred; scratch check, 2026-12-13, for the first four rows]

### 9.2 Cipher, chaining, counters

- AES-128 in CBC mode, without any padding of the cipher's own. (seen, and
  read) [write-up, sections 6.3 and 6.4]
- **The chaining never stops.** In each direction all records together are one
  CBC stream: the last encrypted block of a record is the start block of the
  next one. The start block of the key change is used once per direction.
  (seen) [write-up, section 6.4.3] In code: one `CCCryptorRef` per direction
  for the life of the session, made by `CCCryptorCreate` with no options, fed
  by `CCCryptorUpdate`, and never finished or reset. With whole blocks and no
  padding, finishing returns nothing. [Apple SDK header,
  CommonCrypto/CommonCryptor.h, lines 60 to 66, 375 to 431 and 529 to 551, iOS
  27.2 SDK; scratch check, 2026-12-13]
- `CCCryptorUpdate` does not work in place for CBC: the output needs a buffer
  of its own. [Apple SDK header, CommonCrypto/CommonCryptor.h, lines 383 to
  387, iOS 27.2 SDK]
- **Two counters**, one for what we send and one for what we receive, 32 bits,
  from 0, one up for every record. They are never sent; each side counts for
  itself. The clear messages before do not count. (seen, and read) [write-up,
  sections 6.4.4 and 6.4.5; inferred for the last sentence, from record 0
  being the first encrypted one]
- The digest is plain SHA-1, with no key in it. (read) [write-up, section
  6.4.5]

### 9.3 The order of work

**Sending** one message of b bytes:

1. Write b, the message, and f random bytes.
2. Digest our counter (4 bytes) and the bytes of step 1. Write the 20 bytes
   behind them.
3. Add one to our counter.
4. Encrypt the whole with the sending context.
5. Write c and the encrypted bytes, in one piece. Records leave in the order
   in which they were numbered and encrypted, so steps 2 to 5 belong to one
   queue.

**Receiving:**

1. Read 2 bytes: c. Refuse it unless it is a multiple of 16 from 32 to 65,520.
2. Read c bytes, and decrypt them with the receiving context.
3. Digest our receiving counter and all but the last 20 bytes. Compare with
   the last 20, looking at every byte whatever the first ones say. Add one to
   the counter.
4. Only then look at b. Refuse it if it is more than c - 22.
5. Hand on b bytes. The filler is not looked at.

The write-up only asks for a size that is not zero and a multiple of 16. 16
bytes cannot hold a length and a digest, so ours starts at 32. (seen for the
layout) [write-up, sections 6.4.1 to 6.4.5 and 13.6; our choice for the queue,
the smallest size, the order of steps 3 and 4 and the full comparison]

The write-up says the filler may be anything, and advises not to check it
because it is not protected. The second is a slip: the digest covers it. The
conclusion is right anyway. [write-up, sections 6.4.2, 6.4.5 and 13.6;
inferred]

### 9.4 A bad record

A size that step 1 refuses, a digest that does not match, or a b that is too
large ends the connection. There is no way back, because the chaining and the
counters depend on every record before. Nothing is sent to the Mac about the
reason: the write-up wants to give someone who tampers with records no way to
learn from our answers. The log on the phone says which of the three it was,
and the counter. (stated) [write-up, sections 6.4.1, 6.4.5, 12 and 13.6; our
choice for the log]

### 9.5 Records and messages

- Every message of ours is one record, and one record holds one message.
  (stated, as a rule for both directions) [write-up, section 6.4.6] Apple's
  viewer kept to it in all 11 of its records. [own capture, 2026-12-16,
  Apple's viewer in a Standard session]
- A small message from the Mac is one record too. A large one, such as a
  picture rectangle, can run over several records that follow each other;
  their contents are joined end to end. (stated) We have seen that twice, with
  updates of 67,877 and 90,490 bytes. Each came in three records, and no
  record had more than 32,768 bytes of content, so the Mac seems to cut there.
  [write-up, section 6.4.6; own observation, 2026-12-13, a whole screen;
  inferred for the number of records and for the cut, from the sums of section
  33.7] In the Standard session five updates ran over several records, three
  records each at most, cut at 32,768 bytes of content again; every other
  message of the Mac's, 296 of them, had a record to itself. [own capture,
  2026-12-16, Apple's viewer in a Standard session]
- For reading, the contents of the Mac's records are one stream of bytes, and
  the reader remembers where each record began (section 10.2). A message of
  unknown type that begins a record can then be skipped to the end of that
  record, which plain RFB cannot do (rfb.md, section 2.4). Section 10.3 has
  the rule for telling a skip from a message that goes on in the next record.
  [inferred; our choice]
- A message of ours can have at most 65,498 bytes. Whether the Mac puts a
  longer one together from several records is not said. Until that is seen, no
  message of ours is longer; the only one that could be is clipboard text
  (section 16.2). (Q34, E34) [inferred; our choice; needs our own observation]

### 9.6 What the records protect, in plain words

- Against listening: as well as AES-128 does, once the login key is known to
  nobody else. [inferred]
- Against changes: a digest without a key, hidden by the encryption. It is an
  old construction, weaker than what one would build today, and the write-up
  asks for no more trust in it than that. It is the Mac's choice and not ours.
  (stated) [write-up, section 13.4]
- Both directions start with the same key, the same start block and the same
  counter. So a record of ours, sent back to us by someone in the path, passes
  for a record of the Mac's as long as he sends back all of them from the
  first. Our program accepted its own record 0 that way. He learns nothing by
  it and cannot choose the content, but the reader must treat what it parses
  as hostile even after the digest was right. [inferred; scratch check,
  2026-12-13]
- High Performance hangs on the same protection: the keys of its video and
  sound travel inside records (section 20.5). (stated) [write-up, section
  13.7]
- The option text of the login speaks of ChaCha20-Poly1305. It does not
  protect the records. (read) [write-up, sections 4.2.4.8 and 13.4]

## 10. Messages inside the records

### 10.1 What makes a session a Standard one

High Performance is settled after the login and does not follow from the login
type. The picture moves to video only when both sides have exchanged a media
offer and its answer, and announcing the encoding 1010 does not do it by
itself (seen). So a session in which our client never lists 1010 and never
sends a media offer keeps its pictures in framebuffer updates. That is what
these notes call Standard, and the pictures of our six sessions came that
way. It is also what Apple's viewer did in the session our relay read: no
1010 on its list, no media offer, no display request, and every picture in a
framebuffer update. That its user had picked Standard was not written down;
by the list it can hardly have been anything else. [write-up, sections 1,
3.4, 10.1 and 10.2, for the first two sentences; inferred for the third; own
observation, 2026-12-13, our first session, own observation, 2026-12-13, a
whole screen and own observation, 2026-12-16, our automatic updates, for our
sessions; own capture, 2026-12-16, Apple's viewer in a Standard session;
inferred for the last sentence]

### 10.2 One stream, and records inside it

Between the encrypted records and the messages our client keeps one rule: the
bodies of the records, one after another, are one stream of bytes, and
messages are read from that stream. A picture that does not fit in one record
continues in the next ones, with nothing between the pieces (stated). A small
message has a record to itself, and one record never holds two messages
(stated). [write-up, section 6.4.6] Our sessions bear out both. In the first
every status notice had a record to itself, and so had the one update, with
1,312 bytes. In the other two the picture of the whole screen ran over three
records, and joined end to end their contents were one whole rectangle. [own
observation, 2026-12-13, our first session; own observation, 2026-12-13, a
whole screen] In the relay's reading of 301 messages of the Mac in records,
each message that began a record and fitted in it ended exactly where its
record ended, and each of the five that ran on ended exactly at the end of its
last record. [own capture, 2026-12-16, Apple's viewer in a Standard session]

The reader also keeps, for each record, where its body begins and ends in the
stream. It is needed in section 10.3, and it is a free check: after every
message that fits one record, the stream must stand at the end of that record.
If it does not, one of our layouts is wrong. That is written to the overlay
with the message's number, and is not by itself an error. [our choice]

### 10.3 What can be skipped, and what an unknown message means

The write-up asks a client to ignore a message type it does not know and to go
on. It does not say how. RFB has no length in front of a message, and our RFB
notes conclude that nothing unknown can be stepped over. In this protocol the
records give a way that plain RFB has not: a small message ends where its
record ends. [write-up, sections 3.2 and 12; rfb.md, section 2.4; write-up,
section 6.4.6; inferred]

Our rule for an unknown message type:

1. The type byte is the first byte of a record's body, and the body has at
   most 4,096 bytes: drop the rest of that body and go on with the next
   record. Write the number and the size to the overlay.
2. The same, with a longer body: this is probably the first piece of a large
   message, and nothing says where that ends. End the session (section 29.3).
3. The type byte stands anywhere else: the stream is out of step. End the
   session.
4. After 16 skipped messages in one session, end it.

What is left of the risk is a large unknown message whose first piece is
short: the next record then begins in the middle of it. Such bytes nearly
always break a limit of section 32 within one message, and that limit or rule
3 ends the session. [our choice; inferred]

**An unknown encoding inside an update** is harder, because the rectangles
after it cannot be found. The write-up again asks to skip the rectangle and
gives no way. Our rule: if the update began at the start of the record that
the unknown rectangle's header stands in, drop the rest of that record, treat
the update as ended, and ask for the whole screen again. Otherwise end the
session. A server may only use what the client listed, so neither case should
happen. [write-up, section 12; RFC 6143, section 7.6; our choice]

**Except for 1101, which our list now has.** Our client lists 1101 because it
brings the display layout (section 12.1), and nobody knows its layout: it has
never come, not to Apple's viewer and not in our own starts that listed it
(section 33.9). So a Mac that keeps to our list may send one, and it is the one
unknown rectangle that can come for a reason. Our client reads it by the rule
above, writes its header to the overlay, and counts it with the unasked 1011s
under the bound of section 32, row 41, so that it cannot loop.
If the rule ends the session, the way back of section 29.3 begins with a
session whose list has no 1101. A rectangle 1101 that is the last of its
update, in an update that began at the start of a record, and after which its
record ends, has dropped nothing, and costs one request for the whole screen.
[own capture, 2026-12-16, Apple's viewer in a Standard session; own
observation, 2026-12-16, our start; our choice]

**What each known thing needs to be skipped safely:**

| Thing | How its end is found |
|---|---|
| encoding 0, 1, 5, 16 | rfb.md, sections 7.2 to 7.7 |
| encoding 6 and 1011 | the 4-byte length at the start of the data; for 1011 seen in 272 rectangles |
| encodings 1000, 1001, 1002 | not known; probably like encoding 6 (section 12.5) |
| encodings 1010, 1105, 1107, 1109 | the 2-byte length at the start of the data, counted from the byte after it; seen for 1105, 1107 and 1109 |
| encoding 1110 | the same; seen once (section 10.6) |
| encoding 1100 | nothing: the rectangle has no data; seen once (section 13.3) |
| encoding 1103 | 36 bytes (section 8.1) |
| encoding 1104 | 8 bytes, then as many as the second number says (section 13.1); seen twice |
| message 20 | section 10.5 |
| message 28 | the Mac sends it only as an answer to a media offer, which a Standard client never makes. It ends with its record (section 20.7) |
| message 31 | 16 bytes, then as many as the last number says (section 16.4) |
| messages 0, 1, 2, 3 | rfb.md, section 6 |

[write-up, sections 6.2, 8.2.1, 8.3 to 8.9 and 10.3; inferred for "probably";
own capture, 2026-12-16, Apple's viewer in a Standard session, for "seen"]

### 10.4 What a Mac sends, at a glance

| What | When | Section |
|---|---|---|
| messages 0 to 3 | as in plain RFB; types 1 and 2 are not mentioned for a Mac | rfb.md, section 6 |
| status notice | when nothing else is sent, about every 2.1 seconds; once also in the clear, before the key change (section 3.3) | 10.5 |
| pasteboard data | when the clipboard is shared | 16.4 |
| media answer | only after a media offer | 20.7 |
| key change | at the start; later, perhaps | 8 |
| display layout, extra keysyms, host input source, host model | at the start, unasked, as the Mac's first four records, in this order; the first three again after the second SetEncodings of Apple's viewer; the layout after a host scale and after every change of the Mac's session. On the Mac we know the layout comes only to a list that has 1101 (section 3.4); to one without it, DesktopSize in its place, if listed | 17.1, 14.3, 14.4, 10.6 |
| cursor shape and pointer place | after the automatic updates message, behind the first picture; later whenever the pointer changes | 13 |
| pictures | after the first request; then by themselves wherever the screen changes | 11, 12 |
| media announcement | only if listed | 20.1 |

[write-up, sections 8.2.1, 8.13 and 9.1; own capture, 2026-12-16, Apple's
viewer in a Standard session, for the order, the repetition and the pictures;
own observation, 2026-12-16, our start, for 1101; inferred for "later" of the
cursor and the input source]

### 10.5 The status notice (message 20)

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 1 | type, 20 | |
| 1 | 1 | unused | ignores it |
| 2 | 2 | number of bytes that follow this field; 4 in every form known | reads exactly that many, whatever the number is |
| 4 | 2 | 1 in every form known | ignores it |
| 6 | 2 | which notice | table below |

The layout is stated, and one notice was seen in it. [write-up, section 8.2.1]
We have seen the same one, 20 times, each time as the 8 bytes `14 00 00 04 00
01 00 04`. [own capture, 2026-12-13, Apple's viewer logged in; own capture,
2026-12-16, Apple's viewer in a Standard session]

| Notice | Meaning | Basis | What our client does |
|---|---|---|---|
| 2 | the Mac's clipboard changed | stated | section 16.3 |
| 4 | most likely the sign of life on the Mac we know (Q39): in the Standard session it came about every 2.1 seconds whenever nothing else had been sent since the last one, and 19 times in 54 seconds; once in the clear before the key change (section 3.3) | seen by us; the meaning is our inference | notes the time, as for 12 |
| 11 | another user session is now in front (login, user switch) | stated | expects a display layout; if none comes within 2 seconds, arms again (section 11.3) |
| 12 | a sign of life, about every 2.1 seconds | stated; never seen by us | notes the time. A connection that has sent these and then sends nothing at all for 10 seconds is shown as stalled in the overlay. It is not closed for it |
| any other | not known: the write-up says the list is incomplete | gap | ignores it, counts it |

[write-up, section 8.2.1; own capture, 2026-12-16, Apple's viewer in a
Standard session; inferred for the meaning of 4; our choice for the last
column]

The times of the 19 notices fit one rule: the Mac has a clock of about 2.1
seconds, and at each tick it sends a notice 4 only if it has sent nothing else
since the tick before. The ticks at which it sent none were exactly those that
followed a burst of pictures. The write-up gives the same period to its
notice 12, so this is the same sign of life with another number, or the
write-up has the number wrong (section 31, row 49). [own capture, 2026-12-16,
Apple's viewer in a Standard session; write-up, section 8.2.1; inferred]

Whether the Mac sends these notices at all depends on what the viewer
description announces: section 7.2. [write-up, sections 5.5 and 8.2.1] Our own
session had the description of section 7.2. In about 90 seconds 59 notices
came, one before the picture and 58 after it. So they came every one to two
seconds, a little more often than the write-up says. In the two later sessions
it was 6 in about 14 seconds and 5 in about 12, so one about every two. The
numbers in them were not written down in any of the three, nor in our three
sessions of 2026-12-16, which had 4 to 9 in 20 seconds while pictures moved.
[own observation, 2026-12-13, our first session; own observation, 2026-12-13,
a whole screen; own observation, 2026-12-16, our automatic updates]

On a still screen these notices are all that comes, and so they are the only
sign that the Mac is still there. Every one we have read was the notice 4,
and the write-up calls a different number the sign of life, so our client
takes every status notice in a record as a sign of life, and treats row 12 of
the table as the rule for all of them. [own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16,
Apple's viewer in a Standard session; our choice]

### 10.6 The host model (encoding 1110)

What kind of Mac it is, as text, so that a viewer can draw a picture of it.
Our client needs none of it except the model's name for the overlay, and the
exact length. [write-up, section 8.7; our choice]

| Offset | Size | Meaning | Seen |
|---|---|---|---|
| 0 | 2 | number of bytes after this field | 45 |
| 2 | 2 | 2 | 2 |
| 4 | 4 | version, 1. Its lowest bit says that the Mac supports a kind of dragging between the two machines | 1 |
| 8 | 4 | a colour, 0 in practice | 0 |
| 12 | 2 | length of the first text, its closing zero counted | 15 |
| 14 | 2 | length of the second | 8 |
| 16 | 2 | length of the third | 2 |
| 18 | | the model's name, of the form letters, number, comma, number; or "unknown" | a name of that form, 14 characters and the zero |
| | | the second and the third text: by the write-up the names of two colours | `unknown` and `2`, each with its zero |
| | 4 | a number, by the write-up for a third colour | 2 |

(read in two programs of Apple's that agree) [write-up, section 8.7] The last
column is the one rectangle 1110 we have, which came as the Mac's record 3 at
the start of the Standard session; it did not come again when the other three
of the burst did. [own capture, 2026-12-16, Apple's viewer in a Standard
session]

**The length counts everything after it, the last number included.** The
write-up left open whether the closing 4-byte number is inside the length: 45
is 2 + 4 + 4 + 2 + 2 + 2, the three texts of 15, 8 and 2, and the 4 of the
last number. So our reader goes by the length field, as for 1105, 1107 and
1109, and checks that 22 plus the three text lengths is 2 more than it. When
that check fails, the rectangle is still skipped by its length and its content
is dropped. [own capture, 2026-12-16, Apple's viewer in a Standard session;
write-up, section 8.7; our choice]

The server never writes more than 4,999 bytes of text here (read). [write-up,
section 8.7]

### 10.7 Numbers we know little or nothing about

1106 and 1108 lie between Apple's other numbers, and the write-up does not
mention them. 1100 and 1101 are on the list that Apple's viewer sends (section
12.1); the community specification gives them to Apple and says no more, and
the write-up does not mention them. 1100 has since been seen once, as a
rectangle without data whose header seems to carry the pointer's place
(section 13.3). 1101 has never come, also not to our own program when it
listed it; but listing it is what makes the Mac send the display layout
(section 3.4). Our client lists 1100 and 1101, and neither 1106 nor 1108. The
bits 21, 30, 32, 35 and 81 of the viewer description may stand for five more
messages (section 7.2). Our client sends these bits as Apple's viewer does,
and no such message came in our twenty sessions or in the session of Apple's
viewer. [community RFB specification, "Encodings"; own
capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13,
our first session; own observation, 2026-12-13, a whole screen; own capture,
2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates; own observation, 2026-12-16, our start;
inferred; our choice]

## 11. Asking for pictures

### 11.1 Requests

FramebufferUpdateRequest is RFB's own message, unchanged. The area is counted
in pixels of the framebuffer, which is the second of the two sizes in a
display layout (section 17.1). [write-up, section 8.1; rfb.md, section 5.3;
inferred from write-up, sections 8.4 and 10.9, for which of the two sizes]

A rectangle that answers a request can be larger than the area that was asked
for: for 16 by 16 pixels a Mac sent 18 by 18 (section 3.5). So the reader
takes every rectangle by its own header and the framebuffer as the only bound,
and a test that asks for an area looks for it inside what came. [own
observation, 2026-12-13, our first session; our choice]

A request for the whole screen, in the size that ServerInit gave, was answered
with one update of one rectangle of exactly that size. Its last byte was in
after about 0.7 seconds. A request for changes that went out behind it had no
answer, because nothing moved on that screen. (section 33.7) [own observation,
2026-12-13, a whole screen]

### 11.2 Automatic updates (message 9)

| Offset | Size | Meaning | What our client sends |
|---|---|---|---|
| 0 | 1 | type, 9 | `09` |
| 1 | 1 | unused | 0 |
| 2 | 2 | always 1 so far. The write-up calls it a version in its table and, from the server's code, a switch for incremental updates. Nobody says what 0 does | 1 |
| 4 | 4 | which display: 0 for the first one; `ffffffff` stands for all of them, or the main one | 0, as Apple's viewer sent it in a Standard session; the write-up has `ffffffff` from both clients it watched |
| 8 | 2 | x of the area | 0 |
| 10 | 2 | y | 0 |
| 12 | 2 | width | the framebuffer's width |
| 14 | 2 | height | the framebuffer's height |

Read, seen and done. [write-up, section 8.11; our choice for the last column]

Apple's viewer sent `09 00 00 01 00 00 00 00 00 00 00 00 05 a0 03 84` in the
Standard session: the display 0 and the area 0, 0, 1440 by 900, which was
then both the logical size and the size in pixels. Our own program sent the
same form, with the size of the newest layout or DesktopSize, and was sent
changes. The display 0 and the `ffffffff` of the write-up may each belong to
their kind of session, like the place of SetEncodings (section 31, row 48);
both watched clients there had asked for a display of their own. [own
capture, 2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates; write-up, section 8.11; inferred]

Apple's viewer gives the area in the logical size and the authors' client in
pixels, and the Mac takes either (seen, done). [write-up, section 8.11]

After it the Mac sends updates by itself, and the client should stop asking
(stated). The same message is what keeps cursor shapes coming (section 13.4).
[write-up, sections 8.3 and 8.11] **That is what we saw.** Apple's viewer sent
two requests in all, and the Mac sent 284 updates in 50 seconds, each with one
rectangle where the screen had changed, in bursts whenever something moved; two
updates in a row were a median 8 thousandths of a second apart. Our own program
sent one request, or two where a DesktopSize came first, and was sent 53 to 193
updates in 20 seconds, in ZRLE or the zlib picture, with small rectangles where
little changed, such as 44 by 48 and 48 by 26 pixels. In the four starts of
section 33.9 whose tiles were counted, on a screen most of which changed all
the time, every ZRLE rectangle had the tiles of a whole picture. In the starts
that ran for 6 or 8 seconds, 5 or 6 more updates with a picture came at the full size
and 16 to 18 at the half size, read by a slow program. [own capture, 2026-12-16, Apple's viewer in a
Standard session; own observation, 2026-12-16, our automatic updates; own
observation, 2026-12-16, our start]

**What is not known about it.** How it is switched off; whether the Mac slows
down for a client that reads slowly, other than by TCP filling up; and
whether changes come for a client that sends only requests and never this
message, as the first picture does (section 33.7). (Q27, E12) [own
observation, 2026-12-13, a whole screen, for the first picture; needs our own
observation]

### 11.3 Arming again after every display layout

The automatic updates stop when the Mac's session changes hands: at a login,
at a lock, at a switch of users. The sign of it on the wire is a display
layout (section 17.1), which comes even when no size has changed. A client
that does nothing then sees the cursor shape stay as it was for the rest of
the session. Apple's viewer answers **every** display layout with the
automatic updates message and a request for the whole screen that is not
incremental, and the authors' client had the frozen cursor without this and
lost it with it (seen, done). [write-up, sections 8.3, 8.4 and 8.11]

In the Standard session Apple's viewer did not answer the first layout this
way: it answered it with its display choice, pixel format and host scale.
After the layout that answered the host scale, and the burst that answered its
second SetEncodings, it sent the request and the automatic updates message,
and 16 thousandths of a second later both again. The same holds for
DesktopSize: in our own sessions a request sent before the DesktopSize that
answered the host scale brought nothing, and only the request and the message
sent after it brought pictures (section 17.3). [own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-16, our
automatic updates]

Once our client has armed the first time (section 3.1, step 17), it arms again
after every display layout and every DesktopSize: the request first and the
automatic updates message behind it, the order in which Apple's viewer and our
own program did it. Every DesktopSize counts, also one that names the size the
framebuffer has already: it can mark a change of the Mac's session as a layout
does. [our choice]

**A brake.** Our RFB notes have a case in which answering a size rectangle
with such a request loops without end, because the server answers the request
with the same rectangle. The write-up reports no loop here. Our client still
holds to this: three display layouts in a row that repeat the same content,
with no picture between them, are answered at once; after that the answer
waits for a picture, or for one second after the last answer. And never more
than four answers in one second: a fifth waits until the second has passed.
An answer that waits is never dropped, and several that wait are one, in the
newest size. A request sent before a new size is void (section 17.3), so the
last layout of a burst must still be answered, or the pictures stop for good.
(Q28, E16) [rfb.md, section 11.1; own observation, 2026-12-16, our automatic
updates; our choice]

**When an answer brings nothing.** Once a picture has come, a request for the
whole screen is always answered with one, so 10 seconds without a picture
after an answer mean that it was lost or void. Our client then sends it once
more, and after 10 seconds more without a picture takes the way back of
section 29.3. Answers sent in between do not start the count again, so a Mac
that answers every request with a new layout cannot hold it off. Before the
first picture, row 81 of section 32 holds. [RFC 6143, section 7.5.3; our
choice]

### 11.4 Two ways to run, and which we take

| | Automatic updates | Requests only |
|---|---|---|
| Known to work on a Mac | yes: in a Standard session of Apple's viewer and in three of ours, changes came by themselves (section 33.8) | in plain RFB, yes; in an encrypted session the first picture came, and a request for changes has not yet been tried on a picture that moves (section 33.7) |
| Round trips | none per update | one per update, less when asked early (rfb.md, section 13.3) |
| What holds the Mac back when the phone is slow | only that we stop reading, so that TCP fills | the client asks when it is ready |

[write-up, section 8.11; field note of the first app, 2026-07-24, for plain
RFB; own observation, 2026-12-13, a whole screen; own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-16, our
automatic updates; inferred]

The first version uses automatic updates, as both watched clients and Apple's
viewer in a Standard session do, with the
reading limits of rfb.md, section 19, rows 24 and 25, to hold the Mac back. It
keeps the requests-only way in the code behind one switch, because it is the
one that bounds the delay on a slow link, and measures both. [our choice]

## 12. The pictures

### 12.1 What Apple's viewer lists, and what we list

The write-up has a table of what a viewer lists at each of its quality
settings, and says that this link was seen on the wire. It does not say
outright whose viewer it means. We take it for Apple's: the last row is what
Apple's viewer was seen to list in the recorded session. Best first:

| Its setting | What it lists, by number |
|---|---|
| full | 6, 1 |
| low | 1000, 6, 16 |
| medium | 1001, 6, 16 |
| high | 1011, 1002, 6, 16 |
| high, and ready for video | 1010, 1011, 1002, 6, 16 |

[write-up, sections 8.9.2 and 10.2 and appendix B; inferred for whose it is]

Three things follow, if that is right. A Mac is used to viewers that list
nothing but zlib pictures and CopyRect, so that list is safe to start with.
ZRLE is in four of five lists, so a Mac probably sends it. And Tight and
Hextile are in none. [inferred]

**One whole list of Apple's viewer**, from our recording, in its order: 1011,
1002, 6, 16, -239, 1104, 1100, -223, 1101, 1105, 1107, 1109 and 1110. It
begins with the row "high" of the table, which bears out that the table is
about Apple's viewer. There is no 1010 in it, so this viewer does not seem to
have asked for video. Of the numbers that are not pictures it has RFB's own
cursor shape and change of size (-239 and -223), the five of section 2.2 from
1104 to 1110, and the unknown 1100 and 1101. It does not list 1103, 0 or 1,
and got its key change all the same. [own capture, 2026-12-13, Apple's viewer
logged in; inferred for the second and the third sentence] The same viewer
sent the same 13 numbers in the same order in the Standard session of
2026-12-16, twice. [own capture, 2026-12-16, Apple's viewer in a Standard
session]

That a viewer lists a number does not show that the Mac ever uses it. The
write-up says of no plain RFB encoding that it was seen in an update, and of
the zlib picture only that its data may run over several records. [write-up,
sections 6.4.6, 8.9.2 and 8.9.3] What the Mac chose from the lists we know:

| List | Pictures | Cursor | Size | Source |
|---|---|---|---|---|
| Apple's 13 numbers, 1011 first | 1011 only: 272 rectangles, no 1002, 6, 16 or Raw | 1104, although -239 stands before it | 1105, although -223 stands before it; and once 1100 | [own capture, 2026-12-16, Apple's viewer in a Standard session] |
| 16, 1, 0, -239, -223 | 16, also when the picture moved | -239, after the automatic updates message | -223, in answer to the host scale | [own observation, 2026-12-13, a whole screen; own observation, 2026-12-16, our automatic updates] |
| 6, 1, 0, -239, -223 | 6, also when the picture moved | -239 | -223 | [own observation, 2026-12-16, our automatic updates] |
| 6, 1, 0 | 6 | none | none | [own observation, 2026-12-13, a whole screen] |
| 0, 1103, 1105 | 0 | none | none: no layout came | [own observation, 2026-12-13, our first session] |
| 16, 6, 1, 0, 1104, 1100, 1105, 1109, 1107, 1110, -239, -223: our list without 1101 | 16, also when the picture moved, at depth 24 and at depth 32 | 1104, although -239 is listed too | -223, at the start and in answer to the host scale; no layout | [own observation, 2026-12-16, our start] |
| the same with 1105 put first | 16 | 1104 | -223; no layout | [own observation, 2026-12-16, our start] |
| the same with 1011 or with 1002 added at the end | no picture was asked for | not asked for | -223 in the first second; no layout | [own observation, 2026-12-16, our start] |
| the same without -223, with -239 and without it | no picture of at least half the old size within 10 seconds after a host scale of 0.5; whether smaller ones came was not written down | 1104 | none at all, also after the host scale | [own observation, 2026-12-16, our start] |
| our list of 13: the twelve with 1101 at the end | 16 | 1104 | 1105, at the start, after the second SetEncodings and after the host scale; no -223 | [own observation, 2026-12-16, our start] |
| Apple's 13 numbers, sent by our program | no picture was asked for | not asked for | 1105 in the first second | [own observation, 2026-12-16, our start] |

So for pictures a Mac takes the first number in the list that it can send. For
the cursor it took Apple's number over RFB's, wherever they stood in the list,
and RFB's where Apple's was not listed. For the size it is not the place in
the list that decides but 1101: with 1101 listed it sent the layout (1105) and
no DesktopSize; without it, DesktopSize, even with 1105 listed first; with
neither 1101 nor -223 listed, nothing. By the RFC a client has to list a
number to be sent it, and so far the Mac kept to that. All of it is one Mac.
(Q26, E11, E37) [RFC 6143, section 7.5.2; own observation, 2026-12-16, our
start; inferred from the table]

Our list for the first version:

| Position | Number | Why |
|---|---|---|
| 1 | 16 | ZRLE: no loss. On the one still screen we have compared it was a quarter smaller than 6 (67,861 bytes against 90,474) and took about as long; a moving picture came in it in one stream (section 12.4) |
| 2 | 6 | zlib picture: no loss, in every list of Apple's |
| 3 | 1 | CopyRect |
| 4 | 0 | Raw, allowed in any case |
| 5 | 1104 | Apple's cursor shape, which the Mac prefers |
| 6 | 1100 | the pointer's place (section 13.3) |
| 7 | 1105 | display layout |
| 8 | 1109 | host input source |
| 9 | 1107 | extra keysyms |
| 10 | 1110 | host model |
| 11 | -239 | RFB's cursor shape, for a Mac that does not send 1104 |
| 12 | -223 | RFB's DesktopSize, for a Mac that does not send 1105. The Mac we know sent only one of the two for each change, and a list with neither 1101 nor -223 was told no size at all |
| 13 | 1101 | not for itself: its layout is not known, and none has ever come. With it on the list the Mac we know sends the display layout; without it, never (section 3.4). Section 10.3 says what our client does if a rectangle 1101 comes |

[our choice; own capture, 2026-12-16, Apple's viewer in a Standard session,
own observation, 2026-12-16, our automatic updates and own observation,
2026-12-16, our start, for the reasons]

It is Apple's list with CopyRect and Raw in place of 1011 and 1002, and the
rest in another order; 1101 stands last, where it was tried. The first twelve
numbers alone were sent to a Mac in four whole starts, and all thirteen in two
(section 33.9). 1000, 1001, 1002 and 1011 are left out until their layout has been observed
(sections 12.5 and 12.6), and 1010 because it belongs to High Performance
(section 20.1). The number of readers is larger than the list: everything in
section 10.3 is read correctly if it comes unasked. The price of leaving out
1011 is size on the wire: section 12.8. [own capture, 2026-12-16, Apple's
viewer in a Standard session; own observation, 2026-12-16, our start; our
choice]

### 12.2 Pixel format and colour

The write-up says of SetPixelFormat only that it is one of the standard
messages and works as usual. It says nothing about the format that ServerInit
announces on a Mac, nothing about 16-bit or 8-bit formats, and nothing about
whether Apple's own encodings follow the format the client has set. [write-up,
sections 5.3 and 8.1]

**The Mac we recorded announces our own 32-bit format**, all 16 bytes of it
(section 7.1). None of our sessions sent SetPixelFormat, and the Raw rectangle
that came had 4 bytes a pixel. Whether red was red in it nobody looked. The
whole screens that came as ZRLE and as the zlib picture were decompressed and
not decoded, so they say nothing about the format. [own capture, 2026-12-13,
Apple's viewer logged in; own observation, 2026-12-13, our first session; own
observation, 2026-12-13, a whole screen; rfb.md, section 4.4]

**Apple's viewer sends another 32-bit format.** In the Standard session it
sent SetPixelFormat three times, each time `20 20 00 01 00 ff 00 ff 00 ff 10
08 00 00 00 00`: 32 bits a pixel, true colour, the colours at 16, 8 and 0, the
least significant byte first, as in ours, but with a depth of 32 where
ServerInit and our format have 24. The display layout names the same format
with the depth 32 for each display (section 17.1). Our own program sent
Apple's form too, in its three sessions with ZRLE and the zlib picture, and
the data was whole; no pixel was decoded there. Our starts of section 33.9
sent both forms, Apple's and ours, and decoded what came in ZRLE. [own
capture, 2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates; own observation, 2026-12-16, our start]

The depth matters for ZRLE. By the RFC its compact pixel has 3 bytes only
when the depth is 24 or less; with a depth of 32 it has all 4. So a Mac that
follows the RFC sends ZRLE's pixels in 3 bytes to a client with our format and
in 4 to one with Apple's. For the zlib picture and for Raw the depth changes
nothing: a pixel has 4 bytes either way. [RFC 6143, section 7.7.5; rfb.md,
section 7.5; inferred]

**The Mac sends 3 bytes at both depths.** Our starts of section 33.9 read 87
ZRLE rectangles, 59 at a depth of 24 and 28 at a depth of 32. Each ended exactly
at its last byte when read with a compact pixel of 3 bytes; every tile that
was counted was a raw tile, and with raw tiles only one of the two sizes can
end there. The reading program had been checked on 90 pictures of its own,
made with both sizes: none was read wrong, and none could be read whole with
the other size. So at a depth of 32 this Mac departs from the RFC (section 31,
row 53): a client that sets Apple's depth of 32 and works out 4 bytes from it,
as the RFC says, fails at the first tile. At our depth of 24 the RFC and the
Mac agree. That rests on one Mac with macOS 27.3. (Q59) [own observation,
2026-12-16, our start; RFC 6143, section 7.7.5; inferred]

Our client sends the 32-bit format of rfb.md, section 4.4, once, and reads the
zlib picture, ZRLE and Raw in it. It is the format ServerInit announces, so it
asks the Mac for no change, and it is the one PlusRFB's ZRLE reader is tested
with. It is also the one depth at which the RFC and the Mac we know agree on
ZRLE's compact pixel (above). The write-up calls the zlib picture a plain
pass-through of 32-bit pixels (read), which fits. The cursor shape has a
layout of its own, whatever the format (section 13.2). [write-up, section
8.9.3; own observation, 2026-12-16, our start; our choice]

**The Mac follows SetPixelFormat inside records.** After each of four starts
our program asked for the same screen three times: in ZRLE, as Raw in the same
format, and as Raw with the shifts of red and blue exchanged. The screen went
on changing between them, so only part of the pixels could agree. Of the
pixels whose red and blue differ, nearly all of each picture, Raw in the same
format agreed with ZRLE on 18.5 to 38.9 percent and on none with the two
exchanged; the exchanged Raw agreed on none as it came and on 8.1 to 20.1
percent with the two exchanged back. So the Mac moved the two bytes when the
format moved them, in the middle of a session, and ZRLE in our format had them
where Raw in that format had them. [own observation, 2026-12-16, our start;
inferred]

What this does not show: which byte holds red, since nobody looked at a
picture; that a Mac that moves the bytes as the format moves them puts each
colour where the format says is the plain reading. Nor ZRLE after a change of
format, the zlib picture's pixels, which were not decoded, or another Mac. On
the Mac we know our format asks for what is there already, so the question of
a Mac that announces another format and does not follow ours does not arise
there. One red area on the Mac's screen, looked at, settles what is left.
(Q59, E11) [own observation, 2026-12-16, our start; inferred; needs our own
observation]

**Colour space.** No source says which colour space the values are in. If they
are in the space of the Mac's own screen and that is not sRGB, colours come
out a little wrong when the numbers are taken for sRGB. The first version
shows them as they come, as PlusRFB does. (Q37, E26) [needs our own
observation; our choice]

### 12.3 The zlib picture (encoding 6)

| Offset in the rectangle's data | Size | Meaning | What our client checks |
|---|---|---|---|
| 0 | 4 | number of compressed bytes, n | at most 8 times the number of pixels, plus 1,024 |
| 4 | n | zlib data that decompresses to what a Raw rectangle of this size holds: width times height pixels of 4 bytes, rows from the top | the output is exactly width times height times 4 bytes |

(read, for what a Mac does) [community RFB specification, "zlib Encoding", for
the layout; write-up, sections 8.9.1 and 8.9.3, for a Mac using the same
number with 32-bit pixels; our choice for the limits]

A Mac has sent us one such rectangle, for a whole screen of 2880 by 1800: the
length field, and behind it zlib data that decompressed without an error.
Whether the output had the length of the second row was not checked. (section
33.7) [own observation, 2026-12-13, a whole screen] In a later session with 6
first in the list, the changes of a moving picture came as zlib pictures too,
193 updates in 20 seconds, and all of them decompressed in one stream (section
12.4); there too what came out of each was not compared with the size of its
rectangle. [own observation, 2026-12-16, our automatic updates] rfb.md, section
7.9, has the encoding as plain RFB knows it, with the steps, limits and test
vectors that a decoder of it follows. [rfb.md, section 7.9]

Write the output straight into the surface, row by row, as a Raw rectangle is
(rfb.md, section 7.2). The compressed bytes can run over several records, so
they are taken from the stream in pieces and never collected first. [write-up,
sections 6.4.6 and 8.9.3; rfb.md, sections 7.2 and 7.7]

### 12.4 The compression streams

This was the fact most likely to break a decoder, and the sources do not
settle it. For ZRLE and the zlib picture our own sessions have now settled it:
one stream for the whole session (Q23). [inferred; own observation,
2026-12-16, our automatic updates]

| Encoding | What is said | Source |
|---|---|---|
| 6, in general | one stream for the whole connection, so rectangles must be decompressed in order | [community RFB specification, "zlib Encoding"] |
| 16 | one stream for the whole connection | [rfb.md, section 7.7] |
| 6, 1000, 1001, 1002 on a Mac | the four share their compression step and differ in what is done to the pixels before it and in the compression level. Whether they share one stream, and whether it lives across rectangles, is not said | [write-up, section 8.9.3] |
| 1104 | each new shape carries zlib data closed by a flush. Whether each one is a new stream is not said | [write-up, section 8.3] |
| message 31 | the same; an empty clipboard is seven bytes of it | [write-up, section 8.2.1] |

For message 31 the seven bytes settle it: a new zlib stream that is flushed
with nothing in it is exactly seven bytes long, two for the stream's header
and five for the flush, and a stream that goes on has no header. So each
pasteboard message begins a stream of its own. [scratch check, 2026-12-13, the
zlib 1.2.12 of macOS 27.2.1; inferred]

**For the cursor shape and the pasteboard our decoder does not need to know.**
The first two bytes tell. A new decompressor accepts only 66 of the 65,536
values two bytes can have as the beginning of a stream, all with a first byte
that ends in the hexadecimal digit 8. In 6,000 test streams, with every
compression level, several window sizes and all strategies, none of the 66,000
pieces that continued a stream began with such a value, and every piece that
began a stream did. [scratch check, 2026-12-13, the zlib 1.2.12 of macOS
27.2.1]

So for each shape of the cursor (1104) and each pasteboard message (31):

1. Give its first two bytes to a new decompressor. If it accepts them, this
   piece begins a stream: use the new decompressor and throw the old one away.
2. If it refuses them, the piece continues the stream that this encoding or
   message had before. Give the whole piece to that decompressor.
3. If there was none before, the data is damaged: end the session. The same
   for a piece of fewer than two bytes, unless the rectangle has no pixels.

The overlay counts how many shapes of the cursor began a stream: the first
session in which the pointer changes its shape several times answers the
question for 1104 (Q23, E14). [our choice]

**The zlib picture (6) and ZRLE (16) do not follow these steps.** Each has one
stream for the whole session and a decompressor of its own, as rfb.md,
sections 7.9 and 7.7, have it, and their decoder is PlusRFB's. There a stream
that ends and a piece that the decompressor refuses each end the session, and
no piece is taken as the start of a new stream. Our two sessions with a whole
screen had one rectangle each, and so one piece, which began its stream as it
has to; the sessions of 2026-12-16 below bear the rule out. [rfb.md, sections
7.7 and 7.9; own observation, 2026-12-13, a whole screen; our choice]

1000 to 1002 would each have a decompressor of their own too, if they were
ever listed. Whether they share one stream with 6, as their shared
compression step in the table above could mean, is open (Q23). [write-up,
section 8.9.3; our choice; needs our own observation]

**It has been answered for 16 and 6.** In our three sessions of 2026-12-16
every rectangle of ZRLE, and every one of the zlib picture, decompressed in
one zlib stream that lasted the whole session, the first rectangle beginning
it, as the RFC has it for ZRLE and the community specification for the zlib
picture. For the cursor shape only one shape with data came, and it began a
stream of its own, as the rule above found by its first two bytes; whether the
next one goes on in that stream is still open. [own observation, 2026-12-16,
our automatic updates; own capture, 2026-12-16, Apple's viewer in a Standard
session; RFC 6143, section 7.7.6; community RFB specification, "zlib
Encoding"]

### 12.5 The three reduced pictures (encodings 1000, 1001, 1002)

What the write-up has, all of it read from the encoder and none of it seen:

| Number | What is done to the pixels | Compression level |
|---|---|---|
| 1000 | 4 bits a pixel, 16 colours, worked out for groups of 8 pixels | 9 |
| 1001 | brightness and two colour differences (the kind called YCoCg), dithered. One place says 8 bits a pixel, another says two pixels to a byte | 6 |
| 1002 | 16 bits a pixel, 5 for red, 6 for green, 5 for blue | 1 |

[write-up, sections 8.9.1 and 8.9.3]

What it does not have: the layout of the data in front of and inside the
compressed part, the order of bytes in a 16-bit pixel, how the 16 colours are
given, what a group of 8 pixels is, and the arithmetic of the dithered form.
For 1002 it says itself that everything after the pixel reduction is a gap.
[write-up, section 8.9.3 and its closing list of gaps]

**So none of the three can be written from these notes.** 1002 is worth one
experiment, because it is probably simple: if it is laid out like the zlib
picture, its data decompresses to exactly width times height times 2 bytes,
and one picture with a pure red, a pure green and a pure blue area shows the
byte order. It would halve the data before compression, which is what a phone
on a slow link wants. 1000 and 1001 lose quality and wait. (Q24, E24)
[inferred; needs our own observation]

### 12.6 The adaptive tiles (encoding 1011)

**Standing.** This is the encoding stage A2 was meant to have. The recorded
session had no rectangle of it: everything here was read from the encoder's
machine code, and the write-up says itself that the link between the bits on
the wire and the commands is missing. **A decoder cannot be written from what
follows.** It is written down in full because it shortens the work of finding
the rest with captures of our own. [write-up, section 8.9.4; inferred]

What it is: the rectangle is cut into tiles, and each tile says how it is to
be filled. Flat areas and text cost a few bits, areas like photographs go
through a cosine transform, and unchanged or repeated tiles cost next to
nothing. It comes over the same connection as every other rectangle and has
nothing to do with the video of High Performance. [write-up, section 8.9.4;
inferred for what each kind of area costs]

**The rectangle's data:**

| Offset | Size | Meaning |
|---|---|---|
| 0 | 4 | number of bytes that follow. That it does not count itself is our reading: the offsets below only fit that way |
| 4 | 1 | kind: 0 a partial picture, 1 a full picture, 2 the two tables for the transform |
| 5 | 1 | full picture: the tile's width. Partial picture: a parameter of the transform, meaning not given |
| 6 | 1 | full picture: the tile's height. Partial picture: a second such parameter |
| 7 | 3 | where the second stream begins, as a 3-byte number counted from offset 4 |
| 10 | | the first stream, then the second one |

[write-up, section 8.9.4; inferred for the base of the offsets: the first
stream is said to begin 6 bytes into the body, and it does so only if the body
begins after the 4-byte length]

**Tiles.** The grid starts at the rectangle's top-left corner and goes row by
row; a last column or row that does not fill a tile still counts as one. A
tile is 8 by 8 in a partial picture. In a full picture it has the size from
the header, or 16 by 16 when the header's value is below 8. [write-up, section
8.9.4]

**Kind 2** holds 64 bytes for brightness and then 64 for colour, the divisors
of the transform, and no tiles. It has to come before the first tile that uses
the transform. Not given: at which offset the 128 bytes begin, whether the
fields at offsets 5 to 9 are there, the order of the 64 values, and how long
the tables stay valid. [write-up, section 8.9.4]

**The commands:**

| The write-up's number | What the tile is | What it needs besides |
|---|---|---|
| 0 | left as it is | nothing |
| 1 | the same as the one before it | nothing |
| 2 | the same as the one above it | nothing |
| 3 | two colours | a mask of 8 bytes and two colours |
| 4 | one colour | one colour |
| 5 | transformed | coefficients, coding not described |
| 6 | one from a store of earlier tiles | a 2-byte number, high byte first |
| 7 | the next one from that store | nothing: the last number plus one |

[write-up, section 8.9.4; our reading of the names for "left as it is",
"before it" and "above it"]

These numbers are three bits' worth, and the text lists them as if they were
the bits on the wire. A few lines later, and again in its closing list, the
same write-up says that which 3-bit value means which command could not be
found out. The second statement is the careful one: take the table as a list
of the eight things a tile can be, and not as their codes. [write-up, section
8.9.4 and its closing list of gaps; inferred]

**Bits.** Values are packed from the top bit of each byte down. [write-up,
section 8.9.4]

**Repeats.** A command can stand for a run of tiles. With n for the number of
tiles after the first one:

| n | On the wire |
|---|---|
| 0 | not given. Probably a single 0 bit: the forms below all begin with a 1 bit, and the write-up speaks of a gate |
| 1 to 15 | 5 bits: a 1, then n minus 1 in 4 bits |
| 16 and more | 5 bits, all 1; then n minus 16 in groups of 7 bits, each in 8 bits whose top bit says that another follows |

[write-up, section 8.9.4; inferred for the first row]

Not given: which group of 7 bits comes first, and whether the 8-bit groups
start at a whole byte. [write-up, section 8.9.4]

**Colours** have 20 bits: 8 for brightness, then 6 and 6 for the two colour
differences, blue's first. Not given: how 6 bits are widened to 8, and which
matrix and range lead to red, green and blue. [write-up, section 8.9.4]

**The two streams.** The write-up describes them twice, and not alike: in its
layout the first holds commands and the second data; in its text the first is
for brightness and the second for colour. Each is said to end with the byte
`6d`, and the whole to end with the three bytes `6d 76 73` ("mvs"). Whether
the second stream's closing `6d` is the first of those three is not clear.
[write-up, section 8.9.4] **On the wire the three bytes are no end mark.** Of
the 272 rectangles of section 33.8 only 9 ended with them. So they cannot serve
as a check that a length was read right. [own capture, 2026-12-16, Apple's
viewer in a Standard session]

**What has to be found before a decoder can be written:**

| # | Question |
|---|---|
| 1 | which 3-bit code is which command |
| 2 | how "no repeat" looks, the order of the 7-bit groups, and whether they are aligned |
| 3 | which stream holds codes, colours, masks, store numbers and coefficients, and whether streams are padded to whole bytes between commands |
| 4 | how the coefficients are coded: their order, the size of each, how a run of zeros and the end are written, whether the first is sent as a difference |
| 5 | how many colour-difference values a tile has compared with brightness values |
| 6 | the conversion of colours, and the widening from 6 bits |
| 7 | what is put into the store of tiles and when, how many fit, and whether it survives a rectangle, an update or a change of size |
| 8 | what the two parameters of a partial picture do, and the place and order of the tables |
| 9 | what a mask of 64 bits means for a tile of 16 by 16 |
| 10 | how a tile at the right or bottom edge is cut |

(Q25, E25) [inferred; needs our own observation]

**What one recorded session shows.** Apple's viewer got 272 rectangles of this
encoding in 50 seconds, 373,704 bytes in all, every picture of the session.
Our relay kept none of their bytes beyond the first few of each header, so no
pixel and no tile was read. What it found: [own capture, 2026-12-16, Apple's
viewer in a Standard session]

- The 4-byte length counts the bytes that follow it. In all 272 the rectangle
  ended exactly where that length said, at the start of the next update or at
  the end of a record.
- 240 of them begin, after the length, with a byte 0 or 1, as the head above
  has it: 215 with 0 and the two bytes behind it 15 and 25, and 25 with 1 and
  14 and 19. That those two bytes were the same in rectangles of every size
  speaks against their being the size of a tile, and for the two parameters of
  a partial picture; 14 by 19 tiles would be odd too. 32 begin with a byte
  above 2, which the head above does not allow.
- The first of them came right after the first request, before the first
  picture, and had no size and no place: a length of 129, which is one byte and
  two tables of 64, the shape of kind 2. Its first byte was not kept.
- The whole screen of 1440 by 900 came twice in it, as 81,296 and 81,302
  bytes with the length. Three more rectangles had the whole width and a part
  of the height, 42,435 to 80,621 bytes. The other 267 were changes of 891
  bytes or less, half of them 65 bytes or less.

[own capture, 2026-12-16, Apple's viewer in a Standard session; inferred for
what the bytes may mean]

**How to find it.** Our own client can list 1011, 6 and 0 in a session with a
Mac that shows pictures we made: one flat colour; two halves; black text; a
picture where one tile in a hundred changes; a photograph. The decrypted
rectangles are our own capture. Questions 1 to 3 and 9 should fall with the
flat and the two-colour pictures. This is work of its own, and whether it is
worth it beside the video of High Performance is a decision for the owner of
this package (question 5 of section 37): until it is made, Standard mode has
no lossy encoding. [our choice]

### 12.7 Plain RFB encodings from a Mac

CopyRect and ZRLE are in the lists that Apple's viewer sends, and Raw may
always be sent. A Mac has sent us ZRLE and Raw (section 33.7 and section 3.5).
Their layouts are rfb.md, sections 7.2, 7.3 and 7.7, and nothing in the
write-up changes them. Whether a Mac honours Tight or Hextile is not said, and
no list of Apple's has them. [write-up, section 8.9.2; own observation,
2026-12-13, our first session; own observation, 2026-12-13, a whole screen;
rfb.md, sections 7.2, 7.3 and 7.7]

### 12.8 What Standard mode has without Apple's own picture encodings

The goal set for stage A2 is to be faster than plain VNC to the same Mac. With
the list of section 12.1 the pictures are the ones plain VNC can have too.
What Standard then adds is encryption, the real cursor shape, updates without
round trips, the display choice and the clipboard. A gain in speed is likely
from the updates and not certain. If numbers show that the pictures are the
limit, 1002 is the cheap next step and 1011 the expensive one. [inferred]

**The first numbers point at the pictures.** Apple's viewer, with the adaptive
tiles, got 0.37 MB in 50 seconds, its first two whole pictures included. Our
own program, with ZRLE at the same host scale, got 6.58 MB in 20 seconds, its
first picture included. The two cannot be compared fairly: other content on
the screen, at other times, and something moved during ours. They are still a
factor of more than forty a second apart, and the host scale was the same.
Another tool our client has for a slow link is the host scale itself, which
sends a quarter of the pixels at 0.5 (section 17.3). [own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-16, our
automatic updates; inferred]

**A whole picture that changes everywhere.** In the four starts of section
33.9 whose tiles were counted, with a screen most of which changed all the
time, the Mac sent whole pictures in ZRLE, every tile raw. One took about 2.3
MB at 1440 by 900 and about 8.3 MB
at 2880 by 1800: the bytes of the session on the wire, less the two Raw
pictures of the colour check, over the number of ZRLE pictures. That is about
59 and 54 percent of 3 bytes a pixel: zlib saved little on that content. The
whole pictures of Apple's viewer in adaptive tiles had about 81,300 bytes, on
another screen and at another time; the two cannot be set side by side as a
measure of the encodings. They do say what our list costs at its worst: every
whole picture at the half size is about 18 megabits. [own observation,
2026-12-16, our start; own capture, 2026-12-16, Apple's viewer in a Standard
session; inferred]

## 13. The cursor

The client draws the pointer. The Mac sends its shape, as a rectangle with the
encoding 1104, and by the write-up never its place. All of this section is
read, seen in a session of Apple's viewer, and done by the authors' client,
unless marked. [write-up, section 8.3] We have seen the shape too, and a
rectangle 1100 that seems to carry the place (section 13.3). [own capture,
2026-12-16, Apple's viewer in a Standard session]

### 13.1 The rectangle (encoding 1104)

| Where | Size | Meaning |
|---|---|---|
| header: x, y | 2 and 2 | the hot spot: the point of the image that sits on the pointer's position |
| header: width, height | 2 and 2 | the size of the image, w by h |
| data, offset 0 | 4 | the shape's number |
| data, offset 4 | 4 | number of compressed bytes, n |
| data, offset 8 | n | zlib data (section 13.2) |

[write-up, section 8.3]

There are two forms, and n tells them apart:

| n | Meaning | What our client does |
|---|---|---|
| above 0 | a shape the client may not have yet | decodes it, keeps image, size and hot spot under the number, and shows it. That a new shape is also the current one is our reading |
| 0 | go back to the shape with this number. The four header fields are 0 and mean nothing, so the hot spot has to come from what was kept | shows the kept shape. If the number is unknown, keeps showing the last one |

[write-up, section 8.3; inferred for "shows it" and for the hot spot]

The second form is by far the more common one. The numbers start at 1000 and
count up; a number means nothing outside its session, so no number may be
given a fixed shape. A number that is sent again with data replaces what was
kept. [write-up, section 8.3; inferred for the last sentence]

**Seen.** In the Standard session the Mac sent two rectangles 1104, right
behind the first whole picture, with a rectangle 1100 between them. The first
had the header 5, 5, 28, 40, the number 1000 and 501 compressed bytes, which
decompressed to 5,600 bytes, 5 times 28 times 40, in a stream of its own. The
second was the form without data: all four header fields 0, the number 1000,
n 0. No other shape came in 54 seconds, in which nobody moved the pointer.
[own capture, 2026-12-16, Apple's viewer in a Standard session] Our own
program, with 1104 on its list before -239, was sent the same shape in each of
its starts: number 1000, 28 by 40, hot spot 5, 5, 501 bytes that decompressed
to 5,600, at the host scale 1 and at 0.5. No -239 came to it. [own
observation, 2026-12-16, our start]

### 13.2 The image

Decompressed, the data is two blocks, one after the other:

| Bytes | Content |
|---|---|
| 4 times w times h | the colours: blue, green, red and a fourth byte for each pixel, rows from the top |
| w times h | the opacity: one byte for each pixel, 0 for see-through, 255 for solid |

[write-up, section 8.3; inferred for the direction of the opacity scale and
for the rows]

The opacity comes from the second block only, and the fourth byte of a colour
is ignored. The total, 5 times w times h, is a check on the whole reading: any
other length drops the shape, but not the session, because n has already told
where the rectangle ends. [write-up, section 8.3; our choice]

**The colours are most likely multiplied by the opacity already.** In the one
shape we have, 887 pixels had the opacity 0, 82 had 255 and 151 lay between,
and in none of the 1,120 was any of the three colour bytes larger than the
pixel's opacity. An image whose colours are not multiplied would have such
pixels wherever a light edge fades out, and the shape of an arrow has a light
edge. So our client takes the colours as multiplied, which is also the form
the renderer wants. One shape is little: if dark shapes ever show colours
above their opacity, this is wrong. (Q29, E15) [own capture, 2026-12-16,
Apple's viewer in a Standard session; inferred; our choice]

Each shape's data is closed by a flush and its stream not ended. Section 12.4
has the rule for whether the stream goes on. [write-up, section 8.3]

### 13.3 Hidden, and where the pointer is

How a Mac says that its pointer is hidden (while somebody types, or in a film)
is not described. Our client is ready for two ways: a new shape of no size,
and a new shape with no opacity anywhere. It reports both as the empty shape.
(Q29, E15) [needs our own observation; our choice;
`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 128 to 130]

The pointer's position is not sent in any message the write-up knows.
[write-up, section 8.3] **A rectangle 1100 seems to carry it.** Apple's viewer
lists 1100, and in the Standard session the Mac sent one: an update of one
rectangle at 1210, 331 with no size and the encoding 1100, and nothing after
the header, as the end of its record showed. It came between the first shape
and the form that went back to it, inside a framebuffer of 1440 by 900, in
which that place lies. That it is the place of the pointer, as RFB's own
PointerPos rectangle is, is our inference from that one rectangle, and so is
that it counts in the framebuffer's pixels; nobody moved the mouse to see it
change (Q62). [own capture, 2026-12-16, Apple's viewer in a Standard session;
inferred; needs our own observation]

**It counts in the picture's pixels.** In our own starts the rectangle 1100
came right behind the first large picture, at 360, 778 when the picture had
2880 by 1800 pixels and at 180, 389 when the host scale had made it 1440 by
900, both times with nobody at the Mac. The place halves with the picture, so
it is counted in the framebuffer's pixels and not in the logical size, which
was 1440 by 900 both times. That it is the pointer's place, and that it
follows the pointer, is still not seen: nobody moved it (Q62). [own
observation, 2026-12-16, our start; inferred]

Our client lists 1100, reads it as a rectangle without data, and when its
place lies inside the framebuffer calls `backend(_:didMovePointerTo:)` with
it, so that the drawn pointer follows a person at the Mac. Without it the
client shows the shape where it last put the pointer itself. A rectangle 1100
after which its record does not end, when it is the last of its update, is
taken as a rectangle that is not understood (section 10.3). [our choice;
`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 132 to 134]

This agrees with what the first app noted about plain RFB to a Mac: no pointer
in the picture, no position, and not even a shape there. [field note of the
first app, 2026-07-24, as rfb.md, section 8.5 records it: not repeated by us]

### 13.4 Keeping it alive

Shapes are sent only while automatic updates are armed, and that ends at every
change of the Mac's session. Section 11.3 is therefore part of the cursor's
work: without it the shape is right until the first login, lock or user switch
and then never changes again. One session of ours listed RFB's own cursor shape
(-239) and never sent the automatic updates message, and no shape came in about
14 seconds. With the same list and the message, later sessions got the shape as
-239, in RFB's layout, 4 bytes a pixel and a mask, and Apple's viewer got 1104
after the message. [write-up, sections 8.3, 8.4 and 8.11; own observation,
2026-12-13, a whole screen; own observation, 2026-12-16, our automatic updates;
own capture, 2026-12-16, Apple's viewer in a Standard session]

**The size of the shape against the host scale.** RFB's shape came at 28 by 40
pixels at the full size and at 14 by 20, 1,160 bytes, at the host scale 0.5:
it is made smaller with the picture. Apple's 1104 came at 28 by 40 at the
host scale 0.5, so it is not. Drawn on a framebuffer made smaller by the host
scale, it is therefore to be drawn smaller by the same factor, hot spot
included, or the pointer looks twice its size. Our own starts got the same
shape of 28 by 40 with the same hot spot at both host scales, so it is not
made smaller for our client either. That Apple's viewer draws it smaller is
our inference. [own observation, 2026-12-16, our automatic updates; own
capture, 2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our start; inferred; our choice]

## 14. The keyboard

### 14.1 The form of a key event

Inside the encrypted session a key event is RFB's own KeyEvent, 8 bytes,
unchanged (rfb.md, section 5.4), alone in its record. Nothing has to be
encrypted a second time: the record already hides it. [write-up, sections
6.4.6 and 8.1; inferred for the last sentence]

Apple's protocol has another form, message 16: two bytes and one block of 16
bytes encrypted by itself, holding either a keysym with its direction or a
pointer event. The write-up has no offsets for it, only that a byte `ff` tells
the two apart. It looks like the way to hide input in a session whose other
messages are not encrypted. Our client does not send it. [write-up, section
8.2; inferred for its purpose; our choice]

### 14.2 Which keysyms stand for Option, Command, Control and fn

**The write-up does not say.** It calls key events standard and names no
modifier. So these rows rest on our RFB notes alone, and rfb.md, section 15.6,
row 9, is still the open question it was. (Q20, E19) [write-up, section 8.1;
rfb.md, sections 1.4, 15.5 and 15.6]

| Key | `RemoteCore` gives | PlusARD sends, until we know better | Ground |
|---|---|---|---|
| Shift, left and right | `0xffe1`, `0xffe2` | the same | [rfb.md, section 1.2] |
| Control, left and right | `0xffe3`, `0xffe4` | the same | [rfb.md, section 1.2] |
| Option, left and right | `0xffe9`, `0xffea` (Alt) | `0xffe7`, `0xffe8` (Meta) | [rfb.md, section 15.5, row 11: the vendored kit's habit for a host that greets as a Mac, to be confirmed by our own observation] |
| Command, left and right | `0xffeb`, `0xffec` (Super) | `0xffed`, `0xffee` (Hyper) | [rfb.md, section 15.5, row 11, with the same caveat] |
| fn | nothing: it is a layer inside `RemoteKeyboard` | nothing | [`docs/keyboard.md`, section 6, rule 7] |

One server on the Mac, on one port, answers plain RFB and Apple's protocol,
and the same message carries the key. So what one client learns about a
modifier will probably hold for the other, and the four replacements belong in
one place that both use. `RemoteCore` keeps sending Alt and Super: its
contract leaves the translation to the backend. [inferred;
`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 47 to 56]

The other open questions about keys on a Mac (a repeat made of ups and downs,
a capital without Shift, characters in the Unicode form, keys held when the
connection drops) are rows 12 to 15 of rfb.md, section 15.6. The write-up
answers none of them. [rfb.md, section 15.6]

### 14.3 The extra keysyms a Mac announces (encoding 1107)

At the start a Mac sends a rectangle with no size and no position that holds
four keysyms with neighbouring numbers, from `0x1008fd00` to `0x1008fd03`.
They are the same for every session: a fixed table in the server (read, seen).
What they mean is a gap. [write-up, section 8.5]

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | number of bytes after this field; 20 for four keysyms | reads that many |
| 2 | 2 | version, 1 | ignores it |
| 4 | 2 | number of keysyms, k | takes the smaller of k and what the length allows |
| 6 | 4 each | a keysym | keeps the first 16 for the overlay |

The write-up calls the first field a count and the rectangle fixed in size.
That the field is the length is our reading: 2 and 2 and four times 4 are 20.
[write-up, section 8.5; inferred] The Mac sent it twice in the Standard
session, the same 22 bytes each time: the length 20, the version 1, the count
4, and the keysyms `0x1008fd00` to `0x1008fd03`. That bears out the reading,
and the table of the server. [own capture, 2026-12-16, Apple's viewer in a
Standard session]

A Mac that announces keysyms presumably understands them in a key event. They
could be keys that X has no name for, fn among them. That is a guess, and
pressing each of the four once, with something on the Mac that shows keys,
settles it (E19). [inferred; needs our own observation]

### 14.4 The input source, in both directions (encoding 1109 and message 26)

**From the Mac (encoding 1109):** a rectangle with no size and no position
that names the keyboard layout the Mac is using. Read, and seen.

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | number of bytes after this field: 8 more than the length of the name | reads that many |
| 2 | 2 | 1 | ignores it |
| 4 | 4 | 1 while the Mac protects what is typed (a password field, or a terminal that asks for protection), 0 otherwise | keeps it |
| 8 | 2 | length of the name | must not exceed what is left |
| 10 | | the name, UTF-8, no closing zero, of the kind `com.apple.keylayout.ABC` | keeps it |

[write-up, section 8.6] Seen twice in the Standard session, as the table
has it: the length 30, which is 8 more than the name's 22 bytes, the 1, a 0 in
the 4-byte field, and a name of that kind. [own capture, 2026-12-16, Apple's
viewer in a Standard session]

About the 4-byte field the write-up says three different things: that it
repeats what the client sent, that its bits are unknown, and, in the paragraph
with the detail, that it is the protection flag and nothing else. The last one
names where the value comes from, so we follow it and build nothing on it that
matters. [write-up, sections 8.2 and 8.6; our choice]

What it is good for: it tells the client which layout turns the Mac's key
positions into characters. Our client sends characters and not positions
(`docs/keyboard.md`, section 4), so it needs nothing from it. It is kept for
the overlay: when a key types the wrong character, the first question is which
layout the Mac had. [inferred; our choice]

**To the Mac (message 26):** asks the Mac to switch to a named layout. After
the type byte the write-up gives a 2-byte size, a 2-byte version, a 2-byte
length of the name, and the name. In every other message of section 2.2 whose
layout is known the second byte stands alone, unused or a flag, and the
numbers begin after it. Here the write-up has no such byte, so either this
message is the exception or the byte was lost. Read, never seen. Our client
does not send it: it would change a setting of the Mac's user, and nothing we
do needs it. [write-up, section 8.2; inferred; our choice]

## 15. Pointer and scroll

### 15.1 The messages

Pointer events are RFB's own PointerEvent, 6 bytes, unchanged, each alone in a
record: rfb.md, section 5.5. The write-up says it twice and names the
pointer's movements in particular. [write-up, sections 8.1 and 8.3]

Scrolling is not described at all, apart from the remark that the mask of the
sealed input (section 14.1) has both buttons and scrolling in it. So our
client turns the wheel as in RFB, with the bits for buttons 4 to 7, a press
and a release for each step. Whether a Mac scrolls sideways for 6 and 7, how
far one step goes, and whether there is a finer way, is open. (Q30, E20)
[write-up, section 8.2; rfb.md, section 5.5, and section 15.6, row 16; needs
our own observation]

The rule that a waiting move gives way to the next move (rfb.md, section 5.7)
holds here too, up to the moment a message is put into a record. After that
the records' counters fix the order. [our choice; section 9.2, for the
counters]

### 15.2 In which pixels the position is counted

A Mac with a Retina screen has two sizes: the logical one its windows live in,
and the one in pixels, twice as large each way. The display layout gives both
(section 17.1). The two sources disagree about the pointer:

| Source | What it says |
|---|---|
| RFC 6143 | the position is in pixels of the framebuffer, so in the larger size |
| the write-up | decoded pictures have the larger size; the logical size is the one for windows and for mapping input. It says so in its section on changing the size while video runs |

[RFC 6143, section 7.5.5; write-up, section 10.9]

If we choose wrong, every click on a Retina Mac lands at half or at twice the
distance from the corner. Our client therefore keeps "the size that input is
counted in" as one value, set when a layout arrives, and starts with the
logical size, because it is the only statement made about a Mac. One click
settles it (Q19, E13). With a display whose two sizes are equal there is no
difference. [our choice; to be confirmed on a real Mac before anything else is
built on it]

`RemoteCore` hands a position over in framebuffer pixels. So PlusARD
multiplies it by the logical size and divides it by the pixel size, each way
for itself, and then clamps it to the logical size, minus one, before it is
written. If E13 says that a Mac counts in pixels, the two steps become the
clamp alone. [our choice; `Sources/RemoteCore/RemoteDesktopBackend.swift`,
lines 58 to 68]

**With the host scale the question most likely goes away.** Apple's viewer set
the host scale to 0.5 on a display whose own scale is 2, and the layout that
answered it had 1440 by 900 as both of its sizes (section 17.3). Then both
countings are the same number, and the multiplication above does nothing. A
client that does as Apple's viewer did can click right without E13; the
question stays for a client that wants every pixel of a Retina Mac. Whether
positions are counted in the scaled size after a host scale is itself unseen,
since nobody clicked. The layout then names no other size; a Mac that went on
counting in its own 2880 by 1800 would be a third reading, which the same one
click of E13 settles. [own capture, 2026-12-16, Apple's viewer in a Standard
session; inferred; needs our own observation]

## 16. The clipboard

### 16.1 What there is

| Way | Direction | What it carries | Basis |
|---|---|---|---|
| ClientCutText, message 6 | to the Mac | Latin-1 text | stated |
| ServerCutText, message 3 | from the Mac | Latin-1 text | not mentioned for a Mac; every RFB client must be able to read it |
| clipboard watch, message 21 | to the Mac | on or off | read |
| status notice 2 | from the Mac | "it changed" | stated |
| clipboard request, message 11 | to the Mac | "send it" | stated, **without a layout** |
| pasteboard data, message 31 | from the Mac | everything on the clipboard, with types | stated, with examples seen |

[write-up, sections 8.2, 8.2.1 and 8.12; RFC 6143, section 7.6]

### 16.2 To the Mac

ClientCutText as in rfb.md, sections 5.6 and 14.2: Latin-1, line feeds, a
question mark for what Latin-1 lacks. So with this source an emoji, a Greek
word or a curly quote does not arrive. [write-up, section 8.2.1; rfb.md,
section 14.2]

**It has to fit in one record.** Each message of ours is one record, a record
holds at most 65,498 bytes of message (section 9.1), and the message has 8
bytes before its text. So a text of more than 65,490 bytes after conversion is
refused: `sendClipboard` returns false and nothing is sent. That is far less
than the 1 MiB of plain RFB. Whether a Mac would take a longer message over
several records is not known. (Q34, E34) [write-up, section 6.4.6; inferred;
our choice; needs our own observation]

There may be a better way. The write-up lists message 31 as one the Mac sends,
but the name of the routine it found for it in the server reads as if it
handled what a viewer sends. If a Mac takes message 31 from a client too, text
of any language could be sent in the layout of section 16.4. E18 tries it
(Q22). Until then: Latin-1. [write-up, section 8.2.1; inferred; needs our own
observation]

### 16.3 From the Mac: automatic, and on request

**Automatic.** The clipboard watch is 8 bytes: type 21, two unused bytes, then
one byte that is 1 to switch the watch on and 2 to switch it off, then four
unused bytes. No other value is accepted. With the watch on, the helper
process in the user's session follows the Mac's clipboard, and changes travel
to the client (read). [write-up, section 8.12] Apple's viewer sent exactly
`15 00 00 01 00 00 00 00`, as its record 5, before its first request. Nothing
was copied in that session, and neither a notice 2 nor a message 31 came, so
how the clipboard then arrives is still open. [own capture, 2026-12-16,
Apple's viewer in a Standard session]

**On request.** The Mac sends status notice 2; the client answers with message
11; the Mac sends the whole clipboard as message 31. [write-up, section 8.2.1]

How the two fit together is not said: whether message 31 comes by itself once
the watch is on, or whether the watch only causes the notices and each one
needs an answer. And message 11 has no layout in the write-up, neither a size
nor a field. **A client cannot send it from these notes.** (Q21, E17)
[write-up, sections 8.2.1 and 8.12; inferred]

What our client does in the first version:

1. Switches the watch on before its first request, as Apple's viewer did, if
   the user has the clipboard on for this host, and off when he turns it off.
2. Takes message 31 whenever it comes.
3. Counts status notice 2 and, if no message 31 follows within 2 seconds,
   notes in the overlay that this Mac wants to be asked. Nothing is sent.
4. Reads ServerCutText as rfb.md, section 6.4 says.
5. Sets `clipboardReceive` from the start, and gives a text to the delegate
   only when it differs from the last one received and from the last one sent,
   so that our own text does not come back as news.

[our choice; `Sources/RemoteCore/RemoteBackendCapabilities.swift`, lines 14 to
17]

### 16.4 The pasteboard data (message 31)

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 1 | type, 31 | |
| 1 | 1 | unused | ignores it |
| 2 | 1 | called a promise; perhaps "there is more than is sent here". Not explained | ignores it, notes it in the overlay when it is not 0 |
| 3 | 1 | unused | ignores it |
| 4 | 4 | unused | ignores it |
| 8 | 4 | size after decompression, u | section 32.3 |
| 12 | 4 | number of compressed bytes that follow, n | reads or drops exactly n |
| 16 | n | zlib data, a stream of its own (section 12.4), closed by a flush. It can run over several records | decompresses in pieces |

[write-up, section 8.2.1; inferred for the guess about the promise]

Decompressed, it is a list. All numbers have 4 bytes, high byte first:

| Order | What | Size |
|---|---|---|
| once | number of items | 4 |
| for each item | length of the type's name; the name | 4; that many |
| | unused, 0 | 4 |
| | number of other names, a | 4 |
| | a times: length of a kind of name; that kind; length of a value; the value | 4; that many; 4; that many |
| | length of the data; the data | 4; that many |

Both tables are stated; the types below, the empty form and a message over
several records are described as things the authors met. [write-up, section
8.2.1]

An empty clipboard has u = 0 and a compressed part that decompresses to
nothing, so not even the number of items is there. That is "no items" and not
an error. [write-up, section 8.2.1]

The types in the authors' example, one copied text in three forms:

| Type | Data |
|---|---|
| `public.utf8-plain-text` | UTF-8 |
| `public.utf16-plain-text` | UTF-16, high byte first |
| `com.apple.traditional-mac-plain-text` | an older Macintosh encoding, not described |

The other names of an item repeat its type in other naming schemes. The UTF-8
text of the example has three (seen):

| Kind of name | What it is | Value |
|---|---|---|
| `com.apple.nspboard-type` | the type's name in an older interface of macOS | `NSStringPboardType` |
| `com.apple.ostype` | a code of four letters from before macOS | `utf8` |
| `public.mime-type` | a MIME name | `text/plain;charset=utf-8` |

The old Macintosh text has the four letters `TEXT`. All of these are Apple's
identifiers, to be written letter by letter. Our client skips them when it
reads. Whether a Mac looks for one of them in what a client sends is not known,
so E18 tries with them and without. [write-up, section 8.2.1; inferred for what
the first two kinds are; our choice]

**Which text our client takes:** the first item that is
`public.utf8-plain-text`; else the first that is `public.utf16-plain-text`;
else none. Invalid UTF-8 is treated as rfb.md, section 2.2, says. Pictures,
files and styled text are dropped. [our choice]

A user can copy a picture of a hundred megabytes on the Mac. That must not end
the session, and it must not fill the phone's memory. The compressed length is
known before the data, so whatever is not wanted is read and dropped, and an
error inside the list never ends the session. Section 32.3 has the limits.
[inferred; our choice]

## 17. Displays

### 17.1 The display layout (encoding 1105)

The Mac sends it at the start and whenever something about its displays or its
session changes. It decides the size of the framebuffer. It comes as a
rectangle whose four header numbers are set by the Mac and have no meaning we
know; they are not checked against the framebuffer. [write-up, sections 7.5
and 8.4; our choice for the check] In the Standard session all four were 0,
three times. [own capture, 2026-12-16, Apple's viewer in a Standard session]

**When it came.** In the Standard session of Apple's viewer the Mac sent it
three times: unasked, as its record 0, right after the follow-up; after the
host scale; and after the second SetEncodings. In our first session of
2026-12-13 none came, although 1105 was on our list, and our sessions of
2026-12-16 before section 33.9 did not list it. [own capture, 2026-12-16,
Apple's viewer in a Standard session; own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own observation,
2026-12-16, our automatic updates]

**It comes to a list with 1101.** To our own list with 1101 at its end the
layout came three times, as to Apple's viewer: 0.01 seconds after the
follow-up, again 0.02 to 0.03 seconds after it, behind our second
SetEncodings, and at the host scale 0.5 a third time 0.04 seconds after it,
with 1440 by 900 in pixels. Every one had 76 bytes, version 5, the logical
size 1440 by 900, the current display `ffffffff`, the flags 4 and one display,
as in the table below. To the same list without 1101 no layout came at all,
not even with 1105 put first; DesktopSize came in its place (section 3.4).
[own observation, 2026-12-16, our start]

| Offset | Size | Meaning | What our client does | Seen |
|---|---|---|---|---|
| 0 | 2 | number of bytes after this field, n: 20, plus 56 for each display | reads exactly n | 76 |
| 2 | 2 | version, 5 | another version: uses the next four fields if they pass the limits, and ignores the rest | 5 |
| 4 | 2 | logical width | the size for input (section 15.2) and for the shape of the view | 1440 |
| 6 | 2 | logical height | | 900 |
| 8 | 2 | width in pixels | the framebuffer | 2880, then 1440 after the host scale |
| 10 | 2 | height in pixels | | 1800, then 900 |
| 12 | 4 | the current display's number; `ffffffff` for none | shows it as chosen | `ffffffff` each time, also after the choice of all displays |
| 16 | 4 | flags. By the write-up `0x02000000` says that the display can be changed | keeps it (section 18.6) | 4, whose meaning is not known |
| 20 | 2 | by the write-up 1; most likely the number of displays | ignores it | 1, with one display |
| 22 | 56 each | the displays, one after another | keeps the first 16 | one |

[write-up, section 8.4, for the meanings; own capture, 2026-12-16, Apple's
viewer in a Standard session, for the last column; inferred for "most likely"]

**The two accounts of the write-up fit together, as we had read them.** The
write-up gives the four sizes from what a live Mac sent, right after the
version, and the other fields from the server's code, in a list that does not
have the four sizes; it puts the difference down to versions. We had gone by
the length: 20 plus 56 for each display, which the listed fields reach only
with the four sizes. The first layouts we have seen bear that out: 76 bytes
for one display, with the four sizes behind the version and every other field
where the table puts it. (E10, done for this) [write-up, section 8.4; own
capture, 2026-12-16, Apple's viewer in a Standard session]

**A third statement**, next to that list, takes the four sizes for the
rectangles of the first display (stated). Read less strictly, it says that
the four sizes repeat the widths and heights of the first display's two
rectangles, and that is what we saw: the first rectangle in the logical size,
the second in the size in pixels, each the same as the sizes up front. (Q61,
answered for this) [write-up, section 8.4; own capture, 2026-12-16, Apple's
viewer in a Standard session]

One display, 56 bytes (read, except where marked):

| Offset | Size | Meaning | What our client does | Seen |
|---|---|---|---|---|
| 0 | 8 | the display's own scale, as a 64-bit floating-point number, high byte first. By the write-up 1 in its one sample | keeps it for the size of the cursor shape (section 13.4) | 2 |
| 8 | 8 | the host scale that this viewer asked for (section 17.3), else 1 | ignores it | 1, then 0.5 after the host scale |
| 16 | 4 | the display's number, as macOS gives it | the number for the display choice | 1 |
| 20 | 8 | where the display is in the units of the Mac's desktop, four numbers of 2 bytes. By the write-up x, y, width, height. Seen: 0, 0, then the height, then the width | for a picture of the arrangement | 0, 0, 900, 1440 |
| 28 | 8 | the same in the pixels the Mac sends, in the same order | | 0, 0, 1800, 2880; then 0, 0, 900, 1440 |
| 36 | 4 | flags. 1: the main display. 2: it mirrors another one | marks the main one | 1 |
| 40 | 16 | a pixel format, laid out like RFB's own (rfb.md, section 4.1) | ignores it | 32 bits, depth 32, as Apple's viewer sets it (section 12.2) |

[write-up, section 8.4; inferred for the format: the write-up lists its
fields one by one, and they are RFB's, in RFB's order, padding included; own
capture, 2026-12-16, Apple's viewer in a Standard session, for the last
column]

**The order inside a place is not the write-up's.** For a display of 1440 by
900 the bytes were `00 00 00 00 03 84 05 a0`: the height comes before the
width. The first two numbers were 0, so whether x or y comes first cannot be
told from them. If the whole is in reverse, as the last two suggest, it is y,
x, height, width; that is our reading, and our vector S7 follows it, until a
second display shows it (section 31, row 50). [own capture, 2026-12-16,
Apple's viewer in a Standard session; inferred]

What is left open: the order of the first two numbers of a place, how a
display to the left of or above the main one is written, whose position is
negative, and what the flag 4 means. Our client works out the number of
displays from n. (Q61, E10, E21) [inferred; needs our own observation]

**The sizes.** When the Mac runs a Retina display, the size in pixels is twice
the logical one; for a display without scaling the two are equal. The
framebuffer has the size in pixels, and every rectangle after the layout is in
it. (seen for the two sizes, stated for what they mean) [write-up, sections
7.5, 8.4 and 10.9] We saw it so: the display's own scale was 2, its logical
size half of its size in pixels, and after the layout of 1440 by 900 pixels
every picture lay inside 1440 by 900, the two whole ones exactly that size.
[own capture, 2026-12-16, Apple's viewer in a Standard session]

What our client does when a layout arrives:

1. Checks the size in pixels: each side from 1 to 16,384, and at most
   40,000,000 pixels in all, as for RFB. Beyond that the session cannot go on:
   if several displays are shown together, our client asks for the main one
   alone (section 17.2) and waits for the next layout; if that is too large as
   well, it ends the session.
2. If the size in pixels differs from the framebuffer's: makes a new surface,
   tells the sink and the delegate, and uses it from the next rectangle on,
   also within the same update. If it does not differ, keeps the surface.
3. In both cases arms again (section 11.3), once it has armed the first time.

[write-up, sections 7.5 and 8.4, for the order and for step 3; our choice for
the limits; rfb.md, section 8.2]

Seen once by the write-up's authors: a session that began at 3840 by 2160
pixels was cut to 1920 by 1080 by a layout. The size at ServerInit is
therefore only good until the first layout. Until then it is the size of the
framebuffer: asked for the 2880 by 1800 that ServerInit had given, the Mac sent
one rectangle of just that size. It is the Mac's size in pixels, as the first
layout of 2026-12-16 showed (Q60). Our client uses it for the first request
when no layout has come (section 3.1), and makes no surface before the first
layout or the first picture, whichever comes first. [write-up, sections 5.3
and 7.5; own observation, 2026-12-13, a whole screen; own capture,
2026-12-16, Apple's viewer in a Standard session; inferred for "the size of
the framebuffer"; our choice]

### 17.2 The display choice (message 13)

| Offset | Size | Meaning |
|---|---|---|
| 0 | 1 | type, 13 |
| 1 | 1 | not 0: show all displays together, and ignore the number below. 0: show the one below |
| 2 | 2 | unused, 0 |
| 4 | 4 | the display's number |

[write-up, section 7.4]

Only the form for all displays was seen, by the write-up's authors and by us:
Apple's viewer sent `0d 01 00 00 00 00 00 00` as its record 0 in the
Standard session, on a Mac with one display, and our program sent the same.
That the number is the one at offset 16 of a display in the layout follows
from the write-up's description of both as a display's identity; nobody has
been seen to send one. [write-up, sections 7.4 and 8.4; own capture,
2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16,
our automatic updates; inferred] In our starts of section 33.9 the choice was
the first record we sent, and a layout came 0.01 seconds later when the list
had 1101 and none at all when it had not; so the choice of all displays does
not bring a layout by itself. [own observation, 2026-12-16, our start;
inferred]

What is not said: what a Mac shows when the client never sends the message;
what it answers; and whether a layout follows. In the Standard session the
choice of all displays came after the first layout, and the next layout came
only after the host scale, 13 thousandths of a second behind it; whether the
choice alone would have brought one cannot be told from that. The current
display in the layouts stayed `ffffffff`. Our client expects a layout with the
new size after a choice that changes something, and treats it like every
other. If none comes within 3 seconds it keeps what it has and tells the user
that the Mac did not switch. (Q31, E21) [own capture, 2026-12-16, Apple's
viewer in a Standard session; needs our own observation; our choice]

All displays together make one framebuffer around all of them. Three 5K
screens side by side are 44,236,800 pixels, more than the limit above, so the
first version shows one display at a time and starts with the main one when
the layout names more than one. [scratch check, 2026-12-13; our choice]

### 17.3 The host scale (message 8)

Ten bytes: type 8, one unused byte, and a 64-bit floating-point number, high
byte first. It has to be above 0. Below 1 the Mac makes the picture smaller
before it sends it (read). [write-up, section 8.10]

**Apple's viewer sends it, and the Mac answers with a new size.** In the
Standard session it was the viewer's record 2: `08 00 3f e0 00 00 00 00 00
00`, the scale 0.5, which is our vector S4. 13 thousandths of a second later
the Mac sent a display layout whose size in pixels was half of the one before,
1440 by 900 in place of 2880 by 1800, with the logical size unchanged and 0.5
in the display's field for the host scale. Every picture after it came in 1440
by 900. [own capture, 2026-12-16, Apple's viewer in a Standard session]

**Without 1101 on the list, DesktopSize answers it.** Our own program, which
listed 16 or 6, 1, 0, -239 and -223, sent the same host scale and got RFB's
DesktopSize rectangle of 1440 by 900, 0.13 seconds after the start. In our
starts of section 33.9 the list had 1105 and not 1101, and DesktopSize came in
0.01 to 0.08 seconds after the host scale; with 1101 added, a layout came in
its place. With neither 1101 nor -223 listed nothing came, and the client was
not told that its picture had a new size (section 3.4). **A request that
reaches the Mac before that answer brings nothing.** In a first run our program
sent its request and the automatic updates message right behind the host
scale and did not ask again: for 20 seconds nothing came but status notices.
When it asked again after the DesktopSize, the pictures came. That is why
Apple's viewer asked after the layout, and why our client waits for the answer
before its first request (section 3.1, steps 15 and 17). [own observation,
2026-12-16, our automatic updates; own observation, 2026-12-16, our start;
own capture, 2026-12-16, Apple's viewer in a Standard session; inferred for
the reason]

**The layout in between.** With 1101 on the list, the layout that answers the
second SetEncodings can come after the host scale has gone out and before its
answer: in our start it came 0.03 seconds after the follow-up, still with
2880 by 1800 pixels, and the layout with 1440 by 900 at 0.04. Our program took
the first of the two for the answer and sent its request and the automatic
updates message, both in the old size, about 0.02 seconds after the host
scale; a picture of at least half of the new size came all the same, 0.64
seconds after the follow-up. When the two reached the Mac, against the moment
it changed the size, was not seen, nor which of them brought the picture. Most
likely they reached it after the change and the void request above reached it
before; that run also differed in being answered by DesktopSize and not by a
layout. Our client does not lean on that: it takes as the
answer only a layout or a DesktopSize with a new size in pixels, or a layout
with the asked host scale in its display (section 3.1, step 15). [own observation,
2026-12-16, our start; inferred from the order in which its program sends;
our choice]

What it is good for: at 0.5 a Retina Mac sends a quarter of the pixels, and
on such a Mac the size in pixels becomes the logical size, which takes the
question of section 15.2 away. It is the one tool our client has for a slow
link without Apple's lossy encodings. [inferred]

What our client does: in the first version it sends the scale 1 divided by
the display's own scale from the first layout (section 17.1), so 0.5 on a
Retina Mac, unless the person has asked for every pixel; it sends nothing on
a display whose scale is 1. Then it waits for the answer of section 3.1, step
15, at most 3 seconds (section 32, row 80), and arms with the new size. If no
answer comes, it arms with the size it has. [our choice]

Not known: whether positions are counted in the new size (Q19, E13), what
other scales do, whether a scale can be changed again in mid-session, and
whether it survives a change of the Mac's session. (Q36, E32) [needs our own
observation]

## 18. A display of our own size (stage A3)

### 18.1 What it is

The client describes a display, and the Mac makes one for the session and
shows the session's user on it. The message can be sent as the first encrypted
message and again later. [write-up, sections 6.5 and 7.1]

### 18.2 The display request (message 29)

| Offset | Size | Meaning | What our client sends |
|---|---|---|---|
| 0 | 1 | type, 29 | `1d` |
| 1 | 1 | unused | 0 |
| 2 | 2 | number of bytes after this field | the whole message minus 4 |
| 4 | 2 | version | 1 |
| 6 | 2 | number of displays | 1 |
| 8 | 4 | flags; 0 was seen. Bit 1, the value 2 in its byte, asks the Mac to leave the refresh rate alone; which of the four bytes it sits in is not clear | 0 |
| 12 | | the displays, one after another | one |

Our client sends a display in one of two forms (section 18.3). The changeable
form is the one of stage A3, and its size is the wanted one (section 18.4).
The fixed form was meant for stage A2, which does without it now (section
3.4). It stays here for E10, and for a Mac that should turn out to want it. W
and H are its width and height in pixels, and section 18.3 says where they
come from. [our choice]

One display, offsets counted from its own start:

| Offset | Size | Meaning | Changeable form, stage A3 | Fixed form, stage A2 |
|---|---|---|---|---|
| 0 | 2 | size of this display's description with its modes: 156, plus 28 for each mode | 184 | 184 |
| 2 | 120 | free room; may hold a name as text. The last byte is 0 | zeros | zeros |
| 122 | 4 | bit 0: the size can be changed later | 1 | 0 |
| 126 | 4 | kind: 4 for a display made for the session; 0 was seen too | 4 | 0 |
| 130 | 4 | width in millimetres, 32-bit floating-point, high byte first | logical width times 25.4 divided by 132 | the same rule |
| 134 | 4 | height in millimetres, the same | logical height, the same way | the same rule |
| 138 | 4 | largest width in pixels | the largest width among the modes | W |
| 142 | 4 | largest height in pixels | the largest height among the modes | H |
| 146 | 2 | index of the mode in use; must be below the number of modes | 0 | 0 |
| 148 | 2 | index of the mode preferred; the same | 0 | 0 |
| 150 | 4 | rotation; see below | 7 | 0 |
| 154 | 2 | number of modes; must not be 0 | 1 | 1 |
| 156 | 28 each | the modes | one | one |

One mode, 28 bytes:

| Offset | Size | Meaning | Changeable form, stage A3 | Fixed form, stage A2 |
|---|---|---|---|---|
| 0 | 4 | width in pixels | the wanted width | W |
| 4 | 4 | height in pixels | the wanted height | H |
| 8 | 4 | logical width | half of the width, for a Retina display | W, or half of it: section 18.3 |
| 12 | 4 | logical height | half of the height | H, or half of it, like the width |
| 16 | 8 | refresh rate, 64-bit floating-point, high byte first | 60 | 60 |
| 24 | 4 | bit 0: high dynamic range | 0 | 0 |

[write-up, sections 7.1 and 7.2, for the three layouts: the sizes were seen,
the meanings of the display's fields are partly seen and partly read;
write-up, section 7.3, for the zeros of the fixed form at the offsets 122,
126, 146 and 148 (done); our choice for everything else in the columns that
say what we send]

The message has room for several displays, and a setting of the viewer,
`numVirtualDisplays`, is said to fill in their number (section 35.2). Only 1
was seen. [write-up, section 7.1 and appendix B.1]

To check the first length field: with one display and five modes the message
has 308 bytes and the field holds 304. The write-up works out this sum, and our
own encoder gives the same. (stated) [write-up, section 7.1; scratch check,
2026-12-13]

**The Mac checks** that there is at least one mode, that both indexes are
below the number of modes, and that the modes fit in the message (read). What
it does when a check fails, whether it says anything, is not said. (Q42, E29)
[write-up, section 7.1]

**The millimetres.** The one example in the write-up is 369.45 by 207.82 for a
logical size of 1920 by 1080. That is 132 logical points to the inch, in both
directions, or 264 pixels to the inch at twice the size. So Apple's viewer
seems to work the size out from the points with a fixed density, and our
client uses the same number. [write-up, section 7.1; scratch check,
2026-12-13; inferred]

**The rotation field.** The write-up contradicts itself. Its table says that
the normal value is 0, that the Mac passes the number on to the display it
makes, and that neither program decides anything by it. Its sections on
changing the size say that the field has to be 7 for a display that can be
changed, and that Apple's viewer sends the whole form with every request. And
its appendix has a slot for a test vector of this message, left empty, that
expects a 7 in this field; whose message was meant it does not say. We send 7
with the changeable form, because that is the form that was seen to work, and 0
with the fixed form. The authors' client also sends 7 when it logs in as
another user than the one at the Mac, but the field is not what selects that
(Q35, E33). 7 is three bits set, so it may be a set of allowed rotations and
not an angle; that is a guess. [write-up, sections 7.1, 7.3, 10.9 and 11.1;
write-up, appendix C.4; inferred; our choice]

### 18.3 Two forms

| | Fixed | Changeable |
|---|---|---|
| bit 0 at offset 122 | 0 | 1 |
| kind | 0 | 4 |
| rotation field | 0, the value the write-up calls normal. That the authors' client sends it here is inferred: a 7 from it is reported for one special case only (section 18.2) | 7 |
| modes | at least one | a full table |
| Who sends it | the authors' client, for a size that never changes (done) | Apple's viewer, with every request (seen) |
| Can be followed by another size | no: a request without bit 0 in mid-session changes nothing | yes |

[write-up, sections 7.1, 7.3 and 10.9; inferred where the table says so]

Two things are unclear here. The first is whether the fixed form with kind 0
makes a new display at all or leaves the Mac's own screen in place: the
write-up says the server takes its path for displays of the session's own when
the kind is 4, and that 0 and 2 belong to other paths. The second is that its
table gives 0 as the seen value for both the flags and the kind, while its
text says Apple's viewer always sends 1 and 4. Stage A2 no longer waits for
the answer, because the Mac's own screen comes without the message. (Q41, E10)
[write-up, sections 7.1 and 7.3; own observation, 2026-12-13, a whole screen;
inferred; needs our own observation]

**Which size the fixed form asks for.** The write-up gives four fields of the
request its authors' client sends (the missing bit, the kind and the two
indexes) and not a word on its sizes. So these are ours, all of them.
[write-up, section 7.3; our choice]

- W and H come from ServerInit: its width and its height, each rounded down to
  an even number. Stage A2 wants the Mac's own screen, and before the first
  request nothing else is known about that screen. They are sent even when they
  are above the limit of section 18.4: the one Mac that was asked for too much,
  in the changeable form, chose a size of its own and went on. [our choice;
  write-up, section 10.9, for the last clause]
- The logical size is W by H in one session of E10, and half of it each way in
  another. ServerInit has the size in pixels on the Mac we know (Q60), so on a
  Retina Mac the second is the Mac's own logical size; the first is kept for a
  Mac whose display has the scale 1. [our choice; own capture, 2026-12-16,
  Apple's viewer in a Standard session]
- There is one mode, at 60 Hz. Everything else is in the last column of section
  18.2. [our choice]

**The sessions of E10.** Session 4 is made first, the others in the order of
the table:

| Session | Form | Size in pixels | Logical size | Vector |
|---|---|---|---|---|
| 1 | fixed | W by H | W by H | S19 |
| 2 | fixed | W by H | half of it each way | S20, first part |
| 3 | changeable | W by H | half of it each way | S20, both parts |
| 4 | no display request | | | |

Session 3 differs from session 2 in three fields and in nothing else: bit 0,
the kind and the rotation. So if the Mac answers it differently, these three
are the reason. **Session 4 has been made**, first by our program, which asked
for the whole screen without a display request and got it (section 33.7), and
then by Apple's viewer in a whole Standard session, in which the first
display layout came unasked and named the Mac's own display, number 1, with
the size of ServerInit (section 33.8). So stage A2 sends no display request,
and the other three sessions only show what the request does; they belong to
stage A3. [own observation, 2026-12-13, a whole screen; own capture,
2026-12-16, Apple's viewer in a Standard session; our choice; inferred]

What the answers would mean [inferred, all three]:

- Sessions 1 and 2 bring the same layout, and the display in it has the number
  that session 4 shows: the fixed form leaves the Mac's own screen in place
  and its sizes do not count.
- Sessions 1 and 2 bring the sizes they asked for, or a display with another
  number than session 4: the fixed form makes a display too, and only session
  4 shows the Mac's own screen.
- Session 4 brings no layout, even after the automatic updates message: the
  numbers cannot be compared, and somebody has to look at the Mac's screen.
  Stage A2 then has only the size in ServerInit, and neither the display
  choice nor the second size for the pointer (section 15.2), unless it sends a
  display request after all.

Whether a display first asked for in the fixed form can be changed later by a
request in the changeable form is not said either. So in stage A3 our client
sends the changeable form from the first request on. [our choice]

### 18.4 Sizes and scales a Mac accepts

All that is known:

| What | Value | Basis |
|---|---|---|
| a size that worked | 3840 by 2160 pixels, logical 1920 by 1080 | seen |
| another | 3144 by 1792 pixels, logical 1572 by 896 | stated, as an example, where the write-up describes a recorded change of size |
| the limit | 3840 by 2160 pixels on the one Mac that was tried. Beyond it the Mac picks a size of its own and does not fail | seen on one Mac |
| the scale | 2 in both cases | seen in the first, stated in the second |

[write-up, sections 8.4 and 10.9]

Not known, and all of it matters for a phone:

- whether the limit is on each side or on the area. A phone held upright wants
  more than 2,160 pixels of height;
- whether a display may be higher than wide at all;
- the smallest size;
- scale 1, and scales between 1 and 2;
- whether odd numbers are accepted;
- whether the limit depends on the Mac's chip or on a screen that is plugged
  in.

(Q40, E27) [needs our own observation]

How our client builds a size from a pane of the screen, until then: take the
pane in the phone's pixels; round both sides down to an even number; use that
as the mode's size in pixels, with half of it as the logical size; if either
side is above 3,840 or the area is above 8,294,400, scale both down by the
same factor first. Whether a Mac desktop that small is usable on a phone, or a
larger logical size should be asked for and shown smaller, is a question for
the app and not for the protocol. [our choice]

### 18.5 Changing the size in mid-session

The phone folds or turns, the pane has a new shape, and the client sends
another display request in the changeable form. There is no new connection and
no new login. The Mac answers with a display layout, and what the layout says
is what holds: it can be smaller than what was asked for. (seen and done, with
video running) [write-up, sections 7.3 and 10.9]

What the write-up says about the rest concerns a session with video, where a
new media offer has to follow or the video stops (section 27). For a session
without video it has one sentence: the layout then only changes the size, and
nothing has to follow except arming again. [write-up, section 8.4]

**The order against updates.** The layout is a rectangle in the same stream as
the pictures. So there is no doubt where the change is: every rectangle before
it belongs to the old size, every one after it to the new one, also within one
update. [inferred; write-up, section 7.5, asks for the resize before later
rectangles are applied]

The sequence in our client:

1. The pane changes. Wait until it has kept its size for 250 milliseconds.
2. If a request is still without an answer, wait for the answer or for the end
   of its time.
3. Send the request. Keep the old surface and the old picture; updates in the
   old size go on arriving and are drawn. Pointer moves are held back from
   here until step 5, because it is not known which size they would be read
   in; a button or a key that goes up is always sent.
4. The layout arrives: check it, make the new surface, send the automatic
   updates message and the request for everything, in the new size.
5. The first update in the new size is complete: show it. Until then the old
   picture stays on the screen, fitted into the new pane.
6. No layout within 3 seconds: the request is taken as refused. The old size
   stays, the picture is fitted into the pane, and the overlay says so.
7. If the pane has changed again in the meantime, start again at step 1.

[our choice, all of it; inferred for the order of steps 4 and 5;
`Sources/RemoteCore/RemoteFrame.swift`, lines 20 to 26 and 60 to 67]

Nothing ties a layout to a request: there is no number in it. A layout can
also come for another reason at the same moment. So our client never asks "was
this the answer"; it takes the newest layout as the truth and compares it with
what it wants. If they differ after an answer, it does not ask again for the
same size: the Mac has said what it can do. [write-up, section 8.4; our
choice]

### 18.6 When a Mac cannot do it

`requestDisplay(size:)` has its capability off until the Mac has shown that it
answers. The signs, from the weakest to the strongest: the greeting is a
Mac's; the layout has the flag that says the display can be changed; a request
was answered with a layout of the size that was asked for. Whether that flag
means this is not known. The first version turns the capability on when the
flag is set and off again after a request without an answer. (read, for the
flag) [`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 85 to 90;
write-up, section 8.4, for the flag; inferred; our choice]

Which Macs can make such a display in a session without video (which versions
of macOS, Apple silicon only or not) is not in the source. (Q41, E28, E31)
[needs our own observation]

### 18.7 What is left behind on the Mac

The write-up says nothing about it. The questions, for somebody who stands in
front of the Mac:

- what the Mac's real screen shows while the session has a display of its own;
- whether the windows move to the new display, and whether they come back;
- whether the display disappears when the session ends, when the connection
  breaks without a goodbye, and after how long;
- whether the arrangement of displays or the resolution is changed afterwards;
- what a second viewer sees.

(Q43, E30) [needs our own observation]

There is no message known that removes the display. Our client ends the
connection and relies on the Mac. [write-up, section 8.2, which lists none;
our choice]

## 19. High Performance: what it is, and what a Mac has to offer

### 19.1 What it is

It is a way of running a session, not a login. Every login type can lead to
it, and a login type says nothing about whether the Mac will do it. (stated)
[write-up, sections 1 and 3.4]

A High Performance session can show its picture in two ways. Either the
pictures keep coming as rectangles in the control stream, as in Standard, or
the Mac sends compressed video, and sound, as protected packets over UDP. In
these notes "media" always means the second way. (stated for the first way,
seen for the second) [write-up, sections 3.4, 10.1 and 10.2]

The switch to media happens when one exchange on the control stream is
complete: the client sends the media offer with its proposals and keys
(section 20), and the Mac answers with the media answer, a message of the same
type. In the authors' capture no UDP packet came before that. Listing encoding
1010, or receiving its rectangle, does not switch anything. (seen) [write-up,
sections 3.4, 8.8, 10.2 and 10.3]

The control stream stays up during media. Keys, pointer, cursor shape,
clipboard and display layout go on travelling there. The keys that protect the
media travel there too, so the media is exactly as secret as the control
stream and no more. (stated) [write-up, sections 8.3, 10.9 and 13.7; inferred
for keys and clipboard]

What the write-up does not say, and a client has to know: whether the Mac
stops sending picture rectangles once media flows, and what makes it start
them again. (Q50, E43) [needs our own observation]

### 19.2 What it needs

| Requirement | What we have for it |
|---|---|
| Apple silicon | Only the work plan for this client says so. The write-up never mentions the chip. Both Macs we have looked at are Apple silicon, so we have no counterexample [needs our own observation] |
| macOS 14 or later | The same: only that work plan. The write-up names no version [needs our own observation] |
| UDP between client and Mac, both ways, on the two ports of section 21 | (seen) [write-up, section 10.4] |
| A client that decodes HEVC with full chroma (4:4:4), 8 bits | (seen) [write-up, section 10.7]; see section 25 for what iOS says |
| A login that worked and an encrypted control stream | (seen) [write-up, sections 3.1 and 10.3] |

How a Mac that cannot do it behaves, whether it refuses, stays silent or
answers with nothing in it, is not in any source. (Q49, E42) [needs our own
observation]

### 19.3 What the client can learn before it tries

| Sign | What it tells |
|---|---|
| The greeting and the list of login types | Nothing about media. Two Macs of ours sent the same greeting and the same four Apple types. [own observation, 2026-12-12 and 2026-12-13, macOS Screen Sharing on Apple silicon Macs; write-up, section 3.4] |
| The host model (encoding 1110, section 10.6) after the login | It carries the Mac's model identifier as text (read). A model identifier can be looked up in a table of our own to tell Apple silicon from Intel. No field of it carries the macOS version [write-up, section 8.7; inferred for the use] |
| The media announcement (encoding 1010), if it comes | Possibly a port and a number of streams; the authors' capture has none (section 20.1) [write-up, section 8.8] |
| How the client itself reached the Mac | Certain: an SSH port forward carries TCP only, so media is impossible and is not tried [our choice; inferred] |
| The media answer, and then a first packet that passes its check | The only real proof [inferred from write-up, section 10.2] |

UDP has no handshake, so a blocked port cannot be told from a silent Mac. Our
client therefore does not test for media. It starts in Standard, proposes
media on the side when the path is direct, and switches when the first picture
has been decoded (section 29.4). [our choice]

## 20. The media announcement and the media offer

### 20.1 The media announcement (encoding 1010)

The client lists this encoding number to say it wants media. The authors'
highest quality list is, in this order: 1010, 1011 (adaptive tiles), 1002
(16-bit picture), 6 (zlib picture), 16 (ZRLE). Section 12 describes the last
four. (seen for the list) [write-up, sections 8.9.2 and 11.3]

The Mac may then send a rectangle with this encoding number in a framebuffer
update. The authors' capture has none. The layout below is the one their own
client expects, and nobody has seen a Mac send it. (stated) [write-up, section
8.8]

| Offset in the rectangle's data | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | number of bytes that follow | reads it, and consumes exactly that many |
| 2 | 4 | version; 1 in their client | logs it |
| 6 | 2 | first UDP port | logs it |
| 8 | 2 | number of streams | logs it |
| 10 | 2 | port of the next stream | logs it |
| 12 | rest | unknown (gap) | skips it |

[write-up, section 8.8, for sizes and order; our choice for the last column]

The client must be able to skip this rectangle from the first version on, also
while it does not list the number: the length at the front makes that
possible. It must not take the rectangle as proof that media will come.
[write-up, section 8.8]

Not known: whether a Mac accepts a media offer from a client that did not list
1010 (Q47), and whether the ports in the rectangle ever differ from those of
section 21 (E36). [needs our own observation]

### 20.2 The media offer and the media answer (message 28): direction and time

The client sends it first, the Mac replies with a message of the same type.
Both travel as ordinary messages inside the encrypted records of the control
stream. The client may send it again later in the session (section 27). (seen)
[write-up, sections 10.3 and 10.9]

When in the start-up the first one goes out is not written down: the
write-up's start-up list ends before it. Our client sends it after the first
display layout (section 17.1) has arrived, because the size of the picture is
known only then. (E35) [our choice; write-up, section 9.1, for the list]

### 20.3 The layout of the media offer

The message has a 36-byte front part, then one block per stream: sound, first
picture stream, and, only if wanted, a second picture stream. Each block is a
key for the way up, a key for the way down, and the proposal. Our client never
asks for a second picture stream. (Q55) [write-up, section 10.3; our choice]

A, P and Q stand for the lengths of the sound proposal, the first picture
proposal and the second picture proposal.

| Offset | Size | Meaning | What our client sends |
|---|---|---|---|
| 0 | 1 | type, 28 | `1c` |
| 1 | 1 | filler | 0 |
| 2 | 2 | length of the rest | total length minus 4 |
| 4 | 2 | version of the message | 2 or higher, see section 20.4 |
| 6 | 4 | option bits, **little-endian** | section 20.4 |
| 10 | 2 | A | never 0 (section 28.4) |
| 12 | 2 | P | never 0 |
| 14 | 2 | Q | 0 |
| 16 | 4 | unknown; zero in every capture | 0 |
| 20 | 16 | session identifier | 16 fresh random bytes |
| 36 | 46 | sound, key for the way up | 46 fresh random bytes |
| 82 | 46 | sound, key for the way down | 46 fresh random bytes |
| 128 | A | sound proposal | section 20.6 |
| 128 + A | 46 | picture, key for the way up | 46 fresh random bytes |
| 174 + A | 46 | picture, key for the way down | 46 fresh random bytes |
| 220 + A | P | picture proposal | section 20.6 |
| 220 + A + P | 46 + 46 + Q | the same three for a second picture stream, only if Q is not 0 | not sent |

Total length: 220 + A + P bytes, or 312 + A + P + Q with a second picture
stream. [write-up, section 10.3; inferred for the sums and the last column;
scratch check, 2026-12-13, that the sums and the offsets agree]

How sure each piece is:

- The offsets of the three lengths, the identifier, the six keys and the sound
  proposal: (read), and one recorded message had exactly the length this
  layout gives for one picture stream. It also shows that the two keys of the
  second picture stream are left out when Q is 0. [write-up, section 10.3;
  inferred for the second sentence]
- **The first two bytes.** The write-up draws one 2-byte number there with the
  value 28, which in big-endian order would be `00 1c`. The same section calls
  the first byte the message's type, and every other client message whose
  layout the write-up gives begins with a type of one byte, most of them
  followed by a filler byte. We read it as `1c 00`. (E37) [write-up, sections
  8.2 and 10.3; inferred]
- **The length field.** The write-up does not say what it counts. We take the
  rule it gives for the display request: everything after the first four
  bytes. (E37) [write-up, section 7.1, for that rule; inferred]
- The option bits are little-endian because the Mac reads that word without
  swapping it, while it swaps its neighbours. The authors had it wrong in an
  earlier edition and corrected it. (read) (E37) [write-up, section 10.3]
- One identifier serves for the whole session and for each call inside it; the
  Mac derives the rest. (read) [write-up, section 10.3]

### 20.4 Version and option bits

| Bit | Value in the byte at offset 6 | Meaning |
|---|---|---|
| 0 | `01` | the client can take the first picture stream at 60 pictures a second |
| 1 | `02` | the same for the second picture stream |
| 2 | `04` | do not draw the pointer into the picture |
| 3 | `08` | chooses between two names under which the Mac's media system files the client, one for Screen Sharing and one for Apple Remote Desktop |

(read) [write-up, section 10.3]

With a version of 0 or 1 the Mac sets bits 0 and 1 by itself. A client that
wants its own choice of rate to count sends 2 or higher. Which version Apple's
viewer sends is not written down. (E37) [write-up, section 10.3, for the rule;
inferred for the second sentence]

Our client sends `07 00 00 00`: that is the one value the write-up shows as an
example, and we draw the pointer ourselves from the cursor shapes (section
13). Bit 3 stays clear; which name belongs to which value is not said.
[write-up, section 10.3; our choice]

### 20.5 The keys

Each key is 46 bytes, made by the client and sent to the Mac (section 22.1
splits them). The first key of a stream protects what goes up, the second what
comes down. (read, and seen: the packets that came down passed their check
with the second key of the picture stream and failed with the first)
[write-up, section 10.3]

A client with one picture stream makes four keys. They come from the system's
random generator, `SecRandomCopyBytes` or CryptoKit. [write-up, section 13.5,
for the need; Apple SDK header, `SecRandom.h`, line 75; our choice]

### 20.6 The proposals: the largest gap of these notes

The Mac's screen-sharing program does not look inside the proposals. It hands
them to a private media framework of macOS, AVConference. (read) What is known
about them: [write-up, section 10.3]

- The sound proposal is a protobuf message packed with zlib. Inside it, in the
  part that describes the sound stream, field 4 is the bit rate the client
  asks for (section 28.4). The framework handles it as its negotiation mode 8.
  (read) [write-up, section 10.3]
- The picture proposal's content is unknown (gap). That it has the same
  packing is likely and is not stated. [write-up, section 10.3; inferred]
- None of the other fields is described, in either. [write-up, section 10.3]

So **a client cannot be written from the write-up alone**: it does not say
what bytes to send. The framework that makes these blocks is not among the
frameworks of the iOS SDK, so our client cannot ask the system for them. The
way out is to look at what Apple's viewer sends, with a program of ours (E37),
and to write down the fields in these notes before any code of stage A4. (Q45)
[scratch check, 2026-12-13: the list of frameworks in the iOS 27.2 SDK; our
choice]

### 20.7 The media answer

Same message type, down. Its layout is not known (gap). In its section on size
changes the write-up speaks of a size that the answer names, beside the one in
the display layout, and does not say where in the answer it stands. [write-up,
sections 10.3 and 10.9]

Until it has been seen, our client takes the arrival of a message 28 as "the
Mac answered". It tries the layout of section 20.3 on it. If the lengths add
up, it logs them and the size of each block; if not, it logs the length of the
message. It takes no decision from the content, and it does not close the
connection over it. The end of the message is the end of the record that holds
it (section 10.3). (E37) [our choice; write-up, section 6.4.6, for one small
message per record]

Whether the keys that count are the ones we sent, or whether the answer brings
its own, is not stated. The authors' evidence for the direction of the keys
only makes sense with the client's. (E37) [inferred]

## 21. The UDP flows

### 21.1 Ports and content

| Flow | Port on the Mac | Comes down | Goes up |
|---|---|---|---|
| Picture | control port plus 1, so 5901 | RTP packets with payload type 100, and RTCP packets | RTCP packets |
| Sound | the number of the control port, so 5900, but UDP | RTP packets with payload type 101, and RTCP packets | RTCP packets |

RTP and RTCP of a flow share its one port. RTCP packets have types from 200 to
207, and the old key-picture request has type 192. (seen) [write-up, sections
10.4 and 10.8]

Both kinds arrive on the same socket, so the client has to tell them apart by
their type before it decrypts. Where the type stands in each header waits for
the RTP standard. (section 36) [write-up, section 10.4, for the types]

An alternative client was said to send small RTP packets with payload type 101
upwards from time to time, to keep the flow alive. Apple's viewer was not seen
to do it. (stated) [write-up, section 10.4]

Not stated anywhere:

- which port a second picture stream uses; (Q55) [needs our own observation]
- which port counts when the client reached the Mac through a changed port
  number. The Mac knows only its own port, so we expect 5900 and 5901 whatever
  number the client dialled. [inferred]
- how large the packets are, and whether the Mac makes them smaller for a path
  with a smaller limit. (Q53, E36, E41) [needs our own observation]

### 21.2 Who sends first, and where the Mac sends to

The write-up does not say. It shows only that the Mac's sending side is given
a "remote address". (Q46) [write-up, section 10.3]

There are three possibilities, and a phone works with all three only if the
client is built for the hardest one:

| The Mac sends to | What the client needs |
|---|---|
| the address and port the client's first packet came from | to send first, from the same socket it receives on |
| the client's address, at the same two port numbers | to own local ports 5900 and 5901 |
| a port named inside the proposal | the proposal's layout (Q45) |

[inferred]

Our client, until E36 settles it: [our choice, every item]

1. It sends to the very address the TCP connection reached, and never looks
   the host's name up a second time.
2. It opens both UDP sockets before it sends the media offer, asks for local
   ports 5901 and 5900, and takes any other free port if it cannot have them.
3. It sends on each socket at once when the media offer has gone, and then at
   least every two seconds until the first packet has passed its check. What
   it sends is an ordinary protected receiver report (section 26).
4. After that it keeps sending reports on both flows for as long as the
   session lasts, also when sound is off. They keep the path through a router
   open.
5. It accepts packets only from the Mac's address, and believes none before it
   has passed the check of section 22.4.

### 21.3 Phone networks and tunnels

- **A home or mobile network with address translation.** Packets that nobody
  asked for do not get in. They arrive only after the client has sent from the
  same socket to the same port on the Mac. Hence items 3 and 4 above. (E41)
  [inferred]
- **A tunnel that carries whole IP packets** (a private network app on both
  ends). Both flows work as on a local network, with less room per packet. If
  the Mac's packets are too long for the tunnel, they are cut up or lost.
  (E41) [inferred; needs our own observation]
- **An SSH port forward** carries TCP only. Media is not tried, and the
  session is Standard from the start. [our choice]
- **A change of network during the session**, Wi-Fi to mobile for instance.
  The control stream breaks as well, so the whole session is made anew. [our
  choice]

### 21.4 With Apple's Network framework

A `NWConnection` with UDP gives one message per packet through
`receiveMessage`, states the largest packet it can send in
`maximumDatagramSize`, and can be told its local port with
`requiredLocalEndpoint` and `allowLocalEndpointReuse`. The service class
`interactiveVideo` marks the traffic. When the system refuses the local
network to the app, the path's `unsatisfiedReason` is `localNetworkDenied`.
[Apple SDK header, the Network Swift interface, lines 807, 2092, 2141, 2536,
2540 and 2560]

A connection of this kind receives only from the address and port it is
connected to. If E36 shows that the Mac answers from another port, a
`NWListener` on the local port is needed instead. [inferred]

## 22. How a media packet is protected

The media is protected with SRTP, which the write-up takes from RFC 3711, with
AES and a 256-bit key in counter mode and an HMAC-SHA1 tag cut to 80 bits. The
authors decrypted recorded pictures this way. There is no second layer of
encryption inside. (seen) [write-up, section 10.5]

### 22.1 Splitting a 46-byte key

| Bytes | Use |
|---|---|
| 0 to 31 | master key |
| 32 to 45 | master salt |

(seen) [write-up, section 10.5]

### 22.2 From the master key to the keys in use

Six keys are derived from each master key and salt, each under a small number
called a label:

| Label | Key | Length |
|---|---|---|
| 0 | encryption of RTP packets | 32 |
| 1 | tag of RTP packets | 20 |
| 2 | salt of RTP packets | 14 |
| 3, 4, 5 | the same three for RTCP packets. The write-up says only that these labels belong to RTCP; that they follow the same order is [inferred] | 32, 20, 14 [inferred] |

The derivation runs AES in counter mode under the master key, with the label
combined by exclusive-or into the counter block. (seen) [write-up, section
10.5]

**Waits for RFC 3711**, and for whichever document adds 256-bit keys to it: at
which byte the label goes in, and whether anything else goes in with it. The
write-up leaves this out. The derivation has no test vector here for the same
reason. A wrong guess shows itself at once: no packet passes its check.
(section 36) [write-up, section 10.5]

### 22.3 The counter block of one packet

Every packet is encrypted with its own counter block, made of the salt for RTP
packets, the packet's 32-bit source identifier, its 16-bit sequence number,
and the rollover count: how often the sequence number has started again from
zero. (seen) [write-up, section 10.5]

| Bytes of the block | Content |
|---|---|
| 0 to 3 | salt bytes 0 to 3 |
| 4 to 7 | salt bytes 4 to 7, exclusive-or the source identifier |
| 8 to 11 | salt bytes 8 to 11, exclusive-or the rollover count |
| 12 and 13 | salt bytes 12 and 13, exclusive-or the sequence number |
| 14 and 15 | zero at the start, one more for every further 16 bytes of the packet |

[write-up, section 10.5, for the formula; inferred for the table; scratch
check, 2026-12-13: formula and table give the same block]

Only the part after the RTP header is encrypted. Where the header ends when it
has optional parts waits for the RTP standard. (section 36) [write-up, section
10.5]

CommonCrypto does this with mode CTR, its big-endian option, no padding, and
the block as the initialisation vector. CryptoKit's interface has no counter
mode. [Apple SDK header, `CommonCryptor.h`, lines 654, 685 and 691 to 753;
Apple SDK header, the CryptoKit Swift interface; scratch check, 2026-12-13:
CTR mode and block-by-block ECB give the same bytes]

`CCCryptorReset` gives a cryptor a new counter block and keeps its key, so one
cryptor per flow and direction could serve all packets. Apple's header is of
two minds about it: one line allows it for CTR, another says that modes other
than CBC are refused. On a Mac it worked for CTR. Our client checks the
returned status and makes a new cryptor if it is not success; iOS was not
tried. [Apple SDK header, `CommonCryptor.h`, lines 528 to 552; scratch check,
2026-12-13, macOS 27.2.1 on an M4; our choice]

### 22.4 The tag

The last 10 bytes of a protected RTP packet are the tag: the first 10 bytes of
HMAC-SHA1, under the derived tag key, over the packet without its tag,
followed by the rollover count as 4 bytes. (seen) [write-up, section 10.5 and
appendix C.6]

The client checks the tag first and decrypts only what passed. It compares all
10 bytes whatever the first ones are. A packet that fails is dropped without a
word; one failure, or many, never closes the control stream. [our choice;
write-up, section 12, for dropping without closing]

### 22.5 The rollover count and repeated packets

The rollover count is not in the packet. The receiver keeps one for each
source identifier, beside the highest sequence number it has accepted from
that source. (stated) [write-up, sections 10.4 and 10.5]

For each packet the client takes the count that brings the 48-bit number
(count, then sequence number) nearest to the highest one accepted, checks the
tag with it, and only then moves its own state. Repeated packets, and packets
older than the window of section 32, row 61, are dropped. The exact rule of
the standard waits. (section 36) [our choice; write-up, section 10.5, for
dropping repeats]

The first count of a new source is 0. (E39) [inferred: the client is there
from the first packet]

### 22.6 RTCP packets

The write-up says that a protected RTCP packet ends with one extra 32-bit
word: the top bit says whether the packet is encrypted, the other 31 bits
count the packets. [write-up, section 10.5]

It does not say whether that word stands before or after the tag, how long the
tag is, which first bytes stay readable, or how the counter block is made.
**All of it waits for RFC 3711**, and so do our own reports. (section 36)
[write-up, section 10.5, for what it leaves out]

What the client sends on a flow is protected with that flow's key for the way
up. [inferred from section 20.5]

### 22.7 Never the same key twice

Two packets with the same key, source identifier, rollover count and sequence
number are encrypted with the same stream of bytes, and then each gives away
the other. After a size change the Mac starts new sources with new sequence
numbers (section 27). The authors' client sends its old keys again and the Mac
takes them. Ours makes fresh keys in every round, as Apple's viewer does.
(Q56) [write-up, section 10.9, for what both clients do; inferred from section
22.3; our choice]

## 23. From packets to pieces of video

### 23.1 What the client needs from the packet's header

Payload type, sequence number, time stamp, source identifier, the marker bit,
and the place where the payload starts. All positions wait for the RTP
standard (section 36). What the write-up adds:

- Each source counts its own sequence numbers. (seen) [write-up, section 10.4]
- The picture comes from four sources with consecutive identifiers, one per
  strip. (seen) [write-up, section 10.4]
- The time stamp's unit, and what the marker bit means here, are not
  mentioned. (E36) [needs our own observation]
- How the client learns the four identifiers beforehand is not said. Our
  client takes them from the packets that pass their check. [our choice]

There is no picture number anywhere in what is described. The only ordering
field is the 16-bit decoding number of section 23.2. [inferred from write-up,
sections 10.4 to 10.8]

### 23.2 Three shapes of payload

The decrypted payload holds units of HEVC video ("NAL units", each with a
2-byte header of its own). The write-up describes it as RFC 7798 with changes
by Apple. A 16-bit decoding number is in **every** shape, also in every
fragment, and a decoder that follows the published format without the changes
reads the units wrongly. (seen) [write-up, section 10.6]

**One unit.** Any type other than 48 and 49.

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | unit header | keeps it as the unit's first two bytes |
| 2 | 2 | decoding number | takes it out |
| 4 | rest | the unit's content | appends it to the header |

**Several units in one packet.** Type 48.

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | header of the packet, not of a unit | drops it |
| 2 | 2 | decoding number, one for the whole packet | keeps it for all the units, in their order |
| 4 | 2 | length n of the next unit | checks it against what is left |
| 6 | n | the unit, with its own header | passes it on |
| | | the last two again until the packet is used up | |

**A piece of one unit.** Type 49.

| Offset | Size | Meaning | What our client does |
|---|---|---|---|
| 0 | 2 | header of the packet | used to rebuild the unit's header |
| 2 | 1 | fragment byte: first piece, last piece, and the unit's type | |
| 3 | 2 | decoding number | |
| 5 | rest | the piece | joined in order of sequence numbers |

On the first piece the unit's own 2-byte header is rebuilt from the packet's
header and the fragment byte. (seen) [write-up, section 10.6, for all three
shapes]

These wait for RFC 7798: where the type stands in the header, which bits of
the fragment byte are which, how the unit's header is rebuilt bit by bit, how
decoding numbers are compared when they start again from zero. (section 36)
[write-up, section 10.6, for what it leaves out]

Not stated: whether the units inside one packet of type 48 use up one decoding
number or one each. (E38) [needs our own observation]

### 23.3 Putting units in order, and finding the end of a picture

The units of all four sources go to one decoder, in the order of their
decoding numbers. (seen) [write-up, sections 10.6 and 10.7]

A missing packet is found from the sequence numbers of its source, never from
a hole in the decoding numbers, because no source says that these rise by one
per unit. [our choice; inferred]

Apple's decoder wants all units of one picture together (section 25.3). How
the end of a picture is marked is not in the write-up. The candidates are the
marker bit, a new time stamp, and a change of source. (Q48, E38) [needs our
own observation]

When a packet is late, the client waits for it for at most the time of section
32, row 63, then treats it as lost (section 26). [our choice]

## 24. The picture

### 24.1 The format

| Property | Value | Standing |
|---|---|---|
| Codec | HEVC, with the extension profile for other chroma formats | (seen) [write-up, section 10.7] |
| Chroma | 4:4:4, every pixel has its own colour | (seen) [write-up, section 10.7] |
| Depth | 8 bits | (seen) [write-up, section 10.7] |
| Range | full range: decoders give the pixel format `444f`, 8 bits, two planes, full range | (seen) [write-up, section 10.7] |
| Colour matrix and primaries | not mentioned | (E38) [needs our own observation] |
| A High Dynamic Range picture | not mentioned for media. A mode in the display request has a bit for it (section 18.2) | [write-up, section 7.2; needs our own observation] |
| Parameter sets | in the video itself, sent with the key picture at the start and after each size change | (seen) [write-up, section 10.9] |

### 24.2 Four strips

The picture is cut into four horizontal strips of equal size. Each strip is a
picture of its own with its own source identifier. The strip with the lowest
identifier is at the top and the others follow in order. (seen; "equal" and
"lowest is at the top" are our reading of "in order of identifier") [write-up,
sections 10.4 and 10.7]

Identifiers are compared by their distance from the first one, so that a group
that runs past ffffffff stays in order. [our choice]

The strips are **not** independent. A strip may be predicted from pictures
that came from another source. So: (seen) [write-up, section 10.7]

- one decoder for all four, fed in decoding order. Four decoders fail;
- true key pictures come only from the first source. The other three sources
  send only predicted pictures, also right after a key picture;
- a key picture starts afresh for all four strips.

Every size seen had four strips: 3840 by 2160, and the group after a size
change. Whether small pictures also have four is not stated. Our client counts
the sources instead of assuming four. (E38) [write-up, sections 10.7 and 10.9;
our choice]

### 24.3 How high a strip is

The write-up gives two figures that do not fit together without a rule: strips
of 3840 by 544, and four times 540 rows for a picture of 2,160. It says itself
that the exact rule is open (gap). Four times 544 is 2,176, so 16 rows are too
many. [write-up, section 10.7]

| Reading | First row of strip i (0 to 3) | Rows shown |
|---|---|---|
| A: each strip carries 540 rows of picture and 4 of padding | 540 times i | 540 of each |
| B: strips are 544 rows and the last one runs over the edge | 544 times i | 544, 544, 544, 528 |

[inferred]

The two differ by 4 to 12 rows, which is visible as torn lines of text. E38
decides. Until then the client works like this: it takes the strip's size from
the decoder's format description. If four times that height is the pixel
height of the layout, there is nothing to decide. If it is more, it uses
reading A, because the write-up speaks of four times 540 rows. [our choice]

In streams we made ourselves with Apple's encoder, a strip of 540 rows was
reported as 540 by the format description and by the decoded picture, not as a
padded height. [scratch check, 2026-12-13, macOS 27.2.1 on an M4]

Some quarters, for a feeling of the sizes: 1,792 rows give 448 exactly, 1,080
give 270, 2,234 give 558.5, which needs a rule whatever the reading. [scratch
check, 2026-12-13]

The write-up's section on size changes says that the parameter sets and the
decoded pictures have the size of the whole picture, 3144 by 1792 in its
example. That contradicts its section on strips. We follow the strips, because
that section describes decoding in detail. (Q48, E38) [write-up, sections 10.7
and 10.9; our choice]

## 25. Decoding on iOS

### 25.1 The steps

1. **Format.** `CMVideoFormatDescriptionCreateFromHEVCParameterSets` makes a
   description from at least three parameter sets: types 32, 33 and 34, one of
   each or more. It also takes types 39 and 40. The bytes are those of the
   units as they came. It is told the size of the length field to be used in
   the samples, 1, 2 or 4; ours is 4. [Apple SDK header,
   `CMFormatDescription.h`, lines 1260 to 1283]
2. **Session.** `VTDecompressionSessionCreate` with that description.
   `kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder` makes
   it fail when there is no hardware decoder for this very stream; it exists
   since iOS 17. The attributes for the output name a pixel format, an
   IOSurface and Metal. [Apple SDK header, `VTDecompressionSession.h`, lines
   101 to 130; Apple SDK header, `VTDecompressionProperties.h`, lines 154 to
   172]
3. **Sample.** All units of one picture, each with a 4-byte length in front,
   in one `CMBlockBuffer`, wrapped by `CMSampleBufferCreateReady` with the
   description. [Apple SDK header, `CMSampleBuffer.h`, line 436; scratch
   check, 2026-12-13]
4. **Decode.** `VTDecompressionSessionDecodeFrameWithOutputHandler`. Without
   flags the picture has been delivered when the call returns. With
   `kVTDecodeFrame_EnableAsynchronousDecompression` the call may return
   sooner. The flag that lets the decoder hold pictures back,
   `kVTDecodeFrame_EnableTemporalProcessing`, stays off. [Apple SDK header,
   `VTDecompressionSession.h`, lines 225 to 261; Apple SDK header,
   `VTErrors.h`, lines 76 to 101; our choice for the last sentence]

The whole chain was run on a Mac with a 4:4:4, 8-bit stream of our own: format
from the bare parameter sets, samples built from bare units, hardware
required, pictures out. It also worked with the parameter sets left in front
of the key picture's units, and with the same time stamp on every sample.
[scratch check, 2026-12-13, macOS 27.2.1 on an M4]

### 25.2 Will an iPhone do it?

That is the open question that can stop stage A4. (Q44, E40) [needs our own
observation]

- Apple's headers name no 4:4:4 profile for HEVC. The nearest is an encoder's
  4:2:2 profile. Nothing in them says that an iPhone decodes 4:4:4, and
  nothing says that it does not. [Apple SDK header,
  `VTCompressionProperties.h`, line 438; scratch check, 2026-12-13: a search
  of the VideoToolbox and CoreMedia headers for 4:4:4]
- `VTIsHardwareDecodeSupported` takes only the codec, not the profile. "Yes"
  for HEVC says nothing about 4:4:4. Apple adds that a "yes" does not promise
  that the hardware is free. [Apple SDK header, `VTDecompressionSession.h`,
  lines 320 to 331; inferred]
- An M4 Mac does it in hardware. [scratch check, 2026-12-13, macOS 27.2.1]

So the client asks the only question that counts: it creates a session, with
hardware required, for a small 4:4:4 stream that it carries with it, and
decodes one picture. If that fails, High Performance is not offered on this
phone, and the reason is told. The parameter sets of section 34.10 are such a
stream's beginning. [our choice]

The load is four pictures for each one shown: 240 a second at full rate. The
display that stage A3 asks for is shaped like the phone's pane and smaller
than the authors' 3840 by 2160, which makes each of them smaller. [inferred
from section 24.2]

### 25.3 Output

- **Always name the pixel format.** A session that was given none delivered a
  format that is in no header we read (`&8f4`), on the Mac. [scratch check,
  2026-12-13, macOS 27.2.1 on an M4]
- `444f` gives two planes, brightness and colour, and leaves the conversion to
  RGB to our shader. `BGRA` makes VideoToolbox convert. Both came out on an
  IOSurface. [scratch check, 2026-12-13, macOS 27.2.1 on an M4]
- **Neither fits our frame contract.** `RemoteFrameSurface` wants one surface
  for the whole picture, BGRA, with rows of exactly width times 4 bytes. The
  decoder delivers four strips, and for a width of 1,572 its BGRA rows were
  6,336 bytes where the contract says 6,288. The strips have to be drawn into
  one surface, or the contract has to learn a second kind of surface (section
  30). [`RemoteFrameSurface` in `Sources/RemoteCore/RemoteFrame.swift`, lines
  17 to 18; scratch check, 2026-12-13, macOS 27.2.1 on an M4]
- The matrix for the conversion comes from the format description's
  `kCMFormatDescriptionExtension_YCbCrMatrix`; without one, our client uses
  ITU-R 709. Full range is told by
  `kCMFormatDescriptionExtension_FullRangeVideo`, whose absence means the
  narrower range. [Apple SDK header, `CMFormatDescription.h`, lines 788 to
  799; our choice for 709]
- The decoder may still use a picture it has handed out. It must not be
  changed unless the flag `kVTDecodeInfo_ImageBufferModifiable` is set. [Apple
  SDK header, `VTDecompressionSession.h`, lines 73 to 77]

### 25.4 Errors and recovery

| Result | Seen or stated | What our client does |
|---|---|---|
| -17694, reference missing | on the Mac, when the first picture given was not a key picture | asks for a key picture |
| -12909, bad data | on the Mac, when a picture in the middle had been left out, and for every picture after it | the same: it cannot be told from damage |
| -12903, invalid session; -12911, decoder malfunction; -17691, session malfunction | in the header | a new session with the same description, and a key picture |
| -12913, not available now | in the header | the same, twice; then Standard |
| -12906, no decoder found; -12910, unsupported format; -12916, change of format not supported | in the header | Standard, with the reason |
| any other | | a key picture; after the time of section 32, row 68, Standard |

[Apple SDK header, `VTErrors.h`, lines 28 to 73, for the numbers; scratch
check, 2026-12-13, macOS 27.2.1 on an M4, for the first two rows; our choice
for the last column]

After such errors the same session went on correctly with the next key
picture, so it is not thrown away. [scratch check, 2026-12-13, macOS 27.2.1 on
an M4]

A session made for one size did not accept the description of another, and
accepted an equal one. After a size change the client asks
`VTDecompressionSessionCanAcceptFormatDescription` and expects "no". [Apple
SDK header, `VTDecompressionSession.h`, lines 278 to 289; scratch check,
2026-12-13, macOS 27.2.1 on an M4]

None of this has been run on an iPhone. (E40) [needs our own observation]

## 26. Loss, reports and bandwidth

### 26.1 What was seen

The write-up describes two clients that send different packets, and says that
the Mac works with both. (seen for Apple's viewer, stated for the other)
[write-up, section 10.8]

| Purpose | Apple's viewer | The other client |
|---|---|---|
| Report on reception | type 201, with a name packet of type 202 | an empty sender report, type 200 |
| Ask for a key picture | type 192, an old form from the standard for another codec | type 206 with format 4, and type 206 with format 1 for a lost picture |
| Ask for lost packets again | not seen | type 205 with format 1 |
| Say which pictures arrived | type 204, subtype 5, with a number that counts up | type 204, for the same purpose |

The Mac sends sender reports, type 200. (seen) [write-up, section 10.8]

The last row means: the Mac may predict from an older picture that the client
has confirmed, instead of sending a whole key picture. What exactly is
counted, how often it is sent, the four-letter name such a packet carries, and
what the Mac does with it are not known (gap). (Q52) [write-up, section 10.8;
inferred for the meaning]

### 26.2 What waits

**The byte layouts of all these packets wait for their standards** (section
36): RFC 3550 for types 200, 201, 202 and 204; RFC 2032 for type 192; RFC 4585
for types 205 and 206; RFC 5104 for type 206 with format 4. The write-up names
the last three and gives no layout. [write-up, sections 10.8 and 15.2]

Not stated and for observation (E36, E39): how often Apple's viewer reports;
which source identifier the client uses for itself and whether the proposal
announces it; which of the four sources a request for a key picture names;
whether the Mac sends lost packets again at all. [needs our own observation]

### 26.3 What our client does

[our choice, every item; write-up, section 10.8, for the types]

1. A report on each flow once a second, from the start.
2. A request for a key picture, naming the first source, the only one that
   sends key pictures (section 24.2), when: a packet is given up as lost; the
   decoder returns one of the errors of section 25.4; the stream has started
   and no key picture has come within half a second; a new group of sources
   has appeared without one.
3. Not more than one request every 250 milliseconds. First in the old form,
   type 192; if no key picture comes within half a second, also type 206 with
   format 4.
4. No request for lost packets and no confirmation of pictures in the first
   version. Both wait for E39.
5. While a picture is missing, the last whole picture stays on the screen.
   Units that depend on lost ones are still given to the decoder, whose errors
   are expected, unless the next key picture is already there.
6. Reports also go out when nothing is wrong. Silence could make the Mac think
   that the client has gone.

### 26.4 Bandwidth

The write-up describes no message by which the client tells the Mac how much
the network can carry, no rate control, and no figure for the video's bit
rate. What could matter there are the reports of section 26.1 and the unknown
fields of the picture proposal. (Q51) [inferred from write-up, sections 10.3
and 10.8]

What our client can do with what is known, in this order: [our choice]

1. ask for fewer pictures than 60 a second: a media offer with option bits 0
   and 1 clear and a version of 2 or higher (section 20.4). What rate the Mac
   then chooses is not stated; we expect 30 (E39);
2. ask for a smaller display, with a display request (section 18);
3. go to Standard.

It measures for this: packets lost and received per source, the spread of
their arrival, the time from the first packet of a picture to its decoding,
and the age of the picture on the screen. [our choice]

## 27. A new size in the middle of the stream

The session goes on (Q54, E45). The TCP connection, the login, the record keys
and the UDP sockets stay. The client takes the initiative. (seen with Apple's
viewer, and done by another client) [write-up, section 10.9]

| Step | Who | What |
|---|---|---|
| 1 | client | a display request with the new size, in the changeable form (section 18.3) |
| 2 | Mac | a display layout (section 17.1) with the new logical and pixel size |
| 3 | client | a **new media offer**, with a new identifier and new keys |
| 4 | Mac | its media answer, then a new group of four sources, new parameter sets and a key picture |

[write-up, section 10.9; our choice for new keys, see section 22.7]

Points that matter: [write-up, section 10.9, unless a note says otherwise]

- Without step 3 the Mac sends the layout and then no more media. A client
  that forgets it sees the picture freeze. (seen)
- The size in the layout counts, not the size asked for. The Mac has an upper
  limit, 3840 by 2160 pixels on the authors' test display, and answers a
  larger wish with a size of its own. (seen, on one display)
- The pixel size is for decoding and drawing. The logical size is for the
  pointer, by the write-up's word alone (stated; section 15.2). In the
  authors' example the two are 3144 by 1792 and 1572 by 896. (stated)
- The old parameter sets are useless for the new stream. (stated)
- Every display layout also needs the automatic updates message and a full
  update request, or the cursor shape stops changing. That is a separate duty
  (section 11.3). Step 3 is needed only when a size has changed. [write-up,
  sections 8.4 and 8.11]
- A display request that the Mac refused looks like a media fault from here:
  the picture goes on in the old size, or stops. So the first question is
  whether a layout came at all (sections 18.2 and 18.5). [inferred]
- A layout can change without our asking, for instance when somebody changes
  the resolution at the Mac. One section ties step 3 to the client's own wish,
  another to any real change of size. We follow the second: both sizes are
  compared with those the running media was set up for. [write-up, sections
  8.4 and 8.11; our choice]

How the client gets from the old stream to the new one: [our choice]

1. At step 3 it prepares a second set of keys and empty state beside the old
   one. The old picture stays on the screen.
2. A packet whose source is known goes to the set that knows it. A packet from
   an unknown source is checked with the new keys first, then with the old
   ones.
3. When the first picture of the new group has all its strips, it creates the
   new surface, announces the new size, shows the picture, and drops the old
   set.
4. If that does not happen within the time of section 32, row 74, the session
   falls back (section 29.4).
5. While one change is under way, further layouts are only remembered. The
   last one is handled when the change is done.

## 28. Sound (stage A5)

### 28.1 What is known

The gaps in this table are Q57.

| Item | Value | Standing |
|---|---|---|
| Codec | AAC Enhanced Low Delay. One section says "with SBR", another does not | (stated) [write-up, sections 10.3 and 10.4] |
| Packets | RTP, payload type 101, UDP, the port with the control port's number | (seen) [write-up, section 10.4] |
| Protection | the same as the picture's, with the two sound keys | [write-up, sections 10.3 and 10.5] |
| Rate on the wire | about 21 kbit/s, whatever is asked above the floor | (seen) [write-up, section 10.3] |
| Sampling rate, channels, samples per packet | not mentioned | E44 |
| What is in a packet: one block of sound or several, with or without a header in front | not mentioned | E44 |
| Decoder configuration data ("cookie") | not mentioned | E44 |
| Time stamps, and how sound and picture are aligned | not mentioned | E44 |

[needs our own observation, for the last four rows]

### 28.2 What AudioToolbox needs

An `AudioConverter` from the AAC format to linear PCM, fed through
`AudioConverterFillComplexBuffer`. Its input callback hands over one packet at
a time with a packet description, because the packets have different lengths.
After a gap, `AudioConverterReset`. Configuration data, if there are any, go
in as `kAudioConverterDecompressionMagicCookie`. [Apple SDK header,
`AudioConverter.h`, lines 137 to 139, 630 to 646, 749 to 812 and 829 to 872]

What we saw with sound of our own, made and read back by the same machinery:
[scratch check, 2026-12-13, macOS 27.2.1 on an M4]

- The format codes are `aace` for Enhanced Low Delay and `aacf` for the same
  with SBR. `AudioFormatGetProperty` gave both names, and both among the
  formats that can be decoded.
- The encoder made 512 samples per packet at 24,000, 44,100 and 48,000 Hz, in
  both variants.
- The decoder needs no configuration data for these streams, if the input
  format has the sampling rate, the channels and **the number of samples per
  packet**.
- With that number left at 0, the SBR variant came out twice as long and
  almost silent, without any error. With 480 instead of 512, stereo failed
  with "bad data" (`bada`), and one channel played something without an error.
  So the absence of an error does not prove that the number is right.
- Naming the wrong one of the two variants did no visible harm: the same
  loudness and the same length to within 32 samples. A 440 Hz tone has little
  in the high range that SBR is there for, so this does not say that music
  survives it.

iOS was not tried. (E44) [needs our own observation]

### 28.3 Playing it

Playing sound needs the app's audio session, which belongs to the app and not
to this package. The package hands over PCM, or plays through an interface
that the app supplies. [our choice]

### 28.4 How sound is switched off

The sound block in the media offer is not optional: with an empty sound
proposal the media answer is useless and no media comes, no picture either. No
field that says "no sound" is known. (seen) [write-up, section 10.3]

The one way that worked: the bit rate in field 4 of the sound proposal. The
Mac chooses a step from it, and below the lowest step it sends no sound at
all. The authors found that limit at about 5 kbit/s by trying. Apple's viewer
asks for 24,191 bit/s, the Mac's own standard value is 320,000, and everything
above the limit gives the same sound. RTCP packets of about 0.4 kbit/s go on.
(seen and read) (E44) [write-up, section 10.3]

Our client: [our choice]

- Stage A4 already sends a sound proposal, and asks for 1,000 bit/s in
  field 4.
- It opens the sound flow's socket, sends its reports there, and drops what
  comes.
- If sound comes in spite of that, it is not decoded.
- Switching sound on or off during the session is a new round of offer and
  answer (section 27, steps 3 and 4). That this works without a change of size
  is [inferred].

## 29. Errors, and the way back

### 29.1 Five principles

1. Every failure leads to the stage before it or to a sentence that says what
   a person can do, never to an error screen without a way on. The one place
   where a weaker stage is refused is a login (rule 2 of section 4.5). [our
   choice]
2. A refusal is asked about again. It is never answered by another login type
   (section 4.5). [our choice]
3. A mismatch (something these notes do not describe) is logged on the phone
   with the step, the number and the size that did not fit, never with
   content, and never to a server. It leads to a weaker login only on a host
   that has never accepted a better one, and never after our proof has gone
   out. Someone in the path can cause a mismatch at will, so each step down is
   a step he can force: on a new host he gets the password that way, as he
   does with every client that takes type 30 (question 1 of section 37). [our
   choice]
4. A step from an encrypted session to one that is not encrypted is never
   taken without asking (question 2 of section 37). [our choice]
5. Nothing on the wire tells the Mac why we close. (stated) [write-up, section
   12; our choice]

### 29.2 From the greeting to the first records

The steps are those of section 3.1.

| Step | What happened | What the client does |
|---|---|---|
| 1 | the greeting is not `RFB 003.889` | on a new host: connects again with PlusRFB, and the app says that the session is not encrypted. On a host that once accepted 33: fails, section 4.5, rule 2 |
| 3 | the list is empty | shows the Mac's reason |
| 3 | neither 33 nor 30 (nor 36, when built) is offered, but 2 or 1 is | on a new host: PlusRFB, and the app says that the session is not encrypted. On a host that once accepted 33: fails, section 4.5, rule 2 |
| 3 | 33 is missing, and this host once accepted it | fails: section 4.5, rule 2 |
| 3 | 33 is missing on a new host, 30 is there | type 30, with one line of notice |
| 4 | the Mac closes after the type byte and the key request, before the first byte of its key reply | the 15 bytes may have reached it in two pieces (section 5.2), or it does not know the request. The same once more on a new connection; after that as the next row |
| 4, 5 | the key reply or the challenge does not parse, a first field of 0 stands in place of the challenge, or the challenge names another group or other options | nothing derived from the password has gone out. On a host that once accepted 33: fails. On a new host: type 30, with the notice |
| 4, 5 | silence: the key reply or the challenge is not whole within the time of section 32, row 87 | a mismatch. A macOS that does not know the key request could look like this, and nothing derived from the password has gone out. On a host that once accepted 33: fails, and says that this Mac did not answer. On a new host: type 33 once more on a new connection, because a lost packet looks the same; after a second silence type 30, with the notice |
| 5 | in place of the challenge comes a login frame with nothing in it, or a first field of 1 to 5, or the Mac closes | "the Mac did not accept this account". No other login (section 4.5, rule 4) |
| 5 | silence after our proof, or at any step of type 30 | fails, and says that this Mac did not answer. No other login is tried, and the password is not called wrong: a Mac holds a refusal back, for about one second in the two cases we saw, and perhaps for longer after several (section 5.9, Q6) |
| 5 | the host wants more rounds than the limit | fails with a sentence that says so. No fallback: a host that asks this for type 33 is not to be given the password under type 30 |
| 5 | our proof is answered by a login frame with nothing in it, which is a Mac's refusal (section 5.9), by a first field of 1 to 5, or the Mac closes | "refused", at once; asks for the name and the password again, because nothing says which of them was wrong |
| 5 | our proof is answered by something else that is not a login frame with the four blocks of section 5.9 | a mismatch: fails, and says that this Mac's answer was not understood. The password is not called wrong, and no other login is tried |
| 5 | the Mac's proof is wrong, is not 64 bytes long, or is left out (a first field of 0) | fails, with a sentence that this host could not prove that it knows the account. No fallback |
| 6 | the Mac's proof was right, and SecurityResult is not 0 | "refused", with the reason if one comes within two seconds (rfb.md, section 3.8) |
| 7 | ServerInit is outside the limits | fails |
| 9 | a status notice comes in the clear, before the key change | passes over it and goes on waiting, within row 15 of section 32 (section 3.3) |
| 9 | another message than these two, more notices than that row allows, or no key change within 10 seconds | closes. The session is never continued in the clear |
| 11 | a bad record | closes, logs in again once. If it happens again at the same counter: the next row |
| 9, 11 | the encrypted session cannot be had on this host | the app may offer PlusRFB, which is not encrypted. It asks first (question 2 of section 37) |
| 12 | no display layout within 1 second of the follow-up | goes on with the size of ServerInit and sends no host scale (section 3.1, step 15) |
| 15 | no layout and no DesktopSize within 3 seconds of the host scale | arms with the size it has; the overlay says that the Mac did not change the size |
| 17 | no picture within 10 seconds of the first request | the way back of section 29.3 (section 32, row 81) |
| any | the connection closes | a failure of the attempt, with the step it happened in |

(stated) [write-up, section 12, for closing on an empty list, on no usable
type, on a broken login message, on a result other than 0 and on a bad record;
our choice for everything else]

The write-up also asks to ignore message types and encodings one does not
know. Plain RFB cannot (rfb.md, section 2.4); records make it possible for
messages; for encodings it depends on whether the rectangle says how long it
is. Section 10.3 sorts them. (stated) [write-up, section 12; inferred]

### 29.3 In a Standard session

The write-up's authors want a client to survive every unknown type, field and
encoding and to close only when a record is damaged. We agree where the stream
stays in step, which is what section 10.3 sorts out. Where it does not, going
on only draws rubbish. [write-up, section 12; our choice]

When a session ends for a reason of sections 10 to 18, the way back has two
steps:

1. A new encrypted session with the smallest set: no display request, no
   clipboard watch, and only the encodings 6, 1 and 0. A Mac has sent a whole
   screen to exactly this set (section 33.7). It has no cursor shape and no
   display layout, so it draws an arrow of its own and takes its size from
   ServerInit, and it has nothing in it that Apple added to the pictures.
2. If that ends the same way, plain RFB. It is not encrypted. A host that
   sends rubbish could otherwise push a user out of an encrypted session
   without his knowing, so the app asks first (section 29.1, rule 4).

What was out of bounds goes to the overlay and stays on the phone: the number,
the size and the place, never content. Nothing is reported to the Mac or to
anyone else. [our choice; write-up, section 12, also advises against telling
the other side]

### 29.4 From High Performance back to Standard

The write-up says that a client whose media fails carries on with rectangles.
One place makes it a duty, another a recommendation. Neither says **how**: no
message is named that ends media and brings the rectangles back. (Q50, E43)
[write-up, sections 11.3 and 12]

Our client therefore has two ways back: [our choice]

- **Nothing has switched yet.** Standard is running the whole time while media
  is being proposed. The client drops its UDP sockets and stays where it is.
- **Media was on the screen.** The client first asks for a full update on the
  control stream. If no rectangle comes within two seconds, it connects again
  with the same credential and does not propose media. The last picture stays
  on the screen meanwhile. The person sees a short pause and a changed mode,
  not an error.

| What happened | How the client knows | What the mode line says (the app may word it) |
|---|---|---|
| The path is an SSH forward | from the start | High Performance needs a direct connection; using Standard |
| The phone cannot decode the format | the test of section 25.2 | This iPhone cannot decode High Performance video; using Standard |
| The Mac did not answer the media offer | 5 seconds without one | This Mac did not offer High Performance; using Standard |
| It answered, and no packet came that passes its check | 5 seconds after the answer | High Performance needs UDP ports 5900 and 5901; using Standard |
| Packets came and none passed its check | the same, with a count of failures | High Performance did not start (protocol change); using Standard |
| Packets passed, and no picture could be decoded | 5 seconds after the first one | High Performance video could not be read; using Standard |
| Media worked and stopped | 5 seconds without a valid packet while the control stream lives | High Performance stopped; using Standard |
| Decoding fails again and again | section 32, row 68 | The same as "could not be read" |

[our choice]

After a fallback the client does not try media again in the same connection.
The app can keep the reason per host and try again at the next connection.
[our choice]

A still screen may also send no packets. Whether the Mac's reports go on then,
and how often, decides whether five seconds is right for "stopped". (E39)
[needs our own observation]

## 30. What the early stages must leave room for

So that A4 can be added without rebuilding them. [our choice, every row,
unless a note says otherwise]

| # | Where | What |
|---|---|---|
| 1 | Transport | The stream interface of PlusRFB hides on purpose what carries the bytes. PlusARD needs two more facts from it: whether the path is direct, and which address TCP really reached. [`RemoteByteStream` in `Sources/PlusRFB/Transport/RemoteByteStream.swift`, lines 5 to 9] |
| 2 | Reading messages | A message 28 from the Mac is skipped by the end of its record, whatever its size, and logged. It never ends the session. Every other unknown type follows the rule of section 10.3 |
| 3 | Reading rectangles | Encoding 1010 is skipped by its 2-byte length, also while we do not list it (section 20.1) |
| 4 | The encoding list | It is data, not code. Stage A2 leaves 1010 out until stage A4 can follow it up. Numbers and order are logged |
| 5 | Sending | One writer owns the record counter and the cipher state. Messages of up to 33 KB (two proposals of 16 KiB) can be sent at any time, in between keys and pointer events, without splitting them |
| 6 | Viewer description | The numbers and the bits of the viewer description are a table that can be changed (section 7.2). Nobody knows what bits 21, 30, 31, 32, 35 and 81 mean; one of them may matter to media [write-up, section 5.5; own capture, 2026-12-13, Apple's viewer logged in, for bit 21] |
| 7 | Display layout | The reader of the display layout keeps **both** sizes and hands them on. It does not simply resize the framebuffer. Arming again (section 11.3) is one duty, "the size has changed" is another, and stage A4 hooks into the second |
| 8 | Display request | It can be sent in the middle of the session, and the changeable form is there (section 18.3) |
| 9 | Pointer | The cursor shape is drawn by us, from the first version on. The size that positions are counted in is one value (section 15.2). Both stay the same during media |
| 10 | Picture source | The frame sink is told one source. Rectangles and video must be able to take turns behind the same source, with `framebufferDidChange` for the new surface, and without `detach` in between. The last picture stays until the first one of the other kind is complete |
| 11 | Frame contract | `RemoteFrameSurface` knows one BGRA surface with exact rows. Before its interface is declared settled, decide whether A4 draws its strips into such a surface or whether the contract gets a second kind: several strips, brightness and colour in two planes, with range and matrix. (section 25.3) |
| 12 | Mode and reason | `RemoteConnectionState` has no place for "which mode, and why not the better one". The backend interface needs an event for it, now, because stage A2 already falls back to plain VNC. [`Sources/RemoteCore/RemoteConnectionState.swift`, lines 5 to 16] |
| 13 | Statistics | `RemoteUpdateStats` is made for updates with rectangles. Leave room for packets received, lost, repaired and refused, for the number of key pictures asked for, and for the age of the picture |
| 14 | Credential | It stays available, in memory that is wiped, for one silent reconnect (section 29.4) |
| 15 | Keeping Standard alive | The updates of stage A2, automatic or by request, can be paused and started again by a call, without a new connection |
| 16 | Crypto helpers | AES, HMAC-SHA1, random bytes and a comparison without early exit in one place that A4 can use too |
| 17 | Imports | `scripts/check-package.sh` does not allow VideoToolbox, CoreMedia, CoreVideo, Metal, AudioToolbox or Security yet. Each is added in the commit that needs it. [`scripts/check-package.sh`, line 38] |
| 18 | Our own relay | A program for the bench that ends the login on both sides and writes down the control stream in the clear. It is the only way we know to read Apple's proposals (E37), and it is made of the parts of stage A1: build the login and the record layer so that they also run in the host's role, in the tests. A throwaway version outside the package did this for a whole Standard session (section 33.8) [own capture, 2026-12-16, Apple's viewer in a Standard session] |

## 31. Where the sources disagree

Contradictions inside the write-up, and between the write-up and another
source; and, in the last row, between a published standard and what a Mac
does. Where two places of the write-up are named, both statements are its
own.

| # | Subject | One statement | The other | What we follow |
|---|---|---|---|---|
| 1 | type 30's prime | 1,024 bits, generator 2 [write-up, section 4.2.3] | 4,096 bits, generator 5 [own observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac, version not read] | the wire |
| 2 | type 30's cipher mode | CBC from zeros [write-up, sections 4.2.3 and 13.1] | ECB [community RFB specification, "Diffie-Hellman Authentication"; a remark in write-up, section 4.2.3] | ECB. A Mac has accepted it (section 6.3) [own observation, 2026-12-13, a type 30 login] |
| 3 | which logins the authors' Mac offered | four [write-up, section 4.1.3] | type 33 only [write-up, "Change Log"] | our own lists: four |
| 4 | the size of the encryption request | 8 bytes by its fields [write-up, section 5.6] | 12 bytes as recorded [write-up, section 5.6] | the recorded bytes |
| 5 | command 2 of that message | stops encryption [write-up, section 5.6] | is part of every start [write-up, sections 5.4 and 9] | send it where it was recorded, there and by us: behind the key change (section 3.2) |
| 6 | clear messages that are late | stay in the clear [write-up, sections 5.4 and 9.1] | may go into records [write-up, section 3.3] | the wire: the follow-up is the one clear message behind the key change (section 3.2) [own capture, 2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first session] |
| 7 | the key that opens a second key change | the session key before it [write-up, section 6.2.1] | one lasting key [write-up, section 6.2.1] | both are tried |
| 8 | a key change that cannot be opened | close [write-up, sections 6.2.1 and 12] | it cannot be noticed [inferred] | the first record's digest |
| 9 | whether filler is protected | no [write-up, section 13.6] | the digest covers it [write-up, section 6.4.5] | it is covered, and not looked at |
| 10 | how sure type 33 is | checked byte for byte [write-up, section 4.2.4] | its arithmetic could not be checked [write-up, section 4.2.4.6], and the test vectors in its appendix are empty | layouts as seen, with the correction of row 43; arithmetic as a Mac has accepted it, with the correction of row 44 (section 5.7) |
| 11 | the key reply | described with its offsets [write-up, section 4.2.4.1] | called a gap [write-up, section 13.2] | described. The wire agrees (section 5.4) |
| 12 | type 36's first message | given byte by byte [write-up, section 4.2.6] | called a gap in the same place [write-up, section 4.2.6] | unproven |
| 13 | an update without a request, with an encoding nobody listed | what the Mac does [write-up, section 6.1] | not allowed in RFB [RFC 6143, sections 3 and 7.5.2] | the Mac |
| 14 | a list with no types | close [write-up, section 3.2] | a reason follows [RFC 6143, section 7.1.2] | read the reason, then close |
| 15 | adaptive tiles: codes | the eight commands are numbered 0 to 7 | which 3-bit code is which command is a gap [write-up, section 8.9.4, both] | no decoder, section 12.6 |
| 16 | adaptive tiles: the two streams | commands, then data | brightness, then colour [write-up, section 8.9.4, both] | open |
| 17 | 8-bit picture | 8 bits a pixel [write-up, section 8.9.1] | two pixels in a byte [write-up, section 8.9.3] | not listed |
| 18 | display layout: the fields after the version | four sizes of their own (from a live Mac) | none (from the server's code); and, in a third place, the rectangles of the first display [write-up, section 8.4, all three] | sizes are there, and the first display's two rectangles repeat them: seen, section 17.1 [own capture, 2026-12-16, Apple's viewer in a Standard session] |
| 19 | display request: rotation field | 0 is normal, nothing depends on it [write-up, sections 7.1 and 11.1] | must be 7 for a display that can change [write-up, sections 7.3 and 10.9]; the empty slot for a test vector of this message expects 7 too [write-up, appendix C.4] | 7 with the changeable form, else 0 |
| 20 | display request: flags and kind of Apple's viewer | 0 and 0 [write-up, section 7.1] | 1 and 4, in every request [write-up, section 7.3] | 1 and 4 for stage A3 |
| 21 | host input source: the 4-byte field | repeats the client's value; or its bits are unknown [write-up, sections 8.2 and 8.6] | whether typing is protected [write-up, section 8.6] | the second; nothing depends on it |
| 22 | automatic updates: the 2 bytes at offset 2 | a version | a switch [write-up, section 8.11, both] | always 1 |
| 23 | pointer position | in framebuffer pixels [RFC 6143, section 7.5.5] | in the logical size [write-up, section 10.9] | the second, until E13 |
| 24 | key and pointer events | RFB's, unchanged [write-up, sections 8.1 and 8.3] | a sealed form, message 16, is listed as belonging to a running session [write-up, section 8.2] | RFB's |
| 25 | clipboard from the Mac | comes by itself with the watch on [write-up, section 8.12] | a notice, a request, then the data [write-up, section 8.2.1] | accept both, ask for nothing |
| 26 | pasteboard data: who sends it | the Mac | the routine's name suggests that the Mac receives it [write-up, section 8.2.1, both] | E18 |
| 27 | unknown message | ignore it and go on [write-up, section 12] | cannot be stepped over [rfb.md, section 2.4] | skip by record, section 10.3 |
| 28 | host scale: when | between the first encrypted messages [write-up, section 8.2] | those are two, and it is not one of them [write-up, section 6.5] | the first: Apple's viewer sent it as its third record of a Standard session [own capture, 2026-12-16, Apple's viewer in a Standard session]. Ours sends it after the first layout (section 17.3) |
| 29 | which bits of the viewer description count | only bit 20 [write-up, section 5.5] | the sign of life depends on a mask of the viewer's [write-up, section 8.2.1] | nothing depends on it; section 7.2 |
| 30 | extra keysyms: first field | a count, 20 | it equals the number of bytes that follow [write-up, section 8.5; inferred] | a length, as seen: 20 bytes followed it [own capture, 2026-12-16, Apple's viewer in a Standard session] |
| 31 | where the media offer is described | in the section on HEVC [write-up, sections 3.4, 8.2, 8.8 and 10.2, which all send the reader there] | in a section of its own [write-up, section 10.3] | the second |
| 32 | the first bytes of the media offer | a 2-byte number [write-up, section 10.3] | a 1-byte type, as in other messages [write-up, sections 8.2 and 10.3] | 1 byte and a filler (E37) |
| 33 | the size of decoded video pictures and of the parameter sets | that of a strip [write-up, section 10.7] | that of the whole picture [write-up, section 10.9] | a strip (E38), section 24.3 |
| 34 | the height of a strip | 544 rows [write-up, section 10.7] | four times 540 rows make the picture [write-up, section 10.7] | reading A of section 24.3, until E38 |
| 35 | when a new media offer is due | after a change of size that the client asked for [write-up, section 8.4] | after any real change of size [write-up, section 8.11] | after any |
| 36 | the sound's codec | AAC Enhanced Low Delay [write-up, section 10.3] | the same with SBR [write-up, section 10.4] | open (E44); either decoder read the other in our check, section 28.2 |
| 37 | the sound's bit rate | what is asked for selects a step [write-up, section 10.3] | there is only one step, while the Mac's standard value is 15 times what arrives [write-up, section 10.3] | no conflict in effect: above the floor or below it |
| 38 | falling back to rectangles | a duty [write-up, section 11.3] | a recommendation [write-up, section 12] | we always fall back |
| 39 | identifiers in the media offer | one for the session and its calls together [write-up, section 10.3] | one for the session and another for the calls [write-up, section 10.9] | one; the Mac derives the rest |
| 40 | the media ports | they follow from the control port [write-up, section 10.4] | the media announcement names them [write-up, section 8.8] | the first (E36) |
| 41 | what a Mac needs for High Performance | Apple silicon and macOS 14 or later (the work plan for this client) | the write-up names neither a chip nor a version | open (Q49); the client finds out by trying |
| 42 | type 33: when the key request goes out | before the step in which the type byte is sent [write-up, section 4.2.4.1] | behind the type byte and in one piece with it [own capture, 2026-12-13, Apple's viewer and a Mac] | the wire, section 5.2 |
| 43 | type 33: the frame of what the Mac sends | a 1-byte step number and two 4-byte counts, 13 bytes in front of the payload [write-up, section 4.2.4.4] | a 4-byte number, a 2-byte count and a 4-byte count behind the first field, 14 bytes in front of the payload; 10 bytes in all for a refusal [own capture, 2026-12-13, Apple's viewer and a Mac] | the wire, section 5.6 |
| 44 | type 33: the generator in our proof | digested without being lengthened, as the formula is written [write-up, section 4.2.4.6] | lengthened to 512 bytes. The Mac refused the first form and accepted this one [own observation, 2026-12-13, our first session] | the Mac, section 5.7 |
| 45 | the viewer description between its version and its bits | a 2-byte number for the program, then texts with versions [write-up, section 5.5] | seven numbers of 4 bytes and no text [own capture, 2026-12-13, Apple's viewer logged in] | the wire, section 7.2 |
| 46 | where SetEncodings goes | in a record, behind the display request [write-up, sections 6.5 and 9.1] | in the clear, right behind the control mode and before the key change; in a Standard session once more as a record [own capture, 2026-12-13, Apple's viewer logged in; own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-13, our first session] | the wire, section 3.1. Each may be right for its kind of session |
| 47 | whether every client has to send a display request | it is a duty of each kind of client [write-up, section 11.1] | Apple's viewer sends none in a Standard session, and six sessions of ours without one brought pixels [own capture, 2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-13, our first session; own observation, 2026-12-13, a whole screen; own observation, 2026-12-16, our automatic updates] | left out in stage A2 (section 3.4) |
| 48 | automatic updates: which display | `ffffffff`, from both clients that were watched [write-up, section 8.11] | 0, from Apple's viewer in a Standard session [own capture, 2026-12-16, Apple's viewer in a Standard session] | 0, which our own program sent too and was answered (section 11.2). Each may be right for its kind of session |
| 49 | the number of the sign of life | 12, about every 2.1 seconds [write-up, section 8.2.1] | 4, about every 2.1 seconds when nothing else is sent, 19 times in 54 seconds; no 12 at all [own capture, 2026-12-16, Apple's viewer in a Standard session] | every status notice counts as a sign of life (section 10.5) |
| 50 | a display's place in the layout | x, y, width, height [write-up, section 8.4] | the height before the width [own capture, 2026-12-16, Apple's viewer in a Standard session] | the wire; the first two read as y, x, until a second display shows them (section 17.1) |
| 51 | the end of an adaptive tiles rectangle | the bytes `6d 76 73` [write-up, section 8.9.4] | 9 of 272 rectangles end so [own capture, 2026-12-16, Apple's viewer in a Standard session] | no check by it (section 12.6) |
| 52 | the arithmetic of type 33 | the standard formulas [write-up, section 4.2.4.6] | the SRP standard has another K, writes g short in the proof, and has a name in two formulas [RFC 5054, section 2.6; RFC 2945, section 3] | the Mac, which agrees with neither in full (section 5.12) |
| 53 | ZRLE's compact pixel at a depth of 32 | 4 bytes, the whole pixel [RFC 6143, section 7.7.5] | 3 bytes, at a depth of 24 and of 32 alike, on one Mac [own observation, 2026-12-16, our start] | a depth of 24, where both say 3 bytes (section 12.2) |

Our own observations contradict the write-up in twelve rows, 1, 2, 42 to 47
and 48 to 51, and in no other; row 52 sets the write-up beside the published
standard, and row 53 a Mac beside RFC 6143. They do not reach far. On two Macs
we have read the greeting and the list of logins. On one of them we have seen
type 30 and type 33 to their end, twenty encrypted sessions of our own, and
one whole Standard session of Apple's viewer in which nobody typed or pointed.
[rfb.md, section 15.1; own observation, 2026-12-13, macOS Screen Sharing on an
Apple silicon Mac, version not read; own capture, 2026-12-13, Apple's viewer
and a Mac; own capture,
2026-12-13, Apple's viewer logged in; own observation, 2026-12-13, our first
session; own observation, 2026-12-13, a whole screen; own observation,
2026-12-13, a type 30 login; own capture, 2026-12-16, Apple's viewer in a
Standard session; own observation, 2026-12-16, our automatic updates; own
observation, 2026-12-16, our start]

## 32. Limits our client sets

The write-up gives no limit for anything a Mac sends, except that a record's
size is a multiple of 16 and where a row says so. Every number here is ours,
in the manner of rfb.md, section 19, whose rows 1 to 5, 7, 8, 11 to 13, 24,
25, 28, 29 and 33 to 35 hold for PlusARD too. Nothing is allocated, and no
loop bound is taken, from a value that has not passed its row. One numbering
runs through all the tables. [our choice, every row]

What "beyond it" says:

- **mismatch**: the attempt ends as section 29.1, rule 3, says.
- **bad record**: section 9.4.
- **end**: the session is closed, the reason is shown in the overlay, and the
  way back of section 29.3 begins.
- **drop**: this packet or message is ignored and counted. A bad media packet
  never closes the control stream, because anybody on the path can send one.
- **fall back**: section 29.4.

[our choice]

### 32.1 The login, the messages in the clear and the records

| # | Value from the Mac | Bound | Beyond it |
|---|---|---|---|
| 1 | number of login types | the field's own range, 255 |  |
| 2 | first field of the key reply | 8 to 2,048 | mismatch |
| 3 | size of the key in it | at least 1, at most that field less 6 | mismatch |
| 4 | the RSA key | one the system accepts, of 2,048 to 4,096 bits | mismatch |
| 5 | first field of a login frame | 6 to 4,096. The largest real one is 1,165 | 1 to 5: a refusal. 0: in place of the challenge a mismatch, after our proof a missing proof, which fails as a wrong one (all section 5.9). Otherwise mismatch |
| 6 | c and p, the two counts in a login frame | c is the first field less 6, at least 4 unless the first field is 6; p is c less 4 | a frame of 6 bytes with c of 0: a refusal (section 5.9). Otherwise mismatch |
| 7 | each block inside a payload | ends within the payload. Bytes left over are dropped and logged | mismatch |
| 8 | N | 512 bytes, equal to the constant of section 5.6 | mismatch |
| 9 | g | 1 to 512 bytes, the value 5 | mismatch |
| 10 | salt | 16 to 255 bytes | mismatch |
| 11 | B | 1 to 512 bytes, above 1 and below N less 1 | mismatch |
| 12 | rounds | 1 to 5,000,000. At the limit the stretching takes about four seconds on an M4 Mac | fails: "asks for too much work" |
| 13 | option text | at most 1,024 bytes, printable ASCII, with the two items of section 5.6 | mismatch |
| 14 | the Mac's proof | 64 bytes, equal to the value we computed | any other size or value: fails as a wrong proof |
| 15 | messages in the clear after ServerInit | the key change, with one rectangle; before it at most 16 status notices (message 20), each with at most 256 bytes behind its length field (section 3.3) | mismatch |
| 16 | time from our last clear byte to the whole key change | 10 seconds | section 29.2 |
| 17 | record size c | a multiple of 16 from 32 to 65,520 | bad record |
| 18 | content size b | at most c - 22. A b of 0 is accepted and means nothing | bad record |
| 19 | filler | not checked; more than 15 bytes is logged once |  |
| 20 | a record's counter | 4,294,967,295. The record after it is not read | closes, connects again |
| 21 | key changes in a session | the first; a second is not followed (section 8.2) | closes, connects again |

After our proof a mismatch in rows 5 to 7 is the same mismatch, with one
difference: no other login may follow it (section 29.1, rule 3). [our choice]

The 20 seconds of rfb.md, section 19, row 34 (from connected to ServerInit)
count neither the time a person takes to type nor the arithmetic. Within them
each answer of the login has a limit of its own (row 87). How long a Mac waits
for a name or a password is not known; after a refusal the one we saw kept the
connection open for more than a minute. Both are therefore asked for before
the connection is made, when none is saved. (Q15, E1) [our choice; own
capture, 2026-12-13, Apple's viewer and a Mac, for the minute; needs our own
observation]

### 32.2 The Standard session

| # | Value from the Mac | Bound | Beyond it |
|---|---|---|---|
| 22 | framebuffer size, from ServerInit and every display layout | each side 1 to 16,384, at most 40,000,000 pixels | ask for the main display alone if there are several, once; else end |
| 23 | a picture rectangle | inside the framebuffer as it is at that point of the stream | end |
| 24 | zlib picture, compressed bytes | 8 times the pixels, plus 1,024 | end |
| 25 | zlib picture, decompressed bytes | exactly 4 times the pixels | end |
| 26 | encodings 0, 1, 16 | rfb.md, section 19, rows 7, 8, 11 and 12 | end |
| 27 | cursor width and height | 1,024 each | end, when n is not 0; ignored when n is 0 |
| 28 | cursor, compressed bytes | 10 times the pixels, plus 1,024 | end |
| 29 | cursor, decompressed bytes | exactly 5 times the pixels | the shape is dropped, the session goes on |
| 30 | cursor hot spot | inside the image | moved to the nearest point inside |
| 31 | kept cursor shapes | 256, and 32 MiB together | the one used longest ago is forgotten; if the Mac asks for it later, the last shape stays |
| 32 | display layout length | what its 2 bytes can say, so at most 1,169 displays; 16 are kept | the rest is read and dropped |
| 33 | display layout shorter than 10 bytes, or not 20 plus a multiple of 56 |  | shorter: dropped and noted. Uneven: the whole displays are used |
| 34 | host input source, name | what is left in the rectangle; 1,024 bytes kept | dropped |
| 35 | extra keysyms | what the length allows; 16 kept | dropped |
| 36 | host model | section 10.6; 256 bytes of the name kept | dropped |
| 37 | status notice length | what its 2 bytes can say | read and dropped after the first 4 bytes |
| 38 | pasteboard data | rows 43 to 50 | rows 43 to 50 |
| 39 | unknown messages | at the start of a record, at most 4,096 bytes, 16 in a session (section 10.3) | end |
| 40 | unknown rectangle | section 10.3. A rectangle 1101, which we list and cannot read, counts with the unasked 1011s under row 41's bound | section 10.3; beyond row 41's bound, end |
| 41 | adaptive tiles, unasked | 4-byte length at most 8 times the pixels, plus 1,024: read and dropped, then one request for the whole screen; at most 3 in a row with no picture between them | end |
| 42 | encodings 1000 to 1002, unasked |  | end: where they stop is not known |

### 32.3 The pasteboard data

u and n are the two sizes of section 16.4.

| # | Value from the Mac | Bound | Beyond it |
|---|---|---|---|
| 43 | n | top bit clear | end the session: out of step |
| 44 | u | 16 MiB | the n bytes are read and dropped; the clipboard event is lost and noted |
| 45 | decompressed bytes | exactly u | the clipboard is dropped, the session goes on |
| 46 | items | 64 | the rest is not read |
| 47 | one name | 1,024 bytes | the clipboard is dropped |
| 48 | other names of one item | 64 | the clipboard is dropped |
| 49 | the text handed on | 1 MiB | the text is dropped, not cut |
| 50 | any length inside the list | what is left of the list | the clipboard is dropped |

### 32.4 High Performance and sound

Every number here can change when a real session has been seen. [our choice]

| # | Value from the Mac | Bound | Beyond it |
|---|---|---|---|
| 51 | length of the announcement rectangle (section 20.1) | the field's own range; read and skipped. Below 10 nothing is read from it | skip |
| 52 | length of a media answer | at most the record that holds it; the block lengths in it must add up to it exactly | log, take nothing from it |
| 53 | a proposal in the answer, unpacked | 64 KiB of output; at most 8 levels deep; at most 256 fields | log, take nothing from it |
| 54 | media answers | one for each offer we sent, and 4 more in a session | ignore the rest |
| 55 | ports named by the Mac | used only with the Mac's own address, and only from 1,024 up | ignore |
| 56 | UDP packet | at least the header, 1 byte of content and the 10 of the tag (the header's smallest size waits for the RTP standard); at most 9,216 bytes | drop |
| 57 | payload type | 100 and 101 on their own flow, and the RTCP types of section 21.1 | drop |
| 58 | sources | state is made only after a packet has passed its check; 8 for the picture and 2 for sound in one set of keys | drop |
| 59 | sets of keys in use | 2, the old and the new one | a third round waits |
| 60 | work for packets that fail | 2 checks per packet. Failures are counted and do nothing else | drop |
| 61 | age of a packet | not more than 1,024 sequence numbers behind the newest of its source | drop |
| 62 | jump ahead | any. More than 1,024 ahead throws away what was waiting and asks for a key picture |  |
| 63 | waiting for a late packet | 50 milliseconds. Together 4,096 packets or 8 MiB, whichever comes first | treat as lost |
| 64 | one unit put together from pieces | 4 MiB | drop the unit, ask for a key picture |
| 65 | one picture of one strip | 64 units, 4 MiB | the same |
| 66 | parameter sets | 4 KiB each; 16 in all | drop the set |
| 67 | size of a strip, before a decoder is made | width equal to the layout's pixel width; height between a quarter of the pixel height and that plus 64 rows; the layout itself within the framebuffer limits of `rfb.md`, section 19, row 5 | fall back |
| 68 | decoder errors | 2 seconds in a row without one decoded picture, with requests going out | fall back |
| 69 | pictures in the decoder | 8; new ones wait | no error |
| 70 | layouts that change the size | one round at a time, at most one a second; after 10 in one minute the size stays | Standard for the session |
| 71 | sound packet | 2,048 bytes | drop |
| 72 | sound waiting to be played | 200 milliseconds; the oldest goes first | no error |
| 73 | every count and length inside an RTCP packet | within the packet; at most 32 blocks; at most 1,500 bytes in all | drop |
| 74 | a new size that was agreed | 5 seconds until its first whole picture | fall back |

Row 65 in figures: key pictures of strips of 3840 by 540, made by Apple's
encoder from a busy pattern with no rate limit, took about 330 KB; those of
1,920 by 270 about 79 KB. [scratch check, 2026-12-13, macOS 27.2.1 on an M4]

### 32.5 What the client itself never exceeds

| # | What | Bound |
|---|---|---|
| 75 | account name, types 33 and 36 | 1 to 234 UTF-8 bytes, no zero byte (type 30: 63, rfb.md, section 19, row 4) |
| 76 | password, types 33 and 36 | 1 to 1,024 UTF-8 bytes, no zero byte |
| 77 | the content of one record | 65,498 bytes |
| 78 | answers to display layouts | four in a second; three in a row for the same layout with no picture between, and then one a second. An answer held back waits; it is never dropped (section 11.3) |
| 79 | display requests | one without an answer at a time, at most two in a second |
| 80 | time for a display layout after a display request or a display choice, and for a layout or DesktopSize after a host scale | 3 seconds |
| 81 | time to the first picture after the first request | 10 seconds, then the way back of section 29.3 |
| 82 | ClientCutText | 65,490 bytes of text after conversion, so that it fits in one record (section 16.2); a longer text is refused |
| 83 | wheel steps in one call | 64 on each axis |
| 84 | requests for a key picture | one every 250 milliseconds |
| 85 | reports | one a second on each flow, and those of row 84 |
| 86 | a media offer | proposals of at most 16 KiB each, so that it fits one record |
| 87 | waiting for one answer of the Mac during a login, from our last byte to the last byte of the answer. Our own arithmetic does not count | 5 seconds for the key reply, for the challenge and for the four values of type 30; 10 seconds for what follows our proof or the credential of type 30. Beyond it: section 29.2 |
| 88 | time for the first display layout after the encryption follow-up, before the host scale is decided | 1 second. It came after 3 thousandths of a second to Apple's viewer and after about 0.01 seconds in our two starts with 1101 listed; to lists without 1101 it never came (section 3.4) |

## 33. Our own observations and checks

### 33.1 Two Macs: the greeting, the list of logins, and the opening of type 30

The first Mac is the one of rfb.md, section 18.1: macOS 27.2.1, over loopback,
greeting and list only. The second was asked on 2026-12-13 over a private
tunnel. Its Screen Sharing had been turned on for these tests, and its macOS
version was not read. Three connections were made to it. Each answered the
greeting with 3.8 and read the list; one closed there, and two chose type 30,
read its four values and closed. No credential was sent.

| What | Seen on the second Mac |
|---|---|
| greeting | `RFB 003.889`, on every connection |
| login types, in its order | 30, 33, 36, 35, on every connection |
| type 2 | not on the list. That the option for viewers with a VNC password is off there is what its owner said as far as he knew; that this is the reason is our inference |
| type 30, generator | 5 |
| type 30, key size | 512 bytes. The prime has 4,096 bits and is odd |
| type 30, the Mac's public value | above 1 and below the prime less 1, on both connections |
| type 30, the prime | the same on both connections. The first 16 hexadecimal digits of its SHA-256 digest are `4ee95187682bcb23` |

[own observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac,
version not read]

To see it again: on a Mac with Screen Sharing on, connect to port 5900, answer
3.8, read the count and the types; then send the byte `1e`, read the two
2-byte numbers and twice the key size, and close. The list depends on the
Mac's settings. [rfb.md, sections 15.2 and 18.1]

### 33.2 Checks behind the login and the records

All on 2026-12-13, on macOS 27.2.1 on an Apple M4, with names, passwords and
keys we made up. No connection was made to any host.

| What | How to do it again |
|---|---|
| The sizes of the login messages (section 5.3) | Add up the blocks of sections 5.6, 5.8 and 5.9 with the real sizes: 678, 682 and 1,076 for our proof; 1,155, 1,159 and 1,165 for the challenge; 88, 92 and 98 for the Mac's proof. The recordings have the same nine numbers |
| The RSA key in DER form, and the largest text it takes (sections 5.4 and 5.5) | Make throwaway key pairs of 2,048 and 4,096 bits, give `SecKeyCreateWithData` the DER form whole, a byte short and a byte long, encrypt 245 and 246 bytes, and decrypt with a separate library. Then give it the key out of the recording of section 33.5 |
| The prime (section 5.6) | Forty rounds of the Miller-Rabin test with random bases, for the prime and for half of the number one below it; then 5 raised to that half |
| What the stretching costs (section 5.7) | Time one call of `CCKeyDerivationPBKDF` with HMAC-SHA-512 and a million rounds |
| ECB against CBC in type 30 (section 6.3) | Decrypt the 128 bytes of the example in rfb.md, section 15.3, in both modes; then choose bytes 48 to 63 as section 6.3 says and do it again |
| A record of ours sent back to us (section 9.6) | Encrypt a record as the client and read it as if it came from the Mac |
| One context per direction (section 9.2) | Feed the records of section 34.4 to one cryptor each and never finish it |

[scratch check, 2026-12-13]

On 2026-12-16, against the published standards, with no connection to any
host:

| What | How to do it again |
|---|---|
| The prime is the standard's (section 5.6) | Take the hexadecimal block of the 4,096-bit group from RFC 5054, appendix A, and from RFC 3526, section 5, and compare both with the 512 bytes of section 5.6; then compute 2 to the 4,096, less 2 to the 4,032, less 1, plus 2 to the 64 times (240,904 plus the whole part of pi times 2 to the 3,966), with pi from Machin's formula in whole numbers |
| The shapes of section 5.7 are the standard's (section 5.12) | Compute k, x, v, A, B, u and both ends' S of RFC 5054, appendix B, with SHA-1, its 1,024-bit group, its name and password and no stretching, but with the shapes of section 5.7: k from N and g lengthened, u from A and B lengthened. All eight values come out as printed |
| PBKDF2 gives two blocks for 128 bytes (section 5.7) | Make the two blocks of RFC 8018, section 5.2, with HMAC-SHA-512 by hand and compare them with a library's PBKDF2 and with the stretched password of section 34.2 |
| The client side of stage A1 can be written from these notes alone (section 35.2) | Write a throwaway client from sections 3 to 9, 29.2 and 32.1 and the parts of rfb.md they point to, with no other source open, and a fake Mac on loopback from the same sections that shares no code with it. Run every ending of section 29.2 against the fake, a B with a zero byte in front, a key of 4,096 bits and a name beyond ASCII; feed the client's readers the two recordings of a login and the part in the clear of section 33.8; compute the vectors of sections 34.2 to 34.5 with it. All of it passed. Its writer had to guess in one place, a login frame whose counts end before its last byte, and section 5.6 now settles it |

[scratch check, 2026-12-16]

### 33.3 Checks behind the Standard session

| What | How to do it again |
|---|---|
| The first two bytes tell whether a piece begins a zlib stream (section 12.4) | Make 6,000 streams of small pieces, each piece closed by a flush, with every compression level, several window sizes and all strategies. Give the first two bytes of every piece to a new decompressor. All 6,000 beginnings were accepted and none of the 66,000 later pieces; of all 65,536 values of two bytes 66 are accepted. This was the zlib 1.2.12 of macOS 27.2.1 |
| A flushed stream with nothing in it has seven bytes (section 12.4) | Open a stream, flush, count |
| The display layout's length (section 17.1) | 2 + 8 + 4 + 4 + 2 are 20 |
| The millimetres (section 18.2) | 1920 and 1080 times 25.4, divided by 132 |
| Three 5K screens (section 17.2) | 3 times 5120 times 2880 |

[scratch check, 2026-12-13]

On 2026-12-16, over the recording of section 33.8: the times of the 19 status
notices against a clock of 2.1 seconds that starts at the first of them. Of
its 24 ticks after the first, every one with no update since the tick before
had a notice, within 14 thousandths of a second, and every other had none
(section 10.5). [scratch check, 2026-12-16]

### 33.4 Checks behind High Performance and sound

All on 2026-12-13, on macOS 27.2.1 (build 26B131) on an Apple M4, with streams
and keys we made up. No connection was made to any host.

| What | How to do it again |
|---|---|
| The vectors of sections 34.7 to 34.9 | Compute them from the tables of those sections. AES and HMAC from CommonCrypto; each counter block by formula and by table, each encryption by CTR mode and by single ECB blocks |
| A new counter block for a cryptor in use (section 22.3) | Encrypt 100 bytes, call `CCCryptorReset` with another block, encrypt 100 more, and compare with a fresh cryptor |
| 4:4:4 HEVC on a Mac (sections 24.3 and 25) | A `VTCompressionSession` for HEVC with `444f` pictures. Take the profile from the list that the session gives for `kVTCompressionPropertyKey_ProfileLevel`: it has a 4:4:4 entry with 8 bits. Encode a few pictures, take the units and the parameter sets apart, put them together as in section 25.1, and decode. Then leave one picture out, start without the key picture, and offer another size |
| Enhanced Low Delay sound (section 28.2) | Encode half a second of a 440 Hz tone with an `AudioConverter`, decode it with and without configuration data, with the sample count left at 0, set to 512 and set to 480, and with the other variant's code |
| Public frameworks (section 20.6) | List the framework folder of the iOS 27.2 SDK |

[scratch check, 2026-12-13]

### 33.5 A type 33 login that was refused, recorded, and the key request tried

**The recording.** On 2026-12-13 Apple's Screen Sharing app on macOS 27.2.1
connected to the second Mac of section 33.1. Between the two stood a relay of
ours: it listens on loopback, passes every byte on, and writes both directions
down with their times. The account name and the password typed into the app
were made up, so the Mac refused, and nothing that comes after a login is in
the recording. These are the pieces as the relay received them:

| Seconds | Sender | Bytes | What it is |
|---|---|---|---|
| 0.081 | Mac | 12 | greeting, `RFB 003.889` |
| 0.081 | viewer | 12 | the same greeting |
| 0.106 | Mac | 5 | the list: 30, 33, 36, 35 |
| 0.292 | viewer | 15 | the type byte and the key request in one piece: `21`, `00 00 00 0a`, `01 00`, `52 53 41 31`, `00 00`, `00 00` |
| 0.330 | Mac | 305 | key reply: first field 301, then `00 01 00 00`, n = 294, the key, one zero byte |
| 0.356 | viewer | 654 | hello: first field 650, kind 2, count 256; behind the 256 bytes 384 zero bytes |
| 0.396 | Mac | 1,169 | challenge: first field 1,165, the number 2, then 1,159 and 1,155, and the seven blocks of section 5.6 to the last byte |
| 0.419 | viewer | 1,080 | our proof's message as section 5.8 has it: first field 1,076, kind 2, count 682, inner part 678; then 384 bytes of filler, 26 of them not zero, all 26 among the first 33 |
| 1.432 | Mac | 10 | the refusal: `00 00 00 06`, `00 00 00 02`, `00 00` |
| 2.944 | Mac | 4 | SecurityResult: `00 00 00 01` |
| 68.752 | viewer | 0 | closes |

[own capture, 2026-12-13, Apple's Screen Sharing app on macOS 27.2.1, and
macOS Screen Sharing on an Apple silicon Mac, version not read]

The recording does not travel with these notes. It has that Mac's public key
and the salt and the public values of one login try in it. Everything in it
that is the same for everybody is written down here. [our choice]

**The key request alone.** A program of ours asked the same Mac for its key,
with no account name and no password, over eight connections. Each row is a
number of connections that answered the greeting, read the list and sent this:

| What was sent | How often | What came |
|---|---|---|
| the type byte and form A of section 5.4, in one piece | three times: the greeting answered twice with 3.889 and once with 3.8 | a key reply of 305 bytes, with the same key each time. The connection was still open and silent one second later |
| the type byte, then form A as a second piece | once | the Mac closed at once |
| the type byte, then form B as a second piece | three times, once of them after 3.8 | the same |
| the type byte and form B, in one piece | once | the same |

[own observation, 2026-12-13, macOS Screen Sharing on an Apple silicon Mac,
version not read]

Both were made with one Mac, whose macOS version was not read, and with one
version of Apple's viewer. Another macOS may do any of this differently. The
statement that the type byte and the request have to arrive together rests on
one connection that failed, three that worked and the habit of Apple's viewer.
[inferred]

To see it again: a program that listens on loopback and opens a connection to
the other Mac's port 5900 for each one it gets, passes on what comes from
either side, and writes it down with the time. Then Apple's app is told to
connect to the loopback port. It must have no key for that address, or it
leaves the key request out. Any name and password will do up to the refusal.
[inferred]

The tables of sections 5.3, 5.4, 5.6 and 5.8 are run over the recording by a
program that reads them from this file as it stands. With them it accounts for
every byte up to the refusal, except for what is inside the encrypted block.
It finds the option text, the generator and the prime of this file in the
challenge, and it fails with the frame of the write-up. [scratch check,
2026-12-13]

### 33.6 A login that was accepted, our first encrypted session, and a type 30 login

All of it was done on 2026-12-13 with the second Mac of section 33.1 and one
real account on it. Its owner provided the login for these tests and asked for
them. No name, password, salt, key, public value or pixel went into these
notes. [own capture, 2026-12-13, Apple's viewer logged in; own observation,
2026-12-13, our first session; own observation, 2026-12-13, a type 30 login]

**Apple's viewer with the right login.** The same app on the same macOS as in
section 33.5 (its version is 7.1), through the same relay, for about 16
seconds. What was kept of the recording ends with the last message in the
clear. Up to our proof the messages are those of section 33.5, with the same
sizes, the same prime and other times; this account has about 130,000 rounds. Then:

| Seconds | Sender | Bytes | What it is |
|---|---|---|---|
| 0.729 | viewer | 1,080 | our proof's message, as section 5.8 has it |
| 0.754 | Mac | 102 | the Mac's proof: first field 98, the number 2, then 92 and 88, and the four blocks of section 5.9: 64 bytes, 16 bytes, an empty text, and 0 |
| 0.763 | Mac | 4 | SecurityResult: `00 00 00 00` |
| 0.763 | viewer | 1 | ClientInit: `c1` |
| 0.815 | Mac | 24 + n | ServerInit: 2880 by 1800, the format `20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00`, the length n, then 22 bytes that are no text, and the Mac's name in UTF-8 |
| 0.815 | viewer | 82 | viewer description, encryption request and control mode in one piece: 66, 12 and 4 bytes |
| 0.815 | viewer | 56 | SetEncodings with the 13 numbers of section 12.1 |
| 2.227 | Mac | 8 | a status notice: `14 00`, `00 04`, `00 01`, `00 04` |
| 2.624 | Mac | 52 | the key change: one rectangle of no size, encoding 1103, the number 1, then 32 bytes |
| 2.624 | viewer | 8 | the encryption follow-up: `12 00`, `00 02`, `00 01`, `00 00` |

From 2.632 seconds on both sides sent records, which the relay could not read.
[own capture, 2026-12-13, Apple's Screen Sharing app 7.1 on macOS 27.2.1, and
macOS Screen Sharing on an Apple silicon Mac, version not read]

**Our own program.** It was written from these notes and from the recording
above, as a throwaway. It logged in twice with the same right login, at least
a minute apart. The two attempts differed in one thing:

| Attempt | The generator in our proof (section 5.7) | What came |
|---|---|---|
| 1 | the single byte `05` | the login frame with nothing in it, after 1.09 seconds |
| 2 | 512 bytes | the Mac's proof, equal to the one we had computed, and SecurityResult 0 |

After the second it went on:

| Sent | How |
|---|---|
| `c1` | in the clear, then ServerInit was read |
| the 82 bytes of Apple's viewer, and SetEncodings with 0, 1103 and 1105 | in the clear, in one piece |
| the encryption follow-up | in the clear, once the key change had come |
| a request, not incremental, for 16 by 16 pixels at 0, 0 | as our record 0 |

| Came in records | Content |
|---|---|
| record 0 | a status notice of 8 bytes |
| record 1 | an update of 1,312 bytes with one rectangle of 18 by 18 in encoding 0 |
| records 2 to 59 | status notices, over about 90 seconds |

All 60 records had the right digest, with counters from 0 and one chain. The
program then closed. It sent no display request, no key, no pointer event and
no clipboard. What it did not write down: whether a status notice came before
the key change, which notices came, and where the rectangle lay. [own
observation, 2026-12-13, a scratch program of ours and macOS Screen Sharing on
an Apple silicon Mac, version not read]

**Type 30.** Another program of ours logged in once with the same account,
with AES in ECB mode and the choices of rfb.md, section 15.3. The
SecurityResult was 0. It closed before ClientInit, so this says nothing about
a session after that login. [own observation, 2026-12-13, a scratch program of
ours and macOS Screen Sharing on an Apple silicon Mac, version not read]

**How far this goes.** One Mac, whose macOS version was not read; one version
of Apple's viewer; one accepted type 33 login of ours, and one of type 30.
What was seen once can be a habit of that Mac or of that minute: the notice
before the key change and the 18 by 18 pixels above all. [inferred]

To see it again: the relay of section 33.5 with the right login of a real
account, for the first part. Such a recording has the account's salt and the
Mac's name in it, so it stays with whoever made it. For the second part, any
client made from sections 3 to 9. [inferred]

A program reads the tables of sections 5.6, 5.9, 7.2 and 8.1, the times above
and the vectors of section 34.5 from this file and compares them with the
recording. It also looks for anything in this file that belongs to that Mac or
that login, and finds nothing. [scratch check, 2026-12-13]

### 33.7 Two sessions that asked for the whole screen

Later on the same day a second program of ours, made from the one of section
33.6, opened two more sessions with the same Mac and the same account.
Everything up to the encryption follow-up was as there, but for the list in
SetEncodings. Then each session asked for the whole screen, in the size that
ServerInit had given and not incremental, and once it had come, for changes.
It sent no display request, no automatic updates message, no SetPixelFormat,
no key, no pointer event and no clipboard. No pixel was kept. [own
observation, 2026-12-13, a whole screen]

| | First session | Second session |
|---|---|---|
| encodings listed, in this order | 16, 1, 0, -239, -223 | 6, 1, 0 |
| size in ServerInit | 2880 by 1800 | the same |
| answer to the request | one update with one rectangle of 2880 by 1800, encoding 16 (ZRLE) | one update with one rectangle of 2880 by 1800, encoding 6 (zlib picture) |
| the rectangle's data, with its length field | 67,861 bytes | 90,474 bytes |
| from the request to the last byte | 0.72 seconds | 0.66 seconds |
| records in all | 9 | 8 |
| largest content of a record | 32,768 bytes | 32,768 bytes |
| what else came | 6 status notices, in about 14 seconds | 5 status notices, in about 12 seconds |

[own observation, 2026-12-13, a scratch program of ours and macOS Screen
Sharing on an Apple silicon Mac, version not read]

With the 4 bytes of the update's head and the 12 of the rectangle's, the two
updates have 67,877 and 90,490 bytes. Take one record for each status notice,
and three are left for each picture, which is what a cut at every 32,768 bytes
gives. [inferred]

**What it shows.** A session that shows the Mac's own screen needs neither a
display request nor the automatic updates message for its first picture. A Mac
sends ZRLE and the zlib picture inside records, each when it is the first in
our list. A large update runs over several records, whose contents join end to
end: the data was whole, and it decompressed without an error in both
sessions. And the formulas of section 5.7 were accepted twice more, with the
Mac's proof equal to ours both times. [own observation, 2026-12-13, a whole
screen; inferred]

**What it does not show.** The tiles and the pixels in the data were not
decoded, so the order of the colours is open (Q59). Nothing moved on that
screen: whether changes come on requests alone, in which encoding, and whether
the compression stream goes on from one rectangle to the next is open (Q23,
Q27). No cursor shape came, although the first list had RFB's own (-239).
Neither list had 1104 or 1105 on it, so nothing is said about Apple's cursor
shape and the display layout (Q18, Q29). And like section 33.6 it is one Mac
and one account. [own observation, 2026-12-13, a whole screen; inferred]

To see it again: any client made from sections 3 to 9 that sends this list and
these two requests and counts. [inferred]

### 33.8 A whole Standard session of Apple's viewer, and ours started the same way

All of it was done on 2026-12-16 with the second Mac of section 33.1, which
ran macOS 27.3 that day, and the same account as in sections 33.6 and 33.7.
Apple's viewer ran on macOS 27.2.1. No name, password, salt, key, Mac name,
typed key, clipboard text or pixel went into these notes. [own capture,
2026-12-16, Apple's viewer in a Standard session; own observation,
2026-12-16, our automatic updates]

**The second relay.** A program of ours that is a Mac to Apple's viewer and a
client to the Mac (section 35.2, E37). It logs in to the Mac with type 33 and
the account's password, which the owner put in a file only he can read, and
it lets the viewer in only when the viewer has proved the same login to it,
with a key pair of the relay's own. So the two sides have two login keys and
two session keys. The relay opens every record with the keys of the side it
came from and seals it again for the other side, one record for one record,
with the same content, filler and size; on the way it changes only the two
keys inside the key change. It writes down each message after the login with
its time, and never the login, a key, the salt or the Mac's name. It kept no
pixel. [own capture, 2026-12-16, Apple's viewer in a Standard session]

**The session.** 54 seconds, then the viewer was closed. Nobody typed, moved
the pointer or copied anything. Apple's viewer chose login 33 from the list 30,
33, 36, 35, the Mac's own, which the relay offered it. What followed the login,
as the relay received it; seconds are counted from the viewer's connection, and
the relay's own work lies in each time: [own capture, 2026-12-16, Apple's
viewer in a Standard session]

| Seconds | Sender | Where | Bytes | What |
|---|---|---|---|---|
| 1.846 | viewer | clear | 1 | ClientInit `c1` |
| 1.913 | Mac | clear | 24 + n | ServerInit: 2880 by 1800, the format of section 7.1, a name field of n bytes: the 22 bytes of section 7.1 and the Mac's name |
| 1.914 | viewer | clear | 66 | the viewer description, the same 66 bytes as in section 33.6 |
| 1.914 | viewer | clear | 12 | the encryption request |
| 1.914 | viewer | clear | 4 | the control mode, control |
| 1.914 | viewer | clear | 56 | SetEncodings with the 13 numbers of section 12.1 |
| 3.164 | Mac | clear | 8 | a status notice 4 |
| 3.666 | Mac | clear | 52 | the key change, number 1 |
| 3.672 | viewer | clear | 8 | the encryption follow-up |
| 3.675 | Mac | record 0 | 94 | display layout: 1440 by 900, 2880 by 1800 in pixels |
| 3.676 | Mac | record 1 | 38 | extra keysyms |
| 3.676 | Mac | record 2 | 48 | host input source |
| 3.676 | Mac | record 3 | 63 | host model |
| 3.677 | viewer | record 0 | 8 | display choice: all displays |
| 3.677 | viewer | record 1 | 20 | SetPixelFormat: 32 bits, depth 32 |
| 3.677 | viewer | record 2 | 10 | host scale 0.5 |
| 3.690 | Mac | record 4 | 94 | display layout: 1440 by 900, 1440 by 900 in pixels |
| 3.691 | viewer | record 3 | 20 | SetPixelFormat again |
| 3.715 | viewer | record 4 | 56 | SetEncodings again, the same 13 numbers |
| 3.715 | viewer | record 5 | 8 | clipboard watch on |
| 3.731 | Mac | record 5 | 94 | display layout as in record 4 |
| 3.738 | Mac | record 6 | 38 | extra keysyms again |
| 3.738 | Mac | record 7 | 48 | host input source again |
| 3.750 | viewer | record 6 | 10 | request, not incremental, 0, 0, 1440 by 900 |
| 3.750 | viewer | record 7 | 16 | automatic updates, display 0, 0, 0, 1440 by 900 |
| 3.759 | Mac | record 8 | 149 | adaptive tiles, a rectangle of no size |
| 3.762 | viewer | record 8 | 20 | SetPixelFormat again |
| 3.766 | viewer | record 9 | 10 | the request again |
| 3.766 | viewer | record 10 | 16 | the automatic updates again |
| 3.800 | Mac | records 9 to 11 | 81,312 | adaptive tiles, the whole 1440 by 900 |
| 3.823 | Mac | record 12 | 525 | cursor shape 1000, 28 by 40 |
| 3.824 | Mac | record 13 | 16 | 1100 at 1210, 331, no data |
| 3.824 | Mac | record 14 | 24 | back to cursor shape 1000 |
| 3.840 | Mac | records 15 to 17 | 81,318 | adaptive tiles, the whole 1440 by 900 again |

The viewer then sent nothing more until it was closed: 11 records in all,
and never a display request (message 29), a media offer or 1010. [own
capture, 2026-12-16, Apple's viewer in a Standard session]

**What the Mac sent in all:** 284 framebuffer updates with 379,190 bytes,
the key change among them, each with one rectangle, and 19 status notices,
every one the notice 4. The rectangles by encoding: 1011, 272 of them with
373,704 bytes of data; 1105, 3; 1104, 2; 1107, 2; 1109, 2; 1103, 1110 and
1100, 1 each. No 1002, 6, 16, -239 or -223 came, though all were listed.
In records the Mac sent 309, with 379,282 bytes of content and 32,768 at the
most, and the viewer 11, with 194. Five updates ran over two or three records;
every other message had a record to itself. [own capture, 2026-12-16, Apple's
viewer in a Standard session]

**Our own program, started the same way.** A program of ours made from the one
of section 33.7 logged in, sent Apple's clear messages with a list of its own,
and then in records the display choice of all displays, Apple's pixel format,
in two of three runs the host scale 0.5, SetEncodings once more, one request
that was not incremental and the automatic updates message. Something was
moving on that Mac's screen. Each run lasted 20 seconds and kept no pixel; no
recording of them was kept, only what the program printed and our note of it.
[own observation, 2026-12-16, our automatic updates]

| Listed | Host scale | First answer | Updates | Gap between updates, median | Bytes on the wire |
|---|---|---|---|---|---|
| 16, 1, 0, -239, -223 | none | the first picture, 2880 by 1800, after 2.1 seconds | 53 | 15 ms | 8.43 MB |
| 16, 1, 0, -239, -223 | 0.5 | DesktopSize, 1440 by 900 | 176 | 13 ms | 6.58 MB |
| 6, 1, 0, -239, -223 | 0.5 | the same | 193 | 17 ms | 9.15 MB |

[own observation, 2026-12-16, our automatic updates]

What these runs showed: changes came by themselves after the automatic updates
message, in ZRLE or in the zlib picture, as small rectangles where little
changed; every rectangle of an encoding decompressed in one zlib stream for the
whole run; the cursor came as RFB's own shape (-239), 28 by 40 in 4,640 bytes
at the full size and 1,160 bytes at half; and a request and the automatic
updates message sent before the DesktopSize that answered the host scale were
void, so that in a first run which did not ask again nothing came for 20
seconds. The DesktopSize came 0.13 seconds after the start. Status notices came
4 to 9 times in 20 seconds; their numbers were not written down. [own
observation, 2026-12-16, our automatic updates]

**Offered login 33 alone.** Before the session above, the relay offered
Apple's viewer a list with type 33 alone. The viewer chose nothing for 59
seconds; then the connection closed from its side (section 4.4). [own
observation, 2026-12-16, login 33 offered alone]

**How far this goes.** One Mac with one display, one account, one version of
Apple's viewer, and a still screen in the viewer's session: no key, pointer
event, wheel, clipboard, second display, change of resolution, lock or sleep,
and no High Performance. The relay sits between the two and adds its own time
to every answer; the order of messages in each direction is as sent, and the
order between the two directions is as the relay saw it. [inferred]

To see it again: the relay with the login of a real account in an owner-only
file, Apple's Screen Sharing app pointed at the relay's loopback port, the
Mac's own list of logins offered to it, and Standard picked in the app. Such a
recording has the Mac's model and its screen sizes in it, and nothing of the
login; it does not travel with these notes. A program reads the tables of
sections 10.5, 10.6, 11.2, 13.1, 14.3, 14.4, 16.3, 17.1, 17.2 and 17.3 and
the table above from this file, runs them over the recording, and looks for
anything in this file that belongs to that Mac or that login. [inferred;
scratch check, 2026-12-16]

### 33.9 Our own start, sent to a Mac

All on the evening of 2026-12-16, with the second Mac of section 33.1 and the
same account: Apple silicon, macOS 27.3, one Retina display of 2880 by 1800
pixels, 1440 by 900 logical. Fourteen logins of type 33, all accepted, with the
Mac's proof equal to ours each time. Two scratch programs of ours, made from
the one of section 33.8, sent the clear messages of section 3.1 with a list of
their own. In nine logins the first then sent, in records, the display choice
of all displays, SetPixelFormat, SetEncodings once more, the host scale 0.5
where the tables say so, one request that was not incremental and the
automatic updates message for display 0. In the other five the second sent
only the display choice and read for one second what came. They sent no key,
no pointer event, no clipboard watch and no clipboard. It kept the pictures in
memory only and compared them by arithmetic; nobody looked at one, so what the
screen showed is not known. Most of it changed all the time. The program
printed sizes, counts and shares, never a pixel, a name or a key. [own
observation, 2026-12-16, our start]

**Four whole starts with our list as it then stood**, the twelve numbers 16,
6, 1, 0, 1104, 1100, 1105, 1109, 1107, 1110, -239 and -223, at the host scale 1
and 0.5, each once at our depth of 24 and once at Apple's depth of 32:

| Host scale | Depth | First whole picture, seconds after the follow-up | More updates in 8 seconds | ZRLE rectangles | Tiles, all raw | Records from the Mac | On the wire |
|---|---|---|---|---|---|---|---|
| 1 | 24 | 7.55, in the first login of the series | 5 | 7 | 9,135 | 5,375 | 99.75 MB |
| 0.5 | 24 | 1.90 | 18 | 20 | 6,900 | 2,339 | 56.00 MB |
| 1 | 32 | 3.79 | 6 | 8 | 10,440 | 5,626 | 107.95 MB |
| 0.5 | 32 | 2.04 | 18 | 20 | 6,900 | 2,349 | 56.26 MB |

[own observation, 2026-12-16, our start]

The times hold a wait of 1 second for a layout that did not come, and the
reading program was slow; they are no measure of the Mac. Every start brought
the whole picture, then more by itself, the cursor shape 1104 and a rectangle
1100, but no layout: DesktopSize came twice at the start, with the size the
picture had then, after the host scale once more with 1440 by 900, 0.01 to
0.03 seconds after it, and once more after the SetEncodings of the colour
check below. 1107 and 1109 came after each SetEncodings with the whole list,
1110 once; a SetEncodings with only 0 and -223 brought none of them and no
DesktopSize. Every ZRLE rectangle
had the tiles of a whole picture, 1,305 at the full size and 345 at the half,
and one zlib stream went on through each session. The records and the bytes
include the colour check below. [own observation, 2026-12-16, our start]

**What brings the layout.** Five lists were sent in one login each, reading
only what the Mac sent by itself in the first second, with nothing asked
for; three more in whole starts at the host scale 0.5:

| List | What came |
|---|---|
| Apple's 13 numbers | 1105, 1107, 1109, 1110 |
| our twelve, and 1101 at the end | 1105, 1107, 1109, 1110 |
| our twelve, and 1011 at the end | -223, 1107, 1109, 1110 |
| our twelve, and 1002 at the end | -223, 1107, 1109, 1110 |
| our twelve | -223, 1107, 1109, 1110 |
| our twelve with 1105 first, a whole start | -223, 1107, 1109, 1110, and -223 again after the host scale; no layout |
| our twelve without -223, with -239 and without it, two whole starts | 1107, 1109, 1110; no size at all, also not after the host scale. 1100 came at the halved place, and no picture of at least half the old size came within 10 seconds; whether smaller ones came was not written down |

[own observation, 2026-12-16, our start]

**Two whole starts with our list of 13**, the twelve and 1101 at the end, at
our depth of 24. A layout came 0.01 seconds after the follow-up, again at 0.02
to 0.03 seconds, behind the second SetEncodings, and at the host scale 0.5 a
third at 0.04 seconds with 1440 by 900 in pixels; no DesktopSize came. Every
layout had 76 bytes, version 5, the logical size 1440 by 900, the current
display `ffffffff`, the flags 4 and one display. No rectangle 1101 came. [own
observation, 2026-12-16, our start]

| Host scale | First picture of at least half the screen, seconds after the follow-up | More updates in 6 seconds | ZRLE rectangles |
|---|---|---|---|
| 0.5 | 0.64 | 16 | 17 |
| 1 | 1.77 | 5 | 6 |

[own observation, 2026-12-16, our start]

**The compact pixel.** 87 ZRLE rectangles were read in all, 59 at a depth of 24
and 28 at a depth of 32. Each ended exactly at its last byte when read with a
compact pixel of 3 bytes, the size the program tried first, so 4 bytes were
never tried on them. The program had been checked on 90 pictures of its own
before, made with both sizes: none was read wrong, and none could be read whole
with the other size. We ran that check again offline for these notes, with the
same result. [own observation, 2026-12-16, our start; scratch check,
2026-12-16]

**Colours.** After each of the four starts above, the program asked for the
same screen three times: in ZRLE, as Raw in the same format, and as Raw with
the shifts of red and blue exchanged. Shares are of the pixels whose red and
blue differ in the ZRLE picture, 1.28 million at the half size and 5.12 to 5.13
million at the full size, nearly all of each picture:

| Start | Raw like ZRLE, percent | the same, red and blue exchanged | Exchanged Raw like ZRLE | the same, exchanged back |
|---|---|---|---|---|
| 1, depth 24 | 18.5 | 0.0 | 0.0 | 13.9 |
| 0.5, depth 24 | 38.9 | 0.0 | 0.0 | 20.1 |
| 1, depth 32 | 36.7 | 0.0 | 0.0 | 8.1 |
| 0.5, depth 32 | 21.0 | 0.0 | 0.0 | 20.0 |

[own observation, 2026-12-16, our start]

The screen went on changing between the three, so only part of the pixels
could agree. ZRLE was asked for in our format only, with red at 16 and blue at
0, and the ZRLE stream went on after SetPixelFormat and SetEncodings had been
sent again with the same values. [own observation, 2026-12-16, our start]

**The cursor and 1100.** In every start that showed it: 1104 with the number
1000, 28 by 40, the hot spot 5, 5, and 501 bytes that decompressed to 5,600, at
both host scales; 1100 at 360, 778 at the full size and at 180, 389 at the
half. [own observation, 2026-12-16, our start]

**Size on the wire.** A whole changing picture in ZRLE took about 2.3 MB at 1440
by 900 and about 8.3 MB at 2880 by 1800: the bytes on the wire less the two Raw
pictures, at 4 bytes a pixel, over the number of ZRLE pictures, in each of the
four starts. Records and everything else are counted in. [own observation,
2026-12-16, our start; scratch check, 2026-12-16, for the arithmetic]

**What it shows.** On this Mac: our start brings pictures that move, at both
depths; 1101 on the list is what brings the display layout, and 1105 then takes
the place of DesktopSize; without 1101 and without -223 nothing tells the client
that the size changed; ZRLE's compact pixel has 3 bytes at a depth of 24 and at
32, so the Mac departs from the RFC at 32; the Mac follows SetPixelFormat inside
records; 1100 counts in the picture's pixels; Apple's cursor shape is not made
smaller by the host scale; and a whole picture that changes everywhere costs
about 2.3 MB at the half size. (Q18, Q26, Q59, Q62) [own observation,
2026-12-16, our start; inferred]

**What it does not show.** It does not show what 1101 is, since none came, or
which byte holds red, since nobody looked. The zlib picture's pixels were not
decoded, and ZRLE was not asked for after a change of format. There was no Mac
with two displays, no locked or sleeping Mac, no other macOS, no key, click,
turn of the wheel or clipboard, and no quick client to show how fast pictures
can come. It is one Mac and one account. [inferred]

To see it again: a client made from sections 3 to 12, with a login of a real
account in an owner-only file, sends the start above with each list and
counts what comes; it keeps the picture in memory only, reads ZRLE with 3 and
with 4 bytes, and compares the Raw pictures in both orders by arithmetic.
[inferred]

## 34. Test vectors

### 34.1 How they were made, and what they prove

Made by us for these notes. Every name, password, key, number and text is made
up and belongs to nothing. Programs of ours computed them from the tables of
this file: AES, HMAC, PBKDF2 and the digests with Apple's CommonCrypto, the
parameter sets of section 34.10 with Apple's encoder, the rest with ordinary
arithmetic. A second program, which shares no code with the first ones, reads
the bytes from this file as it stands, computes or parses each of them again,
and fails on a copy in which one digit has been changed. Whoever changes a
byte here runs such a check again. [scratch check, 2026-12-13]

They show our reading of the sources. What they prove about a Mac is different
from one to the next:

- **Seen on the wire**, byte for byte, because they are the same for
  everybody: in section 34.3 the key request, the first 10 bytes of the key
  reply, the first 14 of the hello, the refusal, and the SecurityResult behind
  it; all of section 34.5 but our SetEncodings and the short set of bits; and
  the vectors S1, S4, S5, the second form of S3, and S21, which is one Mac's
  layout as it came. Sections 33.5, 33.6 and 33.8 have the recordings.
- **Checked against the published standard:** the prime of section 5.6, and
  the shapes of the formulas of section 5.7, by the standard's own test
  vectors (section 33.2).
- **Made with formulas that a Mac has accepted:** the rest of sections 34.2 to
  34.4, with other numbers (section 33.6).
- **Neither:** everything else. No Mac has sent or received it. Four vectors
  were changed on 2026-12-16 to follow what was seen: S2 names the display 0,
  S7 writes a display's place in the order of the wire, S8 has its colours
  multiplied by the opacity, and S12 has the one length the wire has.

The write-up's own slots for vectors of the login, the key change, the records
and the media packets are empty, so nothing of ours could be compared with it
there. Where it prints samples of other messages (the extra keysyms, the host
input source, the status notice, the sizes of a display request), our reading
agreed with them, and the bytes of those samples are not in this file, except
for the status notice 4, which we have recorded ourselves. [write-up, appendix
C; scratch check, 2026-12-13; own capture, 2026-12-13, Apple's viewer and a
Mac; own capture, 2026-12-13, Apple's viewer logged in; own observation,
2026-12-13, our first session; own capture, 2026-12-16, Apple's viewer in a
Standard session; scratch check, 2026-12-16]

### 34.2 A type 33 login, both ends, in a small group

The prime has 16 bytes so that the numbers fit on a line. "Full" is 16 bytes
here. The client's limits have to be opened for it: row 8 of section 32 would
refuse it. The Mac's half (its stored value v, and B = k times v plus g to the
power b) is worked out from the formula for S, so that both ends arrive at the
same S; they do. The last block of this section has the same login in the real
group.

```
account name          61 6e 6e                                         "ann"
password              78 79 7a                                         "xyz"
N                     a9 18 db 7c 44 9d b1 9b d8 1f 9c 02 2f 28 3f eb
g                     05
salt                  a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa ab ac ad ae af
                      b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 ba bb bc bd be bf
rounds                00 00 00 00 00 00 03 e8                          1,000

stretched password    4a 15 63 3f 03 05 6c 7a 49 3f 27 73 5b 6c 18 32
                      fc 49 db 16 95 a8 d8 5b 08 51 18 88 d3 f4 d0 c4
                      84 fd b0 44 e5 52 82 8e 4e 00 7d ac b8 9c fb 7c
                      ee 98 10 b6 53 56 f7 6c 1a f0 50 b0 5d fa 60 31
                      8e 14 40 f2 b2 85 8a 00 64 4f 96 9b 6f e9 a1 bf
                      b7 73 77 32 b2 93 a9 d4 48 ca 03 52 e3 a0 c6 e9
                      fd d3 38 bd 4c 94 15 57 1b f6 69 0a 9a ff be 95
                      23 94 dd 69 a1 c8 96 49 5f aa 4b 01 08 72 f7 c1
x                     22 cf 1d fa 49 0e 70 ba e6 c5 0f 72 50 9b b3 dc
                      85 3f 6f aa b5 97 bf db 8b d5 6c e6 8d 66 75 0d
                      70 8f fe 41 35 0f 5a 28 63 54 e9 ce 5f 68 13 5d
                      b4 b2 07 b9 20 d9 cd bd 61 a6 7a 69 d3 68 77 1e
k                     43 e5 3e 3a 57 4e 9b e1 e2 48 c6 f8 ca 50 78 02
                      8e 9d 3a f3 4e e5 05 7e df ed ed 32 0f 3f 9b 1d
                      13 97 cb 21 d4 81 19 ae 24 7e a4 48 be 4f 8f b4
                      5b be 7a 1b f9 03 f1 e5 cc c1 dd e3 8f e2 49 2d
a                     10 21 32 43 54 65 76 87 98 a9 ba cb dc ed fe 0f
A                     08 18 fd 9e f8 8f d0 23 7a 3f cb 30 de 2c 40 61
v                     83 8f 2e 02 48 12 ff 89 8a ef 33 04 cc c1 dc 8b  the Mac's
b                     0f 1e 2d 3c 4b 5a 69 78 87 96 a5 b4 c3 d2 e1 f0  the Mac's
B                     29 c9 99 5a b1 be 3d 37 0b 18 d7 20 63 97 30 3b
u                     f9 ce 86 aa 63 6c 42 96 58 c5 17 2e 92 a6 f7 4f
                      2c bc ea 63 fa 21 86 48 2d 79 e2 9e ba 01 df e0
                      0c aa 76 ba ca 06 01 a5 3f c5 71 9d 1e 67 f2 b1
                      ca 47 0f 15 64 84 dc 8d 36 b3 29 63 cd c5 30 5a
S                     66 1d 5f 62 9c 19 b8 91 03 67 1d 6a a0 9c da f6
K                     e3 b3 cb ea 1f b9 a5 a9 3a f5 af 8c 16 03 0a a0
                      ca c9 fe e0 8e 94 2e 8e 7d 4c bf 18 08 44 f7 f8
                      43 49 ac 7f 5b f6 44 8e bd da 38 83 e2 85 9a b9
                      06 69 29 15 a8 37 2a 7f f3 e9 7a e2 a4 3a a9 1e
our proof             90 c2 98 86 c6 c2 1f 55 95 b3 f1 c5 54 9f b2 97
                      ac 05 87 6e 9b 9c 1a e9 de a5 b7 ab 01 b1 71 f3
                      02 33 27 f9 56 f4 10 72 32 0b 11 63 6f 35 3d 67
                      a3 45 74 e0 e3 9d 96 0b 5e e9 52 22 e2 9d d9 37
our proof, g short    03 43 6d c4 90 aa ae d1 fc aa e6 b9 39 ac 2e 0d
                      90 3f c3 9a 59 3f 91 30 1d 4d 02 e8 83 67 c5 07
                      12 6a aa f5 c5 8d 66 56 fd f7 c8 33 e4 98 28 9e
                      36 46 24 55 84 e5 64 a9 4e de 41 f2 1e b7 5c 17
the Mac's proof       11 28 b5 66 31 42 68 b1 f4 68 dc 4f 03 f0 34 fe
                      19 42 17 91 fe 2c 38 e1 97 4d 8f 10 87 7e 36 bd
                      f9 0a 77 a6 7b 58 0f 97 e7 e9 ea 84 c3 1e 26 62
                      ee 64 cd b8 f3 77 fa c1 9f b4 30 23 bf dc fe 42
login key             e9 98 dc bb c9 ec f3 40 3c 77 43 1f af 17 90 e9
```

"Our proof, g short" is the form that a Mac refuses, with the generator
digested as one byte (section 5.7). It is here so that a test can show that
our client does not make it. The Mac's proof belongs to the form above it. K
and the login key do not depend on the form. [own observation, 2026-12-13, our
first session; inferred for the last sentence, from the formulas]

**In the real group.** The same name, password, salt and rounds, so the
stretched password and x are those above. N is the prime of section 5.6, and
"full" is 512 bytes. Values of 512 bytes are given by their SHA-256 digest,
written full.

```
real a                40 41 42 43 44 45 46 47 48 49 4a 4b 4c 4d 4e 4f
                      50 51 52 53 54 55 56 57 58 59 5a 5b 5c 5d 5e 5f
                      60 61 62 63 64 65 66 67 68 69 6a 6b 6c 6d 6e 6f
                      70 71 72 73 74 75 76 77 78 79 7a 7b 7c 7d 7e 7f
real b                80 81 82 83 84 85 86 87 88 89 8a 8b 8c 8d 8e 8f
                      90 91 92 93 94 95 96 97 98 99 9a 9b 9c 9d 9e 9f
                      a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa ab ac ad ae af
                      b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 ba bb bc bd be bf
real k                c1 58 ee 9a 25 ae 46 6e fb 21 bb a6 28 c1 17 79
                      83 0a 25 0e 70 ba 0f 91 43 e0 83 6b 99 2d ca 97
                      1b 07 42 85 0f 5e 5c 66 c0 5d 07 17 33 c6 9f 2f
                      d2 24 44 19 ae 3d d4 56 3e ae 4f 78 57 ff aa d6
real u                a9 6f cc 4e 2f 23 6f 3f c3 c6 d2 70 8d d7 ea e6
                      90 0b 53 f8 4b 82 82 d6 77 32 96 92 d3 b9 48 ca
                      8d ed f9 40 ed 6c 07 86 31 fd ec e9 14 78 5e e0
                      d1 75 b1 77 0f 80 84 e0 91 62 29 38 54 ef 74 0c
real K                12 c3 fa 13 81 e2 ca f0 4c 3b 33 52 5f 54 41 8f
                      04 97 e9 e0 34 18 6f 19 56 7e fc bc 8b fa af 3d
                      ea 23 ec 78 af 50 9c 84 36 8a b3 d3 4f c9 89 c1
                      85 a5 01 c3 49 61 42 0d 44 7a 68 92 2d dd d9 37
real proof            b0 39 fb c2 fd ce 1c ba b1 ac 6f db 43 ee d2 19
                      8b fa dc db ea dd ff 45 31 0b 08 b9 1f 02 16 4b
                      ee f2 52 13 83 16 6d 64 be d1 3f 48 81 c3 65 46
                      6c fe 7b 25 0b 5c 69 d9 68 d0 1f 83 32 c0 e7 e4
real proof, g short   4e a9 7d 4d 8b 4e b6 65 c0 df 2d f8 3a ed 16 be
                      60 b4 ab a2 ce d1 1e 68 05 9d db 2d f1 3e 76 fe
                      02 2d 0e fa a1 2f 5d de f8 f5 f7 df c1 de 57 69
                      4c ae 90 74 70 a8 00 27 96 85 0d 10 97 46 4c a5
real Mac's proof      ff d5 d0 ff 3b f9 3a 20 4d eb d9 85 b0 69 0a 5c
                      34 51 fa e1 00 6f b6 92 f1 97 b5 32 e5 9d 8f b8
                      9b 82 aa 8b 4e 88 83 a3 e1 fd bb 85 44 70 19 7e
                      3f 3a 77 f0 6c cf 69 a8 b6 12 6f 82 e1 73 61 73
real login key        d7 d1 5c 6a 36 04 2f bc dd 1b ce 90 4a a7 71 94
SHA-256 of real v     78 8b ff 99 3f 0b 6c b3 65 4a fe 4f 42 92 08 7c
                      43 0d d3 30 0e ac 13 a6 af 73 de 50 78 41 44 64
SHA-256 of real A     37 11 33 b2 88 b5 c5 29 b7 90 82 5f 58 de 9d b7
                      11 ee 41 1a 7a 55 aa 90 5e f9 d3 20 45 6d a2 c5
SHA-256 of real B     e4 bb 59 32 16 39 27 2b f1 85 f8 0c ce a8 58 38
                      ac 35 68 4a b1 95 f1 02 b6 04 75 be be 06 02 ea
SHA-256 of real S     6a 90 bc a4 80 5a 93 5b a4 24 8e 95 01 2a a8 19
                      91 fc 92 03 2f 59 80 f1 d9 fe a7 b1 e6 8b 1c 85
```

[scratch check, 2026-12-13]

### 34.3 The messages of that login

The option text is left as text to keep the lines short; its 80 bytes stand
where the angle brackets are. The final 384 zero bytes of our proof are not
shown. The last two lines are what a Mac sends in place of the final frame
when it refuses. [own capture, 2026-12-13, Apple's viewer and a Mac; own
capture, 2026-12-13, Apple's viewer logged in, for the number 2 at offset 4 in
all three frames]

```
key request, form A   00 00 00 0a 01 00 52 53 41 31 00 00 00 00
key reply, first 10   00 00 01 2d 00 01 00 00 01 26
name to encrypt       00 00 00 0a 00 00 00 03 61 6e 6e 00 00 00
hello, first 14       00 00 02 8a 01 00 52 53 41 31 00 02 01 00
challenge             00 00 00 ad 00 00 00 02 00 a7 00 00 00 a3
                      00
                      00 10 a9 18 db 7c 44 9d b1 9b d8 1f 9c 02 2f 28 3f eb
                      00 01 05
                      20 a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa ab ac ad ae af
                      b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 ba bb bc bd be bf
                      00 10 29 c9 99 5a b1 be 3d 37 0b 18 d7 20 63 97 30 3b
                      00 00 00 00 00 00 03 e8
                      00 50 <option text>
proof, up to filler   00 00 02 44 01 00 52 53 41 31 00 02 00 ba
                      00 00 00 b6
                      00 10 08 18 fd 9e f8 8f d0 23 7a 3f cb 30 de 2c 40 61
                      40 90 c2 98 86 c6 c2 1f 55 95 b3 f1 c5 54 9f b2 97
                      ac 05 87 6e 9b 9c 1a e9 de a5 b7 ab 01 b1 71 f3
                      02 33 27 f9 56 f4 10 72 32 0b 11 63 6f 35 3d 67
                      a3 45 74 e0 e3 9d 96 0b 5e e9 52 22 e2 9d d9 37
                      00 50 <option text>
                      10 c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 ca cb cc cd ce cf
final frame           00 00 00 62 00 00 00 02 00 5c 00 00 00 58
                      40 11 28 b5 66 31 42 68 b1 f4 68 dc 4f 03 f0 34 fe
                      19 42 17 91 fe 2c 38 e1 97 4d 8f 10 87 7e 36 bd
                      f9 0a 77 a6 7b 58 0f 97 e7 e9 ea 84 c3 1e 26 62
                      ee 64 cd b8 f3 77 fa c1 9f b4 30 23 bf dc fe 42
                      10 d0 d1 d2 d3 d4 d5 d6 d7 d8 d9 da db dc dd de df
                      00 00
                      00 00 00 00
refusal               00 00 00 06 00 00 00 02 00 00
its SecurityResult    00 00 00 01
```

The hello's encrypted block is different every time, because the padding is
random. A test makes its own RSA key, encrypts, decrypts with the private half
and compares with "name to encrypt".

### 34.4 The key change and four records

The login key is that of section 34.2. The filler is not random here: it is
the first bytes of `f1 f2 f3 f4 f5 f6 f7 f8 f9 fa fb fc fd fe ff`.

```
session key           5a c3 1e 77 90 d2 4b 86 a1 fc 3d 08 62 e5 97 4b
start block           e7 02 4d 9b 36 f8 c1 55 0a 6e b3 72 dd 19 48 af
key change            00 00 00 01 00 00 00 00 00 00 00 00 00 00 04 4f
                      00 00 00 01
                      da f0 bd 7d b2 cc 8e 1d 09 09 07 20 d9 ee 72 a2
                      08 71 69 cc 3a 31 90 f2 f9 ea fc 50 b0 7a 45 6c

our record 0: an update request, no filler
inside                00 0a 03 00 00 00 00 00 05 00 02 d0
                      3a 31 40 4a fe f5 04 67 e7 90 ef 38 aa f6 b3 a2 2f 04 0d a6
on the wire           00 20 77 ec 00 f7 0a 2a 62 1a 66 ee dc 55 77 37 bc 4f
                      a4 92 68 79 fd f8 c1 3f f8 90 99 06 9b ac ad 8a

our record 1: the control mode, 6 bytes of filler
inside                00 04 0a 00 00 01 f1 f2 f3 f4 f5 f6
                      75 f1 82 40 af 13 9b b5 cc 25 ed 20 72 43 a2 8c 53 f1 96 9e
on the wire           00 20 03 f4 e8 d6 08 c4 a0 21 e5 23 65 1b e0 ef be ad
                      a3 1b 3b b7 75 f2 c8 51 d6 ab 2d ab 74 22 87 b7

our record 2: a key press, 2 bytes of filler
inside                00 08 04 01 00 00 00 00 00 61 f1 f2
                      eb 1a 32 fc 8c 49 a4 0e d3 dd 9a f5 21 4a 89 f7 b1 8f d8 63
on the wire           00 20 8d b0 6b 14 be e1 79 17 17 f2 6c 9e 9e 72 a6 40
                      8b b4 8e 6e 07 07 b1 5c 46 00 4e 72 8b 22 9a 5b

the Mac's record 0: a bell, 9 bytes of filler
inside                00 01 02 f1 f2 f3 f4 f5 f6 f7 f8 f9
                      ef 18 f0 62 ba 9f 0e 70 cd cc 7a 3b 29 8d 32 16 3b 02 e8 d3
on the wire           00 20 7b 20 c2 cc 1b 85 de 77 e4 0e 8d b9 8c b2 5a ad
                      fd 3c 05 84 dc de d7 61 a2 d6 7d 11 0e 4f 18 35
```

Inputs a reader has to refuse, each made from the Mac's record 0:

| Input | Why |
|---|---|
| any one bit of the 32 encrypted bytes changed | digest |
| the same record twice | the second time the counter and the chaining are both one further on: digest |
| sizes `00 00`, `00 10`, `00 1f` and `ff f1` in front | size, before anything is read |
| a content size of `00 0b` with a digest that is right | 11 is more than 32 - 22 |

**The Mac's clear bytes with a status notice in front** (section 3.3), and its
record 0 right behind them, 94 bytes in all:

```
in one stream         14 00 00 04 00 01 00 04 00 00 00 01 00 00 00 00
                      00 00 00 00 00 00 04 4f 00 00 00 01 da f0 bd 7d
                      b2 cc 8e 1d 09 09 07 20 d9 ee 72 a2 08 71 69 cc
                      3a 31 90 f2 f9 ea fc 50 b0 7a 45 6c 00 20 7b 20
                      c2 cc 1b 85 de 77 e4 0e 8d b9 8c b2 5a ad fd 3c
                      05 84 dc de d7 61 a2 d6 7d 11 0e 4f 18 35
```

Expected: the notice 4 is passed over, the key change gives the session key
and the start block above, and the record gives the bell. The same when the 94
bytes come one at a time, and without the first 8. Put in front of the key
change, each of these has to end the attempt: [our choice, as section 32, row
15, has it]

| In front of the key change | Why |
|---|---|
| 17 times the notice | more than 16 |
| `14 00`, `01 01` and 257 bytes | more than 256 behind the length field |
| `02`, a bell | neither of the two messages |

[scratch check, 2026-12-13]

### 34.5 The clear messages after ServerInit, and a login key of type 30

```
viewer description    21 00 00 3e 00 01                                 type, 62 bytes follow, version
                      00 00 00 02                                       the program
                      00 00 00 07 00 00 00 01 00 00 00 00               7.1.0
                      00 00 00 1b 00 00 00 02 00 00 00 01               27.2.1
                      b0 00 0c 03 90 00 00 00 00 00 40 00 00 00 00 00   the bits
                      00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
encryption request    12 00 00 01 00 01 00 01 00 00 00 01
control mode          0a 00 00 01
status notice         14 00 00 04 00 01 00 04
encryption follow-up  12 00 00 02 00 01 00 00
SetEncodings, ours    02 00 00 0d 00 00 00 10 00 00 00 06 00 00 00 01
                      00 00 00 00 00 00 04 50 00 00 04 4c 00 00 04 51
                      00 00 04 55 00 00 04 53 00 00 04 56 ff ff ff 11
                      ff ff ff 21 00 00 04 4d
bits, short set       b0 00 08 01                                       and 28 zero bytes
```

The viewer description, the encryption request, the control mode and the
follow-up are what Apple's viewer sent (sections 33.6 and 33.8), and our own
program has sent the same. The status notice is what the Mac sent before its
key change, on both days. "SetEncodings, ours" is the list of section 12.1,
which a Mac has been sent in two whole starts (section 33.9). The client writes
the viewer description, the encryption request, the control mode and this list
in one piece, 138 bytes, and the follow-up by itself after the key change
(section 3.2). "Bits, short set" is for E5: the 32 bytes that take the place
of the bits in the viewer description there (section 7.2). [own capture,
2026-12-13, Apple's viewer logged in; own capture, 2026-12-16, Apple's viewer
in a Standard session; own observation, 2026-12-13, our first session; own
observation, 2026-12-16, our start; our choice]

The login key after a type 30 login with the numbers of rfb.md, section 15.3
is the line "MD5 of the secret (key)" of that example.

### 34.6 The messages of a Standard session: vectors S1 to S20

Made by us, from the tables above, with made-up numbers, names and texts.
Where compressed data is needed it is written with stored blocks, so that it
can be checked by eye: rfb.md, section 7.7, explains the form. A line has the
bytes, then at least two spaces, then a remark. S1, S4, S5, the second form of
S3, and S21 are bytes that Apple's viewer or a Mac sent in our recordings.
None of the others has been seen by or from a Mac: they prove that a reader
follows these notes, and not that the notes are right.

**Vector S1**, control mode, control (section 7.4):

```
0a 00 00 01
```

**Vector S2**, automatic updates for a framebuffer of 2560 by 1600, display 0
(section 11.2):

```
09 00 00 01 00 00 00 00 00 00 00 00 0a 00 06 40
```

**Vector S3**, display choice, one display with the number 2,773,443 (section
17.2):

```
0d 00 00 00 00 2a 51 c3
```

All displays together, the form Apple's viewer sent (section 33.8):

```
0d 01 00 00 00 00 00 00
```

**Vector S4**, host scale one half (section 17.3), as Apple's viewer sent it:

```
08 00 3f e0 00 00 00 00 00 00
```

**Vector S5**, clipboard watch on (section 16.3), as Apple's viewer sent it.
Off has `02` as its fourth byte:

```
15 00 00 01 00 00 00 00
```

**Vector S6**, display request, 196 bytes: the changeable form, one mode of
1204 by 2616 pixels, logical 602 by 1308, at 50 Hz (section 18.2). The length
field is 192, the display's own size 184. S19 is the fixed form:

```
1d 00 00 c0 00 01 00 01 00 00 00 00               type, length, version, one display, flags
00 b8                                             size of the display's description
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00   120 free bytes
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00
00 00 00 01 00 00 00 04                           can be changed; kind 4
42 e7 ad c5 43 7b b0 df                           115.8394 and 251.6909 millimetres
00 00 04 b4 00 00 0a 38                           largest size 1204 by 2616
00 00 00 00 00 00 00 07 00 01                     mode 0 twice, rotation field, one mode
00 00 04 b4 00 00 0a 38                           the mode: 1204 by 2616 pixels
00 00 02 5a 00 00 05 1c                           logical 602 by 1308
40 49 00 00 00 00 00 00                           50 Hz
00 00 00 00                                       no high dynamic range
```

**Vector S7**, a display layout with two displays, 146 bytes with the
rectangle's header (section 17.1). A place is written y, x, height, width, the
order section 17.1 reads; the second display stands to the right of the first.
Expected: framebuffer 2560 by 1600, logical 1280 by 800, current display
2,773,443, can be changed, two displays, the first one main with its own scale
2:

```
00 00 00 00 00 00 00 00 00 00 04 51               rectangle header, encoding 1105
00 84                                             132 bytes follow: 20 and twice 56
00 05                                             version
05 00 03 20 0a 00 06 40                           logical 1280 by 800, pixels 2560 by 1600
00 2a 51 c3                                       current display
02 00 00 00                                       flag: can be changed
00 01
40 00 00 00 00 00 00 00 3f f0 00 00 00 00 00 00   first display: scale 2, host scale 1
00 2a 51 c3                                       its number
00 00 00 00 03 20 05 00                           at 0,0, 1280 by 800
00 00 00 00 06 40 0a 00                           in pixels
00 00 00 01                                       main
20 20 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00   pixel format
3f f0 00 00 00 00 00 00 3f f0 00 00 00 00 00 00   second display: scale 1, host scale 1
00 2a 51 c4
00 00 05 00 03 00 04 00                           at x 1280, y 0, 1024 by 768
00 00 0a 00 03 00 04 00
00 00 00 00
20 20 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00
```

**Vector S8**, a new cursor shape, 2 by 2, hot spot 1,1, number 2001 (section
13). Its colours are multiplied by the opacity, as section 13.2 takes them:
expected red, green at half strength, nothing, white; opacity 255, 128, 0,
255. No colour byte is above its pixel's opacity. The fourth byte of each
colour is 0 on purpose: a reader that takes it for the opacity shows nothing:

```
00 01 00 01 00 02 00 02 00 00 04 50               hot spot 1,1; 2 by 2; encoding 1104
00 00 07 d1                                       number
00 00 00 20                                       32 compressed bytes
78 01                                             zlib header
00 14 00 eb ff                                    stored block of 20 bytes
00 00 ff 00 00 80 00 00                           red, green at half strength
00 00 00 00 ff ff ff 00                           nothing, white
ff 80 00 ff                                       opacity
00 00 00 ff ff                                    the flush
```

**Vector S9**, back to that shape. Expected: the same image with hot spot 1,1,
not 0,0:

```
00 00 00 00 00 00 00 00 00 00 04 50
00 00 07 d1 00 00 00 00
```

**Vector S10**, host input source `org.example.keys`, typing protected
(section 14.4):

```
00 00 00 00 00 00 00 00 00 00 04 55
00 18 00 01 00 00 00 01 00 10                     24 bytes follow; version; protected; 16
6f 72 67 2e 65 78 61 6d 70 6c 65 2e 6b 65 79 73   "org.example.keys"
```

**Vector S11**, extra keysyms, two made-up ones (section 14.3):

```
00 00 00 00 00 00 00 00 00 00 04 53
00 0c 00 01 00 02                                 12 bytes follow; version; two
10 00 a0 01 10 00 a0 02
```

**Vector S12**, host model with the texts `Test1,1`, `one` and `two` and the
number 7 (section 10.6). 38 bytes after the rectangle's header; the length
counts everything that follows it, the last number included, as on the wire:

```
00 00 00 00 00 00 00 00 00 00 04 56
00 24 00 02 00 00 00 01 00 00 00 00               36: everything that follows
00 08 00 04 00 04
54 65 73 74 31 2c 31 00 6f 6e 65 00 74 77 6f 00
00 00 00 07
```

**Vector S13**, status notice: the clipboard changed (section 10.5):

```
14 00 00 04 00 01 00 02
```

**Vector S14**, pasteboard data with two items (section 16.4). Expected text:
`héllo ✓`, from the second item. The first, of the type `org.example.x`, has
one other name (`k`, value `v1`) and two bytes of data, and is skipped:

```
1f 00 00 00 00 00 00 00                           type, no promise
00 00 00 5e 00 00 00 6a                           94 bytes after decompression, 106 before
78 01 00 5e 00 a1 ff                              zlib header, stored block of 94 bytes
00 00 00 02                                       two items
00 00 00 0d 6f 72 67 2e 65 78 61 6d 70 6c 65 2e   "org.example.x"
78 00 00 00 00
00 00 00 01 00 00 00 01 6b 00 00 00 02 76 31      one other name: "k", "v1"
00 00 00 02 01 02                                 data
00 00 00 16                                       22
70 75 62 6c 69 63 2e 75 74 66 38 2d 70 6c 61 69   "public.utf8-plain-text"
6e 2d 74 65 78 74
00 00 00 00 00 00 00 00                           unused; no other names
00 00 00 0a 68 c3 a9 6c 6c 6f 20 e2 9c 93         10 bytes of text
00 00 00 ff ff                                    the flush
```

**Vector S15**, an empty clipboard. Expected: no items, no error:

```
1f 00 00 00 00 00 00 00 00 00 00 00 00 00 00 07
78 01 00 00 00 ff ff
```

**Vector S16**, two zlib pictures in two updates, the second continuing the
stream of the first (sections 12.3 and 12.4). Expected: red and green at 0,0
and 1,0, then blue at 2,0:

```
00 00 00 01                                       an update with one rectangle
00 00 00 00 00 02 00 01 00 00 00 06               at 0,0, 2 by 1, encoding 6
00 00 00 14                                       20 compressed bytes
78 01 00 08 00 f7 ff                              zlib header, stored block of 8 bytes
00 00 ff 00 00 ff 00 00                           red, green
00 00 00 ff ff                                    the flush
00 00 00 01                                       the next update
00 02 00 00 00 01 00 01 00 00 00 06               at 2,0, 1 by 1, encoding 6
00 00 00 0e                                       14 compressed bytes
00 04 00 fb ff                                    stored block of 4 bytes, no zlib header
ff 00 00 00                                       blue
00 00 00 ff ff
```

**Vector S17**, the second update again, this time with a stream of its own.
After the first update of S16 it must give the same blue pixel. Sent to a
reader that has had no zlib picture before, S17 is correct and the second
update of S16 is damaged data:

```
00 00 00 01
00 02 00 00 00 01 00 01 00 00 00 06
00 00 00 10                                       16 compressed bytes
78 01 00 04 00 fb ff ff 00 00 00 00 00 00 ff ff
```

**Vector S18**, Option and then Command on the left, pressed, in the values of
section 14.2. They rest on the vendored kit's habit:

```
04 01 00 00 00 00 ff e7                           Option
04 01 00 00 00 00 ff ed                           Command
```

**Vector S19**, display request in the fixed form, 196 bytes: the request of
session 1 of E10 (section 18.3) to a Mac whose ServerInit says 2560 by 1600.
Pixels and logical size are the same. The rate is 50 Hz, as in S6, where E10
itself sends 60:

```
1d 00 00 c0 00 01 00 01 00 00 00 00               type, length, version, one display, flags
00 b8                                             size of the display's description
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00   120 free bytes
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00                           cannot be changed; kind 0
43 f6 4d 93 43 99 f0 7c                           492.6060 and 307.8788 millimetres
00 00 0a 00 00 00 06 40                           largest size 2560 by 1600
00 00 00 00 00 00 00 00 00 01                     mode 0 twice, rotation field, one mode
00 00 0a 00 00 00 06 40                           the mode: 2560 by 1600 pixels
00 00 0a 00 00 00 06 40                           logical the same
40 49 00 00 00 00 00 00                           50 Hz
00 00 00 00                                       no high dynamic range
```

**Vector S20**, the requests of sessions 2 and 3 of E10 to the same Mac, as
changes to S19. A line has an offset in the whole message, then the bytes that
replace those of S19 from there on. The first part alone is the request of
session 2:

```
at 142   43 76 4d 93 43 19 f0 7c                  246.3030 and 153.9394 millimetres
at 176   00 00 05 00 00 00 03 20                  logical 1280 by 800
```

With the second part as well it is the request of session 3:

```
at 134   00 00 00 01 00 00 00 04                  can be changed; kind 4
at 162   00 00 00 07                              rotation field
```

**Vector S21**, the display layout as the Mac sent it first in the Standard
session (sections 17.1 and 33.8), 90 bytes with the rectangle's header.
Expected: framebuffer 2880 by 1800, logical 1440 by 900, no current display,
the flags 4, one display, number 1, main, its own scale 2 and the host scale 1:

```
00 00 00 00 00 00 00 00 00 00 04 51               rectangle header, encoding 1105
00 4c                                             76 bytes follow: 20 and 56
00 05                                             version
05 a0 03 84 0b 40 07 08                           logical 1440 by 900, pixels 2880 by 1800
ff ff ff ff                                       no current display
00 00 00 04                                       flags
00 01                                             one display
40 00 00 00 00 00 00 00 3f f0 00 00 00 00 00 00   scale 2, host scale 1
00 00 00 01                                       its number
00 00 00 00 03 84 05 a0                           0, 0, height 900, width 1440
00 00 00 00 07 08 0b 40                           in pixels
00 00 00 01                                       main
20 20 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00   pixel format, depth 32
```

**Vector S22**, the pointer's place as an update with one rectangle 1100, at a
made-up place (section 13.3). Expected: the place 100, 200, and nothing after
the header:

```
00 00 00 01                                       an update with one rectangle
00 64 00 c8 00 00 00 00 00 00 04 4c               at 100,200, no size, encoding 1100
```

**Adaptive tiles**, the two pieces the source is clear about (section 12.6). A
colour with brightness `51`, blue difference `16` and red difference `2d`, all
hexadecimal, is the 20-bit number `515ad`. The repeat field for n = 1 is
`10000`, for 2 `10001`, for 15 `11110`, for 16 `11111 00000000` and for 143
`11111 01111111`, in bits. From 144 on the order of the groups of seven bits
matters, which is not known. No vector of a whole rectangle can be made.

[scratch check, 2026-12-13: built by one program and read back by a second
one, which takes the bytes from this file as it stands]

None of these stands in a record here. Section 34.4 shows what a record around
a message looks like.

### 34.7 A media offer

A message with made-up content, to test an encoder and a parser. The proposals
are the plain texts `AUDIO` and `VIDEO-1`, which are **not** valid proposals.
A = 5, P = 7, Q = 0, version 2, option bits `07 00 00 00`, 232 bytes in all.

```
media offer
1c 00 00 e4 00 02 07 00 00 00 00 05 00 07 00 00
00 00 00 00 00 01 02 03 04 05 06 07 08 09 0a 0b
0c 0d 0e 0f 20 21 22 23 24 25 26 27 28 29 2a 2b
2c 2d 2e 2f 30 31 32 33 34 35 36 37 38 39 3a 3b
3c 3d 3e 3f 40 41 42 43 44 45 46 47 48 49 4a 4b
4c 4d 50 51 52 53 54 55 56 57 58 59 5a 5b 5c 5d
5e 5f 60 61 62 63 64 65 66 67 68 69 6a 6b 6c 6d
6e 6f 70 71 72 73 74 75 76 77 78 79 7a 7b 7c 7d
41 55 44 49 4f 80 81 82 83 84 85 86 87 88 89 8a
8b 8c 8d 8e 8f 90 91 92 93 94 95 96 97 98 99 9a
9b 9c 9d 9e 9f a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa
ab ac ad b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 ba bb bc
bd be bf c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 ca cb cc
cd ce cf d0 d1 d2 d3 d4 d5 d6 d7 d8 d9 da db dc
dd 56 49 44 45 4f 2d 31
```

The identifier is 00 to 0f. The four keys start with 20, 50, 80 and b0 and
count up by one. [scratch check, 2026-12-13]

Inputs a parser of this layout must refuse: the same bytes with the length
field one higher or one lower; with A raised to 6; with Q set to 2 and nothing
added; cut off after 36 bytes; cut off after 127. [our choice]

### 34.8 Protected media packets

Made-up keys after derivation, a made-up 12-byte readable part (**not** a
valid RTP header; its content does not matter for this test), and one text of
41 bytes. The source identifier is 0badcafe in all of them.

```
packet protection
packet-key    10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f 20 21 22 23 24 25 26 27 28 29 2a 2b 2c 2d 2e 2f
tag-key       60 61 62 63 64 65 66 67 68 69 6a 6b 6c 6d 6e 6f 70 71 72 73
packet-salt   a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa ab ac ad
readable      c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 ca cb
plain         61 20 6d 61 64 65 2d 75 70 20 70 69 63 74 75 72 65 20 66 72 61 67 6d 65 6e 74 2c 20 34 31 20 62 79 74 65 73 20 6c 6f 6e 67

P1 rollover 0 sequence 1
block         a0 a1 a2 a3 af 08 6c 59 a8 a9 aa ab ac ac 00 00
encrypted     95 06 a4 be 3b 26 d8 e3 1a ee 1a 94 72 77 87 37 c1 c3 50 ab 51 cb c7 a3 46 b1 5d f1 20 e7 83 20 de c1 b1 64 48 e5 52 c2 95
tag           a3 62 7b 1f 58 09 96 91 a1 76

P2 rollover 0 sequence 65535
block         a0 a1 a2 a3 af 08 6c 59 a8 a9 aa ab 53 52 00 00
encrypted     d8 be 18 d8 30 53 7d 4e 28 3a 3b e0 dd 13 e9 1e d9 33 1a c5 cf ae a4 3f 76 95 02 28 f0 d3 f7 f7 9e fd b2 57 95 6f be e0 3e
tag           4d 66 fc 26 3d eb b5 fd 4e 8b

P3 rollover 1 sequence 0
block         a0 a1 a2 a3 af 08 6c 59 a8 a9 aa aa ac ad 00 00
encrypted     db 44 9b a6 5c 64 9a 87 93 e5 d1 8b bc 1e da 71 b5 5a 0f a9 67 6e f0 17 28 b1 a7 7e 04 60 64 44 2b a5 e7 f1 ef ab 80 9d ac
tag           1e f9 68 81 c7 72 93 d7 51 1a

P4 rollover 65538 sequence 772
block         a0 a1 a2 a3 af 08 6c 59 a8 a8 aa a9 af a9 00 00
encrypted     98 9e 63 e5 1e f9 f0 f1 00 d6 32 6c 28 cb af a0 54 aa f0 f3 a6 f0 be 52 aa de 62 f8 61 37 9e b0 db 09 47 54 74 19 de 19 39
tag           e5 d9 95 4d 9b 5e f8 f5 5e 3a
```

P2 and P3 are neighbours across the restart of the sequence number. Two wrong
tags for P3, for a test that must fail: `96 ed d6 d0 39 87 2a 3e 92 62` when
the rollover count is left at 0 in the tag, and
`7c 14 21 ff 36 36 9d c8 bd 27` when it is left out of the tag altogether.
[scratch check, 2026-12-13, with CommonCrypto, each value computed in two
ways]

### 34.9 Payload shapes

`H0 H1` stands for any two header bytes, since their bits wait for a standard.
The decoding number is 42 in all of them.

```
payload shapes
one unit        H0 H1 00 2a 11 22 33                        gives  H0 H1 11 22 33
two units       H0 H1 00 2a 00 03 aa bb cc 00 02 dd ee      gives  aa bb cc | dd ee
refuse          H0 H1 00 2a                                 one unit with no content
refuse          H0 H1 00 2a 00 00                           type 48, a unit of length 0
refuse          H0 H1 00 2a 00 04 aa bb cc                  type 48, a length beyond the end
refuse          H0 H1 00 2a 00 02 dd ee 00                  type 48, one byte left over
```

[scratch check, 2026-12-13; our choice for what is refused]

### 34.10 Parameter sets of a 4:4:4 stream

Made by Apple's encoder from a pattern of ours, for strips of 3840 by 540. One
set per line, of types 32, 33 and 34.

```
parameter sets 3840 540
40 01 0c 01 ff ff 04 08 00 00 03 00 be 08 00 00 03 00 00 78 17 02 40
42 01 01 04 08 00 00 03 00 be 08 00 00 03 00 00 78 90 00 3c 04 01 10 f9 71 02 f7 22 c8 a5 ff 97 3f 89 fd 4d c0 80 80 80 20
44 01 c0 72 f0 53 24
```

Expected: a description with the codec `hvc1`, 3840 by 540, full range, 8
bits, no colour matrix. On a machine with the right hardware, a decoder
session with hardware required can be made from it. [scratch check,
2026-12-13, macOS 27.2.1 on an M4]

### 34.11 Vectors that wait

| What | Waits for |
|---|---|
| whole rectangles of the encodings 1000 to 1002 and 1011 | E24 and E25 |
| the derivation of the packet keys, protected RTCP packets | RFC 3711 (section 36) |
| whole RTP packets, every RTCP packet | RFC 3550, RFC 2032, RFC 4585 and RFC 5104 (section 36) |
| pieces of one unit (the third shape of section 23.2) | RFC 7798 (section 36) |
| a valid sound or picture proposal, a media answer | E37 |

[inferred]

## 35. What waits for our own observation on a Mac

### 35.1 The questions

Every question that no source we may read answers, in the order of the stages;
only Q58 to Q62, which were added last, stand at the end. "Stops" names what
cannot be finished without the answer. Where it says "nothing", the client has
a way that works whatever the answer is. A question that has been answered
keeps its row and its number, and says so.

| # | Stage | Question | Stops | Settled by |
|---|---|---|---|---|
| Q1 | A1 | **Answered:** the viewer description has 66 bytes, with seven numbers and no text in it, and a Mac took the same bytes from our own program (section 7.2). Left is what the numbers and the bits do | nothing any more | E6, done; E5 for the rest |
| Q2 | A1 | **Answered:** the key request is form A, 14 bytes. One type byte in front of it is enough, and the two have to leave in one piece, as far as one failed try shows (sections 5.2 and 5.4) | nothing any more | E1 and E6, done for this |
| Q3 | A1 | **Answered:** the 4,096-bit prime of type 33 stands in section 5.6; it is the one of type 30, and the published 4,096-bit group of the SRP standard (section 5.6). Left is whether another macOS sends another one | nothing on a Mac that sends this prime. On one with another, type 33 always ends as a mismatch, and on a new host the client then goes on to type 30, which gives the password, encrypted, to a host that has proved nothing (section 5.6) | E2, done on one Mac by way of E6; left are the first Mac and an older macOS, which takes a name and no password |
| Q4 | A1 | **Answered on one Mac and from the standard:** the generator is lengthened in our proof, digests are read as numbers with the most significant byte first, the secret number needs at least 256 bits, and the checks a client owes are those of section 5.7 (section 5.12). Left is whether B is lengthened in our proof when it begins with a zero byte, which the standard cannot settle for Apple's form | nothing any more: about one login in 256 has such a B, and a second try has another one | E4, done for the first part; a login in which B begins with a zero byte, for the rest |
| Q5 | A1 | **Answered from the standard:** what SRP promises against someone who listens and against a false host (section 5.12, question 7). Left is whether Apple's departures keep it, which is our inference | nothing; the wording of our security claims | RFC 5054 and RFC 2945, read |
| Q6 | A1 | **Answered in part:** a refusal is a login frame with nothing in it, one second after our proof, then a SecurityResult of 1 and no reason. An unknown account gets a whole challenge and is refused only after the proof, and a wrong proof for a real account is answered in the same way after the same time (section 5.9); that is one of the two ways the SRP standard allows. Left is whether the Mac waits longer or locks after several tries, and whether it gives the same salt and rounds to the same unknown name, as the standard asks of a server that hides unknown names | nothing any more: one sentence of the app covers both | E2, E4 and E6, done for this; E4 and E2 for the rest |
| Q7 | A1 | **Answered:** the login frames have no step number. The first field, and each count behind it, counts what follows it. The Mac's proof stands in the same frame, with the same number 2 in it (sections 5.6 and 5.9) | nothing any more | E2 and E6, done |
| Q8 | A1 | What the two top bits of `c1` mean (section 7.1) | nothing | E5 |
| Q9 | A1 | What the encryption follow-up does, and how the Mac knows where our clear bytes end (sections 3.2 and 7.3). In all five sessions known it went out after the key change | nothing, as long as we send the recorded bytes in the recorded order | E5 |
| Q10 | A1 | Whether the key changes again, and the five questions of section 8.2 | a reconnection each time one comes: the first version does not follow it (section 8.2) | E8 |
| Q11 | A1 | **Answered on one Mac:** ECB in type 30 (section 6.3) | nothing any more | E7, done for this |
| Q12 | A1 | Whether a Mac gives an encrypted session after type 30 (section 6.4) | the fallback of section 4.5 | E7 |
| Q13 | A1 | The three missing layouts of type 36 (section 6.1) | type 36 | E3 for the first; for the other two a whole login by the account's owner, once the first is known |
| Q14 | A1 | Which macOS versions list which logins (section 4.6) | nothing: the list is read each time | E9 |
| Q15 | A1 | How long a Mac waits for a login message (section 32.1) | nothing | E1, left waiting |
| Q16 | A1 | Which names of an account are accepted, and which form of an accented password (sections 5.1 and 5.7). One name and one password, as the owner gave them, worked. The SRP standard prepares both with SASLprep, which is not among our sources, and whether Apple does is not known | A1 for other users | E4 with such an account |
| Q17 | A1 | Whether `SecKeyCreateWithData` takes the DER form on iOS as it does on macOS (section 5.4) | nothing: the header says so | a unit test on the iOS simulator; no Mac |
| Q18 | A2 | **Answered on one Mac:** how a session starts that shows the Mac's own screen, and what brings the first layout. Apple's viewer sends no display request in a Standard session; the first layout came unasked right after the key change, and its order is in section 3.1. Ours began without a display request and without the automatic updates message, and got the whole screen (sections 3.4, 33.7 and 33.8). Our own start of section 3.1 brought pictures that move, and the first layout came to it once 1101 was on the list, never without it (sections 3.4 and 33.9). Left is whether other Macs and other versions of macOS tie the layout to 1101 too | nothing on a Mac that does what this one does. On one that sends no layout, DesktopSize and the size of ServerInit stand in, and the host scale and the display choice by number wait for it | E10, done by Apple's viewer and with our own list; E37 |
| Q19 | A2 | Whether pointer positions are counted in the logical or in the pixel size (section 15.2). At the host scale Apple's viewer chose, both are the same (section 17.3) | A2 at the full size of a Retina Mac only | E13, E37 |
| Q20 | A2 | The keysyms for Option, Command and fn, and what the four extra keysyms are (sections 14.2 and 14.3) | the keyboard of A2 | E19, E37 |
| Q21 | A2 | Whether the clipboard comes by itself, and the layout of the clipboard request (section 16.3) | receiving the clipboard, if the Mac does not send it by itself | E17, E37 |
| Q22 | A2 | Whether a Mac takes text beyond Latin-1 from a client, and how (section 16.2) | nothing: Latin-1 works without it | E18 |
| Q23 | A2 | **Answered for 16 and 6:** one compression stream for the whole session, also for a picture that moves (section 12.4). Left is whether the cursor shapes (1104) go on in one stream, and, should 1000 to 1002 ever be listed, whether they share one stream with 6 | nothing: the rule of section 12.4 works either way for 1104, and 1000 to 1002 are not listed | E11, done for this; E14 for 1104 |
| Q24 | A2 | The layouts of encodings 1000, 1001 and 1002 (section 12.5) | a smaller or lossy picture in A2 | E24 for 1002, the same kind of capture for the others |
| Q25 | A2 | The ten questions about the adaptive tiles (section 12.6) | the adaptive tiles | E25 |
| Q26 | A2 | **Answered in part:** the complete list of Apple's viewer, twice (section 12.1); a Mac sends 16, 6 and 0, each when no other picture stands before it in our list, and 1011 for Apple's; for the cursor it prefers 1104 to -239 wherever they stand, and sends -239 where 1104 is not listed; for the size it sends 1105 when 1101 is listed, -223 when it is not, and nothing when neither 1101 nor -223 is (sections 3.4, 12.1 and 33.9). Left is what 1101 is, since none ever came, and whether a list without some of the numbers from 1104 to 1110 changes what comes | nothing: we list 1101 and -223 | E11, done for the pictures; E6 and E37, done for Apple's list; E10, done for ours on one Mac |
| Q27 | A2 | **Answered in part:** after the automatic updates message changes come by themselves, as fast as the screen changes, without another request (section 11.2). Left is how it is switched off, how it treats a slow client, and whether changes come for a client that sends only requests | the choice of section 11.4 | E12, done for the first part |
| Q28 | A2 | Whether arming again can loop, and whether it is needed without video (section 11.3) | nothing: the brake is there | E16 |
| Q29 | A2 | **Answered in part:** in the one shape seen no colour was above its opacity, so the colours are most likely multiplied by it (section 13.2), and a shape with data and the form without data were both seen (section 13.1). Left: what "hidden" looks like, and whether every new shape is also the current one | nothing | E15 |
| Q30 | A2 | The wheel: direction, size of a step, sideways (section 15.1) | nothing | E20, E37 |
| Q31 | A2 | What a Mac shows when no display is chosen, and what answers a choice (section 17.2). The choice of all displays was seen; the layout that followed it in Apple's session came after a host scale, and to our own starts the choice brought no layout when the list lacked 1101 | nothing: a timer covers it | E21 |
| Q32 | A2 | What observe does, whether the mode can change in mid-session, and whether a Mac asks its user for permission before control and what the client sees meanwhile (section 7.4) | a clear message to the person in A2 | E22 |
| Q33 | A2 | Whether the bits of the viewer description stand for message types. Bit 21 speaks against it (section 7.2) | nothing | E23 |
| Q34 | A2 | Whether one message of ours may run over several records (section 9.5) | nothing: longer text is refused | E34 |
| Q35 | A2 | What the Mac does when the account that logs in is not the one at its screen. The write-up mentions such a path in passing, in its section 7.1, and says that the Mac picks its login window or a blank screen by looking at the running session (section 7.4) | nothing known | E33 |
| Q36 | A2 | **Answered in part:** the host scale is answered by a display layout, or by DesktopSize when 1101 is not listed, with the pixel size scaled, and by nothing when neither 1101 nor -223 is; a request that reaches the Mac before the answer brings nothing, and one in the old size sent 0.02 seconds after the host scale was followed by pictures in the new size, most likely because it reached the Mac after the change (sections 17.3 and 33.9). Left: in which size positions are counted then, other scales, and a second change | a setting for slow links | E32, done for 0.5 |
| Q37 | A2 | The colour space of the pixel values (section 12.2) | nothing | E26 |
| Q38 | A2 | Any way to ask for a curtain (section 7.4) | nothing, if it is left out | question 6 of section 37 |
| Q39 | A2 | **Answered in part:** the status notice 4 is most likely the Mac's sign of life: it came every 2.1 seconds whenever nothing else had been sent, and once before the key change (sections 3.3 and 10.5). Left: the "promise" of the pasteboard data, and the messages behind the bits 21, 30, 32, 35 and 81 (sections 16.4 and 7.2) | nothing | counting them in real sessions, done for the notices |
| Q40 | A3 | The sizes, shapes and scales of a requested display that a Mac accepts, upright ones above all (section 18.4) | A3 | E27 |
| Q41 | A3 | Whether a requested display, and a change of its size, work without video, and on which Macs (sections 18.5 and 18.6) | A3 | E10, E28, E31 |
| Q42 | A3 | What a refused or broken request does (section 18.2) | nothing: a timer covers it | E29 |
| Q43 | A3 | What a requested display leaves behind on the Mac (section 18.7) | shipping A3 | E30 |
| Q44 | A4 | Whether an iPhone decodes 4:4:4 HEVC in hardware, and fast enough for four strips at 60 pictures a second (section 25.2) | A4 altogether, so it comes first | E40 |
| Q45 | A4, A5 | The content of the sound and the picture proposal, and the layout of the media answer (sections 20.6 and 20.7) | A4 and A5 | E37, and the documents of section 36.3 to read what it brings |
| Q46 | A4 | Which address and port the Mac sends its packets to, and who has to send first (section 21.2) | A4 | E36 |
| Q47 | A4 | When the media offer may be sent, and whether encoding 1010 must be listed for it (sections 20.1 and 20.2) | A4 | E35, E37 |
| Q48 | A4 | How high a strip is and where it goes, where a picture ends, how decoding numbers rise, the colour matrix, whether small pictures have four strips (sections 23.3 to 24.3) | a right picture in A4 | E38 |
| Q49 | A4 | What a Mac that cannot do High Performance answers: an Intel Mac, an older macOS, a Mac with no display (section 19.2) | nothing; the fallback covers it | Apple's public support page on Screen Sharing, for the requirements; E42 for the behaviour |
| Q50 | A4 | How media is ended with the session staying up, and whether rectangles go on during media (sections 19.1 and 29.4) | nothing; connecting again covers it | E43 |
| Q51 | A4 | How the Mac adapts its bit rate (section 26.4) | nothing; quality on slow networks | E39, and the fields found by E37 |
| Q52 | A4 | What the confirmation packet (type 204) counts, what name it carries, and whether the Mac sends lost packets again (section 26.1) | nothing; recovery is slower without it | E39 |
| Q53 | A4 | How large the packets are, and whether media gets through a tunnel and a mobile network (sections 21.1 and 21.3) | nothing; the fallback covers it | E36, E41 |
| Q54 | A4 | Whether a change of size works as section 27 says, with fresh keys | resizing in A4 | E45 |
| Q55 | A4 | What a second picture stream is for, and its port (section 21.1) | nothing: we never ask for one | not needed |
| Q56 | A4 | Whether media keys must be new in each round (section 22.7) | nothing: ours always are | not needed |
| Q57 | A5 | The sound: sampling rate, channels, samples per packet, layout of a packet, how it is aligned with the picture (section 28.1) | A5 | E44 |
| Q58 | A1 | **Answered in part:** the list and the key reply do not depend on answering the greeting with 3.889 or with 3.8 (section 4.1). Left is whether anything later does | nothing: we answer 3.889, as was recorded | E1, done for the first part; E5 |
| Q59 | A2 | **Answered on one Mac, but for a picture looked at:** the Mac announces our own 32-bit format in ServerInit and takes Apple's form with a depth of 32 as well; ZRLE's compact pixel has 3 bytes at our depth of 24 and also at 32, where the RFC asks for 4; the Mac follows SetPixelFormat inside records, and ZRLE in our format has the bytes of red and blue where Raw in that format has them (sections 12.2 and 33.9). Left is whether the byte our format calls red holds red, which nobody looked at; the zlib picture's pixels; ZRLE after a change of format; and other Macs | nothing at our depth of 24 on this Mac; that colours look right, which no check of ours can tell | E6, done for the first part; E10, done for the compact pixel and the order of the bytes; E11 for a picture looked at |
| Q60 | A2 | **Answered:** ServerInit has the size in pixels; the first layout gave the same 2880 by 1800 in pixels and 1440 by 900 as the logical size (sections 7.1 and 17.1). Left is what the 22 bytes in front of the Mac's name are; their six bytes that are not zero changed between two days (section 7.1) | nothing | E10 and E37, done for the size |
| Q61 | A2 | **Answered in part:** the second rectangle of a display is in the pixels the Mac sends, the first in the logical size, the height comes before the width, and the 2 bytes at offset 20 were 1 with one display (section 17.1). Left: whether x or y comes first, how a negative position is written, and what the flag 4 is | nothing, with one display | E10, done for this; E21 |
| Q62 | A2 | **Answered in part:** the rectangle 1100 counts in the picture's pixels: at the host scale 0.5 its place was halved (section 13.3). It came together with the cursor shape: right behind the first whole picture in Apple's session and the first large one in our starts that got one, and with no such picture in our two starts that were told no size. Left is whether it is the pointer's place and follows it, and when else it comes | nothing: without it the client draws the pointer where it put it | E10, done for the size; E15, E37 |

[needs our own observation, every row]

### 35.2 The experiments

"Login" means that the name and the password of a real account are used,
entered by its owner. "Picture" means something we put on that Mac's screen.
"The owner" is the owner of the two Macs and the phone, and means that he has
to do something himself. No host name, address, account or password goes into
what is written down. E40 needs no Mac. E1 to E3 and E9 can be made on a Mac
against itself, as the greeting was read in section 33.1. Everything else
needs two Macs, or a Mac and the phone, because the work plan for this client
says that macOS does not share its screen with itself; we have not tried.
Everything from E10 to E35 and from E37 on, E40 aside, needs a client or a
relay that logs in and reads records. Our scratch program of section 33.7 is
such a client, so the experiments of stage A2 need not wait for PlusARD. [own
observation, 2026-12-13, a whole screen; inferred]

**What to do first.** [our choice, every item]

1. E10 with our own list is done on one Mac (section 33.9): it brought the
   first layout once 1101 was listed, Apple's cursor, and ZRLE with the
   compact pixel and the order of bytes section 12.2 expects. Left of it and
   of E11: one whole picture with a red area, decoded and looked at by a
   person (Q59), which can go with the first live run of our client itself. It
   sends no key and no pointer event.
2. The rest of E37: Apple's viewer through the second relay in a Standard
   session in which the owner types two keys with Option and Command, clicks
   once at a known place, turns the wheel and copies a word (Q19, Q20, Q21,
   Q30, Q62). This sends input to the Mac, by the owner's hand in Apple's app.
3. E2 on the first Mac and on the oldest macOS that can be had, because a
   second prime would send every new user of such a Mac to type 30 (section
   5.6). It needs no password, and by what we saw no real account.
4. The variations of E5, the four tries of section 7.2 among them.
5. Without a Mac: E40, which can stop stage A4. E36 needs no code of ours.

**What still stops the first two stages.** Stage A1: nothing stops its code.
E4, E5, E6 and E7 have each been done as far as their rows say (sections 33.6
to 33.8), and the SRP standard has answered what was left to it (section
5.12). A throwaway client written from sections 3 to 9 alone, with no other
source open, logged in to a fake Mac written from the same sections, went
through every ending of section 29.2 and read both recordings of the login
(section 33.2). The stage is done when PlusARD itself has come
as far as our scratch programs (section 3.5). Three things beside the main way
wait: type 36 for its three layouts (Q13); an encrypted session after type 30
for one try (Q12); and for some users the login itself, because only one form
of one name and one password has been tried (Q16). Stage A2: its code can be
begun, and these are the facts that its end waits for: [inferred from section
35.1]

| What is not known | What it holds up | The smallest step |
|---|---|---|
| whether the byte our format calls red holds red, in ZRLE and in the zlib picture (Q59). The compact pixel and the order of the bytes are settled on one Mac (section 33.9) | colours that look right; nothing fails without it | look at one decoded picture with a red area in it (E11) |
| in which size pointer positions are counted (Q19) | every click on a Retina Mac at the full size; at the host scale of Apple's viewer nothing | one click (E13, or E37 with a click) |
| which keysyms are Option and Command (Q20) | shortcuts. Letters, Control and Shift do not wait for it | each candidate pressed once, with a key viewer in front (E19), or Apple's own seen through the relay (E37) |
| whether the clipboard comes by itself, and how to ask for it (Q21) | the clipboard from the Mac. The way to it does not wait | watch on, copy one word (E17, or E37) |
| whether 1100 is the pointer's place (Q62) | that our drawn pointer follows a person at the Mac. Nothing else | move the mouse at the Mac (E15) |
| what a client sees while the Mac asks its user for permission (Q32) | one sentence of the app | a login with an account that may not control (E22) |

[needs our own observation, every row; inferred]

What was in this table and has been seen: that changes come by themselves
after the automatic updates message, in one compression stream (Q23, Q27),
and how a Standard session of Apple's viewer starts (Q18); and, on one Mac,
that our own list brings the first layout and Apple's cursor shape once it has
1101 (Q18, Q26), and how many bytes ZRLE's compact pixel has and that its
bytes of red and blue move as the format moves them (Q59). [own capture,
2026-12-16, Apple's viewer in a Standard session; own observation, 2026-12-16,
our automatic updates; own observation, 2026-12-16, our start]

Apple's adaptive tiles and the three reduced pictures (Q24, Q25) are not in
this table: stage A2 can be finished without them, and is then much larger on
the wire than Apple's viewer is (section 12.8). [our choice]

**Two relays of ours.** The first only passes bytes on and writes them down
(E6). Sections 33.5 and 33.6 are what it recorded. It sees everything up to the
key change and nothing after it, because it has no login key. The second (E37)
ends the login on both sides: to Apple's viewer it is the Mac, and to the Mac
it is a client. It is made of the parts of stage A1, and the account's
password has to be put into it. It exists since 2026-12-16, and section 33.8
is its first recording: a whole Standard session, with the display choice,
the host scale, the clipboard watch and Apple's whole list. What it has not
yet been shown is a session with input, in which it would see which keysyms
Apple's viewer sends for Option and Command (Q20), how it asks for the
clipboard (Q21), in which size it counts positions (Q19), and the media offer
(E37). [own capture, 2026-12-13, Apple's viewer and a Mac and own capture,
2026-12-13, Apple's viewer logged in, for what the first one does; own
capture, 2026-12-16, Apple's viewer in a Standard session; inferred]

**Steering Apple's viewer.** E37 wants a certain mode from it, and E6 the
login 33, which it took by itself in all three of our recordings when it was
offered the Mac's whole list (sections 33.5, 33.6 and 33.8), and not when it
was offered 33 alone (section 4.4). The write-up names settings that a viewer
takes together with the address it is to open. As in section 12.1 it does not
say outright whose viewer that is, and we take it for Apple's: [write-up,
section 8.9.2 and appendix B; own capture, 2026-12-16, Apple's viewer in a
Standard session; own observation, 2026-12-16, login 33 offered alone]

| Name | What it decides | Basis |
|---|---|---|
| `quality` | which of the lists of section 12.1 the viewer sends | seen |
| `control` | control or observe (section 7.4) | stated; taken from the viewer's configuration and not from traffic, like the next two |
| `displayID` | the display choice (section 17.2) | stated |
| `numVirtualDisplays` | the number of displays in a display request (section 18.2) | stated |
| `auth`, `encrypt`, `hdr`, `panning` | by their names: the login, encryption, high dynamic range, and how the view moves. Nothing more is said | stated; gap for the values |

It gives neither the form in which they go into the address nor a list of
values for any of them. `auth` is the first to try if the viewer ever picks
another login than 33 in E6, and `quality` to choose the mode in E37: only the
highest of its lists has encoding 1010 in it. [write-up, section 8.9.2 and
appendix B; inferred for whose viewer it is and for the use; needs our own
observation]

| # | Stage | What it settles | The smallest experiment | Needs |
|---|---|---|---|---|
| E1 | A1 | **Done on one Mac** (section 33.5), except for the wait. Section 5.4 whole; that one type byte is enough, and that it has to leave with the request, as far as one failed try shows; the size of the RSA key; that the key is the same the next time (Q2, Q15, Q58) | What was done: connect, answer 3.889, send `21` and form A in one piece, read the reply, close; once more; once after answering 3.8; and with form B and in two pieces, which the Mac does not take. Left: leave one connection waiting after the list and one after the key reply, to see how long they stay open | nothing: no account, no password |
| E2 | A1 | **Done on one Mac**, for a name that does not exist and for a real one, by way of E4 and E6 (sections 33.5 and 33.6). The login frame; the block of g; the prime, and that it is the one of type 30 (section 5.6); what an unknown name gets; the rounds of a real account (Q3, Q6, Q7). **Left:** the prime of other Macs (Q3), and whether an unknown name gets the same salt and rounds twice (Q6) | The same with the first Mac, and with any Mac that has an older macOS: is its prime the one of section 5.6? Send the type byte and the key request, then the hello with the name, read the challenge, close. Write down sizes, the number at offset 4, control byte, rounds, option text and the SHA-256 digest of the prime, not the salt. Twice with the same made-up name: compare the digests of the two salts | a name and no password. A made-up name was enough for the Mac we know. Tell the owner first: with a real one it may count as a failed login |
| E3 | A1 | Whether the challenge of type 36 stands in the login frame (Q13) | The same with type 36: `24` and the name in the clear, in one piece (section 6.1), read what comes, close | an account name, no password; a network where showing it is fine |
| E4 | A1 | **Done once on one Mac** (section 33.6): all of section 5.7; the Mac's proof; that a wrong proof for a real account is refused as an unknown name was (Q4, Q6). **Left:** whether the time before a refusal grows, and which names and passwords are taken (Q6, Q16) | What was done: one login with the generator in the wrong form, then a right one. Left: two wrong passwords, one after the other, with the times written down, then a right one; and one login each with the long name of the account and with an accented password | a login, by the owner |
| E5 | A1 | **Its main run is done on one Mac** (sections 33.6 and 33.7): the login key, the key change, both directions of section 9, the smallest request and its answer. **Left:** what may be changed or left out (Q1, Q8, Q9, Q58) | The session of section 3.5 again, and then one change at a time, each in a session that may break: with 3.8 as the answer to the greeting, with `01` for `c1`, with the two sets of other numbers in the viewer description, with its short set of bits and without the description (section 7.2; the bits are in section 34.5), without the control mode, without the follow-up, and with the follow-up in one piece with step 8, before the key change (section 3.2). Write down each time whether a status notice comes in the clear, and the numbers of those in records | a login. No look at the Mac's screen |
| E6 | A1 | **Done** (sections 33.5 and 33.6): the key request as Apple's viewer sends it, the layouts of the login, a refusal, the frame of the Mac's proof, ServerInit, the viewer description, SetEncodings, both encryption messages and the order (Q1, Q2, Q3, Q6, Q7, Q26, Q59) | Apple's Screen Sharing app on one Mac, connected to the other through the first relay, which writes down both directions: once with a made-up name and password, once with those of a real account. A moment after the picture has come, the app is closed. The recording holds no password, but it has the account's salt and the Mac's name, and the name of the account if the app picks type 36: scrub before keeping. If the app picks type 30, the password is in it, encrypted: delete it | a login, for the second part. To be repeated only for another macOS or another version of the app |
| E7 | A1 | **First half done on one Mac** (section 33.6): type 30's cipher mode, and that our login is accepted (Q11; rfb.md, section 15.6, row 2). **Left:** the session after it (Q12) | One type 30 login with ECB. Then ClientInit and the messages of step 8; does a key change come, and does the MD5 digest of the secret open it? | a login, by the owner |
| E8 | A1 | Whether the key changes again (Q10) | A session left open for some hours with the picture moving, counting key changes, with a change of resolution and a lock of the screen in it | a login, and the owner for the lock |
| E9 | A1 | Section 4.6 (Q14) | The list of any Mac that can be reached with a macOS older than 27 | such a Mac. No account, no login |
| E10 | A2 | **Its session 4 is done** (sections 33.7 and 33.8), **and so is our own start, on one Mac** (section 33.9): with our list of 13 the first layout came, 1104 and 1100 came, pictures moved, and ZRLE was decoded at both depths, with a compact pixel of 3 bytes and the bytes of red and blue moving as the format moves them; 1101 is what brings the layout. **Left:** a picture with a red area, decoded and looked at, which nobody did; and what sessions 1 to 3 do, which belong to stage A3 (Q18, Q26, Q41, Q59, Q60, Q61, Q62) | What was done: our scratch program with the start of section 3.1, at the host scale 1 and 0.5, at our depth of 24 and at Apple's 32, then one list at a time; pictures kept in memory and compared by arithmetic. Left: the same with a red area on the Mac's screen and one decoded picture looked at by a person; then the three sessions of section 18.3 for stage A3 | login; picture; a Mac with one display, if there is a choice |
| E11 | A2 | **Done in part** (sections 33.7 to 33.9): 16 and 6 came for a still screen and for a moving one, each in one stream for the session; ZRLE's compact pixel has 3 bytes, and its bytes of red and blue were where Raw had them in the same format. **Left:** a picture looked at, to see that red is red, and the zlib picture's pixels, decoded to the last byte of each picture, which also shows whether a Mac flushes at the end of each one, as rfb.md, section 7.9 needs (Q23, Q26, Q59) | One run each with 16 and with 6 first in the list, a red area on the screen, and one whole picture decoded and looked at | login; any moving picture, with a red area that stays |
| E12 | A2 | **Done for the first part** (section 33.8): changes come by themselves after the automatic updates message. **Left:** whether they come without it, on requests alone, and what a slow reader does to them (Q27) | The same session without the message, requests going on; then with it, the client not reading for two seconds, and the largest delay written down | login; any moving picture |
| E13 | A2 | In which size are pointer positions counted? (Q19) | On a Mac with a Retina screen, click once at the place of a menu in each of the two countings and see which one opens it | login; a Retina display; picture |
| E14 | A2 | Is section 12.4 right that the first two bytes tell? For 6 and 16, which follow rfb.md instead, no second stream ever began (Q23) | The counts of E11 for encoding 1104, in a session in which the pointer changes shape several times | login |
| E15 | A2 | Cursor: what "hidden" looks like; whether every new shape is also the current one; whether 1100 follows the mouse (Q29, Q62) | Move over text, over a link and over a window's edge; type in a text field until the pointer goes; move the mouse at the Mac. Write down every rectangle 1104 and 1100 | login; picture; somebody at the Mac for the last part |
| E16 | A2 | Does arming again after a display layout loop, and is it needed without video? (Q28) | Lock the Mac and log in again, once with the answer of section 11.3 and once without; count layouts and shapes | login; the owner, because the Mac gets locked |
| E17 | A2 | Clipboard from the Mac: by itself or on request (Q21) | Watch on, copy a word with an accent, wait. If only a status notice comes, the layout of the clipboard request (message 11) has to be found. The second relay shows it (E37). Without that, candidates are the type byte with 3 or with 7 zero bytes after it. They are guesses, to be tried in a session that may break | login |
| E18 | A2 | Does the Mac take pasteboard data (message 31) from a client? (Q22) | Send vector S14 (section 34.6), then paste into a text field. If nothing arrives, send it again with the three other names of section 16.4 on its text item. Only when both fail is the answer no | login; a text field |
| E19 | A2 | Option, Command, Control, the four extra keysyms, and fn (Q20) | Press each candidate value once with a key viewer on the Mac in front, then with a letter and with a click. It is row 9 of rfb.md, section 15.6, and can be done in plain RFB first | login; a key viewer in front |
| E20 | A2 | Wheel: direction, distance of one step, sideways (Q30) | One step in each direction over a long and wide page. Row 16 of rfb.md, section 15.6 | login; picture |
| E21 | A2 | Choosing a display; negative positions and the 2 bytes at offset 20 of a layout (Q31, Q61) | A Mac with two displays: the choice by number, then all together. Read the layouts, above all a display left of the main one | login; two displays |
| E22 | A2 | What observe does (Q32) | Control mode 0 in clear text at the start, then a key; then the same message with 1 inside a record, then a key. Then once with an account that has no right to control, for what the client sees while the Mac asks its user | login; a text field; for the last part a second account |
| E23 | A2 | The viewer description's bits: do they stand for message types? (Q33) | The short set of section 7.2 against Apple's set, which our session had, and then without bit 21 alone. Count which messages come, above all whether a message 21 ever does | login |
| E24 | A2 | The 16-bit picture (Q24) | List 1002 and 0 with a screen that has a red, a green and a blue area. Decompress; is the size twice the pixels? Which byte is first? | login; picture |
| E25 | A2, optional | Adaptive tiles (Q25) | The captures of section 12.6 | login; pictures made for it; the owner's decision that it is worth the time (question 5 of section 37) |
| E26 | A2 | Colour space (Q37) | A picture with a known strong red, compared by eye with the Mac's screen | login; somebody in front of the Mac |
| E27 | A3 | Sizes a Mac accepts (Q40) | The changeable form with: the size of the phone's pane lying, then upright; scale 1; odd numbers; 640 by 400; 5120 by 2880. Read the layout that answers each | login |
| E28 | A3 | Changing the size without video (Q41) | Two requests in one session, with a moving picture. Where is the layout in the stream, what comes after it, how long does it take? | login; picture |
| E29 | A3 | What a refused or broken request does (Q42) | A request with an index too large, in a session that may break | login |
| E30 | A3 | What is left behind (Q43) | Ask for a display, open three windows, leave properly; then again and cut the link. Look at the real screen before, during and after | login; the owner in front of the Mac |
| E31 | A3 | The same on a Mac with an Intel chip, and on the oldest macOS the owner wants to support (Q41) | E10 and E27 | such a Mac |
| E32 | A2 | The host scale (Q36). **Done for 0.5** (section 17.3): a layout or DesktopSize answers it. **Left:** positions, other scales, a second change | One session with 0.5: click once at a known place; then a change to 0.75 | login; picture |
| E33 | A2 | A login with an account that is not the one at the screen (Q35) | Log in with a second account of that Mac while the first one is at its screen; read the first layout and look at what is shown. The login window is the likely sight (section 7.4) | login with a second account |
| E34 | A2 | A message of ours over several records (Q34) | Send a ClientCutText longer than one record holds, cut into records, in a session that may break; paste on the Mac | login; a text field |
| E35 | A4 | The order of the start-up around the media offer; whether encoding 1010 ever arrives as a rectangle, and what is in it (Q47) | Our own client with stages A1 and A2, listing 1010 and sending no media offer. Log every rectangle and message type for ten seconds | a login; a picture |
| E36 | A4 | Ports on both ends, who sends first, packet sizes, source identifiers, time stamps and marker bits, how often reports go each way (Q46, Q53) | Apple's Screen Sharing app from one Mac to the other in High Performance, with a packet capture of UDP 5900 and 5901 on the client side. Nothing is decrypted: the headers of RTP packets are readable (section 22.3) | a login in Apple's app; a picture; the owner, for the rights to capture |
| E37 | A4 | The media offer and the media answer, byte by byte: first two bytes, length rule, version, option bits, both proposals, the answer, whose keys count; and what Apple's viewer sends in a Standard session (Q45, Q47, Q51; Q18 to Q21, Q26, Q30, Q60, Q62). **The relay exists, and its first recording is a Standard session without input** (section 33.8). **Left:** a Standard session with input, and High Performance | Apple's Screen Sharing app connects to the second relay (section 30, row 18), and the relay to the Mac, offered the Mac's own list of logins. It writes down the control stream, with keys and identifiers blanked. Once in Standard with a copied word, a turn of the wheel, a click at a known place and the two modifier keys; once in High Performance | a login that the relay can make on both sides, so the account's password is typed into our program; the owner, who does the typing and clicking in Apple's app |
| E38 | A4 | How high a strip is and where it goes; the colour matrix; where a picture ends; how decoding numbers rise; whether small pictures have four strips (Q48) | Our client with stage A4 half done, and on the Mac a test picture with a numbered line on every row around 536 to 548, 1,076 to 1,092 and 1,616 to 1,636, beside colour patches with known values. Look at the decoded strips, once at 3840 by 2160 and once at the smallest size the Mac accepts | a login; a picture |
| E39 | A4 | Loss: what brings a key picture, how fast, whether lost packets come again, what silence does, what reports change (Q51, Q52) | Our client drops every hundredth packet on purpose, then all for one second; one run per form of request; one run with reports stopped; one run on a still screen | a login; a moving picture |
| E40 | A4 | Whether the iPhone decodes 4:4:4 HEVC in hardware, whether it keeps up with 240 strips a second, which errors come (Q44) | The decoder check of section 33.4, made into a test that runs on the phone, with strips of 3840 by 540 from our own encoder | no login and no Mac; the iPhone, so the owner once, to pair it |
| E41 | A4 | Whether media gets through a private tunnel and through a mobile network, and whether long packets survive (Q53) | E39's client, the phone once on the tunnel over Wi-Fi and once on mobile data. Log the longest packet received and the losses | a login; a picture; the owner, with the phone away from home |
| E42 | A4 | What a Mac does that cannot or will not do it (Q49) | A media offer with valid proposals to a Mac with UDP 5900 and 5901 blocked; to an Intel Mac or an older macOS if one can be had | a login; the owner, for the firewall or the other Mac |
| E43 | A4 | Whether rectangles go on during media, and what brings them back (Q50) | During media: arm again (section 11.3); close the UDP sockets; stop the reports. Log what comes on the control stream for ten seconds after each | a login; a picture |
| E44 | A5 | Sound: everything in section 28.1 that is open, and that 1,000 bit/s in field 4 silences it (Q57) | With the fields of E37: one run with a bit rate of 24,191 and one with 1,000, a steady tone playing on the Mac. Try the decoder with the two variants and the likely sample counts, and compare the pitch | a login; sound playing on the Mac |
| E45 | A4 | That a size change works as section 27 says, and that fresh keys are accepted (Q54) | One resize of the virtual display during media, then one at the Mac itself | a login; a picture |

[needs our own observation, every row]

## 36. Standards, read and still to be read

The write-up leans on published standards and leaves details to them. On
2026-12-13 the owner of this package allowed these as sources: RFC 5054 and
RFC 2945 (SRP), RFC 3526 (the groups for key exchange), RFC 8017 and RFC 8018
(RSA padding and PBKDF2), and for the later stages RFC 3550, RFC 3551, RFC
3711, RFC 7714, RFC 4585, RFC 5104, RFC 7798, RFC 4566 and RFC 3640. The first
five were read on 2026-12-16 for section 5. The others wait for stages A4 and
A5, and nothing from them is in this file yet. Every other standard named
below is still not on the list, and nothing from it was filled in from memory
(question 4 of section 37). Each has the questions it must answer before the
code of its stage can be finished. "From memory" marks a document that no
source names: that it is the right one has to be checked first. [our choice;
inferred]

### 36.1 For stage A1: the SRP standard, read

RFC 5054 (SRP for TLS), by the write-up's list of references, and RFC 2945,
the SRP document it refers to; RFC 3526 for the prime, and RFC 8017 and RFC
8018 where section 5 left a question about the padding of RSA and about
PBKDF2. All seven questions this section asked are answered in section 5.12;
the one part the standard cannot settle is how Apple writes a B that begins
with a zero byte in our proof (Q4). Nothing in stage A1 waits for a standard
any more. [RFC 5054, sections 2.1 to 3.4 and appendices A and B; RFC 2945,
sections 1 to 4; RFC 3526, section 5; RFC 8017, section 7.2.1; RFC 8018,
sections 4.2 and 5.2]

### 36.2 For stage A2

| Standard | Questions | Without it |
|---|---|---|
| RFC 1950 and RFC 1951 (zlib and deflate), named by the write-up | Which first two bytes can begin a stream, and which can begin a block: it would turn the test of section 12.4 from a measurement into a rule | nothing stops |
| the JPEG standard, only if the transform of the adaptive tiles turns out to be JPEG's | The order of the coefficients, and how runs and differences are coded (section 12.6, question 4) | the adaptive tiles, after E25 |

[write-up, section 15.1, for the first row; inferred for the second]

### 36.3 For stages A4 and A5

| Standard | Questions |
|---|---|
| RFC 3550 (RTP), not in the write-up's list of references; allowed, not yet read | The header with its optional parts, the marker, the padding; its smallest size; where the type stands, in RTP and in RTCP; the layouts of the report types 200, 201, 202 and 204; how often to report. Also for stage A5 |
| RFC 3711 (SRTP), named by the write-up; allowed, not yet read | At which byte the label goes into the derivation, and whether anything else goes in with it; the rule for the rollover count and the window for repeats; the protected RTCP packet from end to end: where the extra word stands, how long the tag is, what stays readable, its counter block. Also for stage A5 |
| the document that adds AES-256 to SRTP; from memory RFC 6188 | Whether the derivation differs for a 256-bit key |
| RFC 7798 (HEVC in RTP), named by the write-up; allowed, not yet read | The bits of the unit header and of the fragment byte; how a unit's header is put together again; how decoding numbers are compared when they start again from zero, and whether the units of one packet use up one number or one each; the marker bit |
| ITU-T H.265, named by the write-up | Which unit types are key pictures; where a new picture starts; the cropping of a padded height; the colour description |
| RFC 2032, RFC 4585 and RFC 5104, named by the write-up; the last two allowed, not yet read | The layouts of the requests for a key picture and for lost packets: type 192; types 205 and 206; type 206 with format 4 |
| the document on RTP and RTCP sharing a port; from memory RFC 5761 | How to tell them apart |
| the encoding rules of protobuf, a public document of Google's | Reading and writing the proposals, once E37 has shown them |
| ISO/IEC 14496-3 (AAC), if the proposals carry codec configuration bytes | The meaning of those bytes. Stage A5 |

[write-up, sections 10.5, 10.6, 10.8, 15.1 and 15.2, for what it names and
leaves out; inferred]

Allowed with these, and not yet read: RFC 3551 (the profile for sound and
video over RTP), RFC 7714 (AES-GCM for SRTP), RFC 4566 (the description of a
media session) and RFC 3640 (MPEG-4 streams over RTP, which may carry the sound
of stage A5). Which questions each answers is decided when stage A4 begins.
[our choice]

### 36.4 Not needed

The Kerberos standards (RFC 4121 and RFC 1964), as long as login type 35 is
passed over. RFC 8439 (ChaCha20-Poly1305), because that cipher protects nothing
we read or write. RFC 8017 and RFC 8018 beyond the two sections section 5.12
cites, because Apple's libraries do both. RFC 4013 and RFC 3454 (SASLprep),
unless E4 shows that a Mac prepares an accented password (Q16). [write-up,
sections 15.1 and 15.2; RFC 5054, section 2.3; our choice]

## 37. Questions for the owner of this package

Each with what the client does as long as there is no answer.

1. **A Mac that once took the better login and now offers only type 30.** Fail
   with a sentence, which is what rule 2 of section 4.5 does, or go on with a
   warning? Failing is against the plan's rule of always falling back. Going
   on lets anyone in the path who can edit the list collect the password.
   Default: fail.
2. **A Mac with which no encrypted session can be had.** Does the app ask
   before it falls back to plain VNC, or does it fall back and show one line?
   Inside an SSH tunnel or a private tunnel it could do it without asking.
   Default: ask.
3. **A changed RSA key.** One line of notice and go on (section 5.11, rule 3),
   or stop and ask? What is at stake is the account name. Default: one line,
   and go on.
4. **May the documents of section 36 be read?** **Answered on 2026-12-13:**
   yes, for the fourteen RFCs that section 36 lists as allowed. Five of them
   have been read for section 5, and nothing of stage A1 waits for a standard
   any more. Still asked: the documents of section 36 that are not on that
   list (RFC 1950 and RFC 1951, H.265, RFC 2032, RFC 5761, RFC 6188, the
   encoding rules of protobuf, ISO/IEC 14496-3), and Apple's public support
   page on Screen Sharing, for the requirements of High Performance (Q49).
   Default for those: no, until stage A4 needs them.
5. **The adaptive tiles.** Finding their layout is work of its own with
   captures from our own client (section 12.6). Is it worth it beside the
   video of High Performance? Default: no. Standard mode then has no lossy
   encoding.
6. **A curtain.** No message for it is known, and it would need our own
   observation of a Mac that does it (section 7.4). Is it wanted enough for
   that? Default: it is left out.
7. **Whose name our client gives.** The viewer description that works has
   numbers in it that seem to say "Apple's viewer 7.1 on macOS 27.2.1", and
   the client sends them as they are (section 7.2). Is that acceptable, or
   should it only log in with numbers of its own, once E5 has shown that a Mac
   takes them? Default: the recorded numbers, until E5 has been made.

[our choice for the defaults]
