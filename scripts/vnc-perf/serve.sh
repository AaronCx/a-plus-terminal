#!/bin/bash
# A reproducible, credential-free VNC server for Monitor work: TigerVNC in a
# container, published on this machine's loopback only. Role `perf` (the
# default) serves a deterministic screen workload for performance work (PR A).
# Role `keys` runs a key recorder in its place, for the remote keyboard's
# live tests, with a control port of its own. See README.md next to this file.
#
# Usage:
#   scripts/vnc-perf/serve.sh start  [--geometry WxH] [--port N] [--name NAME]
#                                    [--frame-rate HZ] [--netem '<tc netem args>']
#                                    [--role perf|keys] [--control-port N]
#   scripts/vnc-perf/serve.sh stop   [--name NAME | --all]
#   scripts/vnc-perf/serve.sh status
#   scripts/vnc-perf/serve.sh logs   [--name NAME] [-f]
#
# Defaults: 1920x1080, port 5901, name aplus-vnc-perf, server frame clock
# 60 Hz, no link shaping, role perf. --control-port is for role keys only;
# its default is the port plus 1000.
#
# It only ever touches containers carrying its own label, and it refuses to
# publish a port anywhere but 127.0.0.1.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
image="aplus-vnc-perf:latest"
label="aplus-vnc-perf"

geometry="1920x1080"
port="5901"
name="aplus-vnc-perf"
frame_rate="60"
netem=""
role="perf"
control_port=""
all=0
follow=0

die() { echo "serve.sh: $*" >&2; exit 1; }

