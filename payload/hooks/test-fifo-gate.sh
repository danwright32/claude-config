#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ skills/ mods/
# Tests for lib/fifo-gate.sh and lib/fifo-gate-scan.py (claude-config#5000): the one way a suite
# holds a process at a named pipe, and the scan that fails a suite whose own shell goes around it.
# First the fault, reproduced in the plain shape: on macOS bash 3.2 a child ending while a shell
# waits to open a pipe makes the open fail, and the gate is left unopened. Then the helper: no open
# waits, every wait ends at the hang ceiling naming its step, and a six process exchange completes
# with a child ending in the middle of it. Then the scan, on probes and on the real tree.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/lib/fifo-gate-scan.py"
ROOT="${FIFO_GATE_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"

. "$DIR/lib/fifo-gate.sh" || { echo "FAIL: $DIR/lib/fifo-gate.sh could not be read"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:2000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

# =================================================================================================
# 1. The fault (L681), in the plain shape the gate suites used, run by /bin/bash. The shell opens a
#    gate to write; a child of it ends while that open waits; the open fails and the shell goes on.
#    The reader that comes afterwards waits at a gate nobody will open. The command word is
#    assembled so this file makes no pipe the scan below would judge.
# =================================================================================================
_MK='mkf''ifo'
V="$WORKDIR/plain"; mkdir -p "$V"
cat > "$V/run.sh" <<'EOF'
W="$1"; "$2" "$W/g1" "$W/tick"
# A child that ends about a second after the shell has begun its open: the second is a bounded
# read of a pipe nobody writes, the window the open is given to start in.
( until [ -e "$W/opening" ]; do :; done; read -r -t 1 _ <> "$W/tick" ) &
: > "$W/opening"
exec 3> "$W/g1"
echo "the open returned $?" >&2
: > "$W/went-on"
EOF
if [ "$(/bin/bash -c 'echo ${BASH_VERSINFO[0]}' 2>/dev/null)" != 3 ]; then
  echo "SUITE-PART-UNMEASURED the fault itself, because /bin/bash here is not bash 3.2, which is where an interrupted open is not restarted"
else
  /bin/bash "$V/run.sh" "$V" "$_MK" 2> "$V/err" &
  plain=$!
  hang_wait '[ -e "$V/went-on" ] || ! kill -0 "$plain" 2>/dev/null'
  if [ -e "$V/went-on" ]; then
    check "#5000 a child ending while bash 3.2 waits to open a gate makes the open fail" "Interrupted system call" "$(cat "$V/err")"
    # The reader that comes now finds no writer: the gate it waits at is never opened.
    /bin/bash -c 'read -r _ < "$1"; : > "$2"' _ "$V/g1" "$V/read" &
    reader=$!
    window_wait 2 '[ -e "$V/read" ]'; left=$?
    check_eq "#5000 and the reader of that gate is left waiting at it" "yes" "$([ "$left" = 1 ] && echo yes || echo no)"
    bash "$DIR/lib/kill-tree.sh" "$reader" 2>/dev/null
    kill -KILL "$reader" 2>/dev/null; wait "$reader" 2>/dev/null
  else
    bad "#5000 the plain shape's shell went on past its open within the hang ceiling"
  fi
  bash "$DIR/lib/kill-tree.sh" "$plain" 2>/dev/null
  kill -KILL "$plain" 2>/dev/null; wait "$plain" 2>/dev/null
fi

# =================================================================================================
# 2. A wait whose other side never comes ends at the ceiling, naming its step and the pipe.
# =================================================================================================
fifo_gate_make "$WORKDIR/never"
out="$(HANG_S=1 fifo_gate_wait "$WORKDIR/never" "the reader nobody lets go" 2>&1)"; rc=$?
check_eq "#5000 a wait nobody answers fails" "1" "$rc"
check "#5000 naming its step and its pipe" "fifo gate: the reader nobody lets go: nothing came through '$WORKDIR/never' within 1s, so the side that was to let it go never did" "$out"
fifo_gate_hold 5 "$WORKDIR/never" "holding the unanswered pipe"
out="$(HANG_S=1 fifo_gate_wait 5 "the count of arrivals" 2>&1)"; rc=$?
check_eq "#5000 a wait on a held pipe nobody writes fails too, naming its step" "1|fifo gate: the count of arrivals: nothing came through descriptor 5 within 1s, so the side that was to let it go never did" "$rc|$out"
fifo_gate_drop 5
out="$( { HANG_S=2 fifo_gate_wait "$WORKDIR/never" "the first gate" 2>/dev/null; s=$SECONDS; HANG_S=30 fifo_gate_wait "$WORKDIR/never" "the second gate"; echo "took $((SECONDS - s))"; } 2>&1)"
check "#5000 a wait after a failed one gets one second, not the ceiling, and names the gate that failed" "the second gate: nothing came through '$WORKDIR/never' within 1s, the wait given once an earlier gate (the first gate) had failed" "$out"
took="${out##*took }"
check_eq "#5000 and it ends within a few seconds, far short of its own 30 s ceiling" "yes" "$([ "$took" -le 3 ] 2>/dev/null && echo yes || echo "no, took '$took'")"
check_eq "#5000 a ceiling that is not a whole number of seconds above zero is the default, never no ceiling at all" "300|300|300|7" \
  "$(HANG_S=soon _fifo_gate_limit; printf '%s' "$FIFO_GATE_LIMIT")|$(HANG_S=0 _fifo_gate_limit; printf '%s' "$FIFO_GATE_LIMIT")|$(HANG_S=00 _fifo_gate_limit; printf '%s' "$FIFO_GATE_LIMIT")|$(HANG_S=007 _fifo_gate_limit; printf '%s' "$FIFO_GATE_LIMIT")"
out="$(env -u HANG_S bash -c '. "$1"; echo "loaded $?"' _ "$DIR/lib/fifo-gate.sh" 2>&1 | paste -sd '|' -)"
check_eq "#5000 the helper refuses to load where no hang ceiling was set" "fifo gate: lib/hang-wait.sh was not sourced before lib/fifo-gate.sh, so no wait would have a ceiling|loaded 1" "$out"

# =================================================================================================
# 3. A path that is not a pipe is refused, at once, and no file is made there.
# =================================================================================================
for verb in wait say hold; do
  case "$verb" in
    wait) out="$(fifo_gate_wait "$WORKDIR/missing" "the $verb step" 2>&1)"; rc=$? ;;
    say) out="$(fifo_gate_say "$WORKDIR/missing" "the $verb step" 2>&1)"; rc=$? ;;
    hold) out="$(fifo_gate_hold 6 "$WORKDIR/missing" "the $verb step" 2>&1)"; rc=$? ;;
  esac
  check_eq "#5000 $verb on a path that is not a pipe fails, names its step, and makes no file" \
    "1|fifo gate: the $verb step: '$WORKDIR/missing' is not a named pipe, so it was not opened|no" \
    "$rc|$out|$([ -e "$WORKDIR/missing" ] && echo yes || echo no)"
