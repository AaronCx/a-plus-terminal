#!/bin/bash
# Container entrypoint (runs INSIDE the image; start it with serve.sh, not by
# hand). Starts Xtigervnc, which is the X server and the VNC server in one
# process, then one program as its only X client: the workload (role `perf`,
# the default) or the key recorder (role `keys`). The container exits when
# either of them exits, so a crash shows up as a stopped container.
set -euo pipefail

geometry="${VNC_GEOMETRY:-1920x1080}"
frame_rate="${VNC_FRAME_RATE:-60}"
role="${VNC_ROLE:-perf}"

# The one X client of this role, and the name a VNC client is shown.
case "$role" in
  perf) client=/opt/vnc-perf/workload.py;    desktop="aplus-vnc-perf $geometry" ;;
  keys) client=/opt/vnc-perf/keyrecorder.py; desktop="aplus-vnc-keys $geometry" ;;
  *) echo "entrypoint: unknown VNC_ROLE '$role' (want perf or keys)" >&2; exit 2 ;;
esac

# -SecurityTypes None   no password: the port is published on loopback only
# -AlwaysShared         a second client never kicks the first one out
# -FrameRate 60         the server's frame clock: it samples the screen and
#                       sends at most this many frames per second per client
# -Log *:stderr:30      info level; includes the per-encoding statistics
#                       TigerVNC prints when a client disconnects
# -CompareFB 1          always drop pixels that did not change. The workload
#                       redraws its whole canvas per frame (see workload.py),
#                       and without this a client that asks for compression
#                       level 0 or 1 would be sent the full screen every frame
# -UseBlacklist=0       never lock a host out. Every client arrives from the
#                       same address (Docker's gateway), and each banner check
#                       by serve.sh counts as an unauthenticated attempt: with
#                       the default, five of them get the next real connection
#                       refused
# -AcceptSetDesktopSize=0  a client cannot change the geometry under the
#                       workload
Xtigervnc :1 \
  -geometry "$geometry" -depth 24 \
  -rfbport 5900 \
  -SecurityTypes None \
  -AlwaysShared \
  -FrameRate "$frame_rate" \
  -CompareFB 1 \
  -UseBlacklist=0 \
  -AcceptSetDesktopSize=0 \
  -desktop "$desktop" \
  -nolisten tcp \
  -Log '*:stderr:30' &
xpid=$!

for _ in $(seq 1 100); do
  [ -S /tmp/.X11-unix/X1 ] && break
  kill -0 "$xpid" 2>/dev/null || { echo "entrypoint: Xtigervnc exited during startup" >&2; exit 1; }
  sleep 0.1
done
[ -S /tmp/.X11-unix/X1 ] || { echo "entrypoint: X socket never appeared" >&2; exit 1; }

DISPLAY=:1 python3 -u "$client" &
wpid=$!

# First one to exit takes the container down with it. The status is taken with
# `||` on purpose: a crash is a non-zero status, and under `set -e` a bare
# `wait -n` would end the script right there, before the line below that says
# what happened.
status=0
wait -n "$xpid" "$wpid" || status=$?
echo "entrypoint: a process exited (status $status); stopping" >&2
kill "$xpid" "$wpid" 2>/dev/null || true
exit "$status"
