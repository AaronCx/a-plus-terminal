# RFB (the protocol VNC uses)

This file holds what `RemoteCore` relies on today: how key and pointer events
are carried, which number names which key, and what a client is expected to
do about Shift, case and modifiers. The rest of RFB (the handshake, the
encodings) is written before PlusRFB is. `README.md` in this folder says how
a fact and its source are written.

## How the capture cited here was made

Several facts below are not in the RFC. They rest on our own observation of
one real server, cited as
`[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]`.

- **What was observed.** A client of our own, written from RFC 6143, sent key
  and pointer events (sections 1.1 and 2) to an Xtigervnc server, which is an
  X server and a VNC server in one process. One X client of our own held the
  keyboard focus and wrote down every event it received in two layers: what
  the server delivered (its key code and the modifier state), and what the X
  library makes of that (the keysym number, the name `XKeysymToString` gives
  the number, and the text `XLookupString` gives the press). "Arrived as its
  character" below means that this text is the character. The server had its
  default layout, the US one, unless a paragraph says otherwise.
- **How to observe it again.** Run Xtigervnc with no window manager and one X
  client that selects key, button and motion events on a full-screen window,
  sets the input focus to it, and follows the server's key map (it answers
  every `MappingNotify` event with `XRefreshKeyboardMapping`). Connect an RFB
  client with security type None and send the values. Send one ordinary key
  first, and start a fresh server for every sixteen characters its layout
  lacks: section 1.7, items 13 and 14, says why.
- **How far it goes.** One server, one version, one day. It says nothing
  about a Mac, about Windows or about any other VNC server. Section 3 lists
  what still needs those.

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
(section 3). [RFC 6143, section 7.5.4]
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
Command keys of RoyalVNCKit, which may be read. What they are rests on our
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
Windows does with them. Section 3.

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

## 2. Pointer events

A pointer event is six bytes: the message type, which is 5; one byte of
button state; then the x position and the y position, each an unsigned
16-bit number, most significant byte first. Every event carries the whole
state: where the pointer is now and which buttons are down. Bits 0 to 7 of
the state byte are buttons 1 to 8, and a set bit means "down". A move is an
event whose state byte is the same as the one before.
[RFC 6143, section 7.5.5]

Buttons 1, 2 and 3 are the left, middle and right buttons. One step of a
wheel upwards is a press and a release of button 4, and one step downwards
is a press and a release of button 5. The RFC says nothing about buttons 6
to 8, so nothing about a wheel that turns sideways.
[RFC 6143, section 7.5.5]

`RemoteCore.RemotePointerButtons` has the three real buttons, with raw
values of its own, and the wheel has its own call,
`RemoteDesktopBackend.scroll(x:y:dx:dy:)`. A backend turns both into the
state byte.

What one X server did with it:

- State bytes 1, 2 and 4, each followed by 0, arrived as a press and a
  release of the X buttons 1, 2 and 3. Bytes 8 and 16 arrived as buttons 4
  and 5, and bytes 32 and 64 as buttons 6 and 7. What a program does with
  buttons 6 and 7 was not looked at.
- The wheel-down bit sent twice with no release between, then 0, was one
  press and one release: an event that changes nothing does nothing. So a
  client sends one press and one release per wheel step.
- A wheel step in the middle of a drag (left; left and wheel-down; left;
  nothing) kept the left button down throughout.
- A modifier held around a click arrives in order: the Super key's press,
  the button's press and release carrying the Super bit, the Super key's
  release (section 1.4).

[own capture, 2026-12-12, Xtigervnc 1.13.1 with the X library 1.8.7]

## 3. What still needs a real Mac or a real Windows host

Nothing above was observed on either. Until it is, each of these is a
choice, and the code must not be described as right for them.

**A Mac**

- Which of Alt, Meta and Super a Mac's screen sharing takes for Option and
  for Command, with a key and with a click.
- Whether a held key repeats by itself, and what more downs, or an up and a
  down, do while it is held.
- What a capital with no Shift, a small letter under Shift, and a Shift that
  the host's layout would not use (section 1.7, items 2 to 6) type, and what
  they do to its Caps Lock.
- Whether characters sent in the Unicode form are typed at all: a letter
  from another script, an emoji, an emoji of several scalars. Whether there
  is a limit like item 13's.
- Whether keys and buttons that are down are released when the client closes
  the connection, and when the connection drops.
- Whether the bits for buttons 6 and 7 scroll sideways.

**A Windows host**

- What a VNC server on Windows does with Super, and whether Control and Alt
  from a client act as they do on a local keyboard.
- Whether a lone press and release of Alt or of Super does what it does on a
  local keyboard.
- Whether it acts on Control, Alt and Delete sent as three keys.
- Key repeat, wrong Shift hints, characters in the Unicode form and in the
  bare U+00A0 to U+00FF form, and what stays down after a disconnect: the
  same questions as for a Mac.