done
out="$(fifo_gate_hold 2 "$WORKDIR/never" "a hold on stderr" 2>&1)"; rc=$?
check_eq "#5000 a hold takes a descriptor from 3 to 9 only" "1|fifo gate: a hold on stderr: hold takes a descriptor from 3 to 9, not '2'" "$rc|$out"
printf 'x\n' > "$WORKDIR/plain-file"
out="$(fifo_gate_make "$WORKDIR/plain-file" 2>&1)"; rc=$?
check_eq "#5000 making a pipe where a plain file is fails and says where" "1|fifo gate: could not make the pipe '$WORKDIR/plain-file'" "$rc|$out"

# =================================================================================================
# 4. Six processes at a gate, through the helper, with a child of the coordinator ending in the
#    middle (the fault above): each holds its own pipe and then says it has arrived, all six are let
#    go together, and each reads the line it was given.
# =================================================================================================
fifo_gate_make "$WORKDIR/here"
fifo_gate_hold 3 "$WORKDIR/here" "six at a gate: arrivals"
pids=""
for i in 1 2 3 4 5 6; do
  fifo_gate_make "$WORKDIR/go.$i"
  bash -c '. "$1"; . "$2"; fifo_gate_hold 4 "$4" "process $5 holding its gate" && fifo_gate_say "$3" "process $5 arriving" "here $5" && fifo_gate_wait 4 "process $5 let go" && printf "%s" "$FIFO_GATE_LINE" > "$6"' \
    _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/here" "$WORKDIR/go.$i" "$i" "$WORKDIR/got.$i" &
  pids="$pids $!"
done
( exit 0 ) & child=$!
arrived=""
for _ in 1 2 3 4 5 6; do
  fifo_gate_wait 3 "six at a gate: arrivals" || break
  arrived="$arrived ${FIFO_GATE_LINE#here }"
done
wait "$child"
check_eq "#5000 all six reach their gate while a child of the coordinator ends" "1 2 3 4 5 6" "$(printf '%s\n' $arrived | sort -n | paste -sd ' ' -)"
for i in 1 2 3 4 5 6; do fifo_gate_say "$WORKDIR/go.$i" "six at a gate: letting $i go" "go"; done
# shellcheck disable=SC2086
wait $pids
fifo_gate_drop 3
check_eq "#5000 and each is let go and reads its line" "go|go|go|go|go|go|" "$(for i in 1 2 3 4 5 6; do cat "$WORKDIR/got.$i" 2>/dev/null; printf '|'; done)"

