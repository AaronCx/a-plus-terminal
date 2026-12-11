#!/usr/bin/env bash
# serve.sh: run the demo SSH host for one screenshot sitting, in a container
# on this Mac. README.md next to this file has the why.
#
#   scripts/demo-host/serve.sh start --bind <ip> [--port 2222] [--name aplus-demo-host]
#                                    [--authorized-key <file.pub>]
#   scripts/demo-host/serve.sh stop | status | logs
#
# start publishes the container's sshd on ONE address of this Mac, never on
# every interface, makes a password for user `demo`, and keeps it only in a
# chmod-600 file outside the repo. --authorized-key also lets `demo` log in
# with that public key (the simulator capture's test seed logs in with a key);
# a start without it removes any key an earlier start put there, so the
# container always matches the last start. A later start keeps the container that is
# there when nothing about it changed (starting it again if it had stopped);
# otherwise it replaces it, and says so, because the password and host key
# change. stop removes the container and the password file.
# The script touches only containers that carry its own label.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd -P)"
image="aplus-demo-host:local"
label="aplus-terminal.demo-host"
container_port=2222
state_dir="$HOME/.aplus-demo-host"
password_file="$state_dir/password"

die() {
  echo "serve.sh: $*" >&2
  exit 1
}

usage() {
  cat >&2 <<'EOF'
usage: serve.sh start --bind <ip> [--port 2222] [--name aplus-demo-host]
                      [--authorized-key <file.pub>]
       serve.sh stop | status | logs
EOF
  exit 2
}

need_docker() {
  command -v docker >/dev/null 2>&1 || die "docker is not installed"
  docker info >/dev/null 2>&1 || die "the Docker daemon is not answering; start Docker Desktop and run this again"
}

# Ids of the containers this script made. The label is the only way onto this list.
ours() { docker ps -aq --filter "label=$label=1"; }

# The "address:port" a container publishes sshd on. It is read from the
# container's configuration, so a stopped container has it too.
published() {
  docker inspect -f "{{range index .HostConfig.PortBindings \"$container_port/tcp\"}}{{.HostIp}}:{{.HostPort}}{{end}}" "$1"
}

