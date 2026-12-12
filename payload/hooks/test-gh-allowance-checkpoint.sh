#!/usr/bin/env bash
# The checkpoint of lib/gh-allowance.sh (THE CHECKPOINT) through its whole lifecycle, one table of
# steps: a first run opening it fresh, a second resuming it, a third closing it, a run keeping it,
# a run removing its own expired one, a run whose open sweeps another reader's, and two runs at
# once (claude-config#4945). Each step is run whole, and then once killed just after each of its
# checkpoint writes in turn (GH_ALLOWANCE_KILL_AT, the helper's seam), and after every one of
# those the next run must open the checkpoint, print every answer right, ask GitHub only for what
# was kept short of whole, and leave nothing behind that a day's sweep does not remove.
#
# gh is a stand in on PATH answering each endpoint with its own name, so the answers are right
# whatever order they are asked in. Every clock is GH_ALLOWANCE_NOW, ages on disk are set with
# touch, and two runs are held at once on named pipes, so nothing here waits a fixed time (L290).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/gh-allowance.sh"
. "$DIR/lib/hang-wait.sh" && . "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh or lib/fifo-gate.sh could not be read, so its gates would have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
WORKDIR="$(mktemp -d)"
BG=""
cleanup(){ local p; for p in $BG; do kill -KILL "$p" 2>/dev/null; done; wait $BG 2>/dev/null; rm -rf "$WORKDIR"; }
trap cleanup EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

for f in "$LIB" "$DIR/lib/gh_allowance.py"; do
  [ -f "$f" ] || { bad "#4945 $(basename "$f") exists"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }
done

mkdir -p "$WORKDIR/bin"
cat > "$WORKDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
if [ "${GH_DEBUG:-}" = api ]; then
  printf '* Request at 2026-12-10 16:17:37.392877 -0500 EST m=+0.045668918\n< HTTP/2.0 200 OK\n< X-Ratelimit-Limit: 5000\n< X-Ratelimit-Remaining: 4000\n< X-Ratelimit-Reset: 1796938557\n< X-Ratelimit-Resource: core\n\n* Request took 1ms\n\n' >&2
fi
printf '["%s"]\n' "$2"
GH
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"
export FAKE_LOG="$WORKDIR/gh-calls"
CK="$WORKDIR/checkpoints"
export GH_ALLOWANCE_CHECKPOINT_DIR="$CK" GH_ALLOWANCE_STATE_DIR="$WORKDIR/state"
unset GHA_RUN GHA_CHECKPOINT GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GH_ALLOWANCE_RETRIES GH_ALLOWANCE_NOTICE_FD GH_ALLOWANCE_KILL_AT GHA_CKPT_OWNER GH_ALLOWANCE_CHECKPOINT_AGE 2>/dev/null || true
T0=1796938000            # 4:26 PM ET on 2026-12-10
LATER=$((T0 + 86401))    # past the day a checkpoint can be resumed in

# The reader: opens the checkpoint of NAME, pins its clock, reads each endpoint given, and ends as
# END says: close (a whole run), keep (gha_checkpoint_release, a run that left something unmeasured)
# or stop (gha_stop_exit, stopped for the allowance, 75). With HOLD_READY set it writes the open's
# exit there once it has opened, and a run that opened waits for a line on HOLD_GO before reading.
cat > "$WORKDIR/reader.sh" <<'SH'
. "$LIB" || exit 99
name="$1"; end="$2"; shift 2
gha_checkpoint_open "$name" "acme/widget 7d"; rc=$?
echo "open=$rc resumed=${GHA_CKPT_RESUMED:+yes} kept=${GHA_CKPT_KEPT:-0}"
if [ -n "${HOLD_READY:-}" ]; then
  echo "$rc" > "$HOLD_READY"
  # HOLD_LATE: opens the go pipe only once that file exists, which the suite makes after saying go.
  if [ -n "${HOLD_LATE:-}" ]; then . "$HANG_LIB" && hang_wait '[ -e "$HOLD_LATE" ]' || exit 98; fi
  [ "$rc" = 2 ] || read -r _ < "$HOLD_GO"
fi
[ "$rc" != 2 ] || exit 4
echo "now=$(gha_checkpoint_value now "$GH_ALLOWANCE_NOW")"
for k in "$@"; do gha_gh api "$k" || echo "read $k: rc=$?"; done
echo "replays=$(gha_replays)"
case "$end" in
  close) gha_checkpoint_close ;;
  keep) gha_checkpoint_release ;;
  stop) gha_stop_exit "the lifecycle reader" ;;
