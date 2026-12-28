#!/usr/bin/env bash
# Tests for lib/merge-ahead-call.sh (claude-config#4770): how merge-when-ready.sh runs the merge
# line's script under a bound, what counts as a fault, the breaker three faults running write and how
# it ends, and the record of each read of a repository's switch. Every function is handed its time,
# so no case reads a clock, and the script it runs is a stand in written by each case. The helper's
# own use of these is tested in test-merge-when-ready-switch.sh, sections 34 and 35.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" && . "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so its gates would have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:2000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

unset GH_TOKEN GITHUB_TOKEN
export MWR_LINE_DIR="$WORKDIR/line"
. "$DIR/lib/merge-ahead-call.sh" || { echo "FAIL: lib/merge-ahead-call.sh did not load"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

R=acme/widget
D="$MWR_LINE_DIR/acme/widget"
SCRIPT="$WORKDIR/script.sh"
T=1000000
DAY=86400
# The bound is on the real clock, so it is set past anything a loaded machine takes to start a
# script, and only the case about the bound sets its own.
reset(){ rm -rf "$MWR_LINE_DIR"; mah_init "$R" "$SCRIPT" 600; }
script(){ printf '#!/usr/bin/env bash\n%s\n' "$1" > "$SCRIPT"; }
there(){ [ -e "$1" ] && echo yes || echo no; }

# =================================================================================================
# 1. Where its state is kept.
# =================================================================================================
reset
check_eq "#4770 a repository's state is kept under the line's folder, by owner and name" "$MWR_LINE_DIR/acme/widget" "$MAH_DIR"
check_eq "#4770 with no override the line's folder is ~/.claude/state/merge-line" "$WORKDIR/home/.claude/state/merge-line/acme/widget" \
  "$(unset MWR_LINE_DIR; HOME="$WORKDIR/home"; mah_init "$R" "$SCRIPT" 600; printf '%s' "$MAH_DIR")"
check_eq "#4770 a name that is not owner/name is refused, so no state is kept outside the folder" "1 1 1 1" \
  "$(for odd in '../x' 'a/..' 'a/b/c' 'nonsense'; do mah_init "$odd" "$SCRIPT" 600; printf '%s ' "$?"; done | sed 's/ $//')"
reset

# =================================================================================================
# 2. A run that answers: the one line on standard output, less the subcommand's name, with what the
#    script says for a person kept out of it, the line's folder handed down, and a token only when
#    one was passed, in the environment and never among the arguments.
# =================================================================================================
script 'echo "about to answer" >&2; printf "%s: token=%s dir=%s args=%s\n" "$1" "${GH_TOKEN:-none}" "$MWR_LINE_DIR" "$*"'
mah_run "$T" "" enabled --repo "$R"; rc=$?
check_eq "#4770 an answer is returned without the subcommand's name, and is no fault" "0|token=none dir=$MWR_LINE_DIR args=enabled --repo $R|no" "$rc|$MAH_ANS|$(there "$D/faults.enabled")"
mah_run "$T" "token-for-writer" enabled --repo "$R"; rc=$?
check_eq "#4770 a token passed reaches the script in its environment, never among its arguments" "0|token=token-for-writer dir=$MWR_LINE_DIR args=enabled --repo $R" "$rc|$MAH_ANS"
mah_run "$T" "" enabled --repo "$R"
check_eq "#4770 and is not left in the environment for the next run" "token=none" "${MAH_ANS%% *}"

# =================================================================================================
# 3. A fault: the script missing, a non zero exit, anything but its one answer line, or no answer
#    inside the bound. Each is counted, with a reason on one line.
# =================================================================================================
reset; rm -f "$SCRIPT"
mah_run "$T" "" enabled; rc=$?
check_eq "#4770 a missing script is a fault, counted" "1|$SCRIPT is missing|1|" "$rc|$MAH_FAULT|$MAH_COUNT|$MAH_ANS"
reset; script 'echo "boom: line one" >&2; echo "line two" >&2; exit 7'
mah_run "$T" "" enabled; rc=$?
check_eq "#4770 a non zero exit is a fault, with what the script said for a person on one line" "1|enabled exited 7: boom: line one line two" "$rc|$MAH_FAULT"
check_eq "#4770 the fault is kept as one line, with its time" "$T enabled exited 7: boom: line one line two" "$(cat "$D/faults.enabled" 2>/dev/null)"
reset; script 'echo "enabled: on"; exit 3'
mah_run "$T" "" enabled; rc=$?
check_eq "#4770 an answer line beside a non zero exit is still a fault" "1|" "$rc|$MAH_ANS"
for said in 'echo hello' 'echo "enabled: on"; echo "enabled: on"' 'echo "sweep: clean"' 'echo "enabled: "' 'echo "enabled:on"' ':'; do
  reset; script "$said"
  mah_run "$T" "" enabled; rc=$?
  check_eq "#4770 output that is not the one answer line ($said) is a fault" "1||1" "$rc|$MAH_ANS|$MAH_COUNT"
  check "#4770 output that is not the one answer line ($said) says so" "not its one answer line" "$MAH_FAULT"
done
# Never answering: it reads a pipe nothing writes to, and is stopped at a bound of one second.
reset; mah_init "$R" "$SCRIPT" 1
fifo_gate_make "$WORKDIR/never-written"
script "read -r _ < '$WORKDIR/never-written'"
mah_run "$T" "" enabled; rc=$?
check_eq "#4770 a script that does not answer inside the bound is stopped, and that is a fault" "1|enabled did not answer within 1s and was stopped" "$rc|$MAH_FAULT"
mah_fault "$T" enabled "the caller could not read it"
check_eq "#4770 a fault the caller names is counted with the script's own" "the caller could not read it|2" "$MAH_FAULT|$MAH_COUNT"

# =================================================================================================
# 4. Three faults running of one subcommand write the breaker, once, and an answer the caller read
#    ends that subcommand's run of them.
# =================================================================================================
reset; script 'exit 7'
mah_run "$T" "" enabled; first="$MAH_COUNT|$MAH_TRIPPED"
mah_run "$((T + 10))" "" enabled; second="$MAH_COUNT|$MAH_TRIPPED|$(there "$D/breaker")"
check_eq "#4770 one fault and then two write no breaker" "1| 2||no" "$first $second"
mah_run "$((T + 20))" "" enabled; rc=$?
check_eq "#4770 the third fault running writes the breaker, good for 24 hours from that fault" "1|3|1|$((T + 20 + DAY))|enabled exited 7" "$rc|$MAH_COUNT|$MAH_TRIPPED|$MAH_UNTIL|$MAH_WHY"
check_eq "#4770 the breaker says when it ends, when it was written and why" "until $((T + 20 + DAY))|since $((T + 20))|why enabled exited 7" "$(paste -sd '|' "$D/breaker" 2>/dev/null)"
check_eq "#4770 and the run of faults is over" "no" "$(there "$D/faults.enabled")"
# Two more runs faulting while it stands (as runs already past their own look at it can): neither
# writes it again or moves its end.
mah_run "$((T + 30))" "" enabled; mah_run "$((T + 40))" "" enabled; mah_run "$((T + 50))" "" enabled
check_eq "#4770 a breaker that stands is not written again by a later third fault" "|until $((T + 20 + DAY))" "$MAH_TRIPPED|$(grep '^until ' "$D/breaker")"
check_eq "#4770 and the faults that reached the count under it are cleared, so its end starts a new count" "no" "$(there "$D/faults.enabled")"
mah_run "$((T + 60))" "" sweep; mah_run "$((T + 70))" "" enabled; mah_run "$((T + 80))" "" enabled; mah_run "$((T + 90))" "" enabled
check_eq "#4770 with every subcommand's count under it, another's included" "no" "$(there "$D/faults.sweep")"
reset; script 'exit 7'
mah_run "$T" "" enabled; mah_run "$T" "" enabled
mah_ok enabled
check_eq "#4770 an answer the caller read ends the run of faults" "no" "$(there "$D/faults.enabled")"
mah_run "$T" "" enabled
check_eq "#4770 so the next fault is the first again" "1|" "$MAH_COUNT|$MAH_TRIPPED"
# Each subcommand's faults are counted by themselves. One that faults on every run reaches the
# breaker though another answers in each of those runs, and an answer ends only its own run of faults.
reset; script '[ "$1" = sweep ] && exit 3; echo "$1: fine"'
trail=""
for n in 1 2 3 4 5 6 7 8 9 10; do
  if mah_breaker "$((T + n))"; then trail="$trail off"; continue; fi
  mah_run "$((T + n))" "" enabled && mah_ok enabled
  mah_run "$((T + n))" "" sweep && mah_ok sweep
  trail="$trail $MAH_COUNT$MAH_TRIPPED"
done
check_eq "#4770 a subcommand that faults on every run reaches the breaker, though another answers in each run" " 1 2 31 off off off off off off off" "$trail"
check_eq "#4770 and the breaker names the subcommand that faulted" "why sweep exited 3" "$(grep '^why ' "$D/breaker" 2>/dev/null)"
# A breaker covers every subcommand, so the faults another one had counted when it was written are
# cleared with it: once it ends, each count starts again from none.
reset; script 'exit 3'
mah_run "$T" "" record-merge; mah_run "$T" "" sweep; mah_run "$T" "" sweep; mah_run "$T" "" sweep
check_eq "#4770 writing the breaker clears every subcommand's count, not only the one that wrote it" "1|no|no" \
  "$MAH_TRIPPED|$(there "$D/faults.record-merge")|$(there "$D/faults.sweep")"
reset; script '[ "$1" = sweep ] && exit 3; echo "$1: fine"'
mah_run "$T" "" sweep; mah_run "$T" "" sweep
mah_run "$T" "" enabled && mah_ok enabled
mah_run "$T" "" sweep
check_eq "#4770 an answer from one subcommand does not end another's run of faults" "3|1" "$MAH_COUNT|$MAH_TRIPPED"
# A fault that cannot be recorded is still a fault, with no count.
reset; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/acme"
mah_fault "$T" enabled "x"
check_eq "#4770 a fault that cannot be recorded has no count and writes no breaker" "x||" "$MAH_FAULT|$MAH_COUNT|$MAH_TRIPPED"

# =================================================================================================
# 5. The breaker read: standing until its end, removed at it, and one that cannot be believed is
#    written again to end 24 hours from now (a setting, not measured), never read as none and never left to stand for ever.
# =================================================================================================
reset
mah_breaker "$T"; rc=$?
check_eq "#4770 no breaker" "1|none" "$rc|$MAH_BREAKER"
mkdir -p "$D"; printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$((T + 100))" "$T" > "$D/breaker"
mah_breaker "$((T + 99))"; rc=$?
check_eq "#4770 a breaker a second from its end stands" "0|standing|$((T + 100))|enabled exited 7" "$rc|$MAH_BREAKER|$MAH_UNTIL|$MAH_WHY"
mah_breaker "$((T + 100))"; rc=$?
check_eq "#4770 a breaker at its end is over and is removed" "1|ended|$((T + 100))|no" "$rc|$MAH_BREAKER|$MAH_UNTIL|$(there "$D/breaker")"
for broken in 'garbage' 'until soon' 'until -5' 'until 99999999999999999999999' "until $((T + DAY + 1))" ''; do
  reset; mkdir -p "$D"; printf '%s\n' "$broken" > "$D/breaker"
  mah_breaker "$T"; rc=$?
  check_eq "#4770 a breaker that cannot be believed ($broken) stands, written again to end 24 hours from now" "0|rewritten|$((T + DAY))|until $((T + DAY))" "$rc|$MAH_BREAKER|$MAH_UNTIL|$(grep '^until ' "$D/breaker" 2>/dev/null)"
done
reset; mkdir -p "$D"; printf 'until %s\n' "$((T + DAY))" > "$D/breaker"
mah_breaker "$T"; rc=$?
check_eq "#4770 a breaker ending exactly 24 hours from now is believed" "0|standing" "$rc|$MAH_BREAKER"
# The look alone (claude-config#4839), which mah_breaker acts on and claude-sync status says: what a
# breaker file holds at a time, with nothing written, removed or made up.
as_is(){ if [ -d "$1" ]; then echo folder; else cat "$1" 2>/dev/null; fi; }
reset
mah_breaker_look "$D/breaker" "$T"
check_eq "#4839 a look at no breaker file is none, and makes none" "none|||no" "$MAH_BREAKER_LOOK|$MAH_UNTIL|$MAH_WHY|$(there "$D/breaker")"
mkdir -p "$D"; printf 'until %s\nsince %s\nwhy enabled exited 7\n' "$((T + 100))" "$T" > "$D/breaker"
mah_breaker_look "$D/breaker" "$((T + 99))"
check_eq "#4839 a look at a breaker a second from its end is standing, with its end and its reason" "standing|$((T + 100))|enabled exited 7" "$MAH_BREAKER_LOOK|$MAH_UNTIL|$MAH_WHY"
mah_breaker_look "$D/breaker" "$((T + 100))"
check_eq "#4839 a look at a breaker at its end is ended, and leaves the file there" "ended|$((T + 100))|until $((T + 100))" "$MAH_BREAKER_LOOK|$MAH_UNTIL|$(grep '^until ' "$D/breaker" 2>/dev/null)"
for broken in 'garbage' 'until soon' 'until -5' "until $((T + DAY + 1))" ''; do
  reset; mkdir -p "$D"; printf '%s\n' "$broken" > "$D/breaker"
  mah_breaker_look "$D/breaker" "$T"
  check_eq "#4839 a look at a breaker that cannot be believed ($broken) is unread, with no end made up and the file as it was" "unread||$broken" "$MAH_BREAKER_LOOK|$MAH_UNTIL|$(as_is "$D/breaker")"
done
reset; mkdir -p "$D/breaker"
mah_breaker_look "$D/breaker" "$T"
check_eq "#4839 a look at a breaker that is no file is unread" "unread||folder" "$MAH_BREAKER_LOOK|$MAH_UNTIL|$(as_is "$D/breaker")"
# Why a breaker stands, as the one sentence the helper and claude-sync status both say: the reason
# as the file's own, with no count and no history the file does not hold.
if declare -F mah_why_said >/dev/null; then
  reset; mkdir -p "$D"; printf 'until %s\nsince %s\nwhy enabled exited 7: boom.\n' "$((T + 100))" "$T" > "$D/breaker"
  mah_breaker_look "$D/breaker" "$T"
  check_eq "#4839 the reason a breaker's file records is said as the file's, with one full stop" "Its breaker file records this reason: enabled exited 7: boom." "$(mah_why_said)"
  printf 'until %s\n' "$((T + 100))" > "$D/breaker"
  mah_breaker_look "$D/breaker" "$T"
  check_eq "#4839 a breaker whose file holds no reason is said as recording none" "Its breaker file records no reason." "$(mah_why_said)"
else
  check_eq "#4839 lib/merge-ahead-call.sh has mah_why_said, the one sentence for why a breaker stands" "yes" "no"
fi
cat > "$WORKDIR/look.sh" <<'LOOK'
. "$1" || exit 99
MWR_LINE_DIR="$2" mah_init acme/widget "" "" || exit 98
mah_breaker_look "$MAH_DIR/breaker" "$3"
printf '%s|%s|%s|%s|%s\n' "$MAH_BREAKER_LOOK" "$MAH_UNTIL" "$MAH_BREAKER_SECONDS" "$(mah_why_said)" "$(declare -F mah_run take_pid_lock bounded_run)"
LOOK
reset; mkdir -p "$D"; printf 'until %s\nwhy boom\n' "$((T + 100))" > "$D/breaker"
check_eq "#5757 lib/merge-line-breaker.sh reads a breaker by itself, with none of what runs the line's script" \
  "standing|$((T + 100))|$DAY|Its breaker file records this reason: boom.|" "$(bash "$WORKDIR/look.sh" "$DIR/lib/merge-line-breaker.sh" "$MWR_LINE_DIR" "$T" 2>&1)"
mkdir -p "$WORKDIR/alone"
installed="$(python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORKDIR/alone" merge-ahead-call.sh 2>&1)"; irc=$?
check_eq "#5757 the helper installs with what it sources: ${installed:0:300}" "0" "$irc"
rm "$WORKDIR/alone/merge-line-breaker.sh"
check_eq "#5757 the helper refuses to load without it, so a run says the line cannot be run" "99" "$(bash "$WORKDIR/look.sh" "$WORKDIR/alone/merge-ahead-call.sh" "$MWR_LINE_DIR" "$T" >/dev/null 2>&1; echo $?)"

