# The keyboard layer

`RemoteKeyboard` turns what a person does on a keyboard into the key events a
remote desktop receives. This file gives its rules and the reasons for them,
so that both travel with the code. The protocol facts the rules rest on are
in `docs/protocol/rfb.md`, each with its source; where a rule below is a
choice of ours and not a protocol fact, it says so.

## 1. What it is

A value, `Sendable`, with no clock, no timer, no thread and no backend of its
own. Everything a source can do is one of six calls:

| Call | Made for |
|---|---|
| `insertText(_:at:)` | text from a system keyboard, dictation, an input method |
| `tap(_:at:)` | a key of a key bar, pressed and released at once |
| `keyDown(_:at:)`, `keyUp(_:at:)` | a physical key with a real down and up: a hardware keyboard, or a key an app draws |
| `tapModifier(_:at:)` | a modifier of a key bar (sticky) |
| `perform(_:at:)` | a whole key combination from a shortcuts page |

Each call takes the time and returns the key events to send, in order. The
owner passes each one to `RemoteDesktopBackend.key(_:down:)`, in the same
turn. Two more calls go around a pointer click
(`pointerButtonsWillGoDown(at:)`, `pointerButtonsDidGoUp(at:)`), one lets time
pass (`advance(to:)`), and four let go (section 10). Pointer events never pass
through the keyboard: the owner sends them itself, between the events the
keyboard returns.

A hardware key arrives as plain values (`RemoteKeyPress`: the key's USB
number, the two strings the system reported and the modifier flags), so the
package needs no user-interface framework and the whole layer is tested on
macOS.

## 2. Time

- **The owner keeps the clock.** Every call carries a time in seconds on a
  clock that never runs backwards. The keyboard keeps the latest time it has
  seen, so a time that goes backwards by mistake cannot reorder anything.
- **Real timing** means that a key that has a down and an up is sent as two
  events at the two moments, and nothing is made up between them except
  repeats. A source with no up (a system keyboard, a key bar) is a down
  followed at once by its up.
- **It never waits.** Two things need time to pass: key repeat and text that
  is typed out at a pace. `nextDeadline` is the earliest moment one of them
  is due, or nil, and the owner calls `advance(to:)` then. A test calls
  `advance(to:)` with whatever number it wants.
- **A deadline is compared with the value that was handed out**, so an owner
  that comes back exactly on `nextDeadline` always gets what was due.
- **A late owner gets no burst.** A held key repeats at most once per
  `advance(to:)`, and text never gets more than one burst at a time.

## 3. The record of what is down

One record holds every keysym that is down on the host, in the order it went
down, and who wants it down. Its owners are a physical key, a hardware
modifier known only from a key press's flags, a modifier locked on a bar, an
armed modifier that is down for one key or click, a shortcut being sent, and
a Shift pressed by the keyboard itself for one character. A keysym goes down
for its first owner and comes up when its last owner lets go. An entry can
also be taken up for a moment (masked) without forgetting its owners: Shift
around a character that wants it up, every modifier around literal text.

Three hard cases need no code of their own because of it: a Shift locked on
a bar and a hardware Shift at once (two owners, one down, one up); a key
released while it is masked (no up is sent, the host already has it up);
and releasing everything (the entries that are not masked are exactly what
is down).

## 4. From a character to key events

A character is sent the way a US keyboard would send it. Its keysym is the
character's own (`docs/protocol/rfb.md`, section 1.3), and Shift is made to
agree with it around every character: down for a capital and for the
shifted character of a US key, up for a small letter and for the plain
character of a US key, left alone for anything without a case.

| Character | Keys | Shift around it |
|---|---|---|
| a small ASCII letter, a digit, the plain character of a US key | its own value | up |
| a capital ASCII letter, the shifted character of a US key | its own value | down |
| a space | `0x20` | left alone |
| a line break: every character Swift counts as a newline, CR LF included | Return, once | left alone |
| a tab | Tab | left alone |
| any other control character | nothing | |
| a letter outside ASCII that has the other case | one key | by its case |
| anything else of one scalar (a CJK character, a currency sign, an emoji) | one key | left alone |
| several scalars after composition (an emoji with a skin tone, a flag, a letter with a mark that has no single form) | one key per scalar, in order | by the case of a letter, else left alone |

