#!/usr/bin/env bash
# agent-demo.sh: what the demo host's tmux session shows. It runs INSIDE the
# container (the Dockerfile installs it as /usr/local/bin/agent-demo) as user
# `demo`, never on the Mac. Every line it prints is fixed text: no dates, no
# clock, and nothing read from the machine but the pane size, so two runs at
# one pane width print the same bytes.
#
#   agent-demo session   make the tmux session if it is missing (container start)
#   agent-demo attach    the same, then attach to it (every SSH login)
#   agent-demo agent     window 1: a coding-agent transcript ending in a question
#   agent-demo build     window 2: a long build log drawn to the full pane width
#
# `agent` and `build` stay in the foreground and redraw when the pane changes
# size, so the picture fits however the phone is folded. Neither ends at a
# shell prompt. That is what makes the app call the agent "waiting": a burst
# of output, then quiet, and a last character that is not $ % or #
# (aPlusTerminal/SSH/AgentActivityMonitor.swift).
set -u
export LC_ALL=C.UTF-8

# The agent in window 1 has no name, on purpose. A store shot may not show a
# third-party product, and an invented name is only safe once it has been
# searched: the first one used here turned out to be a published package. So
# the header says "agent" and nothing in the transcript names a tool. The app
# calls such a session "Agent".

# The session lives on its own tmux socket. After connecting, the app looks
# for sessions with a plain `tmux list-sessions`; once it has seen one, it
# types `tmux attach ...` into the terminal after every reconnect. Here each
# login attaches by itself, so that typed line would land in the agent's pane.
# A named socket keeps the session out of the app's lookup.
SOCKET="demo"
SESSION="main"

self="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"

# Colours from the fixed 256-colour table, not the 16 base ones: the app's
# default palette draws base red and blue too dark for a dark background.
R=$'\033[0m'
BOLD=$'\033[1m'
DIM=$'\033[38;5;245m'
RED=$'\033[38;5;203m'
GREEN=$'\033[38;5;114m'
YELLOW=$'\033[38;5;221m'
CYAN=$'\033[38;5;80m'

# 1 while the transcript is being replayed with pauses.
ANIMATE=0

pause() {
  [ "$ANIMATE" = 1 ] && sleep "$1"
  return 0
}

# "rows cols" of the pane, or 24 rows by $COLUMNS (80) when there is no terminal.
pane_size() {
  local size
  size=$(stty size 2>/dev/null) || size=""
  case $size in
    *' '*) printf '%s' "$size" ;;
    *) printf '24 %s' "${COLUMNS:-80}" ;;
  esac
}

# Wipe the pane and its scrollback before a redraw, so a resize never leaves
# two copies to scroll through.
clear_pane() {
  [ -t 1 ] && printf '\033[H\033[2J\033[3J'
  return 0
}

rule() { # a horizontal line $1 columns wide
  local line
  printf -v line '%*s' "$1" ''
  printf '%s%s%s\n' "$DIM" "${line// /─}" "$R"
}

heading() {
  printf '%s●%s %s%s%s\n' "$CYAN" "$R" "$BOLD" "$1" "$R"
}