# =================================================================================================
# 6. The record of the switch's reads: a clean answer is kept as the last clean one, a 404 and a
#    clean answer end a run of failed reads, and three failed reads running of a switch that was on
#    are flagged once for each such run of them.
# =================================================================================================
reset
mah_switch_read "$T" on clean
check_eq "#4770 a clean read is recorded with its answer" "last-clean on|failed 0|last-read clean $T|on|" "$(paste -sd '|' "$D/switch" 2>/dev/null)|$MAH_LAST_CLEAN|$MAH_SWITCH_LOST"
mah_switch_read "$T" off failed; a="$MAH_SWITCH_LOST"
mah_switch_read "$T" off failed; b="$MAH_SWITCH_LOST"
mah_switch_read "$T" off failed; c="$MAH_SWITCH_LOST|$MAH_LAST_CLEAN"
mah_switch_read "$T" off failed; d="$MAH_SWITCH_LOST"
check_eq "#4770 the third failed read running of a switch that was on is flagged, and only the third" "||3|on|" "$a|$b|$c|$d"
check_eq "#4770 failed reads go on being counted" "failed 4" "$(grep '^failed ' "$D/switch")"
mah_switch_read "$T" off absent
check_eq "#4770 a 404 ends the run of failed reads and leaves the last clean answer" "last-clean on|failed 0" "$(grep '^last-clean ' "$D/switch")|$(grep '^failed ' "$D/switch")"
mah_switch_read "$T" off failed; mah_switch_read "$T" off failed; mah_switch_read "$T" off failed
check_eq "#4770 a new run of three failed reads is flagged again" "3" "$MAH_SWITCH_LOST"
mah_switch_read "$T" off clean
mah_switch_read "$T" off failed; mah_switch_read "$T" off failed; mah_switch_read "$T" off failed
check_eq "#4770 failed reads of a switch last read as off are counted and not flagged" "failed 3||off" "$(grep '^failed ' "$D/switch")|$MAH_SWITCH_LOST|$MAH_LAST_CLEAN"
reset
mah_switch_read "$T" off failed; mah_switch_read "$T" off failed; mah_switch_read "$T" off failed
check_eq "#4770 failed reads in a repository never read cleanly are counted and not flagged" "failed 3||" "$(grep '^failed ' "$D/switch")|$MAH_SWITCH_LOST|$MAH_LAST_CLEAN"
reset
mah_switch_read "$T" off none
check_eq "#4770 a run that read nothing (the OFF file) records nothing" "no" "$(there "$D/switch")"
reset; mkdir -p "$D"; printf 'last-clean maybe\nfailed many\n' > "$D/switch"
mah_switch_read "$T" off failed
check_eq "#4770 a record that cannot be read counts from nothing, never from what it held" "last-clean |failed 1" "$(grep '^last-clean' "$D/switch")|$(grep '^failed ' "$D/switch")"
reset; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/acme"
mah_switch_read "$T" on clean
check_eq "#4770 a record that cannot be written is said to its caller" "1" "$MAH_SWITCH_UNKEPT"

