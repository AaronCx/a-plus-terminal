#!/usr/bin/env python3
"""Key recorder for the VNC test server: the `keys` role of serve.sh.

Runs INSIDE the container as the only X client, in place of workload.py. It
opens one full-screen window, takes the keyboard focus and writes down every
key, button and pointer-motion event the X server delivers, so that a test
can compare what a VNC client sent with what an X program received. A test
talks to it over a control port (CONTROL_PORT below, published on the Mac's
loopback by serve.sh). README.md next to this file describes the commands.

It is our own program, written against the X library's public C interface
(libX11, reached through ctypes) and based on no other project's code. The
numbers below that belong to that interface (event type codes, event mask
bits, modifier bits, the layout of an event structure on a 64-bit system)
are written from memory of its documentation and are checked by behaviour: a
wrong one shows as no events or as nonsense fields.

Every event is recorded in two layers:
  - what the server delivered: the key code or button, the modifier state,
    the position, the server's time stamp;
  - what an X program makes of it: the keysym, its name and its text, as
    XLookupString and XKeysymToString give them, and the keysyms the
    server's key map holds for that key code ("map").
"""
import collections
import ctypes
import json
import select
import socket
import subprocess
import sys
import time

CONTROL_PORT = 5999
LAYOUTS = ("us", "de", "fr", "gb")   # the only names LAYOUT passes to setxkbmap
MAX_RECORD = 200_000                 # older events are dropped beyond this
MAX_LINE = 4096                      # a longer command line is refused
CLIENT_SECONDS = 5.0                 # a control client gets this long to send its line

c_int, c_uint, c_long, c_ulong, c_char_p, c_void_p = (
    ctypes.c_int, ctypes.c_uint, ctypes.c_long, ctypes.c_ulong, ctypes.c_char_p, ctypes.c_void_p)

KEY_PRESS, KEY_RELEASE, BUTTON_PRESS, BUTTON_RELEASE, MOTION = 2, 3, 4, 5, 6
MAP_NOTIFY, MAPPING_NOTIFY = 19, 34
NAMES = {KEY_PRESS: "KeyPress", KEY_RELEASE: "KeyRelease", BUTTON_PRESS: "ButtonPress",
         BUTTON_RELEASE: "ButtonRelease", MOTION: "Motion"}
# KeyPress | KeyRelease | ButtonPress | ButtonRelease | PointerMotion | StructureNotify
EVENT_MASK = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 6) | (1 << 17)
LOCK_MASK = 1 << 1                   # the core Lock modifier: Caps Lock on this server
BUTTON1_MASK = 1 << 8                # buttons 1 to 5 are bits 8 to 12 of a state
USE_CORE_KEYBOARD = 0x0100           # the XKB device that means "the core keyboard"


class InputEvent(ctypes.Structure):
    """The fields a key, a button and a motion event share (64-bit layout)."""
    _fields_ = [
        ("type", c_int), ("serial", c_ulong), ("send_event", c_int), ("display", c_void_p),
        ("window", c_ulong), ("root", c_ulong), ("subwindow", c_ulong), ("time", c_ulong),
        ("x", c_int), ("y", c_int), ("x_root", c_int), ("y_root", c_int),
        ("state", c_uint), ("detail", c_uint),   # detail: the key code or the button
    ]


X = ctypes.CDLL("libX11.so.6")


def declare(name, restype, *argtypes):
    function = getattr(X, name)
    function.restype = restype
    function.argtypes = list(argtypes)


declare("XOpenDisplay", c_void_p, c_char_p)
declare("XDefaultScreen", c_int, c_void_p)
declare("XDefaultRootWindow", c_ulong, c_void_p)
declare("XDisplayWidth", c_int, c_void_p, c_int)
declare("XDisplayHeight", c_int, c_void_p, c_int)
declare("XCreateSimpleWindow", c_ulong, c_void_p, c_ulong, c_int, c_int, c_uint, c_uint, c_uint, c_ulong, c_ulong)
declare("XSelectInput", c_int, c_void_p, c_ulong, c_long)
declare("XMapRaised", c_int, c_void_p, c_ulong)
declare("XSetInputFocus", c_int, c_void_p, c_ulong, c_int, c_ulong)
declare("XSync", c_int, c_void_p, c_int)
declare("XPending", c_int, c_void_p)
declare("XNextEvent", c_int, c_void_p, c_void_p)
declare("XConnectionNumber", c_int, c_void_p)
declare("XLookupString", c_int, c_void_p, c_char_p, c_int, ctypes.POINTER(c_ulong), c_void_p)
declare("XKeysymToString", c_char_p, c_ulong)
declare("XRefreshKeyboardMapping", c_int, c_void_p)
declare("XQueryKeymap", c_int, c_void_p, c_char_p)
declare("XQueryPointer", c_int, c_void_p, c_ulong, ctypes.POINTER(c_ulong), ctypes.POINTER(c_ulong),
        ctypes.POINTER(c_int), ctypes.POINTER(c_int), ctypes.POINTER(c_int), ctypes.POINTER(c_int),
        ctypes.POINTER(c_uint))