# Prints the address with leading zeros dropped, or fails if $1 is not a
# dotted IPv4 address.
ipv4() {
  local IFS=. part parts
  [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  # shellcheck disable=SC2206
  parts=($1)
  for part in "${parts[@]}"; do
    [ "$((10#$part))" -le 255 ] || return 1
  done
  printf '%d.%d.%d.%d' "$((10#${parts[0]}))" "$((10#${parts[1]}))" "$((10#${parts[2]}))" "$((10#${parts[3]}))"
}

# Build the image when it is missing, or when the files it is made from have
# changed since (an edited transcript must not be served from a stale image).
ensure_image() {
  local want have
  want="$(cat "$here/Dockerfile" "$here/agent-demo.sh" | cksum | tr ' ' '-')"
  have="$(docker image inspect -f "{{ index .Config.Labels \"$label.context\" }}" "$image" 2>/dev/null || true)"
  if [ "$have" != "$want" ]; then
    echo "Building $image ..."
    docker build -t "$image" --label "$label.context=$want" "$here"
  fi
}

# Four words and two digits, e.g. maple-frost-cabin-river-47: lowercase and
# easy to type on a phone. 256 words, so one random byte picks a word with no
# bias; with the digits that is 38 bits, for a password that lives one sitting.
words=(
  acorn alder amber anvil arrow aspen badge bagel baker barn basil bay beach
  bee bench berry birch bison blaze bloom board brave bread brick brook brush
  cabin cable camel candy canoe cedar cello chalk charm chess chili cider clam
  clay cliff cloud clove coast cobra cocoa comet coral crane creek crisp crow
  crown cub curry dairy daisy dance delta den denim diner dove dream drift
  drum dune eagle earth elm ember fawn fern ferry field fig finch fjord
  flame flint flute foam forge frost fudge gable gecko gem glade globe goose
  grape grove gull hare hawk hazel heron hill honey horse iris ivory jade
  jelly jolly kayak kelp kite kiwi knoll koala lake lamp larch lark latch
  lemon lilac lime linen llama lodge lotus lunar lynx mango maple marsh melon
  mesa mint mocha mole moon moss moth mound mural nest north oak oasis
  oat ocean olive onion opal orbit otter owl palm panda pansy paper peach
  pear pearl pecan petal piano pilot pine plaid plaza plum polar pond pony
  poppy prism pug quail quill quilt ram raven reef rice ridge river robin
  rook rose rusty rye sable sage salsa sand scout seal shell shore shrub
  silk skate sky slate sled sloth snail snow sofa solar spark spice spoon
  squid star steam stone stork storm sugar sunny swan table taco tango teal
  tent thyme tiger toad toast topaz torch trail tram trout tuba tulip tuna
  twig umber vale vapor vest vine viola wagon wasp water whale wheat wind
  wolf wren yak yam yarn yew zebra zest zinc
)

# Sets $password from the kernel's random source. The value is never printed.
password=""
new_password() {
  local bytes byte i
  [ "${#words[@]}" -eq 256 ] || die "the word list must hold exactly 256 words"
  # shellcheck disable=SC2207
  bytes=($(od -An -N4 -tu1 /dev/urandom))
  [ "${#bytes[@]}" -eq 4 ] || die "could not read /dev/urandom"
  password=""
  for i in 0 1 2 3; do
    password+="${words[${bytes[i]}]}-"
  done
  # Two digits: a byte below 200 maps evenly onto 00-99; others are drawn again.
  byte=255
  while [ "$byte" -ge 200 ]; do
    byte=$(od -An -N1 -tu1 /dev/urandom | tr -dc '0-9')
  done
  password+="$(printf '%02d' $((byte % 100)))"
}

store_password() {
  mkdir -p "$state_dir"
  chmod 700 "$state_dir"
  (umask 077 && printf '%s\n' "$password" >"$password_file")
  chmod 600 "$password_file"
}

# Hands the password to the container on stdin: it never appears in an
# argument list, an environment variable or the image.
set_password() { # $1 = container
  printf 'demo:%s\n' "$password" | docker exec -i "$1" chpasswd
}

# Checks that $1 holds exactly one OpenSSH public key line and nothing else,
# so a private key or a stray file can never be copied into the container.
check_public_key() {
  local lines
  [ -f "$1" ] && [ -r "$1" ] || die "--authorized-key: cannot read $1"
  ! grep -q 'PRIVATE KEY' "$1" || die "--authorized-key: $1 is a private key; pass the .pub file"
  lines="$(grep -c . "$1" || true)"
  [ "$lines" -eq 1 ] || die "--authorized-key: $1 must hold exactly one public key line"
  grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+=*( [^[:cntrl:]]*)?$' "$1" ||
    die "--authorized-key: $1 is not an OpenSSH public key line"
}

# Makes `demo`'s authorized keys exactly the key in $2, or none when $2 is
# empty. The key goes in on stdin, as `demo`, with owner-only permissions.
set_authorized_key() { # $1 = container, $2 = public key file or ""
  if [ -n "$2" ]; then
    docker exec -i -u demo "$1" sh -c 'umask 077 && mkdir -p "$HOME/.ssh" && cat >"$HOME/.ssh/authorized_keys"' <"$2"
  else
    docker exec -u demo "$1" rm -f /home/demo/.ssh/authorized_keys
  fi
}

# True when an SSH server greets us on $1:$2. A bare connect is not enough:
# Docker's port proxy accepts before sshd is up.
banner() (
  exec 3<>"/dev/tcp/$1/$2" || exit 1
  IFS= read -r -t 3 line <&3 || exit 1
  [[ "$line" == SSH-2.0-* ]]
) 2>/dev/null

cmd_start() {
  local bind="" port=2222 name="aplus-demo-host" key="" id image_id tries
  local keep="" others="" stopped="" renamed="" put_back how note key_note
  while [ $# -gt 0 ]; do
    case $1 in
      --bind | --port | --name | --authorized-key)
        [ $# -ge 2 ] || usage
        case $1 in
          --bind) bind=$2 ;;
          --port) port=$2 ;;
          --name) name=$2 ;;
          --authorized-key) key=$2 ;;
        esac
        shift 2
        ;;
      *) usage ;;
    esac
  done

  [ -n "$bind" ] || die "start needs --bind <ip>: the one address of this Mac the phone will reach. Without it the host is not started."
  bind="$(ipv4 "$bind")" || die "--bind takes one IPv4 address of this Mac, such as its Tailscale address"
  [ "$bind" != 0.0.0.0 ] || die "refusing --bind 0.0.0.0: that publishes the host on every interface. Name one address."
  [[ "$port" =~ ^[0-9]{1,5}$ ]] && [ "$((10#$port))" -ge 1 ] && [ "$((10#$port))" -le 65535 ] ||
    die "--port takes a number from 1 to 65535"
  port=$((10#$port))
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "--name takes letters, digits, '_', '.' and '-'"
  [ -z "$key" ] || check_public_key "$key"

  need_docker
  if docker container inspect "$name" >/dev/null 2>&1 &&
    [ "$(docker container inspect -f "{{ index .Config.Labels \"$label\" }}" "$name")" != 1 ]; then
    die "a container named '$name' exists and this script did not make it. Pick another --name."
  fi
  ensure_image
  image_id="$(docker image inspect -f '{{.Id}}' "$image")"

  # A container of ours that already is what was asked for (same name,
  # address, port and image) is kept, and started again if it had stopped:
  # either way it still holds its password and host key. Anything else of
  # ours is replaced.
  for id in $(ours); do
    if [ -z "$keep" ] &&
      [ "$(docker inspect -f '{{.Name}} {{.Image}}' "$id")" = "/$name $image_id" ] &&
      [ "$(published "$id")" = "$bind:$port" ]; then
      keep=$id
    else
      others+=" $id"
    fi
  done

  if [ -n "$keep" ]; then
    if [ "$(docker inspect -f '{{.State.Running}}' "$keep")" = true ]; then
      how="was already running"
    else
      docker start "$keep" >/dev/null ||
        die "could not start the stopped container '$name' again on $bind:$port. Is that address still on this Mac, and the port unused? The container is left as it was."
      how="had stopped and was started again"
    fi
    if [ -s "$password_file" ]; then
      note="It $how: same password, same host key."
    else
      new_password
      set_password "$name" || die "could not set the password in the container; see: serve.sh logs"
      store_password
      note="It $how, but its password file was missing, so it has a NEW password
(the host key is the same). On the phone, enter the new password."
    fi
  else
    # What is being replaced is only stopped and moved out of the way until
    # the new container is up, so that a start that fails can put it back.
    for id in $others; do
      if [ "$(docker inspect -f '{{.State.Running}}' "$id")" = true ]; then
        docker stop -t 2 "$id" >/dev/null # frees its port
        stopped+=" $id"
      fi
      if [ "$(docker inspect -f '{{.Name}}' "$id")" = "/$name" ]; then
        docker rename "$id" "$name.replaced-$$" # frees its name
        renamed=$id
      fi
    done
    new_password
    # Root in the container keeps only what sshd needs to accept a login and
    # become `demo`; nothing in it can gain privileges afterwards.
    if ! {
      docker run -d --name "$name" --hostname dev-server --label "$label=1" \
        -p "$bind:$port:$container_port" \
        --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER \
        --cap-add SETGID --cap-add SETUID --cap-add SYS_CHROOT --cap-add KILL \
        --cap-add AUDIT_WRITE --security-opt no-new-privileges \
        --pids-limit 256 --memory 512m \
        "$image" >/dev/null && set_password "$name"
    }; then
      docker rm -f "$name" >/dev/null 2>&1 || true
      put_back="The previous demo host was put back, with the password and host key it had."
      [ -z "$renamed" ] || docker rename "$renamed" "$name" ||
        put_back="The previous demo host could NOT be put back; see: serve.sh status"
      for id in $stopped; do
        docker start "$id" >/dev/null ||
          put_back="The previous demo host could NOT be put back; see: serve.sh status"
      done
      [ -n "$others" ] || put_back="There was no demo host before, and there is none now."
      die "could not start the container on $bind:$port. Is that address on this Mac, and the port unused? $put_back"
    fi
    store_password
    if [ -n "$others" ]; then
      note="It REPLACED the previous container, so the password and the host key are NEW.
On the phone, enter the new password and accept the changed host key."
    else
      note="It is a new container, with a new password and a new host key."
    fi
  fi
  for id in $others; do docker rm -f "$id" >/dev/null; done
  # A rebuild leaves the previous image untagged; drop those (ours only).
  docker image prune -f --filter "label=$label.context" >/dev/null || true

  set_authorized_key "$name" "$key" ||
    die "could not set the authorized key in the container; see: serve.sh logs"
  if [ -n "$key" ]; then
    key_note="Key login: $key is the one key authorized for demo."
  else
    key_note="Key login: off (no --authorized-key)."
  fi

  tries=0
  until banner "$bind" "$port"; do
    tries=$((tries + 1))
    [ "$tries" -lt 60 ] || die "no SSH banner on $bind:$port after 30 s; see: serve.sh logs"
    sleep 0.5
  done

  cat <<EOF
Demo host is up (container $name).
$note

On the phone, add a server:
  Name      Dev Server
  Host      $bind
  Port      $port
  Username  demo
  Method    Password: the one line in $password_file
$key_note

Each login lands in tmux: window 1 is the agent, window 2 the build log.
When the sitting is over: scripts/demo-host/serve.sh stop
EOF
}

cmd_stop() {
  local id ids rc=0
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    ids="$(ours)"
    [ -n "$ids" ] || echo "no demo host container"
    for id in $ids; do
      docker rm -f "$id" >/dev/null
      echo "removed container $id"
    done
  else
    echo "serve.sh: the Docker daemon is not answering, so no container was removed; run stop again once it is up" >&2
    rc=1
  fi
  if [ -e "$password_file" ]; then
    rm -f "$password_file"
    echo "removed password file $password_file"
  else
    echo "no password file"
  fi
  rmdir "$state_dir" 2>/dev/null || true
  return "$rc"
}

cmd_status() {
  local id ids state address up=1
  need_docker
  ids="$(ours)"
  [ -n "$ids" ] || echo "container  none"
  for id in $ids; do
    state="$(docker inspect -f '{{.Name}} ({{.State.Status}})' "$id")"
    echo "container  ${state#/}"
    [ "$(docker inspect -f '{{.State.Running}}' "$id")" = true ] || continue
    address="$(docker port "$id" "$container_port/tcp" 2>/dev/null || true)"
    echo "published  ${address:-nothing}"
    if [ -n "$address" ] && banner "${address%:*}" "${address##*:}"; then
      echo "ssh        answering"
      up=0
    else
      echo "ssh        not answering"
    fi
  done
  if [ -s "$password_file" ]; then
    echo "password   $password_file"
  else
    echo "password   no file"
  fi
  return "$up"
}

cmd_logs() {
  local id ids
  need_docker
  ids="$(ours)"
  [ -n "$ids" ] || die "no demo host container"
  for id in $ids; do docker logs --tail 200 "$id"; done
}

case ${1:-} in
  start)
    shift
    cmd_start "$@"
    ;;
  stop | status | logs)
    [ $# -eq 1 ] || usage
    "cmd_$1"
    ;;
  *) usage ;;
esac