# A process that waits before anything is said reads what is said later, and a line said into a
# pipe nobody holds is not kept for a later reader.
fifo_gate_make "$WORKDIR/late"
fifo_gate_hold 7 "$WORKDIR/late" "holding the late pipe"
bash -c '. "$1"; . "$2"; fifo_gate_wait "$3" "the early reader" && printf "%s" "$FIFO_GATE_LINE" > "$4"' _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/late" "$WORKDIR/late.got" &
early=$!
fifo_gate_say 7 "the late line" "said later"
wait "$early"
fifo_gate_drop 7
check_eq "#5000 a reader waiting first reads the line said later" "said later" "$(cat "$WORKDIR/late.got" 2>/dev/null)"
out="$(fifo_gate_say "$WORKDIR/late" "said to nobody" "lost" 2>&1)"; rc=$?
check_eq "#5000 a line said by path into a pipe nobody holds fails, naming the step, rather than being lost quietly" \
  "1|fifo gate: said to nobody: nobody holds '$WORKDIR/late' open to read, so the line would have been lost" "$rc|$out"
out="$(FIFO_GATE_FAILED="" HANG_S=1 fifo_gate_wait "$WORKDIR/late" "the reader after" 2>&1)"; rc=$?
check_eq "#5000 and nothing is left in the pipe for a later reader" "1" "$rc"

# =================================================================================================
# 4b. A process let go at a gate is waited for with the same ceiling: one that ends gives its own
#     status, and one that never ends (here a plain read of a pipe nobody writes, with a child of
#     its own) is stopped with everything it started, the step named.
# =================================================================================================
# Each reap's ceiling is set just before it and put back straight after it, so every other wait here
# keeps the hang ceiling, and it is not given as a prefix, so the reap stands where
# lib/unwaited-children.py reads a command.
hang_was="$HANG_S"
bash -c 'exit 3' &
ends=$!
HANG_S=5; FIFO_GATE_FAILED=""; fifo_gate_reap "$ends" "a process that ends"; rc=$?; HANG_S="$hang_was"
check_eq "#5000 reaping a process that ends gives its own status" "3" "$rc"
fifo_gate_make "$WORKDIR/stuck"
bash -c 'sleep 120 & echo "$!" > "$2"; read -r _ < "$1"' _ "$WORKDIR/stuck" "$WORKDIR/stuck.kid" 2>/dev/null &
stuck=$!
hang_wait '[ -s "$WORKDIR/stuck.kid" ]'
kid="$(cat "$WORKDIR/stuck.kid" 2>/dev/null)"
t0=$SECONDS
HANG_S=1; fifo_gate_reap "$stuck" "a process stuck at a pipe" 2> "$WORKDIR/reap.err"; rc=$?; HANG_S="$hang_was"
took=$((SECONDS - t0))
check_eq "#5000 reaping a process that never ends fails at the ceiling, naming the step" \
  "124|fifo gate: a process stuck at a pipe: process $stuck had not ended within 1s, so it was stopped with everything it started" \
  "$rc|$(cat "$WORKDIR/reap.err")"
check_eq "#5000 and it ends within a few seconds of that ceiling" "yes" "$([ "$took" -le 4 ] && echo yes || echo "no, $took s")"
check_eq "#5000 and the process and the child it started are gone" "gone gone" \
  "$(kill -0 "$stuck" 2>/dev/null && echo alive || echo gone) $(kill -0 "${kid:-0}" 2>/dev/null && echo alive || echo gone)"
bash -c 'read -r _ < "$1"' _ "$WORKDIR/stuck" 2>/dev/null &
stuck=$!
t0=$SECONDS
FIFO_GATE_FAILED="the gate before"; fifo_gate_reap "$stuck" "a process after a failed gate" 2> "$WORKDIR/reap.err"; rc=$?
took=$((SECONDS - t0))
FIFO_GATE_FAILED=""
check_eq "#5000 once a gate has failed a reap gets one second, not the ceiling, and names the gate that failed" \
  "124|fifo gate: a process after a failed gate: process $stuck had not ended within 1s, the wait given once an earlier gate (the gate before) had failed|yes" \
  "$rc|$(cat "$WORKDIR/reap.err")|$([ "$took" -le 4 ] && echo yes || echo "no, $took s")"
out="$(fifo_gate_reap "" "a reap with no process" 2>&1)"; rc=$?
check_eq "#5000 a reap takes a process id" "1|fifo gate: a reap with no process: reap takes a process id, not ''" "$rc|$out"

