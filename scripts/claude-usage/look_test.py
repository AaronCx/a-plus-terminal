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
# A Claude Code is known by its files, or by its name where it has none.
nameless = os.path.join(home.name, "claude")
os.symlink("/bin/sleep", nameless)
SILENT = f"exec '{nameless}' 300"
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


def draw(claude, context, five_hour=20, seven_day=41):
    """One status line run of the Claude Code with this process id. Before its
    first answer it knows neither its context nor its limits."""
    value = {"cwd": "/x/SECRET", "model": {"display_name": "Sample 5.6"}, "cost": {"total_cost_usd": 1.25},
             "context_window": {"used_percentage": context}}
    if context is not None:
        value["rate_limits"] = {"five_hour": {"used_percentage": five_hour, "resets_at": NOW + 9000},
                                "seven_day": {"used_percentage": seven_day, "resets_at": NOW + 400000}}
    subprocess.run(["/bin/sh", status_line], input=json.dumps(value, separators=(",", ":")).encode(),
                   env={**env, "CLAUDE_PID": str(claude)}, check=True)


def check(what, connection, expected, named=False, shell="/bin/sh", whole=False):
    answer, code, errors = look(connection, shell)
    shown = subprocess.run([RESOLVE, "named" if named else "plain", str(NOW)], input=answer,
                           capture_output=True, text=True).stdout.strip()
    clean = code == 0 and not errors and len(answer) < 16384 and "SECRET" not in answer
    good = clean and (shown == expected if whole or expected == "nothing" else shown.startswith(expected))
    print(("ok    " if good else "FAIL  ") + what + ": " + shown + ("" if clean else f" {code} {errors!r}"))
    if not good:
        failures.append(what)
    return answer


def report(what, good, detail):
    print(("ok    " if good else "FAIL  ") + what + ("" if good else f": {detail!r}"))
    if not good:
        failures.append(what)


def write(path, text):
    with open(path, "w", encoding="utf-8") as file:
        file.write(text)


def children(process):
    return [int(found) for found in
            subprocess.run(["pgrep", "-P", str(process)], capture_output=True, text=True).stdout.split()]


def child(process):
    seen(lambda: children(process), f"process {process} has no child")
    return children(process)[0]


def seen(what, otherwise="a tmux client did not attach"):
    """tmux clients attach in their own time."""
    for _ in range(50):
        if what():
            return
        time.sleep(0.1)
    sys.exit("FAIL: " + otherwise)


def clients():
    return len(tmux("list-clients").splitlines())