# =================================================================================================
# 7. Several helpers at once in one repository, each a process of its own as the helper is: each
#    reads what its own run of the script said, and no read of the switch is lost.
# =================================================================================================
# Two runs whose scripts fault at once. Each script speaks, holds its own gate, says it has arrived
# and waits there (lib/fifo-gate.sh, claude-config#5000), so both have spoken before either is let
# go, and a gate nobody opens fails at the hang ceiling, naming its step, into gate.<tag>.err.
reset; pids=""; rm -f "$WORKDIR"/gate.*
script 'echo "said by $TAG" >&2; { . "$FG_LIB/hang-wait.sh" && . "$FG_LIB/fifo-gate.sh" && fifo_gate_hold 4 "$GATE" "run $TAG holding its gate" && fifo_gate_say "$HERE" "run $TAG arriving" "here $TAG" && fifo_gate_wait 4 "run $TAG waiting to be let go"; } 2>> "$GATE.err"; exit 7'
fifo_gate_make "$WORKDIR/gate-here"
fifo_gate_hold 3 "$WORKDIR/gate-here" "#4770 two runs at once: holding the arrivals"
for tag in one two; do
  fifo_gate_make "$WORKDIR/gate.$tag"
  FG_LIB="$DIR/lib" HERE="$WORKDIR/gate-here" TAG="$tag" GATE="$WORKDIR/gate.$tag" bash -c '. "$1"; mah_init "$2" "$3" 600; mah_run "$4" "" enabled; printf "%s" "$MAH_FAULT" > "$5"' \
    _ "$DIR/lib/merge-ahead-call.sh" "$R" "$SCRIPT" "$T" "$WORKDIR/said.$tag" &
  pids="$pids $!"
