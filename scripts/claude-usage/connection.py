"""Stands in for sshd's process of one connection, for look_test.py.

argv: the command of its terminal as JSON ([] for none, as under meshyy), and
the file with the look command. For every login shell named on stdin it runs
the command the way sshd runs an exec request, without a terminal and in a
session of its own, and answers with one line of JSON. This is the shape of
OpenSSH's processes: the terminal's shell and the command have one parent.
"""
import fcntl
import json
import os
import pty
import struct
import subprocess
import sys
import termios
import threading

terminal = json.loads(sys.argv[1])
command = open(sys.argv[2], encoding="utf-8").read().strip()
if os.getpid() != os.getsid(0):
    os.setsid()
if terminal:
    pid, master = pty.fork()
    if pid == 0:
        os.execvp(terminal[0], terminal)
    fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 80, 0, 0))

    def drain():
        try:
            while os.read(master, 65536):
                pass
        except OSError:
            pass

    threading.Thread(target=drain, daemon=True).start()
for shell in sys.stdin:
    result = subprocess.run([shell.strip(), "-c", command], capture_output=True,
                            stdin=subprocess.DEVNULL, start_new_session=True)
    print(json.dumps([result.stdout.decode("utf-8", "replace"), result.returncode,
                      result.stderr.decode("utf-8", "replace")]), flush=True)