esac
echo ended
SH

# The keys of the three reads and the folder of the reader's checkpoint, as the helper names them.
printf '. %q || exit 99\ngha__key api x; gha__key api y; gha__key api z; printf %%s "acme/widget 7d" | gha__hash\n' "$LIB" > "$WORKDIR/keys.sh"
keys="$(bash "$WORKDIR/keys.sh")"
{ read -r KX; read -r KY; read -r KZ; read -r H_LIFE; } <<KEYS
$keys
KEYS
FOLDER="$CK/life/$H_LIFE"
LOCK="$CK/life/.$H_LIFE.lock"
H_OTHER=11111111111111111111111111111111

hours_ago(){ date -v-"$1"H +%Y%m%d%H%M 2>/dev/null || date -d "$1 hours ago" +%Y%m%d%H%M; }
reset_world(){ rm -rf "$CK" "$GH_ALLOWANCE_STATE_DIR"; mkdir -p "$CK" "$GH_ALLOWANCE_STATE_DIR"; : > "$FAKE_LOG"; }
# The value of NAME=value in the first line of out that carries it.
field(){
  local l re="(^| )$1=([^ ]*)"
  while IFS= read -r l; do
    if [[ "$l" =~ $re ]]; then printf '%s' "${BASH_REMATCH[2]}"; return; fi
  done <<OUT
$out
OUT
}
runs=0
# reader <clock> <end> <endpoints...>: one run of the reader named life, a run id of its own, its
# kill point KILL when set. Sets out (stdout and stderr) and rrc.
reader(){
  local clock="$1"; shift
  runs=$((runs + 1))
  out="$(GHA_RUN="r$runs" GH_ALLOWANCE_NOW="$clock" GH_ALLOWANCE_KILL_AT="${KILL:-}" LIB="$LIB" bash "$WORKDIR/reader.sh" life "$@" 2>&1)"; rrc=$?
}

# How many of x, y and z the reader's checkpoint holds whole (body and next page link, in the
# folder or in kept/) and could be resumed at <clock>: what the next run must read back.
whole_kept(){   # <clock>
  local s n=0 k
  [ -f "$FOLDER/started" ] || { echo 0; return; }
  s="$(cat "$FOLDER/started")"
  [ $(( $1 - s )) -le 86400 ] || { echo 0; return; }
  for k in "$KX" "$KY" "$KZ"; do
    { [ -f "$FOLDER/a.$k" ] || [ -f "$FOLDER/kept/a.$k" ]; } && { [ -f "$FOLDER/n.$k" ] || [ -f "$FOLDER/kept/n.$k" ]; } && n=$((n + 1))
  done
  echo "$n"
}
# Everything under the checkpoint folder is aged past a day and another reader's open sweeps it;
# what remains, below the readers' own folders, is what no sweep would ever remove.
never_swept(){
  find "$CK" -mindepth 1 -exec touch -h -t "$(hours_ago 25)" {} + 2>/dev/null
  GHA_RUN="sweeper$runs" GH_ALLOWANCE_NOW="$T0" LIB="$LIB" bash "$WORKDIR/reader.sh" sweeper close >/dev/null 2>&1
  find "$CK" -mindepth 2 | sed "s|^$CK/||" | sort | tr '\n' ' '
}
# The next run after a step: a whole run of x, y and z at <clock>. It must open the checkpoint, print
# every answer, ask GitHub only for what the step left short of whole, read the rest back, end
# whole, and leave nothing a day's sweep would not remove.
next_run_ok(){   # <label> <clock>
  local whole asked
  whole="$(whole_kept "$2")"
  : > "$FAKE_LOG"
  reader "$2" close x y z
  asked="$(awk 'END { print NR }' "$FAKE_LOG")"
  check_eq "$1: the next run opens the checkpoint" "0" "$(field open)"
  check "$1: ... prints every answer, in order" $'["x"]\n["y"]\n["z"]\nreplays=' "$out"
  check_eq "$1: ... asks GitHub only for what was not kept whole ($whole kept)" "$((3 - whole))" "$asked"
  check_eq "$1: ... reads the rest back" "$whole" "$(field replays)"
  check_eq "$1: ... and ends whole" "0|ended" "$rrc|$(printf '%s\n' "$out" | tail -n 1)"
  check_eq "$1: ... leaving nothing a day's sweep does not remove" "" "$(never_swept)"
}