done
for _ in one two; do
  fifo_gate_wait 3 "#4770 two runs at once: waiting for both scripts to speak" || { bad "#4770 two runs at once: not every script reached its gate"; break; }
done
for tag in one two; do fifo_gate_say "$WORKDIR/gate.$tag" "#4770 two runs at once: letting $tag go"; done
fifo_gate_drop 3
for p in $pids; do
  fifo_gate_reap "$p" "#4770 two runs at once: waiting for each run to end"
  [ $? != 124 ] || bad "#4770 two runs at once: run process $p never ended"
done
gate_said="$(cat "$WORKDIR"/gate.*.err 2>/dev/null)"
[ -z "$gate_said" ] || bad "#4770 two runs at once: a script's gate failed: $gate_said"
check_eq "#4770 two runs faulting at once each read what their own script said" "enabled exited 7: said by one|enabled exited 7: said by two" \
  "$(cat "$WORKDIR/said.one" 2>/dev/null)|$(cat "$WORKDIR/said.two" 2>/dev/null)"
check_eq "#4770 and neither leaves the file it read behind" "stderr*" "$(cd "$D" && echo stderr*)"
# What a run that was killed left behind is removed by the next run, and a live run's file is not.
reset; mkdir -p "$D"; script 'echo "enabled: on"'
( : ) & gone=$!; wait "$gone"
: > "$D/stderr.$gone"; : > "$D/stderr.$PPID"
mah_run "$T" "" enabled
check_eq "#4770 a dead run's leftover is removed, and a live run's file is left alone" "no|yes" "$(there "$D/stderr.$gone")|$(there "$D/stderr.$PPID")"
# Six failed reads of the switch at once, each held at a gate until all six are there.
reset; mah_switch_read "$T" on clean; pids=""; rm -f "$WORKDIR"/start.*
fifo_gate_make "$WORKDIR/start-here"
fifo_gate_hold 3 "$WORKDIR/start-here" "#4770 six reads at once: holding the arrivals"
for i in 3 4 5 6 7 8; do
  fifo_gate_make "$WORKDIR/start.$i"
  bash -c '. "$1"; . "$2"; . "$3"; mah_init "$4" "$5" 600
    { fifo_gate_hold 4 "$7" "read ${7##*.} holding its gate" && fifo_gate_say "$9" "read ${7##*.} arriving" "here" && fifo_gate_wait 4 "read ${7##*.} waiting to be let go"; } 2> "$7.err" || exit 1
    fifo_gate_drop 3 4; mah_switch_read "$6" off failed; printf "%s" "$MAH_SWITCH_LOST$MAH_SWITCH_UNKEPT" > "$8"' \
    _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$DIR/lib/merge-ahead-call.sh" "$R" "$SCRIPT" "$T" "$WORKDIR/start.$i" "$WORKDIR/lost.$i" "$WORKDIR/start-here" &
  pids="$pids $!"
