#!/usr/bin/env bash
# A ps that cannot run is not read as no watcher running (claude-config#3584).
#
# claude-sync confirms what the process named in the watcher's pid file IS before it refuses a
# second watcher, with `ps -o command=`. A ps that cannot run prints nothing, as it does for a
# process that is something else, so a reading that discarded its failure would start a second
# watch daemon beside a live one. ps cannot answer where it cannot start: on a PATH that does not
# reach it, or inside a sandbox whose profile does not let /bin/ps run. The stand ins here are the
# three ways it has not answered: it exits non zero, it is not on PATH, or it exits 0 and prints
# nothing.
#
# This suite holds:
#   1. A second watcher does not start beside a process it could not read, with each of those three,
#      and says which command failed, that this is not the same as none running, and what to remove
#      once that process is seen to be something else.
#   2. What is settled stays settled: a live watcher is still refused as one, and a record naming
#      a process that has gone, zero, or a running process ps says is something else refuses nothing.
#      A record read again by the claim, because the file was there by then, is judged on that
#      second reading: a live watcher there claimed first, and one that cannot be read is never
#      replaced.
#   3. A process the shell may not signal is asked of ps, and is unread, never absent, when ps
#      cannot say what it is. So is a record that is there and cannot be read.
#   4. A running watcher whose record names a process it cannot read sends nothing, says so, does
#      not step down, and sends again once its own record is back; on a timer wake it does not ask
#      the shared repo first.
#   5. status names "could not be read" as the likely cause of mods lagging, never "installed but
#      not running", which nothing measured.
#   6. The sync lock of a run whose pid the shell may not signal is not broken, from this Mac or a
#      fresh one from elsewhere, and the refusal says so and names the step that frees it; one that
#      has gone, one holding no pid, and one from elsewhere older than the age rule are still
#      broken. A place at the front of its queue held by such a pid is kept (#3601).
#   7. status says when the process table itself could not be read (#3601).
#   8. A restarting watcher that cannot confirm fswatch is its own says it did not signal it (#3601).
#   9. The lesson reservations lock and the hold lock keep a holder this shell may not signal, and
#      their refusals say that whether it is running could not be told (#3601).
#  10. A start refused beside another watcher is counted apart from starts that ran, and past the
#      loop bound it stays up and waits for that watcher to go, then starts by itself (#3601).
#
# The claim on a hook suite rerun had the same fault and is covered where its other cases are,
# tests/test-hook-suite-rerun.sh, and retire's line about a watcher in tests/test-sync-retire.sh.
#
# Everything is a fixture: CLAUDE_HOME and SYNC_REPO are throwaways, fswatch and the send are stand
# ins, and every seam that could reach the Mac's own files is pointed into WORK. No test waits on a
# duration: each wait ends on the condition it is waiting for, with a bound only as a guard against
# a run that never gets there (L290).
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run
# (payload/hooks/lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
. "$HERE/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# The one ceiling a wait on a condition gives up at (claude-config#1620).
. "$HERE/../payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,25p' | sed 's/^/    /'
  fi
  return 0
}
# Every pattern on ONE line of the output, so two halves of different sentences cannot pass it.
line_has(){   # $1 = output  $2.. = fixed strings
  local cur="$1" p
  [ -n "$cur" ] || return 1
  shift
  for p in "$@"; do cur="$(printf '%s\n' "$cur" | grep -F -- "$p")" || return 1; done
  [ -n "$cur" ]
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/sync-ps-cannot-tell.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
LIVE_PIDS=""
trap 'for _p in $LIVE_PIDS; do kill -9 "$_p" 2>/dev/null; done; rm -rf "$WORK"' EXIT

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_CLONE_REGISTRY="$WORK/clone-registry"; : > "$SYNC_CLONE_REGISTRY"
export SYNC_ZSHRC="$WORK/zshrc" SYNC_HOLD_FILE="$WORK/hold" SYNC_RETIRED_FILE="$WORK/retired"
# The process table status reports strays from, so it never reads what this Mac is running.
export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
# This suite starts one copy of claude-sync as the watcher many times in a few minutes, which is what
# a copy that keeps ending as soon as it starts looks like (#1594), and a later start would park.
export SYNC_WATCH_LOOP_MAX=100000
# No timer wake: every wake here is an event the stand in fswatch wrote.
export SYNC_WATCH_POLL=0
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_NO_NOTIFY=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e

# ---- the two ways ps cannot answer ----
# A stand in that exits non zero, as ps does when it is refused.
mkdir -p "$WORK/badps"
printf '#!/bin/sh\necho "ps: operation not permitted" >&2\nexit 1\n' > "$WORK/badps/ps"; chmod +x "$WORK/badps/ps"
BADPS="$WORK/badps:$PATH"
# One that exits 0 and prints nothing, which has not answered either.
mkdir -p "$WORK/silentps"
printf '#!/bin/sh\nexit 0\n' > "$WORK/silentps/ps"; chmod +x "$WORK/silentps/ps"
SILENTPS="$WORK/silentps:$PATH"
# One for a running watcher's loop, whose PATH is fixed at its start: it fails as the first does
# until the flag file is there, and from then on exits 0 and prints nothing.
LOOP_SILENT="$WORK/loop-ps-silent"
mkdir -p "$WORK/loopps"
printf '#!/bin/sh\n[ -e "%s" ] && exit 0\necho "ps: operation not permitted" >&2\nexit 1\n' "$LOOP_SILENT" > "$WORK/loopps/ps"
chmod +x "$WORK/loopps/ps"
LOOPPS="$WORK/loopps:$PATH"
# One whose answer about what a process is changes after its first: the first reading says what
# turn-first holds, and every later one what turn-later holds, or fails when that says fail. Any
# other question goes to the real ps. So two readings of one record can differ, which is the only
# way to see a guard that a second reading also covers.
mkdir -p "$WORK/turnps"
cat > "$WORK/turnps/ps" <<PSEOF
#!/bin/sh
case "\$*" in *command=*) ;; *) exec /bin/ps "\$@" ;; esac
n=\$(cat "$WORK/turn-count" 2>/dev/null || echo 0); n=\$((n + 1)); echo "\$n" > "$WORK/turn-count"
if [ "\$n" -eq 1 ]; then say=\$(cat "$WORK/turn-first"); else say=\$(cat "$WORK/turn-later"); fi
if [ "\$say" = fail ]; then echo "ps: operation not permitted" >&2; exit 1; fi
printf '%s\n' "\$say"
PSEOF
chmod +x "$WORK/turnps/ps"
TURNPS="$WORK/turnps:$PATH"
turn_ps(){ printf '%s\n' "$1" > "$WORK/turn-first"; printf '%s\n' "$2" > "$WORK/turn-later"; rm -f "$WORK/turn-count"; }
# And a PATH that reaches everything this one does except ps: each folder holding a ps is stood in
# for by a folder of links to everything else in it.
no_ps_path(){ # no_ps_path <where to build it> -> the PATH
  local d out="" n=0 IFS=:
  for d in $PATH; do
    [ -n "$d" ] || continue
    if [ -e "$d/ps" ]; then
      n=$((n + 1)); mkdir -p "$1/$n"
      ln -s "$d"/* "$1/$n/" 2>/dev/null || true
      rm -f "$1/$n/ps"
      d="$1/$n"
    fi
    out="${out:+$out:}$d"
  done
  printf '%s' "$out"
}
NOPS="$(no_ps_path "$WORK/nops")"

# A process whose command line really does look like a watcher, and one that is something else. Each
# is the sleep itself, so killing it leaves nothing behind, and its own sleep bounds it besides. Each
# is started by a subshell that ends at once and writes nowhere, with its pid recorded in a file, so
# it is never this script's child (claude-config#2040).
start_watcher_like(){
  ( bash -c 'exec -a "claude-sync watch" sleep 120' </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$WORK/last.pid" ) </dev/null >/dev/null 2>&1
  LAST_PID="$(cat "$WORK/last.pid" 2>/dev/null)"; LIVE_PIDS="$LIVE_PIDS $LAST_PID"
}
start_something_else(){
  ( sleep 120 </dev/null >/dev/null 2>&1 & printf '%s\n' "$!" > "$WORK/last.pid" ) </dev/null >/dev/null 2>&1
  LAST_PID="$(cat "$WORK/last.pid" 2>/dev/null)"; LIVE_PIDS="$LIVE_PIDS $LAST_PID"
}
# Ended, and seen to be gone before the next case reads it as gone.
end_process(){ END_PID="$1"; kill -9 "$END_PID" 2>/dev/null; hang_wait '! kill -0 "$END_PID" 2>/dev/null'; return 0; }

WH="$WORK/home"; mkdir -p "$WH/hooks"; echo '{"hooks":{}}' > "$WH/settings.json"
WR="$WORK/repo"; git init -q -b main "$WR"
git -C "$WR" commit -q --allow-empty -m base
WPID="$WORK/watch.pid"; HITS="$WORK/hits"
printf '#!/usr/bin/env bash\necho one\n' > "$WORK/fswatch-once"; chmod +x "$WORK/fswatch-once"
# A start that goes ahead makes one send, which lands in $HITS, so a refusal is read from what was
# done and not only from what was said.
start_under(){ # start_under <PATH to start under> <the pid the record names> -> what the second watcher said
  printf '%s\n' "$2" > "$WPID"; : > "$HITS"
  PATH="$1" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_FSWATCH="$WORK/fswatch-once" SYNC_WATCH_PID_FILE="$WPID" \
    SYNC_WATCH_SEND="printf 'x\n' >> '$HITS'" bash "$SCRIPT" watch 2>&1 || true
}

# ---- 1. a second watcher does not start beside a process it could not read ----
start_watcher_like; W_PID="$LAST_PID"
# The stand ins' own premise, asserted rather than assumed (L159).
check "(fixture) the stand in ps fails for a process that is running" \
  "! PATH=\"\$BADPS\" ps -o command= -p $W_PID >/dev/null 2>&1"
check "(fixture) the PATH with ps taken out reaches no ps, and still reaches bash and git" \
  "! PATH=\"\$NOPS\" command -v ps >/dev/null 2>&1 && PATH=\"\$NOPS\" command -v bash >/dev/null 2>&1 && PATH=\"\$NOPS\" command -v git >/dev/null 2>&1" "$NOPS"
check "(fixture) the real ps says the stand in watcher is one" \
  "case \"\$(ps -o command= -p $W_PID 2>/dev/null)\" in *claude-sync*watch*) true ;; *) false ;; esac" "$(ps -o command= -p "$W_PID" 2>&1)"
out_a="$(start_under "$BADPS" "$W_PID")"
check "a second watcher whose ps fails does not start beside a process it could not read" \
  "[ ! -s '$HITS' ] && line_has \"\$out_a\" 'could not be read' 'Nothing was started'" "$out_a"
check "and it names the command that failed and how it ended" \
  "line_has \"\$out_a\" 'could not be read' \"ps -o command= -p $W_PID\" 'exited 1'" "$out_a"
check "and says that is not the same as none running, and what to remove once that process is seen to be something else" \
  "line_has \"\$out_a\" 'not the same as none running' \"rm $WPID\"" "$out_a"
check "and it leaves the record naming that process" "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$W_PID' ]" "$(cat "$WPID" 2>&1)"
out_b="$(start_under "$NOPS" "$W_PID")"
check "with no ps on PATH at all it does not start either, and says that is why" \
  "[ ! -s '$HITS' ] && line_has \"\$out_b\" 'could not be read' 'Nothing was started' 'no ps is on'" "$out_b"
check "and a missing ps is told from one that failed" "! line_has \"\$out_b\" 'could not be read' 'without saying what it is'" "$out_b"
check "and that start left the record alone too" "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$W_PID' ]" "$(cat "$WPID" 2>&1)"
check "(fixture) the silent stand in ps exits 0 and prints nothing about a process that is running" \
  "PATH=\"\$SILENTPS\" ps -o command= -p $W_PID >/dev/null 2>&1 && [ -z \"\$(PATH=\"\$SILENTPS\" ps -o command= -p $W_PID 2>&1)\" ]"
out_q="$(start_under "$SILENTPS" "$W_PID")"
check "a second watcher whose ps exits 0 and prints nothing does not start beside that process either" \
  "[ ! -s '$HITS' ] && line_has \"\$out_q\" 'could not be read' 'Nothing was started' \"ps -o command= -p $W_PID printed nothing about it\"" "$out_q"
check "and that start left the record naming it alone" "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$W_PID' ]" "$(cat "$WPID" 2>&1)"

# ---- 2. what is settled stays settled, with ps or without it (L248) ----
out_c="$(start_under "$PATH" "$W_PID")"
check "(control) with ps answering, that same process is the live watcher it is" \
  "[ ! -s '$HITS' ] && line_has \"\$out_c\" 'already running' \"process $W_PID\"" "$out_c"
end_process "$W_PID"
out_d="$(start_under "$BADPS" "$W_PID")"
check "(control) a record left by a watcher that has gone refuses nothing when ps cannot run" \
  "[ -s '$HITS' ] && ! line_has \"\$out_d\" 'Nothing was started'" "$out_d"
out_z="$(start_under "$BADPS" 0)"
check "(control) nor does a record holding zero, which names no process" \
  "[ -s '$HITS' ] && ! line_has \"\$out_z\" 'Nothing was started'" "$out_z"
# A running process that is something else: a pid reused since the watcher that wrote it ended.
start_something_else; O_PID="$LAST_PID"
out_e="$(start_under "$PATH" "$O_PID")"
check "(control) a record naming a running process that ps says is something else refuses nothing" \
  "[ -s '$HITS' ] && ! line_has \"\$out_e\" 'Nothing was started'" "$out_e"
out_f="$(start_under "$BADPS" "$O_PID")"
check "and that same process is not started beside when ps cannot say what it is" \
  "[ ! -s '$HITS' ] && line_has \"\$out_f\" 'could not be read' 'Nothing was started' \"ps -o command= -p $O_PID\"" "$out_f"
end_process "$O_PID"

# The record is read again when the claim finds the file already there, which is what a second
# starter writing it in between looks like. The first reading here settles that the record names
# something else, so the start goes on to claim; what the second reading finds then decides.
start_something_else; R_PID="$LAST_PID"
turn_ps "sleep 120" "claude-sync watch"
out_r="$(start_under "$TURNPS" "$R_PID")"
check "a claim that finds the file already there reads the record a second time" \
  "[ \"\$(cat '$WORK/turn-count' 2>/dev/null)\" = 2 ]" "$out_r"
check "a starter whose claim finds a live watcher recorded since its first look does not start, and says that one claimed first" \
  "[ ! -s '$HITS' ] && line_has \"\$out_r\" \"process $R_PID\" \"claimed $WPID first\" 'Nothing was started'" "$out_r"
check "and leaves that watcher's record alone" "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$R_PID' ]" "$(cat "$WPID" 2>&1)"
turn_ps "sleep 120" fail
out_u="$(start_under "$TURNPS" "$R_PID")"
check "a starter whose claim finds a record it can no longer read does not start beside it" \
  "[ ! -s '$HITS' ] && line_has \"\$out_u\" 'could not be read' 'Nothing was started' \"ps -o command= -p $R_PID\"" "$out_u"
check "and never replaces that record, which may be a live watcher's" "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$R_PID' ]" "$(cat "$WPID" 2>&1)"
end_process "$R_PID"

# ---- 3. a process the shell may not signal ----
# kill -0 exits 1 for a process it may not signal exactly as for one that has gone, and only its
# words tell the two apart. Pid 1 is running on every machine and belongs to another account.
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED a watcher record naming a process this shell may not signal: this account may signal pid 1, so none could be found"
else
  out_g="$(start_under "$BADPS" 1)"
  check "a process the shell may not signal is unread, never absent, when ps cannot say what it is" \
    "[ ! -s '$HITS' ] && line_has \"\$out_g\" 'could not be read' 'kill -0' 'ps -o command= -p 1 '" "$out_g"
  check "without saying it is running, which nothing measured" "! line_has \"\$out_g\" 'could not be read' 'which is running'" "$out_g"
  out_h="$(start_under "$PATH" 1)"
  check "(control) and it is no watcher once ps says what it is" \
    "[ -s '$HITS' ] && ! line_has \"\$out_h\" 'Nothing was started'" "$out_h"
fi

# A record that is there and cannot be read is the same discarded failure one step earlier: it was
# read as holding no pid, and replaced.
start_watcher_like; S_PID="$LAST_PID"
SEALED="$WORK/sealed.pid"; printf '%s\n' "$S_PID" > "$SEALED"; chmod 000 "$SEALED"
if [ -r "$SEALED" ]; then
  echo "SUITE-PART-UNMEASURED a watcher record that cannot be read: this account reads a file with no permissions, so one could not be made"
else
  : > "$HITS"
  out_s="$(CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_FSWATCH="$WORK/fswatch-once" SYNC_WATCH_PID_FILE="$SEALED" \
    SYNC_WATCH_SEND="printf 'x\n' >> '$HITS'" bash "$SCRIPT" watch 2>&1 || true)"
  check "a record that is there and cannot be read is unread, never absent: nothing starts, and the file is named" \
    "[ ! -s '$HITS' ] && line_has \"\$out_s\" 'could not be read' 'Nothing was started' \"$SEALED is there and cannot be read\"" "$out_s"
  chmod 600 "$SEALED"
  check "and it is not replaced" "[ \"\$(head -1 '$SEALED' 2>/dev/null)\" = '$S_PID' ]" "$(cat "$SEALED" 2>&1)"
fi
chmod 600 "$SEALED" 2>/dev/null
end_process "$S_PID"

# ---- 4. a running watcher whose record names a process it cannot read ----
# The loop asks before every send whether another watcher has replaced it. A stand in fswatch
# writes an event each time the test lets it, so each answer is read from one event.
LGO2="$WORK/loop-go2"; LGO3="$WORK/loop-go3"; LGO4="$WORK/loop-go4"; LEND="$WORK/loop-end"; LOUT="$WORK/loop.out"
cat > "$WORK/fswatch-steps" <<FSEOF
#!/usr/bin/env bash
trap '' PIPE
until_file(){ t0=\$SECONDS; while [ ! -e "\$1" ] && [ \$((SECONDS - t0)) -lt ${HANG_S:-300} ]; do sleep 0.1; done; }
echo one
until_file "$LGO2"; echo two
until_file "$LGO3"; echo three
until_file "$LGO4"; echo four
until_file "$LEND"
FSEOF
chmod +x "$WORK/fswatch-steps"
rm -f "$WPID" "$LOOP_SILENT"; : > "$HITS"
check "(fixture) the loop's stand in ps fails until its flag file is there" \
  "! PATH=\"\$LOOPPS\" ps -o command= -p 1 >/dev/null 2>&1"
PATH="$LOOPPS" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_FSWATCH="$WORK/fswatch-steps" SYNC_WATCH_PID_FILE="$WPID" \
  SYNC_WATCH_SEND="printf 'x\n' >> '$HITS'" bash "$SCRIPT" watch > "$LOUT" 2>&1 &
L_ROOT=$!; LIVE_PIDS="$LIVE_PIDS $L_ROOT"
# Nothing is printed between this watcher's start and the wait that reaps it but check's own lines,
# and it is this script's child so that the wait can tell when it has ended (claude-config#2040).
hang_wait '[ -s "$HITS" ]'
check "(fixture) a watcher whose own record names it sends, whatever ps does" \
  "[ \"\$(grep -c . '$HITS')\" = 1 ] && [ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$L_ROOT' ]" "$(cat "$LOUT" 2>&1)"
start_something_else; L_OTHER="$LAST_PID"
printf '%s\n' "$L_OTHER" > "$WPID"
touch "$LGO2"
hang_wait 'grep -qF "could not be read" "$LOUT" 2>/dev/null'
check "a watcher whose record names a process it cannot read sends nothing for that change" \
  "[ \"\$(grep -c . '$HITS')\" = 1 ]" "$(cat "$LOUT" 2>&1)"
check "and says so, with the command that failed and how it ended" \
  "line_has \"\$(cat '$LOUT')\" 'NOT sent' 'could not be read' \"ps -o command= -p $L_OTHER\" 'exited 1'" "$(cat "$LOUT" 2>&1)"
check "and does not step down, which only another live watcher is a reason for: it is still running" \
  "kill -0 $L_ROOT 2>/dev/null" "$(cat "$LOUT" 2>&1)"
printf '%s\n' "$L_ROOT" > "$WPID"
touch "$LGO3"
hang_wait '[ "$(grep -c . "$HITS" 2>/dev/null)" -ge 2 ] 2>/dev/null'
check "and sends again once its own record is back" "[ \"\$(grep -c . '$HITS')\" = 2 ]" "$(cat "$LOUT" 2>&1)"
# The third kind of ps that has not answered: it exits 0 and prints nothing. The wait ends on the
# line or on a send, so a loop that read silence as an answer fails here at once.
touch "$LOOP_SILENT"
printf '%s\n' "$L_OTHER" > "$WPID"
touch "$LGO4"
hang_wait 'grep -qF "printed nothing about it" "$LOUT" 2>/dev/null || [ "$(grep -c . "$HITS" 2>/dev/null)" -ge 3 ] 2>/dev/null'
check "a watcher whose ps exits 0 and prints nothing about the process its record names sends nothing for that change" \
  "[ \"\$(grep -c . '$HITS')\" = 2 ]" "$(cat "$LOUT" 2>&1)"
check "and says so, with the command that printed nothing" \
  "line_has \"\$(cat '$LOUT')\" 'NOT sent' 'could not be read' \"ps -o command= -p $L_OTHER printed nothing about it\"" "$(cat "$LOUT" 2>&1)"
touch "$LEND"
wait "$L_ROOT" 2>/dev/null
end_process "$L_OTHER"

# ---- 4b. a timer wake whose record names a process it cannot read ----
# A wake with nothing changed here first asks the shared repo whether main has moved. With the
# record unread it must not get that far: nothing is sent or received on such a wake, and the
# answer would be acted on. The stand in fswatch writes nothing, so every wake is a timer wake, and
# it points the record at another process as soon as it starts, before the first wake can come.
start_something_else; T_OTHER="$LAST_PID"
TEND="$WORK/timer-end"; TOUT="$WORK/timer.out"
cat > "$WORK/fswatch-quiet" <<FSEOF
#!/usr/bin/env bash
printf '%s\n' "$T_OTHER" > "$WPID"
t0=\$SECONDS; while [ ! -e "$TEND" ] && [ \$((SECONDS - t0)) -lt ${HANG_S:-300} ]; do sleep 0.1; done
FSEOF
chmod +x "$WORK/fswatch-quiet"
rm -f "$WPID" "$WR/.watch-idle"; : > "$HITS"
PATH="$BADPS" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_FSWATCH="$WORK/fswatch-quiet" SYNC_WATCH_PID_FILE="$WPID" \
  SYNC_WATCH_POLL=2 SYNC_WATCH_SEND="printf 'x\n' >> '$HITS'" bash "$SCRIPT" watch > "$TOUT" 2>&1 &
T_ROOT=$!; LIVE_PIDS="$LIVE_PIDS $T_ROOT"
# Ends on the line or on the record the shared repo's answer leaves, so either way it ends at once.
hang_wait 'grep -qF "NOT sent" "$TOUT" 2>/dev/null || [ -e "$WR/.watch-idle" ]'
check "(fixture) the quiet stand in fswatch pointed the record at another process" \
  "[ \"\$(head -1 '$WPID' 2>/dev/null)\" = '$T_OTHER' ]" "$(cat "$TOUT" 2>&1)"
check "a timer wake whose record names a process it cannot read sends nothing and says so" \
  "[ ! -s '$HITS' ] && line_has \"\$(cat '$TOUT')\" 'NOT sent' 'could not be read' \"ps -o command= -p $T_OTHER\"" "$(cat "$TOUT" 2>&1)"
check "and does not first ask the shared repo whether main has moved" "[ ! -e '$WR/.watch-idle' ]" "$(cat "$WR/.watch-idle" 2>&1)"
touch "$TEND"
wait "$T_ROOT" 2>/dev/null
end_process "$T_OTHER"

# ---- 5. status: the likely cause of mods lagging is what was measured ----
# status names an installed watcher that is not running as a likely cause of this Mac's mods lagging
# the shared repo. A watcher it could not read was said to be not running.
MB="$WORK/lag-bare.git"; git init -q --bare -b main "$MB"
MS="$WORK/lag-sender"; git clone -q "$MB" "$MS" 2>/dev/null
lag_commit(){ # lag_commit <how many seconds ago it landed> <message>; commits and pushes what is staged
  local at=$(( $(date +%s) - $1 ))
  GIT_AUTHOR_DATE="@$at" GIT_COMMITTER_DATE="@$at" git -C "$MS" commit -q -m "$2"
  git -C "$MS" push -q origin HEAD:main 2>/dev/null
}
mkdir -p "$MS/payload/mods/kit-mod/.claude-plugin" "$MS/payload/mods/kit-mod/hooks"
printf '{ "name": "kit-mod" }\n' > "$MS/payload/mods/kit-mod/.claude-plugin/plugin.json"
printf 'export const v = 1\n' > "$MS/payload/mods/kit-mod/hooks/branch.ts"
printf '# rules\n' > "$MS/payload/CLAUDE.md"
git -C "$MS" add -A; lag_commit 864000 "mods v1"
MR="$WORK/lag-repo"; git clone -q "$MB" "$MR" 2>/dev/null
MH="$WORK/lag-home"; mkdir -p "$MH"; echo '{"hooks":{}}' > "$MH/settings.json"
MAG="$WORK/lag-agents"; mkdir -p "$MAG"
MPID="$WORK/lag-watch.pid"
lag_run(){ # lag_run <command> [env assignments...] -> its output
  local cmd="$1"; shift
  env CLAUDE_HOME="$MH" SYNC_REPO="$MR" SYNC_LAUNCHAGENTS="$MAG" SYNC_WATCH_PID_FILE="$MPID" "$@" bash "$SCRIPT" "$cmd" 2>&1 || true
}
lag_run pull >/dev/null
printf 'export const v = 2\n' > "$MS/payload/mods/kit-mod/hooks/branch.ts"
git -C "$MS" add -A; lag_commit 172800 "kit-mod v2"
printf '<plist><string>%s</string></plist>\n' "$SCRIPT" > "$MAG/com.claudesync.watch.plist"
printf '<plist><string>%s</string></plist>\n' "$SCRIPT" > "$MAG/com.claudesync.timer.plist"
st_none="$(lag_run status)"
check "(control) with no watcher recorded, status names an installed watcher that is not running as a likely cause" \
  "line_has \"\$st_none\" 'likely cause' 'watcher is installed but not running'" "$st_none"
start_watcher_like; M_PID="$LAST_PID"
printf '%s\n' "$M_PID" > "$MPID"
st_live="$(lag_run status)"
check "(control) with a live watcher and ps answering, the watcher is not named as a cause at all" \
  "line_has \"\$st_live\" 'mods behind the shared repo' 'kit-mod' && ! line_has \"\$st_live\" 'likely cause' 'watcher'" "$st_live"
st_bad="$(lag_run status PATH="$BADPS")"
check "with ps failing, status says whether the watcher is running could not be read, and why" \
  "line_has \"\$st_bad\" 'likely cause' 'could not be read' \"ps -o command= -p $M_PID\" 'exited 1'" "$st_bad"
check "and does not say it is not running, which nothing measured" \
  "! line_has \"\$st_bad\" 'likely cause' 'installed but not running'" "$st_bad"
st_silent="$(lag_run status PATH="$SILENTPS")"
check "with a ps that exits 0 and prints nothing, status says the same, naming the command that printed nothing" \
  "line_has \"\$st_silent\" 'likely cause' 'could not be read' \"ps -o command= -p $M_PID printed nothing about it\" && ! line_has \"\$st_silent\" 'likely cause' 'installed but not running'" "$st_silent"
end_process "$M_PID"

# ---- 6. the sync lock: a run whose pid could not be tested keeps its lock (claude-config#3601) ----
# kill -0 exits 1 for a process this shell may not signal exactly as for one that has gone, so a
# lock broken on that exit code alone lets a second run in beside a run that still holds it. Pid 1
# is running on every machine and belongs to another account.
SL="$WR/.sync-lock"
sync_lock_as(){ # sync_lock_as <pid> <host> -> a lock as a run on that host leaves it
  rm -rf "$SL"; mkdir -p "$SL"
  printf '%s\n' "$1" > "$SL/pid"; printf '%s\n' "$2" > "$SL/host"; printf 'a claude-sync send\n' > "$SL/command"
}
send_once(){ # send_once [env assignments...] -> what a send said; no wait for the lock
  env CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_HOSTNAME=fixturehost SYNC_LOCK_WAIT=0 \
    SYNC_POLL_INTERVAL=0.05 "$@" bash "$SCRIPT" send 2>&1 || true
}
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED a sync lock held by a process this shell may not signal: this account may signal pid 1"
else
  sync_lock_as 1 fixturehost
  out_sl="$(send_once)"
  check "#3601 a sync lock from this Mac whose run may not be signalled is not broken" \
    "[ \"\$(cat '$SL/pid' 2>/dev/null)\" = 1 ]" "$out_sl"
  check "#3601 and the refusal says whether that run is still running could not be told, and why" \
    "line_has \"\$out_sl\" \"$SL is held by process 1\" 'whether that process is still running could not be told' 'kill -0 1 was refused' 'not the same as it having gone'" "$out_sl"
  check "#3601 and it never says another run is running, which nothing measured" \
    "! line_has \"\$out_sl\" 'already running'" "$out_sl"
  # The sync lock from this Mac has no age rule, so the step that frees it is the one a person takes,
  # in the words the hold, reservations and disk-remove refusals use for theirs.
  # The lock is a folder, so the step names the command that removes one.
  check "#3601 and it names the step that frees the lock, which is a folder" \
    "line_has \"\$out_sl\" 'ps -ww -o command= -p 1 ' \"names no claude-sync, remove that folder with  rm -r $SL \" 'an error or nothing' 'leave the lock'" "$out_sl"
  # A pull waits its turn and gives up at its own deadline: the same holder, the same words.
  out_sp="$(env CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_HOSTNAME=fixturehost \
    SYNC_PULL_LOCK_WAIT=0 SYNC_POLL_INTERVAL=0.05 bash "$SCRIPT" pull 2>&1 || true)"
  check "#3601 a pull that waited on that lock says the same, never that it waited for the run to finish" \
    "line_has \"\$out_sp\" \"$SL is held by process 1\" 'could not be told' 'ps -ww -o command= -p 1 ' \"names no claude-sync, remove that folder with  rm -r $SL \" 'an error or nothing' 'leave the lock' && ! line_has \"\$out_sp\" 'to finish, and it still holds'" "$out_sp"
  # From elsewhere the pid means nothing here, and the age rule is what recovers it, unchanged.
  sync_lock_as 1 elsewherehost
  out_se="$(send_once)"
  check "#3601 a fresh lock from another Mac whose pid could not be tested is not broken either" \
    "[ \"\$(cat '$SL/pid' 2>/dev/null)\" = 1 ]" "$out_se"
  check "#3601 and its refusal names that Mac and the age at which this Mac breaks it" \
    "line_has \"\$out_se\" 'taken on elsewherehost' 'older than 3600 seconds' 'SYNC_LOCK_MAX_AGE'" "$out_se"
  # A lock that records no Mac is not known to be this Mac's, and the age rule breaks it (#29).
  sync_lock_as 1 ""
  out_sn="$(send_once)"
  check "#3601 a lock that records no Mac is not said to be this Mac's, and its refusal names the age rule" \
    "line_has \"\$out_sn\" 'records no Mac' 'older than 3600 seconds' 'SYNC_LOCK_MAX_AGE' 'ps -ww -o command= -p 1 ' \"remove that folder with  rm -r $SL \" && ! line_has \"\$out_sn\" 'taken on this Mac'" "$out_sn"
  sync_lock_as 1 elsewherehost; touch -t 202001010000 "$SL/pid"
  out_so="$(send_once SYNC_LOCK_MAX_AGE=60)"
  check "#3601 (recovery) and one older than SYNC_LOCK_MAX_AGE is broken by the age rule, as before" \
    "[ \"\$(cat '$SL/pid' 2>/dev/null)\" != 1 ] && line_has \"\$out_so\" 'broke a stale lock'" "$out_so"
  # The place at the front of the queue for the lock is judged by the same reading: a pull waiting
  # its turn whose pid could not be tested keeps its place, even with the lock itself free.
  rm -rf "$SL"; printf '1\n' > "$SL.next"
  out_sq="$(send_once)"
  check "#3601 a place at the front held by a process that may not be signalled is kept, and the send does not go in front of it" \
    "[ \"\$(cat '$SL.next' 2>/dev/null)\" = 1 ] && [ ! -d '$SL' ] && line_has \"\$out_sq\" '(process 1)' 'holds the place ahead'" "$out_sq"
  rm -f "$SL.next"
fi
# The recovery the safe side keeps: a run that HAS gone is said to be gone, and its lock is broken.
perl -e 'exit 0' & SL_DEAD=$!; wait "$SL_DEAD"
sync_lock_as "$SL_DEAD" fixturehost
out_sd="$(send_once)"
check "#3601 (recovery) a sync lock from this Mac whose run has gone is still broken, and the send goes ahead" \
  "[ \"\$(cat '$SL/pid' 2>/dev/null)\" != '$SL_DEAD' ] && ! line_has \"\$out_sd\" 'still holds'" "$out_sd"
# A pid file holding no number names no run at all, and is broken as it always was, never kept as
# a run whose pid could not be tested.
sync_lock_as notapid fixturehost
out_sg="$(send_once)"
check "#3601 (recovery) a sync lock whose pid file holds no number is still broken, and the send goes ahead" \
  "[ \"\$(cat '$SL/pid' 2>/dev/null)\" != notapid ] && ! line_has \"\$out_sg\" 'still holds'" "$out_sg"
# Without lib/pid-lock.sh no process is tested at all, so a refusal that says kill -0 was refused
# names a test that was never made, about a pid that may have gone. A copy of the script alone has
# no payload beside it, and the fixture home has no lib either.
mkdir -p "$WORK/nolib"; cp "$SCRIPT" "$WORK/nolib/claude-sync"
perl -e 'exit 0' & SL_NL=$!; wait "$SL_NL"
sync_lock_as "$SL_NL" fixturehost
out_nl="$(env CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_HOSTNAME=fixturehost SYNC_LOCK_WAIT=0 \
  SYNC_POLL_INTERVAL=0.05 bash "$WORK/nolib/claude-sync" send 2>&1 || true)"
check "#3601 (fixture) with lib/pid-lock.sh missing, a sync lock naming a pid that has gone is kept" \
  "[ \"\$(cat '$SL/pid' 2>/dev/null)\" = '$SL_NL' ]" "$out_nl"
check "#3601 and the refusal names the missing library, never a kill -0 that was not run" \
  "line_has \"\$out_nl\" \"held by process $SL_NL\" 'lib/pid-lock.sh' 'is missing' && ! line_has \"\$out_nl\" \"kill -0 $SL_NL was refused\"" "$out_nl"
# The step it then gives is the safe one too. The script carries its own copy of that sentence for
# this state, which payload/hooks/test-pid-lock.sh holds to the library's wording.
check "#3601 and the step it gives for that lock is the one safe to follow where ps answers badly" \
  "line_has \"\$out_nl\" \"ps -ww -o command= -p $SL_NL \" \"names no claude-sync, remove that folder with  rm -r $SL \" 'an error or nothing' 'could not look' 'leave the lock'" "$out_nl"
rm -rf "$SL"

# ---- 7. status, when the process table cannot be read (claude-config#3601) ----
# status reads the process table once per family of leftover processes. A ps that could not run
# gives an empty table, and an empty table says nothing of leftover watchers or suites, which reads
# as a quiet Mac, so a read that failed has to be said. Run with no fixture table, so the stand in
# ps is what is asked, and it answers nothing about this Mac.
st_pt="$(env -u SYNC_PS_FIXTURE PATH="$BADPS" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 bash "$SCRIPT" status 2>&1 || true)"
check "#3601 status with a ps that cannot run says the process table could not be read, naming the command" \
  "line_has \"\$st_pt\" 'process table could not be read' 'ps -eo pid=,ppid=,etime=,command=' 'exited 1' 'not the same as'" "$st_pt"
st_pf="$(env SYNC_PS_FIXTURE="$WORK/no-such-table" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 bash "$SCRIPT" status 2>&1 || true)"
check "#3601 and so does a fixture table that cannot be read, naming the file" \
  "line_has \"\$st_pf\" 'process table could not be read' '$WORK/no-such-table'" "$st_pf"
st_pk="$(env CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 bash "$SCRIPT" status 2>&1 || true)"
check "#3601 (control) a table that was read, and is empty, says nothing of the kind" \
  "! line_has \"\$st_pk\" 'process table could not be read'" "$st_pk"

# ---- 8. a restarting watcher that cannot confirm fswatch is its own says so (claude-config#3601) ----
# watch_end_fswatch confirms with `ps -o ppid=` that fswatch is still this watcher's child before it
# signals it, and sends nothing when that read fails. That is the safe side, and it leaves fswatch
# up until its next write, so a restart that could not confirm has to say so. The stand in ps
# fails only for that one question and passes every other to the real ps, so the case reaches the
# restart exactly as #1569's own does (tests/test-claude-sync-holds-and-watcher.sh).
mkdir -p "$WORK/ppidps"
printf '#!/bin/sh\ncase "$*" in *ppid=*) echo "ps: operation not permitted" >&2; exit 1 ;; esac\nexec /bin/ps "$@"\n' > "$WORK/ppidps/ps"
chmod +x "$WORK/ppidps/ps"
RS="$WORK/restart"; mkdir -p "$RS/home/hooks" "$RS/clone"; echo '{"hooks":{}}' > "$RS/home/settings.json"
cp "$SCRIPT" "$RS/clone/claude-sync"; chmod +x "$RS/clone/claude-sync"
# The reading of a process ships beside the script; without it nothing is tested and every process is
# could not tell.
python3 "$HERE/../payload/hooks/lib/install-hook-libs.py" "$HERE/../payload/hooks/lib" "$RS/clone/payload/hooks/lib" pid-lock.sh >/dev/null \
  || check "#3601 (fixture) pid-lock.sh could be installed beside the restart copy" false
# fswatch's stand in: records its pid, moves a newer copy of the tool into place as a pull does,
# reports one change, and lingers as the real one does, bounded by its own sleep.
{
  printf '#!/usr/bin/env bash\n'
  printf 'echo "$$" > "%s"\n' "$RS/fs.pid"
  printf "cp '%s' '%s'; printf '\\\\n# a later version of the tool\\\\n' >> '%s'; mv '%s' '%s'\n" \
    "$RS/clone/claude-sync" "$RS/next" "$RS/next" "$RS/next" "$RS/clone/claude-sync"
  printf 'echo one\nexec sleep 8\n'
} > "$RS/fswatch"; chmod +x "$RS/fswatch"
out_rs="$(env PATH="$WORK/ppidps:$PATH" SYNC_FSWATCH="$RS/fswatch" SYNC_WATCH_SEND="printf 'x\n' >> '$RS/hits'" \
  CLAUDE_HOME="$RS/home" SYNC_REPO="$RS/clone" SYNC_HOSTNAME=rs-mac SYNC_WATCH_PID_FILE="$RS/watch.pid" \
  SYNC_HOLD_FILE="$RS/hold" bash "$RS/clone/claude-sync" watch 2>&1 </dev/null)"
RS_FS="$(cat "$RS/fs.pid" 2>/dev/null)"; [ -n "$RS_FS" ] && LIVE_PIDS="$LIVE_PIDS $RS_FS"
check "(fixture) the watcher took the newer copy and restarted onto it" \
  "line_has \"\$out_rs\" 'claude-sync watch: restarting'" "$out_rs"
check "#3601 a restarting watcher that could not confirm fswatch is its own says so, naming the command" \
  "line_has \"\$out_rs\" 'could not confirm' 'fswatch' \"ps -o ppid= -p $RS_FS\" 'not signalled'" "$out_rs"
check "#3601 and says fswatch is still running only when the shell saw that it is" \
  "line_has \"\$out_rs\" 'could not confirm' 'It is still running'" "$out_rs"
[ -n "$RS_FS" ] && kill "$RS_FS" 2>/dev/null
# The same restart where kill -0 of fswatch is refused too, as under a sandbox that refuses signals:
# then whether fswatch is still running is not known either, and the line must not say it is. The
# stand in kill refuses kill -0 of fswatch's own pid and passes everything else to the real one.
RS2="$WORK/restart2"; mkdir -p "$RS2/home/hooks" "$RS2/clone"; echo '{"hooks":{}}' > "$RS2/home/settings.json"
cp "$SCRIPT" "$RS2/clone/claude-sync"; chmod +x "$RS2/clone/claude-sync"
python3 "$HERE/../payload/hooks/lib/install-hook-libs.py" "$HERE/../payload/hooks/lib" "$RS2/clone/payload/hooks/lib" pid-lock.sh >/dev/null \
  || check "#3601 (fixture) pid-lock.sh could be installed beside the second restart copy" false
sed "s#$RS/#$RS2/#g" "$RS/fswatch" > "$RS2/fswatch"; chmod +x "$RS2/fswatch"
out_rs2="$(
  kill(){ if [ "${1:-}" = -0 ] && [ "${2:-}" = "$(cat "$RS_FS_FILE" 2>/dev/null)" ]; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }
  export -f kill; export RS_FS_FILE="$RS2/fs.pid"
  env PATH="$WORK/ppidps:$PATH" SYNC_FSWATCH="$RS2/fswatch" SYNC_WATCH_SEND="printf 'x\n' >> '$RS2/hits'" \
    CLAUDE_HOME="$RS2/home" SYNC_REPO="$RS2/clone" SYNC_HOSTNAME=rs-mac SYNC_WATCH_PID_FILE="$RS2/watch.pid" \
    SYNC_HOLD_FILE="$RS2/hold" bash "$RS2/clone/claude-sync" watch 2>&1 </dev/null
)"
RS2_FS="$(cat "$RS2/fs.pid" 2>/dev/null)"; [ -n "$RS2_FS" ] && LIVE_PIDS="$LIVE_PIDS $RS2_FS"
check "#3601 with kill -0 of fswatch refused as well, the line says whether it runs could not be told, never that it runs" \
  "line_has \"\$out_rs2\" 'could not confirm' 'could not be told' \"kill -0 $RS2_FS was refused\" && ! line_has \"\$out_rs2\" 'It is still running'" "$out_rs2"
[ -n "$RS2_FS" ] && kill "$RS2_FS" 2>/dev/null

# ---- 9. the two refusals of lib/pid-lock.sh's callers, for a holder that could not be read (claude-config#3601) ----
# take_pid_lock keeps a lock whose holder the shell may not signal and stops at its deadline.
# Nothing saw that holder running, so each caller's refusal says that whether it is running could
# not be told, never that another ask holds the lock or that a run is taking too long. Pid 1 is
# running on every machine and belongs to another account. Each wait is one second, the shortest
# each takes.
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED the reservations and hold refusals for a holder this shell may not signal: this account may signal pid 1"
else
  RVR="$WORK/rv-repo"; RVH="$WORK/rv-home"; RVF="$RVH/state/lesson-reservations.tsv"
  mkdir -p "$RVR/payload" "$RVR/lesson-bands" "$RVH/state"
  echo 501 > "$RVR/lesson-bands/MacWork"
  printf '# rules\n@LESSONS.md\n' > "$RVH/CLAUDE.md"; cp "$RVH/CLAUDE.md" "$RVR/payload/CLAUDE.md"
  printf -- '- **L760. a.** body\n- **L761. b.** body\n' > "$RVH/LESSONS.md"; cp "$RVH/LESSONS.md" "$RVR/payload/LESSONS.md"
  printf '1\n' > "$RVF.lock"
  rv_rc=0; rv_out="$(env SYNC_HOSTNAME=MacWork SYNC_NO_GIT=1 CLAUDE_HOME="$RVH" SYNC_REPO="$RVR" SYNC_LESSON_LOCK_WAIT=1 bash "$SCRIPT" next-lesson 2>&1)" || rv_rc=$?
  check "#3601 a reservations lock whose holder may not be signalled is kept, and no number is minted" \
    "[ \"\$rv_rc\" -ne 0 ] && [ \"\$(cat '$RVF.lock' 2>/dev/null)\" = 1 ] && ! grep -qE '^L[0-9]+\$' <<< \"\$rv_out\"" "$rv_out"
  check "#3601 and the refusal says whether process 1 is running could not be told, not that another ask holds it" \
    "line_has \"\$rv_out\" 'held by process 1' 'could not be told' 'not the same as it having gone' && ! line_has \"\$rv_out\" 'another ask for a lesson number'" "$rv_out"
  # A ps that cannot run shows nothing about a holder that is running, so the step may never take
  # an empty answer for a holder that has gone.
  check "#3601 and its step gives the ps that prints the whole command line, never one whose empty answer reads as gone" \
    "line_has \"\$rv_out\" 'ps -ww -o command= -p 1 ' 'names no claude-sync, remove it with  rm ' 'remove that folder with  rmdir ' 'an error or nothing' 'leave the lock' && ! line_has \"\$rv_out\" 'shows that process has gone'" "$rv_out"
  # A command to copy is followed by a space and words, or ends its line: a full stop or a comma
  # straight after it is copied with it.
  rv_glued='(^| )(rm|rmdir) +[^ ]+[.,]( |$)'
  check "#3601 and what follows the commands that remove the lock is a space and words, never a comma" \
    "line_has \"\$rv_out\" \"rmdir $RVF.lock.break  and then ask again\" && ! grep -qE \"\$rv_glued\" <<< \"\$rv_out\"" "$rv_out"
  # The same lock held by a process seen running is another ask's, and its refusal ends on the
  # commands that remove it.
  printf '%s\n' "$$" > "$RVF.lock"
  rv_rc=0; rv_out="$(env SYNC_HOSTNAME=MacWork SYNC_NO_GIT=1 CLAUDE_HOME="$RVH" SYNC_REPO="$RVR" SYNC_LESSON_LOCK_WAIT=1 bash "$SCRIPT" next-lesson 2>&1)" || rv_rc=$?
  check "#3601 a reservations lock a running process holds is kept as another ask's, and no number is minted" \
    "[ \"\$rv_rc\" -ne 0 ] && [ \"\$(cat '$RVF.lock' 2>/dev/null)\" = $$ ] && line_has \"\$rv_out\" 'another ask for a lesson number' && ! grep -qE '^L[0-9]+\$' <<< \"\$rv_out\"" "$rv_out"
  check "#3601 and its refusal ends on the commands that remove the lock, with no full stop or comma straight after either" \
    "grep -qE \"if this repeats, remove it with  rm $RVF.lock  and, if $RVF.lock.break is there, remove that folder with  rmdir $RVF.lock.break\$\" <<< \"\$rv_out\" && ! grep -qE \"\$rv_glued\" <<< \"\$rv_out\"" "$rv_out"
  printf '1\n' > "$WORK/hold.lock"
  hl_out="$(env CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_HOLD_LOCK_WAIT=1 bash "$SCRIPT" hold 5 a test 2>&1 || true)"
  check "#3601 a hold lock whose holder may not be signalled is kept, and no hold is taken" \
    "[ \"\$(cat '$WORK/hold.lock' 2>/dev/null)\" = 1 ] && line_has \"\$hl_out\" 'no hold was taken'" "$hl_out"
  check "#3601 and the refusal says whether process 1 is running could not be told, not that it ran too long" \
    "line_has \"\$hl_out\" 'held by process 1' 'could not be told' 'not the same as it having gone' && ! line_has \"\$hl_out\" 'for too long'" "$hl_out"
  check "#3601 and its step gives the ps that prints the whole command line, never one whose empty answer reads as gone" \
    "line_has \"\$hl_out\" 'ps -ww -o command= -p 1 ' 'names no claude-sync, remove it with  rm ' 'remove that folder with  rmdir ' 'an error or nothing' 'leave the lock' && ! line_has \"\$hl_out\" 'shows it has gone'" "$hl_out"
  rm -f "$WORK/hold.lock"
fi

# ---- 10. a start refused beside another watcher is counted, and past the bound stays up (claude-config#3601) ----
# The watch agent's KeepAlive is unconditional, so a start refused beside another watcher is started
# again by launchd about every ten seconds for as long as that one stands. A refused start is
# counted by the loop check (#1594) like any other, or nothing bounds it. Each start here is run in the
# background with the end it reaches recorded, so a start that stays up is seen staying up rather
# than hanging the suite. Every start reads one clock far past every start recorded above, so only
# this case's starts are inside the window, and the bound is two.
RF_N=0
# A ps that answers as the real one does and notes each question, so a start that waits is seen
# reading the record again and again rather than only once.
RF_ASKED="$WORK/rf-asked"
mkdir -p "$WORK/countps"
printf '#!/bin/sh\necho asked >> "%s"\nexec /bin/ps "$@"\n' "$RF_ASKED" > "$WORK/countps/ps"; chmod +x "$WORK/countps/ps"
rf_start(){ # rf_start <clock> -> one watcher started in the background: RF_OUT what it said, RF_DONE once it ended, RF_PID
  RF_N=$((RF_N + 1)); RF_OUT="$WORK/rf-$RF_N.out"; RF_DONE="$WORK/rf-$RF_N.done"; : > "$HITS"; : > "$RF_ASKED"
  ( env PATH="$WORK/countps:$PATH" SYNC_WATCH_LOOP_MAX=2 SYNC_WATCH_NOW="$1" SYNC_WATCH_PARK_POLL=0.1 CLAUDE_HOME="$WH" SYNC_REPO="$WR" \
      SYNC_FSWATCH="$WORK/fswatch-once" SYNC_WATCH_PID_FILE="$WPID" SYNC_WATCH_SEND="printf 'x\n' >> '$HITS'" \
      bash "$SCRIPT" watch > "$RF_OUT" 2>&1 < /dev/null &
    p=$!; printf '%s\n' "$p" > "$RF_OUT.pid"; wait "$p"; printf '%s\n' "$?" > "$RF_DONE" ) < /dev/null > /dev/null 2>&1 &
  hang_wait '[ -s "$RF_OUT.pid" ]'
  RF_PID="$(cat "$RF_OUT.pid" 2>/dev/null)"; LIVE_PIDS="$LIVE_PIDS $RF_PID"
  # Ended, or said it is not watching, which a start that stays up says before it waits.
  hang_wait '[ -e "$RF_DONE" ] || grep -qF "NOT watching" "$RF_OUT" 2>/dev/null'
}
RF_T1=$(( $(date +%s) + 100000 ))
start_watcher_like; RF_W="$LAST_PID"; printf '%s\n' "$RF_W" > "$WPID"
rf_start "$RF_T1"
check "#3601 (fixture) a start beside a live watcher is refused, under the bound" \
  "[ -e '$RF_DONE' ] && [ ! -s '$HITS' ] && line_has \"\$(cat '$RF_OUT')\" 'already running' 'Nothing was started'" "$(cat "$RF_OUT" 2>&1)"
rf_start "$RF_T1"
check "#3601 (fixture) and so is a second, the bound being two" \
  "[ -e '$RF_DONE' ] && [ ! -s '$HITS' ] && line_has \"\$(cat '$RF_OUT')\" 'already running' 'Nothing was started'" "$(cat "$RF_OUT" 2>&1)"
rf_start "$RF_T1"
# Several readings after the one that refused it, so a start that gave up waiting has had its chance.
hang_wait '[ -e "$RF_DONE" ] || [ "$(grep -c . "$RF_ASKED" 2>/dev/null)" -ge 6 ] 2>/dev/null'
check "#3601 a third refused start inside the window stays up, so launchd has nothing to start again, and sends nothing" \
  "[ ! -e '$RF_DONE' ] && kill -0 $RF_PID 2>/dev/null && [ ! -s '$HITS' ]" "$(cat "$RF_OUT" 2>&1)"
check "#3601 and says why on one line, naming the watcher beside it, how often it was refused, and that it starts once that one has gone" \
  "line_has \"\$(cat '$RF_OUT')\" 'NOT watching' \"process $RF_W\" 'refused 3 times' 'once no other watcher is running'" "$(cat "$RF_OUT" 2>&1)"
# A command to copy is followed by two spaces and words: with the next sentence one space on, or a
# full stop straight after, the copied command carries more than the command.
check "#3601 and the command that ends the other watcher is followed by a space and words, never by the next sentence" \
  "grep -q -E 'NOT watching.*  kill $RF_W  [a-z]' '$RF_OUT' && ! grep -q -E 'kill $RF_W([.,]| [A-Z])' '$RF_OUT'" "$(cat "$RF_OUT" 2>&1)"
# The mark status reads, seen while the start waits, so the look below that finds it gone once the
# start goes on is a look at a file that was there.
hang_wait '[ -e "$WPID.waiting-$RF_PID" ]'
check "#3601 (fixture) and while it waits, its mark is there for status to read" \
  "[ -f '$WPID.waiting-$RF_PID' ]" "$(ls -la "$WORK" 2>&1)"
# status sees the waiting start as a second watcher root. It reacts to no edit, so it must not be
# described as an earlier watcher that was never stopped. The table names both as roots.
printf '%s 1 01:00 bash %s watch\n%s 1 00:10 bash %s watch\n' "$RF_W" "$SCRIPT" "$RF_PID" "$SCRIPT" > "$WORK/rf-table"
st_rf="$(env SYNC_PS_FIXTURE="$WORK/rf-table" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_WATCH_PID_FILE="$WPID" bash "$SCRIPT" status 2>&1 || true)"
check "#3601 status names the waiting start as one that watches nothing and starts by itself" \
  "line_has \"\$st_rf\" \"pid $RF_PID\" 'waiting beside another watcher' 'watches nothing'" "$st_rf"
check "#3601 and does not call it an earlier watcher that was never stopped, which reacts to no edit" \
  "! line_has \"\$st_rf\" 'never stopped'" "$st_rf"
# The control: a second root that is not a waiting start is still the watcher that was never stopped.
printf '%s 1 01:00 bash %s watch\n%s 1 00:10 bash %s watch\n' "$RF_W" "$SCRIPT" 424242 "$SCRIPT" > "$WORK/rf-table2"
st_rf2="$(env SYNC_PS_FIXTURE="$WORK/rf-table2" CLAUDE_HOME="$WH" SYNC_REPO="$WR" SYNC_NO_GIT=1 SYNC_WATCH_PID_FILE="$WPID" bash "$SCRIPT" status 2>&1 || true)"
check "#3601 (control) a second root that is no waiting start is still said to be one never stopped" \
  "line_has \"\$st_rf2\" 'never stopped' && ! line_has \"\$st_rf2\" 'waiting beside another watcher'" "$st_rf2"
end_process "$RF_W"
hang_wait '[ -e "$RF_DONE" ]'
check "#3601 once that watcher has gone, the waiting start goes on by itself and sends" \
  "[ -e '$RF_DONE' ] && [ -s '$HITS' ] && line_has \"\$(cat '$RF_OUT')\" 'no other watcher is running now'" "$(cat "$RF_OUT" 2>&1)"
check "#3601 and is not taken for a copy that keeps ending as soon as it starts" \
  "! line_has \"\$(cat '$RF_OUT')\" 'NOT watching' 'ended each time'" "$(cat "$RF_OUT" 2>&1)"
check "#3601 and once it goes on, status has no waiting start of it to show" \
  "[ ! -e '$WPID.waiting-$RF_PID' ]" "$(ls -la "$WORK" 2>&1)"
[ -e "$RF_DONE" ] || kill -9 "$RF_PID" 2>/dev/null
# The control: starts that were refused are not starts that ran, so once the other watcher has gone
# the next start is not parked as a loop because of them (L93).
RF_T2=$(( RF_T1 + 100000 ))
start_watcher_like; RF_W="$LAST_PID"; printf '%s\n' "$RF_W" > "$WPID"
rf_start "$RF_T2"; rf_start "$RF_T2"
end_process "$RF_W"
rf_start "$RF_T2"
check "#3601 (control) two refused starts do not make the next start, beside nothing, a loop: it runs and sends" \
  "[ -e '$RF_DONE' ] && [ -s '$HITS' ] && ! line_has \"\$(cat '$RF_OUT')\" 'NOT watching'" "$(cat "$RF_OUT" 2>&1)"
[ -e "$RF_DONE" ] || kill -9 "$RF_PID" 2>/dev/null
rm -f "$WPID"

# ---- where the writes landed (L322): the fixture, and nothing of this Mac's ----
check "the record of each watcher start this suite caused is inside the fixture clone" \
  "[ -s '$WR/.watch-starts' ] && [ ! -e '$HERE/../.watch-starts' ]"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