The 21 pairs of a US keyboard are in `docs/protocol/rfb.md`, section 1.6. A
letter and a combining mark are composed first (Unicode's canonical
composition), so a decomposed letter from an input method is one key.
Typographic quotes and dashes are sent as they are. Two capitals in a row
each get their own Shift down and up: two events more per capital, and no
state carried from one character to the next.

## 5. Why Shift is put right, and how

The protocol allows a bare keysym: Shift is only a hint, and a server that
gets a capital with no Shift should still type the capital
(`docs/protocol/rfb.md`, section 1.5). We do more, for three reasons. A US
keyboard's stream is the best defined input any host has. The one server we
observed takes that stream untouched, and turns the other forms into presses
of its own, among them a Caps Lock it leaves on (`docs/protocol/rfb.md`,
section 1.7, items 1 to 5).
And a host that maps keysyms to key positions and applies the client's
Shift to them comes out right only if Shift is where a US keyboard has it.

How, for every character from every source:

- **A capital, and no Shift down:** if somebody's Shift is taken up for
  literal text (section 8), that same Shift goes down for this one
  character and up after it, and its record is left alone. Otherwise the
  keyboard presses the left Shift itself and releases it after the key.
- **A character that wants Shift up, and Shift down:** every Shift that is
  down is taken up for the key and put back straight after it. A user who
  holds Shift on a layout where Shift and a key give a US-plain character
  (German Shift and 7 is "/") sends `Shift_L↑ /↓ Shift_L↓`, then `/↑`.
- **A key that stays down** gets its Shift put back after its down, not
  after its up, so a second key pressed meanwhile sees the true Shift.
- **Which character, when Shift is down and the source did not apply it.**
  A system keyboard, a bar key, a shortcut's key and a drawn key know
  nothing of a Shift that is down on the host. For them the keyboard applies
  Shift to the character first, as the key would: "a" becomes "A", "1"
  becomes "!". A hardware key pressed with its own Shift already reports
  the result, and is not shifted again. Either way the character agrees
  with Shift, nothing is masked, and the host sees a plain Shift chord.

## 6. Physical keys

A key number names a position, not a character. So the table from numbers
(`docs/protocol/rfb.md`, section 1.6) is used for the keys that have no
character (Return, Escape, BackSpace, Tab, the function and navigation keys,
the modifiers, Caps Lock); characters come from what the system reported.

1. **Plain typing** (no Control, Alt or Super down from any source): a
   hardware key types its reported `characters`, which is the system's answer
   for the user's own layout. A drawn key types the US character of its
   position.
2. **A hardware key in a shortcut** (Control, Alt or Super is down, or an
   armed one is about to be). Shift is part of a shortcut's meaning, so the
   host must see exactly the modifiers the user holds: Shift is never
   pressed or taken up around the key, and Caps Lock does not apply. The key
   is what the user's layout gives for it: without Shift the key's character
   with no modifier (`charactersIgnoringModifiers`, or the US character of
   the position when that is unusable); with Shift the capital of a letter
   or the US pair of any other key; and where the user's own Shift is held,
   Option is not, and the system reported one usable character that is not
   the plain key, that character, unless both are letters. German Command,
   Shift and 7 is `Super_L↓ Shift_L↓ /↓`, and French Command, Shift and the
   key of "é" ends in `2↓`. Where both are letters, what the system reports
   is the letter with an accent on it (item 5), and the shortcut is the
   letter's.
   **A letter that is not a Latin one** (a Russian, Greek, Hebrew or Arabic
   layout) is replaced by the US character of its position: the key of
   Command-C is "c" on every host, whatever the letter on the key. What a
   system reports for such a layout, and what a host does with the letter
   itself, has not been observed; section 12 has what this leaves open.
3. **Option is always a modifier.** Option and "c" send Alt and "c", and the
   host decides what that means. This is the opposite of what the protocol
   advises for a keyboard whose modifiers also make characters
   (`docs/protocol/rfb.md`, section 1.5, item 5): on an Apple keyboard Option is both, the two cannot both hold,
   and Alt is what lets a shortcut with Option reach a host that is not a
   Mac.