done
for _ in 3 4 5 6 7 8; do
  fifo_gate_wait 3 "#4770 six reads at once: waiting for all six to arrive" || { bad "#4770 six reads at once: not every read reached its gate"; break; }
done
for i in 3 4 5 6 7 8; do fifo_gate_say "$WORKDIR/start.$i" "#4770 six reads at once: letting read $i go"; done
fifo_gate_drop 3
for p in $pids; do
  fifo_gate_reap "$p" "#4770 six reads at once: waiting for each read to end"
  [ $? != 124 ] || bad "#4770 six reads at once: read process $p never ended"
done
gate_said="$(cat "$WORKDIR"/start.*.err 2>/dev/null)"
[ -z "$gate_said" ] || bad "#4770 six reads at once: a read's gate failed: $gate_said"
check_eq "#4770 six failed reads at once are each counted" "failed 6" "$(grep '^failed ' "$D/switch" 2>/dev/null)"
check_eq "#4770 and the third of them is the one flagged, once" "3" "$(cat "$WORKDIR"/lost.* 2>/dev/null)"
check_eq "#4770 and no lock is left behind" "switch.lock*" "$(cd "$D" && echo switch.lock*)"

# mah_trip (claude-config#4772): a predicted hit that still ran in full writes the breaker at once,
# and one already standing is left as it is.
reset
mah_trip "$T" "a predicted hit ran in full"
check_eq "#4772 a trip writes the breaker at once" "1 $(( T + DAY ))" "$MAH_TRIPPED $MAH_UNTIL"
check_eq "#4772 with its reason" "why a predicted hit ran in full" "$(grep '^why ' "$D/breaker")"
mah_trip "$(( T + 5 ))" "again"
check_eq "#4772 a breaker already standing is not written again" "|why a predicted hit ran in full" "$MAH_TRIPPED|$(grep '^why ' "$D/breaker")"

