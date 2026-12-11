# Demo host for the iPhone Duo screenshots

The inner-display App Store shots are captured on a real iPhone Duo running
the Release build. That build has no test seed, so the phone needs a real SSH
server to connect to, and that server must show nothing personal. This folder
is that server: a container on this Mac, up for one sitting, with a tmux
session that already holds the two terminal pictures the shot list needs.

Everything on screen is fixed text: an agent with no product name, an
invented project, the hostname `dev-server`. No dates, no clock, no real
hostnames or addresses.

## Run it

Docker Desktop must be running. Nothing is installed on the Mac.

```sh
scripts/demo-host/serve.sh start --bind <tailscale-ip>      # port 2222
scripts/demo-host/serve.sh start --bind <tailscale-ip> --port 2200 --name my-demo
scripts/demo-host/serve.sh status
scripts/demo-host/serve.sh logs
scripts/demo-host/serve.sh stop
```

`--bind` is required and takes one IPv4 address of this Mac that the phone can
reach, normally its Tailscale address (`ifconfig | grep "inet 100\."`).
`start` refuses to run without it and refuses `0.0.0.0`.

`start` builds the image `aplus-demo-host:local` if it is missing or if
`Dockerfile` or `agent-demo.sh` changed since it was built, starts the
container, waits until SSH answers on `<tailscale-ip>:<port>`, and prints what
to enter on the phone:

| Field    | Value                                            |
|----------|--------------------------------------------------|
| Name     | `Dev Server`                                     |
| Host     | `<tailscale-ip>`                                 |
| Port     | `2222`                                           |
| Username | `demo`                                           |
| Method   | Password: the one line in `~/.aplus-demo-host/password` |

The password is four short words and two digits, such as
`maple-frost-cabin-river-47` (that one is an example, not a real password).
`start` never prints it; read it with `cat ~/.aplus-demo-host/password`.

`start` says what it did, on the line under "Demo host is up":

- **Same address, port and name as the container that exists:** the container
  is kept, with its password and host key. If it had stopped (after a Docker
  Desktop restart, say) it is started again, still the same container.
- **Another address, port or name, or an edited `Dockerfile` or
  `agent-demo.sh`:** the container is replaced. The new one has a new password
  and a new host key, so the saved password stops working and the app asks
  about the changed key on the next connect.
- **The password file is gone but the container is not:** the container gets a
  new password and keeps its host key.

If the replacement cannot start (a port in use, an address that is not on this
Mac), `start` puts the previous container back as it was and says so.

`stop` removes the container and deletes the password file. Run it when the
sitting is over.

### For the simulator capture: key login

The simulator capture's test seed logs in with a key, not a password. Give
`start` the public half of that key:

```sh
scripts/demo-host/serve.sh start --bind 127.0.0.1 --authorized-key <file.pub>
```

The simulator shares the Mac's network, so `127.0.0.1` reaches the host and
nothing is published beyond this Mac. `start` checks that the file holds
exactly one OpenSSH public key line, and refuses a private key. The key becomes
the only one `demo` accepts. A `start` without `--authorized-key` removes it,
so the host always matches the last `start`. Password login stays on either
way.

## What the phone sees

Every SSH login attaches to the same tmux session. Its status line reads
`main`, the window list, and `dev-server`. Switch windows with `Ctrl-b 1` and
`Ctrl-b 2`. Both windows redraw themselves within a second of a size change,
so fold or unfold first, then take the shot.

| Window    | For                                   | Shows |
|-----------|---------------------------------------|-------|
| `1:agent` | Shot 1, laptop pose: the agent above the fold, the keyboard below | A coding agent reads code, runs the tests, finds a failing one, proposes a diff, and asks whether to apply it. The cursor waits after the question. |
| `2:build` | Shot 3, open flat: the full-width grid | A 365-step build log drawn to the pane's width, with a summary at the bottom and about 350 lines of scrollback to pan through. |

Width, in terminal columns:

- The build log fills the pane exactly, with no wrapped line, from 37 columns
  up. It is complete from 77. Below that it drops detail instead of wrapping:
  the end of the summary line under 77, the test rows' case counts under 73,
  and under 62 the ends of the longest step names, marked with `…`.
- The agent transcript is not reflowed. It needs 57 columns; in a narrower pane
  its longest lines wrap.

If the font size is raised for a shot, check that the pane still has those
columns.

In the agent window, printable keys appear after the question, as a typed
reply would, and Backspace removes them. Return plays the transcript again
with pauses (about eight seconds of "working", then "waiting"). Control keys
and arrows do nothing: Ctrl-C does not close the window and Ctrl-S does not
freeze it. The build window ignores the keyboard.

The agent window is built to read as an agent **waiting** under the app's
rules: a burst of output, then quiet, and no shell prompt at the end
(`aPlusTerminal/SSH/AgentActivityMonitor.swift`). With the app's default agent
setting (Auto) the session then reads "Agent is waiting", with nothing to set
up on the phone.

The agent has no name on purpose: a store shot may not show a third-party
product, and an invented name can turn out to be one. The header says `agent`
and the transcript names no tool.
If a shot needs another label on the session, add a custom agent on the phone
before connecting (Settings, Agents, Add Agent) and under "How to recognize
it" add `waiting for you`, which the window prints above the question. The
name given there is what the app shows, so search it first.

`Ctrl-b c` opens a plain shell (`demo@dev-server:~/project$`) if a shot needs
one. Close it with `exit` so the status line goes back to two windows.

Two things to keep out of the shots:

- The app's server list shows `demo@<tailscale-ip>:2222` under the server's
  name. That is a real address. Capture the terminal screens, not the list.
- A reply typed after the question stays on screen until Backspace or Return.

## Security

- **One address.** The port is published on the `--bind` address only. It is
  not reachable on the Mac's other interfaces.
- **One unprivileged user.** `demo` is the only account that can log in. Root
  login is off, there is no sudo in the image, and the container runs with a
  short capability list and `no-new-privileges`, so `demo` cannot become root.
- **A password for one sitting, and a key only when asked for.** The Release
  app logs in with a password, which saves importing a key on the phone. Key
  login matches only a key given to `start --authorized-key`; without one there
  is no key to match. The password is made by `start`
  from the kernel's random source, lives in the running container and in
  `~/.aplus-demo-host/password` (mode 600, directory 700, outside the repo),
  and is gone after `stop`. It is never in the image, the repo, a command line
  or an environment variable.
- **A terminal and nothing else.** sshd refuses TCP, agent and X11 forwarding.
  Host keys are made when the container starts and are not in the image.

What it does not do: `demo` has a real shell, and that shell can open
outbound connections like any container, including to services on this Mac
through Docker's host gateway. There is no lockout after failed logins. So
bind it to the Tailscale address, not a shared network, keep the password to
yourself, and stop it when done. `serve.sh logs` shows sshd's log; in testing
the client addresses in it were Docker's internal ones, not the real client's.

## Files

| File            | What it is |
|-----------------|------------|
| `serve.sh`      | start, stop, status, logs. Runs on the Mac. Touches only containers it labelled. |
| `Dockerfile`    | Ubuntu 24.04 with openssh-server and tmux, the `demo` user, the sshd and tmux settings. |
| `agent-demo.sh` | The content of both windows and the tmux session setup. Runs in the container. |

The session lives on a named tmux socket, so from a shell on the host it is
`tmux -L demo ...`, for example `tmux -L demo capture-pane -p -t main:agent`.
`agent-demo.sh` explains why.