4. **Caps Lock is never sent** (`docs/protocol/rfb.md`, section 1.5, item 3). It makes a small
   letter a capital, each inside its own Shift, and never touches a
   shortcut. Its state is taken from the flags of every hardware press, so
   it cannot drift from the keyboard's light. A drawn Caps Lock key toggles
   the same state.
5. **"Usable"** means exactly one character, with no control character and
   nothing from the private use area. An empty string (an accent key), a
   control character and the system's names for special keys are not. In
   plain typing such a key types nothing; in a shortcut it falls back to the
   position.
   **Accents.** An accent key (a dead key) and the letter after it are put
   together by exactly one side, and which one depends on who got the accent
   key. The keyboard composes nothing itself.
   - *An accent key that needs no Option* sends nothing: no keysym for it
     has a source. The system composes, the next key reports the result
     ("é"), and that is typed. Where the two do not combine, the next key
     reports both characters together (the accent and "x"): the accent is
     typed and then the key.
   - *An accent made with Option* (Option and E, then E, on a US layout) has
     gone to the host as Alt and "e" by item 3, so the host composes, as it
     does for a key bar's Option. The system composes as well and reports
     "é" for the next key. Sending that too would give the accent twice, so
     the next key goes out as itself: `Alt_L↓ e↓ e↑ Alt_L↑ e↓ e↑`. Shift and
     Caps Lock apply to it. A key that does not combine goes out alone, and a
     space as a space. A character the key gives without any accent goes out
     as it is, because the system may have had none waiting any more. The
     wait ends with that key, with a key that has a
     name, and with a shortcut. On a host that makes nothing of the Alt
     chord, the plain letter is what arrives.
   - *In a shortcut* an accent has no part: the key is the letter.

   What iOS reports for the Option accents of a US layout was observed in a
   simulator (2026-12-13). An accent key without Option, and what a Mac
   makes of either stream, were not.
6. **The flags are a cross-check** on every hardware key that types. A flag
   whose modifier has no known press makes the keyboard press that
   modifier's left key, owned by the flag. A recorded modifier press whose
   flag is gone is forgotten and released: its release never arrived. A
   modifier owned by a flag lasts while hardware keys that type are down.
   So the keyboard is right whether or not the system reports a press for a
   modifier alone.
7. **fn** is a modifier that sends nothing. While it is armed or locked, or
   held as a drawn key, the arrows are Home, End, Page Up and Page Down,
   BackSpace is forward Delete, and, for physical keys only, the digit row
   and the two keys after it are F1 to F12. This layer is our own choice,
   after compact Apple keyboards. A drawn fn key has a key number of the
   package's own, `RemoteKeyPress.functionKeyUsage`, because fn has no USB
   key number (those end at 0xFFFF). It is a press that sends nothing and
   never repeats, and it uses no armed modifier up. A key is what it went
   down as: one that was down before fn keeps its meaning after it, and one
   that went down under fn keeps the layer's meaning after fn comes up. A
   hardware key that reports the number is not fn.
8. **A second down for a key that is down changes nothing**, and an up for
   a key that is not down sends nothing. A key that sends nothing still
   gets a record, so its up is matched.

## 7. Modifiers of a key bar, and shortcuts

One state machine per modifier:

| State | A tap | The next key or click |
|---|---|---|
| off | armed; nothing is sent | |
| armed | within `doubleTapWindow` of the arming tap: locked, and the modifier goes down now. Later: off, and nothing was ever sent. While a held key or a click is using it: off, and it comes up | the modifier goes down before it and up after it, and the state is off |
| locked | off; the modifier comes up | nothing changes: it is down |

- **Uses an armed modifier up:** one inserted character, a bar key, a
  shortcut, a physical key that types (the modifier stays down until that
  key comes up, so it repeats with the modifier), the first pointer button
  (the modifier stays down until the last button is up). **Does not:** text
  of two or more characters, a physical modifier, Caps Lock, a key that
  types nothing, a scroll.
- All armed modifiers go together, down in the order Control, Option,
  Shift, Command, Windows, and up in reverse. What a key is, is decided with
  them counted as down, because they are about to be: an armed Shift makes
  "a" an "A", an armed Command makes a hardware key a shortcut. A key that
  types nothing is found out before anything goes down, so no lone modifier
  tap reaches the host.
