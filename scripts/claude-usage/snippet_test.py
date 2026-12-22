"""The lines a person adds to their status line script (Resources/ClaudeUsageSnippet.sh),
run in every shell this machine has, on made-up input.

They sit in somebody else's script, so what counts most is that this script
notices nothing: same input, no output of ours, no error, whatever arrives.
Usage: snippet_test.py <snippet> [shell ...]
"""
import concurrent.futures
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time

SNIPPET = open(sys.argv[1], encoding="utf-8").read()
SHELLS = sys.argv[2:] or [s for s in ("/bin/sh", "/bin/dash", "/bin/bash", "/bin/zsh", "/bin/ksh") if os.path.exists(s)]
FOLDER = ".aplusterminal-usage"
# Everything the lines call. No jq, and nothing else either.
TOOLS = ("cat", "sed", "mkdir", "mv", "find", "rm")
# Plays a full disk or a read-only system: no file can be written. macOS only.
NO_FILES = ["/usr/bin/sandbox-exec", "-p",
            '(version 1)(allow default)(deny file-write*)(allow file-write* (subpath "/dev"))']

USUAL = {
    "session_id": "00000000-0000-4000-8000-000000000001", "transcript_path": "/x/SECRET", "cwd": "/x/SECRET",
    "model": {"id": "claude-sample", "display_name": "Sample 5.6"}, "workspace": {"current_dir": "/x/SECRET"},
    "cost": {"total_cost_usd": 0.0041, "total_duration_ms": 40588},
    "context_window": {
        "context_window_size": 1000000,
        "current_usage": {"input_tokens": 1000, "used_percentage": 99},
        "used_percentage": 34, "remaining_percentage": 66},
    "rate_limits": {
        "five_hour": {"used_percentage": 23.5, "resets_at": 1798000000},
        "seven_day": {"used_percentage": 41, "resets_at": 1798400000},
        "seven_day_other": {"used_percentage": 77, "resets_at": 1}},
}
WRITTEN = ("five_hour 23.5\nfive_hour_resets 1798000000\nseven_day 41\nseven_day_resets 1798400000\n"
           "context 34\ncost_usd 0.0041\nmodel Sample 5.6\n")

failures = []


def check(what, good, detail=""):
    print(("ok    " if good else "FAIL  ") + what + ("" if good else f": {detail!r}"))
    if not good:
        failures.append(what)


def copy(**changes):
    return {**json.loads(json.dumps(USUAL)), **changes}


def encode(value):
    if isinstance(value, bytes):
        return value
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode("utf-8", "surrogateescape")


class Home:
    """A home folder with a status line script in it: the snippet, then `script`."""

    def __init__(self, shell, script="cat\n", before=""):
        self.folder = tempfile.TemporaryDirectory(prefix="usage home ")
        self.path = self.folder.name
        self.shell = shell
        self.script = os.path.join(self.path, "status line.sh")
        with open(self.script, "w", encoding="utf-8") as file:
            file.write(f"#!{shell}\n{before}{SNIPPET}{script}")
        self.tools = os.path.join(self.path, "tools")
        os.mkdir(self.tools)
        for tool in TOOLS:
            os.symlink(shutil.which(tool), os.path.join(self.tools, tool))

    def run(self, value, claude=4242, under=(), **changes):
        env = {"HOME": self.path, "PATH": self.tools, "CLAUDE_PID": str(claude), **changes}
        return subprocess.run([*under, self.shell, self.script], input=encode(value), capture_output=True,
                              env={k: v for k, v in env.items() if v is not None}, cwd=self.path)

    def names(self):
        folder = os.path.join(self.path, FOLDER)
        return sorted(os.listdir(folder)) if os.path.isdir(folder) else []

    def read(self, claude=4242):
        try:
            with open(os.path.join(self.path, FOLDER, str(claude)), encoding="utf-8") as file:
                return file.read()
        except FileNotFoundError:
            return None

    def mode(self, *path):
        return stat.S_IMODE(os.stat(os.path.join(self.path, FOLDER, *path)).st_mode)


def unnoticed(result, value):
    """The person's script (`cat`) got its input and nothing of ours came out."""
    return (result.stdout.rstrip(b"\n") == encode(value).rstrip(b"\n")
            and result.stderr == b"" and result.returncode == 0)


