# The demo SSH host for the iPhone Duo screenshot sitting. Build and run it
# with serve.sh; README.md has the why. The image holds no secret: no password
# (serve.sh sets one in the running container) and no host keys (the
# entrypoint makes them when a container starts).
FROM ubuntu:24.04

RUN <<'EOF'
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends openssh-server tmux
rm -rf /var/lib/apt/lists/*
# The package made host keys while installing. Drop them.
rm -f /etc/ssh/ssh_host_*
# No message of the day, legal notice or news: a login prints nothing before tmux.
rm -rf /etc/update-motd.d /etc/legal
: > /etc/motd
# The base image's spare account goes. `demo` is the only login, has no sudo
# (none is installed), and its password stays locked until serve.sh sets one.
userdel -r ubuntu 2>/dev/null || true
useradd --create-home --shell /bin/bash demo
install -d -o demo -g demo /home/demo/project
EOF

# sshd reads this before its own defaults, and the first value it meets wins.
COPY <<'EOF' /etc/ssh/sshd_config.d/00-demo-host.conf
Port 2222
AllowUsers demo
PermitRootLogin no
# The Release app on the phone logs in with a password. The simulator capture
# logs in with a key, which exists only when serve.sh --authorized-key put it
# there; with no key installed, key login has nothing to match.
PasswordAuthentication yes
PermitEmptyPasswords no
PubkeyAuthentication yes
AuthorizedKeysFile .ssh/authorized_keys
KbdInteractiveAuthentication no
UsePAM no
MaxAuthTries 4
LoginGraceTime 30
# A terminal and nothing else: no tunnels out of the container.
AllowTcpForwarding no
AllowAgentForwarding no
X11Forwarding no
PermitTunnel no
PermitUserEnvironment no
# Nothing on screen before tmux: no banner, and no "Last login from <address>".
PrintMotd no
PrintLastLog no
SetEnv LANG=C.UTF-8
EOF

COPY <<'EOF' /etc/tmux.conf
set -g default-terminal "tmux-256color"
# The app's scroll gesture arrives as mouse-wheel events.
set -g mouse on
set -g history-limit 10000
set -g base-index 1
# Window names are fixed labels, never the running command.
set -g allow-rename off
setw -g automatic-rename off
# The status line: session, windows, and the container's hostname. No clock
# or date to look stale in a screenshot, and no periodic redraw.
set -g status-interval 0
set -g status-style "bg=colour235,fg=colour245"
set -g status-left " #S "
set -g status-right " #H "
setw -g window-status-format " #I:#W "
setw -g window-status-current-format " #I:#W "
setw -g window-status-current-style "fg=colour80,bold"
# Do not copy SSH_CONNECTION (client and server addresses) into the session.
set -g update-environment ""
EOF

COPY --chown=demo:demo <<'EOF' /home/demo/.bashrc
# The app's side-channel commands are not interactive: nothing to set up.
case $- in *i*) ;; *) return ;; esac
# Same fixed colours as agent-demo.sh; the app draws base blue too dark.
PS1='\[\033[38;5;114m\]\u@\h\[\033[0m\]:\[\033[38;5;80m\]\w\[\033[0m\]\$ '
EOF

COPY --chown=demo:demo <<'EOF' /home/demo/.bash_profile
[ -f ~/.bashrc ] && . ~/.bashrc
# An SSH login with a terminal goes straight into the prepared tmux session.
if [ -z "${TMUX:-}" ] && [ -n "${SSH_TTY:-}" ]; then
  exec /usr/local/bin/agent-demo attach
fi
EOF

COPY --chmod=755 agent-demo.sh /usr/local/bin/agent-demo

COPY --chmod=755 <<'EOF' /usr/local/bin/demo-host-entrypoint
#!/bin/sh
set -eu
mkdir -p /run/sshd
ssh-keygen -A >/dev/null
runuser -l demo -c '/usr/local/bin/agent-demo session'
# sshd stays in the foreground as the container's main process, logging to
# stderr (`serve.sh logs`).
exec /usr/sbin/sshd -D -e
EOF

EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/demo-host-entrypoint"]