- **Armed is lazy and locked is eager.** An armed modifier that is cancelled
  never reaches the host, so a lone tap of Alt or of the Windows key cannot
  act there, and nothing needs a timeout. A locked modifier has to be down
  for real: Command locked and Tab three times only works if the host sees
  Command held across the three.
- **Command, Option and the Windows key.** Option sends Alt. Command sends
  Super, or Control when `Configuration.commandSendsControl` is on (for
  hosts that are not Macs); left and right keep their sides, and the record
  holds the keysym that was sent, so nothing is released under the wrong
  name. A new configuration releases everything first. The Windows key
  always sends Super. `docs/protocol/rfb.md`, section 1.4, has the Super
  values and how far they are known.
- **Shortcuts** press their modifiers in order (each only if it is not down
  already), press and release the key by the rules above, and release the
  modifiers in reverse. Command, Shift and "5" sends "%" under Shift, which
  is what a US keyboard sends for that chord. Control, Alt and forward
  Delete are three downs and then three ups (`docs/protocol/rfb.md`,
  section 1.5, item 7).

## 8. Text

- **One character** is a key press: armed modifiers apply and are used up,
  locked and held ones apply, and Shift on the host applies to the
  character.
- **Two or more characters** are literal: typed exactly as given. Before
  each of them every modifier that is down is taken up (its owners are
  kept), and after the last one each modifier that still has an owner goes
  down again. Armed modifiers are neither used nor disarmed. Each character
  still gets its own Shift, and a capital borrows the Shift that was taken
  up (section 5). So a locked Command and a dictated "quit" never make
  Command-Q, and stopping the text half way leaves nothing down.
- **Pace.** The first `textBurst` (16) characters go out at once, then
  `textSlice` (8) every `textInterval` (16 milliseconds): 500 characters a
  second. What is bounded is the characters in one call, not the key events:
  16 characters are 32 events, or 64 when each needs its own Shift, plus two
  for every modifier that is taken up for the text; and a character made of
  several scalars is two events for each (16 emoji of a family of four are
  224). Text longer than `maximumTextLength` (10,000 characters) is not typed
  at all: a refusal is better than a silent cut or minutes of typing.
- **Order.** Every source call joins one queue, and a call that is not a
  character runs when it reaches the head. So a key, a bar key or a modifier
  tap made while text is pending waits behind the text, in the order the
  user acted, and runs with the modifiers back down. A modifier tap keeps
  its own time, so a double tap is still measured between the two taps.
- **Pointer clicks are not ordered against text.** The two pointer hooks act
  at once, because the click they belong to cannot wait. A click in the
  middle of text lands in the middle of it; modifiers taken up for the text
  are up for it; and an armed modifier that goes down for it is taken up
  again by the next character and comes back after the text.
- **Stopping.** `releaseAll(at:)` drops what is pending.

## 9. Key repeat

- **The client repeats.** RFC 6143 says nothing about a held key, and
  the one server observed does not repeat one (`docs/protocol/rfb.md`,
  section 1.7, item 10).
- **As an up and a down**, after `repeatDelay` (0.4 seconds) and then every
  `repeatInterval` (0.1 seconds), with the same Shift fix as the press. That
  needs nothing the backend's contract does not already allow (a key is down
  from its down to its up).
- **A host that repeats held keys by itself** has not been observed. The
  expectation is that its own repeat starts again at every down and so never
  starts, but no source says so, and a host whose own delay is shorter than
  ours would add its repeats to ours in the first moments. So repeating is a
  setting, `Configuration.repeatsHeldKeys`, on by default.
- **Which key:** the physical key that went down last and types something.
  Modifiers, Caps Lock and keys that send nothing never repeat. Releasing
  the repeating key stops the repeat, and an older key that is still held
  does not start again.
- **Only in `advance(to:)`**, at most once per call, and only while no call
  is waiting in the queue; meanwhile `nextDeadline` gives the text's time
  alone. `keyUp` stops the repeat before anything else runs, so a release
  and a late wake-up can come in either order and neither leaves the key
  down.
