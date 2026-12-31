# Selecting and copying text in the terminal: device checklist

A long press marks the word under the finger. Both ends of the marked text have
a handle, and a menu makes a sentence, a paragraph or a line of it. This works
the same with and without a program that takes the mouse, on the normal and on
the other screen. The rules for the text are in `TerminalText.swift`, the
gestures in `TerminalSelection.swift`, and where the cells of Hebrew and Arabic
rows are drawn in `TerminalRowOrder.swift`.

A finger that goes sideways is not reported to a program as the mouse, because
tmux answers a drag with copying whole rows. Two things still are: the border
between two panes side by side, and every drag with a mouse or a trackpad.

## What the tests already showed

The gestures' handlers were called with scripted touches, on a real terminal
view and with the screen of a real tmux 3.6a. The drags were also tried by hand
with made-up touches that went through UIKit, in a Mac build of the app with a
real tmux 3.6a behind it. No finger, no menu on a screen and no VoiceOver was
involved: which gesture wins on the glass, how the menu looks and whether it can
paste is for this list.

## Setup

- A server with tmux 3.x, `mouse on`, reachable from the phone, with Claude Code
  in one window.
- A note app or a message to yourself, to paste into and look at.
- Write the build number at the top of your notes.

## A. In Claude Code inside tmux

| # | Do this | Expected |
|---|---|---|
| A1 | Rest a finger on a word in the middle of an answer. | After a moment the word, and nothing else, is marked, with a light tap you can feel. The menu comes when the finger lifts. |
| A2 | The same on a word right after an opening bracket, on a bracket itself, on a blank and on a bullet. | One word each time, never several rows. |
| A3 | Rest on a word until it is marked, then move the finger on without lifting it: to the right, back past the word to the left, down two rows, up. | The marking follows by whole words, and the first word stays in it. Nothing scrolls. |
| A4 | Drag the handle at the end: to the right, to the left, straight down, straight up. Then the one at the start. | The end follows the finger by characters. tmux does not scroll, and no yellow marking of tmux's own shows up. |
| A5 | Mark a word, then Sentence, then Paragraph in the menu. | The marking grows to the sentence, then to the paragraph, and the menu comes back each time. |
| A6 | Copy a paragraph and paste it into a note. | One line of running text without indentation, bullet or line ends in it. |
| A7 | Copy a piece of code of several lines and paste it. | Its lines as they stand, their indentation against each other kept. |
| A8 | Mark a word while Claude Code works and its status line counts. | The marking stays. When the text itself scrolls, it goes along with it or goes away; it never sits on other text. |
| A9 | With text marked, swipe up and down beside it. | tmux scrolls as always. The marking goes when its text goes. |
| A10 | With text marked, tap somewhere else. | The marking goes. Nothing else happens in tmux or Claude Code. |
| A11 | Rest on an empty row. | No marking, only a menu with Paste and Select All. |
| A12 | Mark a word in the first and in the last column, and in the first and the last row, and drag its handles. | The handles can be taken there too. A drag from the left edge does not leave the session. |
| A13 | Split the window (`C-b %`). Mark a paragraph in the left pane, then in the right one. Then drag a handle toward the other pane. | The text of one pane only, and the marking stops at the line between them. |
| A14 | Without marking anything, swipe up and down, also fast. | Exactly as before. |
| A15 | Mark a word in the last rows while Claude Code writes. After a few more rows choose Paragraph; the next time Select All. | The marking also takes in the rows that came since. |
| A16 | Split the window the other way (`C-b "`) and run `while sleep 1; do date; done` in the upper pane until it is full and scrolls. Mark a word in the lower one. | The marking stays on its word. |
| A17 | Copy a word. Mark a word in Claude Code's status line while it counts, drag a finger sideways beside it until the marking goes, go on a little and lift. Paste. | tmux marks nothing, and the pasted text is the copied word. |
| A18 | Copy a word. Then, with nothing marked, move a finger sideways over text: slowly, fast, to the left, to the right, from the left edge, and sideways first and then down. The same from the lines above and below Claude Code's prompt, also in a bow, as a thumb goes when it scrolls. Paste. | Nothing happens each time: nothing is marked, nothing scrolls, the session stays open. The pasted text is the copied word. |
| A19 | Split the window (`C-b %`). Put a finger on the line between the panes, or right beside it, and move it to the left and to the right. Then split the right pane once more (`C-b "`) and do the same in a bow, across the height of the new line. | The line goes with the finger, and the new one stays at its height. |
| A20 | Split the window the other way (`C-b "`). Swipe up and down from the line between the panes, then along it. | Up and down scrolls, as anywhere else. Along it nothing happens. The line does not move: it looks the same as those that Claude Code draws. |

## B. In a shell without tmux

| # | Do this | Expected |
|---|---|---|
| B1 | A1, A3, A4 and A5 with the output of a few commands. | The same. |
| B2 | Print a web address that is longer than a row, and rest on it. | The whole address is marked and copied without a line end. |
| B3 | Double-tap a word, triple-tap a row. | The word, and the whole line. |
| B4 | Mark a word in the scrollback while new lines keep coming (`while sleep 1; do date; done`). | The marking stays on its word. |
| B5 | Rest on a word and drag the finger up beyond the top of the terminal. | The scrollback comes by row by row, and all of it is marked. |
| B6 | Tap beside the cursor with the keyboard up. | A menu with Paste, Select and Select All. |
| B7 | Print a line in Hebrew or Arabic with a number in it, rest on a word, then drag its handles. | The word under the finger is marked where it is drawn, and copied. It begins at its right side. |

## C. The menu

| # | Do this | Expected |
|---|---|---|
| C1 | Paste from the menu, once with the keyboard up and once with it down. | The text arrives both times, and iOS does not ask for permission. |
| C2 | Look at the menu on the outer and the inner display of a Duo, and on a small iPhone. | It does not cover the marked text where there is room beside it. What does not fit is behind the arrow. |
| C3 | Tap the marked text after the menu went away. | The menu comes back. |

## D. Keyboard, pointer, VoiceOver

| # | Do this | Expected |
|---|---|---|
| D1 | Bluetooth keyboard: mark a sentence, press Command-C, then Command-V in a note. Also after the terminal lost the keyboard, for example to a text field. | The same text as with Copy. |
| D2 | Mouse or trackpad: click once in the terminal. | No word gets marked. |
| D3 | Turn the phone, change the font size, or bring the keyboard up or put it away, while something is marked. | The marking goes; it never sits on other text. |
| D4 | VoiceOver: double-tap and hold on the terminal, then look through its actions. | Copy, Sentence, Paragraph, Line, Select All and Paste, as far as each would change something, and they work. |
| D5 | Mouse or trackpad in tmux with `mouse on`: drag over text, then drag the line between two panes. | As before: tmux marks and copies. Note whether the line moves. In tests on a Mac it did not, before this change either: the press arrived a column beside it. |
| D6 | Mouse or trackpad in a shell: right-click a word, choose Select, then right-click another word. | The first menu is about the first word. At the second click its marking goes, and the menu is about the other word. |
| D7 | Without a Bluetooth keyboard and with the keyboard on the screen down: rest on a word. | It is marked, and the keyboard stays down. |