# mah_reuse (claude-config#5126): that a repository's reuse is switched off is marked by the first
# run to read it, so one run says it, and the mark goes once a run stands on an earlier one.
reset
mah_reuse "$T" off
check_eq "#5126 the first read that reuse is off makes the mark" "1|since $T" "$MAH_REUSE_FIRST|$(cat "$D/reuse-off" 2>/dev/null)"
mah_reuse "$(( T + 5 ))" off
check_eq "#5126 a later read is not the first, and leaves the mark as it was" "|since $T" "$MAH_REUSE_FIRST|$(cat "$D/reuse-off" 2>/dev/null)"
check_eq "#5126 and it writes no breaker" "no" "$([ -e "$D/breaker" ] && echo yes || echo no)"
mah_reuse "$(( T + 9 ))" on
check_eq "#5126 reuse seen on removes the mark" "|no" "$MAH_REUSE_FIRST|$([ -e "$D/reuse-off" ] && echo yes || echo no)"
mah_reuse "$(( T + 12 ))" off
check_eq "#5126 so reuse switched off again is a first read again" "1|since $(( T + 12 ))" "$MAH_REUSE_FIRST|$(cat "$D/reuse-off" 2>/dev/null)"

# mah_missed (claude-config#4772): the missed run detector, over this Mac's own merges only.
TF="$WORKDIR/timings.jsonl"
merged_line(){ printf '{"v":1,"pr":%s,"head":"h%s","recorded":1}\n' "$1" "$1" >> "$D/merged.jsonl"; }
timing(){ printf '{"v":2,"pr":%s,"head":"h%s","outcome":"merged","line":"%s"}\n' "$1" "$1" "$2" >> "$TF"; }
reset; rm -f "$TF"; mkdir -p "$D"
merged_line 1; timing 1 hit
merged_line 2; timing 2 unhandled
merged_line 3
mah_missed "$TF" 3
check_eq "#4772 a merge next behind the holder with no answer, and one with no timing record, are misses" "2" "$MAH_MISSED"
check_eq "#4772 below K no note is due" "" "$MAH_MISS_NOTE"
merged_line 4; timing 4 unhandled
mah_missed "$TF" 3
check_eq "#4772 K misses running make one note" "3 1" "$MAH_MISSED $MAH_MISS_NOTE"
mah_missed "$TF" 3
check_eq "#4772 and only one for that run of them" "3 " "$MAH_MISSED $MAH_MISS_NOTE"
check "#4772 every merge is tallied by what the line did" "hit=1" "$MAH_TALLY"
check "#4772 misses are tallied by their kind" "no-record=1" "$MAH_TALLY"
# Correct declines and outside moves end a run of misses and are their own tallies.
merged_line 5; timing 5 "declined:not-own"
merged_line 6; timing 6 "canceled:outside-move"
merged_line 7; timing 7 not-next
mah_missed "$TF" 3
check_eq "#4772 correct declines, outside moves and the first of a stretch are never misses" "0" "$MAH_MISSED"
check "#4772 and are tallied by their clause" "declined:not-own=1" "$MAH_TALLY"
check "#4772 outside moves by their own name" "canceled:outside-move=1" "$MAH_TALLY"
check_eq "#4772 the note's mark goes once a merge breaks the run" "no" "$(there "$D/missed.noted")"
# Version 3 records (claude-config#5486) name the clause of an ineligible decline and keep every
# reason in line_why; a version 2 record's bare declined:ineligible is still a decline, its clause unknown.
reset; rm -f "$TF"; mkdir -p "$D"
merged_line 1; timing 1 unhandled
merged_line 2; timing 2 "declined:ineligible"
merged_line 3; printf '{"v":3,"pr":3,"head":"h3","outcome":"merged","line":"declined:ineligible:queue","line_why":[{"line":"declined:ineligible:queue","why":"ineligible queue:both all=queue:both"}]}\n' >> "$TF"
merged_line 4; printf '{"v":3,"pr":4,"head":"h4","outcome":"merged","line":"unhandled","line_why":[]}\n' >> "$TF"
mah_missed "$TF" 3
check_eq "#5486 a decline of either version ends a run of misses, and a version 3 miss is still one" "1" "$MAH_MISSED"
check_eq "#5486 and each is tallied by what it names" "declined:ineligible=1,declined:ineligible:queue=1,unhandled=2" "$MAH_TALLY"
# A merge whose record predates the line's outcome field ends a run, and is not counted as a miss.
reset; rm -f "$TF"; mkdir -p "$D"
merged_line 1; printf '{"v":1,"pr":1,"head":"h1","outcome":"merged"}\n' >> "$TF"
mah_missed "$TF" 1
check_eq "#4772 a record from before the line kept its outcome is not a miss" "0" "$MAH_MISSED"
check "#4772 and is tallied as before-line" "before-line=1" "$MAH_TALLY"
# The other Mac's merges are not in this Mac's ledger, so a timing record with no ledger line is not counted.
reset; rm -f "$TF"; mkdir -p "$D"; timing 9 unhandled; : > "$D/merged.jsonl"
mah_missed "$TF" 1
check_eq "#4772 only merges in this Mac's own ledger are counted" "0 " "$MAH_MISSED $MAH_TALLY"
# A count it cannot read is unreadable, never 0 misses.
reset; rm -f "$TF"; mkdir -p "$D"; merged_line 1; chmod 000 "$D/merged.jsonl"
mah_missed "$TF" 1; rc=$?; chmod 644 "$D/merged.jsonl"
check_eq "#4772 a ledger it cannot read answers 1 with no count, never 0 misses" "1|" "$rc|$MAH_MISSED"
reset; rm -f "$TF"; mkdir -p "$D"; merged_line 1
mah_missed "$TF" 1; rc=$?
check_eq "#4772 a ledger it can read answers 0" "0|1" "$rc|$MAH_MISSED"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