declare("XGetKeyboardMapping", ctypes.POINTER(c_ulong), c_void_p, ctypes.c_ubyte, c_int, ctypes.POINTER(c_int))
declare("XFree", c_int, c_void_p)
declare("XkbGetIndicatorState", c_int, c_void_p, c_uint, ctypes.POINTER(c_uint))


def keysym_name(keysym):
    name = X.XKeysymToString(keysym) if keysym else None
    return name.decode("ascii", "replace") if name else None


def decode_text(raw):
    """XLookupString's bytes as text: UTF-8 on this server, Latin-1 otherwise."""
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


class Recorder:
    def __init__(self):
        self.dpy = X.XOpenDisplay(None)
        if not self.dpy:
            sys.exit("keyrecorder: cannot open the X display")
        self.root = X.XDefaultRootWindow(self.dpy)
        self.buffer = ctypes.create_string_buffer(192)   # one XEvent
        self.event = InputEvent.from_buffer(self.buffer)
        self.text = ctypes.create_string_buffer(64)
        self.record = collections.deque(maxlen=MAX_RECORD)
        self.count = 0          # entries since the last RESET, dropped ones included
        self.layout = None      # the last LAYOUT; None is the server's own default
        screen = X.XDefaultScreen(self.dpy)
        self.size = (X.XDisplayWidth(self.dpy, screen), X.XDisplayHeight(self.dpy, screen))
        window = X.XCreateSimpleWindow(self.dpy, self.root, 0, 0, self.size[0], self.size[1], 0, 0, 0x202020)
        X.XSelectInput(self.dpy, window, EVENT_MASK)
        X.XMapRaised(self.dpy, window)
        # The focus can only go to a window that is on screen: wait for that.
        while True:
            X.XNextEvent(self.dpy, self.buffer)
            if self.event.type == MAP_NOTIFY:
                break
        X.XSetInputFocus(self.dpy, window, 1, 0)   # revert to PointerRoot, CurrentTime
        X.XSync(self.dpy, 0)

    # The record

    def drain(self):
        """Takes every event the server has sent so far, in order."""
        while X.XPending(self.dpy):
            X.XNextEvent(self.dpy, self.buffer)
            kind = self.event.type
            if kind == MAPPING_NOTIFY:
                # The server changed its key map (it adds a key for a keysym
                # its layout lacks, and LAYOUT replaces the map). Without
                # this the library would look the next keys up in the old one.
                X.XRefreshKeyboardMapping(self.buffer)
            elif kind in NAMES:
                self.append(self.describe(kind))

    def describe(self, kind):
        event = self.event
        entry = {"ev": NAMES[kind], "time": event.time, "x": event.x_root, "y": event.y_root,
                 "state": event.state}
        if kind in (KEY_PRESS, KEY_RELEASE):
            keycode = event.detail
            keysym = c_ulong(0)
            length = X.XLookupString(self.buffer, self.text, len(self.text) - 1, ctypes.byref(keysym), None)
            entry.update(keycode=keycode, keysym="0x%x" % keysym.value, name=keysym_name(keysym.value),
                         text=decode_text(self.text.raw[:max(0, length)]),
                         map=["0x%x" % value for value in self.keysyms(keycode)])
        elif kind in (BUTTON_PRESS, BUTTON_RELEASE):
            entry["button"] = event.detail
        return entry

    def append(self, entry):
        self.count += 1
        entry["n"] = self.count
        self.record.append(entry)

    def keysyms(self, keycode):
        """The keysyms the server's key map holds for one key code, now."""
        if not 8 <= keycode <= 255:
            return []
        per = c_int(0)
        table = X.XGetKeyboardMapping(self.dpy, keycode, 1, ctypes.byref(per))
        if not table:
            return []
        row = [table[index] for index in range(per.value)]
        X.XFree(table)
        while row and row[-1] == 0:
            row.pop()
        return row

    # The control port

    def state(self):
        keymap = ctypes.create_string_buffer(32)
        X.XQueryKeymap(self.dpy, keymap)
        down = [code for code in range(256) if keymap.raw[code >> 3] & (1 << (code & 7))]
        root, child, mask = c_ulong(0), c_ulong(0), c_uint(0)
        root_x, root_y, window_x, window_y = c_int(0), c_int(0), c_int(0), c_int(0)
        X.XQueryPointer(self.dpy, self.root, ctypes.byref(root), ctypes.byref(child), ctypes.byref(root_x),
                        ctypes.byref(root_y), ctypes.byref(window_x), ctypes.byref(window_y), ctypes.byref(mask))
        indicators = c_uint(0)
        X.XkbGetIndicatorState(self.dpy, USE_CORE_KEYBOARD, ctypes.byref(indicators))
        names = [keysym_name(row[0]) if row else None for row in map(self.keysyms, down)]
        return {"ok": True, "keys_down": down, "key_names": names,
                "pointer": {"x": root_x.value, "y": root_y.value,
                            "buttons": [button for button in range(1, 6) if mask.value & (BUTTON1_MASK << (button - 1))]},
                "mask": mask.value, "lock": bool(mask.value & LOCK_MASK), "indicators": indicators.value,
                "layout": self.layout, "size": list(self.size),
                "events": len(self.record), "dropped": self.count - len(self.record)}

    def handle(self, line):
        """One command line in, the reply's JSON objects out (the last has "ok")."""
        command, _, argument = line.partition(" ")
        # Everything the server has delivered up to now belongs to the answer.
        X.XSync(self.dpy, 0)
        self.drain()
        if command == "RESET" and not argument:
            forgotten = self.count
            self.record.clear()
            self.count = 0
            return [{"ok": True, "reset": forgotten}]
        if command == "MARK":
            self.append({"ev": "Mark", "text": argument})
            return [{"ok": True, "n": self.count}]
        if command == "DUMP" and not argument:
            return list(self.record) + [{"ok": True, "count": len(self.record), "dropped": self.count - len(self.record)}]
        if command == "STATE" and not argument:
            return [self.state()]
        if command == "LAYOUT":
            if argument not in LAYOUTS:
                return [{"ok": False, "error": "LAYOUT takes one of: " + " ".join(LAYOUTS)}]
            try:
                done = subprocess.run(["setxkbmap", argument], capture_output=True, text=True, timeout=10, check=False)
            except (OSError, subprocess.TimeoutExpired) as problem:
                return [{"ok": False, "error": "setxkbmap did not run: %s" % problem}]
            if done.returncode != 0:
                return [{"ok": False, "error": "setxkbmap failed: " + (done.stderr or done.stdout).strip()[:200]}]
            X.XSync(self.dpy, 0)
            self.drain()
            self.layout = argument
            return [{"ok": True, "layout": argument}]
        return [{"ok": False, "error": "unknown command: use RESET, MARK <text>, DUMP, STATE or LAYOUT <name>"}]

    def answer(self, connection, raw):
        if raw is None:
            reply = [{"ok": False, "error": "the command line is longer than %d bytes" % MAX_LINE}]
        else:
            try:
                reply = self.handle(raw.decode("utf-8").strip())
            except UnicodeDecodeError:
                reply = [{"ok": False, "error": "the command is not UTF-8"}]
        payload = "".join(json.dumps(item, separators=(",", ":")) + "\n" for item in reply)
        try:
            connection.sendall(payload.encode("ascii"))
        except OSError:
            pass   # the client went away; the record is unchanged

    def serve(self):
        listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        # Every interface of the container: Docker's forwarder arrives on
        # eth0. serve.sh publishes the port on the Mac's 127.0.0.1 only.
        listener.bind(("", CONTROL_PORT))
        listener.listen(8)
        print("keyrecorder: running, %dx%d, control port %d" % (self.size[0], self.size[1], CONTROL_PORT), flush=True)
        x_socket = X.XConnectionNumber(self.dpy)
        waiting = {}   # a control client -> [the bytes it has sent, when it is dropped]
        while True:
            self.drain()
            readable, _, _ = select.select([x_socket, listener] + list(waiting), [], [], 1.0)
            now = time.monotonic()
            for ready in readable:
                if ready is listener:
                    try:
                        connection, _ = listener.accept()
                    except OSError:
                        continue   # the client was gone before it was accepted
                    connection.settimeout(CLIENT_SECONDS)
                    waiting[connection] = [b"", now + CLIENT_SECONDS]
                elif ready in waiting:
                    try:
                        chunk = ready.recv(MAX_LINE)
                    except OSError:
                        chunk = b""
                    waiting[ready][0] += chunk
                    sent = waiting[ready][0]
                    # One command per connection: answer, then close. A
                    # client that closes before its line is whole gets nothing.
                    if b"\n" in sent[:MAX_LINE + 1]:
                        self.answer(ready, sent.split(b"\n", 1)[0])
                    elif len(sent) > MAX_LINE:
                        self.answer(ready, None)
                    elif chunk:
                        continue
                    del waiting[ready]
                    ready.close()
            for connection in [c for c, (_, deadline) in waiting.items() if now > deadline]:
                del waiting[connection]
                connection.close()


if __name__ == "__main__":
    Recorder().serve()