# lifecycle <label> <setup> <clock> <end> <endpoints...>: the step is one reader run at <clock>
# after <setup>. Run whole, then killed after each of its checkpoint writes in turn until a kill
# point lies past its last write; the next run is judged after each. kills counts what was killed.
lifecycle(){
  local label="$1" setup="$2" clock="$3"; shift 3
  local n want kills=0
  reset_world; "$setup"; KILL="" reader "$clock" "$@"; want="$rrc"
  case "$1" in stop) check_eq "$label, run whole: stops for the allowance" "75" "$want" ;; *) check_eq "$label, run whole: ends whole" "0" "$want" ;; esac
  next_run_ok "$label, run whole" "$clock"
  for n in $(seq 1 300); do
    reset_world; "$setup"
    KILL="$n" reader "$clock" "$@"
    [ "$rrc" -eq 137 ] || break
    kills=$((kills + 1))
    next_run_ok "$label, killed after write $n" "$clock"
  done
  check_eq "$label: with the kill point past its last write it ends as the whole run did" "$want" "$rrc"
  check_eq "$label: the kill loop killed at least once" "yes" "$([ "$kills" -ge 1 ] && echo yes || echo "no, $kills")"
  printf '%s\t%s kill points\n' "$label" "$kills" >> "$WORKDIR/kill-counts"
}

setup_none(){ :; }
setup_first(){ KILL="" reader "$T0" stop x y; }
# The first run killed while it held the checkpoint, so its lock names a pid that has gone.
setup_first_killed(){ setup_first; printf '%s\n' "$(bash -c 'echo $$')" > "$LOCK"; }
setup_second(){ setup_first; KILL="" reader "$T0" stop x z; }
# Another reader's checkpoint left a day, with its lock and the leftovers of a killed open and a
# killed removal, each named for a pid that has gone.
setup_other_old(){
  local dead d="$CK/other/$H_OTHER"
  dead="$(bash -c 'echo $$')"
  mkdir -p "$d" "$CK/other/.new.$H_OTHER.$dead" "$CK/other/.del.$H_OTHER.$dead"
  printf '%s\n' "$T0" > "$d/started"; printf '["old"]' > "$d/a.$KX"; printf '' > "$d/n.$KX"
  printf '%s\n' "$dead" > "$CK/other/.$H_OTHER.lock"
  find "$CK/other" -exec touch -h -t "$(hours_ago 25)" {} +
}

# =================================================================================================
# 1. Each step of the lifecycle, run whole and killed after each of its writes.
# =================================================================================================
: > "$WORKDIR/kill-counts"
lifecycle "#4945 the first run, opening fresh, keeping x and y, stopping for the allowance" setup_none "$T0" stop x y
lifecycle "#4945 a second run, resuming, reading x back and keeping z, stopping" setup_first "$T0" stop x z
lifecycle "#4945 a second run taking the lock over from a first run that was killed" setup_first_killed "$T0" stop x z
lifecycle "#4945 a third run, resuming, reading everything back and closing" setup_second "$T0" close x y z
lifecycle "#4945 a run keeping its checkpoint for what it left unmeasured" setup_first "$T0" keep x
lifecycle "#4945 a run a day later, removing its own expired checkpoint and starting fresh" setup_first "$LATER" stop x
lifecycle "#4945 a run whose open sweeps another reader's checkpoint left a day" setup_other_old "$T0" close x