LIMITS_ONLY = "5h=61 7d=41 context=- model=- usd=- other session"
try:
    plain = connect(["/bin/sh", "-c", "sleep 300; :"])
    check("a host without the folder", plain, "nothing", named=True)

    # Session s: window 0 with panes A and B, window 1 with pane C, window 2
    # with a Claude Code that writes nothing. Session t: pane D.
    tmux("-f", "/dev/null", "new-session", "-d", "-s", "s", "-x", "80", "-y", "40", IDLE)
    tmux("split-window", "-t", "s:0", IDLE)
    tmux("new-window", "-d", "-t", "s:1", IDLE)
    tmux("new-window", "-d", "-t", "s:2", SILENT)
    tmux("new-session", "-d", "-s", "t", IDLE)
    panes = dict(line.split() for line in tmux(
        "list-panes", "-a", "-F", "#{session_name}:#{window_index}.#{pane_index} #{pane_pid}").splitlines())
    draw(panes["s:0.0"], 11)
    draw(panes["s:1.0"], 33, five_hour=61)
    draw(panes["t:0.0"], 44, five_hour=5)

    first, second = connect([TMUX, "attach", "-t", "s"]), connect([TMUX, "attach", "-t", "t"])
    seen(lambda: clients() == 2)
    tmux("select-pane", "-t", "s:0.0")
    check("pane A", first, "5h=20 7d=41 context=11 model=Sample 5.6 usd=1.25")
    check("another connection on another session, at the same time", second, "5h=5 7d=41 context=44")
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

    # The others are near their limits. That is theirs, and may be another account's.
    draw(panes["t:0.0"], 44, five_hour=95, seven_day=97)
    draw(panes["s:0.0"], None)
    tmux("select-window", "-t", "s:0")
    tmux("select-pane", "-t", "s:0.0")
    check("a Claude Code that has just started, and the others near their limits", first,
          "5h=- 7d=- context=- model=Sample 5.6 usd=1.25", named=True, whole=True)
    check("one near its own limits", second, "5h=95 7d=97 context=44 model=Sample 5.6 usd=1.25 warns", whole=True)
    tmux("select-window", "-t", "s:2")
    check("a Claude Code that writes nothing", first, "nothing", named=True)
    silent = connect([nameless, "300"])
    check("the same without tmux", silent, "nothing", named=True)
    tmux("select-window", "-t", "s:0")
    tmux("select-pane", "-t", "s:0.1")
    check("a pane where it cannot be told, and the app names Claude Code", first,
          "5h=95 7d=97 context=- model=- usd=- other session", named=True, whole=True)
    draw(panes["t:0.0"], 44, five_hour=5)
    draw(panes["s:0.0"], 11)
    tmux("select-window", "-t", "s:1")

    bare = connect([])
    check("a connection without a terminal", bare, "nothing")
    check("the same, and the app names Claude Code", bare, LIMITS_ONLY, named=True)

    claude = child(child(plain.pid))
    draw(claude, 77, five_hour=7)
    check("no tmux", plain, "5h=7 7d=41 context=77")
    os.kill(claude, signal.SIGSTOP)
    time.sleep(0.5)
    check("that Claude Code is stopped, as by Ctrl-Z", plain, "nothing")
    os.kill(claude, signal.SIGCONT)
    time.sleep(0.5)
    check("and goes on", plain, "5h=7 7d=41 context=77")
    os.kill(claude, signal.SIGKILL)
    time.sleep(0.5)
    ended = connect(["/bin/sh", "-c", "sleep 300; :"])
    check("that Claude Code has ended", ended, "nothing")

    old = NOW - 45 * 60
    os.utime(os.path.join(folder, panes["s:1.0"]), (old, old))
    check("a reading of 45 minutes ago", first, "nothing")

    # Only this user can write there. What is not a small file of a running
    # process is not read, whatever it is. Each one alone, in the place of the
    # file that counts.
    mine = os.path.join(folder, panes["s:1.0"])
    elsewhere = os.path.join(home.name, "elsewhere")
    write(elsewhere, "context 66\n")
    os.remove(mine)
    os.symlink(elsewhere, mine)
    check("a link in the place of the file", first, "nothing")
    os.remove(mine)
    write(mine, "context 66\n" + "A" * 100_000)
    check("a big file in its place", first, "nothing")
    os.makedirs(os.path.join(home.name, ".local/bin"))
    fake = os.path.join(home.name, ".local/bin/find")
    write(fake, f"#!/bin/sh\necho ./{panes['s:1.0']}\n")
    os.chmod(fake, 0o700)
    answer = check("a file that grew after it was listed", first, "5h=- 7d=- context=66")
    report("and only its beginning is read", 0 < answer.count("A") <= 512, len(answer))
    os.remove(fake)
    os.remove(mine)
    draw(panes["s:1.0"], 33, five_hour=61)
    terminal = tmux("display-message", "-p", "-t", "s:1.0", "#{pane_tty}").removeprefix("/dev/")
    for number in range(200_000, 200_008):
        # Without the check of the names this is a row of ps: a second Claude Code here.
        write(os.path.join(folder, f"{number} 1 S {terminal}"), "x")
        write(os.path.join(folder, str(number)), "context 66\n")
    for name in ("1 2;touch pwned", "$(touch pwned)", "-n"):
        write(os.path.join(folder, name), "x")
    check("files with strange names", first, "5h=61 7d=41 context=33")
    report("and nothing in a name runs", not os.path.exists(os.path.join(home.name, "pwned"))
           and not os.path.exists(os.path.join(folder, "pwned")), os.listdir(folder))

    # What ended sessions left does not push out the one on screen.
    for number in range(100_000, 100_060):
        write(os.path.join(folder, str(number)), "five_hour 99\n" * 39)
    draw(panes["s:1.0"], 33, five_hour=61)
    answer = check("sixty recent files of ended sessions", first, "5h=61 7d=41 context=33")
    report("and none of them comes back", "five_hour 99" not in answer, len(answer))

    # The answer has a limit, so a crowd of running ones is cut. Those that
    # write nothing take no room from the others.
    crowds = []
    for command in (f"'{nameless}'", "sleep"):
        crowd = connect(["/bin/sh", "-c", f"for i in 1 2 3 4 5 6; do for j in 1 2 3 4 5; do {command} 300 & done; done; wait"])
        crowds.append(child(crowd.pid))
        seen(lambda: len(children(crowds[-1])) == 30, "thirty processes did not start")
    for process in children(crowds[-1]):
        write(os.path.join(folder, str(process)), "five_hour 99\n" * 39)
    answer = look(first)[0]
    rows = [line.split(" ")[0] for line in answer.splitlines()]
    report("of thirty more that run, 24 are read, and 24 of thirty that write nothing are named",
           rows.count("F") == 24 and rows.count("N") == 24 and len(answer) < 16384,
           (rows.count("F"), rows.count("N"), len(answer)))
finally:
    for connection in connections:
        connection.kill()
    tmux("kill-session", "-t", "s")
    tmux("kill-session", "-t", "t")

print(f"{len(failures)} failed" if failures else "look: all passed")
sys.exit(1 if failures else 0)