usage() {
  sed -n '8,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

need_docker() {
  command -v docker >/dev/null 2>&1 || die "docker is not installed"
  docker info >/dev/null 2>&1 || die "the Docker engine is not running"
}

# A change to any file that goes into the image must rebuild it.
inputs_id() {
  cat "$here/Dockerfile" "$here/entrypoint.sh" "$here/workload.py" "$here/keyrecorder.py" | cksum | tr ' ' '-'
}

container_label() { # NAME KEY -> value, empty if absent
  docker container inspect -f "{{ index .Config.Labels \"$2\" }}" "$1" 2>/dev/null || true
}

exists() { docker container inspect "$1" >/dev/null 2>&1; }

ours() { [ "$(container_label "$1" "$label")" = "1" ]; }

running() {
  [ "$(docker container inspect -f '{{ .State.Running }}' "$1" 2>/dev/null || true)" = "true" ]
}

# First line the port sends, without its newline: "RFB 003.008" when up.
# Docker's port forwarder accepts connections before the server listens, so a
# successful connect proves nothing; the banner does.
banner() {
  (
    exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
    IFS= read -r -t 2 line <&3 || exit 1
    printf '%s' "$line"
  ) 2>/dev/null || true
}

# First line the key recorder's control port answers to STATE with: it starts
# with {"ok":true when the recorder is up. Empty when nothing answers. As with
# the banner, a successful connect alone proves nothing.
recorder_state() {
  (
    exec 3<>"/dev/tcp/127.0.0.1/$1" || exit 1
    printf 'STATE\n' >&3
    IFS= read -r -t 2 line <&3 || exit 1
    printf '%s' "$line"
  ) 2>/dev/null || true
}

ensure_image() {
  local want have
  want="$(inputs_id)"
  have="$(docker image inspect -f "{{ index .Config.Labels \"$label.inputs\" }}" "$image" 2>/dev/null || true)"
  if [ "$have" != "$want" ]; then
    echo "serve.sh: building $image" >&2
    docker build -q -t "$image" --label "$label.inputs=$want" "$here" >&2
  fi
}

fail_start() { # MESSAGE: show the logs, remove our container, exit 1
  echo "serve.sh: $1" >&2
  echo "----- container logs -----" >&2
  docker logs "$name" >&2 2>&1 || true
  docker rm -f "$name" >/dev/null 2>&1 || true
  exit 1
}

cmd_start() {
  [[ "$geometry" =~ ^[1-9][0-9]{2,4}x[1-9][0-9]{2,4}$ ]] || die "bad --geometry '$geometry' (want WxH)"
  if ! [[ "$port" =~ ^[1-9][0-9]{3,4}$ ]] || [ "$port" -lt 1024 ] || [ "$port" -gt 65535 ]; then
    die "bad --port '$port' (want 1024-65535)"
  fi
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "bad --name '$name'"
  if ! [[ "$frame_rate" =~ ^[1-9][0-9]{0,2}$ ]] || [ "$frame_rate" -gt 240 ]; then
    die "bad --frame-rate '$frame_rate' (want 1-240)"
  fi
  [ "$role" = perf ] || [ "$role" = keys ] || die "bad --role '$role' (want perf or keys)"
  if [ "$role" = keys ]; then
    [ -n "$control_port" ] || control_port=$((port + 1000))
    if ! [[ "$control_port" =~ ^[1-9][0-9]{3,4}$ ]] || [ "$control_port" -lt 1024 ] || [ "$control_port" -gt 65535 ]; then
      die "bad --control-port '$control_port' (want 1024-65535; the default is --port plus 1000)"
    fi
    [ "$control_port" != "$port" ] || die "--control-port and --port are both $port"
  else
    [ -z "$control_port" ] || die "--control-port is for --role keys: the perf role has no control port"
  fi
  # Split --netem into words once, here, before anything is created. A value
  # with no word in it (empty, or only blanks) means no shaping. Settling that
  # now keeps the label, the NET_ADMIN capability and the tc call in step, and
  # keeps an empty array away from "${netem_args[@]}" below: bash 3.2 (macOS
  # /bin/bash) treats that as an unbound variable under `set -u`, which used
  # to end the script after the container was started and leave it running.
  local netem_args=()
  set -f # no globbing while the value is split
  # shellcheck disable=SC2206
  netem_args=($netem)
  set +f
  if [ "${#netem_args[@]}" -gt 0 ]; then netem="${netem_args[*]}"; else netem=""; fi

  need_docker
  ensure_image
  local want
  want="$(inputs_id)"

  if exists "$name"; then
    ours "$name" || die "a container named '$name' exists and was not created by this script; pick another --name"
    if running "$name" \
      && [ "$(container_label "$name" "$label.geometry")" = "$geometry" ] \
      && [ "$(container_label "$name" "$label.port")" = "$port" ] \
      && [ "$(container_label "$name" "$label.frame-rate")" = "$frame_rate" ] \
      && [ "$(container_label "$name" "$label.netem")" = "$netem" ] \
      && [ "$(container_label "$name" "$label.inputs")" = "$want" ] \
      && [ "$(container_label "$name" "$label.role")" = "$role" ] \
      && [ "$(container_label "$name" "$label.control-port")" = "$control_port" ] \
      && [[ "$(banner "$port")" == RFB\ * ]] \
      && { [ "$role" = perf ] || [[ "$(recorder_state "$control_port")" == '{"ok":true'* ]]; }; then
      echo "$name: already running, $geometry at $frame_rate Hz on 127.0.0.1:$port${control_port:+, key recorder with control port 127.0.0.1:$control_port}"
      return 0
    fi
    docker rm -f "$name" >/dev/null
  fi

  local caps=(--cap-drop ALL)
  [ -z "$netem" ] || caps+=(--cap-add NET_ADMIN)
  # What the role adds to the run. Never empty (see the note on bash 3.2 above).
  local role_args=(-e "VNC_ROLE=$role")
  [ "$role" = perf ] || role_args+=(-p "127.0.0.1:$control_port:5999")

  docker run -d --init --name "$name" \
    --label "$label=1" \
    --label "$label.geometry=$geometry" \
    --label "$label.port=$port" \
    --label "$label.frame-rate=$frame_rate" \
    --label "$label.netem=$netem" \
    --label "$label.inputs=$want" \
    --label "$label.role=$role" \
    --label "$label.control-port=$control_port" \
    "${caps[@]}" --security-opt no-new-privileges \
    -e "VNC_GEOMETRY=$geometry" \
    -e "VNC_FRAME_RATE=$frame_rate" \
    -p "127.0.0.1:$port:5900" \
    "${role_args[@]}" \
    "$image" >/dev/null || {
      # A failed run (port taken, for one) can leave a created container.
      if exists "$name" && ours "$name"; then docker rm -f "$name" >/dev/null 2>&1 || true; fi
      die "docker run failed"
    }

  local published
  published="$(docker port "$name" 5900/tcp 2>/dev/null || true)"
  [ "$published" = "127.0.0.1:$port" ] || fail_start "port is published as '$published', expected 127.0.0.1:$port only"
  if [ "$role" = keys ]; then
    published="$(docker port "$name" 5999/tcp 2>/dev/null || true)"
    [ "$published" = "127.0.0.1:$control_port" ] \
      || fail_start "the control port is published as '$published', expected 127.0.0.1:$control_port only"
  fi

  if [ -n "$netem" ]; then
    docker exec -u 0 "$name" tc qdisc replace dev eth0 root netem "${netem_args[@]}" \
      || fail_start "tc netem '$netem' was rejected"
  fi

  # Up to ~60 s for the RFB banner and for the role's X client. The workload
  # needs a few seconds at 5120x2880 to finish drawing its images. The key
  # recorder is ready when its log says so and its control port answers.
  local greeting="" output="" ready=0 ready_line="workload: running"
  [ "$role" = perf ] || ready_line="keyrecorder: running"
  for _ in $(seq 1 120); do
    running "$name" || fail_start "the container exited during startup"
    greeting="$(banner "$port")"
    output="$(docker logs "$name" 2>&1 || true)"
    if [[ "$greeting" == RFB\ * ]] && [[ "$output" == *"$ready_line"* ]] \
      && { [ "$role" = perf ] || [[ "$(recorder_state "$control_port")" == '{"ok":true'* ]]; }; then
      ready=1
      break
    fi
    sleep 0.5
  done
  if [ "$ready" != 1 ]; then
    [ "$role" = keys ] || fail_start "no RFB banner and running workload on 127.0.0.1:$port within 60 s (last banner: '$greeting')"
    fail_start "no RFB banner on 127.0.0.1:$port and answering key recorder on 127.0.0.1:$control_port within 60 s (last banner: '$greeting')"
  fi

  echo "$name: $geometry at $frame_rate Hz on 127.0.0.1:$port ($greeting, no authentication${netem:+, netem $netem}${control_port:+, key recorder with control port 127.0.0.1:$control_port})"
}

cmd_stop() {
  need_docker
  local targets=("$name") target
  if [ "$all" = 1 ]; then
    targets=()
    while IFS= read -r target; do
      [ -z "$target" ] || targets+=("$target")
    done < <(docker ps -a --filter "label=$label=1" --format '{{.Names}}')
  fi
  [ "${#targets[@]}" -gt 0 ] || { echo "nothing to stop"; return 0; }
  for target in "${targets[@]}"; do
    if ! exists "$target"; then
      echo "$target: not running"
    elif ours "$target"; then
      docker rm -f "$target" >/dev/null
      echo "$target: stopped and removed"
    else
      die "a container named '$target' exists and was not created by this script; left alone"
    fi
  done
}

cmd_status() {
  need_docker
  local names target state greeting published recorder control
  names="$(docker ps -a --filter "label=$label=1" --format '{{.Names}}' | sort)"
  [ -n "$names" ] || { echo "no vnc-perf containers"; return 0; }
  while IFS= read -r target; do
    state="$(docker container inspect -f '{{ .State.Status }}' "$target")"
    greeting="$(banner "$(container_label "$target" "$label.port")")"
    # `docker port` prints nothing at all for an instance that is not running,
    # so the fallback has to be the shell's: sed cannot rewrite a line it
    # never gets.
    published="$(docker port "$target" 5900/tcp 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)"
    # A key recorder instance gets one more clause; a perf line is unchanged.
    recorder=""
    if [ "$(container_label "$target" "$label.role")" = keys ]; then
      control="$(docker port "$target" 5999/tcp 2>/dev/null | tr '\n' ' ' | sed 's/ $//' || true)"
      if [[ "$(recorder_state "$(container_label "$target" "$label.control-port")")" == '{"ok":true'* ]]; then
        recorder=", key recorder at ${control:-nowhere} (answering)"
      else
        recorder=", key recorder at ${control:-nowhere} (no answer)"
      fi
    fi
    printf '%s: %s, %s at %s Hz, published %s, banner %s, netem %s%s\n' \
      "$target" "$state" \
      "$(container_label "$target" "$label.geometry")" \
      "$(container_label "$target" "$label.frame-rate")" \
      "${published:-nowhere}" \
      "${greeting:-none}" \
      "$(container_label "$target" "$label.netem" | sed 's/^$/off/')" \
      "$recorder"
  done <<<"$names"
}

cmd_logs() {
  need_docker
  exists "$name" || die "no container named '$name'"
  ours "$name" || die "a container named '$name' exists and was not created by this script"
  if [ "$follow" = 1 ]; then
    docker logs -f "$name" 2>&1
  else
    docker logs "$name" 2>&1
  fi
}

command="${1:-}"
[ $# -gt 0 ] && shift
while [ $# -gt 0 ]; do
  case "$1" in
    --geometry) [ $# -ge 2 ] || usage; geometry="$2"; shift 2 ;;
    --port)     [ $# -ge 2 ] || usage; port="$2"; shift 2 ;;
    --name)     [ $# -ge 2 ] || usage; name="$2"; shift 2 ;;
    --frame-rate) [ $# -ge 2 ] || usage; frame_rate="$2"; shift 2 ;;
    --netem)    [ $# -ge 2 ] || usage; netem="$2"; shift 2 ;;
    --role)     [ $# -ge 2 ] || usage; role="$2"; shift 2 ;;
    --control-port) [ $# -ge 2 ] || usage; control_port="$2"; shift 2 ;;
    --all)      all=1; shift ;;
    -f|--follow) follow=1; shift ;;
    *) usage ;;
  esac
done

case "$command" in
  start)  cmd_start ;;
  stop)   cmd_stop ;;
  status) cmd_status ;;
  logs)   cmd_logs ;;
  *)      usage ;;
esac