# =================================================================================================
# 2. Two runs at once. Each holds on a named pipe once it has opened, so both are alive together.
# =================================================================================================
# This shell holds each pipe from before a reader starts (lib/fifo-gate.sh, claude-config#5000):
# descriptors 5 and 6 for reader 1's ready and go, 7 and 8 for reader 2's. So no open on either side
# waits, and every wait here is bounded by the hang ceiling and names its step. A reader is started
# with the four closed, so it holds no end of them itself.
pipes(){
  fifo_gate_drop 5 6 7 8; rm -f "$WORKDIR"/p.*
  fifo_gate_make "$WORKDIR/p.r1" "$WORKDIR/p.g1" "$WORKDIR/p.r2" "$WORKDIR/p.g2"
  fifo_gate_hold 5 "$WORKDIR/p.r1" "#4945 holding reader 1's ready" && fifo_gate_hold 6 "$WORKDIR/p.g1" "#4945 holding reader 1's go" \
    && fifo_gate_hold 7 "$WORKDIR/p.r2" "#4945 holding reader 2's ready" && fifo_gate_hold 8 "$WORKDIR/p.g2" "#4945 holding reader 2's go"
}
# ready <descriptor> <step>: the line a held reader writes once it has opened, in ready_line.
ready(){ ready_line=""; fifo_gate_wait "$1" "$2" || { fail=$((fail + 1)); echo "FAIL: $2: the held reader never said it had opened"; return 1; }; ready_line="$FIFO_GATE_LINE"; }
# go <descriptor> <step>: lets a held reader go, and closes this shell's end, so a reader reading
# to the end of the pipe finds it.
# The go descriptor stays held after the word is said: a run may open its go pipe only after it, and
# a pipe nobody holds loses the line. pipes() drops it for the next case.
go(){ fifo_gate_say "$1" "$2" go; }
# hold <n> <clock> <end> <endpoints...>: a reader in the background, held once it has opened; its
# pid in hp<n>, its output in $WORKDIR/o<n>.
hold(){
  local n="$1" clock="$2"; shift 2
  runs=$((runs + 1))
  GHA_RUN="h$runs" GH_ALLOWANCE_NOW="$clock" LIB="$LIB" HOLD_READY="$WORKDIR/p.r$n" HOLD_GO="$WORKDIR/p.g$n" \
    HOLD_LATE="${hold_late:-}" HANG_LIB="$DIR/lib/hang-wait.sh" \
    bash "$WORKDIR/reader.sh" life "$@" > "$WORKDIR/o$n" 2>&1 5>&- 6>&- 7>&- 8>&- &
  BG="$BG $!"
  eval "hp$n=\${BG##* }"
}

# Started together: one opens it and the other is refused, never both.
reset_world; pipes
hold 1 "$T0" close x y z; hold 2 "$T0" close x y z
ready 5 "#4945 two runs at once: waiting for run 1 to open"; a="$ready_line"
ready 7 "#4945 two runs at once: waiting for run 2 to open"; b="$ready_line"
check_eq "#4945 two runs started at once: one opens the checkpoint and the other is refused" "0 2" "$(printf '%s\n%s\n' "$a" "$b" | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$a" != 0 ] || go 6 "#4945 two runs at once: letting run 1 go"
[ "$b" != 0 ] || go 8 "#4945 two runs at once: letting run 2 go"
fifo_gate_reap "$hp1" "#4945 two runs at once: waiting for run 1 to end"; r1=$?
fifo_gate_reap "$hp2" "#4945 two runs at once: waiting for run 2 to end"; r2=$?
check_eq "#4945 ... the refused one stops, 4, and the other ends whole" "0 4" "$(printf '%s\n%s\n' "$r1" "$r2" | sort | tr '\n' ' ' | sed 's/ $//')"
check "#4945 ... naming the run that has it" "another run (pid " "$(cat "$WORKDIR/o1" "$WORKDIR/o2")"
next_run_ok "#4945 after two runs at once" "$T0"

# A run that has said it opened but opens its go pipe only after go was said still gets the word,
# since the suite keeps the go pipe held while the run can still read it.
reset_world; pipes
hold_late="$WORKDIR/late"; rm -f "$hold_late"
hold 1 "$T0" close x y z
hold_late=""
ready 5 "#5000 late listener: waiting for the run to open"; a="$ready_line"
go 6 "#5000 late listener: letting the run go before it listens"
: > "$WORKDIR/late"
fifo_gate_reap "$hp1" "#5000 late listener: waiting for the run let go before it listened"; r1=$?
check_eq "#5000 a run that opens its go pipe only after go was said still ends whole" "0|0" "$a|$r1"

# A run still going is never taken over; once it is killed, the next run resumes what it kept.
reset_world; setup_first; pipes
hold 1 "$T0" close x y z
ready 5 "#4945 waiting for the held run to open"; a="$ready_line"
reader "$T0" close x y z
check_eq "#4945 a second run while the first is going is refused, 4" "4" "$rrc"
check "#4945 ... naming the first run's pid" "another run (pid $hp1) has the checkpoint" "$out"
check_eq "#4945 ... and the first run's answers are left as they were" "2" "$(whole_kept "$T0")"
kill -KILL "$hp1"; wait "$hp1" 2>/dev/null
next_run_ok "#4945 the first run killed while it held the checkpoint" "$T0"

