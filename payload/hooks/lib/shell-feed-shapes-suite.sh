#!/usr/bin/env bash
# shell-feed-shapes-suite.sh: what the suites over lib/shell-feed-shapes.py share (claude-config
# #4507): the folders they work in, the payload write gate's fixture, and the reading of the
# engine's last line into the suite's own counts. Sourced by test-shell-feed-shapes*.sh, each of
# which sets DIR (the hooks folder), pass and fail first.
#
# A caller can rely on: sfs_setup makes WORK and leaves a trap that removes it and stops the
# fixture's watcher by its pid; sfs_fixture makes FIX and returns 1, saying why on a
# SUITE-PART-UNMEASURED line, where the watcher could not be started; sfs_run runs one mode of the
# engine, prints what it printed, adds its passed and failed to pass and fail, and leaves its last
# line in SFS_LAST; sfs_number reads one count from that line; sfs_ask_gates asks each gate named
# and adds its checks, making the fixture for the payload write gate and naming that gate as
# unmeasured where the fixture could not be made.
#
# FEED_SHAPES_ANSWERS=<file> has every run add each call's answer to that file, for comparing two
# copies of the hooks.

SFS_ENGINE="$DIR/lib/shell-feed-shapes.py"
SFS_WPID=""
SFS_LAST=""

sfs_setup() {
  WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/shell-feed-shapes.XXXXXXXX")" && pwd -P)"
  trap 'rm -rf "$WORK"; [ -n "$SFS_WPID" ] && kill "$SFS_WPID" 2>/dev/null; true' EXIT
}

# The state the payload write gate refuses in: a development checkout, the clone a watcher runs
# from, and a live process whose command line reads as that watcher.
sfs_fixture() {
  FIX="$WORK/fixture"
  mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
  : > "$FIX/dev/claude-sync"
  : > "$FIX/src/claude-sync"
  : > "$FIX/dev/payload/LESSONS.md"
  : > "$FIX/src/payload/LESSONS.md"
  : > "$FIX/elsewhere/a.txt"
  git init -q "$FIX/dev" 2>/dev/null
  git init -q "$FIX/src" 2>/dev/null
  if [ ! -e "$FIX/dev/.git" ] || [ ! -e "$FIX/src/.git" ]; then
    printf 'SUITE-PART-UNMEASURED #4507: git init left no repository in the fixture checkouts, so the payload write gate was asked nothing\n'
    return 1
  fi
  # Started by a subshell that ends at once, its pid recorded, so it is never this suite's child,
  # and sleeping longer than the suite may run.
  ( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
    printf '%s\n' "$!" > "$FIX/watch.pid" ) </dev/null >/dev/null 2>&1
  SFS_WPID="$(cat "$FIX/watch.pid" 2>/dev/null)"
  local _
  for _ in $(seq 1 200); do
    case "$(ps -o command= -p "$SFS_WPID" 2>/dev/null || true)" in *claude-sync*watch*) return 0 ;; esac
  done
  printf 'SUITE-PART-UNMEASURED #4507: the fixture watcher never showed a claude-sync watch command line, so the payload write gate was asked nothing\n'
  return 1
}

sfs_number() {   # sfs_number <name>: that count from the engine's last line, or nothing
  # The engine writes each count once, so one line comes back.
  printf '%s\n' "$SFS_LAST" | tr ' ' '\n' | sed -n "s/^$1=\\([0-9][0-9]*\\)\$/\\1/p"
}

sfs_run() {   # sfs_run <label> <the engine's arguments...>
  local label="$1" out rc p f
  shift
  out="$(python3 -B "$SFS_ENGINE" "$@" ${FEED_SHAPES_ANSWERS:+--answers "$FEED_SHAPES_ANSWERS"} 2>&1)"; rc=$?
  printf '%s\n' "$out" | grep -v '^FEED-SHAPES ' || true
  SFS_LAST="$(printf '%s\n' "$out" | grep '^FEED-SHAPES ' | tail -1)"
  p="$(sfs_number passed)"; f="$(sfs_number failed)"
  if [ -z "$SFS_LAST" ] || [ -z "$p" ] || [ -z "$f" ]; then
    fail=$((fail + 1))
    echo "FAIL: $label: the engine ended (exit $rc) without its line of counts, so nothing it asked can be trusted"
    return 1
  fi
  pass=$((pass + p)); fail=$((fail + f))
  # The exit code and the counts must tell one story (L184).
  if { [ "$rc" -eq 0 ] && [ "$f" -ne 0 ]; } || { [ "$rc" -ne 0 ] && [ "$f" -eq 0 ]; }; then
    fail=$((fail + 1))
    echo "FAIL: $label: the engine exited $rc while counting $f failure(s)"
  fi
  echo "$label: $SFS_LAST"
}

# Asks each gate named about the calls of its cover, or about every call with FEED_SHAPES_ALL=1
# (the measurement, which takes minutes), and checks that the run asked something and left no
# call unread. The Slack drafts gate's guarded command is held by its suite as text and reaches
# the engine in the file <WORK>/slack-command where that suite wrote one: it is only ever given to
# that gate's hook as the words of a call, and no shell is handed it.
sfs_ask_gates() {   # sfs_ask_gates <gate>...
  local gate every="" ran unread hooks
  local -a slack=()
  [ "${FEED_SHAPES_ALL:-}" = 1 ] && every="--all"
  [ -f "$WORK/slack-command" ] && slack=(--slack "$WORK/slack-command")
  for gate in "$@"; do
    if [ "$gate" = payload-write ] && [ -z "$SFS_WPID" ]; then
      sfs_fixture || continue
    fi
    echo "$gate: each call a real shell runs its guarded command of is refused or asked about"
    # shellcheck disable=SC2086
    if sfs_run "$gate" gates --hooks "$DIR" --work "$WORK/$gate" --fix "$WORK/fixture" ${slack[@]+"${slack[@]}"} --gates "$gate" $every; then
      ran="$(sfs_number ran)"; unread="$(sfs_number unread)"; hooks="$(sfs_number hook_runs)"
      # A run that started the hook for no call asked the gate nothing (L98): three controls and
      # each call a shell ran start it.
      if [ "${ran:-0}" -gt 0 ] && [ "${hooks:-0}" -ge "$(( ${ran:-0} + 3 ))" ]; then check "$gate: the hook was started for every call a shell ran" ok
      else check "$gate: the hook was started for every call a shell ran" "a shell ran ${ran:-0} call(s) and the hook was started ${hooks:-0} time(s)"; fi
      if [ "${unread:-x}" = 0 ]; then check "$gate: no call ran its guarded command past the gate" ok
      else check "$gate: no call ran its guarded command past the gate" "unread: ${unread:-not counted}"; fi
    fi
  done
}
