"""The whole way of a number: the snippet writes, the look command reads over a
stand-in for an SSH connection, and the app's own reader decides what belongs
to the terminal on screen. Real shells and a real tmux, no network.

Usage: look_test.py <snippet> <look command> <resolve>
"""
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SNIPPET, LOOK, RESOLVE = (os.path.abspath(path) for path in sys.argv[1:4])
TMUX = shutil.which("tmux", path=os.environ.get("PATH", "") + ":/opt/homebrew/bin:/usr/local/bin")
if not TMUX:
    sys.exit("FAIL: tmux is not installed, and which pane is on screen cannot be checked without it")

NOW = int(time.time())
IDLE = "exec sleep 300"       # what a pane runs: its process plays the Claude Code
home = tempfile.TemporaryDirectory(prefix="usage look ", dir="/tmp")
folder = os.path.join(home.name, ".aplusterminal-usage")
env = {"HOME": home.name, "PATH": f"/usr/bin:/bin:/usr/sbin:/sbin:{os.path.dirname(TMUX)}",
       "LANG": "en_US.UTF-8", "TERM": "xterm-256color", "TMUX_TMPDIR": home.name}
status_line = os.path.join(home.name, "statusline.sh")
with open(status_line, "w", encoding="utf-8") as file:
    file.write("#!/bin/sh\n" + open(SNIPPET, encoding="utf-8").read())
failures, connections = [], []


def tmux(*arguments):
    return subprocess.run([TMUX, *arguments], env=env, capture_output=True, text=True).stdout.strip()


def connect(terminal):
    process = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "connection.py"), json.dumps(terminal), LOOK],
                               env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, cwd=home.name)
    connections.append(process)
    return process


def look(connection, shell="/bin/sh"):
    connection.stdin.write(shell + "\n")
    connection.stdin.flush()
    return json.loads(connection.stdout.readline())


def draw(claude, context, five_hour=20):
    """One status line run of the Claude Code with this process id."""
    value = {"cwd": "/x/SECRET", "model": {"display_name": "Sample 5.6"}, "cost": {"total_cost_usd": 1.25},
             "context_window": {"used_percentage": context},
             "rate_limits": {"five_hour": {"used_percentage": five_hour, "resets_at": NOW + 9000},
                             "seven_day": {"used_percentage": 41, "resets_at": NOW + 400000}}}
    subprocess.run(["/bin/sh", status_line], input=json.dumps(value, separators=(",", ":")).encode(),
                   env={**env, "CLAUDE_PID": str(claude)}, check=True)


def check(what, connection, expected, named=False, shell="/bin/sh"):
    answer, code, errors = look(connection, shell)
    shown = subprocess.run([RESOLVE, "named" if named else "plain", str(NOW)], input=answer,
                           capture_output=True, text=True).stdout.strip()
    clean = code == 0 and not errors and len(answer) < 16384 and "SECRET" not in answer
    good = clean and (shown == expected if expected == "nothing" else shown.startswith(expected))
    print(("ok    " if good else "FAIL  ") + what + ": " + shown + ("" if clean else f" {code} {errors!r}"))
    if not good:
        failures.append(what)
    return answer


def child(process):
    for _ in range(50):
        found = subprocess.run(["pgrep", "-P", str(process)], capture_output=True, text=True).stdout.split()
        if found:
            return int(found[0])
        time.sleep(0.1)
    sys.exit(f"FAIL: process {process} has no child")


def seen(what):
    """tmux clients attach in their own time."""
    for _ in range(50):
        if what():
            return
        time.sleep(0.1)
    sys.exit("FAIL: a tmux client did not attach")


def clients():
    return len(tmux("list-clients").splitlines())