# A killed run's pid handed by the system to another process does not hold the checkpoint: the lock
# records when its run started, and the process now under that pid started at another time. Here
# the pid is this suite's own, which is running.
reset_world; setup_first; pipes
hold 1 "$T0" close x y z
ready 5 "#4945 waiting for the held run to open"; a="$ready_line"
kill -KILL "$hp1"; wait "$hp1" 2>/dev/null
line="$(cat "$LOCK" 2>/dev/null)"
check_eq "#4945 the lock names the pid of the run that holds it" "$hp1" "${line%% *}"
printf '%s%s\n' "$$" "${line#"$hp1"}" > "$LOCK"
next_run_ok "#4945 a killed run's lock whose pid now runs another process" "$T0"

# A leftover of a killed close named for a pid the system has since handed on is removed once a
# day old, as one whose pid has gone is.
reset_world; setup_first
mkdir -p "$CK/life/.del.$H_OTHER.$$"; printf '["kept"]' > "$CK/life/.del.$H_OTHER.$$/a.$KX"
next_run_ok "#4945 a killed close's leftover named for a pid now running another process" "$T0"

# The Python twin holds the same lock: a Python run going refuses a shell run, naming its pid, and a
# shell run going refuses a Python one.
cat > "$WORKDIR/py-reader.py" <<'PY'
import os, sys
sys.path.insert(0, sys.argv[1])
import gh_allowance as g
ready, go = sys.argv[2], sys.argv[3]
try:
    resumed, kept = g.checkpoint_open("life", "acme/widget 7d")
except g.CheckpointHeld as e:
    print("held: %s" % e)
    sys.exit(4)
print("open resumed=%s kept=%d" % ("yes" if resumed else "", kept), flush=True)
if ready:
    with open(ready, "w") as fh:
        fh.write("0\n")
    with open(go) as fh:
        fh.read()
for k in ("x", "y", "z"):
    sys.stdout.write(g.run(["api", k]).stdout)
g.checkpoint_close()
print("ended")
PY
reset_world; setup_first; pipes
runs=$((runs + 1))
GHA_RUN="py$runs" GH_ALLOWANCE_NOW="$T0" python3 -B "$WORKDIR/py-reader.py" "$DIR/lib" "$WORKDIR/p.r1" "$WORKDIR/p.g1" > "$WORKDIR/o1" 2>&1 5>&- 6>&- 7>&- 8>&- &
hp1=$!; BG="$BG $hp1"
ready 5 "#4945 waiting for the held run to open"; a="$ready_line"
reader "$T0" close x y z
check_eq "#4945 Python: a shell run while a Python run has the checkpoint is refused, 4" "4" "$rrc"
check "#4945 Python: ... naming the Python run's pid" "another run (pid $hp1) has the checkpoint" "$out"
kill -KILL "$hp1"; wait "$hp1" 2>/dev/null
next_run_ok "#4945 Python: the Python run killed while it held the checkpoint" "$T0"

reset_world; setup_first; pipes
hold 1 "$T0" close x y z
ready 5 "#4945 waiting for the held run to open"; a="$ready_line"
runs=$((runs + 1))
pout="$(GHA_RUN="py$runs" GH_ALLOWANCE_NOW="$T0" python3 -B "$WORKDIR/py-reader.py" "$DIR/lib" "" "" 2>&1)"; prc=$?
check_eq "#4945 Python: a Python run while a shell run has the checkpoint raises CheckpointHeld" "4" "$prc"
check "#4945 Python: ... with the helper's words naming the shell run" "another run (pid $hp1) has the checkpoint" "$pout"
go 6 "#4945 Python: letting the shell run go"
fifo_gate_reap "$hp1" "#4945 Python: waiting for the shell run to end"; r1=$?
check_eq "#4945 Python: ... and the shell run ends whole" "0" "$r1"
next_run_ok "#4945 Python: after a shell run held it against a Python one" "$T0"

# A whole Python run resumes what a shell run kept, as a shell run would.
reset_world; setup_first; : > "$FAKE_LOG"
runs=$((runs + 1))
pout="$(GHA_RUN="py$runs" GH_ALLOWANCE_NOW="$T0" python3 -B "$WORKDIR/py-reader.py" "$DIR/lib" "" "" 2>&1)"; prc=$?
check_eq "#4945 Python: a Python run resumes the shell run's checkpoint and asks only for z" "0|open resumed=yes kept=2|api z" "$prc|${pout%%$'\n'*}|$(cat "$FAKE_LOG")"
check "#4945 Python: ... printing every answer" $'["x"]\n["y"]\n["z"]\nended' "$pout"

echo
cat "$WORKDIR/kill-counts"
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