# =================================================================================================
# 5. The scan, on probes, before the tree is asked (L1). Each shape that waits in the suite's own
#    shell is named; each that does not is left alone. The command word is assembled here too.
# =================================================================================================
P="$WORKDIR/probe"; mkdir -p "$P/payload/hooks"
{
  printf '%s\n' "$_MK \"\$W/rec-gate.\$i\""
  printf '%s\n' 'exec 3> "$W/rec-gate.3"'
  printf '%s\n' "$_MK \"\$W/race.reached\" \"\$W/race.go\""
  printf '%s\n' 'read -r said < "$W/race.reached"'
  printf '%s\n' 'GATE="$W/race.go"'
  printf '%s\n' 'printf go > "$GATE"'
  printf '%s\n' 'x="$(read -r v < "$W/race.reached"; echo "$v")"'
  printf '%s\n' "$_MK \"\$W/report\""
  printf '%s\n' 'exec 4<>"$W/report"'
  printf '%s\n' 'read -r line <&4'
} > "$P/payload/hooks/test-waits.sh"
{
  printf '%s\n' 'echo plain > "$W/later"'
  printf '%s\n' "$_MK \"\$W/later\" \"\$W/gate.\$tag\""
  printf '%s\n' '( exec 3<"$W/later" ) &'
  printf '%s\n' 'bash -c '"'"'read -r _ < "$W/later"'"'"' &'
  printf '%s\n' "script 'read -r _ < \"\$W/later\"'"
  printf '%s\n' 'cat > "$W/stand-in" <<SH'
  printf '%s\n' 'read -r _ < "$W/later"'
  printf '%s\n' 'SH'
  printf '%s\n' 'exec 5<>"$W/gate.one"'
  printf '%s\n' 'read -r -t 300 line <&5'
  printf '%s\n' '# exec 3> "$W/later"'
  printf '%s\n' 'echo done > "$W/report"'
} > "$P/payload/hooks/test-spares.sh"
found="$(printf 'payload/hooks/test-waits.sh\npayload/hooks/test-spares.sh\n' | python3 "$SCAN" --root "$P")"; rc=$?
check_eq "#5000 the scan exits 1 on a suite that waits at a pipe in its own shell" "1" "$rc"
check_eq "#5000 and names each line that does, in the file that does, and nothing in the file that does not" \
  "test-waits.sh:2 test-waits.sh:4 test-waits.sh:6 test-waits.sh:7 test-waits.sh:10" \
  "$(printf '%s\n' "$found" | sed -n 's|^payload/hooks/\([^:]*:[0-9]*\):.*|\1|p' | paste -sd ' ' -)"
check "#5000 an open that waits is named with its operator" "test-waits.sh:2: the suite's own shell opens a pipe it made with 3>, which waits for the other side with no limit; use lib/fifo-gate.sh" "$found"
check "#5000 a read with no limit from a held descriptor is named" "test-waits.sh:10: a read with no -t from descriptor 4, which the file holds on a pipe it made, waits as long as nobody writes" "$found"
found="$(printf 'payload/hooks/test-spares.sh\n' | python3 "$SCAN" --root "$P")"; rc=$?
check_eq "#5000 the scan spares the background, quotes, a heredoc, <>, a read with -t, a comment and a plain file opened before its pipe is made" "0|" "$rc|$found"
found="$(printf 'payload/hooks/test-gone.sh\n' | python3 "$SCAN" --root "$P" 2>&1)"; rc=$?
check_eq "#5000 a listed suite that cannot be read exits 2, naming it" "2" "$rc"
check "#5000 and says it was not judged" "payload/hooks/test-gone.sh: could not be read, so it was not judged" "$found"
# A suite whose heredoc the shared reader cannot vouch for is not judged either, and says so, rather
# than passing as clean: past such a heredoc the reader's lines are not what bash runs.
printf 'cat <<E\\\nOF\nx\nEOF\n' > "$P/payload/hooks/test-unsure.sh"
found="$(printf 'payload/hooks/test-unsure.sh\n' | python3 "$SCAN" --root "$P" 2>&1)"; rc=$?
check_eq "#5000 a suite the reader cannot read for certain exits 2" "2" "$rc"
check "#5000 and says where and that it was not judged" "payload/hooks/test-unsure.sh:1: could not be read for certain (its opener is joined to the next line" "$found"

# =================================================================================================
# 6. The real tree: no suite's own shell waits at a pipe any way but through lib/fifo-gate.sh.
# =================================================================================================
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "SUITE-PART-UNMEASURED the real tree, because $DIR/.. is not the payload of a claude-config checkout"
else
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  suites_n="$(printf '%s\n' "$FILES" | grep -c -E '(^|/)test-[^/]*\.sh$')"
  if [ "$suites_n" -gt 0 ]; then ok; else bad "#5000 the suites to judge were listed (lib/repo-files.sh gave none for $ROOT, so nothing was read)"; fi
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT")"; rc=$?
  check_eq "#5000 no suite's own shell waits at a pipe with no limit" "0|" "$rc|$found"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
