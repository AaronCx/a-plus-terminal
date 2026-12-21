# RFB (the protocol VNC uses)

This file is the specification our RFB code is written from: every protocol
fact the code relies on, in our own words, each with where it came from.
`README.md` in this folder says how a fact and its source are written.

Section 1 holds what `RemoteCore` relies on: how a key event is carried,
which number names which key and which character, what a client is expected
to do about Shift, case and modifiers, and what one real server was seen to
do with all of it. Sections 2 to 20 are what PlusRFB, the client, is written
from: framing, the handshake, pixel formats, the messages (pointer events
are section 5.5), encodings, extensions, what is known about Apple hosts,
our own observations with how each was made (section 18), and the limits and
test vectors that go with them. What still needs a real Mac or a real
Windows host is collected in sections 15.6, 18.5 and 18.6.

## How to read these notes

Every paragraph and every table row ends with where its content came from. A
note after a list or a table covers the whole list or table, unless its items
or rows carry notes of their own. In section 1 a note may also stand in the
opening sentence of a subsection and cover all of it (sections 1.5 and 1.7).

- `[RFC 6143, section N]`.
- `[community RFB specification, "Section title"]`: the community-maintained
  RFB protocol specification, read as prose.
- `[own observation, date, kind of host and version]`: something a client of
  ours saw a real server do, without a capture being kept. The client always
  connects to a loopback address: the test container listens there, and a
  Mac is reached through a forward to it. Section 18 says how each one was
  made and how to see it again.
- `[own capture, date, kind of host and version]`: something a client of
  ours sent to a real server while a program of ours at the server's end
  wrote down what arrived. Section 1 and the pointer observations of section
  5.5 rest on one, cited as
  `[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]`.
  Section 18.7 says what was observed, how to observe it again and how far
  it goes.