# Sets $fit to the first of the texts after $1 that is at most $1 columns
# wide. When none is, $fit is the last one cut to that width, ending in "…".
first_fit() {
  local width=$1
  shift
  for fit in "$@"; do
    (( ${#fit} <= width )) && return 0
  done
  (( width > 0 )) || width=1
  fit="${fit:0:width - 1}…"
}

# ---------------------------------------------------------------- window 1

QUESTION='  Apply this change and run the full suite again? (y/n) '

draw_agent() { # $1 = pane columns
  clear_pane
  printf '%sagent%s  %s·  ~/project  ·  fix/cache-expiry%s\n' "$BOLD$CYAN" "$R" "$DIM" "$R"
  rule "$1"
  pause 0.6
  printf '%s>%s the cache tests fail after the reattach change.\n' "$CYAN" "$R"
  printf '  find out why and fix it.\n\n'
  pause 1

  heading 'Reading the code'
  local file
  for file in 'store/cache.go                 212' \
              'store/cache_test.go            148' \
              'internal/session/attach.go      96'; do
    pause 0.3
    printf '  %sread%s   %s lines\n' "$DIM" "$R" "$file"
  done
  printf '\n'
  pause 0.6

  heading 'Running the tests'
  printf '  %s$ make test%s\n' "$DIM" "$R"
  pause 0.8
  printf '  %sok%s     api/server           12 tests    %s0.41s%s\n' "$GREEN" "$R" "$DIM" "$R"
  pause 0.4
  printf '  %sok%s     internal/session      9 tests    %s0.18s%s\n' "$GREEN" "$R" "$DIM" "$R"
  pause 0.4
  printf '  %sFAIL%s   store/cache           7 tests    %s0.22s%s\n' "$RED" "$R" "$DIM" "$R"
  printf '         %sTestGetAfterReattach: want miss, got stale entry%s\n' "$RED" "$R"
  pause 0.4
  printf '  %sok%s     ui/render            15 tests    %s0.63s%s\n' "$GREEN" "$R" "$DIM" "$R"
  printf '  42 passed, %s1 failed%s\n\n' "$RED" "$R"
  pause 1

  heading 'Found it'
  printf '  Get() returns an entry without checking its expiry, so\n'
  printf '  a value cached before the reattach outlives its TTL.\n\n'
  pause 1.2

  heading 'Proposed change  ·  store/cache.go'
  printf '  %s@@ -41,7 +41,11 @@ func (c *Cache) Get(key string)%s\n' "$CYAN" "$R"
  printf '       e, ok := c.entries[key]\n'
  printf '  %s-    return e, ok%s\n' "$RED" "$R"
  printf '  %s+    if !ok || e.expiresAt.Before(c.now()) {%s\n' "$GREEN" "$R"
  printf '  %s+        c.evict(key)%s\n' "$GREEN" "$R"
  printf '  %s+        return Entry{}, false%s\n' "$GREEN" "$R"
  printf '  %s+    }%s\n' "$GREEN" "$R"
  printf '  %s+    return e, true%s\n\n' "$GREEN" "$R"
  pause 0.8

  # The last line is the question, with the cursor left after it and no
  # newline: nothing that reads as a prompt may follow.
  printf '%s●%s %sWaiting for you%s\n' "$YELLOW" "$R" "$BOLD" "$R"
  printf '%s' "$QUESTION"
}

# ---------------------------------------------------------------- window 2

BUILD_DIRS=(core net store auth ui cli proto sched sync index wire text)
BUILD_UNITS=(alloc arena backoff buffer cache channel clock config cursor digest
             dispatch encode event frame handshake journal keyring layout lexer
             logger metrics parser pool queue render resolver retry router
             session snapshot stream timer token)

# A fixed-seed generator: the same step times and statuses on every run and
# every bash version ($RANDOM's sequence changed between releases).
seed=0
rnd=0
next_rnd() {
  seed=$(( (seed * 1103515245 + 12345) & 0x7fffffff ))
  rnd=$(( seed >> 12 ))
}

draw_build() { # $1 = pane columns
  local cols=$1 verbs=() paths=() dir unit i k
  seed=4711

  verbs+=(plan) paths+=(build.manifest)
  for unit in messages rpc schema version; do
    verbs+=(generate) paths+=("gen/$unit.c")
  done
  for dir in "${BUILD_DIRS[@]}"; do
    for unit in "${BUILD_UNITS[@]}"; do
      next_rnd
      (( rnd % 100 < 72 )) || continue
      verbs+=(compile) paths+=("src/$dir/$unit.c")
    done
    verbs+=(archive) paths+=("lib/lib$dir.a")
  done
  for unit in server worker cli migrate bench; do
    verbs+=(link) paths+=("bin/$unit")
  done
  for (( i = 0; i < ${#BUILD_DIRS[@]}; i++ )); do
    for (( k = 0; k < 4; k++ )); do
      verbs+=(test) paths+=("tests/${BUILD_DIRS[i]}/${BUILD_UNITS[(i * 7 + k * 5) % ${#BUILD_UNITS[@]}]}_test")
    done
  done
  for unit in server.tar cli.tar checksums.txt; do
    verbs+=(pack) paths+=("dist/$unit")
  done

  local total=${#verbs[@]} digits ms secs status colour counter name fit fill dots
  local total_ms=0 warnings=0 sources=0 suites=0 cases=0 passed=0 room with_cases=1
  digits=${#total}
  printf -v dots '%*s' "$cols" ''
  dots=${dots// /.}
  # Columns a step's name can have: the pane less the counter, the verb, a
  # leader of at least two dots, and the status and time columns.
  room=$(( cols - digits * 2 - 30 ))
  # A test row also says " (NN cases)", but only when the longest test row
  # has room for it, so the rows of one draw all look alike.
  for (( i = 0; i < total; i++ )); do
    [ "${verbs[i]}" = test ] && (( ${#paths[i]} + 11 > room )) && with_cases=0
  done

  clear_pane
  for (( i = 0; i < total; i++ )); do
    next_rnd
    status=ok colour=$GREEN
    case ${verbs[i]} in
      compile)
        sources=$(( sources + 1 ))
        ms=$(( 40 + rnd % 1900 ))
        if (( (rnd >> 7) % 100 < 36 )); then
          status=cached colour=$DIM ms=$(( rnd % 30 ))
        elif (( (rnd >> 7) % 100 > 97 )); then
          status=warn colour=$YELLOW warnings=$(( warnings + 1 ))
        fi
        ;;
      link) ms=$(( 800 + rnd % 2400 )) ;;
      test)
        ms=$(( 120 + rnd % 2800 ))
        cases=$(( 6 + (rnd >> 5) % 31 ))
        suites=$(( suites + 1 )) passed=$(( passed + cases ))
        ;;
      *) ms=$(( 20 + rnd % 400 )) ;;
    esac
    total_ms=$(( total_ms + ms ))
    printf -v secs '%d.%02ds' $(( ms / 1000 )) $(( ms % 1000 / 10 ))

    # The counter, verb, status and time columns are fixed. The dotted leader
    # takes whatever the name leaves, so every line reaches the right edge;
    # in a pane too narrow for the name, the name is cut instead of wrapping.
    printf -v counter '[%*d/%d]' "$digits" $(( i + 1 )) "$total"
    name=${paths[i]}
    [ "${verbs[i]}" = test ] && (( with_cases )) && name+=" ($cases cases)"
    first_fit "$room" "$name"
    fill=$(( room + 2 - ${#fit} ))
    (( fill < 2 )) && fill=2
    printf '%s%s%s %-8s %s %s%s%s %s%-6s%s %s%6s%s\n' \
      "$DIM" "$counter" "$R" "${verbs[i]}" "$fit" \
      "$DIM" "${dots:0:fill}" "$R" "$colour" "$status" "$R" "$DIM" "$secs" "$R"
    if [ "$status" = warn ]; then
      name="${paths[i]}:$(( 20 + rnd % 380 ))"
      first_fit $(( cols - digits * 2 - 13 )) \
        "unused result of a call in $name" "unused result in $name" "$name"
      printf '%*s%swarning:%s %s\n' $(( digits * 2 + 4 )) '' "$YELLOW" "$R" "$fit"
    fi
  done

  # Wall time for eight jobs, shown as mm:ss.t; never a date or a clock.
  # Each summary line drops fields from the right until it fits the pane.
  local wall=$(( total_ms / 8 ))
  printf -v secs '%02d:%02d.%d' $(( wall / 60000 )) $(( wall / 1000 % 60 )) $(( wall % 1000 / 100 ))
  rule "$cols"
  first_fit $(( cols - 16 )) \
    "$total steps  ·  $warnings warnings  ·  0 errors  ·  $secs with 8 jobs" \
    "$total steps  ·  $warnings warnings  ·  0 errors  ·  $secs" \
    "$total steps  ·  0 errors  ·  $secs" "$total steps  ·  $secs" "$total steps"
  printf ' %s%sBUILD PASSED%s   %s\n' "$BOLD" "$GREEN" "$R" "$fit"
  first_fit $(( cols - 16 )) \
    "$suites suites  ·  $passed cases  ·  0 failed" "$passed cases  ·  0 failed" "0 failed"
  printf ' %sTESTS PASSED%s   %s\n' "$GREEN" "$R" "$fit"
  rule "$cols"
  # One column is left for the cursor, which rests after this line.
  first_fit $(( cols - 2 )) "watching $sources source files for changes" "watching $sources files"
  printf ' %s%s%s' "$DIM" "$fit" "$R"
}

# ------------------------------------------------------- staying on screen

# Draw, then hold the pane: redraw when its size changes. The build window
# ignores the keyboard. The agent window shows printable keys after the
# question, as a reply would look, and plays the transcript again with pauses
# when Return is pressed; control keys and arrows leave no mark.
hold() { # $1 = agent | build
  local drawn="" size key typed=""
  trap '' INT QUIT TSTP # Ctrl-C must not end the script and close the window
  # Keys arrive one at a time and unechoed: only what is printed below shows.
  # -ixon makes Ctrl-S a key like any other; left on, it would hold back
  # everything the window prints until Ctrl-Q.
  stty -echo -icanon -ixon 2>/dev/null
  while :; do
    size=$(pane_size)
    if [ "$size" != "$drawn" ]; then
      ANIMATE=0
      "draw_$1" "${size#* }"
      drawn=$size typed=""
    fi
    IFS= read -r -s -n 1 -t 1 key || continue
    [ "$1" = agent ] || continue
    case $key in
      '') # Return
        ANIMATE=1
        draw_agent "${size#* }"
        typed=""
        while IFS= read -r -s -n 1 -t 0.01 key; do :; done # drop keys pressed meanwhile
        ;;
      $'\177' | $'\b')
        if [ -n "$typed" ]; then
          typed=${typed%?}
          printf '\b \b'
        fi
        ;;
      $'\033') # an arrow or function key: swallow the rest of its sequence
        while IFS= read -r -s -n 1 -t 0.01 key; do :; done
        ;;
      [[:print:]])
        # Stop short of the right edge, so a reply never wraps.
        if ((${#QUESTION} + ${#typed} + 1 < ${size#* })); then
          typed+=$key
          printf '%s' "$key"
        fi
        ;;
    esac
  done
}

show() { # $1 = agent | build
  if [ -t 0 ] && [ -t 1 ]; then
    hold "$1"
  else
    size=$(pane_size)
    "draw_$1" "${size#* }"
    printf '\n'
  fi
}

# ----------------------------------------------------------- tmux session

tm() { tmux -u -L "$SOCKET" "$@"; }

ensure_session() {
  local names
  names=$(tm list-windows -t "=$SESSION" -F '#{window_name}' 2>/dev/null) || names=""
  names=$'\n'"$names"$'\n'
  case $names in
    *$'\nagent\n'*)
      case $names in *$'\nbuild\n'*) return 0 ;; esac
      ;;
  esac
  # Missing, or a window was closed: start over with both.
  tm kill-session -t "=$SESSION" 2>/dev/null
  mkdir -p "$HOME/project"
  tm new-session -d -s "$SESSION" -n agent -x 80 -y 24 -c "$HOME/project" "$self agent" &&
    tm new-window -d -t "=$SESSION:" -n build -c "$HOME/project" "$self build"
}

case ${1:-} in
  agent | build) show "$1" ;;
  session) ensure_session ;;
  attach)
    ensure_session
    exec tmux -u -L "$SOCKET" attach-session -t "=$SESSION"
    ;;
  *)
    echo "usage: $(basename "$0") session|attach|agent|build" >&2
    exit 2
    ;;
esac