- **Only under the modifiers it was pressed with.** When Control, Alt or
  Super goes down or comes up while a key is held, from whatever source, the
  repeat is over: the same key is another combination now, and nobody
  pressed that one. Command and Z held, with Command let go of a moment
  before Z, would type a "z" into the document; a "w" held for text, and
  then Command, would close a window. The key stays down until it comes up.
  Some keyboards and systems go on repeating here. Not doing so is a choice
  of ours. Shift does not end a repeat.
- **A key in a shortcut repeats as what it is under the Shift of the
  moment.** It has no Shift fix, because its Shift is the user's. If the
  user lets go of Shift, or presses it, while the key is held, the repeat
  sends the key that Shift now gives (Command, Shift and Z held, Shift let
  go of: "z", not the capital), as a real keyboard would, and a letter's
  case keeps agreeing with Shift. Sending the capital again with no Shift
  is what made the observed server press its own Caps Lock and leave it on
  (`docs/protocol/rfb.md`, section 1.7, item 2).

## 10. Letting go

| Call | Sends | Forgets |
|---|---|---|
| `releaseKeys(from:at:)` | ups for that source's keys that type, then for its modifiers; for `hardware` also the modifiers known only from flags | that source's presses and its calls that have not run; for `hardware` also Caps Lock and an accent that waits for its letter, whose keyboard is gone. Bar modifiers and pending text stay |
| `releaseStickyModifiers(at:)` | ups for the locked modifiers of a key bar, but for a keysym that a key or a finger still holds as well | every armed and locked modifier, and the modifier taps that wait behind text: what showed them has left the screen, and a modifier that stayed on with nothing to show it would be a trap. One that a held key or a click is using goes off with that key or click, as always. Pending text, keys that are down and Caps Lock stay. A key that repeats under a locked Control, Alt or Super stops repeating when that comes up, as it does whenever one of them comes up (section 9) |
| `releaseAll(at:)` | ups for everything that is down: keys that type first, then modifiers, each group in the reverse of the order it went down | everything sent or pending: text, the repeat, armed and locked modifiers. Caps Lock stays: nothing of it was sent, and the keyboard's light is still on. An Option accent stays too: the host still has it |
| `reset()` | nothing | everything, Caps Lock included: the keyboard is as new, and the next hardware press reports Caps Lock again |
| `setConfiguration(_:at:)` | what `releaseAll(at:)` sends, when the configuration differs | everything, then takes the new configuration |

When to call which is the owner's business. An owner that also holds pointer
buttons releases them first, at the last position, so a drag made with a
modifier ends as that kind of drag; then the keys.

## 11. A held modifier and a click

- **Locked on a bar, or held on a hardware keyboard:** the modifier is
  simply down, and the click goes between its down and its up. The observed
  server delivered such a click carrying the modifier's bit
  (`docs/protocol/rfb.md`, section 5.5).
- **Armed:** `pointerButtonsWillGoDown(at:)` before the event that presses
  the first button returns the modifier's down, and
  `pointerButtonsDidGoUp(at:)` after the event that releases the last one
  returns its up; the state is then off. A drag keeps the modifier for its
  whole length.
- **A scroll** neither uses nor needs an armed modifier.

## 12. What is not known

Everything above that concerns a host was seen on one X server
(`docs/protocol/rfb.md`, section 1.7). What a Mac or a Windows host does with
Super, with a Shift made up or taken up for one key, with a capital outside
ASCII under a made-up Shift, with a repeat made of ups and downs, and with
keys held when a connection drops, needs our own observation against such a
host (`docs/protocol/rfb.md`, sections 15.6 and 18.5). So does whether a Mac
puts an accent that came as Alt and "e" on the letter after it (section 6,
item 5). Until then each of those rules is a choice, and is described as one.

A known limit of shortcuts on a layout without Latin letters (section 6,
item 2): only a letter is replaced. Where such a layout has a punctuation
mark on a key that is a letter on a US keyboard (Hebrew has "/" on the key of
Q), the shortcut goes out with that mark.

Accents of two kinds in a row are not right, on a layout that has accent keys
without Option and is also used with Option accents. Option and N, then the
"´" key: if the system reports the first accent alone for the second key, as
it does after two Option accents, that accent is typed although the host has
it. The "´" key, then Option and U: the first accent is lost, and the letter
after it carries one accent on each side. What iOS reports for an accent key
without Option has not been observed (section 6, item 5), so no rule was made
for it. The same holds for such a key followed by Return.