for shell in SHELLS:
    home = Home(shell)
    result = home.run(USUAL)
    check(f"{shell}: usual input is passed on", unnoticed(result, USUAL), result)
    check(f"{shell}: only the named fields are written", home.read() == WRITTEN, home.read())
    check(f"{shell}: private folder and file, nothing left over",
          home.mode() == 0o700 and home.mode("4242") == 0o600 and home.names() == ["4242"], home.names())

    # The app may read at any moment, so a new text takes the place of the old
    # one whole. An open file still holds the old one.
    with open(os.path.join(home.path, FOLDER, "4242"), encoding="utf-8") as reader:
        home.run(copy(cost={"total_cost_usd": 2}))
        old = reader.read()
    check(f"{shell}: a file is replaced, never half written",
          old == WRITTEN and home.read() == WRITTEN.replace("0.0041", "2"), (old, home.read()))

    if os.path.exists(NO_FILES[0]):
        for before in ("", "set -eu\n"):
            home = Home(shell, before=before)
            result = home.run(USUAL, under=NO_FILES)
            check(f"{shell}: no file can be written{', strict script' if before else ''}",
                  unnoticed(result, USUAL) and home.names() == [], result)

    # A home on a full disk still takes a new name, but nothing fits in the
    # file, and sed says so. mv can fail too.
    for tool in ("sed", "mv"):
        home = Home(shell)
        home.run(USUAL)
        failing = os.path.join(home.tools, tool)
        os.remove(failing)
        with open(failing, "w", encoding="utf-8") as file:
            file.write("#!/bin/sh\nexit 4\n")
        os.chmod(failing, 0o700)
        result = home.run(copy(cost={"total_cost_usd": 2}))
        check(f"{shell}: {tool} fails, the last figures stay and nothing is left over",
              unnoticed(result, copy(cost={"total_cost_usd": 2})) and home.names() == ["4242"]
              and home.read() == WRITTEN, (result, home.names(), home.read()))

    # Text a project, a folder or a model name can bring in.
    hostile = copy(
        session_name='x"five_hour":{"used_percentage":99,"resets_at":5},"model":{"display_name":"EVIL"},'
                     "`touch pwned`$(touch pwned) %s %n \\n APLUS_END",
        cwd="/tmp/it's a {folder}/\nAPLUS_END\nmodel EVIL\n$(touch pwned)")
    hostile["model"]["display_name"] = "Bad\u202e$(touch pwned)\nfive_hour 99"
    hostile["cost"]["total_cost_usd"] = "1;touch pwned"
    home = Home(shell)
    result = home.run(hostile)
    text = home.read() or ""
    check(f"{shell}: hostile input is passed on", unnoticed(result, hostile), result)
    check(f"{shell}: hostile input writes no field of its own",
          text == WRITTEN.replace("cost_usd 0.0041\nmodel Sample 5.6\n", ""), text)
    check(f"{shell}: hostile input runs nothing",
          not [name for name in os.listdir(home.path) if "pwned" in name], os.listdir(home.path))

    unlimited = copy(context_window={"current_usage": None, "used_percentage": None}, cost={"total_cost_usd": 1e-7})
    del unlimited["rate_limits"]
    for name, value, expected in (
        ("no limits, no answer yet", unlimited, "model Sample 5.6\n"),
        ("300 KB", copy(session_name="a" * 300_000), WRITTEN),
        ("empty input", b"", ""),
        ("no JSON", b"\x01\xff{{{ $(touch pwned)", ""),
        ("another JSON", b'{"five_hour":[],"model":"x","cost":{"total_cost_usd":null}}', ""),
    ):
        home = Home(shell)
        result = home.run(value)
        check(f"{shell}: {name}", unnoticed(result, value) and home.read() == expected, (result, home.read()))

    # A strict script, a home that does not exist, and no CLAUDE_PID.
    home = Home(shell, before="set -eu\n", script="echo line\ncat\n")
    result = home.run(USUAL, HOME="/nonexistent", CLAUDE_PID=None)
    check(f"{shell}: strict script without a home",
          result.stdout == b"line\n" + encode(USUAL) + b"\n" and result.returncode == 0 and result.stderr == b"", result)
    home = Home(shell)
    home.run(USUAL, CLAUDE_PID=None)
    check(f"{shell}: without CLAUDE_PID the parent process names the file", home.names() == [str(os.getpid())], home.names())

    # The script for a status line that is not a shell script.
    home = Home(shell, script=f"'{sys.executable}' -I -c 'import json, sys; print(json.load(sys.stdin)[\"version\"])'\n")
    result = home.run(copy(version="1.2.3"))
    check(f"{shell}: another program on the last line gets the input", result.stdout == b"1.2.3\n", result)

    # What an ended Claude Code left goes when the next one starts.
    home = Home(shell)
    home.run(USUAL, claude=1)
    home.run(USUAL, claude=2)
    old = time.time() - 3 * 86_400
    os.utime(os.path.join(home.path, FOLDER, "1"), (old, old))
    home.run(USUAL, claude=2)
    kept = home.names()
    home.run(USUAL, claude=3)
    check(f"{shell}: old files go when a new Claude Code starts",
          kept == ["1", "2"] and home.names() == ["2", "3"], (kept, home.names()))

    # Twelve sessions, each drawing its status line eight times, all at once.
    home = Home(shell)

    def draw(job):
        claude, turn = job
        value = copy()
        value["context_window"]["used_percentage"] = claude
        return unnoticed(home.run(value, claude=claude), value)

    jobs = [(claude, turn) for turn in range(8) for claude in range(10, 22)]
    with concurrent.futures.ThreadPoolExecutor(12) as pool:
        drawn = list(pool.map(draw, jobs))
    files = {claude: home.read(claude) for claude in range(10, 22)}
    check(f"{shell}: many sessions at once keep to their own files",
          all(drawn) and home.names() == [str(claude) for claude in range(10, 22)]
          and all(text == WRITTEN.replace("context 34", f"context {claude}") for claude, text in files.items()), files)

print(f"{len(failures)} failed" if failures else "snippet: all passed")
sys.exit(1 if failures else 0)