- `[the vendored RoyalVNCKit, file name, lines: as the vendored kit has it, to
  be confirmed by our own observation]`: what an earlier client does, the one
  that the first app to use this package shipped before PlusRFB. It is RoyalVNCKit,
  release 1.1.0 (upstream commit `92d4427c73817d8f849bb289ff190aa4b40c44ea`,
  as the vendored copy's own manifest records it; MIT licensed), with a few
  patches that app made to its copy. The file name is the file's own name
  inside the kit's source, and the line numbers are those of the vendored
  copy as it stood on 2026-12-12. This is never a protocol fact by itself,
  and every such note carries that caveat. Three things to know when
  following one:
  - The first app removed the vendored copy when PlusRFB replaced it on
    the test branch. This package never contained it. The references
    preserve attribution for earlier observations, made while the app
    shipped the kit. Each accompanying sentence describes the behaviour
    in words. Do not consult that implementation for new work.
  - Where the app patched a file, the vendored copy has lines that upstream
    has not, and upstream's line numbers differ. Of the files cited here that
    holds for `VNCConnection.swift` and `VNCConnection+Receive.swift` (the
    cited lines are upstream's own code, moved down by patches above them).
    `VNCKeyCode.swift` is patched below the cited lines only.
  - `PointerPosEncoding.swift`, and the line of `VNCPseudoEncodingType.swift`
    that names -232, are not RoyalVNCKit's code at all: the app added them to
    its copy. The notes that cite them say so, and section 8.5 says what
    follows from it.
- `[field note of the first app, date]`: something the app that first used
  this package recorded about its own measurements or settings, in a source
  comment, a commit message or a test document of its own. None of those
  travels with this package, so the fact is restated here in full and nothing
  has to be looked up. It was not repeated by us unless the note says so, and
  it is never a protocol fact by itself.
- `[Apple SDK header, name]`: a header or interface file of Apple's SDK.
- `[Apple developer documentation, page title]`: a page of Apple's public
  developer documentation.
- `[scratch check, date]`: a computation we ran ourselves, such as decoding a
  test vector or comparing two ways of computing the same bytes.
- `[inferred]`: our own reasoning from the cited sources. Neither
  specification says it in so many words.
- `[our choice]`: a decision of ours where the sources leave one open. It is
  not a protocol fact and can be changed without contradicting a source.
- `[needs our own observation]`: nobody we may read says, and we have not
  seen it yet. Sections 15.6, 18.5 and 18.6 collect these.
- `[ard.md, section N]`: a section of `ard.md` in this folder, the notes on
  Apple Screen Sharing, which gives the fact's own source there. Nearly all
  that is known of a Mac beyond its greeting and its list of logins was seen
  in sessions of Apple's own protocol: after Apple's own login, and most of
  it inside that protocol's encrypted records, not in plain RFB. A fact cited
  this way says which, where it matters.

Hexadecimal bytes are written in lower case, in the order they travel.
"The server" is the remote desktop; "the client" is us. "The first version"
is the scope this client was first built to; it is written out in section 16
(what the client lists) and section 19 (its limits), so that no document
outside this package is needed to know it. "The shipped client" is the
vendored RoyalVNCKit described above, as the first app configured it. "The
test container" is a TigerVNC 1.13.1 server in a container, showing a
generated animation, with no password; it is the only server whose picture,
updates and extensions have been observed in plain RFB after the handshake so
far. One Mac has also been seen there, in far less detail: what it sent
PlusRFB after a login of type 30, ServerInit and ZRLE updates (section 18.8).
Key and pointer events were observed on a server of the same program as the
test container in another set-up, which section 1 cites by the program's own
name, Xtigervnc 1.13.1 (section 18.7).

## 1. Key events carry X11 keysyms

A client tells the server about a key with a number called a keysym, taken
from the X Window System's list of keys, and it does so whether or not either
end runs X. `RemoteCore.RemoteKeysym` is that number.
[RFC 6143, section 7.5.4]

### 1.1 How a key event is carried

One message of eight bytes: the message type, which is 4; one byte that is
zero when the key came up and anything else when it went down; two bytes of
padding, which a sender sets to zero; and the keysym as an unsigned 32-bit
number, most significant byte first. There is one message per change of a
key. Nothing in it says how long the key was held: a key is down from its
"down" message until its "up" message. The RFC says nothing about a held key
repeating. [RFC 6143, section 7.5.4] [RFC 6143, section 7]

A client may make key events up from another kind of input. The RFC's own
example is a handwriting recogniser. So a key event need not come from a key,
and a client that types a string for the user is within the protocol.
[RFC 6143, section 4]

### 1.2 The keys RemoteCore names

Every key that has a name in `RemoteCore`, by value. "RFC" in the source
column is the table of common keys in [RFC 6143, section 7.5.4]. The last
column is the name the X library gave the number when it arrived in our
capture; every one of them arrived as one press and one release.

| Key | Keysym | Name in `RemoteKeysym` | Source | Arrived as |
|---|---|---|---|---|
| BackSpace | `0xFF08` | `backspace` | RFC | `BackSpace` |
| Tab | `0xFF09` | `tab` | RFC | `Tab` |
| Return (Enter) | `0xFF0D` | `return` | RFC | `Return` |
| Escape | `0xFF1B` | `escape` | RFC | `Escape` |
| Insert | `0xFF63` | `insert` | RFC | `Insert` |
| Forward delete | `0xFFFF` | `forwardDelete` | RFC, which calls it Delete | `Delete` |
| Home | `0xFF50` | `home` | RFC | `Home` |
| End | `0xFF57` | `end` | RFC | `End` |
| Page Up | `0xFF55` | `pageUp` | RFC | `Prior` |
| Page Down | `0xFF56` | `pageDown` | RFC | `Next` |
| Left | `0xFF51` | `leftArrow` | RFC | `Left` |
| Up | `0xFF52` | `upArrow` | RFC | `Up` |
| Right | `0xFF53` | `rightArrow` | RFC | `Right` |
| Down | `0xFF54` | `downArrow` | RFC | `Down` |
| F1 to F4 | `0xFFBE` to `0xFFC1` | none: `function(_:)`, internal | RFC | `F1` to `F4` |
| F5 to F11 | `0xFFC2` to `0xFFC8` | none: `function(_:)`, internal | Not printed in the RFC: see below | `F5` to `F11` |
| F12 | `0xFFC9` | none: `function(_:)`, internal | RFC | `F12` |
| Shift, left and right | `0xFFE1`, `0xFFE2` | `shiftLeft`, `shiftRight` | RFC | `Shift_L`, `Shift_R` |
| Control, left and right | `0xFFE3`, `0xFFE4` | `controlLeft`, `controlRight` | RFC | `Control_L`, `Control_R` |
| Alt, left and right | `0xFFE9`, `0xFFEA` | `altLeft`, `altRight` | RFC | `Alt_L`, `Alt_R` |
| Super, left and right | `0xFFEB`, `0xFFEC` | `superLeft`, `superRight` | Not in the RFC: section 1.4 | `Super_L`, `Super_R` |

[RFC 6143, section 7.5.4]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**F5 to F11.** The RFC's table prints F1 to F4, then a row of dots, then
F12. F12 is F1 plus 11, so the seven keys between are taken to be F1 plus 4
to F1 plus 10. That is our inference from the table. Our capture agrees with
it: each of the seven numbers arrived under its own name, `F5` to `F11`.
Nothing above F12 has a value here.
[RFC 6143, section 7.5.4]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**Meta.** The RFC's table also has Meta, left and right, `0xFFE7` and
`0xFFE8`. `RemoteCore` does not name them. It names Alt for Option and Super
for Command, which is the contract of `RemoteDesktopBackend.key(_:down:)`: a
backend that knows its host wants another key translates.
[RFC 6143, section 7.5.4]

### 1.3 The keysym of a character

`RemoteKeysym.init(typing:)` is this rule, for one Unicode scalar.

| Scalar | Keysym | Source |
|---|---|---|
| U+0020 to U+007E | the scalar's own value | RFC, and our capture |
| U+00A0 to U+00FF | the scalar's own value | Our capture. Not in the RFC |
| U+0100 and above | `0x01000000` plus the code point | RFC |
| Below U+0020, and U+007F to U+009F | none | RFC for the ASCII ones |

**Printable ASCII.** The RFC says that for most ordinary keys the keysym is
the key's ASCII value. Its word is "most", and it gives no list. That the
rule holds for all 95 characters from U+0020 to U+007E is our reading, and
our capture agrees with it: each of the 95 was sent as its own value, a
capital letter and each of the 21 US-shifted symbols of section 1.6 with a
left Shift held around it, and all 95 arrived as their own character, with
no key event added by the server and the lock bit clear at the end.
[RFC 6143, section 7.5.4]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**U+00A0 to U+00FF.** The RFC gives no value for any character outside
ASCII except by the Unicode rule below. For the full list of keysyms it
points to the X library's manual and to an X header, and we have read
neither. That each of these 96 characters is its own keysym is our own
observation: all 96 values were sent, sixteen to a freshly started server, a
capital letter inside a left Shift, and **all 96 arrived as their own
character**, each under a name of its own (`0xE9` as `eacute`, `0xC9` as
`Eacute`, `0xDF` as `ssharp`, `0xA0` as `nobreakspace`). 95 arrived with no
key event added by the server. The 96th, `0xA6` (the broken bar), is on that
server's US layout behind two modifiers, which the server pressed itself.
It is also what RoyalVNCKit, the client an app of ours shipped before this
package, sends for these characters. If a host turns up that does not take
them, the Unicode form below is the other way to send the same character,
and one `case` in `RemoteKeysym.init(typing:)` decides which is sent.
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**Unicode.** Any character can be sent as its code point with the bit
`0x01000000` set. In our capture `0x010000E9` typed "é" exactly as `0xE9`
did, and U+0100 to U+0112 arrived as their characters in that form.
[RFC 6143, section 7.5.4]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**Two sources disagree with what the code does.** The RFC adds that where a
key has both a Unicode value and an older one, a client should send the
older one, for compatibility. For U+0020 to U+00FF `RemoteCore` sends the
character's own value, which is the older of the two as far as our capture
shows: `0xE9` arrives under a name of its own, and `0x010000E9` under none.
For everything above U+00FF it sends the Unicode form. The older values for
those characters are listed only in the X header, which is not among the
sources we read, so `RemoteCore` has no table of them. What a host that
knows only the older values does with the Unicode form is not known
(sections 15.6 and 18.5). [RFC 6143, section 7.5.4]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

**Control characters.** The RFC says that ASCII control characters have no
keysyms: Control with "a" is a press of Control followed by a press of "a",
never a character of its own. So nothing below U+0020 has a keysym, and
neither has U+007F. `RemoteCore` treats U+0080 to U+009F the same way. That range is our
own choice: the RFC does not mention it, and those characters type nothing.
A tab and a line break are not sent as characters either: they are the keys
Tab and Return of section 1.2. [RFC 6143, section 7.5.4]

### 1.4 Command and the Windows key: the two Super values

The RFC has no Command key and no Windows key. `RemoteCore` sends `0xFFEB`
and `0xFFEC` for them, left and right. We first met the two numbers as the
Command keys of RoyalVNCKit under the former exception. What they are rests on our
own capture:

- `0xFFEB` arrived under the name `Super_L` and `0xFFEC` under the name
  `Super_R`, each as one press and one release. The server had both keys on
  its layout: it added nothing to its key map for them.
- While either was held, the events that followed carried one and the same
  modifier bit (64 on that server): a press and release of "c", and a press
  and release of the left pointer button, each between the Super key's press
  and its release, in the order sent.

[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

Not known: what a Mac does with either value, and what a VNC server on
Windows does with them. Sections 15.6 and 18.5.

### 1.5 What the RFC asks of a client

All of this is [RFC 6143, section 7.5.4], in our words. Section 1.7 says
what one real server does with each.

1. **Shift is only a hint.** A server should not decide what a keysym means
   from whether a Shift key is down. The RFC's example is "#", which needs
   Shift on a US keyboard and not on a UK one: a server with a US keyboard
   that is sent "#" by a UK client sees no Shift, and has to produce the "#"
   anyway, pressing its own Shift if it must. For a client: send the keysym
   of the character that is wanted. Shift may go with it, and the character's
   own keysym decides.
2. **Case is part of the keysym.** A capital and a small letter are two
   different keysyms. A server that gets a capital with no Shift should still
   type the capital.
3. **Lock keys.** A server should ignore Caps Lock and Num Lock where it can
   and take every letter by its own case. For a client: apply Caps Lock to
   the characters that are sent, and do not count on the host's lock.
4. **Control and Alt are real modifiers.** Unlike Shift, their state changes
   what the keys pressed with them mean.
5. **A modifier that also makes characters.** Where the client's own
   keyboard uses Control or Alt to produce a character (the RFC's example is
   a German PC keyboard, where three keys together give "@"), the client may
   have to send releases of those modifiers before the character, so that
   the host reads the plain character and not a combination with it.
6. **Backward tab** is Tab with Shift held. A client should not send a
   separate "left tab" keysym, though servers should still accept one.
7. **Key combinations** such as Control, Alt and Delete together have no
   special message. The client sends the presses and then the releases, and
   usually offers the combination as a command of its own.

### 1.6 The keys of a US keyboard

`RemoteCore` sends a character the way a US keyboard would: with Shift down
for a capital letter and for the shifted character of a key, and with Shift
up for a small letter and for the plain character of a key. For that it
needs the two characters of each key of a US keyboard, and for hardware keys
it needs the number of each key. Both come from one place: the header of
Apple's iOS SDK that declares `UIKeyboardHIDUsage`. Each constant there is a
USB key number (the header says they are from the USB "HID Usage Tables"),
and its comment gives the key's two characters, the plain one first: "1 or
!", "- or _", "[ or {". [Apple developer documentation, UIKeyboardHIDUsage]

The 21 pairs, plain then shifted:

```
1 !   2 @   3 #   4 $   5 %   6 ^   7 &   8 *   9 (   0 )
- _   = +   [ {   ] }   \ |   ; :   ' "   ` ~   , <   . >   / ?
```

For twenty of them the header gives the order. For the twenty-first it
names the two characters without an order ("Grave Accent and Tilde"): that
the tilde is the shifted one is our own reading, from US keyboards. The 26
letter keys are not listed: a letter's pair is its two cases. Our capture
agrees with all of it for one US-layout server: each of the 95 characters,
sent with Shift exactly where this table puts it, arrived with no correction
by the server (section 1.3).
[Apple developer documentation, UIKeyboardHIDUsage]
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

The key numbers `RemoteCore` uses, all from the same header. A number names
a position on the keyboard, not a character: the header's own example is the
key that is Y on a US keyboard and Z on a German one, and has one number.

| Key number | Key |
|---|---|
| `0x04` to `0x1D` | a to z, by US position |
| `0x1E` to `0x27` | 1 to 9, then 0 |
| `0x28`, `0x58` | Return, and the keypad's Enter |
| `0x29`, `0x2A`, `0x2B` | Escape, BackSpace, Tab |
| `0x2C` | the space bar |
| `0x2D` to `0x31` | `-` `=` `[` `]` `\` |
| `0x33` to `0x38` | `;` `'` `` ` `` `,` `.` `/` |
| `0x39` | Caps Lock |
| `0x3A` to `0x45` | F1 to F12 |
| `0x49` to `0x4E` | Insert, Home, Page Up, forward Delete, End, Page Down |
| `0x4F` to `0x52` | Right, Left, Down, Up |
| `0x54` to `0x57` | the keypad's `/` `*` `-` `+` |
| `0x59` to `0x63` | the keypad's 1 to 9, 0 and `.` |
| `0x67` | the keypad's `=` |
| `0xE0` to `0xE3` | left Control, Shift, Option (the header's "Alt"), Command (its "GUI") |
| `0xE4` to `0xE7` | the same four on the right |

[Apple developer documentation, UIKeyboardHIDUsage]

Every other key number means nothing to `RemoteCore`. Among them are `0x32`
and `0x64`, the two keys a US keyboard does not have, whose characters
differ from country to country.

### 1.7 What one X server was seen to do

All of this is
[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7], and
it is one server. "The lock" is the server's Caps Lock state, read back from
the server after each step.

1. **Text sent the way a US keyboard sends it arrives untouched.** "Hello,
   World!" with a left Shift held around "H", "W" and "!" arrived as exactly
   those 32 key events, typed that text, and left the lock alone. The same
   stream typed the same text on a server whose layout had been set to
   German.
2. **A capital letter with no Shift** types the capital, and the server gets
   there by pressing Caps Lock itself. It leaves the lock on. (The next small
   letter with no Shift makes it press Caps Lock again, and the lock is off.)
3. **A small letter while the client holds Shift** types the small letter,
   and the server gets there the same way. It leaves the lock on.
4. **A shifted symbol with no Shift** ("!") types the symbol: the server
   presses a Shift of its own around it. The lock is not touched.
5. **A plain character while the client holds Shift** (the digit "1", a
   slash) types the plain character: the server lets go of the client's
   Shift, delivers the key, and presses Shift again. So Shift with "1" does
   not make "!". A client that wants "!" has to send "!".
6. **A client that takes its own Shift up for such a key** (Shift down,
   Shift up, slash down, Shift down, slash up, Shift up) is taken at its
   word: the events arrive as sent and type a slash.
7. **A capital letter outside ASCII** (all 30 of them between U+00C0 and
   U+00DE) inside a left Shift arrived as sent and typed the capital, with
   the lock clear.
   "É" and "Ä" did the same on the German-layout server. With no Shift at
   all each still typed the capital: the server pressed a Shift of its own
   and, unlike item 2, did not touch Caps Lock.
8. **Control held with "a"** arrives as the "a" key carrying the Control
   state. An X program's text for it is the control character.
9. **Tab while Shift is held** arrives as the X library's "left tab" key
   (`ISO_Left_Tab`) carrying the Shift state.
10. **A held key does not repeat.** "x" held for a second and a half was one
    press and one release.
11. **More downs with no up between them** are presses of their own: four
    downs and one up arrived as four presses and four releases. A key sent
    as down, then three times up and down, then up, arrived the same way.
12. **An up with no down before it** produced nothing.
13. **A character the server's layout lacks** is typed by adding a key to
    the server's key map, and the server keeps what it added. It has room
    for nineteen: of forty different characters sent one after another, the
    first nineteen arrived and the other twenty-one produced no event at
    all. A long text in a script the layout lacks cannot be typed into such
    a server with key events.
14. **The first key of a freshly started server.** When the very first key
    event of a server's life is a keysym its layout lacks, the key arrives
    with no keysym at all, and an X program types nothing. The same keysym
    sent again works, and so does everything after it. It makes no
    difference whether the value is `0xE9` or `0x010000E9`, and a pointer
    click before it does not help. Any earlier key event does.
15. **A server with another layout** (German) still types what it is sent.
    "#", "@", "/", "{", "z" and "y" all arrived as themselves, with and
    without the Shift a US keyboard would hold. The server pressed and
    released modifiers of its own to get there, the client's Shift included.
16. **Modifier bits**, as events carried them: Shift 1, Caps Lock 2, Control
    4, Alt 8, Super 64. The left, middle and right buttons and the wheel's
    two directions are 256, 512, 1024, 2048 and 4096.
17. **Keys and buttons held when the connection closes.** With Shift, Super,
    a letter and the left button down, the client closed its connection. The
    server released the three keys itself at once. The button stayed down,
    and was still down two seconds later. On the next connection, the first
    pointer event with no button released it.

### 1.8 Keys that have no value here

A key gets a value in `RemoteCore` only when the value has a source above.
These have none, and nothing is sent for them:

| Key | Why |
|---|---|
| Caps Lock | Never sent. The RFC tells servers to ignore lock keys (section 1.5, item 3), so a client applies Caps Lock to the letters it sends |
| fn (Globe) | No keysym in the RFC, and no key number in the header of section 1.6. It can only be a layer inside the client, on while fn is armed, locked or held as a drawn key. The number a drawn fn key carries (`RemoteKeyPress.functionKeyUsage`) is `RemoteCore`'s own, above that header's numbers, and is never sent |
| F13 and above | The RFC has nothing above F12 |
| The keypad's own keysyms | Not in the RFC. A keypad digit or operator can be typed as its character, and the keypad's Enter as Return |
| Print Screen, Scroll Lock, Pause, Num Lock or Clear, the menu key, Help, the language keys of Japanese and Korean keyboards, mute, volume, brightness and media keys | No allowed source has a value |
| "Left tab" | Never sent: backward tab is Tab with Shift held (section 1.5, item 6) |
| The older keysyms of characters above U+00FF | Not listed in any source we read (section 1.3). The Unicode form is sent |

## 2. Byte order, basic types and framing

### 2.1 Transport

RFB runs over one reliable byte stream, in practice one TCP connection. The
port registered for it is 5900; by convention a host with several servers
puts server number N on port 5900 + N. The server speaks first.
[RFC 6143, sections 2 and 7]

A server can also be made to call a listening client. We do not do that.
[RFC 6143, section 2; our choice]

### 2.2 Basic types

| Name | Size | Meaning | Source |
|---|---|---|---|
| U8 | 1 byte | unsigned integer | [RFC 6143, section 7] |
| U16 | 2 bytes | unsigned integer, most significant byte first | [RFC 6143, section 7] |
| U32 | 4 bytes | unsigned integer, most significant byte first | [RFC 6143, section 7] |
| S32 | 4 bytes | signed integer, most significant byte first. Negative numbers are two's complement: -239 travels as `ff ff ff 11`. The RFC does not say so; TigerVNC understood -239 and -224 sent that way | [RFC 6143, section 7; own observation, 2026-12-12, TigerVNC 1.13.1] |
| PIXEL | 1, 2 or 4 bytes | one pixel value, as many bytes long as an eighth of bits per pixel, in the byte order the pixel format names (section 4), not necessarily most significant first | [RFC 6143, section 7; community RFB specification, "Protocol Messages"] |

S8 and S16 are defined too, but no message our client uses has them.
[RFC 6143, section 7]

Every integer that is not a pixel value is big-endian, whatever the pixel
format says. That includes the three colour maxima inside the pixel format.
[RFC 6143, sections 7 and 7.4; community RFB specification, "Protocol
Messages" and "ServerInit"]

A flag is one U8: zero is false, anything else is true. We send 1 for true.
[RFC 6143, sections 7.3.1, 7.4, 7.5.3 and 7.5.4; our choice for the value 1]

Padding bytes are sent as zero and never examined when received.
[RFC 6143, section 7]

A string is a U32 byte count followed by that many bytes, with no terminator.
The RFC calls the characters ASCII. The community specification says the
encoding has often been left open (Latin-1 and Windows code pages are common),
strongly recommends UTF-8, and asks every reader to be ready for byte
sequences that are not valid UTF-8 without losing its place in the stream. It
also asks that a string be altered only when it is shown to a person, and that
the alteration then be visible. We decode UTF-8 and fall back to Latin-1 when
the bytes are not valid UTF-8, so no string ever fails to decode; a string
decoded by the fallback is marked as such wherever it is shown.
[RFC 6143, section 7.1.2; community RFB specification, "String Encodings";
our choice for the fallback and the mark]

A host's string is shown inside a sentence of ours, on one line: a refusal's
reason, the desktop's name. So before it is shown, every character of
Unicode's general categories Cc (control characters), Cf (format
characters), Zl and Zp (line and paragraph separators) becomes a space. The
format characters are invisible and steer how the text around them is shown:
a right-to-left override would show the words after it backwards, so the
sentence would read otherwise than the bytes the host sent. A space is an
alteration a person can see. Example: the reason
`57 72 6f 6e 67 20 e2 80 ae 64 72 6f 77 73 73 61 70` ("Wrong ", U+202E,
"drowssap", which a text view shows as "Wrong password") is shown as
"Wrong  drowssap", with two spaces.
[our choice; scratch check, 2026-12-16, with Unicode 16.0's categories]

### 2.3 The three phases

A connection goes through the handshake (version, then security), the
initialisation (ClientInit, then ServerInit), and then normal operation, in
which each side sends messages whenever it wants. Every message of normal
operation starts with one U8 that names its type.
[RFC 6143, section 7; community RFB specification, "Protocol Messages"]

### 2.4 There is no length prefix

No message carries its own total length. Where a message ends is known only
by parsing it: the type byte selects a layout, some layouts have counts or
byte lengths inside them, and a FramebufferUpdate's size depends on every
rectangle's encoding and, for Hextile, on the content of every tile.
[RFC 6143, sections 7.5 and 7.6, from the layouts; inferred]

What follows for a parser (all inferred from the layouts, none stated by
either specification):

1. **Nothing can be skipped.** A message type or an encoding number the
   client does not know cannot be stepped over, because its size is unknown.
   The only safe reaction is to close the connection. This is why a client
   must never announce an encoding or a pseudo-encoding it cannot parse: the
   server is only allowed to use what the client announced, plus Raw.
   [RFC 6143, sections 7.5.2 and 7.6; inferred]
2. **One wrong size ruins the rest.** If a decoder consumes one byte too many
   or too few, every later byte is misread. A decoding error is therefore
   never recoverable: close the connection. [inferred]
3. **The size of a message depends on the pixel format in force.** Raw,
   Hextile and Cursor data are counted in PIXELs. A change of pixel format
   has to be lined up exactly with the stream (section 5.1). [RFC 6143,
   section 7.7.1; community RFB specification, "SetPixelFormat"]
4. **Bytes arrive in pieces.** TCP may deliver any field split at any byte.
   The parser must work from a stream, not from "one read is one message".
   [inferred]
5. **Lengths from the wire are untrusted.** A U32 length can say 4 gigabytes.
   Nothing may be allocated from a wire value before it has been checked
   against a limit (section 19 lists every one). [our choice]
6. **Messages do not nest.** A type byte is only read where a message
   starts, so a Bell or a ServerCutText can arrive between two
   FramebufferUpdates but never between two rectangles of one. Neither
   specification says this in words. [inferred]

### 2.5 Sizes at a glance

Sizes are in bytes; n is a count that the message itself carries.

| Direction | Type byte | Message | Size | Source |
|---|---|---|---|---|
| client to server | 0 | SetPixelFormat | 20 | [RFC 6143, section 7.5.1] |
| client to server | 2 | SetEncodings | 4 + 4n | [RFC 6143, section 7.5.2] |
| client to server | 3 | FramebufferUpdateRequest | 10 | [RFC 6143, section 7.5.3] |
| client to server | 4 | KeyEvent | 8 | [RFC 6143, section 7.5.4] |
| client to server | 5 | PointerEvent | 6 | [RFC 6143, section 7.5.5] |
| client to server | 6 | ClientCutText | 8 + n | [RFC 6143, section 7.5.6] |
| server to client | 0 | FramebufferUpdate | 4, then per rectangle 12 plus its data | [RFC 6143, section 7.6.1] |
| server to client | 1 | SetColourMapEntries | 6 + 6n | [RFC 6143, section 7.6.2] |
| server to client | 2 | Bell | 1 | [RFC 6143, section 7.6.3] |
| server to client | 3 | ServerCutText | 8 + n | [RFC 6143, section 7.6.4] |

The community specification gives the same ten numbers and layouts.
[community RFB specification, "Client to Server Messages" and "Server to
Client Messages"]

## 3. The handshake

### 3.1 The order of events

```
                         3.3                    3.7                    3.8
server  ProtocolVersion  12 bytes               12 bytes               12 bytes
client  ProtocolVersion  12 bytes               12 bytes               12 bytes
server  security         U32: 0, 1 or 2         U8 count, the types    U8 count, the types
client  security         (nothing)              U8: the type chosen    U8: the type chosen
        type's own data  (section 3.6, 3.7)     (same)                 (same)
server  SecurityResult   only after type 2      only after type 2      always
server  reason string    never                  never                  only if the result is not 0
client  ClientInit       1 byte                 1 byte                 1 byte
server  ServerInit       24 bytes + the name    (same)                 (same)
```

[RFC 6143, sections 7.1 to 7.3 and Appendix A; community RFB specification,
"Security", "SecurityResult", "None", "VNC Authentication"]

From ClientInit onwards the three versions are identical. [RFC 6143,
Appendix A]

Verified against TigerVNC 1.13.1 in all three versions with security type
None: the scratch client followed the table above, and the ServerInit that
followed parsed correctly each time, which it could not have if a
SecurityResult had been present where the table says there is none.
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 3.2 The version message

Each side sends exactly 12 bytes: the four characters `RFB` and a space, the
major version as three decimal digits, a full stop, the minor version as three
decimal digits, and a line feed (0a). Both numbers are padded with zeros on
the left. The server sends the highest version it speaks; the client answers
with the version the session will use, and should never name one above the
server's.
[RFC 6143, section 7.1.1; community RFB specification, "ProtocolVersion"]

| Version | The 12 bytes | Source |
|---|---|---|
| 3.3 | `52 46 42 20 30 30 33 2e 30 30 33 0a` | [RFC 6143, Appendix A.1] |
| 3.7 | `52 46 42 20 30 30 33 2e 30 30 37 0a` | [RFC 6143, Appendix A.2] |
| 3.8 | `52 46 42 20 30 30 33 2e 30 30 38 0a` | [RFC 6143, section 7.1.1] |

### 3.3 How our client chooses

The RFC says only 3.3, 3.7 and 3.8 were ever published, and that any other
version a peer reports is to be taken as 3.3, because peers that report odd
numbers do not speak the newer handshakes. Its section 6 makes it firmer for 3.x
(an unknown 3.x has to be treated as 3.3) and says that later versions of the
protocol will be numbered 4.x. The community specification gives no rule for
a client at all: its one remark is about clients that wrongly reported 3.5,
which servers are to take as 3.3.
[RFC 6143, sections 6 and 7.1.1 and Appendix A; community RFB specification,
"ProtocolVersion"]

Apple's server does not fit the RFC's rule. Its greeting is `RFB 003.889`
followed by a line feed. Answered with 3.8, or with 3.7, it sent a list of
five security types: 30, 33, 36, 2, 35. Answered with 3.3, as the RFC
prescribes, it chose for us: it sent the 4-byte word 2 (VNC authentication)
and its 16-byte challenge at once. So the RFC's rule would take away every
login but the classic VNC password on a Mac. (Which types a Mac lists depends
on how its Screen Sharing is set up: inferred, not tested.)
[own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only]

The shipped client answers 3.8 to any server whose minor version
is above 8 (or whose major is above 3), echoes every other version back
unchanged (so a 3.5 server gets 3.5, against the RFC), and recognises Apple's
server by the minor version 889. It has no 3.3 security path at all: it
always reads a count byte.
[the vendored RoyalVNCKit 1.1.0, VNCConnection+Handshake.swift, lines 38-47 and
63-83, and ProtocolVersion.swift, lines 142-146: as the vendored kit has it,
to be confirmed by our own observation]

Our rule:

| The server announces | We answer | Why | Source |
|---|---|---|---|
| 12 bytes that do not have the shape of section 3.2 | nothing; fail with "not an RFB server" | there is no version to agree on | [our choice] |
| major below 3, or 3 with a minor below 3 | nothing; fail with "unsupported version" | no such version was published | [RFC 6143, section 7.1.1; our choice] |
| 3.3, 3.4, 3.5, 3.6 | 3.3 | the RFC's rule (the community specification's 3.5 remark points the same way, from the server's side) | [RFC 6143, section 6 and Appendix A; community RFB specification, "ProtocolVersion"] |
| 3.7 | 3.7 | | [RFC 6143, Appendix A.2] |
| 3.8 | 3.8 | | [RFC 6143, section 7.1.1] |
| 3 with a minor above 8, such as 3.889 | 3.8 | departs from the RFC on purpose: seen to work on Apple's server, where 3.3 loses the type list; unseen for any other odd number | [own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only; our choice] |
| major 4 or higher | 3.8 | never ask for more than the server offers, and 3.8 is the most we speak. The RFC reserves 4.x for a future protocol but does not say whether a 4.x server will accept 3.8 | [RFC 6143, sections 6 and 7.1.1; needs our own observation] |

Keep the version the server announced as well as the one agreed: other parts
of these notes key behaviour on "this is Apple's server". [our choice]

The risk in the sixth row: a server that announces an odd minor above 8 and
then speaks the 3.3 handshake would send a 4-byte word where we expect a
count byte. Its first byte is 0, which we would read as "no types, a reason
follows", and we would then wait for bytes that never come. The handshake
timer of section 3.12 turns that into a clean failure. No such server is
known to us. [inferred; needs our own observation]

### 3.4 Security in 3.7 and 3.8: the server lists, the client picks

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | number of security types, n | [RFC 6143, section 7.1.2] |
| n | U8 each | the types the server accepts | [RFC 6143, section 7.1.2] |

If n is zero the server is refusing the connection: a reason string follows
(U32 length, then the bytes) and the server closes.
[RFC 6143, section 7.1.2; community RFB specification, "Security"]

Otherwise the client sends one U8, the type it picked from the list.
[RFC 6143, section 7.1.2]

The types these notes cover:

| Number | Name | Source |
|---|---|---|
| 0 | invalid: never a choice | [RFC 6143, section 7.1.2] |
| 1 | None | [RFC 6143, section 7.2.1] |
| 2 | VNC authentication | [RFC 6143, section 7.2.2] |
| 30 | Diffie-Hellman authentication: section 15 | [community RFB specification, "Security" and "Diffie-Hellman Authentication"] |

Neither document says whose type 30 is. The community specification's
section on it names no vendor, and its list of registered types gives Apple
the numbers 31 to 35 only. That 30 is the login with a name and a password
that a Mac offers is our own observation of one Mac's type list (section
15.1), and it is the only ground on which these notes call it Apple's login.
[community RFB specification, "Security" and "Diffie-Hellman Authentication";
own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only]

Of the other numbers a Mac offers (section 15.1), 33 and 35 fall in the range
31 to 35 that the community specification lists as registered to Apple, with
no description; 36 is in neither document's lists.
[community RFB specification, "Security"; RFC 6143, section 8.1]

Ignore every number we do not implement and any 0 in the list. If nothing we
implement is offered, close and report which numbers were offered. When several are offered we take the first of 1, 30 and 2 (section 15.3). The shipped
client prefers None, then 30, then 113 (UltraVNC's MS-Logon II), then 2, then
16 (Tight).
[our choice; the vendored RoyalVNCKit 1.1.0, VNCConnection+Handshake.swift, lines 101-118:
as the vendored kit has it, to be confirmed by our own observation]

A server may simply close when it dislikes the client's pick. TigerVNC closed
without sending a byte when the scratch client picked a type that was not in
its list, in 3.7 and in 3.8. So a closed connection at any point of the
handshake is an ordinary failure with no reason, not a parsing error.
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 3.5 Security in 3.3: the choice is the server's

The server sends one U32. 1 means None, 2 means VNC authentication, and the
client sends nothing in reply. 0 means the connection is refused: a reason
string follows and the server closes. No other value is allowed; treat one as
a protocol error.
[RFC 6143, Appendix A.1; community RFB specification, "Security"]

### 3.6 Security type None

No data is exchanged. In 3.8 the server then sends SecurityResult. In 3.3
and 3.7 it sends nothing and waits for ClientInit.
[RFC 6143, section 7.2.1 and Appendix A; community RFB specification, "None"]

Verified in all three versions. [own observation, 2026-12-12, TigerVNC 1.13.1]

### 3.7 Security type VNC authentication

1. The server sends a 16-byte random challenge. [RFC 6143, section 7.2.2]
2. The client answers with 16 bytes: the challenge put through DES
   encryption, keyed by the password in the way described below.
   [RFC 6143, section 7.2.2]
3. The server sends SecurityResult, in every version. [RFC 6143, section
   7.2.2 and Appendix A]

**The key.** Take the password's bytes. Keep the first 8; if there are fewer,
add zero bytes to make 8. Characters after the eighth play no part.
[RFC 6143, section 7.2.2; community RFB specification, "VNC Authentication"]

**The bit order.** VNC numbers the bits of each key byte from the opposite
end to the usual DES convention: the least significant bit of a password byte
is the first key bit, and it is the most significant bit that is dropped as
the parity bit. The RFC does not mention this; only the community
specification does. With a standard DES routine the fix is to reverse the
order of the 8 bits inside each of the 8 key bytes (bit 0 changes places with
bit 7, bit 1 with bit 6, and so on) before handing the key over.
[community RFB specification, "VNC Authentication"]

**The mode.** The 16 bytes are two 8-byte blocks, each encrypted on its own
with the same key (electronic codebook mode), with no padding and no
initialisation vector. Again only the community specification says so.
[community RFB specification, "VNC Authentication"]

**With Apple's library.** One call of `CCCrypt` with the operation
`kCCEncrypt`, the algorithm `kCCAlgorithmDES`, the option `kCCOptionECBMode`
and nothing else, the 8-byte mirrored key, no initialisation vector, the 16
input bytes and a 16-byte output buffer. It returned success and wrote 16
bytes.
[Apple SDK header, CommonCrypto/CommonCryptor.h, lines 134, 154, 184 and 620
to 632 of the iOS 27.2 SDK; scratch check, 2026-12-12]

**What we checked.** For five test keys (7, 1, 0, 8 and 12 bytes long) the
call above with mirrored key bytes gives the same 16 bytes as the DES routine
inside the shipped client, and the unmirrored key does not. The
same check shows that the top bit of every password byte is ignored and that
a 12-byte password gives the same response as its first 8 bytes.
[scratch check, 2026-12-12; the vendored RoyalVNCKit 1.1.0, VNCDESEncryption.swift, lines 49-79
and the header comment of the kit's DES source: as the vendored kit has it,
to be confirmed by our own observation]

**What we did not check.** A login against a live server with a VNC password.
To do it: give a test server a VNC password, connect, and see SecurityResult
0 for the right password and not 0 for a wrong one.
[needs our own observation]

**Test vector (made up for this purpose: not the password of any host).**

```
key string            plusrfb          (ASCII: 70 6c 75 73 72 66 62)
8 key bytes           70 6c 75 73 72 66 62 00
each byte mirrored    0e 36 ae ce 4e 66 46 00
challenge             00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff
response              69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7
```

Key string `12345678` and key string `123456789abc`, same challenge, both
give `8b 96 03 ea 1b 64 94 30 d5 95 c4 24 7b d2 bb 95`. The empty key string
gives `74 f4 ae 77 7a a4 31 e8 9c a4 75 7b 24 14 f4 d7`. The first key string
is eight digits with nothing between them: a key string is bytes, and a
separator written into it is one more byte and gives another response.
[scratch check, 2026-12-12; recomputed from this file's own text, 2026-12-13]

**Characters outside ASCII.** Neither specification says how a password that
is not ASCII becomes bytes. The shipped client uses the string's UTF-8 bytes
(and counts characters, not bytes, when it pads, which truncates such a
password early). We use the first 8 bytes of the UTF-8 form until a server
shows otherwise.
[the vendored RoyalVNCKit 1.1.0, VNCDESEncryption.swift, lines 49-66: as the vendored kit has it, to be confirmed by our own observation; our choice; needs our own observation]

The password check is weak and the session is not encrypted. Say so wherever
the user chooses this login. [RFC 6143, sections 7.2.2 and 9]

### 3.8 SecurityResult and the reason string

| Bytes | Type | Field | Source |
|---|---|---|---|
| 4 | U32 | status: 0 means accepted, anything else means refused | [RFC 6143, section 7.1.3] |

Status 1 is "failed". The community specification adds 2, "failed, too many
attempts", valid only together with the Tight security type, which we never
pick. We treat every value other than 0 as a refusal and word 2 as "too many
attempts".
[RFC 6143, section 7.1.3; community RFB specification, "SecurityResult"; our
choice]

When the message is sent, and what follows a refusal:

| Version | After None | After VNC authentication | After a refusal | Source |
|---|---|---|---|---|
| 3.3 | no SecurityResult | SecurityResult | the server closes; no reason string | [RFC 6143, Appendix A.1; community RFB specification, "SecurityResult" and "None"] |
| 3.7 | no SecurityResult | SecurityResult | the server closes; no reason string | [RFC 6143, Appendix A.2; community RFB specification, "SecurityResult" and "None"] |
| 3.8 | SecurityResult | SecurityResult | a reason string, then the server closes | [RFC 6143, section 7.1.3; community RFB specification, "SecurityResult"] |

Where a reason string exists at all:

| Situation | 3.3 | 3.7 | 3.8 | Source |
|---|---|---|---|---|
| The server refuses before a type is agreed | after the word 0 | after the count 0 | after the count 0 | [RFC 6143, section 7.1.2 and Appendix A.1; community RFB specification, "Security", which gives the count form for 3.7 onwards] |
| SecurityResult is not 0 | none | none | present | [RFC 6143, section 7.1.3 and Appendix A] |

A refusal is an authentication failure when a credential was sent, and a
connection failure otherwise. The reason string, when there is one, becomes
the message a person reads. If the connection closes in the middle of the
reason, use what arrived. [our choice]

Not verified: we have not yet seen a SecurityResult other than 0, with or
without a reason. [needs our own observation]

### 3.9 ClientInit

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | shared flag | [RFC 6143, section 7.3.1] |

Not zero asks the server to leave other clients connected. Zero asks for
exclusive access, which makes the server disconnect the others.
[RFC 6143, section 7.3.1; community RFB specification, "ClientInit"]

We send 1, always: a viewer must never throw the person at the desk, or
another viewer, off the host. The shipped client connected the same way: the
first app set the kit's shared setting to true for every connection.
[our choice; field note of the first app, 2026-12-12, read in its connection
settings]

### 3.10 ServerInit

| Bytes | Type | Field | Source |
|---|---|---|---|
| 2 | U16 | framebuffer width in pixels | [RFC 6143, section 7.3.2] |
| 2 | U16 | framebuffer height in pixels | [RFC 6143, section 7.3.2] |
| 16 | pixel format | the server's own pixel format (section 4) | [RFC 6143, section 7.3.2] |
| 4 | U32 | length of the name, n | [RFC 6143, section 7.3.2] |
| n | bytes | the desktop's name | [RFC 6143, section 7.3.2] |

The server's pixel format stays in force until the client sends
SetPixelFormat. We always send one (section 4.4), so we parse the server's
format, keep it for diagnostics, and never decode with it.
[RFC 6143, sections 7.3.2 and 7.5.1; our choice]

The name's encoding is not defined by the RFC; the community specification
recommends UTF-8. Decode it as section 2.2 says. Keep at most 1024 bytes of
it; a length above 65,536 is a protocol error rather than something to read.
[community RFB specification, "ServerInit" and "String Encodings"; our choice
for the two limits]

If the Tight security type (16) had been chosen, ServerInit would carry more
fields. We never choose it, so ServerInit ends with the name.
[community RFB specification, "ServerInit"]

TigerVNC's ServerInit for an 810 by 610 desktop: width `03 2a`, height
`02 62`, the pixel format `20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00`
(32 bits per pixel, depth 24, little-endian, true colour, maxima 255, shifts
16, 8, 0), and a 22-byte ASCII name with no terminator.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**A Mac's ServerInit after Apple's own login** (type 33) differs in two ways
from what this section leads one to expect. Both were seen on one Mac, in the
clear. [ard.md, section 7.1]

- The size is in pixels, not the display's logical size: 2880 by 1800 on a
  display whose logical size is 1440 by 900. The pixel format was the 32-bit
  format of section 4.4, byte for byte. [ard.md, section 7.1]
- The name field is not plain text. It begins with 22 bytes that are no
  text, 16 of them zero and 6 not, and only then comes the Mac's name, in
  UTF-8 and with no zero byte after it, to the end of the field. The same six
  bytes were not zero on two days, with other values each day, so they are
  not fixed. `ard.md`, section 7.1, gives the rule PlusARD follows for such a
  field: the text behind the field's last zero byte. [ard.md, section 7.1]

**After a login of type 30** the same Mac sent PlusRFB the same size, 2880 by
1800, and the 32-bit format of section 4.4, field by field. Its name field
was 22 bytes shorter than after Apple's login on the same day. Unless the
name had changed in between, the 22 bytes were not there, and the field held
the name alone, as this section expects: PlusRFB, which decodes the whole
field as section 2.2 says, had nothing in front of the name to show. [own
observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type 30 login;
ard.md, section 33.8, for the session after Apple's login whose field it was
compared with; inferred, from the two lengths]

### 3.11 What our client sends once ServerInit has arrived

In this order, with nothing in between:

1. SetPixelFormat (section 5.1), with one of the three formats of section 4.4.
2. SetEncodings (section 5.2), with the list of section 16.
3. FramebufferUpdateRequest (section 5.3) for the whole framebuffer, not
   incremental.

The order matters. The server may not send an update before the first
request, so by sending the pixel format before the first request we are
certain that every update uses our format, and no update ever has to be
decoded in the server's.
[RFC 6143, section 3 (no update without a request) and section 7.5.1;
community RFB specification, "SetPixelFormat"; our choice]

Nothing follows the request for everything until its picture has come. A
Mac answers only the latest request it holds: an incremental request sent
with the first took its place, and the whole picture did not come in 5 of 6
logins (section 18.8). Until 2026-12-17 such a second request went out at
the start, for a server that answers the first with an update that holds no
pixel: the pointer's shape alone (section 5.3), or, when ExtendedDesktopSize
is listed, that rectangle alone (section 11.1). The client now meets an
update with the pointer's shape alone by asking for everything again when it
ends; for ExtendedDesktopSize, which it does not list yet, that would be
wrong. Section 13.3 has the rule for both.
[our choice; own observation, 2026-12-16, macOS 27.3 Screen Sharing; own
observation, 2026-12-12 and 2026-12-13, TigerVNC 1.13.1]

### 3.12 Limits and failures during the handshake

- A closed connection, at any step, is a failure of the connection attempt,
  reported with the step it happened in. [our choice; own observation,
  2026-12-12, TigerVNC 1.13.1, for the fact that servers do this]
- That holds while the owner is asked for a password too. The client keeps
  asking the transport for bytes then, so a close is noticed at once and
  ends the wait. A server has nothing to send before it has the response;
  whatever one sends all the same is kept unread until the answer is in. No
  more than one piece's worth (section 19, row 24) is kept: each time only
  what is left of it is asked for, and then nothing. All of it is framed at
  once when the answer comes, and row 25 counts on one piece at a time.
  [our choice]
- It holds while the account login of section 15 is computed as well. The
  login is sent only after everything the transport reported during the
  computation has been read, so a server that closed then never received
  the login and is reported as closed while waiting for the password, not
  as having refused it. A close reported after the login was sent is
  reported as a refused password, as after any credential, because a server
  may close in place of sending its result and the likeliest cause is then
  the password; a close just before the login arrived cannot be told apart
  from one just after. [our choice]
- A reason string longer than 4096 bytes is cut off at 4096 for display; if
  its length field is above 65,536 we stop reading and close. [our choice]
- The whole handshake has a time limit of our own, because neither
  specification gives one and a server that stops answering would otherwise
  hold the connection attempt open for ever. The time a person takes to type
  a password does not count against it: the 16-byte challenge is already here
  when we ask. How long real servers wait for the response is not known to
  us. [our choice; needs our own observation]
- A framebuffer size of zero in either direction, or one above the limit of section 19 (a U16 by U16 surface can ask for 16 gigabytes), is refused before any surface is allocated. [our choice]

### 3.13 Worked examples

A 3.8 handshake with security type None, for an 800 by 600 desktop named
`test desktop`. Built from the layouts above; apart from the size and the
name it is byte for byte what TigerVNC sent.

```
server  52 46 42 20 30 30 33 2e 30 30 38 0a              RFB 003.008
client  52 46 42 20 30 30 33 2e 30 30 38 0a              RFB 003.008
server  01 01                                            one type offered: None
client  01                                               None
server  00 00 00 00                                      SecurityResult: accepted
client  01                                               ClientInit: shared
server  03 20 02 58                                      800 by 600
        20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00  the server's pixel format
        00 00 00 0c                                      name length 12
        74 65 73 74 20 64 65 73 6b 74 6f 70              "test desktop"
```

A 3.3 handshake with VNC authentication, using the vector of section 3.7:

```
server  52 46 42 20 30 30 33 2e 30 30 33 0a              RFB 003.003
client  52 46 42 20 30 30 33 2e 30 30 33 0a              RFB 003.003
server  00 00 00 02                                      the server decides: VNC authentication
server  00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff  challenge
client  69 9c 4a a8 87 26 a0 f0 cc 4f 72 53 87 6f 67 c7  response
server  00 00 00 00                                      SecurityResult: accepted
client  01                                               ClientInit: shared
```

A 3.7 handshake with None, the case a parser most easily gets wrong: after
the client's choice the very next bytes are ServerInit, with no
SecurityResult in between. The server here offers VNC authentication and
None, in that order, and the client picks None:

```
server  52 46 42 20 30 30 33 2e 30 30 38 0a              RFB 003.008
client  52 46 42 20 30 30 33 2e 30 30 37 0a              RFB 003.007 (we answer lower)
server  02 02 01                                         two types offered: 2, 1
client  01                                               None
client  01                                               ClientInit: shared
server  03 20 02 58 ...                                  ServerInit, as in the 3.8 example
```

A refusal before any type is agreed, in 3.7 or 3.8 (the reason text is
ours). In 3.3 the four-byte word `00 00 00 00` takes the place of the single
count byte, and the rest is the same:

```
server  00                                               no types: refused
        00 00 00 10                                      reason length 16
        54 6f 6f 20 6d 61 6e 79 20 63 6c 69 65 6e 74 73  "Too many clients"
                                                         then the server closes
```

A refusal in 3.8, after the response (the reason text is ours, to show the
layout; in 3.3 and 3.7 the four bytes of the status are all there is):

```
server  00 00 00 01                                      SecurityResult: failed
        00 00 00 15                                      reason length 21
        41 75 74 68 65 6e 74 69 63 61 74 69 6f 6e 20 66 61 69 6c 65 64
                                                         "Authentication failed"
```

[scratch check, 2026-12-12, for the response and for every byte count and
string above; the rest follows the layouts of sections 3.2 to 3.10]

## 4. Pixel formats

### 4.1 The 16-byte pixel format

| Bytes | Type | Field | Meaning | Source |
|---|---|---|---|---|
| 1 | U8 | bits per pixel | how many bits one pixel takes on the wire: 8, 16 or 32, nothing else | [RFC 6143, section 7.4] |
| 1 | U8 | depth | how many of those bits carry information; never more than bits per pixel | [RFC 6143, section 7.4] |
| 1 | U8 | big-endian flag | not zero: a pixel of 2 or 4 bytes travels most significant byte first | [RFC 6143, section 7.4] |
| 1 | U8 | true-colour flag | not zero: the pixel value holds red, green and blue fields. Zero: the pixel value is an index into a colour map | [RFC 6143, section 7.4] |
| 2 | U16 | red maximum | the largest red value, 2 to the power N minus 1 for an N-bit field. Big-endian whatever the flag above says | [RFC 6143, section 7.4] |
| 2 | U16 | green maximum | the same for green | [RFC 6143, section 7.4] |
| 2 | U16 | blue maximum | the same for blue | [RFC 6143, section 7.4] |
| 1 | U8 | red shift | how far to shift the pixel value right to bring red to the bottom | [RFC 6143, section 7.4] |
| 1 | U8 | green shift | the same for green | [RFC 6143, section 7.4] |
| 1 | U8 | blue shift | the same for blue | [RFC 6143, section 7.4] |
| 3 | | padding | | [RFC 6143, section 7.4] |

The community specification's layout is identical.
[community RFB specification, "ServerInit"]

The last six fields mean something only when the true-colour flag is set.
[RFC 6143, section 7.4]

### 4.2 Reading one colour out of a pixel

1. Assemble the pixel's 1, 2 or 4 bytes into a number, most significant byte
   first if the big-endian flag is set, least significant first otherwise.
2. Shift right by the colour's shift.
3. Keep the bits of the colour's maximum (a bitwise AND).

[RFC 6143, section 7.4; community RFB specification, "ServerInit"]

The flag has no meaning for 8-bit pixels. [community RFB specification,
"ServerInit"]

### 4.3 Depth

The RFC says a client does not use depth when it interprets pixel data. The
community specification says depth should be the number of colour bits (or
of index bits), and warns that some servers send a depth equal to bits per
pixel. One rule in both documents does use depth all the same: whether ZRLE's
compact pixel is 3 bytes long (section 7.5). And TigerVNC ignores depth even
there. We keep clear of the whole question by always sending a format whose
depth is exactly the number of colour bits.
[RFC 6143, sections 7.4 and 7.7.5; community RFB specification, "ServerInit"
and "ZRLE Encoding"; own observation, 2026-12-12, TigerVNC 1.13.1; our choice]

### 4.4 The three formats our client asks for

The client decides the format: a server has to deliver pixels in whatever
valid format the client sets. [RFC 6143, section 5]

Our decoded surface is 32-bit BGRA: in memory each pixel is blue, green, red
and a fourth byte that is ignored, rows top-down.
[`RemoteFrameSurface` in `Sources/RemoteCore/RemoteFrame.swift`, lines 14 to
18]

| | 32 bits (the primary format) | 16 bits | 8 bits | Source |
|---|---|---|---|---|
| bits per pixel | 32 | 16 | 8 | [our choice] |
| depth | 24 | 16 | 8 | [our choice] |
| big-endian flag | 0 | 0 | 0 | [our choice] |
| true-colour flag | 1 | 1 | 1 | [our choice] |
| maxima red, green, blue | 255, 255, 255 | 31, 63, 31 | 7, 7, 3 | [our choice] |
| shifts red, green, blue | 16, 8, 0 | 11, 5, 0 | 5, 2, 0 | [our choice] |
| the 16 bytes | `20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00` | `10 10 00 01 00 1f 00 3f 00 1f 0b 05 00 00 00 00` | `08 08 00 01 00 07 00 07 00 03 05 02 00 00 00 00` | [section 4.1] |
| a pixel on the wire | blue, green, red, unused | low byte, high byte of rrrrrggg gggbbbbb | one byte rrrgggbb | [section 4.2] |
| pure red, green, blue, white | `00 00 ff 00`, `00 ff 00 00`, `ff 00 00 00`, `ff ff ff 00` | `00 f8`, `e0 07`, `1f 00`, `ff ff` | `e0`, `1c`, `03`, `ff` | [scratch check, 2026-12-12] |

All three work. For each of them the scratch client fetched the same still
picture from TigerVNC as Raw, as Hextile and as ZRLE, and the three decodes
were identical pixel for pixel, on five different pictures; a run of 150 to
200 further updates ended identical to a fresh Raw fetch as well. TigerVNC's
log calls the 8-bit format rgb332. The same held for the 32-bit format with
the big-endian flag set, for 16 bits with the flag set, and for the 8-bit
layout with the shifts 0, 3, 6.
[own observation, 2026-12-12, TigerVNC 1.13.1]

The 32-bit format was chosen so that its wire bytes are the surface's bytes:
a Raw row can be copied straight in. [inferred from section 4.2 and the
surface's layout]

**The unused byte is not always zero.** In one 810 by 610 picture fetched as
Raw and as Hextile in the 32-bit format, 6400 pixels arrived with a bit set
outside the three colour fields; in a later check the same day, with the
picture moving, 83,802 of 494,100 did in Raw and 80,203 in Hextile, so the number
depends on what is on the screen. (ZRLE cannot show this: it leaves the byte
out.) Neither specification says what the unused bits hold. So: never compare
the fourth byte, never let it reach anything that treats it as alpha, and
mask it in tests that compare decoders. The surface's contract says
alpha is ignored. Our decoders store 255 in that byte of every pixel they
write all the same, so that a consumer which does read it as alpha sees an
opaque picture: the first app's snapshot paths go through Core Image, which reads
it that way.
[own observation, 2026-12-12, TigerVNC 1.13.1; `Sources/RemoteCore/RemoteFrame.swift`,
lines 17 to 18]

**Widening 5, 6, 3 and 2 bits to 8.** Neither specification says how. Two
common ways, rounding `(c * 255 + max / 2) / max` and repeating the bit
pattern, agree for 1, 2, 3, 4, 7 and 8 bits and differ by one step for 5 and
6 bits. Both map 0 to 0 and the maximum to 255. We use the rounding form
through a small table per channel, built once when the format is set.
[scratch check, 2026-12-12; our choice]

Whether Apple's server honours the 16-bit and 8-bit formats is not known to
us. [needs our own observation]

The shipped client's formats differ: for "16-bit" it asks for 5 bits per
colour (maxima 31, shifts 10, 5, 0) with depth 16, and for 8-bit it asks for
a colour map. It also leaves ZRLE and Tight out of its SetEncodings list
unless the format is 32 bits with depth 24 (Tight also wants maxima of 255).
That is why its 16-bit mode ended up on Hextile against TigerVNC. The first
app measured the result at 1920 by 1080 against the test container
(simulator, unoptimised build, runs of 40 seconds): at 16 bits the kit drew 0
to 1 frame in 40 seconds on an emulated link of 20 Mbit/s with 40 ms of
delay, its first whole frame taking 39 seconds, and 1 to 2 frames in 40
seconds on loopback. The app therefore kept all three of its quality presets
at 32 bits.
[the vendored RoyalVNCKit 1.1.0, PixelFormat.swift, lines 51-83,
ZRLEEncoding.swift, lines 32-36,
TightEncoding.swift, lines 41-46 and
VNCConnection.swift, lines 179-190: as the vendored kit has it, to be confirmed by our own observation;
field note of the first app, 2026-12-11, a comment beside its quality
presets, for the measurement: not repeated by us]

### 4.5 The big-endian flag

We never ask for big-endian pixels. A decoder still has to honour the flag of
the format in force, because the format is data, and a test may set it.
Verified: with the flag set, TigerVNC sent 32-bit and 16-bit pixels most
significant byte first in Raw, Hextile and ZRLE, and the decodes matched the
little-endian ones.
[RFC 6143, section 7.4; own observation, 2026-12-12, TigerVNC 1.13.1]

### 4.6 Colour maps

With the true-colour flag at zero, a pixel value is an index into a table of
colours that the server fills in with SetColourMapEntries (section 6.2).
After the client sends SetPixelFormat the table's contents are gone: the RFC
calls them undefined, the community specification calls the map empty. Either
way the client must not use old entries.
[RFC 6143, sections 7.4 and 7.5.1; community RFB specification,
"SetPixelFormat"]

**What a true-colour client does.** It never asks for a colour map, so it
never needs one: a server whose own format is colour-mapped still has to send
true colour once we ask for it. It must still be able to parse
SetColourMapEntries, because that is one of the four messages every client
has to accept; it reads the message to its end and drops it.
[RFC 6143, section 5; community RFB specification, "Server to Client
Messages"; our choice]

What we saw when the scratch client did ask for a map: for 8 bits per pixel
with the flag at zero, TigerVNC sent one SetColourMapEntries with first
colour 0 and 256 entries before its first update, and Raw, Hextile and ZRLE
then decoded to the same picture through that map. For 16 bits per pixel with
the flag at zero it closed the connection and logged "invalid pixel format".
[own observation, 2026-12-12, TigerVNC 1.13.1]

## 5. Messages the client sends

### 5.1 SetPixelFormat (type 0)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 0 | [RFC 6143, section 7.5.1] |
| 3 | | padding | [RFC 6143, section 7.5.1] |
| 16 | pixel format | the format the server is to use from now on (section 4.1) | [RFC 6143, section 7.5.1] |

Our three messages:

```
32 bits  00 00 00 00 20 18 00 01 00 ff 00 ff 00 ff 10 08 00 00 00 00
16 bits  00 00 00 00 10 10 00 01 00 1f 00 3f 00 1f 0b 05 00 00 00 00
 8 bits  00 00 00 00 08 08 00 01 00 07 00 07 00 03 05 02 00 00 00 00
```

The community specification forbids sending it while a
FramebufferUpdateRequest is unanswered, because the client could not tell
which format the next update uses. The RFC has no such rule. We send it
exactly once, before the first request (section 3.11), and never again on
the same connection: a change of quality is a new connection. That is also
the only arrangement that works with more than one request outstanding.
[community RFB specification, "SetPixelFormat"; our choice]

### 5.2 SetEncodings (type 2)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 2 | [RFC 6143, section 7.5.2] |
| 1 | | padding | [RFC 6143, section 7.5.2] |
| 2 | U16 | number of encodings, n | [RFC 6143, section 7.5.2] |
| 4 each, n times | S32 | an encoding or pseudo-encoding number | [RFC 6143, section 7.5.2] |

The order is a hint: first is most preferred. The server may ignore the hint.
[RFC 6143, section 7.5.2]

Raw may be used by the server whether or not it is in the list. So the Raw
decoder is always present. [RFC 6143, section 7.5.2]

A pseudo-encoding in the list announces that the client understands an
extension. A server that does not know the number ignores it, and the client
must assume the extension is absent until the server shows otherwise.
[RFC 6143, sections 6 and 7.5.2]

Whether a second SetEncodings replaces the first list or adds to it is not
spelled out; both documents describe the message as setting the list, which
reads as replace. We send the message once, so the question does not arise.
[inferred; our choice]

Example, the list 1, 16, 5, 0, -239, -223, -224 (not our final list, see section 16):

```
02 00 00 07  00 00 00 01  00 00 00 10  00 00 00 05  00 00 00 00
             ff ff ff 11  ff ff ff 21  ff ff ff 20
```

### 5.3 FramebufferUpdateRequest (type 3)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 3 | [RFC 6143, section 7.5.3] |
| 1 | U8 | incremental flag | [RFC 6143, section 7.5.3] |
| 2 | U16 | x of the area | [RFC 6143, section 7.5.3] |
| 2 | U16 | y of the area | [RFC 6143, section 7.5.3] |
| 2 | U16 | width of the area | [RFC 6143, section 7.5.3] |
| 2 | U16 | height of the area | [RFC 6143, section 7.5.3] |

**Not incremental (flag 0),** also written non-incremental in these notes: the client has lost the area's pixels. The
server sends the whole area as soon as it can, and does not use CopyRect for
it. [RFC 6143, section 7.5.3]

**Incremental (flag not 0):** the client still has the area. The server
answers when something in the area changes, which may be much later or never.
[RFC 6143, section 7.5.3]

Seen: a not-incremental request for a still 810 by 610 screen was answered
by one update that covered every pixel (11 rectangles as Raw). An incremental
request for a still screen was not answered in 10 seconds. A reader must
therefore not treat silence as a fault, and there is nothing in the base
protocol to keep an idle connection alive.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**A request can be used up by an answer without a pixel.** With Cursor
listed, the first update after SetEncodings brings the pointer's shape
(section 8.1), and in 46 of 232 connections it brought nothing else, although
the request it answered was not incremental. The pixels did not follow by
themselves: not in 5 seconds after a single request, and in 6 of 7 such
connections not in the 0.6 seconds watched when an incremental request had
been sent together with the first. The next request, incremental or not,
brought the whole area, the parts that had not changed since included. So a
client that has not got the picture asks again when such an update ends.
With the rule of section 13.3 the whole area came in all of 360 connections
(three runs of 120), at most 0.15 seconds after the request for everything,
also in the 33 of them whose first answer was the pointer alone; the median
of a run was 53 to 83 milliseconds. Runs of the rule before it (an
incremental request sent with the first, and one at every update header),
made between those, gave the same: all of 360, at most 0.19 seconds, medians
of 57 to 82 milliseconds, 45 first answers of the pointer alone. On
2026-12-13 that rule had brought the whole area in all of 120 connections,
at most 0.2 seconds after the start, also in the 31 whose first answer was
the pointer alone (section 18.2). On a busier Mac the tail grew. Two more
runs of each rule, alternating at a load average of 17 to 23, stayed level
(medians of 55 to 84 milliseconds), except one connection of today's rule
that took 0.76 seconds; and in a run of today's rule at a load of 32 the
longest of 120 took 4.0 seconds. The rule before was not run at that load,
so whether such a tail is the load's alone is not settled. 2,220 more
connections with today's rule, at a load of 4 to 12, took at most 0.17
seconds; in the last 360 of them each asked for everything once, or twice
where the first answer was the pointer alone (44 times).
[own observation, 2026-12-13 and 2026-12-17, TigerVNC 1.13.1]

**A Mac keeps only the latest request.** A request that reaches a Mac before
it has begun to answer the one before takes that one's place. With a request
for everything and an incremental request sent together, the whole picture
did not come in 20 seconds in 5 of 6 logins: only the places that changed
came. With the request for everything alone, the first rectangle with pixels
was the whole screen in 5 of 5 (section 18.8). So no request may follow a
request for everything before its picture has come. That the Mac drops the
earlier request is inferred: its side was not seen.
[own observation, 2026-12-16, macOS 27.3 Screen Sharing; inferred for the
dropped request]

**The answer can be larger than the area asked for.** Asked, not
incrementally, for 16 by 16 pixels at 0, 0, one Mac sent one Raw rectangle
of 18 by 18; where it lay was not written down. Asked for its whole screen,
it sent a rectangle of exactly that size. Both were inside encrypted
sessions of Apple's protocol. [ard.md, sections 3.5 and 33.7] So a client
checks a rectangle against the framebuffer, as rule 1 of section 7.1 does,
and never against the area it asked for. [our choice]

One update may answer several requests. With more than one request
outstanding the client cannot pair updates with requests, and cannot be sure
from counting that it has received everything. Do not count updates against
requests. (What section 13.3 counts is the area of pixel rectangles, which
says nothing about which request an update answered.)
[RFC 6143, sections 3 and 7.5.3; community RFB specification,
"FramebufferUpdate"]

The community specification adds two things the RFC does not have: a request
that reaches outside the framebuffer is to be cropped to it, and a request
for an empty area can still produce an update, one that holds only
pseudo-encodings. We always ask for exactly the current framebuffer, from 0,0.
[community RFB specification, "FramebufferUpdateRequest"; our choice]

Examples for an 800 by 600 framebuffer:

```
whole screen, not incremental   03 00 00 00 00 00 03 20 02 58
whole screen, incremental       03 01 00 00 00 00 03 20 02 58
```

How many requests we keep outstanding is section 13's subject, and when we
switch to continuous updates is section 12's.

### 5.4 KeyEvent (type 4)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 4 | [RFC 6143, section 7.5.4] |
| 1 | U8 | down flag: not zero for pressed, zero for released | [RFC 6143, section 7.5.4] |
| 2 | | padding | [RFC 6143, section 7.5.4] |
| 4 | U32 | the key, as an X11 keysym | [RFC 6143, section 7.5.4] |

`a` pressed and released: `04 01 00 00 00 00 00 61`, then
`04 00 00 00 00 00 00 61`. [section layout]

Which keysym stands for which key and which character is section 1. One
fact is the backend's alone: it sends exactly one message per call of
`key(_:down:)`, in call order. What is sent while a key is held is not its
business: the keyboard layer in `RemoteCore` decides that, and the backend
sends what it is given.
[`RemoteDesktopBackend` in `Sources/RemoteCore/RemoteDesktopBackend.swift`,
lines 47 to 56]

**A held key: the community specification and our keyboard layer differ.**
The RFC has no rule for a held key (section 1.1). The community
specification has two. The client is the side that repeats, because on a
slow link a release that arrives late would otherwise look like a key held
for a long time. And a repeat is sent as further presses with no release
between them, so that a server can tell a key that repeats from a key that
is pressed again. Our keyboard layer follows the first and not the second:
it repeats on the client, and it sends each repeat as a release and a press.
`docs/keyboard.md`, section 9, has the rule and its reason: that form needs
nothing the backend's contract does not already allow, because a key is down
from its press to its release. The one server observed made no difference
between the two forms. Presses sent with no release between them arrived as
presses and releases of their own, exactly as releases and presses did
(section 1.7, item 11), and it did not repeat a held key by itself (section
1.7, item 10). What a Mac or a Windows host does with either form is not
known (section 15.6, row 12, and section 18.5).
[community RFB specification, "KeyEvent", for its two rules; own capture,
2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7, for the one server;
our choice for the form of a repeat; needs our own observation]

### 5.5 PointerEvent (type 5)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 5 | [RFC 6143, section 7.5.5] |
| 1 | U8 | button mask | [RFC 6143, section 7.5.5] |
| 2 | U16 | x, in framebuffer pixels | [RFC 6143, section 7.5.5] |
| 2 | U16 | y, in framebuffer pixels | [RFC 6143, section 7.5.5] |

The mask says which buttons are down after the event; a set bit is a pressed
button, and bits 0 to 7 are buttons 1 to 8. Every message carries the whole
state: where the pointer is now and which buttons are down. A move is a
message whose mask is the same as the one before.
[RFC 6143, section 7.5.5]

| Bit | Value | Button | Source |
|---|---|---|---|
| 0 | 01 | left | [RFC 6143, section 7.5.5] |
| 1 | 02 | middle | [RFC 6143, section 7.5.5] |
| 2 | 04 | right | [RFC 6143, section 7.5.5] |
| 3 | 08 | wheel up, one step per press and release | [RFC 6143, section 7.5.5] |
| 4 | 10 | wheel down, one step per press and release | [RFC 6143, section 7.5.5] |
| 5 | 20 | wheel left | [community RFB specification, "PointerEvent"] |
| 6 | 40 | wheel right | [community RFB specification, "PointerEvent"] |

The RFC gives a meaning to buttons 1 to 5 only: 1, 2 and 3 are the left,
middle and right buttons, one step of a wheel upwards is a press and a
release of button 4, and one step downwards is a press and a release of
button 5. It says nothing about buttons 6 to 8, so nothing about a wheel
that turns sideways: the rows for bits 5 and 6 are the community
specification's alone.
[RFC 6143, section 7.5.5; community RFB specification, "PointerEvent"]

Bit 7 is a "back" button in the community specification, and doubles as a
marker for a longer message under the ExtendedMouseButtons extension. We
never set it. [community RFB specification, "PointerEvent"; our choice]

`RemoteCore.RemotePointerButtons` has the three real buttons, and the wheel
has its own call, `RemoteDesktopBackend.scroll(x:y:dx:dy:)`. A backend turns
both into the mask. The raw values of `RemotePointerButtons` are
`RemoteCore`'s own: its comment leaves the mapping to each backend. For RFB
the mapping changes nothing as the values stand, because they are the same
three low bits (left 1, middle 2, right 4), so `pointer(x:y:buttons:)` is
one message with that mask. If `RemoteCore`'s values ever change, this
mapping has to change with them.
`scroll(x:y:dx:dy:)` is, for each whole step, one message with the wheel bit
added to the buttons last passed to `pointer`, and one more without it: `dy`
above zero uses bit 4, below zero bit 3, `dx` above zero bit 6, below zero
bit 5, vertical steps first.
[`Sources/RemoteCore/RemoteInput.swift`, lines 5 to 6 and 14 to 16;
`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 58 to 78; the table
above]

Coordinates are clamped to 0 through width minus 1 and 0 through height minus
1 before they are written. [our choice]

Examples at x 100, y 200:

```
left button goes down                  05 01 00 64 00 c8
one wheel step down, left still held   05 11 00 64 00 c8
                                       05 01 00 64 00 c8
left button comes up                   05 00 00 64 00 c8
```

**What one X server did with it.**

- Masks 1, 2 and 4, each followed by 0, arrived as a press and a release of
  the X buttons 1, 2 and 3. Masks 8 and 16 arrived as buttons 4 and 5, and
  masks 32 and 64 as buttons 6 and 7. What a program does with buttons 6 and
  7 was not looked at.
- The wheel-down bit sent twice with no release between, then 0, was one
  press and one release: an event that changes nothing does nothing. So a
  client sends one press and one release per wheel step.
- A wheel step in the middle of a drag (left; left and wheel-down; left;
  nothing) kept the left button down throughout.
- A modifier held around a click arrives in order: the Super key's press,
  the button's press and release carrying the Super bit, the Super key's
  release (section 1.4).

[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

Horizontal wheel bits are not in the RFC. The one server above delivered
them, as its buttons 6 and 7, and what a program there does with those was
not looked at. Whether any other server acts on them needs our own
observation; for a Mac it is row 16 of section 15.6.
[needs our own observation]

### 5.6 ClientCutText (type 6)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 6 | [RFC 6143, section 7.5.6] |
| 3 | | padding | [RFC 6143, section 7.5.6] |
| 4 | U32 | length, n | [RFC 6143, section 7.5.6] |
| n | bytes | the text | [RFC 6143, section 7.5.6] |

The text is ISO 8859-1 (Latin-1), with a line feed (0a) alone at the end of
each line and no carriage return. Text outside Latin-1 cannot be sent this
way. [RFC 6143, section 7.5.6; community RFB specification, "ClientCutText"]

Before sending: turn carriage return plus line feed, and a lone carriage
return, into a line feed. What to do with a character Latin-1 does not have
is ours to decide (leave it out, replace it, or refuse the whole text and
return false from `sendClipboard`); section 14.2 decides: it becomes a question mark.
[our choice]

`hi` and a line feed: `06 00 00 00 00 00 00 03 68 69 0a`. [section layout]

The community specification's Extended Clipboard extension changes this
message and ServerCutText (the length becomes signed, and a negative length
introduces a different body). It applies only if the client announces the
extension. We do not (section 14.3).
[community RFB specification, "Extended Clipboard Pseudo-Encoding"]

### 5.7 Rules on order, for everything the client sends

- Nothing from section 5 before ServerInit has arrived. [RFC 6143, section 7]
- After that, any message at any time; the protocol is asynchronous.
  [RFC 6143, section 3]
- SetPixelFormat only while no request is outstanding (section 5.1).
  [community RFB specification, "SetPixelFormat"]
- A message that belongs to an extension only after the server has shown it
  supports the extension. [RFC 6143, section 7.5]
- A whole message is written before the next begins: messages from different
  parts of the client (input, requests) must never interleave their bytes.
  [inferred from section 2.4]
- On a link that cannot keep up, a move of the pointer that has not been
  handed to the transport gives way to the next move: every PointerEvent
  carries the whole state (section 5.5), so the position in between is one
  nobody will see. A move here is a message whose mask is that of the
  PointerEvent written before it, and it gives way only while it is still the
  last message that waits. A press, a release and both halves of a wheel step
  change the mask, so none of them is ever left out or put somewhere else,
  and a key or any other message between two moves keeps both.
  [our choice; inferred from section 5.5 for why it is safe]

## 6. Messages the client receives

### 6.1 FramebufferUpdate (type 0)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 0 | [RFC 6143, section 7.6.1] |
| 1 | | padding | [RFC 6143, section 7.6.1] |
| 2 | U16 | number of rectangles | [RFC 6143, section 7.6.1] |

Then, for each rectangle, a 12-byte header and the rectangle's data:

| Bytes | Type | Field | Source |
|---|---|---|---|
| 2 | U16 | x | [RFC 6143, section 7.6.1] |
| 2 | U16 | y | [RFC 6143, section 7.6.1] |
| 2 | U16 | width | [RFC 6143, section 7.6.1] |
| 2 | U16 | height | [RFC 6143, section 7.6.1] |
| 4 | S32 | encoding number | [RFC 6143, section 7.6.1] |

What follows the header depends entirely on the encoding number (sections 7
and 8). [RFC 6143, section 7.6.1]

An update takes the framebuffer from one complete picture to another. The
rectangles of one update usually do not overlap, but they may.
[RFC 6143, section 3; community RFB specification, "Display Protocol"]

A server sends an update only in answer to a request (until an extension
such as continuous updates changes that). [RFC 6143, section 3]

With the LastRect pseudo-encoding announced, the number of rectangles can be
a placeholder and the update ends at a marker instead (section 8.3).
[community RFB specification, "LastRect Pseudo-encoding"]

Nothing says an update must have at least one rectangle. An update with none
is a complete, empty update. [both sources are silent; our choice]

**Towards the frame sink.** One FramebufferUpdate message is one update of
the sink's contract: one `framebufferDidUpdate` for every rectangle that
changed pixels (a CopyRect's destination counts), and one
`framebufferUpdateDidEnd` after the last rectangle. Pseudo-rectangles change
no pixels and are not reported as changed rectangles.
[`RemoteFrameSink` in `Sources/RemoteCore/RemoteFrame.swift`, lines 53 to 72;
RFC 6143, section 3]

### 6.2 SetColourMapEntries (type 1)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 1 | [RFC 6143, section 7.6.2] |
| 1 | | padding | [RFC 6143, section 7.6.2] |
| 2 | U16 | first colour: the index of the first entry being set | [RFC 6143, section 7.6.2] |
| 2 | U16 | number of colours, n | [RFC 6143, section 7.6.2] |
| 6 each, n times | U16, U16, U16 | red, green, blue, each from 0 to 65,535 | [RFC 6143, section 7.6.2] |

The message can set a part of the map. Each intensity is 16 bits whatever
the display: white is 65,535, 65,535, 65,535. [RFC 6143, section 7.6.2]

The RFC says a server should send it only after the client's first
FramebufferUpdateRequest and only while the pixel format uses a map. The
community specification gives the layout without those conditions.
[RFC 6143, section 7.6.2; community RFB specification, "SetColourMapEntries"]

Our client reads the 6 header bytes and then exactly 6n more, and drops
them (section 4.6). It does not treat the message as an error when it arrives
in a true-colour format: skipping it is safe and its size is known.
[our choice]

Example, entries 0 and 1 set to black and white:
`01 00 00 00 00 02  00 00 00 00 00 00  ff ff ff ff ff ff`. [section layout]

### 6.3 Bell (type 2)

One byte, the type, and nothing else. The client may make a sound.
[RFC 6143, section 7.6.3; community RFB specification, "Bell"]

Verified: three bells from an X client arrived as three single bytes 02
between other messages, and the stream stayed in step.
[own observation, 2026-12-12, TigerVNC 1.13.1]

The backend interface has no bell event today, so we count it and do nothing.
[`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 110 to 139; our
choice]

### 6.4 ServerCutText (type 3)

| Bytes | Type | Field | Source |
|---|---|---|---|
| 1 | U8 | message type, 3 | [RFC 6143, section 7.6.4] |
| 3 | | padding | [RFC 6143, section 7.6.4] |
| 4 | U32 | length, n | [RFC 6143, section 7.6.4] |
| n | bytes | the text, Latin-1, lines ending in a line feed alone | [RFC 6143, section 7.6.4] |

The length is untrusted. Read the text in pieces; keep at most a fixed amount (1 MiB, section 19) and read past the rest without storing it, so
the stream stays in step whatever the length says. [our choice]

Decode as Latin-1: every byte is the Unicode code point of the same number.
[RFC 6143, section 7.6.4]

`ok`: `03 00 00 00 00 00 00 02 6f 6b`. [section layout]

Seen from a live server, but not every time. In one run an X client that set
the clipboard did not make TigerVNC send this message. In a later run, where
the X client that owned the clipboard stayed alive and kept answering for
three seconds, the message arrived, by itself between two updates (section
14.1). What made the difference was not looked into.
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 6.5 Any other type byte

A type other than 0, 1, 2 or 3 belongs to an extension. A server may send
one only after the client has shown, usually by a pseudo-encoding, that it
understands the extension. An unexpected type therefore means the stream is
out of step or the server is broken: close the connection and report the
byte. [RFC 6143, section 7.6; section 2.4]

Section 12 adds two such types, 150 for the end of continuous updates and
248 for a fence, together with the pseudo-encodings that allow them. [community RFB specification, "Server to Client Messages"]

### 6.6 Rules on order, for everything the client receives

- Bell and ServerCutText can come at any moment between two messages.
  [RFC 6143, section 3]
- FramebufferUpdate only after a request (section 6.1). [RFC 6143, section 3]
- SetColourMapEntries not before the first request (section 6.2).
  [RFC 6143, section 7.6.2]
- Never one message inside another (section 2.4). [inferred]

## 7. Encodings: Raw, CopyRect, Hextile, ZRLE and the zlib picture

The numbers our decoders answer to:

| Number | As S32 on the wire | Name | Source |
|---|---|---|---|
| 0 | `00 00 00 00` | Raw | [RFC 6143, section 7.7] |
| 1 | `00 00 00 01` | CopyRect | [RFC 6143, section 7.7] |
| 5 | `00 00 00 05` | Hextile | [RFC 6143, section 7.7] |
| 16 | `00 00 00 10` | ZRLE | [RFC 6143, section 7.7] |

Tight (7) is section 9. RRE (2) and CoRRE (4) are outside the first
version: we do not announce them and have no decoder for them.
TRLE (15) is described in section 7.8 only because the RFC defines ZRLE's
tiles through it; we do not announce it either.
[RFC 6143, sections 7.7 and 8.4; community RFB specification, "Encodings";
our choice for what is left out]

The zlib picture (6) is section 7.9. PlusRFB does not announce it either
(section 16.1). It is described here because it is a plain RFB encoding,
and the client of this package that announces it to Macs, PlusARD, is to
read it with a decoder of PlusRFB's. [ard.md, sections 12.1 and 12.3; our
choice]

### 7.1 Rules for every rectangle

1. **The rectangle must lie inside the framebuffer.** Check `x + width <=
   framebuffer width` and `y + height <= framebuffer height`, in arithmetic
   wider than 16 bits, before reading any of the rectangle's data. The
   community specification says updates may not reach outside the
   framebuffer; the RFC says nothing. Neither says what a client does when
   one does. We close the connection and report the rectangle. (Clipping
   instead is possible for all four encodings, but it hides a stream that
   has gone out of step.)
   [community RFB specification, "Screen Model"; our choice]
2. **A width or height of zero is legal and draws nothing.** The data an
   encoding sends regardless must still be consumed: for ZRLE the length and
   that many bytes, for CopyRect its 4 bytes.
   [both sources are silent; inferred from the layouts]
3. **No allocation from an unchecked number.** After rule 1, `width * height`
   is at most the framebuffer, which was accepted at the handshake. Lengths
   that are not bounded by the rectangle (ZRLE's) have their own limit.
   [our choice]
4. **An encoding number without a decoder is fatal** (section 2.4).
5. **Every error is fatal.** Close, and report the encoding, the rectangle
   and what failed. Never write outside the surface, whatever the input.
   [our choice]

### 7.2 Raw (0)

**On the wire.** `width * height` PIXELs, row by row from the top, each row
from the left. [RFC 6143, section 7.7.1; community RFB specification, "Raw
Encoding"]

**Size.** `width * height * bytesPerPixel` bytes, known from the header.
[RFC 6143, section 7.7.1]

**State between rectangles.** None.

**Limits.** Rule 1 of section 7.1. Read row by row (or in bounded pieces)
straight into the surface: never one buffer the size of the rectangle, which
at 5120 by 2880 would be 59 megabytes. [our choice]

**Worked example.** One update, one rectangle at x 2, y 1, 2 wide and 2 high,
in each of our three formats. The pixels are red, green on the first row and
blue, white on the second.

```
32 bits (32 bytes)
00 00 00 01                               FramebufferUpdate, 1 rectangle
00 02 00 01 00 02 00 02 00 00 00 00       x 2, y 1, 2 by 2, Raw
00 00 ff 00  00 ff 00 00                  red, green
ff 00 00 00  ff ff ff 00                  blue, white

16 bits (24 bytes)
00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00
00 f8  e0 07  1f 00  ff ff

8 bits (20 bytes)
00 00 00 01  00 02 00 01 00 02 00 02 00 00 00 00
e0 1c 03 ff
```

Result in a 6 by 4 framebuffer (`.` is untouched, R red, G green, B blue, W
white):

```
row 0  ......
row 1  ..RG..
row 2  ..BW..
row 3  ......
```

[scratch check, 2026-12-12]

### 7.3 CopyRect (1)

**On the wire.**

| Bytes | Type | Field | Source |
|---|---|---|---|
| 2 | U16 | source x | [RFC 6143, section 7.7.2] |
| 2 | U16 | source y | [RFC 6143, section 7.7.2] |

The rectangle in the header is the destination. Its pixels become a copy of
the equally sized rectangle whose top-left corner is the source position, in
the client's own framebuffer. [RFC 6143, section 7.7.2; community RFB
specification, "CopyRect Encoding"]

**State between rectangles.** None of its own: it reads the framebuffer as
it stands when the rectangle is reached, including what earlier rectangles of
the same update drew. The RFC advises servers, as a matter of
interoperability, not to copy from pixels that the same update has already
changed; the community specification has no such advice. A client that
decodes in order gets the right result either way.
[RFC 6143, section 7.7.2; inferred]

**Limits.**

- The source rectangle must lie inside the framebuffer as well:
  `source x + width <= framebuffer width`, `source y + height <= framebuffer
  height`. Otherwise it is a protocol error. [our choice]
- Source and destination may overlap. The copy must give the result of
  reading the whole source first and writing afterwards: copy rows from the
  bottom up when the destination is below the source, and use an
  overlap-safe copy within a row. This is the common case, not a corner: of
  492 CopyRect rectangles TigerVNC sent in one run while a window moved a
  few pixels per step, 179 had a source that overlapped the destination, and
  the picture decoded this way ended identical to a fresh Raw one. Four
  earlier runs of 389 to 641 CopyRect rectangles, at 32, 16 and 8 bits,
  ended identical too.
  [own observation, 2026-12-12, TigerVNC 1.13.1; inferred]
- CopyRect is the one encoding whose input is the framebuffer. A decoder that
  works on several rectangles at once must not run a CopyRect before every
  earlier rectangle of the update is finished, nor a later rectangle before
  the CopyRect is. [inferred]
- The server does not use CopyRect to answer a request that was not
  incremental (section 5.3). [RFC 6143, section 7.5.3]

**Worked example.** A 4 by 2 framebuffer in the 8-bit format holds

```
row 0  R G B W        e0 1c 03 ff
row 1  K Y B R        00 fc 03 e0      (K black, Y yellow)
```

The update `00 00 00 01  00 01 00 00 00 03 00 01  00 00 00 01  00 00 00 00`
is one CopyRect: destination x 1, y 0, 3 wide and 1 high; source 0, 0. Source
and destination share two pixels. The result:

```
row 0  R R G B
row 1  K Y B R
```

A copy that walks left to right one pixel at a time would give `R R R R`.
[scratch check, 2026-12-12]

### 7.4 Hextile (5)

**Tiles.** The rectangle is cut into tiles of 16 by 16 pixels, starting at
its top-left corner, rows of tiles from the top, tiles in a row from the
left. Where the width is not a multiple of 16 the last tile of each row is
narrower; where the height is not, the tiles of the last row are shorter.
The tiles' data follow each other in that order with nothing between them.
[RFC 6143, section 7.7.4; community RFB specification, "Hextile Encoding"]

**One tile on the wire.** First one U8, a mask of five bits:

| Value | Name | Meaning | Source |
|---|---|---|---|
| 1 | Raw | the tile is `tile width * tile height` PIXELs, row by row; every other bit is to be ignored | [RFC 6143, section 7.7.4] |
| 2 | BackgroundSpecified | one PIXEL follows: the background colour of this tile | [RFC 6143, section 7.7.4] |
| 4 | ForegroundSpecified | one PIXEL follows: the colour of every subrectangle of this tile | [RFC 6143, section 7.7.4] |
| 8 | AnySubrects | one U8 follows: the number of subrectangles | [RFC 6143, section 7.7.4] |
| 16 | SubrectsColoured | every subrectangle starts with a PIXEL of its own | [RFC 6143, section 7.7.4] |

When the Raw bit is clear, the fields come in this order, each present only
if its bit is set: the background PIXEL, the foreground PIXEL, the count,
then the subrectangles. A subrectangle is, if SubrectsColoured is set, a
PIXEL, and then always two bytes:

| Bytes | Field | Meaning | Source |
|---|---|---|---|
| 1 | position | high 4 bits: x inside the tile. Low 4 bits: y inside the tile | [RFC 6143, section 7.7.4] |
| 1 | size | high 4 bits: width minus 1. Low 4 bits: height minus 1 | [RFC 6143, section 7.7.4] |

The tile is drawn by filling it with the background and then filling each
subrectangle, in order, with its colour. Pixels here are whole PIXELs, never
the compact form ZRLE uses. [RFC 6143, sections 7.7.3 and 7.7.4]

**How colours carry from tile to tile.** What the specifications require of
the server:

- A tile without BackgroundSpecified uses the background of the tile before
  it. Of the tiles in a rectangle that are not raw, the first must set the
  bit.
- A background does not carry across a raw tile.
- A tile with subrectangles and neither ForegroundSpecified nor
  SubrectsColoured uses the foreground of the tile before it.
- A foreground does not carry across a raw tile, nor across a tile that had
  SubrectsColoured set.
- A foreground does carry across a tile with no subrectangles, provided that
  tile itself had a valid foreground to carry.
- ForegroundSpecified and SubrectsColoured are not set together.

[RFC 6143, section 7.7.4; community RFB specification, "Hextile Encoding":
the two texts agree on every point]

**State between rectangles.** None. Background and foreground live from tile
to tile inside one rectangle and are forgotten at its end; the rule about the
first non-raw tile of a rectangle says so for the background, and we apply it
to the foreground too. Hextile rectangles are therefore independent of each
other. [RFC 6143, section 7.7.4; inferred for the foreground]

**What our decoder does where a server breaks those rules.** It keeps the
last background and the last foreground given in this rectangle and uses them
whenever a tile needs one, without checking whether the rules allowed the
carry: for a server that follows the rules this decodes exactly what was
meant, and for one that does not it is the kindest reading. If a colour is
needed before any was given in this rectangle, it draws nothing for that
fill and counts the violation; it does not close. If both ForegroundSpecified
and SubrectsColoured are set, it reads the foreground PIXEL (the bit says it
is there) and uses each subrectangle's own colour. The shipped client is as
lenient. The scratch decoder used the strict rules instead and never tripped
on more than 400,000 tiles from TigerVNC, so TigerVNC follows them.
[our choice; the vendored RoyalVNCKit 1.1.0, HextileEncoding.swift, lines 35-36
and 72-120: as the vendored kit has it, to be confirmed by our own observation; own observation, 2026-12-12,
TigerVNC 1.13.1]

Masks TigerVNC used: 0, 1, 2, 8, 10, 12, 14, 24 and 26. It never set
ForegroundSpecified together with SubrectsColoured and never set a bit above
16. [own observation, 2026-12-12, TigerVNC 1.13.1]

**Limits.**

- Rule 1 of section 7.1 for the rectangle.
- Every subrectangle must lie inside its tile: `x + width <= tile width` and
  `y + height <= tile height`, where the tile may be narrower or shorter than
  16. A subrectangle that does not is a protocol error; it must never be
  drawn past the tile. [our choice; both sources are silent]
- A mask with a bit above 16 set and the Raw bit clear is a protocol error.
  The bits 32 and 64 mean something only in a different encoding (zlibhex,
  number 8), which we never announce. [community RFB specification, "zlibhex
  Encoding"; our choice]
- A count of zero with AnySubrects set is harmless: no subrectangles.
  [inferred]
- The size of a tile is bounded: at most `1 + 256 * bytesPerPixel` bytes when
  raw, and at most `2 + 2 * bytesPerPixel + 255 * (bytesPerPixel + 2)` bytes
  otherwise. Nothing in Hextile can ask for a large allocation. [inferred
  from the layout]
- Hextile has no length field. The only way to find the end of the rectangle
  is to decode every tile, so the tiles must be read from the stream as it
  arrives (section 2.4). [inferred]

**Worked example.** One rectangle at 0, 0, 70 wide and 2 high: five tiles in
one row, four of them 16 wide and the last 6 wide. W is white, K black, R
red, G green, B blue. In the 8-bit format (W `ff`, K `00`, R `e0`, G `1c`,
B `03`) the update is 48 bytes:

```
00 00 00 01                              FramebufferUpdate, 1 rectangle
00 00 00 00 00 46 00 02 00 00 00 05      x 0, y 0, 70 by 2, Hextile
0e ff 00 01 10 10                        tile 1
08 01 01 f0                              tile 2
00                                       tile 3
18 02 e0 30 01 1c f1 00                  tile 4
01 03 03 03 03 03 03 e0 e0 e0 1c 1c 1c   tile 5
```

- Tile 1, mask `0e` (background, foreground, subrectangles): background W,
  foreground K, one subrectangle, position `10` (x 1, y 0), size `10` (2 by
  1).
- Tile 2, mask `08` (subrectangles only): background W and foreground K are
  carried. One subrectangle, position `01` (x 0, y 1), size `f0` (16 by 1).
- Tile 3, mask `00`: all background, carried.
- Tile 4, mask `18` (subrectangles, each with its colour): background W
  carried. Two subrectangles: R at `30` (x 3, y 0) size `01` (1 by 2); G at
  `f1` (x 15, y 1) size `00` (1 by 1). After this tile a server may not rely
  on the foreground.
- Tile 5, mask `01` (raw), 6 by 2: six B, then R R R G G G. After this tile
  a server may rely on neither colour.

Result:

```
row 0  WKKWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWW BBBBBB
row 1  WWWWWWWWWWWWWWWW KKKKKKKKKKKKKKKK WWWWWWWWWWWWWWWW WWWRWWWWWWWWWWWG RRRGGG
```

(The spaces mark tile boundaries and are not pixels.)

The same picture in the 32-bit format is 96 bytes: every colour byte above
becomes four (W `ff ff ff 00`, K `00 00 00 00`, R `00 00 ff 00`, G
`00 ff 00 00`, B `ff 00 00 00`), and nothing else changes:

```
00 00 00 01 00 00 00 00 00 46 00 02 00 00 00 05
0e ff ff ff 00 00 00 00 00 01 10 10
08 01 01 f0
00
18 02 00 00 ff 00 30 01 00 ff 00 00 f1 00
01 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00 ff 00 00 00
   00 00 ff 00 00 00 ff 00 00 00 ff 00 00 ff 00 00 00 ff 00 00 00 ff 00 00
```

In the 16-bit format it is 64 bytes (W `ff ff`, K `00 00`, R `00 f8`, G
`e0 07`, B `1f 00`).

Inputs a decoder must survive, all for a rectangle 32 wide and 2 high in the
8-bit format unless said otherwise (the 16 bytes
`00 00 00 01 00 00 00 00 00 20 00 02 00 00 00 05` come first):

| Tile bytes | What is wrong | Source |
|---|---|---|
| `00 00` | the first tile uses a background and none was given | [scratch check, 2026-12-12] |
| `01`, 32 pixel bytes, `00` | a background is used right after a raw tile | [scratch check, 2026-12-12] |
| `1a ff 01 e0 00 00`, then `08 01 00 00` | a foreground is used after a tile with coloured subrectangles, with none ever given | [scratch check, 2026-12-12] |
| `0e ff 00 01 00 02`, then `00` | a subrectangle 1 by 3 in a tile 2 high | [scratch check, 2026-12-12] |
| rectangle 18 wide: `02 ff`, then `0e ff 00 01 20 00` | a subrectangle at x 2 in a last tile only 2 wide | [scratch check, 2026-12-12] |
| `0e ff 00 02 00 00` and then the stream ends | the data stops inside a tile | [scratch check, 2026-12-12] |

The strict scratch decoder refused all six. Under our lenient rule the first
three draw without the missing colour and count a violation; the last three
are errors under any rule.

### 7.5 The compact pixel, CPIXEL

ZRLE (and TRLE) send pixels in a form called CPIXEL. It is the ordinary PIXEL
of the format in force, with one exception: when the format is true colour,
has 32 bits per pixel and a depth of 24 or less, and all the bits of the
three colours lie within the pixel value's three least significant bytes or
within its three most significant bytes, a CPIXEL is only those three bytes.
[RFC 6143, section 7.7.5; community RFB specification, "ZRLE Encoding"]

The community specification adds two remarks. A 32-bit format with a depth
of 16 or less still has a 3-byte CPIXEL. And when the colour bits would fit
in either group of three bytes, the convention is to take the low group.
Both groups can hold them only when every colour bit lies in bits 8 to 23 of
the pixel value; a 5-6-5 layout in the low 16 bits, for example, fits the low
group only. [community RFB specification, "ZRLE Encoding"; inferred for when
both groups fit]

CPIXEL lengths, by the format in force:

| Format in force | Bytes per CPIXEL | Source |
|---|---|---|
| 8 bits per pixel | 1 | [RFC 6143, section 7.7.5] |
| 16 bits per pixel | 2 | [RFC 6143, section 7.7.5] |
| 32 bits per pixel, true colour, depth 24 or less, all colour bits within the low 3 bytes or within the high 3 bytes | 3 | [RFC 6143, section 7.7.5] |
| 32 bits per pixel otherwise (colour map, depth above 24, or colours spread over all 4 bytes) | 4 | [RFC 6143, section 7.7.5] |

**Which three bytes, in which order.** The specifications name the group
(low or high) and leave the byte order to be understood: it is the order the
full pixel would have on the wire, with the fourth byte left out. Verified in
all four combinations:

| Colours lie in | Byte order of the format | The 3 bytes, first to last | For shifts | Source |
|---|---|---|---|---|
| the low 3 bytes | little-endian | bits 0 to 7, 8 to 15, 16 to 23 | 16, 8, 0: blue, green, red | [own observation, 2026-12-12, TigerVNC 1.13.1] |
| the low 3 bytes | big-endian | bits 16 to 23, 8 to 15, 0 to 7 | 16, 8, 0: red, green, blue | [own observation, 2026-12-12, TigerVNC 1.13.1] |
| the high 3 bytes only | little-endian | bits 8 to 15, 16 to 23, 24 to 31 | 24, 16, 8: blue, green, red | [own observation, 2026-12-12, TigerVNC 1.13.1] |
| the high 3 bytes only | big-endian | bits 24 to 31, 16 to 23, 8 to 15 | 24, 16, 8: red, green, blue | [own observation, 2026-12-12, TigerVNC 1.13.1] |

In our 32-bit format a CPIXEL is therefore blue, green, red: the first three
bytes of the surface's pixel.

Also verified: with shifts 20, 10, 0 (colours spread over all four bytes) a
CPIXEL was 4 bytes; with 32 bits per pixel and depth 16 (5, 6 and 5 bits in
the low two bytes) it was 3 bytes, the low ones.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**Where a real server departs from the text.** With 32 bits per pixel,
colours in the low three bytes and a depth of 32, and again with a depth of
25, both specifications give a 4-byte CPIXEL. TigerVNC sent 3 bytes: it looks
at where the colour bits are and not at the depth. A decoder that followed
the text lost step in the first rectangle. Our client never meets the case,
because its 32-bit format has depth 24 and it always sends that format before
the first request. If we ever decoded in a server's own format, this is where
it would break.
[own observation, 2026-12-12, TigerVNC 1.13.1; RFC 6143, section 7.7.5;
community RFB specification, "ZRLE Encoding"]

**A Mac departs from it in the same way.** Apple's own viewer sends
SetPixelFormat with 32 bits per pixel, the colours at 16, 8 and 0, and a
depth of 32, where the Mac's ServerInit announces 24; by both
specifications that depth gives a 4-byte CPIXEL. One Mac sent 3 bytes at
both depths. In sessions of ours, 87 ZRLE rectangles, 59 at a depth of 24 and
28 at a depth of 32, each ended exactly at its last byte when read with a
3-byte CPIXEL; the program that read them had been checked on pictures of
its own made with both sizes, and none of those could be read whole with the
other size. All of it was inside encrypted sessions of Apple's protocol, on
one Mac with macOS 27.3. [ard.md, sections 12.2 and 33.9] At the depth of 24
that our 32-bit format has, both specifications, TigerVNC and that Mac agree.
[inferred]

### 7.6 One ZRLE tile

Each tile starts with one U8, the subencoding. Its top bit says the tile is
run-length encoded; its low 7 bits give the size of the palette (0: none; 1:
a single colour). `w` and `h` below are the tile's own width and height.
[RFC 6143, section 7.7.5; community RFB specification, "ZRLE Encoding"]

| Subencoding | Name | What follows the byte | Source |
|---|---|---|---|
| 0 | raw | `w * h` CPIXELs, row by row | [RFC 6143, section 7.7.5] |
| 1 | solid | one CPIXEL: the colour of the whole tile | [RFC 6143, section 7.7.5] |
| 2 to 16 | packed palette | a palette of that many CPIXELs, then the pixels as packed indices (below) | [RFC 6143, section 7.7.5] |
| 17 to 126 | unused | protocol error | [RFC 6143, section 7.7.5] |
| 127 | not allowed in ZRLE | protocol error | [RFC 6143, sections 7.7.5 and 7.7.6] |
| 128 | plain run-length | runs until the tile is full; a run is one CPIXEL and a run length | [RFC 6143, section 7.7.5] |
| 129 | not allowed in ZRLE | protocol error | [RFC 6143, sections 7.7.5 and 7.7.6] |
| 130 to 255 | palette run-length | a palette of (subencoding minus 128) CPIXELs, so 2 to 127 of them, then runs until the tile is full (below) | [RFC 6143, section 7.7.5] |

The community specification's table is the same, except that it calls 17 to
127 and 129 simply unused. [community RFB specification, "ZRLE Encoding"]

**Packed indices (subencodings 2 to 16).** Each pixel is an index into the
palette, counted from 0, in a field of fixed width:

| Palette size | Bits per pixel | Bytes per row of the tile | Source |
|---|---|---|---|
| 2 | 1 | `(w + 7) / 8`, rounded down | [RFC 6143, section 7.7.5] |
| 3 or 4 | 2 | `(w + 3) / 4`, rounded down | [RFC 6143, section 7.7.5] |
| 5 to 16 | 4 | `(w + 1) / 2`, rounded down | [RFC 6143, section 7.7.5] |

Within a byte the leftmost pixel is in the most significant bits. Every row
starts on a new byte; the bits left over at the end of a row are padding.
The packed data is `bytes per row * h` bytes long.
[RFC 6143, section 7.7.5; community RFB specification, "ZRLE Encoding"]

To read pixel number `c` of a row with `b` bits per pixel: take the row's
byte number `(c * b) / 8`, shift it right by `8 - b - ((c * b) mod 8)`, and
keep the low `b` bits. [inferred from the layout; scratch check, 2026-12-12]

**Run lengths (subencodings 128 and 130 to 255).** A run length is one or
more bytes. Add the bytes up, stopping after the first byte that is not 255,
and add 1. [RFC 6143, section 7.7.5; community RFB specification, "ZRLE
Encoding"]

Our own examples (the values used in the tiles below, plus the boundaries):

| Run of | Bytes | Source |
|---|---|---|
| 1 | `00` | [scratch check, 2026-12-12] |
| 20 | `13` | [scratch check, 2026-12-12] |
| 255, the longest one-byte run | `fe` | [scratch check, 2026-12-12] |
| 256, the shortest two-byte run | `ff 00` | [scratch check, 2026-12-12] |
| 300 | `ff 2c` | [scratch check, 2026-12-12] |
| 765 | `ff ff fe` | [scratch check, 2026-12-12] |
| 766 | `ff ff ff 00` | [scratch check, 2026-12-12] |
| 4096, a whole 64 by 64 tile | sixteen times `ff`, then `0f` | [scratch check, 2026-12-12] |

A run fills pixels in reading order; when it reaches the end of a row it
goes on at the left of the next row. [RFC 6143, section 7.7.5]

**Plain run-length (128).** Repeat until `w * h` pixels are filled: one
CPIXEL, then a run length. [RFC 6143, section 7.7.5]

**Palette run-length (130 to 255).** After the palette, repeat until `w * h`
pixels are filled: one byte. Its low 7 bits are a palette index. If its top
bit is clear, that is one pixel. If its top bit is set, a run length follows
and that many pixels get the colour. [RFC 6143, section 7.7.5]

**A palette lasts for one tile.** Nothing is remembered from tile to tile:
that is what forbidding 127 and 129 means. [RFC 6143, section 7.7.6]

**Limits for one tile.**

- An unused or forbidden subencoding is a protocol error.
- A packed index, or the index of a palette run, at or beyond the palette's
  size is a protocol error. (With a palette of 3 a 2-bit field can say 3;
  with a palette of 5 a 4-bit field can say up to 15.) Check every index.
- A run that would fill more pixels than the tile has left is a protocol
  error. It must never be cut short silently: a run that is too long means
  the stream is out of step.
- While adding up a run length, stop with an error as soon as the sum
  exceeds the pixels left in the tile. A run length can then never take more
  than 17 bytes, and a stream of `ff` bytes cannot keep the decoder busy.
- Padding bits at the end of a packed row are ignored.
- A run of one pixel may be written in the long form: in a palette
  run-length tile, an index byte with its top bit set followed by the length
  byte `00`. The RFC describes the short form for a run of one and the long
  form for longer runs, and does not forbid the long form for one. An encoder
  has no reason to send it; our decoder reads it like any other run.
- The most bytes one valid tile can take is the larger of two figures. Write
  `p` for `w * h` and `c` for the bytes of a CPIXEL. The first is
  `1 + p * (c + 1)`: a plain run-length tile whose every run is one pixel
  long. The second is `1 + 127 * c + 2 * p`: a palette run-length tile with
  the largest palette, 127 colours, and every pixel written as a run of one
  in the long form. For a whole 64 by 64 tile that makes 8,320, 12,289,
  16,385 and 20,481 bytes for CPIXELs of 1, 2, 3 and 4 bytes; the second
  figure is the larger one only at 1 byte. For a tile of fewer than 64 pixels
  the second figure is the larger one at every CPIXEL size, because the
  palette alone outweighs the pixels. A decoder can therefore work with a
  small fixed buffer, and it sizes that buffer, and any test for "more bytes
  than a tile can have", from the larger figure.

[our choice for what counts as an error: both sources are silent on every
one of these. RFC 6143, section 7.7.5, for the two forms of a run. The size
bound is inferred from the layouts and was checked by exhaustion over every
tile size and every kind of tile: scratch check, 2026-12-13]

**Worked examples, one tile each, in our 32-bit format** (a CPIXEL is blue,
green, red). These are the tile's bytes after decompression.

```
raw, 2 by 2 (13 bytes)
00  00 00 ff  00 ff 00  ff 00 00  ff ff ff
    row 0  R G
    row 1  B W

solid, 3 by 2 (4 bytes)
01  80 80 80
    every pixel is mid grey (80 80 80)

packed palette of 2, 1 bit per pixel, 4 by 5 (12 bytes)
02  00 00 00  00 00 ff  a0 50 f0 00 80
    palette: 0 black, 1 red. One byte per row, 4 bits of padding each.
    row 0  R K R K      a0 = 1010 ....
    row 1  K R K R      50 = 0101 ....
    row 2  R R R R      f0 = 1111 ....
    row 3  K K K K      00 = 0000 ....
    row 4  R K K K      80 = 1000 ....

packed palette of 3, 2 bits per pixel, 5 by 2 (14 bytes)
03  ff ff ff  00 00 ff  ff 00 00  19 00  aa 40
    palette: 0 white, 1 red, 2 blue. Two bytes per row, 6 bits of padding.
    row 0  W R B R W    19 00 = 00 01 10 01  00 ......
    row 1  B B B B R    aa 40 = 10 10 10 10  01 ......

packed palette of 5, 4 bits per pixel, 3 by 2 (20 bytes)
05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  40 30  12 40
    palette: 0 white, 1 black, 2 red, 3 green, 4 blue. Two bytes per row.
    row 0  B W G        40 30 = 4 0 3 (and 4 bits of padding)
    row 1  K R B        12 40 = 1 2 4 (and 4 bits of padding)

plain run-length, 64 by 5 (10 bytes)
80  ff ff ff  ff 2c  ff 00 00  13
    white for 1 + 255 + 44 = 300 pixels, then blue for 1 + 19 = 20 pixels.
    rows 0 to 3 are white; row 4 is 44 white pixels and 20 blue ones.
    The first run crosses four row ends.

palette run-length with a palette of 3, 6 by 3 (16 bytes)
83  ff ff ff  00 00 00  00 ff 00  80 06  01  82 08  01
    palette: 0 white, 1 black, 2 green.
    80 06: index 0, run of 7.   01: index 1, one pixel.
    82 08: index 2, run of 9.   01: index 1, one pixel.
    row 0  W W W W W W
    row 1  W K G G G G
    row 2  G G G G G K
```

[scratch check, 2026-12-12]

The raw tile in the other formats: 16 bits, `00  00 f8  e0 07  1f 00  ff ff`;
8 bits, `00  e0 1c 03 ff`; 32 bits big-endian with shifts 16, 8, 0,
`00  ff 00 00  00 ff 00  00 00 ff  ff ff ff`.
[scratch check, 2026-12-12]

Tiles a decoder must refuse (32-bit format):

| Tile size | Bytes | What is wrong | Source |
|---|---|---|---|
| 2 by 2 | `11 00 00 00` | subencoding 17 | [scratch check, 2026-12-12] |
| 2 by 2 | `7f 00 00 00` | subencoding 127 | [scratch check, 2026-12-12] |
| 2 by 2 | `81 00 00 00` | subencoding 129 | [scratch check, 2026-12-12] |
| 5 by 1 | `03  ff ff ff  00 00 ff  ff 00 00  1b 00` | the fourth pixel's index is 3, palette of 3 | [scratch check, 2026-12-12] |
| 3 by 1 | `05  ff ff ff  00 00 00  00 00 ff  00 ff 00  ff 00 00  45 00` | the second pixel's index is 5, palette of 5 | [scratch check, 2026-12-12] |
| 6 by 3 | `83  ff ff ff  00 00 00  00 ff 00  83 11` | run with index 3, palette of 3 | [scratch check, 2026-12-12] |
| 4 by 2 | `80  ff ff ff  08` | a run of 9 in a tile of 8 pixels | [scratch check, 2026-12-12] |
| 6 by 3 | `83  ff ff ff  00 00 00  00 ff 00  80 12` | a run of 19 in a tile of 18 pixels | [scratch check, 2026-12-12] |
| 4 by 2 | `80  ff ff ff` and then `ff` for ever | a run length that never ends | [scratch check, 2026-12-12] |
| 2 by 2 | `03  ff ff ff  00 00` and the data ends | the data stops inside the palette | [scratch check, 2026-12-12] |
| 4 by 5 | `02  00 00 00  00 00 ff  a0 50 f0` and the data ends | the data stops inside the packed rows | [scratch check, 2026-12-12] |

Seen from TigerVNC, and decoded to the same pixels as Raw: subencodings 0,
1, every one from 2 to 16, and many between 145 and 250 (palette run-length
with 17 to 122 colours). Not seen: 128 (plain run-length) and 130 to 144
(palette run-length with 16 colours or fewer, where TigerVNC packs instead).
Those two kinds rest on the specifications and on our own vectors alone.
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 7.7 ZRLE (16)

**On the wire.**

| Bytes | Type | Field | Source |
|---|---|---|---|
| 4 | U32 | length, n | [RFC 6143, section 7.7.6] |
| n | bytes | compressed data | [RFC 6143, section 7.7.6] |

The compressed data is zlib data (RFC 1950 around RFC 1951). Decompressed,
it is the rectangle's tiles one after another, each as section 7.6 describes.
[RFC 6143, section 7.7.6; community RFB specification, "ZRLE Encoding"]

**Tiles.** 64 by 64 pixels, laid out like Hextile's: from the rectangle's
top-left corner, rows of tiles from the top, tiles in a row from the left,
with a narrower last column and a shorter last row when the size is not a
multiple of 64. [RFC 6143, section 7.7.6]

**One zlib stream for the whole connection.** This is the fact not to get
wrong. There is one decompressor per connection. Every ZRLE rectangle's bytes
are the next piece of the same stream: the decompressor keeps its state, and
its window of earlier data, from one rectangle to the next and from one
update to the next. It is created when the connection starts and never reset.
ZRLE rectangles must therefore be decompressed strictly in the order they
arrive. [RFC 6143, section 7.7.6; community RFB specification, "ZRLE
Encoding"]

What that looks like in bytes: only the first ZRLE rectangle of a connection
starts with the 2-byte zlib header (`78 9c` from TigerVNC). Every later
rectangle starts in the middle of the stream, with bytes that mean nothing on
their own. A decoder that made a new decompressor for each rectangle would
fail on the second one. Seen across 11,027 rectangles in 202 updates on one
connection, whose final picture was identical to a fresh Raw fetch.
[own observation, 2026-12-12, TigerVNC 1.13.1]

A Mac keeps one stream too. In our sessions of Apple's protocol every ZRLE
rectangle of a session, those of a picture that moved among them,
decompressed in one zlib stream that the session's first ZRLE rectangle
began. That was inside encrypted sessions, on one Mac. [ard.md, sections
12.4 and 33.9]

**Where a rectangle's data ends.** When a ZRLE rectangle is complete the
server flushes its compressor, so that the compressed data stops on a whole
byte; inside a rectangle, between tiles, it is free not to flush. What that buys the client (our reading): the n bytes are enough to
decompress all of the rectangle's tiles without waiting for the next
rectangle. A client may decode the tiles as the data arrives, but must not
expect a tile to begin on a byte boundary of the compressed data: only the
decompressed bytes have tile structure. The community specification does not
mention the flush. [RFC 6143, section 7.7.6; inferred for what the flush
buys]

Every ZRLE rectangle whose end we looked at (all 10,615 of one connection,
all 1755 of another, and the 43 of a single update) ended with the four
bytes `00 00 ff ff`, the empty stored block a zlib sync flush leaves. In
every run, no compressed byte was left unread and no decompressed byte was
left over after the last tile.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**State between rectangles.** The zlib stream, and nothing else. No palette,
no colour.

**Decoding with the system's zlib.** `inflateInit` once per connection;
`inflate` for each piece of input; `inflateEnd` when the connection ends.
`inflate` returns `Z_OK` when it made progress, `Z_BUF_ERROR` when it could
not for lack of input or output room (not an error: give it more),
`Z_STREAM_END` when the compressed stream has ended, and `Z_NEED_DICT` or
`Z_DATA_ERROR` for a preset dictionary or damaged data. `inflateInit` is a
C macro, which Swift cannot call: call the function behind it,
`inflateInit_`, with `ZLIB_VERSION` and the size of `z_stream`. The second
argument of `inflate` is `Z_SYNC_FLUSH`, which asks it to put out as much as
the room it was given allows; every scratch decoder of ours that reproduced
the observations of section 18 passed that value.
[Apple SDK header, zlib.h, lines 174 to 176, 406, 438 to 440, 508 to 520,
1808 to 1809 and 1837 to 1838 of the iOS 27.2 SDK (zlib 1.2.12); scratch
check, 2026-12-12, for the call from Swift and for the flush value]

The steps for one rectangle:

1. Read n. Check it against the limit below.
2. For each tile in order, decode it from decompressed bytes. Whenever more
   decompressed bytes are needed and the decompressor has used up its input,
   read the next piece of the n bytes from the connection (a bounded piece,
   never all n at once) and hand it over.
3. After the last tile, read whatever is left of the n bytes and hand that to
   the decompressor too. It must produce no further byte.

Step 3 is not optional. The flush marker at the end of the rectangle is
often still unread when the last tile is complete. If those bytes were left
on the connection they would be taken for the next rectangle's header; if
they were read but not given to the decompressor, the stream would be broken
for the next rectangle. Exactly n bytes come off the connection and exactly n
bytes go into the decompressor, whatever happens.
[inferred from the layout and from RFC 6143, section 7.7.6]

**Limits.**

| What can go wrong | What the decoder does | Source |
|---|---|---|
| The rectangle leaves the framebuffer | protocol error, before n is read (rule 1 of section 7.1) | [our choice] |
| n is absurd | protocol error if n is more than `2 * (tiles + width * height * (bytes per CPIXEL + 1)) + 1024`. This is a limit of ours and not a property of the format. It is never below the most the rectangle's tiles can decompress to by section 7.6: for a tile of 64 pixels or more, twice the first figure given there is at least the second, at most one tile of a rectangle has fewer pixels, and the 1,024 covers that one (the smallest margin, 525 bytes, is at a rectangle of one pixel with 4-byte CPIXELs). Never allocate n bytes | [our choice; scratch check, 2026-12-13, by exhaustion over rectangles up to 400 by 400] |
| The n bytes run out before the last tile is complete (the stream "ends early" for this rectangle) | protocol error | [our choice] |
| The decompressor reports `Z_STREAM_END` | protocol error: the one stream of the connection has ended, and nothing after it can be decompressed. (Starting a new stream at that point would be a guess about a server that breaks the rule of one stream.) | [our choice; both sources are silent] |
| `Z_DATA_ERROR`, `Z_NEED_DICT`, a memory error | protocol error | [our choice] |
| Decompressed bytes are left over after the last tile, or step 3 produces any (the data "never ends") | protocol error. Output is produced only into a fixed buffer, so a stream built to expand without end costs time bounded by n and no memory | [our choice] |
| A tile breaks a rule of section 7.6 | protocol error | [our choice] |
| Width or height is zero | no tiles; n and the n bytes are still read and still go through the decompressor | [inferred] |

**Worked example: two rectangles on one connection.** The compressed data is
written by hand with stored (uncompressed) deflate blocks, so every byte can
be checked by eye. A stored block is `00`, its length as two bytes least
significant first, the same two bytes inverted, and the data.

Update A, 54 bytes, the first ZRLE rectangle of the connection: x 0, y 0, 68
wide, 5 high, so two tiles, 64 by 5 and 4 by 5.

```
00 00 00 01                               FramebufferUpdate, 1 rectangle
00 00 00 00 00 44 00 05 00 00 00 10       x 0, y 0, 68 by 5, ZRLE
00 00 00 22                               34 bytes of compressed data
78 01                                     zlib header: once per connection
00 16 00 e9 ff                            stored block of 22 bytes
80 ff ff ff ff 2c ff 00 00 13             tile 1: the plain run-length tile of section 7.6
02 00 00 00 00 00 ff a0 50 f0 00 80       tile 2: the palette-of-2 tile of section 7.6
00 00 00 ff ff                            empty stored block: the flush
```

Result (rows 0 to 4, columns 0 to 67; W white, B blue, R red, K black):

```
rows 0 to 3   64 W, then tile 2's row: RKRK, KRKR, RRRR, KKKK
row 4         44 W, 20 B, then RKKK
```

Update B, 46 bytes, the second ZRLE rectangle: x 10, y 8, 6 wide, 3 high,
one tile.

```
00 00 00 01
00 0a 00 08 00 06 00 03 00 00 00 10       x 10, y 8, 6 by 3, ZRLE
00 00 00 1a                               26 bytes of compressed data
00 10 00 ef ff                            stored block of 16 bytes: no zlib header
83 ff ff ff 00 00 00 00 ff 00 80 06 01 82 08 01
                                          the palette run-length tile of section 7.6
00 00 00 ff ff                            the flush
```

Result at rows 8 to 10, columns 10 to 15: `WWWWWW`, `WKGGGG`, `GGGGGK`.

What the pair proves when used as a test:

| Input | Expected | Source |
|---|---|---|
| A, then B, through one decompressor | the pixels above | [scratch check, 2026-12-12] |
| B alone, through a new decompressor | refused: `00 10` is not a zlib header, `inflate` returns `Z_DATA_ERROR` | [scratch check, 2026-12-12] |
| A with its compressed data cut 9 bytes short and its length field changed to match | refused: the data ends inside tile 2 | [scratch check, 2026-12-12] |
| A with one more stored block, `00 04 00 fb ff 01 80 80 80`, before the flush | refused: 4 decompressed bytes are left after the last tile | [scratch check, 2026-12-12] |
| `78 01 01 04 00 fb ff 01 80 80 80 03 08 01 82` (one stored block marked final, then its checksum), then any further ZRLE data | the first inflates to 4 bytes and returns `Z_STREAM_END`; the stream is over, and the further data yields nothing | [scratch check, 2026-12-12] |

The same two tile sequences, compressed for real by the system zlib (level
6, a sync flush after each rectangle), to show what a server's bytes look
like. Any correct decompressor gives the same pixels as above:

```
A (27 bytes)  78 9c 6a f8 0f 04 3a ff 19 18 84 99 18 40 e0 ff 82 80 0f 0c 0d
              00 00 00 00 ff ff
B (18 bytes)  6a 06 0a 82 79 0c 0d 6c 8c 4d 1c 8c 00 00 00 00 ff ff
```

[scratch check, 2026-12-12]

**A call that writes and fails at once.** `inflate` is handed an address and
a count for its input, and the same for the room it may write into. The
header counts a call in which either address is null as an inconsistent
stream, `Z_STREAM_ERROR`. Our decoder therefore always offers at least one
byte of room, and when it has no input it still passes a valid address, with
a count of zero.
[Apple SDK header, zlib.h, lines 508 to 522 of the iOS 27.2 SDK (zlib
1.2.12); our choice]

One call can both write bytes and report damage: what it decompressed before
it met the damage is in the room, and the value it returns is
`Z_DATA_ERROR`. Given the 23 bytes below all at once, with room to spare,
`inflate` wrote the 8 bytes of the stored block and returned `Z_DATA_ERROR`
in that same call, having read 21 of the 23. Given the same bytes one at a
time, it wrote the same 8 bytes over eight calls that each returned `Z_OK`,
and returned `Z_DATA_ERROR` when it was given the twenty-first byte, the
`07`. Given all of them with 3 bytes of room at a time, it wrote 3, 3 and 2
bytes in three calls and reported the damage with the third. A further call
after the damage, with no input, returned `Z_DATA_ERROR` again and wrote
nothing.
[scratch check, 2026-12-13, the zlib 1.2.12 of macOS 27.2]

What our decoder makes of that: it looks at what a call wrote before it
looks at what the call returned. A rectangle's decompressed bytes go to the
tile reader, to the last one, before damage or the end of the stream is
reported. Which failure a bad rectangle ends in then depends on its bytes
alone, and never on the pieces in which the connection happened to deliver
them: of a tile that breaks a rule of section 7.6 and damage that comes
after it in the stream, it is the tile that is reported. After the first
error of a stream the decoder asks zlib for nothing more. It keeps the error
itself and reports it for whatever comes later, and does not rely on zlib to
repeat it.
[our choice]

```
78 01                     zlib header
00 08 00 f7 ff            stored block of 8 bytes
01 80 80 80               tile 1: solid, mid grey
11 00 00 00               tile 2: subencoding 17
00 00 00 ff ff            the flush
07 ff ff                  no block begins like this: damage
```

Taken as the compressed data of the first ZRLE rectangle of a connection,
128 wide and 1 high in the 32-bit format, so two tiles of 64 by 1, these 23
bytes must be refused for the subencoding of tile 2, with tile 1 drawn,
however they are cut. Without tile 2, as the 19 bytes
`78 01  00 04 00 fb ff  01 80 80 80  00 00 00 ff ff  07 ff ff`, the same
rectangle must be refused for damaged data: tile 2 never arrives.
[scratch check, 2026-12-13]

### 7.8 TRLE (15), RRE and CoRRE

TRLE is the same tile format without zlib and with tiles of 16 by 16. It
also allows two subencodings ZRLE forbids: 127 (packed palette, reusing the
palette of the last tile that had one) and 129 (palette run-length, reusing
it likewise). Only the RFC defines it; the community specification lists the
number without a description. We do not announce it. If it is ever wanted,
the tile decoder of section 7.6 is the whole of it apart from the tile size
and those two values.
[RFC 6143, sections 7.7.5 and 7.7.6; community RFB specification,
"Encodings"]

RRE (2) and CoRRE (4) are out of scope: not announced, no decoder.

### 7.9 The zlib picture (6)

**Standing.** RFC 6143 registers the number 6 as "zlib", a historic
assignment, and does not describe it. The community specification describes
it in a section of its own. PlusRFB does not announce it (section 16.1), so a
server that keeps to the RFC never sends it to PlusRFB (section 2.4).
[RFC 6143, sections 7.5.2 and 8.4; community RFB specification, "zlib
Encoding"; our choice]

**On the wire.**

| Bytes | Type | Field | Source |
|---|---|---|---|
| 4 | U32 | length, n | [community RFB specification, "zlib Encoding"] |
| n | bytes | compressed data | [community RFB specification, "zlib Encoding"] |

Decompressed, the data is the rectangle as Raw sends it (section 7.2):
`width * height` PIXELs in the format in force, row by row from the top, each
row from the left. So its size is known from the header: `width * height *
bytesPerPixel` bytes, 4 a pixel in our 32-bit format. [community RFB
specification, "zlib Encoding"; RFC 6143, section 7.7.1; inferred for the
size]

**One zlib stream for the whole connection.** As for ZRLE (section 7.7):
one decompressor for the connection, created when it starts and never reset;
zlib pictures are decompressed strictly in the order they arrive, and only
the first one of a connection begins with the zlib header. [community RFB
specification, "zlib Encoding"; inferred for the header] Neither
specification says whether this stream and ZRLE's are one and the same. Each
describes the stream of its own encoding, so a client keeps one decompressor
for each encoding. [both sources are silent; inferred; our choice]

What one Mac did: with 6 first in the list, it sent a whole screen of 2880 by
1800 as one zlib picture, and in a later session the changes of a moving
picture as zlib pictures, 193 updates in 20 seconds, all of them decompressed
in one zlib stream that the session's first zlib picture began. Those
sessions listed no ZRLE, so whether a Mac would share one stream between the
two encodings was not seen, and the pixels in them were not decoded. It was
inside encrypted sessions of Apple's protocol. [ard.md, sections 12.3, 12.4
and 33.8]

**Where a rectangle's data ends.** The community specification says nothing
about a flush. A client that reads the n bytes and nothing more needs all of
the rectangle's pixels to come out of them, so it relies on the server
flushing its compressor at the end of each rectangle, as the RFC asks for
ZRLE. [community RFB specification, "zlib Encoding", for its silence; RFC
6143, section 7.7.6; inferred] Whether a Mac does so for the zlib picture was
not checked. Its zlib pictures above decompressed without an error, but what
came out of each was not compared with its rectangle's size, and a Mac that
flushed only now and then would have given the same result. Should a Mac not
flush, the decoder of this section ends its session where the n bytes run
out before the last pixel (the limits below). A session that decodes the
Mac's zlib pictures settles it (ard.md, section 35.2, E11). [ard.md, sections
12.3 and 33.7; inferred; needs our own observation]

**Decoding.** With the system's zlib, called as section 7.7 says, and the
connection's own decompressor for this encoding. The steps for one
rectangle:

1. Read n. Check it against the limit below.
2. Read the n bytes from the connection in bounded pieces, never all n at
   once, hand each piece to the decompressor, and give what comes out to the
   path that writes Raw's pixels into the surface row by row (section 7.2):
   never one buffer the size of the rectangle.
3. Exactly n bytes come off the connection and go into the decompressor, and
   exactly `width * height * bytesPerPixel` bytes come out of it: not one
   fewer, and not one more (section 19, row 13).

[our choice; inferred from the layout, as in section 7.7]

**Limits.**

| What can go wrong | What the decoder does | Source |
|---|---|---|
| The rectangle leaves the framebuffer | protocol error, before n is read (rule 1 of section 7.1) | [our choice] |
| n is absurd | protocol error if n is more than `8 * width * height + 1024`. This is a limit of ours, the one PlusARD sets for the encoding. At 4 bytes a pixel it is twice the decompressed size, at 2 and 1 bytes four and eight times, which leaves room for data that does not compress at all and is sent in stored blocks, 5 bytes in front of every 65,535 at most (section 7.7 shows the form). Never allocate n bytes | [our choice; ard.md, section 32, row 24; inferred for the room] |
| The n bytes run out before the last pixel (an n of 0 among them, unless the rectangle has no pixels) | protocol error | [our choice] |
| The decompressor reports `Z_STREAM_END` | protocol error: the one stream of the connection has ended. As for ZRLE, starting a new stream would be a guess about a server that breaks the rule of one stream | [our choice; both sources are silent] |
| `Z_DATA_ERROR`, `Z_NEED_DICT`, a memory error | protocol error | [our choice] |
| Decompressed bytes are left over after the last pixel, or come from what is left of the n bytes after it | protocol error. Output goes only into the room the rectangle has, so a stream built to expand without end costs time bounded by n and no memory | [our choice] |
| Width or height is zero | no pixels; n and the n bytes are still read and still go through the decompressor, which has to give nothing | [inferred] |

**State between rectangles.** The zlib stream, and nothing else.

**Worked example: two rectangles on one connection,** in our 32-bit format,
with the compressed data written by hand in stored deflate blocks, as in
section 7.7.

Update A, 48 bytes, the first zlib picture of the connection: x 0, y 0, 2
wide, 2 high.

```
00 00 00 01                               FramebufferUpdate, 1 rectangle
00 00 00 00 00 02 00 02 00 00 00 06       x 0, y 0, 2 by 2, zlib picture
00 00 00 1c                               28 bytes of compressed data
78 01                                     zlib header: once per connection
00 10 00 ef ff                            stored block of 16 bytes
00 00 ff 00  00 ff 00 00                  red, green
ff 00 00 00  ff ff ff 00                  blue, white
00 00 00 ff ff                            empty stored block: the flush
```

Update B, 42 bytes, the second zlib picture: x 1, y 2, 3 wide, 1 high.

```
00 00 00 01
00 01 00 02 00 03 00 01 00 00 00 06       x 1, y 2, 3 by 1, zlib picture
00 00 00 16                               22 bytes of compressed data
00 0c 00 f3 ff                            stored block of 12 bytes: no zlib header
00 00 00 00  80 80 80 00  ff ff ff 00     black, mid grey, white
00 00 00 ff ff                            the flush
```

Result in a 4 by 3 framebuffer (`.` is untouched, R red, G green, B blue, W
white, K black, M mid grey):

```
row 0  RG..
row 1  BW..
row 2  .KMW
```

What the pair proves when used as a test:

| Input | Expected | Source |
|---|---|---|
| A, then B, through one decompressor | the pixels above | [scratch check, 2026-12-16] |
| B alone, through a new decompressor | refused: `00 0c` is not a zlib header, `inflate` returns `Z_DATA_ERROR` | [scratch check, 2026-12-16] |
| A with a stored block of 12 bytes, `00 0c 00 f3 ff`, holding the first three pixels, and its length field changed to match, 24 | refused: the data ends after three of the four pixels | [scratch check, 2026-12-16] |
| A with a stored block of 20 bytes, `00 14 00 eb ff`, holding the four pixels and `00 00 00 00` after them, and its length field changed to match, 32 | refused: 4 decompressed bytes are left after the last pixel | [scratch check, 2026-12-16] |
| A with the 27 bytes `78 01  01 10 00 ef ff`, the four pixels, `29 e6 05 fb` as its compressed data (its one stored block marked final, then its checksum) and its length field changed to match | the four pixels come, and `inflate` returns `Z_STREAM_END`: refused, the stream of the connection is over | [scratch check, 2026-12-16] |

The same two rectangles' pixels, compressed for real by the system zlib
(level 6, a sync flush after each rectangle), with their length fields
`00 00 00 13` and `00 00 00 0c`. Any correct decompressor gives the same
pixels as above:

```
A (19 bytes)  78 9c 62 60 f8 cf 00 45 0c ff ff ff 67 00 00 00 00 ff ff
B (12 bytes)  02 81 86 86 06 30 1b 00 00 00 ff ff
```

[scratch check, 2026-12-16, the zlib 1.2.12 of macOS 27.2.1]

These vectors are not confirmed against any server: no plain RFB server has
been asked for the zlib picture, and the pixels of the Mac's were not
decoded. [inferred, from section 18 and ard.md, section 12.2]

## 8. Pseudo-encodings

A rectangle whose encoding number is a pseudo-encoding carries no pixels of
the framebuffer. Its header fields and its data mean whatever that
pseudo-encoding defines. A server uses one only if the client listed its
number in SetEncodings. [RFC 6143, sections 6, 7.5.2, 7.6.1 and 7.8]

| Number | As S32 on the wire | Name | Source |
|---|---|---|---|
| -239 | `ff ff ff 11` | Cursor | [RFC 6143, section 7.8.1] |
| -223 | `ff ff ff 21` | DesktopSize | [RFC 6143, section 7.8.2] |
| -224 | `ff ff ff 20` | LastRect | [community RFB specification, "Encodings" and "LastRect Pseudo-encoding"] |

Rule 1 of section 7.1 (inside the framebuffer) does not apply to these: the
header's four numbers are not a place on the screen.

A fourth number, -232 (`ff ff ff 18` on the wire), is named "pointer
position" by the community specification and is not in this table: no source
we may rely on gives its layout, so the client does not list it (section
8.5).

### 8.1 Cursor (-239)

By listing it the client promises to draw the pointer itself. The server
then sends the pointer's shape when it changes, as a rectangle of an update.
[RFC 6143, section 7.8.1]

| Header field | Meaning here | Source |
|---|---|---|
| x, y | the hotspot: the point of the image that sits on the pointer's position | [RFC 6143, section 7.8.1] |
| width, height | the size of the image in pixels | [RFC 6143, section 7.8.1] |

The data:

| Bytes | Content | Source |
|---|---|---|
| `width * height * bytesPerPixel` | the image, as PIXELs of the format in force, row by row | [RFC 6143, section 7.8.1] |
| `((width + 7) / 8, rounded down) * height` | the mask: one bit per pixel, row by row, every row padded to a whole byte, the leftmost pixel in the most significant bit. A set bit marks a pixel that belongs to the cursor. The specifications say only that; reading a clear bit as see-through is ours | [RFC 6143, section 7.8.1; inferred for the clear bit] |

The community specification's text is the same, and its table of Tight
capabilities calls this pseudo-encoding "rich cursor". The image is whole
PIXELs also when the update's other rectangles are Tight: the TPIXEL of
section 9.5 is not used here.
[community RFB specification, "Cursor Pseudo-encoding" and "ServerInit"]

Verified with a real shape: a 9 by 16 text cursor arrived with hotspot 4, 8,
576 bytes of image (9 times 16 times 4) and 32 bytes of mask (2 per row). The
first row's mask was `f7 80`, which is pixels 0 to 3 and 5 to 8 set and pixel
4 clear, and the whole mask drew the expected I-beam.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**A cursor of no size.** When width or height is zero there is no data at
all, and the meaning is "no shape". TigerVNC sent exactly that (0 by 0,
hotspot 0, 0) as the very first rectangle of its first update. Report it as
the empty shape (nil in `backend(_:didUpdateCursorShape:hotspot:)`). Neither
specification mentions the case for this pseudo-encoding; the community
specification states it only for the X Cursor pseudo-encoding (-240), where
a zero width or height means the rectangle has no data.
[own observation, 2026-12-12, TigerVNC 1.13.1;
`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 128 to 130; community
RFB specification, "X Cursor Pseudo-encoding"]

**Once the client lists Cursor, the pointer is no longer in the picture.**
Without Cursor in the list, TigerVNC drew the pointer into the framebuffer
pixels. A Mac's server is reported never to draw it, whatever the list says:
the first app's notes on its patches say so, from a session of its own
against a Mac.
[own observation, 2026-12-12, TigerVNC 1.13.1, for the first sentence; field
note of the first app, 2026-07-24, in the vendored copy's manifest, for the
second: not repeated by us; needs our own observation]

Inside Apple's encrypted sessions, after Apple's own login, one Mac did send
this shape: 28 by 40 pixels, in the layout above, 4 bytes a pixel and a mask,
and smaller at a smaller picture. It came once Apple's message for automatic
updates had been sent, and not in about 14 seconds of a session without that
message. Whether that Mac draws the pointer into the picture was not seen
there, because nobody looked at a picture. In PlusRFB's plain RFB sessions
with the same Mac, which listed Cursor, whether a shape came was not written
down (section 18.8). [ard.md, sections 13.4 and 33.8; section 18.8]

**To build the image.** For each pixel: convert the PIXEL to colour as for
the framebuffer; opacity is full where the mask bit is set and none where it
is clear. The mask is 1 bit, so edges are hard. [inferred]

**Limits.**

- A cursor larger than 1024 by 1024 (section 19) is a protocol
  error, checked before anything is read: the header alone could otherwise
  ask for gigabytes. [our choice]
- The hotspot is clamped into the image. [our choice; both sources silent]
- The colour of pixels whose mask bit is clear is not to be used.
  [inferred]
- The shape stays until the next Cursor rectangle. [inferred]

**Worked example.** A 3 by 2 cursor with hotspot 1, 0, in the 32-bit format:
the rectangle (header, 24 bytes of image, 2 bytes of mask) is

```
00 01 00 00 00 03 00 02 ff ff ff 11       hotspot 1,0; 3 by 2; Cursor
00 00 00 00  ff ff ff 00  00 00 00 00     row 0: black, white, black
ff ff ff 00  00 00 00 00  ff ff ff 00     row 1: white, black, white
a0 40                                     mask: 101, 010
```

Result (`.` is see-through): row 0 `K . K`, row 1 `. K .`. The two white
pixels of row 1 and the white pixel of row 0 are masked out.
[scratch check, 2026-12-12]

The community specification also defines an X Cursor (-240) and a Cursor
With Alpha (-314). We announce neither.
[community RFB specification, "X Cursor Pseudo-encoding" and "Cursor With
Alpha Pseudo-encoding"]

### 8.2 DesktopSize (-223)

By listing it the client promises to cope with a framebuffer that changes
size. The server announces a change with a rectangle that has no data:
[RFC 6143, section 7.8.2]

| Header field | Meaning here | Source |
|---|---|---|
| x, y | ignored | [RFC 6143, section 7.8.2] |
| width, height | the new size of the framebuffer | [RFC 6143, section 7.8.2] |

Example, a change to 1024 by 768, alone in its update:
`00 00 00 01  00 00 00 00 04 00 03 00 ff ff ff 21`. [section layout]

The two documents describe the surroundings differently.

- The RFC: it is the last rectangle of its update; afterwards the server
  assumes the client has lost the old picture and normally sends everything
  again; the client should keep the top-left part that the old and new sizes
  share. [RFC 6143, section 7.8.2]
- The community specification: servers have behaved in two ways (the
  rectangle alone in an update with the client discarding its picture, or
  together with pixel rectangles with the client expected to keep it). A
  client should assume the server expects the picture to be kept, and can
  satisfy that either by keeping it or by making its next request not
  incremental. The update that carries the rectangle may leave the picture
  temporarily undefined. Servers are asked to put the rectangle last, for old
  clients. [community RFB specification, "DesktopSize Pseudo-encoding"]
- The community specification's rules for the server, which tell a client
  what to expect from a server that follows them: the update that carries
  the rectangle should hold no rectangle that changes pixels; after it the
  server should assume the client threw its picture away, should use no
  encoding that relies on the old picture (so no CopyRect from it), and
  should treat the whole framebuffer as changed. Its screen model says the
  same in general: any change of framebuffer size makes the old contents
  undefined. [community RFB specification, "DesktopSize Pseudo-encoding" and
  "Screen Model"]

What our client does, which satisfies both:

1. Check the new size against the same limits as at the handshake (section
   3.12). [our choice]
2. Make a new surface of the new size and copy the shared top-left part of
   the old one into it. The rest is black. [RFC 6143, section 7.8.2; our
   choice for black]
3. Use the new size from this rectangle onwards, including for any rectangle
   that still follows in the same update. [our choice; both sources silent]
4. Tell the frame sink about the new surface and the delegate about the new
   size. [`Sources/RemoteCore/RemoteFrame.swift`, lines 20 to 23 and 60 to 61]
5. Make the next request one for the whole new framebuffer, not
   incremental. [community RFB specification, "DesktopSize
   Pseudo-encoding": the client may make "its next request" not
   incremental]

The community specification warns that some clients' reaction to this
rectangle can loop if a server sends it without a real change. Step 5 is
such a reaction; do it only when the size differs from the current one. When
the size in the rectangle equals the current size, nothing at all happens:
no new surface and no request.
[community RFB specification, "DesktopSize Pseudo-encoding"]

A server can send the rectangle many times over, also in one update, which
both specifications advise against. What a change of size costs the client
is therefore bounded as follows. [our choice]

- The request of step 5 leaves when the update that holds the change ends,
  and not before: neither a request a brake was holding back nor the new
  picture coming in the same update sends it sooner. So a run of changes in
  one update asks once, for the last size. Then it obeys the limits of
  section 19, row 32, like every request: it leaves
  at once if they allow, and otherwise with the next request they allow.
  Until it has left, a further change asks for nothing more. When two
  requests are outstanding by our count it waits for the next update header.
  The server that sent the change holds a request then, and by both
  specifications sends everything again in answer to whatever request comes
  next (the list above), so the picture does not wait on it. The price is
  that such a server may send the whole framebuffer twice. A thousand
  changes in one update cost one request, not a thousand. Until 2026-12-17
  the request left at the change itself when the limits allowed; the
  incremental request of the update's header then filled the count. That
  request now waits for the picture (section 13.3), and a run of changes
  could have asked twice.
- From the change on, the client waits for the picture of the new size as
  it waits for the first (section 13.3): it counts the pixels that arrive
  from zero again, also when the old picture was still on its way, and sends
  no incremental request until they cover the new size.
- Changes of size with no pixel rectangle between them (a pointer shape
  does not count, a rectangle of no area does) make one surface, of the last
  size, when the next pixel rectangle begins or the update ends. Of the old
  picture it keeps only the top-left part that every size of the run
  shared, which is what one surface per change would have left; when the
  run ends at the size it began with and every size of it held the whole
  picture, no surface is made. The sink hears of the one surface (step 4).
- The delegate hears the newest size. When the sizes come faster than the
  delegate is told, the ones between are not told.

Example, inside an update (the update's header and the rest of its
rectangles left out): from 64 by 64, the rectangles
`00 00 00 00 00 41 00 40 ff ff ff 21` and
`00 00 00 00 00 40 00 40 ff ff ff 21` repeated 2,000 times, then the first
once more, leave a framebuffer of 65 by 64 made once, the left 64 columns of
the old picture in it, and one request for everything, which leaves when
that update ends: `03 00 00 00 00 00 00 41 00 40`.
[section layout; scratch check, 2026-12-16 and 2026-12-17: section 18.4]

Not seen from a live server yet. The test container's server is started with
resizing turned off. ExtendedDesktopSize (-308) and the client's own request
for a size are in section 11.
[needs our own observation]

### 8.3 LastRect (-224)

By listing it the client says it does not need the true number of rectangles
in an update's header. The server may then start an update before it knows
how many rectangles it will send, put a placeholder in the header (typically
65,535), and end the update with a rectangle whose encoding is LastRect. That
rectangle has no data. [community RFB specification, "LastRect
Pseudo-encoding"]

The specification gives the LastRect rectangle's four header numbers no
meaning; we ignore them, whatever they hold. [inferred; our choice]

The RFC does not define it; the number falls in a range its registry marks
as Tight options. [RFC 6143, section 8.4]

The rule for the reader: with LastRect listed, an update ends at a LastRect
rectangle or when the announced number of rectangles has been read,
whichever comes first. [inferred]

Verified: with -224 in the list, every update from TigerVNC announced 65,535
rectangles and ended with a LastRect after between 12 and 76 real ones.
Without it, the header carried the true number.
[own observation, 2026-12-12, TigerVNC 1.13.1]

An update that held nothing but pseudo-rectangles was seen both ways with
-224 in the list: with its true number, 1 or 2, and no LastRect; and, when it
held the pointer's shape and answered a request (section 5.3), announced as
65,535 and ended by a LastRect after that one rectangle.
[own observation, 2026-12-12 for the first and 2026-12-13 for the second,
TigerVNC 1.13.1]

The placeholder is typically 65,535, not always: the reader's rule must not
test for that value. For the frame sink the update ends at the LastRect
rectangle (section 6.1).
[community RFB specification, "LastRect Pseudo-encoding"; inferred]

Example, an update announced as 65,535 rectangles that holds one Raw pixel:

```
00 00 ff ff                               FramebufferUpdate, "65535" rectangles
00 00 00 00 00 01 00 01 00 00 00 00       x 0, y 0, 1 by 1, Raw
00 00 ff 00                               one red pixel (32-bit format)
00 00 00 00 00 00 00 00 ff ff ff 20       LastRect: the update ends here
```

### 8.4 Where pseudo-rectangles sit in an update

A Cursor rectangle and a DesktopSize rectangle can come in the same update
as pixel rectangles, or in an update of their own. Seen: TigerVNC sent the
Cursor rectangle first in an update, before the pixel rectangles.
[RFC 6143, sections 7.8.1 and 7.8.2; own observation, 2026-12-12, TigerVNC
1.13.1]

### 8.5 Pointer position (-232)

Neither document defines a pointer-position pseudo-encoding of its own. The
community specification only names one, twice, with two different numbers:
its table of Tight capabilities lists "Pointer Position" as -232, with the
signature `POINTPOS`, and its
table of other registered encodings lists "PointerPos" as -225. It describes
the layout of neither. The RFC's registry counts both numbers among the
Tight options. [community RFB specification, "ServerInit" and "Encodings";
RFC 6143, section 8.4]

The shipped client lists -232 and reads it like this: the rectangle's x and
y are the position of the host's pointer in framebuffer pixels, width and
height are not used, and there is no data.
[the vendored copy of RoyalVNCKit, VNCPseudoEncodingType.swift, line 11 and
PointerPosEncoding.swift, lines 20-26: **the first app's own patch to its
copy, not RoyalVNCKit's code**; to be confirmed by our own observation]

**That reading has no source we may rely on.** Both places are marked as
patches the first app made to its vendored copy, and the copy's manifest
lists the file as new and the support for -232 as added by the app. The
patch's comments call -232 an extension of another VNC project, one whose
implementation we may not read. Nothing in the app records where the layout
was learnt: not the patch, not the commit that added it (2026-07-24), not
the manifest's list of patches. So this is not a fact from the one
implementation then covered by the exception, and it is not from either
specification or from a capture of ours. By the package's rule a fact needs
one of those before code relies on it.
[the vendored copy's manifest, its list of source patches, and the first
lines of the two files, read 2026-12-13; the package's `CLAUDE.md`, "Every
protocol fact has a written source"]

What our client does until that changes: it does not list -232, and it does
not list -225. A server uses a pseudo-encoding only if the client listed it
(the opening of section 8), so no rectangle of unknown layout can reach the
reader (section 2.4). `backend(_:didMovePointerTo:)` is then never called by
this client, and the drawn pointer follows the user's own input, which is
all it could do against the one server we have observed, since that server
sent no such rectangle. The number goes into the list of section 16.1 when
one of two things has happened: the project's owner has named where the
layout was learnt and that source is one we may use, with a note of it here;
or a server has been observed to send the rectangle (by a probe that lists
the number and records the bytes that arrive), and those bytes are written
here as our own observation.
[our choice]

Not seen yet: TigerVNC sent no such rectangle when both numbers were listed
by a scratch client and the pointer was moved by a PointerEvent, nor while a
second connection moved the pointer about 200 times. Which servers send it,
and whether they send it for the client's own movements, is unknown to us.
[own observation, 2026-12-12, TigerVNC 1.13.1; needs our own observation]

The first app's commit that added the patch says that a live session against
a Mac's Screen Sharing showed that server never drawing a pointer into the
framebuffer, sending no Cursor shape, and not supporting pointer position.
[field note of the first app, 2026-07-24: not repeated by us; needs our own
observation]

Inside Apple's encrypted sessions, after Apple's own login, one Mac did send
a Cursor shape (section 8.1), and it sent a place inside the framebuffer that
seems to be the pointer's: a rectangle of an encoding of Apple's own, with
no data, counted in the framebuffer's pixels. Neither -232 nor -225 was listed
in those sessions. [ard.md, sections 13.3 and 13.4]

The one pointer-position pseudo-encoding the community specification does
define is VMware's (0x574d5666): x and y are the new position of the
hotspot, and the client is expected to really move its pointer (a client
that cannot should not announce it). Its section describes no data after
the header; that it has none is our reading. It is not in our list.
[community RFB specification, "VMware Cursor Position Pseudo-encoding";
inferred for the absence of data]

## 9. The Tight encoding (7)

### 9.1 Standing

Tight is encoding number 7. A client asks for it by putting 7 in its
SetEncodings list, and a rectangle whose header carries encoding type 7 is
followed by the data this section describes. RFC 6143 does not define the
encoding. Everything here is from the community specification unless a note
says otherwise.
[community RFB specification, "Encodings"; community RFB specification, "Tight Encoding"; RFC 6143, section 8.4.2]

### 9.2 The shape of a Tight rectangle

After the 12-byte rectangle header comes one byte, the compression-control
byte. What follows depends on it.

| Type | What follows the compression-control byte |
|---|---|
| Fill | One TPIXEL (section 9.5). |
| JPEG | A compact length (section 9.8), then that many bytes of JPEG. |
| Basic, without a filter byte | The pixel data of the copy filter (section 9.9). |
| Basic, with a filter byte | One filter byte; for the palette filter, a count byte and the palette; then the filtered pixel data (section 9.9). |

[community RFB specification, "Tight Encoding"]

### 9.3 The compression-control byte

The low four bits are reset bits. Bit 0 stands for zlib stream 0, bit 1 for
stream 1, bit 2 for stream 2, bit 3 for stream 3. Each bit is independent. A
set bit tells the client to reset that stream before it decodes this
rectangle. The client must do so whatever the rectangle's type is, so also
for a fill or a JPEG rectangle, which use no stream themselves.
[community RFB specification, "Tight Encoding"]

The high four bits give the type.

| High four bits (binary) | Meaning |
|---|---|
| `0xxx` (bit 7 clear) | Basic compression. Bits 5 and 4 are the number, 0 to 3, of the zlib stream this rectangle uses. Bit 6 set means a filter byte follows; bit 6 clear means no filter byte, and the filter is copy. |
| `1000` | Fill. |
| `1001` | JPEG. |
| `1010`, `1110` | Basic compression without zlib. A server may use these only when the client listed pseudo-encoding -317. We never list it, so for us they are a protocol error. |
| anything else with bit 7 set | Invalid: a protocol error. |

[community RFB specification, "Tight Encoding"]

Observed control bytes: `0x00` (copy filter, stream 0, no filter byte),
`0x50` (stream 1, filter byte; always a palette of two), `0x60` (stream 2,
filter byte; always a larger palette), `0x80` (fill), `0x90` (JPEG). No other
value appeared in more than 120,000 Tight rectangles, and no reset bit was
ever set.
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 9.4 What a reset is

The specification says a stream "should be reset" and does not say what that
is in terms of zlib. Our reading: the stream's state is thrown away, and the
next compressed data that arrives for that stream starts a new zlib stream
with its own header. With the system zlib this is `inflateReset`, which the
header describes as the same as ending and initialising the stream again.
[inferred; Apple SDK header, zlib.h, lines 968-976 of the macOS 27.2 SDK]

No reset was observed, so this reading is unconfirmed. Vectors Z4 and Z5 in
section 9.14 are built on it.
[needs our own observation]

### 9.5 TPIXEL

Tight sends colours as a type of its own, TPIXEL. It is the ordinary pixel of
the agreed pixel format, with one exception. When all four of these hold:

- the true-colour flag is set,
- the format has 32 bits per pixel,
- its depth is 24,
- red, green and blue are each exactly 8 bits wide (each maximum is 255),

a TPIXEL is 3 bytes: red, then green, then blue. In that case the shifts and
the big-endian flag of the pixel format play no part.
[community RFB specification, "Tight Encoding"]

| Pixel format the client set | TPIXEL | Observed |
|---|---|---|
| 32 bits per pixel, depth 24, maxima 255/255/255, any shifts, either byte order | 3 bytes: red, green, blue | Yes, with shifts 16/8/0 little-endian, 16/8/0 big-endian, 0/8/16 and 24/16/8: identical to Raw in all four. |
| 32 bits per pixel, maxima 255/255/255, but depth 32 | 4 bytes: the whole pixel, in the format's byte order | Yes: with depth 32 the server sent 4-byte TPIXELs. The depth field alone changes the wire format. |
| 32 bits per pixel, other maxima | 4 bytes: the whole pixel | Not observed. (A 10-10-10 format got no update at all from this server.) |
| 16 bits per pixel, any true-colour layout | 2 bytes: the pixel, in the format's byte order | Yes: 5-6-5 little-endian, 5-6-5 big-endian, 5-5-5. |
| 8 bits per pixel, true colour | 1 byte: the pixel | Yes: two 3-3-2 layouts. |
| 8 bits per pixel, colour map | 1 byte: an index into the colour map | Yes. |

[community RFB specification, "Tight Encoding"; own observation, 2026-12-12, TigerVNC 1.13.1 (every "Yes" row: 1,843,200 of 1,843,200 pixels identical to Raw)]

Two rules for our client follow.

1. The decoder works out the TPIXEL size from the pixel format our client
   last sent, with the whole four-part rule. "32 bits per pixel means 3 bytes"
   is wrong, as the depth-32 row shows.
   [inferred from the row above]
2. Our client always sends SetPixelFormat, and its 32-bit format says depth
   24. So the 3-byte case is the one we get, and it does not depend on what
   the server's own format says in ServerInit. The community specification
   notes that some servers report a depth equal to bits per pixel.
   [our choice; community RFB specification, "ServerInit"]

TPIXEL is used for the fill colour, for palette entries and for the data of
the copy and gradient filters. It is not used inside JPEG data, and it is not
used by any other encoding: a Raw rectangle and the pixels of a Cursor
rectangle are whole pixels.
[community RFB specification, "Tight Encoding"; community RFB specification, "Cursor Pseudo-encoding"]

### 9.6 Fill

One TPIXEL follows the control byte. Every pixel of the rectangle takes that
colour. Nothing else follows: no length, no zlib data.
[community RFB specification, "Tight Encoding"]

Observed: fill is the most common type on the test animation, and fill
rectangles were up to 2558 pixels wide on a 2560-pixel framebuffer (see
section 9.12).
[own observation, 2026-12-12, TigerVNC 1.13.1]

### 9.7 JPEG

A compact length follows the control byte, then that many bytes. The bytes
are one JPEG image in the JFIF file format. A server may use this type only
when bits per pixel is 16 or 32 and only when the client listed a JPEG
quality level (section 10.1).
[community RFB specification, "Tight Encoding"]

The specification is silent on all of the following: whether the image's
width and height equal the rectangle's; which colour space and chroma
subsampling are used; whether each image carries its own tables; whether an
image may be progressive; and what a client at 16 bits per pixel does with
the decoded colours.
[community RFB specification, "Tight Encoding"]

Observed on TigerVNC 1.13.1, over about 31,000 JPEG rectangles:

| Question | What was seen |
|---|---|
| Size | The image's width and height equalled the rectangle's in every case. |
| Structure | Every image began with the start-of-image marker, had a JFIF header, and carried its own quantisation and Huffman tables. All were baseline (not progressive) with three components. |
| Chroma subsampling | None (every component 1x1) at quality levels 6, 8 and 9. At level 3, a mix of none and horizontal 2x1. At level 0, a mix of none and 2x2. |
| Widest image | 2048 pixels. |
| At 16 bits per pixel | JPEG rectangles were sent, in both byte orders, when a quality level was listed. |
| At 8 bits per pixel | No JPEG rectangle, with a quality level listed, in true colour or with a colour map. |
| Without a quality level | No JPEG rectangle at any format. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

Rules for our decoder:

1. A JPEG rectangle is decoded to our 32-bit BGRA framebuffer whatever the
   wire pixel format is. The image carries its own colours; the pixel format
   does not enter. This is what makes 16-bit Tight with JPEG work, and it is
   one of the things the vendored kit could not do (section 9.11).
   [our choice; `Sources/RemoteCore/RemoteFrame.swift`, lines 17-18]
2. Read the image's width and height before decoding any pixel, and require
   them to equal the rectangle's. ImageIO gives them without decoding:
   `CGImageSourceCopyPropertiesAtIndex` with `kCGImagePropertyPixelWidth` and
   `kCGImagePropertyPixelHeight`. A mismatch is a protocol error. The decoder
   must never write outside the rectangle.
   [our choice; Apple SDK header, CGImageSource.h and CGImageProperties.h of ImageIO; scratch check, 2026-12-12, macOS 27.2: a JPEG cut off right after the header of its scan, with no pixel data at all, still reported its width and height]
3. A length of zero is a protocol error: no image fits in no bytes.
   [inferred]
4. The decoder has to accept baseline JPEG with no subsampling, with 2x1 and
   with 2x2, since one server already sends all three.
   [own observation, 2026-12-12, TigerVNC 1.13.1]
5. A JPEG rectangle depends on no zlib stream and on no other rectangle, so
   JPEG rectangles may be decoded in parallel, subject to the ordering rule at
   the end of section 9.10.
   [inferred from the layout]
6. After a JPEG that fails to decode, the byte stream is still in step,
   because the length was explicit. Our client ends the connection all the same: a
   rectangle left stale is a wrong picture, and a server that sends one
   undecodable JPEG will send the next.
   [inferred; our choice]
7. An image object from ImageIO is no proof that the data decodes, and
   neither is the status ImageIO reports before the pixels are asked for.
   Measured on macOS 27.2, for a JPEG cut to a third, to a half or to three
   quarters of its bytes, and for one with 64 bytes overwritten in its
   middle: `CGImageSourceCreateImageAtIndex` returned an image of the right
   size, the image gave a full buffer of pixels, and
   `CGImageSourceGetStatusAtIndex` said "complete" for as long as no pixel
   had been decoded. Read again after the decode, by either way of decoding,
   it said -5, unexpected end of data. A JPEG that lacked only its last one
   or two bytes (the end marker), one whose end marker was overwritten, and
   one with bytes after the end marker all decoded in full and stayed
   "complete". So our decoder reads that status after the decode and requires
   "complete"; it does not require the end marker. This was seen on macOS
   only: a unit test with a truncated JPEG pins it on every platform the
   package is tested on.
   [scratch check, 2026-12-13, macOS 27.2; needs our own observation on iOS]
8. ImageIO decodes whatever kind of image the bytes are. Handed a PNG or a
   TIFF where a JPEG belongs, it decoded them and named their types. Our
   decoder therefore requires the data to begin with the bytes `ff d8`, the
   image source's type to be JPEG and its image count to be 1, before it
   asks for the image. (An option that restricts an image source to given
   types exists, but only from iOS 27.)
   [scratch check, 2026-12-12, macOS 27.2; Apple SDK header, CGImageSource.h of ImageIO; our choice]

### 9.8 The compact length

A length takes one byte, two or three.

- First byte: its low 7 bits are bits 0 to 6 of the value. Its top bit says
  whether a second byte follows.
- Second byte: its low 7 bits are bits 7 to 13. Its top bit says whether a
  third byte follows.
- Third byte: all 8 bits are bits 14 to 21. There is no fourth byte.

The largest value is 4,194,303 (22 bits).
[community RFB specification, "Tight Encoding"]

Our own examples:

| Value | Bytes |
|---|---|
| 0 | `00` |
| 127 | `7f` |
| 128 | `80 01` |
| 300 | `ac 02` |
| 16,383 | `ff 7f` |
| 16,384 | `80 80 01` |
| 2,097,151 | `ff ff 7f` |
| 2,097,152 | `80 80 80` |
| 4,194,303 | `ff ff ff` |

[scratch check, 2026-12-12]

A value may be written in more bytes than it needs (`80 00` for 0). The
specification does not forbid it, and our decoder accepts it.
[our choice]

The vendored kit masks the third byte to 7 bits and reports an error when the
third byte's top bit is set, so it cannot read a length of 2,097,152 or more.
That contradicts the specification. We follow the specification. The largest
length observed was 121,084, so the difference has not been seen on the wire.
[the vendored RoyalVNCKit, TightEncoding.swift, lines 322-341: as the vendored kit has it, to be confirmed by our own observation; own observation, 2026-12-12, TigerVNC 1.13.1]

### 9.9 Basic compression and its three filters

If bit 6 of the control byte is set, the next byte is the filter: 0 is copy,
1 is palette, 2 is gradient. Any other value is a protocol error. If bit 6 is
clear there is no filter byte and the filter is copy.
[community RFB specification, "Tight Encoding"]

Each filter defines the bytes that are then compressed. Call their count N.
Below, w and h are the rectangle's width and height and T is the TPIXEL size.

| Filter | Fields before the pixel data | The pixel data, before compression | N |
|---|---|---|---|
| Copy | none | The rectangle's pixels as TPIXELs, row by row, left to right | w * h * T |
| Palette of exactly 2 colours | count byte, then 2 TPIXELs | One bit per pixel; rows padded to whole bytes | ((w + 7) / 8, rounded down) * h |
| Palette of 3 to 256 colours | count byte, then that many TPIXELs | One byte per pixel | w * h |
| Gradient | none | One difference value per pixel, the same size as a TPIXEL | w * h * T |

[community RFB specification, "Tight Encoding"]

How the N bytes travel is the same for all filters (section 9.10): if N is
below 12 they follow as they are; otherwise a compact length and zlib data
follow.
[community RFB specification, "Tight Encoding"]

#### Copy

The data is the pixels themselves, as TPIXELs.
[community RFB specification, "Tight Encoding"]

#### Palette

The count byte holds the number of colours minus one, so 1 means two colours
and 255 means 256. The specification gives the range of the palette as 2 to
256 colours. The palette follows at once, as that many TPIXELs, before the
pixel data.
[community RFB specification, "Tight Encoding"]

The palette itself is not compressed. The specification does not say so in
so many words: it says that the palette is sent before the pixel data and
that the pixel data is what is compressed. On the wire the count byte and the
palette's TPIXELs stood in the clear before the compact length in every
palette rectangle we parsed (section 9.10 has the same point for N).
[inferred from community RFB specification, "Tight Encoding"; confirmed: own
observation, 2026-12-12, TigerVNC 1.13.1]

With exactly two colours each pixel is one bit. The most significant bit of a
byte is the leftmost pixel. Every row starts on a byte boundary, so a row
takes (w + 7) / 8 bytes, rounded down. A 0 bit is the first palette entry and
a 1 bit is the second.
[community RFB specification, "Tight Encoding"; the meaning of 0 and 1 is inferred, and confirmed: own observation, 2026-12-12, TigerVNC 1.13.1]

The unused low bits in the last byte of a row are not mentioned by the
specification. Our decoder ignores them. Vector P1 sets some of them to 1.
[our choice]

With more than two colours each pixel is one byte, an index into the palette.
[community RFB specification, "Tight Encoding"]

Two cases the specification leaves open:

- **A count byte of 0 (one colour).** It is outside the stated range. Read to
  the letter, it is a palette of one entry with one byte per pixel. Our
  decoder reads it that way. A server has no reason to send it, since fill
  exists.
  [our choice; needs our own observation]
- **An index at or above the number of colours.** The lookup table our
  decoder builds always has 256 entries, so no index can read outside it.
  That part is not optional. Beyond that, we treat such an index as a
  protocol error: a correct server cannot produce one, and an out-of-step
  stream should fail loudly. The vendored kit does the same.
  [our choice; the vendored RoyalVNCKit, TightEncoding.swift, lines 536-539: as the vendored kit has it, to be confirmed by our own observation]

Observed: palettes of 2 to 96 colours at 32 and 16 bits per pixel. At 8 bits
per pixel only palettes of 2 (a larger palette would save nothing there).
[own observation, 2026-12-12, TigerVNC 1.13.1]

#### Gradient

The gradient filter replaces each colour component of each pixel by its
difference from a prediction. The prediction for a component is:

    predicted = left + above - above-left, then limited to the range 0 to MAX

where left, above and above-left are that component's true values in the
neighbouring pixels of the same rectangle, and MAX is the largest value the
component can take. A neighbour outside the rectangle counts as zero. The
encoder sends true value minus predicted.
[community RFB specification, "Tight Encoding"]

The specification gives only the encoder's side. The decoder's side is the
inverse:

    true value = (difference + predicted), kept to the component's width

For an 8-bit component that is `(difference + predicted) & 0xff`. The
wrap-around is not stated by the specification. It follows from its remark
that the filter does not change the size of the data: a difference between
-255 and 255 only fits in 8 bits if it is taken modulo 256.
[inferred; community RFB specification, "Tight Encoding"; the vendored RoyalVNCKit, TightEncoding.swift, lines 612-618: as the vendored kit has it, to be confirmed by our own observation]

Consequences of "outside the rectangle counts as zero":

| Pixel | Prediction |
|---|---|
| Top-left pixel | 0 |
| Rest of the first row | the pixel to the left |
| Rest of the first column | the pixel above |
| Every other pixel | left + above - above-left, limited to 0 to MAX |

The neighbours are the values already decoded in this rectangle, never what
the framebuffer holds outside it.
[inferred from community RFB specification, "Tight Encoding"]

The gradient filter may be used only at 16 or 32 bits per pixel. A gradient
rectangle at 8 bits per pixel is a protocol error.
[community RFB specification, "Tight Encoding"]

How the differences are laid out on the wire:

- **3-byte TPIXEL.** Three bytes per pixel: the red, green and blue
  differences, each modulo 256. MAX is 255 for each.
  [inferred; the vendored RoyalVNCKit, TightEncoding.swift, lines 598-618: as the vendored kit has it, to be confirmed by our own observation]
- **16 bits per pixel, and 32 bits per pixel with a 4-byte TPIXEL.** The
  specification allows the filter here and says nothing about the layout. Our
  reading: the three differences are packed like a pixel. Each difference is
  cut to its component's width and put at the component's shift, and the
  value is written in the format's byte order. MAX is the format's red, green
  and blue maximum (31, 63, 31 for 5-6-5).
  [inferred; needs our own observation]

No gradient rectangle was observed: not at compression level 0, 1, 6 or 9,
not with or without JPEG, not at 32, 16 or 8 bits per pixel. The vendored kit
refuses the filter unless the TPIXEL is 3 bytes, so it gives no hint for the
16-bit layout either. The gradient decoder is therefore written from the
specification alone, and its 16-bit form from our inference alone. Section 18
lists this.
[own observation, 2026-12-12, TigerVNC 1.13.1; the vendored RoyalVNCKit, TightEncoding.swift, lines 250-252: as the vendored kit has it, to be confirmed by our own observation]

### 9.10 Compression: the 12-byte rule and the four zlib streams

**The 12-byte rule.** If N, the size of the filtered data before compression,
is less than 12, the N bytes are sent as they are. There is no length field
and zlib is not involved. If N is 12 or more, a compact length L follows,
then L bytes of zlib data that inflate to exactly N bytes.
[community RFB specification, "Tight Encoding"]

N counts only the filtered pixel data. For the palette filter the count byte
and the palette are not part of it. A palette of two over an 8 by 8 rectangle
has N = 8, so its 8 index bytes follow the palette uncompressed.
[inferred from community RFB specification, "Tight Encoding"; confirmed: own observation, 2026-12-12, TigerVNC 1.13.1, about 500 such rectangles , the stream staying in step]

Data sent under the 12-byte rule does not pass through a zlib stream, so it
leaves the stream named in the control byte untouched.
[inferred; consistent with the same observation]

**Four streams.** A connection has four zlib streams, numbered 0 to 3. A
basic rectangle names the one it uses in bits 5 and 4 of its own control
byte. The client must read the number there. It must not assume that a
filter always uses the same stream.
[community RFB specification, "Tight Encoding"]

Observed assignment on TigerVNC 1.13.1: copy on stream 0, a palette of two on
stream 1, a larger palette on stream 2. Stream 3 never appeared.
[own observation, 2026-12-12, TigerVNC 1.13.1]

**Persistent.** A stream lives from the start of the connection until its
reset bit arrives. The compressed data of successive rectangles on one stream
is one continuous zlib stream: only the first block starts with a zlib
header, and a later block may refer back to bytes of earlier ones. So every
block of a stream has to be inflated, in the order received, by the same
inflate state. Vectors Z1 to Z3 show it: the second block is useless without
the first.
[inferred from community RFB specification, "Tight Encoding"; own observation, 2026-12-12, TigerVNC 1.13.1: the first block of each stream began with the bytes `78 9c`, a zlib header, and a decoder that keeps the four states alive reproduced Raw exactly over 41 copy rectangles  in one update]

**Block ends.** Each rectangle's L bytes inflate to exactly N bytes, so the
server must flush its compressor at the end of every rectangle.
[inferred from the layout: the length is given and the client knows N]

**Resets.** The reset bits of a rectangle are applied before that
rectangle's own data is inflated. They are applied in arrival order with
respect to the blocks of the stream they name.
[community RFB specification, "Tight Encoding"]

**A stream that ends.** A server may finish a zlib stream instead of only
flushing it, so that `inflate` reports the end of the stream exactly when
the rectangle's N bytes are out, and then set that stream's reset bit on the
next rectangle that uses it. Nothing in the specification forbids this, and
with a reset a finished stream is as good as a flushed one. Our decoder
accepts it: the end of the stream with exactly N bytes produced and no input
left is a good block, and the stream is marked finished. What is an error is
the end of the stream before N bytes, and any later data for a finished
stream that does not come with its reset bit. (ZRLE is different: it has one
stream and no reset, so there the end of the stream is always an error,
section 7.7.) No stream was seen to end, and no reset was seen.
[our choice; inferred from community RFB specification, "Tight Encoding";
Apple SDK header, zlib.h, lines 508 to 520 of the iOS 27.2 SDK, for what
`inflate` reports; needs our own observation]

**Order.** Different streams are independent of each other. Fill rectangles,
JPEG rectangles and data under the 12-byte rule touch no stream, apart from
reset bits. This is what lets a client keep the four streams in order and still decode
independent JPEG rectangles in parallel.
[inferred]

One limit on parallel work comes from the core protocol, not from Tight. The
rectangles of one update are usually disjoint but need not be, and a CopyRect
rectangle reads pixels that earlier rectangles wrote. So the framebuffer must
end up as if the rectangles had been applied in the order received.
[RFC 6143, section 3; community RFB specification, "Display Protocol"]

**Which library.** The data is in zlib format (it starts with a zlib header),
and the system zlib reads it as section 7.7 describes; a reset is
`inflateReset` (section 9.4). Apple's Compression framework does not fit:
its zlib algorithm is the raw format without the header, it has to be called
again and again to hand over all the bytes of one rectangle, and it gives
the same answer for "needs more input" and for a damaged stream.
[Apple SDK header, zlib.h and compression.h; scratch check, 2026-12-12]

### 9.11 Other pixel formats: what the vendored kit does and what is correct

The vendored kit does not handle Tight at 16 and 8 bits per pixel. What it
does:

| What | Where |
|---|---|
| It takes Tight out of the encoding list unless the format is 32 bits per pixel, depth 24, 8 bits per colour. So at 16 or 8 bits it never asks for Tight. | [the vendored RoyalVNCKit, VNCConnection.swift, lines 186-190; the vendored RoyalVNCKit, TightEncoding.swift, lines 41-48: as the vendored kit has it, to be confirmed by our own observation] |
| Its decoder refuses a colour-map format. | [the vendored RoyalVNCKit, TightEncoding.swift, lines 70-72: as the vendored kit has it, to be confirmed by our own observation] |
| Its decoder refuses JPEG unless the format is the 32-bit one. | [the vendored RoyalVNCKit, TightEncoding.swift, lines 123-125: as the vendored kit has it, to be confirmed by our own observation] |
| Its decoder refuses the gradient filter unless the TPIXEL is 3 bytes. | [the vendored RoyalVNCKit, TightEncoding.swift, lines 250-252: as the vendored kit has it, to be confirmed by our own observation] |
| The effect, as the first app measured it: at 16-bit colour the test container falls back to Hextile, and the picture all but stops: 0 to 2 frames in 40 seconds (the figures are in section 4.4). | [field note of the first app, 2026-12-11: not repeated by us] |

What the specification says is correct: Tight is valid at every pixel size.
The TPIXEL is the format's own pixel except in the one 3-byte case, and every
field that holds a colour changes size with it.

| Format | Fill colour | Copy data | Palette entry | Gradient | JPEG |
|---|---|---|---|---|---|
| 32 bits, 3-byte TPIXEL | 3 bytes | w * h * 3 | 3 bytes | allowed | allowed |
| 32 bits, 4-byte TPIXEL | 4 bytes | w * h * 4 | 4 bytes | allowed (layout inferred) | allowed |
| 16 bits | 2 bytes | w * h * 2 | 2 bytes | allowed (layout inferred) | allowed |
| 8 bits, true colour | 1 byte | w * h | 1 byte | not allowed | not allowed |
| 8 bits, colour map | 1 byte, an index into the colour map | w * h indices | 1 byte, an index into the colour map | not allowed | not allowed |

[community RFB specification, "Tight Encoding"]

Every cell of this table except the two gradient layouts was observed, and
decoded identically to Raw, on TigerVNC 1.13.1. At 16 bits the server does
send JPEG rectangles; at 8 bits it sends none.
[own observation, 2026-12-12, TigerVNC 1.13.1]

With a colour map the palette filter gives two steps of lookup: a pixel's
bit or byte picks a palette entry, and the entry is an index into the colour
map that SetColourMapEntries filled.
[inferred from community RFB specification, "Tight Encoding"; confirmed: own observation, 2026-12-12, TigerVNC 1.13.1 with a colour-map format]

A JPEG rectangle at 8 bits per pixel should never arrive. If one does, our
decoder decodes it like any other, because nothing in the decoding depends on
the wire format.
[our choice]

### 9.12 Size limits the specification states

| Limit | Stated? | Observed |
|---|---|---|
| A Tight rectangle is at most 2048 pixels wide; a wider area is split. | Yes. | Copy, palette and JPEG rectangles were never wider than 2048. Fill rectangles were, up to 2558. |
| Height of a Tight rectangle | No limit stated. | Up to 654 rows (fill). |
| Compact length | At most 4,194,303, by its format. | Largest seen: 121,084. |
| Palette size | 2 to 256 colours. | 2 to 96. |
| Uncompressed size of a rectangle | No limit stated. | - |
| Size of the JPEG image | No limit stated, beyond the compact length. | Never wider than 2048. |

[community RFB specification, "Tight Encoding"; own observation, 2026-12-12, TigerVNC 1.13.1]

So the 2048 limit cannot be relied on, and it must not be enforced. A decoder
that sized a row buffer for 2048 pixels would overflow on this server's fill
rectangles if it used that buffer for them, and a decoder that rejected wider
rectangles would drop the connection. Our decoder sizes by the framebuffer.
[our choice, from the observation above]

### 9.13 What a robust decoder bounds

Every number that comes off the wire and sizes a read, a write or an
allocation is checked first.

| # | What | Bound | On violation | Why |
|---|---|---|---|---|
| 1 | The rectangle | It lies inside the framebuffer as it is at that point of the update: x + w and y + h do not exceed its width and height. | Protocol error | The community specification says every update lies inside the framebuffer. [community RFB specification, "Screen Model"] |
| 2 | Compression-control type | One of the three defined types | Protocol error | Section 9.3 |
| 3 | Filter byte | 0, 1 or 2; gradient only at 16 or 32 bits per pixel | Protocol error | Section 9.9 |
| 4 | Palette | The lookup table has 256 entries, whatever the count byte says. An index at or above the count is an error. | Protocol error | Section 9.9 |
| 5 | N, the expected size | Computed in 64-bit arithmetic from w, h (each at most 65,535) and the TPIXEL size (at most 4). By bound 1 it is at most the framebuffer's size in bytes. The decoder does not need N bytes of memory: it can inflate and convert a row or a fixed block at a time. | - | [inferred; our choice] |
| 6 | L, a compact length | At most 4,194,303 by its format. L = 0 where N is 12 or more is an error. | Protocol error | Section 9.8 |
| 7 | zlib output | The decoder never accepts more than N bytes from a block. It is an error if the L input bytes give fewer than N bytes, if input is left over after N bytes, if more than N bytes would come out, or if zlib reports bad data, a dictionary request, or the end of the stream before N bytes. The end of the stream exactly at N bytes is accepted and marks the stream finished; data for a finished stream without its reset bit is an error (section 9.10). This is the guard against data that expands without end: at most N bytes are ever produced. | Protocol error; the stream cannot be recovered | [our choice; Apple SDK header, zlib.h, lines 184-190, 406 of the macOS 27.2 SDK] |
| 8 | JPEG | L as in 6, and L is not 0. The image's width and height are read before any pixel is decoded and must equal w and h, which bound 1 has already limited. The checks of section 9.7, rules 7 and 8. | Protocol error | Section 9.7 |
| 9 | A truncated stream | A connection that closes in the middle of a rectangle ends that update: no partial update reaches the frame sink. | Connection error | [`Sources/RemoteCore/RemoteFrame.swift`, lines 64-68] |

One way to do bound 7 with one call per block: give inflate room for one
byte more than is expected, and accept only if exactly N bytes came out and
no input is left. A scratch decoder of ours does this; vectors X3 and X4 are refused by it.
[scratch check, 2026-12-12]

A Tight rectangle with zero width or height is not mentioned by the
specification. Read to the letter, its control byte is still there, and for
basic compression N is 0, so no data follows. The vendored kit instead
returns before reading the control byte, which loses the stream if a server
sends one. Our decoder reads the control byte and whatever the type calls
for. None was observed.
[inferred; the vendored RoyalVNCKit, TightEncoding.swift, lines 62-66: as the vendored kit has it, to be confirmed by our own observation; needs our own observation]

### 9.14 Worked examples

All of these are our own. Each line was produced by a scratch program of
ours and decoded by it. Bytes are hexadecimal and start at the compression-control
byte (the rectangle header is not shown). Colours are written (red, green,
blue). For the 3-byte TPIXEL the numbers are the 8-bit values. For 16-bit and
8-bit formats the numbers are in the format's own range; how they are widened
to 8 bits is section 4.4's matter.

Formats used: "32" is 32 bits per pixel, depth 24, 8 bits per colour. "16LE"
and "16BE" are 16 bits per pixel, red in bits 11-15, green in bits 5-10, blue
in bits 0-4, little-endian and big-endian. "8" is 8 bits per pixel, red in
bits 5-7, green in bits 2-4, blue in bits 0-1.

**Fill**

| Name | Format, size | Bytes | Result |
|---|---|---|---|
| F1 | 32, 3x2 | `80 12 34 56` | All six pixels (0x12, 0x34, 0x56). |
| F2 | 16LE, 2x1 | `80 1f f8` | Pixel value 0xf81f: both pixels (31, 0, 31). |
| F3 | 16BE, 2x1 | `80 f8 1f` | The same value, bytes in the other order: (31, 0, 31). |
| F4 | 8, 2x1 | `80 e3` | Both pixels (7, 0, 3). |
| F5 | 32, 1x1 | `8f ff 80 00` | (255, 128, 0), after all four streams were reset. |
| F6 | 32 bits per pixel but depth 32, little-endian, 1x1 | `80 56 34 12 00` | The TPIXEL is the whole 4-byte pixel 0x00123456: (0x12, 0x34, 0x56). |

**Copy filter**

| Name | Format, size | Bytes | Result |
|---|---|---|---|
| C1 | 32, 1x1 | `00 aa bb cc` | N = 3, under 12, so not compressed: (0xaa, 0xbb, 0xcc). |
| C2 | 32, 1x3 | `70 00 01 02 03 04 05 06 07 08 09` | Stream 3 named, filter byte 0, N = 9: (1, 2, 3), (4, 5, 6), (7, 8, 9) from top to bottom. The stream is not touched. |
| C3 | 16LE, 2x2 | `00 00 f8 e0 07 1f 00 ff ff` | N = 8: (31, 0, 0) (0, 63, 0) / (0, 0, 31) (31, 63, 31). |

**Palette filter**

| Name | Format, size | Bytes | Result |
|---|---|---|---|
| P1 | 32, 10x2 | `50 01 01 00 00 00 ff ff ff aa c0 00 7f` | Two colours: entry 0 black, entry 1 white. Two bytes per row, N = 4. Row 0, bits `10101010 11`: white, black, white, black, white, black, white, black, white, white. Row 1, bits `00000000 01`: nine black, then white. The six low bits of each row's second byte are padding; row 1 has them all set and they change nothing. |
| P2 | 32, 3x2 | `60 01 02 ff 00 00 00 ff 00 00 00 ff 00 01 02 02 01 00` | Three colours: red, green, blue. One byte per pixel, N = 6: red, green, blue / blue, green, red. |
| P3 | 16LE, 3x1 | `50 01 01 00 f8 1f 00 a0` | Entries are 2 bytes: entry 0 is 0xf800 (31, 0, 0), entry 1 is 0x001f (0, 0, 31). Bits `101`: blue, red, blue. |
| P4 | 8, 9x1 | `50 01 01 e0 1c 80 80` | Entries are 1 byte: entry 0 is (7, 0, 0), entry 1 is (0, 7, 0). Two bytes for the one row, bits `10000000 1`: green, seven red, green. |
| P5 | 32, 2x1 | `60 01 02 01 01 01 02 02 02 03 03 03 00 03` | Three colours, then indices 0 and 3. Index 3 is out of range: refused, and nothing outside the palette is read. |

**Gradient filter**

| Name | Format, size | Bytes | Result |
|---|---|---|---|
| G1 | 32, 3x1 | `40 02 64 64 64 0a f6 00 97 a5 9c` | N = 9. First pixel: prediction 0, so (100, 100, 100). Second: prediction is the left pixel; (100+10, 100+246, 100+0) modulo 256 = (110, 90, 100). Third: (110+151, 90+165, 100+156) modulo 256 = (5, 255, 0). |
| G2 | 32, 1x3 | the same bytes | The same three colours from top to bottom: in the first column the prediction is the pixel above. |
| G3 | 32, 2x2 | `40 02 15 78 9c e2 3a 21 b7 cf 89 69 9f 93 dc 6f 76 35 00 00 00 00 ff ff` | N = 12, so compressed on stream 0: length 0x15 = 21, then 21 bytes of zlib data that inflate to `0a c8 1e be 42 02 be 42 1e fb 07 26`. Result: (10, 200, 30) (200, 10, 32) / (200, 10, 60) (250, 7, 100). The last pixel shows both limits. Red: 200 + 200 - 10 = 390, limited to 255; 255 + 251 = 506, modulo 256 = 250. Green: 10 + 10 - 200 = -180, limited to 0; 0 + 7 = 7. Blue: 60 + 32 - 30 = 62; 62 + 38 = 100. |
| G4 | 16LE, 2x2 | `40 02 05 29 20 08 20 08 1f f8` | N = 8. **The layout of the differences is our inference (section 9.9).** Values 0x2905, 0x0820, 0x0820, 0xf81f unpack to differences (5, 8, 5), (1, 1, 0), (1, 1, 0), (31, 0, 31). Result: (5, 8, 5) (6, 9, 5) / (6, 9, 5) (6, 10, 4). Last pixel: prediction (6+6-5, 9+9-8, 5+5-5) = (7, 10, 5); (7+31) modulo 32 = 6, (10+0) modulo 64 = 10, (5+31) modulo 32 = 4. |
| G5 | 8, 2x1 | `40 02 01 02` | Refused: the gradient filter is not allowed at 8 bits per pixel. |

**Streams that carry over**

| Name | Format, size | Bytes | Result |
|---|---|---|---|
| Z1 | 32, 2x2 | `20 15 78 9c 62 10 d1 b0 09 48 a9 e8 59 b0 e5 c4 1d 00 00 00 00 ff ff` | Copy on stream 2, first use: (0, 20, 40) (60, 80, 100) / (120, 140, 160) (180, 200, 220). |
| Z2 | 32, 2x2 | `20 09 62 40 62 03 00 00 00 ff ff` | Sent after Z1 on the same connection: the same four pixels, from 9 bytes that have no zlib header and point back into Z1's data. |
| Z3 | 32, 2x2 | Z2's bytes, to a decoder that never saw Z1 | Refused (zlib reports bad data). |
| Z4 | 32, 2x2 | `24 09 62 40 62 03 00 00 00 ff ff` after Z1 | Reset bit 2 is set, so the stream is reset first; the data then has no header: refused. |
| Z5 | 32, 2x2 | `24 15 78 9c 62 10 d1 b0 09 48 a9 e8 59 b0 e5 c4 1d 00 00 00 00 ff ff` | Reset bit 2 and a new zlib stream: decodes whatever came before. |

**Input a decoder must refuse**

| Name | Bytes | Why |
|---|---|---|
| X1 | `b0 00 00 00` | High four bits `1011`: not a defined type. |
| X2 | `40 03 00 00 00` | Filter byte 3. |
| X3 | Z1's bytes for a 4x4 rectangle, to a fresh decoder | The data inflates to 12 bytes where 48 are needed. |
| X4 | `00 00` for a 2x2 rectangle | A compact length of 0 where 12 bytes are needed. |

[scratch check, 2026-12-12. The zlib bytes come from the system zlib at level 6 with a flush after each rectangle; any inflate reads them. The vectors for the gradient filter and for resets rest on the readings of sections 9.9 and 9.4 and are not confirmed against a server.]

## 10. The pseudo-encodings that belong to Tight

### 10.1 JPEG quality level (-32 to -23)

Ten numbers. -32 asks for the lowest JPEG quality and -23 for the highest, so
level n, from 0 to 9, is the number -32 + n. It is a hint: the specification
defines neither the image quality nor the bandwidth a level stands for.
Listing a quality level is also the switch for JPEG itself: without one, a
server does not use JPEG in Tight.
[community RFB specification, "JPEG Quality Level Pseudo-encoding"; community RFB specification, "Tight Encoding". RFC 6143 does not define it; the numbers lie in its "tight options" range, section 8.4.2]

Observed: no JPEG rectangle without a quality level and JPEG rectangles with
one; chroma subsampling as in section 9.7. [own observation, 2026-12-12, TigerVNC 1.13.1]

The specification does not say what a server does with two quality levels in
one list. Our client lists exactly one, or none when it wants no JPEG.
[our choice]

### 10.2 Compression level (-256 to -247)

Ten numbers. -256 asks for the lowest compression and -247 for the highest,
so level n, from 0 to 9, is the number -256 + n. It is a hint about the
trade between the server's processor time and bandwidth. The specification
gives a level no exact meaning and says servers mostly apply it to their
lossless compression.
[community RFB specification, "Compression Level Pseudo-encoding". RFC 6143 does not define it; "tight options" range, section 8.4.2]

Observed: at levels 0, 1, 6 and 9 the server sent the same kinds of Tight
rectangle (fill, copy, both palette forms). Only sizes changed.
[own observation, 2026-12-12, TigerVNC 1.13.1]

Our three quality presets send JPEG quality 8, 6, 4 and compression 2, 6, 9
(Sharp, Balanced, Fast). They are the levels the first app's presets of the
same names sent through the shipped client, kept so that a comparison of the
two clients asks the server for the same thing.
[our choice; field note of the first app, 2026-12-11, its preset table]

### 10.3 What else the specification attaches to Tight, and that we do not use

| Item | In one line |
|---|---|
| Tight Encoding Without Zlib (-317) | Lets a server send basic rectangles uncompressed, with their own two type values. Not listed; those type values are a protocol error for us. [community RFB specification, "Tight Encoding Without Zlib Pseudo-encoding"] |
| JPEG Fine-Grained Quality Level (-512 to -412) | Quality as a number from 0 to 100. Not listed in the first version. [community RFB specification, "JPEG Fine-Grained Quality Level Pseudo-encoding"] |
| JPEG Subsampling Level (-768 to -763) | Lets the client pick the chroma subsampling. Not listed; the server picks. [community RFB specification, "JPEG Subsampling Level Pseudo-Encoding"] |
| Tight PNG (encoding -260) | A separate encoding that replaces basic compression with PNG. Not listed. [community RFB specification, "Tight PNG Encoding"] |
| The Tight security type (16) | Tunnels, its own authentication list and a capability list appended to ServerInit. Not offered by our client. It matters here only as the second way the specification names to learn that continuous updates are supported (section 12.3). [community RFB specification, "Tight Security Type"; "ServerInit"] |
| Message type 252, "tight", in both directions | Registered, not described. We never send it. Received, it is an unknown message type, and since its length is unknown the connection cannot go on. [community RFB specification, "Client to Server Messages" and "Server to Client Messages"] |
| X Cursor (-240), Cursor With Alpha (-314) | Other ways to send a pointer shape. Not listed. [community RFB specification, "X Cursor Pseudo-encoding" and "Cursor With Alpha Pseudo-encoding"] |

## 11. ExtendedDesktopSize and SetDesktopSize

DesktopSize itself (-223) is section 8.2.

### 11.1 ExtendedDesktopSize (-308)

A client that lists -308 says it can cope with a change of the framebuffer's
size and of the screen layout inside it. It goes together with the
SetDesktopSize message: a server that supports -308 must understand that
message, though it may refuse every request.
[community RFB specification, "ExtendedDesktopSize Pseudo-encoding". RFC 6143 does not define it; the number is in its registry, section 8.4.2]

**The rectangle.** The four header fields are reused:

| Header field | Meaning here |
|---|---|
| x | The reason for this rectangle (table below). |
| y | The status of a request this client made (table below). |
| width, height | The size of the framebuffer. |

The data after the header:

| Bytes | Field |
|---|---|
| 1 | Number of screens |
| 3 | Padding |
| 16 for each screen | id (4 bytes, unsigned), x (2), y (2), width (2), height (2), flags (4) |

[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**Reason (x).**

| Value | Meaning |
|---|---|
| 0 | The layout changed on the server by other means than this protocol. Also used for the answer to a non-incremental update request. |
| 1 | This client asked for the change with SetDesktopSize. The status says how it went. |
| 2 | Another client asked for the change and the server agreed. |
| other | To be treated like 0. |

[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**Status (y).** It has a meaning only when the reason is 1. Otherwise the
server sends 0 and the client ignores it. Our client acts on two cases only:
0, the request was carried out; and anything else, it was not. The
specification gives several of the other values a cause of their own, and
one of them says the request was passed on and may still be carried out
later, in which case a further rectangle reports it. Our client does not tell
those apart, because it does the same in each: nothing, until a later
rectangle says the size has changed.
[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"; our
choice for not telling the failures apart]

**The screen list.** Screens are views into the one framebuffer. There are at
most 255, each lies inside the framebuffer, and they may overlap. An id is
unique among the current screens and stays with its screen for the screen's
life. The flags field has no defined bits; a client keeps whatever it
received and sends zero for a screen it creates. A client that does not care
about several screens may ignore the list and show the whole framebuffer. It
still has to read the 4 + 16 * n bytes to stay in step, and it needs the list
if it wants to send SetDesktopSize.
[community RFB specification, "Screen Model"; community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**When the server sends it.**

1. In answer to every update request that is not incremental, if the client
   listed -308. This is how a client learns the first layout and learns that
   SetDesktopSize is understood.
2. In answer to every SetDesktopSize message.
3. When the layout changes for any other reason.

An update that contains this rectangle contains no change to pixels, before
or after it.
[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**What the client must not do.** It must not answer an ExtendedDesktopSize
rectangle with a non-incremental request. The server would answer with
another such rectangle, without end.
[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**What the client does with each kind.**

| Rectangle | Client |
|---|---|
| Reason 0, 2 or unknown | Keeps the screen list. Compares width and height with the framebuffer it has. Equal: only the layout changed, the pixels stay. Different: the old pixels are void; make a new surface and go on with incremental requests. The specification declares all old content undefined and forbids the server to rely on it, so the server has to send the whole new content (inferred; not observed). |
| Reason 1, status 0 | Our request was carried out. Width, height and screens are the ones we sent. Then as above. |
| Reason 1, status not 0 | Our request was not carried out, or not yet. The specification says the other fields of this rectangle are undefined after a failure, so the client does not take the size or the screens from it. The bytes are still read. If the change happens later, a later rectangle reports it and is handled by the rows above. |

[community RFB specification, "Screen Model"; community RFB specification, "SetDesktopSize"; community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

**Living with DesktopSize.** A client should list both -308 and -223. A
server that knows both sends only the extended form to such a client. If a
server sent both for one change anyway, the equal-size rule of section 8.2 makes
the second one harmless.
[community RFB specification, "ExtendedDesktopSize Pseudo-encoding"; inferred]

**Observed on TigerVNC 1.13.1** (with -308 and -223 both listed):

| What was done | What came back |
|---|---|
| The first, non-incremental request | Within a millisecond or so, an update holding only an ExtendedDesktopSize rectangle (the first time, also an empty Cursor rectangle): reason 0, status 0, the framebuffer's size, one screen at 0,0 of the same size with a large arbitrary id and flags 0. **No pixels.** In 2 seconds nothing more arrived. |
| Then one incremental request | The whole framebuffer. |
| A second non-incremental request | Again an update holding only the ExtendedDesktopSize rectangle. |
| The same first request with -308 not listed | The whole framebuffer at once. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

So on this server a non-incremental request is used up by an update without
pixels, and the pixels come with the request after it. A client that waited
for pixels before asking again would wait for ever. Ours does not list
ExtendedDesktopSize yet; section 13.3 says what the change that lists it has
to do: the request after an update that held this rectangle is incremental.
[inferred from the observation]

### 11.2 SetDesktopSize (client message 251)

| Bytes | Field |
|---|---|
| 1 | Message type, 251 |
| 1 | Padding |
| 2 | Width of the framebuffer asked for |
| 2 | Height |
| 1 | Number of screens |
| 1 | Padding |
| 16 for each screen | As in the ExtendedDesktopSize rectangle |

[community RFB specification, "SetDesktopSize". RFC 6143 does not define it; the number is in its registry, section 8.2.2]

A client may send it only after it has received an ExtendedDesktopSize
rectangle. The server answers every SetDesktopSize with one
ExtendedDesktopSize rectangle, in the order of the requests and without
merging them. Success is reason 1, status 0, with exactly what the client
sent. Refusal is reason 1 with a status that is not 0. The answer should
come as soon as possible. Other clients of the same server get reason 2 on
success and nothing on refusal.
[community RFB specification, "SetDesktopSize"]

A client that changes the layout keeps each screen's id, because the id is
what tells a moved screen from a new one, and keeps flags it does not
understand.
[community RFB specification, "SetDesktopSize"]

**How a desktop is made to match the pane.** The backend's
`requestDisplay(size:)` maps to this message.

1. The capability `displaySizeRequest` is off until the first
   ExtendedDesktopSize rectangle has arrived. The capabilities of a backend
   are allowed to grow once the connection is up.
   [community RFB specification, "SetDesktopSize"; `Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 25-28, 85-90; `Sources/RemoteCore/RemoteBackendCapabilities.swift`, lines 18-19]
2. With exactly one screen in the last list: send width and height as asked,
   and that one screen with its id and flags unchanged, at 0,0, of that
   width and height.
   [inferred from community RFB specification, "SetDesktopSize"]
3. With more than one screen the first version does not ask.
   [our choice]
4. The answer arrives as in section 11.1. Success leads to a new surface and
   to `backend(_:didChangeFramebufferSize:)`. A refusal changes nothing. The
   interface has no event for a refusal; `requestDisplay` returning true only
   means the request went out.
   [`Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 85-90, 124-126]
5. Several requests may be in flight. Their answers come in order, one each,
   so they can be matched by counting.
   [community RFB specification, "SetDesktopSize"]

Whether this works depends on the server. A server that owns a virtual
framebuffer can make it any size. A server that mirrors a physical display
will mostly refuse. Which of our servers do which is for observation.
[needs our own observation]

**Observed on TigerVNC 1.13.1.** The test container starts its server with
resizing turned off. A request for 1280x720 was answered with reason 1,
status 1. The size and screen in that answer were the server's current ones,
which the specification calls undefined. The answer did not come by itself
within 2 seconds while no update request was outstanding; it came with the
next update request. The successful path is not observed.
[own observation, 2026-12-12, TigerVNC 1.13.1]

## 12. ContinuousUpdates and Fence

### 12.1 Standing and numbers

RFC 6143 knows neither. Its registries of message types have no 150 and no
248, and it states that a server must not send an update that was not asked
for. Continuous updates are an agreed exception to that sentence.
[RFC 6143, section 3; section 8.2.2; section 8.3.2]

| Number | What | Direction |
|---|---|---|
| Pseudo-encoding -312 | Fence | listed by the client |
| Pseudo-encoding -313 | ContinuousUpdates | listed by the client |
| Message 248 | ClientFence / ServerFence | both, same layout |
| Message 150 | EnableContinuousUpdates | client to server |
| Message 150 | EndOfContinuousUpdates | server to client |

[community RFB specification, "Encodings"; "Client to Server Messages"; "Server to Client Messages"]

### 12.2 The fence message

The layout is the same in both directions.

| Bytes | Field |
|---|---|
| 1 | Message type, 248 |
| 3 | Padding |
| 4 | Flags |
| 1 | Length of the payload, at most 64 |
| length | Payload |

[community RFB specification, "ClientFence"; "ServerFence"]

| Flag bit | Name | What it asks of the side that receives the fence |
|---|---|---|
| 31 | Request | This fence wants an answer. A fence without this bit is an answer, and gets none. |
| 0 | BlockBefore | Send the answer only when every message received before the fence has been processed completely and has taken effect. Messages after the fence are not held up by this. |
| 1 | BlockAfter | Do not start on any message received after the fence until the answer has been sent. Messages before the fence are not affected. |
| 2 | SyncNext | The one message right after the fence takes effect exactly at the answer: nothing sent before the answer shows its effect, everything sent after does. |
| 3 to 30 | unused | - |

[community RFB specification, "ClientFence"]

The answer is a fence in the other direction with the Request bit cleared,
with every bit the answering side does not understand cleared, and with the
other bits left as they were. That lets the asking side see which flags the
other side knows.
[community RFB specification, "ClientFence"]

When BlockAfter and SyncNext are both set, the message after the fence is
processed before the answer is sent, and BlockAfter holds for the messages
after that one.
[community RFB specification, "ClientFence"]

The payload is for the asking side to tell answers apart without keeping
state. The specification does not say in so many words that the answer
carries the same payload; that is the only reading under which the sentence
has a use.
[community RFB specification, "ClientFence"; inferred]

The answer should not be delayed more than the flags require.
[community RFB specification, "ClientFence"]

Observed on TigerVNC 1.13.1, with our client asking:

| Sent | Answer |
|---|---|
| Flags Request + BlockBefore, payload `a1 b2` | Flags BlockBefore, payload `a1 b2` |
| Flags Request + bits 0, 1, 2, 3 and 30, payload of 64 bytes | Flags bits 0, 1, 2 only; the same 64 bytes |
| Flags BlockBefore without Request, no payload | Nothing |

[own observation, 2026-12-12, TigerVNC 1.13.1]

### 12.3 How support is detected

**Fence.** The client lists -312. A server that supports fences is expected
to send a ServerFence when -312 first appears in a SetEncodings message from
the client; its flags and payload may be anything. Until one has arrived the client must take fences as
unsupported and send none.
[community RFB specification, "Fence Pseudo-encoding"; "Client to Server Messages"]

**ContinuousUpdates.** The client lists -313. A server that supports them
has to send EndOfContinuousUpdates when -313 first appears in a
SetEncodings message. Receiving that message is the confirmation. The
specification names one other way, the capability list of the Tight security
type, which we do not use.
[community RFB specification, "ContinuousUpdates Pseudo-encoding"; "EnableContinuousUpdates"]

Note the wording: "should" for the fence, "must" for the end-of-updates
message.
[community RFB specification, "Fence Pseudo-encoding" and "ContinuousUpdates Pseudo-encoding"]

Observed on TigerVNC 1.13.1:

| Listed | What arrived after SetEncodings, before any request |
|---|---|
| -312 and -313 | A ServerFence with flags Request only and a payload of one zero byte, then EndOfContinuousUpdates. |
| -313 without -312 | Nothing in 1.5 seconds. |

[own observation, 2026-12-12, TigerVNC 1.13.1; field note of the first app, 2026-12-11: a probe of its own that sent the shipped client's list got nothing unasked in 3 seconds, and the same list with Fence added got a fence and then EndOfContinuousUpdates at once]

So this server offers continuous updates only to a client that also lists
Fence. Our client lists both or neither. The server's first fence is a
request and must be answered like any other.
[inferred from the observation]

The vendored kit lists -313 and has no fence support at all, which is why the
shipped client never had continuous updates from this server.
[the vendored RoyalVNCKit, VNCConnection.swift, lines 201-203: as the vendored kit has it, to be confirmed by our own observation]

### 12.4 Turning continuous updates on and off

**EnableContinuousUpdates** (client message 150):

| Bytes | Field |
|---|---|
| 1 | Message type, 150 |
| 1 | Enable flag |
| 2, 2 | x, y |
| 2, 2 | width, height |

[community RFB specification, "EnableContinuousUpdates"]

With a non-zero flag the server may send updates for the given area whenever
it has something, without being asked. If they were already on they stay on
and the area is replaced by the new one. With a zero flag the server goes
back to sending only on request, and must at once send
EndOfContinuousUpdates, even if they were already off.
[community RFB specification, "EnableContinuousUpdates"]

While they are on, the server ignores incremental update requests. A request
that is not incremental is still honoured, also for an area outside the one
given.
[community RFB specification, "EnableContinuousUpdates"]

**EndOfContinuousUpdates** (server message 150) is the one byte 150 and
nothing else.
[community RFB specification, "EndOfContinuousUpdates"]

The specification contradicts itself on when it is sent. The section on the
message says it is sent when the server sees an enable message with a
non-zero flag. The section on EnableContinuousUpdates says it is sent for a
zero flag, and the first section's own next sentence says the message means
the server has stopped. We read it as: sent for a zero flag, and once as the
announcement of section 12.3.
[community RFB specification, "EndOfContinuousUpdates" against "EnableContinuousUpdates"]

Observed on TigerVNC 1.13.1:

| Step | What happened |
|---|---|
| Enable with flag 1 for the whole framebuffer, no request outstanding | Updates flowed at once: 259 in 3 seconds. No EndOfContinuousUpdates. |
| Enable with flag 1 again, for the area 0,0 100x100 | Updates went on, much smaller: 0.47 MB in 2 seconds against 61 MB in 3 seconds before. |
| A non-incremental request while on | An update holding the ExtendedDesktopSize rectangle; the stream went on. |
| Enable with flag 0 | EndOfContinuousUpdates. After it, no update in 3 seconds without a request. |
| Enable with flag 0 again | EndOfContinuousUpdates again. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

**What our client does.**

1. At the start it sends SetPixelFormat, SetEncodings and one
   non-incremental request, alone (section 3.11), and goes on by requests
   (section 13).
   [our choice]
2. When the announcement (message 150) arrives and a fence has arrived too,
   it sends Enable with flag 1 for the whole framebuffer and stops sending
   incremental requests.
   [community RFB specification, "EnableContinuousUpdates"]
3. After every change of the framebuffer's size it sends Enable with flag 1
   again, with the new area. The specification does not say what a server
   does with the old area when the framebuffer changes.
   [our choice; needs our own observation]
4. To get everything again it sends a non-incremental request.
   [community RFB specification, "EnableContinuousUpdates"]
5. It turns them off by itself when, while they are on, the server runs
   ahead of what the client shows. That is counted in updates and not in
   bytes: 16 updates received and not yet shown; or 8, at a moment when the
   reader has to stop reading because what waits has reached its mark
   (section 19, rows 24 to 26). Reading that stops is no sign by itself: one
   large update causes it on a server that paces itself. The server we
   observed paces itself by fence answers and never has more than about 6
   updates waiting (section 12.5: it stops within 3 to 5), so it reaches
   neither figure. The client then stays on requests for the rest of the
   connection: its own request rule is the brake it trusts. Both figures are
   ours and untried against a server.
   [our choice; needs our own observation]
6. To turn them off it sends Enable with flag 0 and keeps reading. Updates
   already on their way still arrive. From that moment it asks by requests
   again, under the rule of section 13.3: a request sent after the Enable
   message is read by the server after it, when continuous updates are
   already off, so it is honoured. The client does not wait for the server's
   EndOfContinuousUpdates before it asks; a server that failed to send one
   would otherwise leave the picture standing. When a server ends continuous
   updates by itself (a later EndOfContinuousUpdates that we did not ask
   for), the client likewise asks at once.
   [inferred from community RFB specification, "EnableContinuousUpdates"; our choice for not waiting. The vendored kit asks when the message arrives: the vendored RoyalVNCKit, VNCConnection+Receive.swift, lines 128-141: as the vendored kit has it, to be confirmed by our own observation]
7. The first EndOfContinuousUpdates of a connection means "supported", not
   "they were on".
   [community RFB specification, "ContinuousUpdates Pseudo-encoding"]

### 12.5 How Fence keeps a client from being flooded

**What the specification gives.** Only the meaning of the flags (section
12.2). It lays down no flow-control scheme.
[community RFB specification, "ClientFence"]

**Why a scheme is needed.** Without continuous updates each request is the
client saying "I am ready for more". With them that signal is gone. A fence
request with BlockBefore, sent by the server next to an update, brings it
back: by the flag's meaning, the answer may only be sent once the client has
processed that update.
[inferred from community RFB specification, "ClientFence"]

**What one server does with it.** Observed on TigerVNC 1.13.1:

| Observation | Detail |
|---|---|
| As soon as Fence is listed, every update is bracketed by two fence requests. | Flags Request + BlockBefore, payload one byte `01`. One before the update, one after. In request mode as well as with continuous updates. About 2 fences per update in every run. |
| With continuous updates on and the answers held back, the server stops. | It sent 3 more updates (7 fences) and then nothing for 8 seconds. |
| When the held answers were sent, in order, it started again. | 134 updates in the next 2 seconds. |
| In request mode with Fence listed, the same. | 5 more updates after the answers stopped, then none for 4 seconds, although requests kept going out. |
| A reader that simply stopped reading for 3 seconds and then went on | The stream went on. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

For this server, then, the fence answers are the flow control. It does not
run more than a few updates ahead of an unanswered fence. A client that lists
Fence and does not answer gets a frozen picture. A client that answers at
once, before it has decoded, tells the server it is keeping up when it is
not; that is the flood to avoid.
[inferred from the observations]

**What the protocol demands of our client.**

1. Answer every fence that has the Request bit: clear Request, clear every
   bit above bit 2, keep bits 0 to 2 as received, and send the same payload
   back.
   [community RFB specification, "ClientFence"; section 12.2 above]
2. BlockBefore: the answer goes out only after every earlier message has
   been processed. With the socket reader and the decoder on separate queues,
   a fence therefore travels through the same ordered queue as the updates.
   It is answered by the stage that finishes the update before it, not by
   the reader.
   [community RFB specification, "ClientFence"; inferred]
3. What "processed and taken effect" means for an update is ours to fix. The least is "decoded into the framebuffer". Our client takes "decoded, and the
   frame sink's `framebufferUpdateDidEnd` has returned", because then the
   server paces itself to what reaches the screen.
   [our choice; `Sources/RemoteCore/RemoteFrame.swift`, lines 64-68]
4. BlockAfter: nothing after the fence is processed before the answer is
   written. An ordered queue that writes the answer before it takes the next
   message does this.
   [community RFB specification, "ClientFence"; inferred]
5. SyncNext from a server was not observed. With an ordered queue the answer
   is written first and the following message is processed next, which is
   what the flag asks for as far as the queue's own output goes. Input events
   come from another thread and could fall between the two; the first version
   accepts that.
   [community RFB specification, "ClientFence"; our choice; needs our own observation]
6. No batching: an answer is not held back to be sent with others.
   [community RFB specification, "ClientFence"]
7. A fence whose length byte is above 64 is a protocol error.
   [our choice; community RFB specification, "ClientFence"]

**What our client may use fences for itself.**

- To measure. A ClientFence with Request and BlockBefore and a counter as
  payload comes back when the server has handled everything we sent before
  it, and the answer stands in the stream behind everything the server had
  already sent. The time until it is read is the round trip plus our backlog.
  Useful for the overlay. Not needed for the first version.
  [inferred from community RFB specification, "ClientFence"]
- To change the pixel format while updates flow. A ClientFence with Request
  and SyncNext, followed at once by SetPixelFormat, makes the server's answer
  mark the exact place in its stream where the new format starts. Without
  fences the rule is that no update request may be outstanding when
  SetPixelFormat is sent, which a client that always has one outstanding
  cannot meet. The first version sets the format once, before its first
  request, and reconnects to change a preset, so it does not need this.
  [community RFB specification, "ClientFence"; "SetPixelFormat"]

**What does not come from the protocol.** A server may not behave like this
one: it may send a fence once, to announce support, and never bracket its
updates with fences. Then nothing in the protocol paces it, and it can run
ahead of the client by as much as the socket's buffers and the client's own
waiting bytes hold, which bounds memory and not delay. Our client's defences
are its own. The first is the limit on the bytes waiting between reader and
decoder, so that the reader stops reading and TCP holds the server back. The
second is that a server seen to be many updates ahead of the screen while
continuous updates are on has them turned off for the rest of the connection
(section 12.4, step 5), after which the request rule of section 13.3 paces
it. Section 19 has the limits.
[our choice]

### 12.6 What the modes are worth: one measurement

One run of 20 seconds per mode, on a Mac that was busy with other builds, so
the figures are indicative only. The scratch client parses updates but does not decode
JPEG, so it has no decoding cost. "Large updates" are those that
cover a tenth of the framebuffer or more; the animation produces 60 frames a
second.

| Mode | Loopback, 2560x720: large updates per second | Emulated link (40 ms added delay, 20 Mbit/s), 1920x1080: large updates per second |
|---|---|---|
| One request, sent after the whole update was read | 57 (Fence listed), 58 (not listed) | 5.6 and 6.1 (Fence listed), 6.2 and 6.1 (not listed) |
| One request, sent when the update's header arrives | not run | 7.2 (Fence listed), 7.5 (not listed) |
| Two outstanding: one extra at the start, then one per update | 58 (each sent after the update was read) | 6.1 (Fence listed), 7.3 (not listed), each sent at the header |
| Continuous updates | 59 | 12.1 |

[own observation, 2026-12-12, TigerVNC 1.13.1]

On the link with delay, continuous updates about doubled the rate of large
updates. For the request modes the table shows less than it seems to. Asking
at the header measured 7.2 and 7.5 against 5.6 to 6.2 for asking after the
update, a fifth to a quarter more; but two runs of one and the same mode gave
5.6 and 6.1, a difference half as large as that gain, and every other cell is
a single run. And the rule our client was built to (two outstanding, each
sent at the header) measured 6.1 with Fence listed, below the 7.2 of one
request sent at the header, and 7.3 without Fence, level with it. So this
measurement neither supports nor refutes a second outstanding request, and
it supports asking at the header only weakly. On loopback, where a round trip
costs nothing, the modes did not differ. Section 13.3 explains why a second
request cannot help on a server that merges requests. The measurement that
counts is one with the real client, counting the frames of the server's
animation that reach the screen (section 18.6, item 16).
[inferred from the table]

## 13. Update requests without continuous updates: asking early, and how many

### 13.1 What the specifications say

Section 5.3 has the request message and its basic rules: an update comes
only in answer to a request, one update may answer several requests, and the
wait for an update has no limit. Section 5.1 has the rule that no request
may be outstanding when SetPixelFormat is sent. What the two documents add
about timing and numbers:

| Statement | Source |
|---|---|
| A fast client may want to limit how often it sends incremental requests, so as not to load the network. | [RFC 6143, section 7.5.3; community RFB specification, "FramebufferUpdateRequest"] |
| An update is a step from one valid framebuffer to another, so one update covers every request received up to the moment it is sent. | [community RFB specification, "FramebufferUpdate"] |
| There is no firm link between a request and an update. A client with more than one request pending cannot be sure it has received all updates. | [community RFB specification, "FramebufferUpdate"] |

Neither specification forbids sending the next request before the previous
update has been received in full, and neither says how many requests may be
outstanding. So asking early, with two requests outstanding, is allowed.
[inferred from the rows above and from section 5.3]

### 13.2 The risks they name

1. **Updates cannot be paired with requests.** The client must never wait for
   "the answer to request k". Its count of outstanding requests is an upper
   estimate.
   [community RFB specification, "FramebufferUpdate"]
2. **SetPixelFormat.** With a request always outstanding the format cannot be
   changed safely, except with a fence (section 12.5). Our client sets it once.
   [community RFB specification, "SetPixelFormat"]
3. **Traffic.** Requests cost bytes and, on some servers, more than that
   (section 13.3).
   [RFC 6143, section 7.5.3]
4. **The loop with ExtendedDesktopSize.** A non-incremental request is never
   sent in answer to such a rectangle (section 11.1).
   [community RFB specification, "ExtendedDesktopSize Pseudo-encoding"]

### 13.3 Our rule, and what two servers do with it

The rule in ordinary running: when the 4-byte header of an update message
arrives (type, padding, number of rectangles), send one incremental request,
before reading any rectangle.
[our choice: it is the rule the first version was asked to have]

The whole picture comes first. At the start the client sends the request for
everything alone (section 3.11), and from a request for everything on it
sends nothing but such a request until that picture has come, as far as it
can tell:

1. It counts the area, width times height, of the pixel rectangles that
   arrive from then on: Raw, CopyRect, Hextile, ZRLE. A pointer shape and
   every other pseudo-encoding do not count. When the sum reaches the area
   the request asked for, the picture is there: the request the update's
   header held back goes out at once, at the header of the rectangle that
   completed the sum, under the brakes below.
2. When an update ends without the picture (no pixel, as in section 5.3, or
   only a part), and it began after the latest request for everything left,
   so that it could be that request's answer, the client asks for
   everything again, under the same brakes, at most 3 times for one picture
   (section 19, row 32). What was counted stays counted. After the third
   time it goes on with incremental requests, so that a host that never
   covers the area can neither stall the client nor be asked for everything
   without end. The end of an update that began before the request left
   asks for nothing: the server holds that request.
3. After a change of size (section 8.2) the count starts again for the new
   size, and so do the repeats, also when the old picture was still on its
   way. That request for everything leaves when the update that holds the
   change ends, and nothing leaves before it.

In ordinary running one request is outstanding by our count, or two, for the
rest of the connection, after a change of size whose two requests (the one
of the update's header and the one for everything) the server answered with
one update. Never more than two.
[our choice; own observation, 2026-12-16, macOS 27.3 Screen Sharing, and
2026-12-13, TigerVNC 1.13.1, for why: sections 5.3 and 18.8]

Why: a Mac answers only the latest request it holds, so a second request
sent before it has begun to answer the request for everything costs the
picture (section 5.3). And the test container can answer the request for
everything with the pointer's shape alone, which uses the request up (section
5.3); rule 2 is for that. The count tells the picture only as far as the
client can see it: rectangles that overlap add more than they cover, and a
server that covers the area in pieces over several updates needs one request
for each. Neither has been seen. A request for a part of the framebuffer,
which only a test makes, counts that part's area.
[inferred]

For the change that lists ExtendedDesktopSize: a server answers every
request for everything with an update that holds that rectangle and no pixel
(section 11.1). Rule 2 must not answer such an update with another request
for everything: the server would send the same update back (section 13.2,
item 4), three times for nothing before the repeats run out. The request
that follows it is incremental, which the test container answered with the
whole framebuffer (section 11.1). When the rectangle gives the size the
framebuffer has already, the count of the picture goes on. When it gives
another size, the count starts again with the new area, still without a
request for everything: kept at the old area, it would never be reached after
the screen had shrunk, and be reached too early after it had grown.
[inferred from section 11.1; our choice]

Two brakes are added to the rule, each from an observation below. A request
is held back while two updates are received and not yet on screen, and sent
when the earlier one has been shown: asking for more while the decoder is
behind only fills memory. And requests go out at most 120 times a second,
which matters only for a server that answers every request at once.
[our choice; section 19, row 32]

It cannot stall. Every update header leads to a request: at once, owed to a
brake, or held back for the picture. One held back for the picture goes out
at the rectangle that completes the picture or when the update ends, unless
a request for everything left during the update, and then the server holds
that one, made after the update began. So after any sequence of events the
server holds a request made after its latest update began, or a wake-up is
armed, or an update is still to end.
[inferred; the flow controller's tests play it against a server that merges
requests and one that keeps only the latest]

Observed on TigerVNC 1.13.1:

| Observation | Detail |
|---|---|
| Requests are merged, not queued. | Five incremental requests sent at once were answered by one update. So "two outstanding" is our count, never the server's; a second request that arrives before the server answers the first buys nothing. |
| The first request may be answered without pixels. | With ExtendedDesktopSize listed, that rectangle alone (section 11.1); with Cursor listed, now and then the pointer's shape alone (section 5.3, seen on 2026-12-13). Rule 2 above covers the second; the paragraph on ExtendedDesktopSize says what the first will need. |
| An incremental request for an empty area got no answer in 1 second. | The server had nothing to say. |
| Without Fence in the list the server answers a request as soon as anything has changed. | On loopback with one request per update: 369 updates a second, of which 84% covered less than 1% of the framebuffer and 58 a second were large. The client's request rate decides how finely the server cuts its output. |
| With Fence in the list | 105 updates a second in the same test, 57 a second large. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

Observed on macOS 27.3 Screen Sharing:

| Observation | Detail |
|---|---|
| Requests are not merged: the latest takes the place of the one before. | A request for everything with an incremental request behind it brought only the places that changed, in 5 of 6 logins; alone, it brought the whole screen in 5 of 5 (section 18.8). That the earlier request is dropped is inferred. |

[own observation, 2026-12-16, macOS 27.3 Screen Sharing]

Consequences for the client:

- "Asking at the header" is the part that can pay, by saving one round trip
  per update; the one measurement of it is weak (section 12.6). A second
  outstanding request can pay only on a server that queues requests, and
  none has been observed; on a server that keeps only the latest it can
  cost the request before it. The client keeps one outstanding in ordinary
  running.
  [inferred]
- A server that answers every request at once, even with tiny updates, turns
  our rule into a loop that runs as fast as the link allows. The rate of
  requests needs a ceiling for that case. The specifications leave the
  ceiling to the client.
  [inferred; RFC 6143, section 7.5.3]
- Non-incremental requests are sent in three cases only: at the start; as
  the next request after a plain DesktopSize that changed the size; and
  again, at most 3 times for one picture, when an update that could answer
  one ends without its picture. Each goes under the same two brakes and the
  same count as every other request. A decoding failure ends the connection,
  so it never leaves stale pixels to ask for again.
  [our choice; section 8.2]

## 14. The clipboard

### 14.1 The core messages

ClientCutText is section 5.6 and ServerCutText is section 6.4: the same
layout in both directions, Latin-1 text, lines ending in a line feed alone.
The community specification warns that implementations have used other
encodings in the past.
[RFC 6143, sections 7.5.6 and 7.6.4; community RFB specification, "String Encodings"]

Both messages are in the set every server and every client must support, so
no detection is needed.
[community RFB specification, "Client to Server Messages"; "Server to Client Messages"]

Observed on TigerVNC 1.13.1, with the extended clipboard not listed:

| What was done | What happened |
|---|---|
| The host's clipboard was set to `plain ascii` | ServerCutText arrived unasked, as its own message, with those 11 bytes. |
| The host's clipboard was set to `café €` | ServerCutText with the bytes `63 61 66 e9 20 3f`: the e-acute as the Latin-1 byte E9, the euro sign, which Latin-1 lacks, as a question mark. |
| ClientCutText with the bytes `63 61 66 e9` | The host's clipboard held "caf" and e-acute (U+00E9). |
| ClientCutText with the bytes `63 61 66 c3 a9` (UTF-8) | The host's clipboard held "caf", U+00C3, U+00A9: two wrong characters. The server reads the text as Latin-1. |
| ClientCutText with `a`, carriage return, line feed, `b`, line feed, `c` | The host's clipboard held `a`, line feed, `b`, line feed, `c`. |

[own observation, 2026-12-12, TigerVNC 1.13.1]

### 14.2 The smallest correct clipboard (first version)

- **Out** (`sendClipboard`). The text is converted to Latin-1. Line ends
  become a single line feed. A character Latin-1 lacks becomes a question
  mark, which is what the observed server does in the other direction. The
  result goes out as ClientCutText. Sending UTF-8 in this message is wrong:
  the observed server turns it into wrong characters.
  [RFC 6143, section 7.5.6; own observation, 2026-12-12, TigerVNC 1.13.1; the question mark is our choice]
  "A character" is what a person calls one. A letter that the text spells as
  a letter and a separate accent is sent as the one byte Latin-1 has for the
  two together, and an emoji made of several code points is one question
  mark. `cafe` followed by the combining acute accent (U+0301) goes out as
  `63 61 66 e9`.
  [our choice]
- **In.** The bytes of a ServerCutText are read as Latin-1, which cannot
  fail, and handed to the delegate as `didReceiveClipboard`.
  [RFC 6143, section 7.6.4; `Sources/RemoteCore/RemoteDesktopBackend.swift`, lines 136-138]
- **Bound.** The length field can say up to 4 GiB. Our client keeps 1 MiB,
  reads and drops what exceeds it without allocating, and so stays in step
  (section 19). In the other direction a text longer than 1 MiB after
  conversion is refused: `sendClipboard` returns false and nothing is sent.
  [our choice]
- **A length with its top bit set**, from a server we did not offer the
  extended clipboard to, is a text of more than 2 GiB. It is far over any cap
  and is treated as a protocol error.
  [our choice; community RFB specification, "Extended Clipboard Pseudo-Encoding"]
- **Capabilities.** `clipboardSend` and `clipboardReceive` hold for every RFB
  connection.
  [`Sources/RemoteCore/RemoteBackendCapabilities.swift`, lines 14-17]
- **When to send** is the owner's matter, not the backend's.
  [our choice]

### 14.3 What the extended clipboard would add (deferred)

The pseudo-encoding is 0xc0a1e5ce, which as a signed 32-bit number is
-1,063,131,698. A client that lists it agrees to a second form of both
cut-text messages. The length field becomes signed: positive means the old
Latin-1 form, negative means the extended form, and its magnitude is the
number of bytes that follow. The extended form starts with 4 bytes of flags.
The low bits name formats and some high bits name an action.
[community RFB specification, "Extended Clipboard Pseudo-Encoding"]

What it adds, in prose:

- Text in UTF-8, with a carriage return and line feed pair as the line end
  and a zero byte at the end. Other formats exist (rich text, HTML, bitmap).
- A capabilities message from each side, with a largest size per format that
  may be sent unasked.
- Announce, then fetch: one side says which formats its clipboard holds, the
  other asks for one, and only then is the data sent, compressed with zlib,
  as a size and the bytes for each format.

[community RFB specification, "Extended Clipboard Pseudo-Encoding"]

Observed on TigerVNC 1.13.1, with the pseudo-encoding listed: the server sent
its capabilities at once (text only, all five actions, size 0). On a change
of the host's clipboard it sent the text itself straight away, as the
specification allows for a client that has sent no capabilities of its own:
zlib data that inflates to a 4-byte size and the UTF-8 text with its closing
zero, the size counting the zero. Each message's zlib data started with a
zlib header and ended with a flush, not with the end of the stream. `café €`
arrived intact. In the other direction an announcement from us was followed,
when an application on the host read the clipboard, by the server's request,
and our answer put `café €` on the host.
[own observation, 2026-12-12, TigerVNC 1.13.1]

All of it is deferred. The first version's list (section 16.1) does not
contain it. The cost of deferring is exactly the question
marks of section 14.2: no text beyond Latin-1 crosses in either direction.
[our choice]

Two cautions for when it is taken up. Our copy of the community specification
ends inside the description of the data message, so the
whole section has to be read from a complete copy first, and the numbers we
use are written down then. And the vendored kit's code for this extension is
marked unfinished and points, in a comment, to another project's source; that
link must not be followed and that part of the kit must not be the model.
[community RFB specification, "Extended Clipboard Pseudo-Encoding"; the vendored RoyalVNCKit, ServerCutText.swift, lines 87, 134: as the vendored kit has it, to be confirmed by our own observation]

## 15. Apple hosts

A Mac with Screen Sharing switched on is also a plain RFB server. This
section keeps three kinds of statement apart: what our own observation has
shown (15.1), what the community specification says about Apple's login
(15.2) with our choices where it is silent (15.3 and 15.4), and what only the
vendored kit says (15.5). Section 15.6 lists what a real Mac still has to
show us.

### 15.1 What our own observation has shown

The first table was seen on one Mac (macOS 27.2.1) over loopback. The client
read the greeting, sent one version reply, read what came next, and closed.
It chose no security type and sent no credential.

| The client's reply | What the server sent |
|---|---|
| nothing yet | the greeting `52 46 42 20 30 30 33 2e 38 38 39 0a`: `RFB 003.889` and a line feed |
| 3.8 | `05 1e 21 24 02 23`: five security types, 30, 33, 36, 2, 35 |
| 3.889, echoed back | the same six bytes |
| 3.7 | the same six bytes |
| 3.3 | `00 00 00 02` and 16 more bytes: the server chose VNC authentication and sent its challenge |

[own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only: two
clients written independently of each other made these connections and saw
the same bytes]

What follows from the table:

- The greeting is none of the three published versions, and the RFC's rule
  for such a server (take it as 3.3) loses the type list. Section 3.3 has
  our rule: answer 3.8. [own observation, as above; RFC 6143, section 7.1.1]
- Types 33, 35 and 36 are described by neither specification (section 3.4).
  Our client ignores them and looks for 30 and 2. [community RFB
  specification, "Security"; our choice]
- Type 2 was on that Mac's list. Whether it stays there when the Mac's
  option for VNC viewers with a password is off was not tried, because that
  would mean changing the Mac's settings. [needs our own observation]
- The order of the list is the server's. Nothing says a client has to follow
  it. [inferred]

Nothing after the list was observed on that Mac. [own observation, as
above, for where it stopped] All four things that were then unseen on any
Mac have since been seen on a second one: the four fields of type 30, a
SecurityResult, ServerInit and updates. Many updates came in sessions that
began with Apple's own login, type 33 (sections 3.10, 7.5 and 7.7). Those
sessions were not plain RFB: ServerInit came in the clear, but every update
came inside Apple's encrypted records. The first login of ours with type 30
was closed before ClientInit (sections 15.3 and 15.6). [ard.md, sections
6.3, 33.1 and 33.6 to 33.9] Eleven more, made by PlusRFB itself, went on in
plain RFB: ServerInit and ZRLE updates came in the clear (sections 3.10, 3.11
and 18.8). [own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a
type 30 login] Every statement in this file about what a Mac does after the
security handshake either cites section 18.8, for plain RFB, or `ard.md`,
for Apple's sessions; or is a field note of the first app and says so
(sections 8.1 and 8.5, and section 18.5, row 17); or is marked as the
vendored kit's; or is listed as open in section 15.6. [our choice]

### 15.2 Security type 30, as the community specification gives it

RFC 6143 defines types 1 and 2 only and has no entry for 30. The community
specification describes it in a section of its own, and lists 31 to 35 as
registered to Apple without describing them.
[RFC 6143, sections 7.2 and 8.1; community RFB specification, "Security" and
"Diffie-Hellman Authentication"]

The exchange, once the client has sent the byte 30:

| Step | Who | What | Source |
|---|---|---|---|
| 1 | server | generator, 2 bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 2 | server | key size in bytes, 2 bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 3 | server | the prime modulus, key-size bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 4 | server | the server's public value, key-size bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 5 | client | computes a shared secret by the Diffie-Hellman method, and takes the MD5 digest of it as an AES key (16 bytes, so AES-128) | [community RFB specification, "Diffie-Hellman Authentication"] |
| 6 | client | builds 128 bytes of plain text: the account name and the password, each as UTF-8 with a zero byte after it, each filled up to 64 bytes with random bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 7 | client | sends the 128 bytes encrypted with AES in ECB mode, then its own public value in key-size bytes | [community RFB specification, "Diffie-Hellman Authentication"] |
| 8 | server | SecurityResult (section 3.8) | [community RFB specification, "Diffie-Hellman Authentication"] |

The specification introduces the type as a login with a name and a password
that is safe from someone listening. It names no key size. Section 15.4 says
how far that protection goes.
[community RFB specification, "Diffie-Hellman Authentication"]

What the section does not say, in the order a client meets the questions:

| # | Open point | Source |
|---|---|---|
| 1 | The byte order of three of the five numbers. The generator and the key size are given the type U16, and the specification's general rule makes every such integer big-endian, so those two are settled. The prime and the two public values are given as arrays of bytes with no order named. We read and write them most significant byte first, like every other number of the protocol | [community RFB specification, "Diffie-Hellman Authentication" and "Protocol Messages", for the two that are typed; RFC 6143, section 7, and inferred, for the three that are not] |
| 2 | Which private value the client picks, and from what range | [both sources are silent] |
| 3 | Whether the client's public value is filled with zero bytes on the left when the number is shorter than the key size. The field is given as key-size bytes, which implies it | [inferred] |
| 4 | Whether the shared secret is hashed as key-size bytes or in its shortest form | [both sources are silent] |
| 5 | What happens to a name or password of 64 bytes or more | [both sources are silent] |
| 6 | Which key sizes and generators real servers send | [needs our own observation] |
| 7 | That the name comes first. The text mentions the name before the password and says no more | [inferred] |

### 15.3 What our client does where the specification is silent

| # | Point | What our client does | Source |
|---|---|---|---|
| 1 | Which type it takes | The first of 1, 30 and 2 that the server offers. A Mac that lists both 30 and 2 is therefore asked for an account name and a password. Type 2 is never a way round type 30: a build of the client that does not have type 30 yet takes nothing from a list that offers 30, and a login refused under 30 is not tried again under 2. Otherwise an account's password could be sent as a type 2 response, whose 8-byte DES key an eavesdropper can search for offline (section 3.7) | [our choice; it is the vendored kit's order with the two types we do not implement left out, section 15.5] |
| 2 | Key size | Accepted from 16 to 512 bytes, checked when the 4 header bytes have arrived and before the prime is read. The cost of the arithmetic grows with the cube of the size and the server picks the size. One Mac sends exactly 512 bytes, the most this accepts: the published group of 4,096 bits that RFC 5054, appendix A, prints, with the generator 5. A Mac that one day sends more is refused | [our choice; ard.md, sections 5.6, 6.3 and 33.1, for the Mac] |
| 3 | The prime | Must be odd. A prime whose first byte is zero is accepted | [our choice] |
| 4 | The generator | Must be above 1 and below the prime | [our choice] |
| 5 | The server's public value | Must be above 1 and below the prime minus 1 | [our choice] |
| 6 | The private value | Key-size random bytes from the system's generator, cut to the prime's bit length, drawn again until the value is above 1 and below the prime minus 1. For any prime that passes rows 3 to 5 a draw falls in that range at least one time in four; after 64 draws that all fall outside it the login ends as an internal error, which only a broken generator can cause | [our choice] |
| 7 | Padding and the hashed length (open points 3 and 4 of 15.2) | The public value is always sent in exactly key-size bytes, and the secret is hashed in key-size bytes. And the private value is drawn again, up to 3 times, while the prime's first byte is not zero and either our public value or the shared secret begins with a zero byte. Once neither does, the padded form and the shortest form are the same bytes, so a server that expects either is satisfied. For a prime whose first byte is 128 or more, and values that behave like random ones, at most about one draw in 64 is repeated, and fewer than one login in ten million still has a zero byte in front at the fourth draw; that draw is then sent in its padded form, the form the field's length implies. A prime whose first byte is zero makes every value begin with zero, and then nothing is drawn again: the padded forms are sent. The limit bounds the work a server can cause. It chooses the prime, the generator and its own value, and can make nearly every value begin with zero whatever the prime's first byte is: with the prime 2^120 + 1 in 16 bytes every value but one does, and with 2^127 - 1 (first byte `7f`) and 2 as the generator and as its value every value is a power of two, nearly all of them small. Such a server makes every login cost 8 exponentiations where an ordinary one costs 2. At a key size of 512 bytes that is 155 to 163 ms in an optimised build against 39 to 41 ms for an ordinary login, and 1.45 to 1.84 s of the thread's own time unoptimised against 0.83 to 0.86 s. The handshake's time limit does not cover it (section 19, row 34); the owner's stop ends it | [our choice; scratch check, 2026-12-16, on the Mac these notes were written on, for the times, and with our own `BigUInt` for the two servers' values] |
| 8 | A name or password of more than 63 UTF-8 bytes, or one that holds a zero byte | Refused before anything is sent, as an authentication failure with a sentence that says why. Never cut: a cut password is a wrong password | [our choice] |
| 9 | The filler | 128 bytes from the system's generator, written before the name and the password are placed | [our choice] |
| 10 | Afterwards | The private value, the secret in both its forms, the client's copy of the key and the plain block are overwritten, and so are the buffers that hold the name and the password. The MD5 digest that CryptoKit returns holds the key as well and is not: its type has no member that changes it and does not make its layout public, so there is no sound way to overwrite it. Neither are the copies CryptoKit and CommonCrypto make inside themselves | [our choice; Apple SDK interface of CryptoKit, `Insecure.MD5Digest`, which is not marked frozen and has no mutating member] |

With Apple's libraries: MD5 is `Insecure.MD5` of CryptoKit. The encryption
is one `CCCrypt` call with `kCCEncrypt`, `kCCAlgorithmAES`,
`kCCOptionECBMode` and no padding option, a 16-byte key, 128 bytes in and
128 out. Checked against published examples of each algorithm: the call
gives the AES standard's own answer for its first example, and the digests
of the empty string and of `abc` are the MD5 document's.
[Apple SDK header, CommonCrypto/CommonCryptor.h and the CryptoKit interface;
scratch check, 2026-12-12]

**A worked example, made up by us.** Both ends were computed with ordinary
big-integer arithmetic, a library MD5 and a library AES, by a program that
shares no code with the client. It shows our reading of the layout. It
proves nothing about a Mac. The key size is 16 bytes, the smallest we accept,
so that the numbers fit on a line; the filler is not random here: byte i of
the block holds the value i. The name is `ann` and the password is `xyz`,
both made up.

```
server  00 05                                            generator 5
        00 10                                            key size 16
        e0 e5 f6 95 49 39 c2 d2 5a c3 ef e3 48 a2 be 19  prime
        9d a9 10 36 38 1e 5b 28 8a 70 eb ec e9 24 c5 2f  server's public value

client's private value   01 23 45 67 89 ab cd ef 0f ed cb a9 87 65 43 21
client's public value    5d 5d 96 74 17 b9 60 db ba a1 0e 23 75 09 be 00
shared secret            4f 10 30 bb bb b1 0c 45 7a ce 43 24 7b e0 53 a3
MD5 of the secret (key)  9a ad 34 88 4c 09 1b 54 de a0 12 f7 7a ac 5c ef

plain block, 128 bytes
        61 6e 6e 00 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f  "ann", a zero byte, filler
        10 11 12 ... 3e 3f                               filler, bytes 16 to 63
        78 79 7a 00 44 45 46 47 48 49 4a 4b 4c 4d 4e 4f  "xyz", a zero byte, filler
        50 51 52 ... 7e 7f                               filler, bytes 80 to 127

client  cb aa 75 9c bf 68 21 27 00 08 19 31 c3 4c b1 06  the 128 encrypted bytes
        5f 71 9f 10 2e 00 36 a0 34 cf 9a 87 d9 df 98 df
        c3 27 fc 60 c1 4e d8 28 8f 31 41 8c d7 6c af bb
        53 50 1d 0f 30 19 2b d4 c0 53 f7 f8 2c 3d 49 96
        b5 5b 80 8c 68 72 b5 37 62 09 59 2f a2 b0 24 d7
        6e b7 79 b8 a1 03 9e c0 20 1a c7 df ca 0e 46 cd
        47 f9 23 aa ea c7 cb c7 e6 ff ff 51 15 99 eb 3f
        99 0d 99 d7 71 1f 93 8a 20 d2 9a 42 87 91 22 89
        5d 5d 96 74 17 b9 60 db ba a1 0e 23 75 09 be 00  then the client's public value
```

[scratch check, 2026-12-13]

A second case from the same server values shows what rule 7 avoids. With the
private value 25 (`00` fifteen times, then `19`) the shared secret is
`00 2c 0c 9f 52 36 78 6b 53 62 21 79 2c 3e 95 ba`. Its MD5 digest is
`3e f9 ad be 92 17 d0 43 c1 cc d4 69 e0 bf d7 5c` when all 16 bytes are
hashed and `f9 24 5d b5 f6 f3 63 7c 83 e5 f9 89 a8 fa cb eb` when the leading
zero byte is left out: two different keys. Our client never sends this case;
it draws again. [scratch check, 2026-12-13]

### 15.4 What the login protects, in plain words

- It hides the name and the password from someone who only listens, as
  strongly as the server's prime is large. The size is the server's choice.
  [community RFB specification, "Diffie-Hellman Authentication"; inferred]
  One Mac's prime has 4,096 bits, and it is the one that RFC 3526, section
  5, and RFC 5054, appendix A, print, the same on two connections. What
  other Macs send has not been seen. [ard.md, sections 5.6 and 33.1; needs
  our own observation, for other Macs]
- It does nothing against anyone who can answer in the server's place.
  Nothing in the exchange proves who the server is, so whoever completes it
  decrypts the 128 bytes. [inferred from the exchange]
- The session that follows is not encrypted. [RFC 6143, section 9; inferred]
- Our arithmetic is written so that the same steps run whatever the private
  value is (a fixed number of limbs, a fixed window, a table read that
  touches every entry, a final subtraction by mask). It is not claimed to
  run in constant time: the language gives no such promise, and the two
  points above matter far more. [our choice]

### 15.5 What only the vendored kit says

Each of these is what the shipped client does, and needs our own
observation before these notes may state it as how a Mac behaves. None was a
verified protocol fact when it was written down; where one Mac has since
shown it, the row says so and cites `ard.md`.

| # | Subject | The vendored kit | What our client does | Source |
|---|---|---|---|---|
| 1 | Order of security types | None, then 30, then 113, then 2, then 16 | 1, then 30, then 2; 113 and 16 are not implemented | [the vendored RoyalVNCKit, VNCConnection+Handshake.swift, lines 101-123: as the vendored kit has it, to be confirmed by our own observation] |
| 2 | Reading the four fields | Generator as 2 raw bytes, key size as an unsigned 16-bit number, prime and public value as key-size bytes each; no upper limit on the key size | The same layout, with the limit of 15.3 | [the vendored RoyalVNCKit, ARDAuthentication.swift, lines 21-54: as the vendored kit has it, to be confirmed by our own observation] |
| 3 | When the credential is asked for | After the four fields have arrived; a name and a password are wanted | The same | [the vendored RoyalVNCKit, VNCConnection+Handshake.swift, lines 186-193: as the vendored kit has it, to be confirmed by our own observation] |
| 4 | The private value | A random integer below the prime, drawn again while it is zero | 15.3, row 6 | [the vendored RoyalVNCKit, ARDDiffieHellmanKeyAgreement.swift, lines 61-67: as the vendored kit has it, to be confirmed by our own observation] |
| 5 | A public value shorter than the key size | The login is abandoned when the private or the public value does not serialise to exactly key-size bytes. If its serialiser gives the shortest form, as its name suggests (the library behind it was not read), about one login in 128 fails before anything is sent | 15.3, row 7 | [the vendored RoyalVNCKit, ARDDiffieHellmanKeyAgreement.swift, lines 78-82: as the vendored kit has it, to be confirmed by our own observation; inferred for the rate] |
| 6 | The hashed secret | The serialised secret, with no padding of the kit's own: by the same inference, the shortest form | 15.3, row 7 | [the vendored RoyalVNCKit, ARDAuthenticationImpl.swift, line 26: as the vendored kit has it, to be confirmed by our own observation] |
| 7 | The block | 128 random bytes; the name at offset 0 and the password at offset 64, as UTF-8, a zero byte after each; AES-128, ECB, no padding | The same. One Mac has accepted a login of ours made this way, with AES in ECB mode (section 15.6, row 2) | [the vendored RoyalVNCKit, ARDAuthenticationImpl.swift, lines 26-110: as the vendored kit has it, to be confirmed by our own observation; ard.md, sections 6.3 and 33.6, for the Mac] |
| 8 | A long name or password | Cut by characters and then copied by bytes, which can write past its half of the block | Refused (15.3, row 8) | [the vendored RoyalVNCKit, ARDAuthenticationImpl.swift, lines 51-99: as the vendored kit has it, read and not run] |
| 9 | What is sent | The 128 encrypted bytes, then the public value | The same | [the vendored RoyalVNCKit, ARDAuthentication.swift, lines 56-75: as the vendored kit has it, to be confirmed by our own observation] |
| 10 | After the result | A reason string is read after a failed result, because 3.8 was agreed | The same (section 3.8) | [the vendored RoyalVNCKit, VNCConnection+Handshake.swift, lines 204-233: as the vendored kit has it, to be confirmed by our own observation] |
| 11 | Modifier keys | For a server that greeted with minor version 889, four keysyms are replaced on the way out: `0xffe9` and `0xffea` (left and right Alt) by `0xffe7` and `0xffe8` (left and right Meta), and `0xffeb` and `0xffec` (left and right Super) by `0xffed` and `0xffee` (left and right Hyper). It is the only thing the kit does differently for such a server | The same four replacements, keyed on the greeting's minor version. Whether a Mac wants these values is in neither specification | [the vendored RoyalVNCKit, VNCKeyCode.swift, lines 18-26 and 181-204, and VNCConnection+Queue.swift, lines 13-26: as the vendored kit has it, to be confirmed by our own observation] |
| 12 | The pointer in the picture | Not the kit's statement but the first app's, written into the vendored copy's manifest beside its patches: a Mac never draws its pointer into the framebuffer, whatever the client lists | We list Cursor and draw the pointer ourselves (section 8.1) | [field note of the first app, 2026-07-24: not repeated by us; needs our own observation] |
| 13 | Pointer position | Not the kit's code but the first app's patch to its copy: -232 is listed and read as a position with no data. The same app records that a Mac does not send it | Not listed, and no reader for it, until its layout has a source we may rely on (section 8.5) | [the vendored copy's patch, section 8.5; field note of the first app, 2026-07-24: not repeated by us; needs our own observation] |
| 14 | Pixel format | The kit always sends its own format; at the depth the first app asked for it is the 32-bit format of section 4.4 | Section 4.4 | [the vendored RoyalVNCKit, PixelFormat.swift, lines 51-83: as the vendored kit has it, to be confirmed by our own observation] |

### 15.6 What waits for our own observation on a Mac

| # | Question | How to settle it |
|---|---|---|
| 1 | The key size and the generator a Mac sends, and whether the prime is the same on every connection | Settled for one Mac: a key size of 512 bytes, the generator 5, and the same prime on two connections (ard.md, section 33.1). For another Mac: choose type 30, read the four fields, close. No credential is sent |
| 2 | That a Mac accepts our login at all | Settled for one Mac: it accepted a login of a program of ours, made as section 15.3 says, with AES in ECB mode (ard.md, sections 6.3 and 33.6), and later eleven logins of PlusRFB itself, every one of them (section 18.8). For another Mac: one login with a real account, by the account's owner |
| 3 | Whether a Mac wants the public value padded and the secret hashed at full length | Not needed for our client to work (15.3, row 7). One staged login with a secret that begins with a zero byte would record it |
| 4 | The SecurityResult and the reason after a wrong password, and whether a Mac delays or locks out | One wrong password |
| 5 | ServerInit: the pixel format a Mac announces, what its name is, the size with several or scaled displays | In part, on one Mac with one display whose logical size is half its size in pixels: the pixel format is the 32-bit format of section 4.4 and the size is in pixels, after Apple's own login and after a type 30 login alike; the name has 22 bytes in front of it that are no text after Apple's login, and not after a type 30 login (section 3.10). For several displays and for another Mac: any login |
| 6 | Which encodings a Mac sends for our list, and whether it honours the 16-bit and 8-bit formats | In part. In plain RFB after a type 30 login, for the list 1, 16, 5, 0, -239, -223, -224, -250 in the 32-bit format of section 4.4, every rectangle with pixels that one Mac sent was ZRLE (section 18.8). For lists other than ours and inside Apple's encrypted sessions: the same Mac sent ZRLE for a list that began with 16, the zlib picture (6) for one that began with 6, and Raw for one with no other picture; after Apple's message for automatic updates the changes of a moving picture came in the same encoding by themselves; RFB's Cursor pseudo-encoding (-239) came, at 28 by 40, and DesktopSize (-223) answered a change of size (ard.md, sections 12.1, 13.4 and 17.3). It followed a change of the 32-bit format's shifts (ard.md, section 12.2). For our lists with Tight and with the other numbers of section 16.1, and for the 16-bit and 8-bit formats: any session, at each quality preset |
| 7 | Whether it sends a cursor shape, DesktopSize or ExtendedDesktopSize on a change of resolution, LastRect, CopyRect; whether it announces Fence and continuous updates | In part, in plain RFB after a type 30 login: a SetEncodings sent a second time, with Fence and ContinuousUpdates added, brought neither a fence nor the end of continuous updates within 3.1 seconds (section 18.8). For a first SetEncodings that lists them, and for the rest of the row: any session |
| 8 | Whether it answers a request at once or holds an incremental request until something changes, and whether it merges requests | In part, inside Apple's encrypted sessions: one Mac answered a request that was not incremental within a second, gave an incremental one behind it no answer on a still screen in about 12 seconds, and after a DesktopSize gave a request sent before it no answer at all (ard.md, sections 3.4, 17.3 and 33.7). In plain RFB after a type 30 login, the same Mac did not seem to merge requests as the test container does: of a request for everything and an incremental one sent together, only the second seemed to be answered, in five logins of six (section 18.8). Whether it holds an incremental request on a still screen in plain RFB: any session |
| 9 | Which of Alt, Meta, Super and Hyper a Mac's screen sharing takes for Option and for Command, with a key and with a click. `RemoteCore` sends Alt and Super (section 1.4). The vendored kit replaces them by Meta and Hyper for a host that greets as a Mac does, and our client does the same until this is settled (section 15.5, row 11): so the first thing to see is whether Meta and Hyper are Option and Command | Typing and clicking with those keys held |
| 10 | Whether type 2 works with a mirrored DES key (section 3.7), and whether type 2 leaves the list when the Mac's option is off | In part: type 2 can be missing from a Mac's list. A second Mac listed 30, 33, 36 and 35 only, and as far as its owner knew its option for viewers with a VNC password was off; that the option is the reason is our inference (ard.md, sections 1.3 and 33.1). Whether type 2 works: a Mac with a VNC password set |
| 11 | Whether a Mac sends its clipboard to a plain RFB client | Any session |
| 12 | Whether a held key repeats by itself, and what more downs, or an up and a down, do while it is held. Section 5.4 has the two forms of a repeat | Hold a key with a text field in front; then send each of the two forms |
| 13 | What a capital with no Shift, a small letter under Shift, and a Shift that the host's layout would not use (section 1.7, items 2 to 6) type, and what they do to its Caps Lock | The key events of section 1.7, items 2 to 6, with a text field in front |
| 14 | Whether characters sent in the Unicode form are typed at all: a letter from another script, an emoji, an emoji of several scalars. Whether there is a limit like the one of section 1.7, item 13 | Those characters; then forty different ones, one after another |
| 15 | Whether keys and buttons that are down are released when the client closes the connection, and when the connection drops | Close, and then cut the link, with a key and a button held |
| 16 | Whether the bits for buttons 6 and 7 scroll sideways | The two masks of section 5.5 over something wider than its window |

[needs our own observation, every row, as far as the row does not say it is settled; ard.md, at the sections that rows 1, 2, 5, 6, 8 and 10 name, for what one Mac has shown; own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type 30 login, for what rows 2 and 5 to 8 say of plain RFB]

Rows 9 and 12 to 16 are about keys and the pointer. Nothing in section 1 or
in section 5.5 was observed on a Mac. Until it is, each rule there is a
choice as far as a Mac goes, and the code must not be described as right for
one. Section 18.5 says the same for a Windows host, with its own questions.
[section 18.7, for how far the one capture goes; our choice for the rule]

## 16. What our client lists in SetEncodings, and the numbers it uses

### 16.1 The list, in order

The order among real encodings is a hint the server may ignore; the position
of a pseudo-encoding has no defined meaning. [RFC 6143, section 7.5.2]

| Position | Number | Name | Why it is there, and why there | Source |
|---|---|---|---|---|
| 1 | 1 | CopyRect | Moves and scrolls cost 16 bytes. Listed first, as the shipped client does, though by the specification its position should not matter | [our choice; the vendored RoyalVNCKit, VNCConnection.swift, lines 170-236: as the vendored kit has it, to be confirmed by our own observation] |
| 2 | 7 | Tight | The encoding the first app's measurements of the shipped client were made with. Listed at all three pixel formats: it is valid at each (section 9.11) | [our choice; community RFB specification, "Tight Encoding"] |
| 3 | 16 | ZRLE | Lossless, compressed, and seen to work at 32, 16 and 8 bits | [our choice; own observation, 2026-12-12, TigerVNC 1.13.1] |
| 4 | 5 | Hextile | For servers with neither Tight nor ZRLE. No decompressor, so cheap to decode and large on the wire | [our choice] |
| 5 | 0 | Raw | Allowed whether listed or not; listed last so the list says what we mean | [RFC 6143, section 7.5.2; our choice] |
| 6 | -239 | Cursor | We draw the pointer ourselves (section 8.1) | [our choice] |
| 7 | -223 | DesktopSize | So a change of size is announced and does not break the stream (section 8.2) | [our choice] |
| 8 | -308 | ExtendedDesktopSize | Screens, and asking for a size (section 11) | [our choice] |
| 9 | -224 | LastRect | Lets a server start sending before it has counted (section 8.3) | [our choice] |
| 10 | -313 | ContinuousUpdates | Listed only together with -312 (section 12.3) | [our choice; own observation, 2026-12-12, TigerVNC 1.13.1] |
| 11 | -312 | Fence | Listed only together with -313 | [our choice] |
| 12 | -32 + n | JPEG quality level n, one number | From the quality preset. Left out at 8 bits per pixel, where the specification allows no JPEG, and whenever no JPEG is wanted (section 10.1) | [community RFB specification, "JPEG Quality Level Pseudo-encoding" and "Tight Encoding"; our choice] |
| 13 | -256 + n | compression level n, one number | From the quality preset (section 10.2) | [community RFB specification, "Compression Level Pseudo-encoding"; our choice] |

Two rules the list always obeys:

- A number goes in the list only when the decoder or the handler for it is in
  the build (section 2.4). [our choice]
- The list is sent once, after SetPixelFormat and before the first request
  (section 3.11). [our choice]

Not listed, on purpose: RRE (2), CoRRE (4), zlib (6), zlibhex (8), TRLE (15),
Tight PNG (-260), Tight without zlib (-317), X Cursor (-240), Cursor With
Alpha (-314), DesktopName (-307, which the shipped client lists and the first
version leaves out), the fine-grained quality and subsampling ranges, and the
extended clipboard (0xc0a1e5ce, section 14.3).

Not listed, for want of a source: both pointer-position numbers, -232 and
-225. The first version was meant to have pointer position, and the shipped
client lists -232; section 8.5 says why this client does not until the
layout has a source we may rely on, and what would put it in the list.
[our choice; the vendored RoyalVNCKit, VNCConnection.swift, lines 200-205: as
the vendored kit has it, to be confirmed by our own observation]

### 16.2 Every number our client uses, with its source

Encoding and pseudo-encoding numbers are in 16.1 and in the tables that open
sections 7 and 8. The rest:

| Number | What | Source |
|---|---|---|
| 5900 | the registered port | [RFC 6143, section 2] |
| 1, 2, 30 | security types None, VNC authentication, Diffie-Hellman authentication | [RFC 6143, sections 7.2.1 and 7.2.2; community RFB specification, "Security"] |
| 0, 2, 3, 4, 5, 6 | client messages SetPixelFormat, SetEncodings, FramebufferUpdateRequest, KeyEvent, PointerEvent, ClientCutText | [RFC 6143, section 7.5] |
| 150 | client message EnableContinuousUpdates; server message EndOfContinuousUpdates | [community RFB specification, "EnableContinuousUpdates" and "EndOfContinuousUpdates"] |
| 248 | the fence message, both directions | [community RFB specification, "ClientFence" and "ServerFence"] |
| 251 | client message SetDesktopSize | [community RFB specification, "SetDesktopSize"] |
| 0, 1, 2, 3 | server messages FramebufferUpdate, SetColourMapEntries, Bell, ServerCutText | [RFC 6143, section 7.6] |
| bits 0 to 6 of the pointer mask | left, middle, right, wheel up, wheel down, wheel left, wheel right | [RFC 6143, section 7.5.5; community RFB specification, "PointerEvent"] |
| 1, 2, 4, 8, 16 | Hextile mask bits | [RFC 6143, section 7.7.4] |
| 16 and 64 | the tile sizes of Hextile and ZRLE | [RFC 6143, sections 7.7.4 and 7.7.6] |
| 0, 1, 2 to 16, 128, 130 to 255 | ZRLE subencodings | [RFC 6143, section 7.7.5] |
| high four bits `1000`, `1001`; bit 7 clear | Tight control byte: fill, JPEG, basic compression | [community RFB specification, "Tight Encoding"] |
| 0, 1, 2 | Tight filter byte: copy, palette, gradient | [community RFB specification, "Tight Encoding"] |
| 12 | Tight: filtered data shorter than this is not compressed | [community RFB specification, "Tight Encoding"] |
| 4 | Tight: the number of zlib streams | [community RFB specification, "Tight Encoding"] |
| 4,194,303 | Tight: the largest compact length | [community RFB specification, "Tight Encoding"] |
| 2048 | Tight: the stated largest width, which is not relied on (section 9.12) | [community RFB specification, "Tight Encoding"; own observation, 2026-12-12, TigerVNC 1.13.1] |
| bits 0, 1, 2 and 31 | fence flags BlockBefore, BlockAfter, SyncNext and Request | [community RFB specification, "ClientFence"] |
| 64 | the largest fence payload | [community RFB specification, "ClientFence"] |
| 0, 1, 2 | ExtendedDesktopSize reasons | [community RFB specification, "ExtendedDesktopSize Pseudo-encoding"] |
| 0, and not 0 | ExtendedDesktopSize status: carried out, and not carried out | [community RFB specification, "ExtendedDesktopSize Pseudo-encoding"] |
| 16 | bytes per screen entry | [community RFB specification, "ExtendedDesktopSize Pseudo-encoding"] |
| 889 | the minor version that marks an Apple host | [own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only] |
| `0xffe7` to `0xffee` | the eight modifier keysyms of section 15.5, row 11 | [the vendored RoyalVNCKit, VNCKeyCode.swift, lines 18-26: as the vendored kit has it, to be confirmed by our own observation] |

## 17. Where the two specifications differ, and where both are silent

### 17.1 They differ on something a client must do

| # | Subject | RFC 6143 | Community specification | What we do |
|---|---|---|---|---|
| 1 | A version other than 3.3, 3.7, 3.8 | take it as 3.3 (sections 6, 7.1.1, Appendix A); future versions will be 4.x (section 6) | no rule for a client; servers are to take a client's 3.5 as 3.3 ("ProtocolVersion") | section 3.3: minor 3 to 6 is 3.3; a minor above 8 is 3.8, because that is what works on Apple's 3.889 |
| 2 | The bit order of the VNC authentication key | not mentioned (section 7.2.2) | each key byte is used bit-reversed ("VNC Authentication") | mirror each key byte (section 3.7) |
| 3 | The mode of the DES encryption | DES, with no mode named (section 7.2.2) | two independent 8-byte blocks ("VNC Authentication") | two independent blocks |
| 4 | SecurityResult values | 0 and 1 (section 7.1.3) | also 2, too many attempts, with the Tight security type ("SecurityResult") | not 0 is a refusal |
| 5 | The encoding of strings | reason strings are ASCII; the name's encoding is not given (sections 7.1.2, 7.3.2) | often left open in the past, UTF-8 strongly recommended, readers should expect invalid UTF-8 without losing the stream, and a string should be altered only for display and visibly ("String Encodings") | UTF-8, then Latin-1, marked when shown |
| 6 | The colour map after SetPixelFormat | contents undefined (section 7.5.1) | the map is empty ("SetPixelFormat") | never use old entries |
| 7 | SetPixelFormat while a request is outstanding | no rule | forbidden ("SetPixelFormat") | sent once, before the first request |
| 8 | What depth is for | clients do not use it to interpret pixels (section 7.4), yet the CPIXEL rule tests it (section 7.7.5) | should equal the colour bits; some servers send bits per pixel instead ("ServerInit") | our formats' depth equals their colour bits |
| 9 | A request reaching outside the framebuffer | no rule | must be cropped; an empty area can still be answered ("FramebufferUpdateRequest") | always ask for exactly the framebuffer |
| 10 | Several requests outstanding | one update may answer several (sections 3, 7.5.3) | one update answers every request received before it went out, and the client then cannot know it has every update ("FramebufferUpdate") | never count updates against requests |
| 11 | A held key | no rule | the client repeats, and repeats the press only, no releases between ("KeyEvent") | the keyboard layer repeats on the client, each repeat a release and a press; section 5.4 says why the two differ |
| 12 | Pointer buttons 6, 7, 8 | only 1 to 5 are given a meaning (section 7.5.5) | 6 wheel left, 7 wheel right, 8 back ("PointerEvent") | bits 5 and 6 for horizontal steps; bit 7 never |
| 13 | Clipboard text | Latin-1 only (sections 7.5.6, 7.6.4) | Latin-1, plus an extension that changes both messages ("Extended Clipboard Pseudo-Encoding") | Latin-1; the extension is deferred (section 14.3) |
| 14 | When SetColourMapEntries may come | after the first request, and only with a colour-map format (section 7.6.2) | no condition given ("SetColourMapEntries") | accept and drop it at any time |
| 15 | A CopyRect source that an earlier rectangle of the same update changed | servers should avoid it (section 7.7.2) | not mentioned; a source may be anywhere in the framebuffer ("Screen Model") | decode in order; correct either way |
| 16 | Rectangles outside the framebuffer | not mentioned | not allowed ("Screen Model") | protocol error |
| 17 | ZRLE subencodings 17 to 127 and 129 | 17 to 126 unused, 127 and 129 forbidden in ZRLE (sections 7.7.5, 7.7.6) | 17 to 127 and 129 unused ("ZRLE Encoding") | all are protocol errors |
| 18 | Which 3 bytes when both ends would do | not mentioned | the least significant ("ZRLE Encoding") | the least significant; not tried: both groups fit only when every colour bit lies in bits 8 to 23 (section 7.5), and no format we set has that |
| 19 | The flush at the end of a ZRLE rectangle, and tiles not being byte-aligned | stated (section 7.7.6) | not mentioned | section 7.7, step 3 |
| 20 | TRLE | defined, number 15 (section 7.7.5) | number listed, no description ("Encodings") | not announced |
| 21 | DesktopSize | last in its update; keep the top-left part (section 7.8.2) | may come with or without pixel rectangles; keep the picture or ask again in full; servers should send no pixel rectangles with it and no encoding that relies on the old picture ("DesktopSize Pseudo-encoding"); any size change makes the old contents undefined ("Screen Model") | keep the top-left part and ask again in full |
| 22 | LastRect | not defined | defined, -224 ("LastRect Pseudo-encoding") | announced |
| 23 | Pointer position | not defined | named with two numbers, -232 and -225, defined with neither ("ServerInit", "Encodings") | neither is listed until a layout has a source we may rely on (section 8.5) |
| 24 | Padding | send zero, ignore on receipt (section 7) | not mentioned | as the RFC says |
| 25 | When EndOfContinuousUpdates is sent | not defined | contradicts itself: its section on the message says it follows an enable message with a non-zero flag, its section on EnableContinuousUpdates says a zero flag ("EndOfContinuousUpdates", "EnableContinuousUpdates") | section 12.4: sent for a zero flag, and once as the announcement; one server behaves so |
| 26 | The width of a Tight rectangle | not defined | at most 2048 pixels ("Tight Encoding") | not relied on and not enforced: one server sends wider fill rectangles (section 9.12) |
| 27 | Security type 30 | not defined | the exchange, without the byte order of the prime and the public values, padding, hashed length or key size ("Diffie-Hellman Authentication") | section 15 |

### 17.2 Both are silent

| # | Subject | What we do | Still to observe |
|---|---|---|---|
| 1 | A greeting that is not a version message; a major version of 4 or more | section 3.3 | a server with a major above 3 |
| 2 | What a server does when the client picks a type it did not offer | expect a silent close (TigerVNC does that) | other servers |
| 3 | How a non-ASCII password becomes key bytes | UTF-8, first 8 bytes | a server with such a password |
| 4 | Time limits: for the handshake, for the response to a challenge, for an idle connection | our own handshake limit; no idle limit | how long servers wait |
| 5 | The largest name, reason, clipboard text, cursor and framebuffer | sections 3.10, 3.12, 6.4, 8.1 | |
| 6 | A framebuffer, or a rectangle, of zero width or height; an update with no rectangles | sections 3.12, 6.1, 7.1 | |
| 7 | What a client does with a rectangle outside the framebuffer | protocol error | whether any server sends one around a resize |
| 8 | Skipping an unknown message or encoding | impossible; close | |
| 9 | Whether messages can nest | they cannot | |
| 10 | The value of pixel bits outside the colour fields | ignore them; they are not zero | |
| 11 | How to widen a colour of fewer than 8 bits | round, through a table | |
| 12 | Whether a later SetEncodings replaces or adds; whether the order of pseudo-encodings matters | send once | servers that care about CopyRect's position |
| 13 | Hextile: mask bits above 16; a subrectangle outside its tile; ForegroundSpecified together with SubrectsColoured; a colour used before it was given; whether the foreground survives the end of a rectangle | section 7.4 | |
| 14 | The byte order inside a 3-byte CPIXEL | the pixel's own order; verified | |
| 15 | CPIXEL when depth is above 24 but the colours fit in 3 bytes | avoided by our format; TigerVNC sends 3 bytes against the text | other servers |
| 16 | ZRLE: a palette index beyond the palette; a run beyond the tile; bytes left over; an absurd length; a zlib stream that ends or wants a dictionary; a run of one written in the long form | section 7.6 and 7.7: all errors, except the last, which decodes naturally | |
| 17 | Cursor: a size of zero; a hotspot outside the image; the largest size; what a masked-out pixel holds | section 8.1 | |
| 18 | DesktopSize: rectangles after it in the same update; a size of zero | section 8.2 | any live DesktopSize |
| 19 | Pointer position: everything | section 8.5: not listed | any live example, from a client that may list it |
| 20 | Clipboard: characters Latin-1 lacks; carriage returns received; the largest text | sections 5.6, 6.4 and 14.2 | a ServerCutText from any server but TigerVNC (section 14.1 has TigerVNC's); a text that holds a carriage return; one above the limit |
| 21 | What a server does when it cannot share | nothing we can do | |
| 22 | A colour map for 16-bit pixels; entries beyond the map's size | never asked for; TigerVNC refuses the 16-bit case | |
| 23 | How to keep an idle connection alive | nothing in the base protocol | whether servers or networks drop idle connections |
| 24 | Tight: what a stream reset is in zlib terms; the decoder's side of the gradient filter and its wrap-around; the layout of gradient differences at 16 bits and with a 4-byte TPIXEL | sections 9.4 and 9.9 | a server that sends either |
| 25 | Tight: whether a JPEG's size equals its rectangle's, its subsampling, whether it carries its tables; a palette of one colour; a palette index beyond the palette; the padding bits of 1-bit rows; a rectangle of no width or height | sections 9.7, 9.9 and 9.13 | servers other than TigerVNC |
| 26 | Fence: that the answer carries the payload back; any scheme of flow control | section 12.5 | a fence with SyncNext or BlockAfter from a server |
| 27 | Continuous updates: what becomes of the area when the framebuffer changes size | section 12.4: send the area again | any live change of size |
| 28 | How many requests may be outstanding, and how often a client may ask | section 13.3 | a server that queues requests |
| 29 | A second SetEncodings: whether the announcements come again and whether Tight's streams survive | send once | |
| 30 | Several quality levels in one list | list one | |
| 31 | Security type 30: the points of section 15.2 | section 15.3 | a Mac |

## 18. Our own observations

Sections 18.1 to 18.6 are all from scratch clients written from these notes,
over loopback, on 2026-12-12 unless a row says otherwise: the runs of
2026-12-17 in 18.2 were made with our own client, and the cells of 18.5 for
a Mac come from section 18.8, which says how that was observed. Nothing was
captured to a file. To turn any of these into a committed test, record it
again with the relay of this package's capture tool (the script in its
`scripts` folder), and scrub the recording as the package's rule for
captures says, before it is committed. Five recordings of the test container
of section 18.2 are in the package since 2026-12-13, in
`Tests/PlusRFBTests/Captures`: the handshakes of 3.3 and 3.7, and a part of
the screen as Raw, Hextile, ZRLE and Raw again in each of the three formats
of section 4.4. Each has a note that says what is in it, and the tests play
all of them to the client. Section 18.7 is the capture that
section 1 and the pointer observations of section 5.5 cite. It was made
another way: its client was written from RFC 6143, and a program of ours at
the server's end wrote down what arrived. Section 18.8 is PlusRFB itself,
logged in to a Mac with type 30 on 2026-12-16; nothing of it was captured to
a file either.

### 18.1 macOS 27.2.1 Screen Sharing: the greeting and the type list only

The client connected, read 12 bytes, sent a version, read what came next
within 1.5 seconds, and closed. It chose no type and sent no credential. The
bytes are the table of section 15.1. They were seen by two clients written
independently of each other, and again later the same day.

To see it again: on a Mac with Screen Sharing on, make the same exchanges
against its port 5900. The list depends on the Mac's settings.
[own observation, 2026-12-12, macOS 27.2.1 Screen Sharing, greeting only]

### 18.2 TigerVNC 1.13.1 (the test container): the handshake, pixel formats and the core encodings

| # | What was done | What was seen |
|---|---|---|
| 1 | Greeting read; answered 3.8, 3.7, 3.3 in turn | `RFB 003.008`; then `01 01` (one type, None) for 3.8 and 3.7, and `00 00 00 01` for 3.3 |
| 2 | Full handshake in each version | 3.8: SecurityResult `00 00 00 00` after choosing None. 3.7 and 3.3: no SecurityResult; ServerInit followed ClientInit directly |
| 3 | In 3.8 and 3.7, chose type 2 or type 0, neither offered | the server closed without sending a byte (its log: "Requested security type not available") |
| 4 | ServerInit | 810 by 610; 32 bits per pixel, depth 24, little-endian, true colour, maxima 255, shifts 16, 8, 0; a 22-byte name |
| 5 | The animation frozen; the same picture fetched as Raw, Hextile and ZRLE in each of: 32 bits little-endian and big-endian with shifts 16, 8, 0; 32 bits little-endian and big-endian with shifts 24, 16, 8; 32 bits with shifts 20, 10, 0; 32 bits with depth 16 and 5-6-5 colours; 16 bits little-endian and big-endian; 8 bits with shifts 5, 2, 0 and with shifts 0, 3, 6 | within each format the three decodes were identical. The five 32-bit formats with 8 bits per colour gave the same picture as each other; the 32-bit format with 5-6-5 colours gave the same picture as the two 16-bit formats. Repeated on five different pictures for the three formats of section 4.4 |
| 6 | 32 bits per pixel with depth 32, and with depth 25, colours in the low 3 bytes, ZRLE | decoding with 4-byte CPIXELs (the text of both specifications) lost step in the first rectangle; decoding with 3-byte CPIXELs matched Raw |
| 7 | No SetPixelFormat at all, the three encodings | identical decodes in the server's own format |
| 8 | The animation running; 200 incremental updates as ZRLE (32 and 16 bits) and as Hextile (32 and 8 bits); then frozen, and compared with a fresh Raw fetch | identical. ZRLE: 11,027 rectangles through one decompressor. Hextile: 8009 rectangles |
| 9 | A window moving a few pixels per step; CopyRect listed with ZRLE, with Hextile, with Raw, at 32, 16 and 8 bits; then frozen and compared with Raw | identical; between 389 and 641 CopyRect rectangles per run. In a fifth run, counted: 492 CopyRect rectangles, 179 of them with source and destination overlapping |
| 10 | ZRLE's first two and last four compressed bytes of every rectangle | the first rectangle of a connection began `78 9c`; later ones began with bytes that are no zlib header; every one ended `00 00 ff ff` (10,615 rectangles on one connection, 1755 on another); no compressed and no decompressed byte was ever left over |
| 11 | -224 listed | every update announced 65,535 rectangles and ended with LastRect |
| 12 | -239 listed | first rectangle of the first update: a Cursor of 0 by 0 with no data. After a PointerEvent over a text field: a Cursor of 9 by 16, hotspot 4, 8, whose mask drew an I-beam with the most significant bit leftmost |
| 13 | -239 not listed | the pointer was part of the framebuffer pixels |
| 14 | -232 and -225 listed by the scratch client, pointer moved by PointerEvent | no rectangle with either number |
| 15 | An X client rang the bell three times | three single bytes `02` |
| 16 | An X client set the clipboard and exited | no ServerCutText arrived in this run. In the later run of section 18.3, where the X client that owned the clipboard stayed alive, one arrived each time (sections 6.4 and 14.1) |
| 17 | 8 bits per pixel with the true-colour flag at 0 | one SetColourMapEntries, first colour 0, 256 entries, before the first update; the three encodings then agreed through that map |
| 18 | 16 bits per pixel with the true-colour flag at 0 | the server closed (its log: "invalid pixel format") |
| 19 | An incremental request on a frozen screen | no answer in 10 seconds |
| 20 | 32-bit Raw and Hextile, bits outside the colour fields | set in 6400 of 494,100 pixels of one picture |

To see them again: start the test server, freeze its picture when a still
frame is wanted (stop the process that draws it), and run a client that
decodes each encoding into its own buffer and compares the buffers.

Seen again later the same day, on a fresh container of the same image with
the picture moving: row 1's `00 00 00 01` for 3.3; row 3 for type 2 in 3.8
and in 3.7, with the same log line; row 6 for depth 32 (the 4-byte reading
failed in the first rectangle on a palette index of 124 against a palette of
14, and the 3-byte reading decoded a whole 810 by 610 frame in 11
rectangles); row 10 (`78 9c` first, other first bytes later, `00 00 ff ff`
at the end of all 11 rectangles); and row 20, with 83,802 of 494,100 pixels in
Raw and 80,203 in Hextile.

One more, on 2026-12-13, on a container of the same image at 800 by 600 with
the picture moving: Raw and Cursor listed, LastRect too in all but 8 of 232
new connections, and one request for the whole screen or for 128 by 64 pixels
of it, not incremental, in 168 of them with an incremental request right
behind it. Section 5.3 has what came: one first answer in five held the
pointer's shape and no pixel. [own observation, 2026-12-13, TigerVNC 1.13.1]

And on 2026-12-17, with our own client and the test of the package's live
suite that times the whole picture: six runs of 120 new connections to a
container of the same image at 800 by 600, at the balanced list, each held
until every pixel of the screen had come, timed from the first surface,
which the client makes as it sends the request for everything, to the end of
the update that brought the last missing pixel. Three ran with the rule of
section 13.3 and, between them, three with the rule before it (an
incremental request sent with the first, and one at every update header),
built from the commit before the change; later, more runs of today's rule
alone, some on a much busier Mac. Section 5.3 has the figures. The Mac was
busy with other work throughout, so the times are indicative only.
[own observation, 2026-12-17, TigerVNC 1.13.1]

### 18.3 TigerVNC 1.13.1 (the test container): Tight and the extensions

Made on 2026-12-12 with a second scratch client, written from the two
specifications and nothing else, that speaks to loopback only and sends no
credential. Every statement in sections 8 to 14 that carries an "own
observation" note for TigerVNC came from one of these exchanges.

| Exchange | What it does |
|---|---|
| Tight against Raw | Two connections with the same pixel format. One lists Tight without a JPEG quality level, the other Raw only. Both ask for the whole framebuffer at the same moment, each decodes what it gets by the rules of section 9, and the two pictures are compared pixel by pixel. Run at every pixel format of the table in section 9.5 |
| Tight counted | One connection with Tight and a quality level. It parses 120 updates and counts what the server sent: compression types, filters, stream numbers, reset bits, sizes, JPEG headers. A wrong rule shows as a lost stream |
| Announcements | Lists Fence, ContinuousUpdates and ExtendedDesktopSize, and prints what arrives before any request; then SetDesktopSize, fences of its own, and the enable message with each flag. Run again without Fence in the list |
| Requests | What one request, and five at once, are answered with; with and without ExtendedDesktopSize listed |
| Starving | Continuous updates with the fence answers held back, then released; the same in request mode |
| Rates | Updates per second for each request strategy, on loopback and against a second instance behind an emulated link with 40 ms of added delay and 20 Mbit/s |
| Pointer | Both pointer-position numbers listed, the pointer moved by this connection and by a second one |
| Clipboard | The clipboard set inside the container by an X client that stays alive; ClientCutText in several byte forms; the same with the extended clipboard listed |

[own observation, 2026-12-12, TigerVNC 1.13.1]

To see them again: start the test server at 2560 by 720 (the animation has
no window manager and no pointer image, and the server is started with
resizing turned off, which limits what sections 8.1 and 11.2 could observe),
and run a client that performs the exchange and prints what the server
sends.

Not checked at all: any server other than TigerVNC 1.13.1; the gradient
filter on the wire; stream resets on the wire; a successful SetDesktopSize; a
DesktopSize or ExtendedDesktopSize caused by a real change of size.

### 18.4 Scratch computations

| What | Result |
|---|---|
| DES, mirrored key, against the shipped client's DES, five keys | identical 16 bytes each time (section 3.7) |
| `CCCrypt` with a 16-byte output buffer | success, 16 bytes written |
| Every worked example and every "must refuse" input of sections 7 and 8 | decoded, or refused, as written |
| The same, again, with a second checker written independently of the first, together with every byte string of sections 3 to 8 and the VNC authentication responses through `CCCrypt` | 104 checks, all as written. Both of these checkers hold their byte strings in their own source, copied by hand from the drafts this file was put together from. They were run again on 2026-12-13 and still pass, and they would pass whatever this file said: they do not read it |
| Everything that was meant to be read literally in this file as it was first put together (544 code spans and lines of code blocks, 441 of them distinct), compared with the same in the drafts it was put together from (2026-12-13) | Two had been changed when the file was put together, both by a pass that wrote thousands separators into numbers and did not stop at code: the key string of eight digits in section 3.7, which as printed gave another response than the one beside it, and a count inside the example of section 8.3. Both are restored here. Four more differ on purpose, in wording changed at that time; none is a vector |
| A third checker that takes its byte strings from this file's own text and computes each stated result again, with code of its own: the responses of section 3.7; the seven tiles, eight run lengths and eleven refusals of 7.6; both rectangles of 7.7 as stored blocks and as real deflate output, and its inputs to refuse; the nine compact lengths of 9.8; every row of 9.14; the Latin-1 bytes of 14.1; the whole exchange of 15.3 and its second case (2026-12-13) | 115 checks, all as written. Run on a copy of this file with the changed key string put back, it fails on that string and on nothing else |
| The real deflate output of section 7.7, regenerated with zlib 1.2.12 at level 6 with a sync flush per rectangle | byte for byte the same |
| Rounding against bit repetition for 1 to 8 bits | equal except for 5 and 6 bits |
| The Tight vectors of section 9.14 and the compact lengths of section 9.8 | produced and decoded by a scratch program; the compact-length reader and the gradient loops of three independent client designs reproduce them |
| What ImageIO reports for a JPEG cut short or damaged, before and after the pixels are decoded (2026-12-13) | section 9.7, rule 7 |
| Whether Core Image reads the fourth byte of a BGRA surface as alpha (2026-12-13) | it does: a pixel stored with 0 there came out fully see-through, with 128 half blended, with 255 as stored (section 4.4) |
| A type 30 exchange, both ends, with ordinary big-integer arithmetic, a library MD5 and a library AES (2026-12-13) | section 15.3 |
| Our Montgomery exponentiation against a reference `pow`, 128 cases from 64 to 4,096 bits, built with and without optimisation (2026-12-13) | all agree |
| The package's own `BigUInt.modPow` against Python's integers and three-argument `pow`, which share no code with it: 5,284 cases from fixed seeds, moduli from 2 to 4,096 bits with those just below, at and above every multiple of 64 bits up to 513 among them, moduli of special shapes (3, 2^64 - 1, 2^64 + 1, 2^127 + 1, 2^128 - 1, 2^4096 - 1 and others), bases 0, 1, 2, m - 2 and m - 1, exponents of 0, 1, 2, all ones, one bit and a long run of zeros, zeros in the middle, and of no bytes, and values written with zero bytes in front; built with and without optimisation (2026-12-16) | all agree, and every value read back gives its bytes again. The tests of `BigUInt` hold 37 of these cases |
| What the system's `inflate` does with good data followed by damage: the 23 bytes of section 7.7 given at once, a byte at a time, and with 3 bytes of room (2026-12-13, zlib 1.2.12 of macOS 27.2) | the same 8 bytes come out each way, and the call that meets the damage can be the one that writes them: section 7.7 |
| The longest valid form of a ZRLE tile, for every tile size and CPIXEL size, and the rectangle limit of section 7.7 against the most its tiles can decompress to, for every rectangle up to 400 by 400 (2026-12-13) | section 7.6: the larger of two figures; the limit is never below it, by at least 525 bytes |
| Whether a slice of a received piece of bytes keeps the whole piece alive: 2,000 pieces of 256 KiB, one byte of each kept (2026-12-13) | it does: 503 MiB stayed in memory for 2,000 kept bytes. With each piece counted at its whole size and reading stopped at 8 MiB, the same input stayed within 8.25 MiB (section 19, row 24) |
| The cleaning of section 2.2, on its example and on a zero-width space, an isolate and its end, a byte-order mark and a soft hyphen (`61 e2 80 8b 62 e2 81 a6 63 e2 81 a9 ef bb bf 64 c2 ad 65`), with the Unicode 16.0 categories of Python's own tables (2026-12-16) | "Wrong  drowssap" and "a b c  d e", as our client gives them |
| The example of section 8.2, 4,001 changes of size in one update, played to our own client from a script, cut four ways (2026-12-16, and again 2026-12-17) | one surface of 65 by 64, the left 64 columns of the old picture in it, and one request for everything: at the next update header on 2026-12-16, and when that update ended on 2026-12-17, after section 13.3 had changed. Before section 8.2 bounded it, the same update cost 4,001 surfaces, 4,001 sizes for the owner and 4,001 requests in a quarter of a second |

A check that does not read this file cannot vouch for it. Whoever changes a
byte string here runs the third checker again, or one like it, on the file as
it then stands.

"TigerVNC" below is the 1.13.1 of the test container. "Open" means nobody has
looked. Every row is open for every server not named.

### 18.5 Per server

| # | Question | TigerVNC 1.13.1 | macOS Screen Sharing | TightVNC on Windows |
|---|---|---|---|---|
| 1 | Does it send Tight when asked? | Yes | Open | Open |
| 2 | Does it send JPEG in Tight, and at 16 bits per pixel? | Yes, yes; none at 8 bits | Open | Open |
| 3 | Does it ever use the gradient filter? | Not seen at any setting tried | Open | Open |
| 4 | Does it ever set a reset bit? | Not seen | Open | Open |
| 5 | Which stream does each filter use? | Copy 0, palette of two 1, larger palette 2 | Open | Open |
| 6 | Are Tight rectangles ever wider than 2048? | Fill rectangles, yes | Open | Open |
| 7 | Does a JPEG always match its rectangle's size? Subsampling? Progressive? Own tables? | Always; none, 2x1 and 2x2; never; always | Open | Open |
| 8 | Is the TPIXEL 4 bytes when depth is 32? | Yes | Open | Open |
| 9 | Does it use LastRect with 65,535? | For every update with pixels | Open | Open |
| 10 | Does it answer the first request with ExtendedDesktopSize alone? | Yes | Open | Open |
| 11 | Does it accept SetDesktopSize? With what statuses? Does the answer need a request? | Refuses with status 1 as configured; the answer came with the next request; success not seen | Open | Open |
| 12 | Where in an update does DesktopSize stand, and do pixel rectangles share the update? | Not seen (the size cannot change) | Open. Inside Apple's encrypted sessions DesktopSize came at the start and for a change of size, but where it stood in its update was not written down (ard.md, sections 17.3 and 33.9) | Open |
| 13 | Does it announce Fence and continuous updates, and under what condition? | Both, and continuous updates only if Fence is listed | In part, in plain RFB after a type 30 login: neither within 3.1 seconds of a SetEncodings, sent a second time, that listed both (section 18.8) | Open |
| 14 | Which fences does it send, and does it stop without answers? | Two per update, Request + BlockBefore; yes, it stops | Open | Open |
| 15 | Does it merge outstanding requests? | Yes | Seemingly not, in plain RFB after a type 30 login: of a request for everything and an incremental one sent together, only the second seemed to be answered, in five logins of six (section 18.8) | Open |
| 16 | Does it answer an incremental request when nothing changed? | Not testable on the test screen, which always changes. A request for an empty area got no answer in 1 second. | Not seen to, inside Apple's encrypted sessions: on a still screen an incremental request had no answer in about 12 seconds (ard.md, sections 3.4 and 33.7) | Open |
| 17 | Does it send a pointer-position rectangle, under which number, with data? | No | Open for -232 and -225, which no session listed; the first app's field note of 2026-07-24 says it does not. Inside Apple's encrypted sessions it sent a place that seems to be the pointer's in a rectangle of an encoding of Apple's own, with no data (ard.md, section 13.3) | Open |
| 18 | Does it send an empty Cursor rectangle? What is the largest shape? | Empty, once; no other shape seen | In part, inside Apple's encrypted sessions: shapes of 28 by 40, and of 14 by 20 at half the size; whether an empty one comes was not seen (ard.md, sections 13.3 and 13.4) | Open |
| 19 | Is cut text Latin-1 in both directions? What becomes of other characters? | Yes; question marks | Open | Open |
| 20 | Does it support the extended clipboard? | Yes | Open | Open |
| 21 | What do the quality and compression levels change? | Subsampling by quality level; sizes | Open | Open |

[own observation, 2026-12-12, TigerVNC 1.13.1; field note of the first app, 2026-07-24, for the Mac's cell of row 17: not repeated by us; own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type 30 login, for the Mac's cells of rows 13 and 15; inferred, for row 15; ard.md, at the sections that the Mac's cells of rows 12 and 16 to 18 name]

**Keys and the pointer.** The table above is about the picture and the
extensions. For key and pointer events the one server observed is the X
server of section 18.7, and sections 1.7 and 5.5 have what it did. Nothing
there was observed on a Mac or on a Windows host. Until it is, each rule that
rests on it is a choice, and the code must not be described as right for
either. For a Mac the questions are rows 9 and 12 to 16 of section 15.6. For
a Windows host:

- What a VNC server on Windows does with Super, and whether Control and Alt
  from a client act as they do on a local keyboard.
- Whether a lone press and release of Alt or of Super does what it does on a
  local keyboard.
- Whether it acts on Control, Alt and Delete sent as three keys.
- Key repeat, wrong Shift hints, characters in the Unicode form and in the
  bare U+00A0 to U+00FF form, and what stays down after a disconnect: the
  same questions as for a Mac.

[needs our own observation]

### 18.6 Not settled by any server yet

1. The layout of gradient differences at 16 bits per pixel and with a 4-byte
   TPIXEL (section 9.9). Vector G4 holds our reading.
2. That the decoder's gradient arithmetic wraps as we read it (section 9.9).
   Vectors G1 to G3 hold our reading.
3. What a reset is in zlib terms (section 9.4). Vectors Z4 and Z5 hold our
   reading.
4. Whether a server sends a Tight rectangle of zero width or height, and
   whether its control byte is there (section 9.13).
5. Whether a server sends a palette of one colour, or an index outside its
   palette (section 9.9).
6. Whether a compact length of 2,097,152 or more occurs (section 9.8).
7. A successful SetDesktopSize: the rectangle that reports it, the content
   that follows, and how fast (section 11.2).
8. A request that a server passes on and carries out later, and the
   rectangle that then reports it (section 11.1).
9. A layout with more than one screen (section 11.1).
10. What a server does with the area of continuous updates when the
    framebuffer changes size (section 12.4).
11. A fence with SyncNext or BlockAfter from a server (section 12.5).
12. Whether any server queues requests, so that two outstanding bring two
    updates (section 13.3).
13. Whether any server answers incremental requests at once with empty
    updates, and so needs the ceiling of section 13.3.
14. What a server does when SetEncodings is sent a second time in a
    connection: whether Fence and continuous updates are announced again, and
    whether the zlib streams of Tight survive. The specifications say "the
    first time" for the announcements and nothing about the streams. Our
    first version sends SetEncodings once.
15. What a server does with two quality levels in one list (section 10.1).
16. The effect of the request strategies with a real decoder and on a real
    device. The table of section 12.6 is from a client without decoding cost on a
    busy machine.

[needs our own observation; each item names the section that explains it]

### 18.7 Xtigervnc 1.13.1 with the X library 1.8.7: key and pointer events

Several facts of sections 1 and 5.5 are not in the RFC. They rest on our own
observation of one real server, cited as
`[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]`.

- **What was observed.** A client of our own, written from RFC 6143, sent key
  and pointer events (sections 1.1 and 5.5) to an Xtigervnc server, which is an
  X server and a VNC server in one process. One X client of our own held the
  keyboard focus and wrote down every event it received in two layers: what
  the server delivered (its key code and the modifier state), and what the X
  library makes of that (the keysym number, the name `XKeysymToString` gives
  the number, and the text `XLookupString` gives the press). "Arrived as its
  character" in section 1 means that this text is the character. The server
  had its default layout, the US one, unless a paragraph says otherwise.
- **How to observe it again.** Run Xtigervnc with no window manager and one X
  client that selects key, button and motion events on a full-screen window,
  sets the input focus to it, and follows the server's key map (it answers
  every `MappingNotify` event with `XRefreshKeyboardMapping`). Connect an RFB
  client with security type None and send the values. Send one ordinary key
  first, and start a fresh server for every sixteen characters its layout
  lacks: section 1.7, items 13 and 14, says why.
- **How far it goes.** One server, one version, one day. It says nothing
  about a Mac, about Windows or about any other VNC server. Sections 15.6
  and 18.5 list what still needs those.

### 18.8 macOS 27.3 Screen Sharing: PlusRFB after a type 30 login

On the night of 2026-12-16 PlusRFB itself logged in to a Mac with type 30;
eleven of those logins are written down. The Mac was the second one of
`ard.md`, section 33.1, the Mac of all the sessions there: Apple silicon,
macOS 27.3, one display of 2880 by 1800 pixels, 1440 by 900 logical. The
client was a debug build of a version of PlusRFB that has the type 30 login
of section 15.3, driven by a test through a forward from this machine's
loopback address to the Mac's port 5900, with a real account of that Mac
whose name and password were in a file that only the user who ran the test
could read. Each run logged in, waited up to 20 seconds for a whole picture,
then sent SetEncodings a second time with Fence (-312) and ContinuousUpdates
(-313) added, waited 3 seconds more and closed. It sent no key, no pointer
event and no clipboard text, and it printed what it saw, never the account,
the password or the desktop's name. Every line was kept for the first two
runs. For the other nine a line added for the trial also printed each request
sent and the place and size of the first 90 rectangles with pixels, and only
those lines and a summary of the run were kept. No pixel was looked at or
kept. [own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type
30 login]

| What | What was seen |
|---|---|
| the list of logins, first two runs | 30, 33, 36, 35 |
| type 30, first two runs | the generator 5, a key size of 512 bytes, a prime whose first byte is not zero, SecurityResult 0 |
| the login | accepted in all eleven runs; from the moment the client asked its owner for the account to connected, 1.1 to 2.8 seconds, its own arithmetic included |
| ServerInit, first two runs | 2880 by 1800; 32 bits a pixel, depth 24, little-endian, true colour, maxima 255, shifts 16, 8 and 0: the 32-bit format of section 4.4 field by field (its padding was not printed); a name field 22 bytes shorter than after Apple's own login on the same day (section 3.10) |
| what the client sent then | SetPixelFormat with that 32-bit format, SetEncodings with 1, 16, 5, 0, -239, -223, -224 and -250 (the compression level 6), which are the numbers of section 16.1 that this build had a decoder or a handler for, and the requests below |
| rectangles with pixels | ZRLE, every one, in all eleven runs |
| Fence and continuous updates, first two runs | neither a fence nor EndOfContinuousUpdates within 3.1 seconds of the second SetEncodings |
| the end | every run was closed by the test, none by the Mac or by an error |

[own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type 30
login]

**Two requests at once, and one held back.** The first six runs sent, once
ServerInit was in, what section 3.11 then said: SetPixelFormat, SetEncodings, a
request for the whole framebuffer that was not incremental and an incremental
one, in one piece; and then one more incremental request for each update that
came. In five of the six no whole picture came within 20 seconds. Those five
got 66 to 101 rectangles with pixels in 66 to 102 updates, and in the four
whose rectangles were written down, each one written down was at most 328 by
60 pixels and lay within the top 60 rows of the screen. In the first of the
six the whole picture came 5.3 seconds after connected. The last five runs
differed in one thing, changed for the trial: the incremental request of the
first piece was held back until the first update began to arrive. In all five
the first rectangle with pixels was the whole screen, 2880 by 1800, in ZRLE,
and each run received 8.3 MB in all, in 4 to 7 updates. The first update
began 0.85 to 1.12 seconds after the request for everything went out, and
the whole screen was in 2.0 to 5.7 seconds after that.
[own observation, 2026-12-16, macOS 27.3 Screen Sharing, after a type 30
login]

So a second request that reaches this Mac before it has answered the first
seems to take the first one's place, and a request for everything is lost
that way. That is our inference: what the Mac did with the first request was
not seen, and in one run of six the whole picture came all the same. Section
3.11 says what follows for the order our client sends in. [inferred]

**With the rule of section 13.3.** In the first hours of 2026-12-17 the same
client, with that rule built in, logged in to the same Mac eight times: the
first rectangle with pixels was the whole screen every time, 2.3 to 6.8
seconds after the request for everything, and 8.3 MB came in 4 to 21 updates.
The request for everything went out alone, and the first incremental request
0.9 to 1.1 seconds later in the runs whose requests were looked at, at the
header of the rectangle that was the whole screen. A draft of the rule had
brought the same in eight logins of eight an hour before.
[own observation, 2026-12-17, macOS 27.3 Screen Sharing, after a type 30
login]

**How far it goes.** One Mac, one account, one night, one list and one pixel
format. Nobody changed the size, typed or moved the pointer, and nobody
looked at the screen, so what it showed, and what changed near its top, is
not known. The client counted only rectangles with pixels, so whether a
cursor shape, DesktopSize or LastRect came was not written down. No login of
type 2 was tried. [own observation, 2026-12-16, macOS 27.3 Screen Sharing,
after a type 30 login; inferred]

To see it again: a client with the type 30 login of section 15.3 and a real
account of the Mac, with its owner's leave, through a forward from loopback
to the Mac's port 5900. Write down every request sent and the place and size
of every rectangle; then do it once more with the incremental request held
back until the first update begins. Never write down the account, the
password or the desktop's name. [inferred]

## 19. Limits our client sets

Neither specification gives a size limit or a time limit for anything. Every
number below is ours. It is here so that each bound in the code has a
written source like every other fact, and so that changing one is a change
to this table first. "Protocol error" means: the connection is closed and
the failure names what was out of bounds. Nothing is allocated, and no loop
bound is taken, from a wire value that has not passed its row.
[our choice, every row; both sources are silent]

| # | Value from the wire | Bound | On violation |
|---|---|---|---|
| 1 | reason string length (sections 3.4, 3.5, 3.8) | at most 4,096 bytes are read; a length above 65,536 is not read at all | the refusal is reported with what was read, or with no reason |
| 2 | desktop name length (section 3.10) | 1,024 bytes kept, the rest read and dropped; above 65,536 | protocol error |
| 3 | type 30 key size (section 15.3) | 16 to 512 bytes | the login fails before the prime is read |
| 4 | type 30 name and password | at most 63 UTF-8 bytes each, no zero byte | authentication failure before anything is sent |
| 5 | framebuffer width and height, at ServerInit and at every resize | each from 1 to 16,384, and at most 40,000,000 pixels in all | the connection fails before a surface is allocated |
| 6 | number of rectangles | the field's own range; LastRect may end the update sooner | |
| 7 | a pixel rectangle | inside the framebuffer as it is at that point of the update, in arithmetic wider than 16 bits; a width or height of zero draws nothing and its data is still consumed | protocol error |
| 8 | CopyRect source | inside the framebuffer | protocol error |
| 9 | Hextile mask | no bit above 16 unless the Raw bit is set | protocol error |
| 10 | Hextile subrectangle | inside its tile | protocol error |
| 11 | ZRLE length n | at most `2 * (tiles + width * height * (bytes per CPIXEL + 1)) + 1024` | protocol error |
| 12 | ZRLE subencoding, palette index, run; a tile longer than the larger figure of section 7.6 | section 7.6 | protocol error |
| 13 | the output of any zlib block | exactly the expected count: never more is accepted, less is an error, input left over is an error | protocol error |
| 14 | Tight control byte and filter byte | defined values only; gradient not at 8 bits per pixel | protocol error |
| 15 | Tight compact length | at most 4,194,303 by its format; 0 where bytes are due | protocol error |
| 16 | Tight palette index | below the palette's count; the lookup table always has 256 entries | protocol error |
| 17 | Tight JPEG length | at least 2 and at most the larger of 65,536 and 8 times width times height | protocol error |
| 18 | Tight JPEG content | section 9.7: it begins `ff d8`, the system decoder calls it a JPEG with one image, its width and height equal the rectangle's, and the decoder reports the image complete once the pixels have been decoded | protocol error |
| 19 | cursor width and height | at most 1,024 each | protocol error, before any byte of it is read |
| 20 | ExtendedDesktopSize screens | the field's own range (255); the first 16 are kept | the rest are read and dropped |
| 21 | ServerCutText length | 1 MiB kept, the rest read and dropped; a length with its top bit set | protocol error |
| 22 | fence payload length | at most 64 | protocol error |
| 23 | SetColourMapEntries | the field's own range; never stored | |
| 24 | bytes received from the transport and still held for the decoder. Each received piece (at most 256 KiB) counts at its whole size from the moment it arrives until nothing waiting refers to any part of it: a kept slice of one byte keeps the whole piece in memory, so the whole piece is what is counted | reading stops at 8 MiB and resumes below 2 MiB | no error: the server is held back by TCP. The count cannot pass 8 MiB and one piece |
| 25 | items framed and not yet decoded | reading stops at 32,768 and resumes below 8,192. The count cannot pass 163,841: a piece is asked for only while fewer than 32,768 items wait, and one received piece of 256 KiB can add at most 131,074. An update of no rectangles is 4 bytes and two items, and no whole message makes more items for its bytes. The two items more are there because the first two bytes of a piece can make four: when the first is the last byte of what stands before a rectangle's data, the second is all of that data (one tile of Hextile that is nothing but its mask, one pixel of 8 bits) and the rectangle is the last of its update, they give the rectangle's beginning, its bytes, its end and the update's end. The 2 bytes then left over at the end of the piece are a header that is not whole and give none [our choice for the two marks; inferred from the layouts of sections 6.1 and 7 for the rest; scratch check, 2026-12-13: our own framer made 131,074 items of a piece of 262,144 bytes built that way, and at every cut of a stream of the smallest messages of every kind twice a piece's items were at most its bytes and six] | no error: the server is held back by TCP |
| 26 | updates received and not yet shown while continuous updates are on | 16; or 8 at a moment when row 24 or 25 stops the reading | no error: the client turns continuous updates off and goes on by requests (section 12.4) |
| 27 | a unit the reader must hold whole before it can pass it on: a Tight JPEG, a Tight palette, the kept part of a cut text, a fence's payload | the unit's own row (15 to 17, 21, 22); the largest is a JPEG of 4,194,303 bytes. One unit at a time is being put together, and it is counted beside row 24, not in it, so that waiting for its last bytes can never stop the reading it waits for | protocol error by the unit's own row |
| 28 | JPEG pixels decoded and not yet in the framebuffer | the larger of 32 MiB and the framebuffer's own size | no error: further decodes wait |
| 29 | bytes the client wants to send and the transport has not taken | 4 MiB | the connection fails as "the host is not reading" |

What the client itself never exceeds:

| # | What | Bound |
|---|---|---|
| 30 | ClientCutText | 1 MiB after conversion; a longer text is refused and nothing is sent |
| 31 | wheel steps per call of `scroll` | 64 on each axis |
| 32 | update requests, the non-incremental ones of sections 8.2 and 13.3 included | two outstanding by our own count; none while two updates are received and not yet on screen; at most 120 a second. After a request for everything, none but such a request until its picture has come (section 13.3); and that request again at most 3 times for one picture, when an update that could answer it ends without it |
| 33 | time to connect | 15 seconds |
| 34 | time from the transport being ready to ServerInit | 20 seconds, not counting the time the owner takes to supply a credential nor the login's arithmetic |
| 35 | an idle connection | no limit of the protocol's: an incremental request may rightly go unanswered for ever (section 5.3). TCP keep-alive is on with three figures set, because the system's own would leave a dead path unnoticed for about ten minutes: the first probe after 30 seconds without traffic, then one every 5 seconds, and the connection fails after 3 unanswered probes, about 45 seconds after the path went silent |

[our choice, every row. For row 35: Apple SDK interface of Network,
`NWProtocolTCP.Options`, for the three settings; scratch check, 2026-12-13,
macOS 27.2, for the system's own figures, 75 seconds between probes and 8
probes, which with a first probe after 30 seconds come to 630 seconds. iOS's
own figures were not read]

## 20. Test vectors, by section

Each of these is bytes in and pixels, bytes or a refusal out, made by us.
None was taken from another project.

| Section | Vector |
|---|---|
| 2.2 | A host's string with a right-to-left override in it, as it is shown |
| 3.7 | VNC authentication: four key strings, one challenge, the responses |
| 3.13 | Five handshake transcripts: 3.8 with None, 3.3 with VNC authentication, 3.7 with None, a refusal before any type is agreed, a refusal after the response |
| 5.1 to 5.6 | One example of every core message the client sends |
| 6.2 to 6.4 | SetColourMapEntries, Bell, ServerCutText |
| 7.2 | Raw, 2 by 2, in the three formats |
| 7.3 | CopyRect with overlapping source and destination |
| 7.4 | Hextile, 70 by 2, five tiles, in the three formats; six inputs to survive |
| 7.6 | Seven ZRLE tiles, one per kind; the raw tile in three more formats; eight run lengths; eleven tiles to refuse |
| 7.7 | Two ZRLE rectangles on one zlib stream, with hand-written stored blocks and as real deflate output; four inputs to refuse; two inputs with damage after a tile |
| 7.9 | Two zlib pictures on one zlib stream, with hand-written stored blocks and as real deflate output; four inputs to refuse |
| 8.1 | Cursor, 3 by 2 |
| 8.2 | DesktopSize to 1024 by 768; 4,001 changes of size in one update |
| 8.3 | An update ended by LastRect |
| 9.8 | Nine compact lengths, and one written longer than it needs to be |
| 9.14 | Tight: fill F1 to F6, copy C1 to C3, palette P1 to P5, gradient G1 to G5, carried streams Z1 to Z5, refusals X1 to X4 |
| 12.2 | Three fence exchanges as one server answered them |
| 13.3 | Hosts that answer the client's requests as they come, and the requests it writes to each: one that keeps only the latest request; one whose first answer is the pointer alone; one that answers with a part first; a change of size in the middle of the picture; a request for a part of the screen |
| 14.1 | Five clipboard texts as one server treated them |
| 15.3 | One type 30 exchange, both ends, and one shared secret that begins with a zero byte |

Not confirmed against any server, and marked so where they stand: the
gradient vectors G1 to G4, the reset vectors Z4 and Z5, ZRLE's plain
run-length tile, the VNC authentication responses, and the zlib pictures of
section 7.9. The type 30 exchange is made up too; one Mac has accepted every
login our client made from the same rules (section 18.8).

## 21. The APV1 invitation profile

This is a separate, view-only connection. Its outer exchange, limits and
selection of RFB features are our choices for two cooperating endpoints.
They do not change what a general RFB host is allowed to do. [our choice]

### 21.1 One invitation, one channel

A person enters one ASCII line. Its five fields are separated by exactly
one space. They are the literal APV1, a numeric IPv4 address, a TCP port,
the SHA-256 digest of the complete leaf certificate in DER, and a random
one-use token. The last two fields are 64 and 32 lower-case hexadecimal
digits respectively. The octets and port are unsigned decimal without
leading zeroes. Accept only the three private IPv4 ranges and the shared
address range with first octet 100 and second octet 64 through 127. The
single loopback address 127.0.0.1 is reserved for local synthetic tests.
Ports run from 1024 through 65535. There is no URL or name lookup.
[our choice]

Open one TLS connection with a minimum of TLS 1.2. Require the peer's
certificate, compare the first certificate's full DER digest to the
invitation, and wait for both that match and TLS readiness. This invitation
supplies the trust decision. There is no learning a pin, session resumption,
client identity, cleartext mode or second connection. Only then send APV1,
one space, the token in its original hexadecimal form and one LF. Never
send the address, port, digest, Windows credentials or any other text.
Discard the invitation. A host must consume the matching token once,
obtain approval at the PC and only then send the greeting. Closure means
stop. The viewer can cancel while waiting up to two minutes for the
greeting. [our choice, Apple developer documentation,
`sec_protocol_options_set_min_tls_protocol_version`,
`sec_protocol_options_set_verify_block` and `SecTrustCopyCertificateChain`]

### 21.2 The inner RFB stream

Stay on that same channel. Require exactly version 3.8 in both directions,
the single offer of type 1, choice 1 and a successful SecurityResult. The
outer exchange has already authorized this connection. Refuse any other
offer, including a choice between 1 and another method. Send shared
ClientInit. Read the fixed ServerInit and discard the name (up to 4096 bytes) without
displaying or retaining it. [sections 3.2, 3.4, 3.6 and 3.8 to 3.10, our choice]

Use a fixed screen up to 4096 pixels on either side and 9 million pixels
in all. The host starts in the 32-bit format of section 4.4. Request
that format or its 16-bit alternative, list only Raw, then ask for the
entire picture. Issue one request at a time. Each reply is one in-bounds,
nonempty Raw rectangle or a zero-rectangle heartbeat. The first picture
covers the entire screen. After that request incremental updates over the
same extent, including after an empty reply. An unchanged host should
answer within one second. Heartbeats do not publish a new picture.
No extensions, resize, clipboard, key or pointer messages are exchanged.
[sections 3.11, 4.4, 5.1 to 5.3, 6.1 and 7.1 to 7.2, our choice]

Allow 15 seconds for connection and claim, 120 for the greeting, 30 for
the rest of setup including the first full frame and 30 per later update.
Reading another fragment does not extend a deadline. Pause for 100 ms
before requesting another update to bound the rate of immediate replies.
[our choice]