LIMITS_ONLY = "5h=61 7d=41 context=- model=- usd=-"
try:
    plain = connect(["/bin/sh", "-c", "sleep 300; :"])
    check("a host without the folder", plain, "nothing", named=True)

    # Session s: window 0 with panes A and B, window 1 with pane C. Session t: pane D.
    tmux("-f", "/dev/null", "new-session", "-d", "-s", "s", "-x", "80", "-y", "40", IDLE)
    tmux("split-window", "-t", "s:0", IDLE)
    tmux("new-window", "-d", "-t", "s:1", IDLE)
    tmux("new-session", "-d", "-s", "t", IDLE)
    panes = dict(line.split() for line in tmux(
        "list-panes", "-a", "-F", "#{session_name}:#{window_index}.#{pane_index} #{pane_pid}").splitlines())
    draw(panes["s:0.0"], 11)
    draw(panes["s:1.0"], 33, five_hour=61)
    draw(panes["t:0.0"], 44, five_hour=5)

    first, second = connect([TMUX, "attach", "-t", "s"]), connect([TMUX, "attach", "-t", "t"])
    seen(lambda: clients() == 2)
    tmux("select-pane", "-t", "s:0.0")
    check("pane A", first, "5h=61 7d=41 context=11 model=Sample 5.6 usd=1.25")
    check("another connection on another session, at the same time", second, "5h=61 7d=41 context=44")
    tmux("select-pane", "-t", "s:0.1")
    check("pane B, a shell", first, "nothing")
    check("pane B, and the app names Claude Code", first, LIMITS_ONLY, named=True)
    tmux("select-window", "-t", "s:1")
    check("window 1", first, "5h=61 7d=41 context=33")
    for shell in ("/bin/sh", "/bin/bash", "/bin/dash", "/bin/zsh", "/bin/ksh", "/bin/tcsh", "/bin/csh"):
        if os.path.exists(shell):
            check(f"the login shell is {shell}", first, "5h=61 7d=41 context=33", shell=shell)
    third = connect([TMUX, "attach", "-t", "s"])
    seen(lambda: clients() == 3)
    check("a second connection on the same session", third, "5h=61 7d=41 context=33")
    check("and the first one still", first, "5h=61 7d=41 context=33")

    bare = connect([])
    check("a connection without a terminal", bare, "nothing")
    check("the same, and the app names Claude Code", bare, LIMITS_ONLY, named=True)

    claude = child(child(plain.pid))
    draw(claude, 77, five_hour=7)
    check("no tmux", plain, "5h=61 7d=41 context=77")
    os.kill(claude, signal.SIGKILL)
    time.sleep(0.5)
    ended = connect(["/bin/sh", "-c", "sleep 300; :"])
    check("that Claude Code has ended", ended, "nothing")

    old = NOW - 45 * 60
    os.utime(os.path.join(folder, panes["s:1.0"]), (old, old))
    check("a reading of 45 minutes ago", first, "nothing")

    # Only this user can write there. Whatever it is, the look stays small.
    draw(panes["s:1.0"], 33, five_hour=61)
    os.symlink("/etc/passwd", os.path.join(folder, "123"))
    os.mkfifo(os.path.join(folder, "98"))
    os.mkdir(os.path.join(folder, "97"))
    for name, text in (("1 2;touch pwned", "x"), ("$(touch pwned)", "x"), ("99", "A" * 100_000), ("-n", "x")):
        with open(os.path.join(folder, name), "w", encoding="utf-8") as file:
            file.write(text)
    for number in range(100_000, 100_060):
        with open(os.path.join(folder, str(number)), "w", encoding="utf-8") as file:
            file.write("five_hour 99\n" * 39)
        os.utime(os.path.join(folder, str(number)), (NOW - 60, NOW - 60))
    answer = look(first)[0]
    good = (len(answer) < 16384 and "root:" not in answer and "AAAA" not in answer
            and not any("pwned" in name for name in os.listdir(home.name) + os.listdir(folder) if name.startswith("pwned")))
    print(("ok    " if good else "FAIL  ") + f"strange files in the folder: {len(answer)} bytes")
    if not good:
        failures.append("strange files in the folder")
finally:
    for connection in connections:
        connection.kill()
    tmux("kill-session", "-t", "s")
    tmux("kill-session", "-t", "t")

print(f"{len(failures)} failed" if failures else "look: all passed")
sys.exit(1 if failures else 0)
