#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ skills/ mods/
# Tests for lib/fifo-gate.sh and lib/fifo-gate-scan.py (claude-config#5000): the one way a suite
# holds a process at a named pipe, and the scan that fails a suite whose own shell goes around it.
# First the fault, reproduced in the plain shape: on macOS bash 3.2 a child ending while a shell
# waits to open a pipe makes the open fail, and the gate is left unopened. Then the helper: no open
# waits, every wait ends at the hang ceiling naming its step, and a six process exchange completes
# with a child ending in the middle of it. Then the keeper every pipe is made with (claude-config#5036):
# an open by anybody returns, and a wait nothing answers ends at the pipe's limit; and its second
# name for an unheld pipe (claude-config#5053), which lets a wait there go once the suite removes
# the pipe. Then the scan, on probes and on the real tree.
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
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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
#    The reader that comes afterwards waits at a gate nobody will open. The gate is made unheld,
#    which leaves it a plain pipe until its limit.
# =================================================================================================
V="$WORKDIR/plain"; mkdir -p "$V"
cat > "$V/run.sh" <<'EOF'
W="$1"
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
  fifo_gate_make --unheld "$V/g1" "$V/tick"
  /bin/bash "$V/run.sh" "$V" 2> "$V/err" &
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
out="$( { HANG_S=2 fifo_gate_wait "$WORKDIR/never" "the first gate" 2>/dev/null; wall_begin fifo-second-gate; HANG_S=30 fifo_gate_wait "$WORKDIR/never" "the second gate"; wall_within 3 30 2>&3; echo "within-rc $? $WALL_SAID"; } 3>&2 2>&1)"
check "#5000 a wait after a failed one gets one second, not the ceiling, and names the gate that failed" "the second gate: nothing came through '$WORKDIR/never' within 1s, the wait given once an earlier gate (the first gate) had failed" "$out"
took="${out##*within-rc }"
check_eq "#5000 and it ends within a few seconds, far short of its own 30 s ceiling" "yes" "$([ "${took%% *}" = 0 ] && echo yes || echo "no, ${took#* }")"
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

# A process that waits before anything is said reads what is said later, and a line said into an
# unheld pipe nobody holds is not kept for a later reader.
fifo_gate_make --unheld "$WORKDIR/late"
fifo_gate_hold 7 "$WORKDIR/late" "holding the late pipe"
bash -c '. "$1"; . "$2"; fifo_gate_wait "$3" "the early reader" && printf "%s" "$FIFO_GATE_LINE" > "$4"' _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/late" "$WORKDIR/late.got" &
early=$!
fifo_gate_say 7 "the late line" "said later"
wait "$early"
fifo_gate_drop 7
check_eq "#5000 a reader waiting first reads the line said later" "said later" "$(cat "$WORKDIR/late.got" 2>/dev/null)"
out="$(fifo_gate_say "$WORKDIR/late" "said to nobody" "lost" 2>&1)"; rc=$?
check_eq "#5000 a line said by path into an unheld pipe nobody holds fails, naming the step, rather than being lost quietly" \
  "1|fifo gate: said to nobody: nobody holds '$WORKDIR/late' open to read, so the line would have been lost" "$rc|$out"
out="$(FIFO_GATE_FAILED="" HANG_S=1 fifo_gate_wait "$WORKDIR/late" "the reader after" 2>&1)"; rc=$?
check_eq "#5000 and nothing is left in the pipe for a later reader" "1" "$rc"

# =================================================================================================
# 4b. A process let go at a gate is waited for with the same ceiling: one that ends gives its own
#     status, and one that never ends (here a plain read of a pipe nobody writes, with a child of
#     its own) is stopped with everything it started, the step named.
# =================================================================================================
# A short ceiling is given in front of a reap, for that one call, only where the reap is meant to
# reach it; a reap the passing case ends keeps the hang ceiling, so load cannot fail it (#5396).
bash -c 'exit 3' &
ends=$!
FIFO_GATE_FAILED=""
fifo_gate_reap "$ends" "a process that ends"; rc=$?
check_eq "#5000 reaping a process that ends gives its own status" "3" "$rc"
fifo_gate_make "$WORKDIR/stuck"
bash -c 'sleep 120 & echo "$!" > "$2"; read -r _ < "$1"' _ "$WORKDIR/stuck" "$WORKDIR/stuck.kid" 2>/dev/null &
stuck=$!
hang_wait '[ -s "$WORKDIR/stuck.kid" ]'
kid="$(cat "$WORKDIR/stuck.kid" 2>/dev/null)"
t0=$SECONDS
HANG_S=1 fifo_gate_reap "$stuck" "a process stuck at a pipe" 2> "$WORKDIR/reap.err"; rc=$?
took=$((SECONDS - t0))
check_eq "#5000 reaping a process that never ends fails at the ceiling, naming the step" \
  "124|fifo gate: a process stuck at a pipe: process $stuck had not ended within 1s, so it was stopped with everything it started" \
  "$rc|$(cat "$WORKDIR/reap.err")"
# What it ends short of is the hang ceiling it would have waited without that one: a bound of a few
# seconds is one a loaded Mac reaches with nothing broken (#5396).
check_eq "#5000 and it ends at that ceiling, short of the hang ceiling" "yes" "$([ "$took" -lt "$HANG_S" ] && echo yes || echo "no, $took s")"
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
  "$rc|$(cat "$WORKDIR/reap.err")|$([ "$took" -lt "$HANG_S" ] && echo yes || echo "no, $took s")"
out="$(fifo_gate_reap "" "a reap with no process" 2>&1)"; rc=$?
check_eq "#5000 a reap takes a process id" "1|fifo gate: a reap with no process: reap takes a process id, not ''" "$rc|$out"

# =================================================================================================
# 4c. The keeper (#5036). A pipe the helper makes is held open by a keeper from before the make
#     returns, so a plain open of it by anybody returns at once, a line said before its reader came
#     is still there, and a read nothing answers ends at the pipe's limit, when the keeper closes
#     the pipe and removes it. An unheld pipe keeps a plain pipe's waits, which the keeper ends at
#     the same limit. A keeper ends with its pipe or with the shell that made it, and keeps nothing
#     of its maker's open.
# =================================================================================================
FIFO_GATE_FAILED=""
keeper_of(){ local all; all="$(pgrep -f "fifo-gate-keeper.py make .*$1" 2>/dev/null)"; printf '%s\n' "${all%%$'\n'*}"; }
# waiter <r|w> <pipe> <said>, only ever started in the background: the background shell becomes a
# process that waits to open the pipe, to read or to write, and writes how it ended to <said>. It
# makes <said>.at just before the open. in_open <pid> <said> waits until that file is there and the
# process sleeps, which nothing after the file but the open makes it do: a removal or a stop that
# came before the open would leave the open nothing to wait at, and test nothing. It also returns
# once <said> is written, an open that did not wait, so the case judges it rather than a ceiling.
waiter(){
  exec python3 -c 'import os, sys
side, pipe, said = sys.argv[1:4]
os.close(os.open(said + ".at", os.O_CREAT | os.O_WRONLY, 0o600))
try:
    fd = os.open(pipe, os.O_RDONLY if side == "r" else os.O_WRONLY)
    if side == "r":
        while os.read(fd, 4096):
            pass
    else:
        try:
            os.write(fd, b"x\n")
        except OSError:
            pass
    os.close(fd)
    ended = "the reader ended 0" if side == "r" else "the writer ended"
except OSError as e:
    ended = "the open failed: " + e.strerror
with open(said, "w") as fh:
    fh.write(ended + "\n")' "$@"
}
in_open(){
  local pid="$1" said="$2" at="$2.at"
  hang_wait '[ -e "$at" ] && { [ -e "$said" ] || case "$(ps -o stat= -p "$pid" 2>/dev/null)" in S*) true ;; *) false ;; esac; }' 0.02
}
# before_limit <t0> <limit>: whether a pipe made after SECONDS read <t0> cannot yet have reached its
# limit of <limit> seconds. SECONDS counts whole seconds, so the time since <t0> is less than its
# count plus one. A case whose other side came only once the limit may have passed measured load,
# not the keeper, and says so as unmeasured rather than failing (#5396).
before_limit(){ [ $(( SECONDS - $1 + 1 )) -le "$2" ]; }
# ends_in <log>: how each pipe in a keeper's FIFO_GATE_LOG ended and its path, "<ended> <path>" a
# line, joined by |. Which end let a wait go is read here, never from how soon it came (#5396).
ends_in(){ awk -F '\t' '{ printf "%s%s %s", (NR > 1 ? "|" : ""), $4, $5 }' "$1" 2>/dev/null; }
fifo_gate_make "$WORKDIR/held"
bash -c 'exec 3> "$1"' _ "$WORKDIR/held" 2>/dev/null &
opener=$!
# The pipe still standing after the reap is what says the open returned at once: an open that waited
# is let go only at the pipe's limit, which removes it. A short ceiling here would judge the Mac's
# speed instead (#5396).
fifo_gate_reap "$opener" "a plain open to write of a held pipe" 2>/dev/null; rc=$?
check_eq "#5036 a plain open to write of a pipe the helper made returns at once, with no other side there" "0|standing" \
  "$rc|$([ -p "$WORKDIR/held" ] && echo standing || echo "gone, so the open was let go at the pipe's limit")"
bash -c 'exec 3< "$1"' _ "$WORKDIR/held" 2>/dev/null &
opener=$!
fifo_gate_reap "$opener" "a plain open to read of a held pipe" 2>/dev/null; rc=$?
check_eq "#5036 and so does a plain open to read" "0|standing" \
  "$rc|$([ -p "$WORKDIR/held" ] && echo standing || echo "gone, so the open was let go at the pipe's limit")"
FIFO_GATE_FAILED=""
fifo_gate_say "$WORKDIR/held" "a line said before its reader came" "kept for you" 2>/dev/null; rc=$?
out="$(fifo_gate_wait "$WORKDIR/held" "the reader that came later" 2>&1; printf '%s' "$FIFO_GATE_LINE")"
check_eq "#5036 a line said into a held pipe before any reader came is there for the reader" "0|kept for you" "$rc|$out"
# The limit is the hang ceiling as it stood when the pipe was made, counted from then.
HANG_S=2 fifo_gate_make "$WORKDIR/ends"
bash -c 'read -r _ < "$1"; echo "the read ended $?" > "$2"' _ "$WORKDIR/ends" "$WORKDIR/ends.said" 2>/dev/null &
reader=$!
fifo_gate_reap "$reader" "a plain read of a held pipe nobody writes" 2>/dev/null; rc=$?
check_eq "#5036 a plain read nothing answers ends at the pipe's limit: the reader ends by itself, on end of file" \
  "0|the read ended 1" "$rc|$(cat "$WORKDIR/ends.said" 2>/dev/null)"
hang_wait '[ ! -e "$WORKDIR/ends" ]'; gone=$?
check_eq "#5036 and the pipe is removed at its limit, so a later open finds none to wait at" "0" "$gone"
FIFO_GATE_FAILED=""
# Unheld: both opens wait, as they do at a plain pipe, and both are let go at the limit. An open
# asleep with nothing said is one that waits; the limit counts from the make, so a case whose opens
# came only once it may have passed measured load and says so as unmeasured (#5396).
t0=$SECONDS
HANG_S=3 fifo_gate_make --unheld "$WORKDIR/u.read" "$WORKDIR/u.write"
waiter r "$WORKDIR/u.read" "$WORKDIR/u.read.said" 2>/dev/null &
ureader=$!
waiter w "$WORKDIR/u.write" "$WORKDIR/u.write.said" 2>/dev/null &
uwriter=$!
in_open "$ureader" "$WORKDIR/u.read.said"
in_open "$uwriter" "$WORKDIR/u.write.said"
early="$([ -e "$WORKDIR/u.read.said" ] && echo "the reader's open returned" || echo waits)|$([ -e "$WORKDIR/u.write.said" ] && echo "the writer's open returned" || echo waits)"
if before_limit "$t0" 3; then
  check_eq "#5036 an open of an unheld pipe waits for the other side, to read and to write" "waits|waits" "$early"
  fifo_gate_reap "$ureader" "a reader waiting to open an unheld pipe" 2>/dev/null; rc=$?
  fifo_gate_reap "$uwriter" "a writer waiting to open an unheld pipe" 2>/dev/null; wrc=$?
  check_eq "#5036 and at the pipe's limit the waiting reader is let go, to an end of file" "0|the reader ended 0" "$rc|$(cat "$WORKDIR/u.read.said" 2>/dev/null)"
  check_eq "#5036 and the waiting writer is let go too, ending by itself" "0|the writer ended" "$wrc|$(cat "$WORKDIR/u.write.said" 2>/dev/null)"
else
  echo "SUITE-PART-UNMEASURED whether opens of an unheld pipe wait and are let go at its limit, because they came only once its 3 s limit could have passed"
  kill -KILL "$ureader" "$uwriter" 2>/dev/null; wait "$ureader" "$uwriter" 2>/dev/null
fi
hang_wait '[ ! -e "$WORKDIR/u.read" ] && [ ! -e "$WORKDIR/u.write" ]'; gone=$?
check_eq "#5036 and both unheld pipes are removed at their limit" "0" "$gone"
FIFO_GATE_FAILED=""
if [ "$(uname -s)" != Darwin ]; then
  echo "SUITE-PART-UNMEASURED whether a reader is let go wherever the keeper's close lands in its waking (#5909), because the rounds read a process's state the macOS way"
else
  mkdir -p "$WORKDIR/rounds"
  fifo_gate_make --unheld "$WORKDIR/u.read"
  out="$(env -u FIFO_GATE_LOG python3 -I -B -c 'import ctypes, os, runpy, select, signal, struct, sys, time
libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
keeper = runpy.run_path(sys.argv[1])
keep = keeper["keep"]
folder, ceiling, rounds, made = sys.argv[2], int(sys.argv[3]) // 2, int(sys.argv[4]), sys.argv[5]
unwaited = "the reader never waited in its open"
base = os.path.join(folder, "base")
os.link(made, base)
ident = keeper["identity"](base)
keep.__globals__["TICK"] = 0.001
hold_back = [0.0]
close, unlink = os.close, os.unlink

def late_close(fd):
    until = time.perf_counter() + hold_back[0]
    while time.perf_counter() < until:
        pass
    close(fd)

def waits(pid):
    thread = (ctypes.c_uint64 * 1)()
    info = ctypes.create_string_buffer(112)
    if libproc.proc_pidinfo(pid, 6, ctypes.c_uint64(0), thread, 8) <= 0:
        return False
    if libproc.proc_pidinfo(pid, 5, ctypes.c_uint64(thread[0]), info, 112) <= 0:
        return False
    return struct.unpack_from("i", info, 24)[0] == 3

def read_to_the_end(pipe, heard, says):
    try:
        signal.alarm(4 * ceiling)
        close(heard)
        null = os.open(os.devnull, os.O_RDWR)
        for fd in (0, 1, 2):
            os.dup2(null, fd)
        os.write(says, b"r")
        fd = os.open(pipe, os.O_RDONLY)
        while os.read(fd, 64):
            pass
        os.write(says, b"e")
    finally:
        os._exit(0)

def said(heard):
    return os.read(heard, 1) if select.select([heard], [], [], ceiling)[0] else b""

def one_round(i):
    pipe, link = os.path.join(folder, "p%d" % i), os.path.join(folder, "k1-%08x.0" % i)
    os.link(base, pipe)
    os.link(base, link)
    heard, says = os.pipe()
    reader = os.fork()
    if reader == 0:
        read_to_the_end(pipe, heard, says)
    try:
        close(says)
        until = time.monotonic() + ceiling
        waited = said(heard) == b"r" and waits(reader)
        while not waited and time.monotonic() < until and not select.select([heard], [], [], 0)[0]:
            waited = waits(reader)
        if not waited:
            return unwaited
        hold_back[0] = (i % 120) * 0.5e-6
        removed = []
        os.close, os.unlink = late_close, removed.append
        try:
            keep([[pipe, ident, None, link]], "unheld", 0, os.getpid(), None)
        finally:
            os.close, os.unlink = close, unlink
        if sorted(set(removed)) != sorted([pipe, link]):
            return "the names removed were %s" % removed
        for name in set(removed):
            unlink(name)
        if said(heard) != b"e":
            return "the reader was still waiting %d s after the keeper let go" % ceiling
    finally:
        try:
            os.kill(reader, signal.SIGKILL)
        except OSError:
            pass
        os.waitpid(reader, 0)
        close(heard)

for i in range(rounds):
    wrong = one_round(i)
    if wrong:
        print("unmeasured" if wrong == unwaited and not os.path.exists(made) else "round %d: %s" % (i, wrong))
        break
else:
    print("every reader ended")' \
    "$DIR/lib/fifo-gate-keeper.py" "$WORKDIR/rounds" "$HANG_S" 3000 "$WORKDIR/u.read" 2>&1)"
  if [ "$out" = unmeasured ]; then
    echo "SUITE-PART-UNMEASURED whether a reader is let go wherever the keeper's close lands in its waking (#5909), because the rounds outlasted the limit of the pipe they share"
  else
    check_eq "#5909 a reader waiting in its open is let go wherever in its waking the keeper's close lands" "every reader ended" "$out"
  fi
  rm -f "$WORKDIR/u.read"
fi
FIFO_GATE_FAILED=""
mkdir -p "$WORKDIR/lingers"
fifo_gate_make --unheld "$WORKDIR/u.read" "$WORKDIR/u.write"
lingering(){
  env -u FIFO_GATE_LOG python3 -I -B -c 'import os, runpy, sys
keeper = runpy.run_path(sys.argv[1])
folder, case = os.path.join(sys.argv[2], sys.argv[5]), sys.argv[5]
os.mkdir(folder)
first, second = os.path.join(folder, "first"), os.path.join(folder, "second")
os.link(sys.argv[3], first)
os.link(sys.argv[4], second)
lingers = os.open(first, os.O_RDONLY | os.O_NONBLOCK)
identity, opened, real_open, real_unlink = keeper["identity"], [], os.open, os.unlink

class Clock:
    now = 1000.0
    at_sleep = None
    def time(self):
        return self.now
    monotonic = time
    def sleep(self, seconds):
        self.now += seconds
        if self.at_sleep:
            self.at_sleep, act = None, self.at_sleep
            act()

clock = Clock()
keeper["keep"].__globals__["time"] = clock
if case == "sweep":
    left = os.path.join(folder, "left")
    os.mkdir(left)
    with open(os.path.join(left, "k1-00000000.lock"), "wb") as fh:
        fh.write(keeper["record_bytes"](os.getpid(), 1, [first + ".gone", first + ".gone.too"], None))
    for name in ("k1-00000000.0", "k1-00000000.1"):
        os.link(first, os.path.join(left, name))
    clock.now = began = 1100.0
    keeper["sweep"](left)
    print("%s, %s" % ("under 2 s" if clock.now - began < 2 else "%d s" % (clock.now - began), os.listdir(left) or "nothing left"))
elif case == "remade":
    remade = identity(second)
    def swap():
        real_unlink(first)
        os.link(second, first)
        os.open = lambda path, *rest: opened.append(path) or real_open(path, *rest)
    clock.at_sleep = swap
    keeper["keep"]([[first, identity(first), None, None]], "unheld", 0, os.getpid(), None)
    print("%s, %s" % ("never opened" if first not in opened else "opened %d times" % opened.count(first),
                      "still there" if identity(first) == remade else "removed"))
else:
    removed = []
    def unlink(path):
        removed.append(os.path.basename(path))
        real_unlink(path)
    os.unlink = unlink
    keeper["keep"]([[path, identity(path), None, None] for path in (first, second)], "unheld", 0, os.getpid(), None)
    print(" then ".join(removed))' \
    "$DIR/lib/fifo-gate-keeper.py" "$WORKDIR/lingers" "$WORKDIR/u.read" "$WORKDIR/u.write" "$1" 2>&1
}
check_eq "#5909 a make waits under 2 s in all for readers that linger at a killed keeper's pipes" "under 2 s, nothing left" "$(lingering sweep)"
check_eq "#5909 a pipe made again at a path the keeper still looks at is never opened or removed by it" "never opened, still there" "$(lingering remade)"
check_eq "#5909 a reader lingering at one pipe at the limit does not hold up the next" "second then first" "$(lingering limit)"
rm -f "$WORKDIR/u.read" "$WORKDIR/u.write"
# A keeper leaves a pipe that was removed, and whatever was put at its path since.
fifo_gate_make "$WORKDIR/swap"
keeper="$(keeper_of "$WORKDIR/swap")"
rm -f "$WORKDIR/swap"; cp "$WORKDIR/plain-file" "$WORKDIR/swap"
hang_wait '! kill -0 "$keeper" 2>/dev/null'; gone=$?
check_eq "#5036 a keeper whose pipe was removed ends, and leaves what was put at that path since alone" \
  "found|0|x" "$([ -n "$keeper" ] && echo found || echo "no keeper was found")|$gone|$(cat "$WORKDIR/swap" 2>/dev/null)"
# A pipe ends with the shell that made it.
bash -c '. "$1"; . "$2"; fifo_gate_make "$3" && [ -p "$3" ]' _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/owned"; rc=$?
hang_wait '[ ! -e "$WORKDIR/owned" ]'; gone=$?
check_eq "#5036 a pipe is made, and is removed once the shell that made it has gone" "0|0" "$rc|$gone"
# A keeper that kept its maker's output would hold this capture open until the pipe's limit, which
# removes the pipe, so the pipe still standing once the capture returns is what says it kept none. A
# count of seconds here would judge the Mac's speed instead (#5396).
out="$(fifo_gate_make "$WORKDIR/captured" 2>&1; echo made)"
check_eq "#5036 a make inside a capture returns at once: the keeper keeps none of its maker's output open" \
  "made|standing" "$out|$([ -p "$WORKDIR/captured" ] && echo standing || echo "gone, so the capture lasted the pipe's whole limit")"
fifo_gate_make --unheld "$WORKDIR/u.fd"
fifo_gate_hold 5 "$WORKDIR/u.fd" "holding a pipe while another is made"
fifo_gate_make "$WORKDIR/beside"
fifo_gate_drop 5
out="$(fifo_gate_say "$WORKDIR/u.fd" "said once the hold was dropped" 2>&1)"; rc=$?
check_eq "#5036 a keeper keeps no descriptor its maker held" \
  "1|fifo gate: said once the hold was dropped: nobody holds '$WORKDIR/u.fd' open to read, so the line would have been lost" "$rc|$out"
# A make that fails on one path leaves no pipe behind without a keeper.
out="$(fifo_gate_make "$WORKDIR/first-of-two" "$WORKDIR/plain-file" 2>&1)"; rc=$?
check_eq "#5036 a make that fails on its second path removes the pipe it had made for its first" \
  "1|fifo gate: could not make the pipe '$WORKDIR/plain-file'|gone" "$rc|$out|$([ -e "$WORKDIR/first-of-two" ] && echo there || echo gone)"
# How long each pipe lived against its limit is written where FIFO_GATE_LOG says.
FIFO_GATE_LOG="$WORKDIR/keeper.log" HANG_S=1 fifo_gate_make "$WORKDIR/logged"
hang_wait '[ -s "$WORKDIR/keeper.log" ]'
check "#5036 with FIFO_GATE_LOG the keeper writes each pipe's limit, what ended it and its path" \
  "$(printf '\t1\tlimit\t%s' "$WORKDIR/logged")" "$(cat "$WORKDIR/keeper.log" 2>/dev/null)"
check_eq "#5036 after whether it was held, and the seconds it lived" "held, for its limit or more" \
  "$(awk -F '\t' 'NR == 1 { printf "%s, %s", $1, ($2 >= 1 ? "for its limit or more" : "for " $2 " s") }' "$WORKDIR/keeper.log" 2>/dev/null)"

# =================================================================================================
# 4d. An unheld pipe's second name (#5053). The keeper links each unheld pipe into a folder of its
#     own, so it still reaches a wait there once the suite has removed the pipe: the wait is let go
#     within a tick of the last other name going, and the keeper ends once no reader is left at the
#     pipe, or SETTLE_S seconds later. A renamed
#     pipe still has a name, so it is kept to its limit. A pipe the keeper cannot link keeps the old
#     way and says so in FIFO_GATE_LOG. A keeper killed outright leaves its names behind, and the
#     next make lets their waits go and removes them.
# =================================================================================================
FIFO_GATE_FAILED=""
KDIR="$WORKDIR/keepers"
export FIFO_GATE_KEEPER_DIR="$KDIR"
in_kdir(){ find "$KDIR" -mindepth 1 "$@" 2>/dev/null | wc -l | tr -d ' '; }
# Files of other tools in the keeper's folder are not the keeper's, whatever they are named.
mkdir -p "$KDIR" && chmod 700 "$KDIR"
printf 'held by another tool\n' > "$KDIR/other-tool.lock"
printf 'held by another tool\n' > "$KDIR/.other-tool.lock.tmp"
touch -t 202001010000 "$KDIR/.other-tool.lock.tmp"
FIFO_GATE_LOG="$WORKDIR/gone.log" fifo_gate_make --unheld "$WORKDIR/u.gone.read" "$WORKDIR/u.gone.write"
fifo_gate_make "$WORKDIR/held.beside"
check_eq "#5053 a sweep leaves another tool's lock and a stale file of its own name alone" \
  "held by another tool|held by another tool" \
  "$(cat "$KDIR/other-tool.lock" 2>/dev/null || echo removed)|$(cat "$KDIR/.other-tool.lock.tmp" 2>/dev/null || echo removed)"
rm -f "$KDIR/other-tool.lock" "$KDIR/.other-tool.lock.tmp"
check_eq "#5053 the keeper's folder is this user's alone" "700" "$(stat -c '%a' "$KDIR" 2>/dev/null || stat -f '%Lp' "$KDIR" 2>/dev/null)"
check_eq "#5053 and holds a second name for each unheld pipe and none for a held one" "2" "$(in_kdir -type p)"
keeper="$(keeper_of "$WORKDIR/u.gone.read")"
waiter r "$WORKDIR/u.gone.read" "$WORKDIR/u.gone.read.said" 2>/dev/null &
greader=$!
waiter w "$WORKDIR/u.gone.write" "$WORKDIR/u.gone.write.said" 2>/dev/null &
gwriter=$!
in_open "$greader" "$WORKDIR/u.gone.read.said"; ropen=$?
in_open "$gwriter" "$WORKDIR/u.gone.write.said"; wopen=$?
check_eq "#5053 a reader and a writer wait in their opens of unheld pipes while the pipes stand" "0|0|waits" \
  "$ropen|$wopen|$([ -e "$WORKDIR/u.gone.read.said" ] || [ -e "$WORKDIR/u.gone.write.said" ] && echo "an open returned" || echo waits)"
# What let each wait go is read from the keeper's own log, never from how soon it came: every wait
# below keeps the hang ceiling, so a loaded Mac cannot fail it, and a wait held to the pipes' limit
# is told apart by the log saying limit, not removed (#5396).
rm -f "$WORKDIR/u.gone.read" "$WORKDIR/u.gone.write"
hang_wait '[ -e "$WORKDIR/u.gone.read.said" ] && [ -e "$WORKDIR/u.gone.write.said" ]' 0.02
fifo_gate_reap "$greader" "a reader at a removed unheld pipe" 2>/dev/null; rc=$?
fifo_gate_reap "$gwriter" "a writer at a removed unheld pipe" 2>/dev/null; wrc=$?
check_eq "#5053 the reader to an end of file and the writer ending by itself" "0|the reader ended 0|0|the writer ended" \
  "$rc|$(cat "$WORKDIR/u.gone.read.said" 2>/dev/null)|$wrc|$(cat "$WORKDIR/u.gone.write.said" 2>/dev/null)"
hang_wait '! kill -0 "$keeper" 2>/dev/null'; kend=$?
check_eq "#5053 and the keeper ends at the removal, as it did before, leaving nothing in its folder" \
  "found|0|0" "$([ -n "$keeper" ] && echo found || echo "no keeper was found")|$kend|$(in_kdir)"
check_eq "#5053 once the suite removes the pipes, both are let go by the removal, not at their limit" \
  "removed $WORKDIR/u.gone.read|removed $WORKDIR/u.gone.write" "$(ends_in "$WORKDIR/gone.log")"
FIFO_GATE_FAILED=""
# A pipe made again while it stands has two keepers and two second names; removing it lets the
# wait go and ends both.
FIFO_GATE_LOG="$WORKDIR/twice.log" fifo_gate_make --unheld "$WORKDIR/u.twice"
FIFO_GATE_LOG="$WORKDIR/twice.log" fifo_gate_make --unheld "$WORKDIR/u.twice"
keepers="$(pgrep -f "fifo-gate-keeper.py make .*$WORKDIR/u.twice" 2>/dev/null | wc -l | tr -d ' ')"
waiter r "$WORKDIR/u.twice" "$WORKDIR/u.twice.said" 2>/dev/null &
twreader=$!
in_open "$twreader" "$WORKDIR/u.twice.said"
rm -f "$WORKDIR/u.twice"
fifo_gate_reap "$twreader" "a reader at a pipe made twice, removed" 2>/dev/null; rc=$?
hang_wait '[ -z "$(pgrep -f "fifo-gate-keeper.py make .*$WORKDIR/u.twice" 2>/dev/null)" ]'; kend=$?
check_eq "#5053 a pipe made twice is let go at its removal, and both its keepers end, leaving nothing" \
  "2|0|the reader ended 0|0|0|removed $WORKDIR/u.twice|removed $WORKDIR/u.twice" \
  "$keepers|$rc|$(cat "$WORKDIR/u.twice.said" 2>/dev/null)|$kend|$(in_kdir)|$(ends_in "$WORKDIR/twice.log")"
FIFO_GATE_FAILED=""
# A renamed pipe still has a name, so its wait stands until the limit, when the keeper ends it
# through its own name and leaves the other. That the rename let nothing go is read from the
# keeper's log, which says limit, not removed; a window of seconds would race the pipe's short
# limit, which this code sets, on a loaded Mac (#5396).
t0=$SECONDS
FIFO_GATE_LOG="$WORKDIR/renamed.log" HANG_S=4 fifo_gate_make --unheld "$WORKDIR/u.renamed"
keeper="$(keeper_of "$WORKDIR/u.renamed")"
mv "$WORKDIR/u.renamed" "$WORKDIR/u.renamed.2"
waiter r "$WORKDIR/u.renamed.2" "$WORKDIR/u.renamed.said" 2>/dev/null &
rreader=$!
in_open "$rreader" "$WORKDIR/u.renamed.said"
if before_limit "$t0" 4; then
  check_eq "#5053 (the renamed pipe's keeper was found)" "found" "$([ -n "$keeper" ] && echo found || echo "no keeper was found")"
  fifo_gate_reap "$rreader" "a reader at a renamed unheld pipe" 2>/dev/null; rc=$?
  check_eq "#5053 and at its limit the wait is let go" "0|the reader ended 0" "$rc|$(cat "$WORKDIR/u.renamed.said" 2>/dev/null)"
  hang_wait '! kill -0 "$keeper" 2>/dev/null'; kend=$?
  check_eq "#5053 a renamed unheld pipe is kept: its wait stands and its keeper stays, to its limit" \
    "limit $WORKDIR/u.renamed" "$(ends_in "$WORKDIR/renamed.log")"
  check_eq "#5053 then the keeper ends, removing its own name and leaving the other" \
    "0|0|pipe" "$kend|$(in_kdir)|$([ -p "$WORKDIR/u.renamed.2" ] && echo pipe || echo gone)"
else
  echo "SUITE-PART-UNMEASURED whether a renamed unheld pipe is kept to its limit, because its reader came only once the pipe's 4 s limit could have passed"
  kill -KILL "$rreader" 2>/dev/null; wait "$rreader" 2>/dev/null
  hang_wait '! kill -0 "$keeper" 2>/dev/null'
  rm -f "$WORKDIR/u.renamed.2"
fi
FIFO_GATE_FAILED=""
# A keeper told to stop lets its waits go first.
FIFO_GATE_LOG="$WORKDIR/term.log" fifo_gate_make --unheld "$WORKDIR/u.term"
keeper="$(keeper_of "$WORKDIR/u.term")"
waiter r "$WORKDIR/u.term" "$WORKDIR/u.term.said" 2>/dev/null &
treader=$!
in_open "$treader" "$WORKDIR/u.term.said"
kill -TERM "$keeper" 2>/dev/null
fifo_gate_reap "$treader" "a reader at the pipe of a keeper told to stop" 2>/dev/null; rc=$?
hang_wait '! kill -0 "$keeper" 2>/dev/null'
check_eq "#5053 a keeper stopped with TERM lets the wait go, removes the pipe and leaves nothing in its folder" \
  "found|0|the reader ended 0|gone|0|signal $WORKDIR/u.term" \
  "$([ -n "$keeper" ] && echo found || echo "no keeper was found")|$rc|$(cat "$WORKDIR/u.term.said" 2>/dev/null)|$([ -e "$WORKDIR/u.term" ] && echo there || echo gone)|$(in_kdir)|$(ends_in "$WORKDIR/term.log")"
FIFO_GATE_FAILED=""
# A keeper killed outright leaves its names and its lock. The next make, of any pipe, lets go a
# wait whose last other name is gone, and leaves one whose pipe still stands inside its limit. The
# line it writes goes to the killed keeper's log, not to the log of the make that swept.
export FIFO_GATE_LOG="$WORKDIR/sweep.log"
fifo_gate_make --unheld "$WORKDIR/u.killed" "$WORKDIR/u.killed.named"
keeper="$(keeper_of "$WORKDIR/u.killed")"
waiter r "$WORKDIR/u.killed" "$WORKDIR/u.killed.said" 2>/dev/null &
kreader=$!
in_open "$kreader" "$WORKDIR/u.killed.said"
waiter r "$WORKDIR/u.killed.named" "$WORKDIR/u.killed.named.said" 2>/dev/null &
nreader=$!
in_open "$nreader" "$WORKDIR/u.killed.named.said"
kill -9 "$keeper" 2>/dev/null
hang_wait '! kill -0 "$keeper" 2>/dev/null'
rm -f "$WORKDIR/u.killed"
window_wait 1 '[ -e "$WORKDIR/u.killed.said" ]'; stranded=$?
check_eq "#5053 a wait at a killed keeper's removed pipe stands until the next make" "ran out" "$([ "$stranded" = 1 ] && echo "ran out" || echo "met within the window")"
check_eq "#5053 and the killed keeper, once found, left both its names" "found|2" \
  "$([ -n "$keeper" ] && echo found || echo "no keeper was found")|$(in_kdir -type p)"
FIFO_GATE_LOG="$WORKDIR/sweeper.log" fifo_gate_make "$WORKDIR/after.kill"
fifo_gate_reap "$kreader" "a reader at a killed keeper's removed pipe" 2>/dev/null; rc=$?
check_eq "#5053 the next make lets that wait go" "0|the reader ended 0" "$rc|$(cat "$WORKDIR/u.killed.said" 2>/dev/null)"
check "#5053 and writes it to the killed keeper's FIFO_GATE_LOG as swept" "$(printf '\tswept\t%s' "$WORKDIR/u.killed")" "$(cat "$WORKDIR/sweep.log" 2>/dev/null)"
check_eq "#5053 and nothing to the log of the make that swept" "0" "$(cat "$WORKDIR/sweeper.log" 2>/dev/null | grep -c swept)"
window_wait 1 '[ -e "$WORKDIR/u.killed.named.said" ]'; stood=$?
check_eq "#5053 while a wait at a pipe that still stands, inside its limit, is left" "ran out" "$([ "$stood" = 1 ] && echo "ran out" || echo "met within the window")"
check_eq "#5053 with its second name kept" "1" "$(in_kdir -type p)"
rm -f "$WORKDIR/u.killed.named"
fifo_gate_make "$WORKDIR/after.kill.2"
fifo_gate_reap "$nreader" "a reader at a killed keeper's pipe removed later" 2>/dev/null; rc=$?
check_eq "#5053 until it is removed, when the make after that lets it go and nothing of the killed keeper is left" \
  "0|the reader ended 0|0" "$rc|$(cat "$WORKDIR/u.killed.named.said" 2>/dev/null)|$(in_kdir)"
FIFO_GATE_FAILED=""
# A killed keeper's pipe made by a path relative to its maker's folder is ended by its own name
# when the sweep runs in another folder. Its owner is a shell that waits until it is stopped, so
# the pipe's end can be brought on without waiting out its limit. Its log is named relative to
# its folder too, and the swept line goes to that file, not to one of that name where the sweep runs.
export FIFO_GATE_LOG="$WORKDIR/relative-sweeper.log"
mkdir -p "$WORKDIR/rel" "$WORKDIR/elsewhere"
# The keeper is looked for only once the make has returned: until then the process that forks it is
# running too, under the same command line, and on a loaded Mac the look found that one, which ends
# at once, so the kill missed the keeper and the owner's end ended it instead of the sweep. It is
# looked for by its owner too, since the relative path alone names another run's keeper (#5396).
bash -c 'cd "$3" && . "$1" && . "$2" && FIFO_GATE_LOG=relative.log fifo_gate_make --unheld u.relative && : > "$4" && exec sleep 600' _ \
  "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/rel" "$WORKDIR/rel.made" 2>/dev/null &
relowner=$!
hang_wait '[ -e "$WORKDIR/rel.made" ] && [ -n "$(keeper_of " $relowner .*u.relative")" ]'
keeper="$(keeper_of " $relowner .*u.relative")"
waiter r "$WORKDIR/rel/u.relative" "$WORKDIR/u.relative.said" 2>/dev/null &
relreader=$!
in_open "$relreader" "$WORKDIR/u.relative.said"
kill -9 "$keeper" 2>/dev/null
hang_wait '! kill -0 "$keeper" 2>/dev/null'
kill "$relowner" 2>/dev/null
fifo_gate_reap "$relowner" "the shell that made a pipe by a relative path" 2>/dev/null
( cd "$WORKDIR/elsewhere" && fifo_gate_make "$WORKDIR/after.relative" )
fifo_gate_reap "$relreader" "a reader at a killed keeper's pipe made by a relative path" 2>/dev/null; rc=$?
check_eq "#5053 a killed keeper's pipe made by a relative path is let go and removed by a sweep run in another folder" \
  "found|0|the reader ended 0|gone|0" \
  "$([ -n "$keeper" ] && echo found || echo "no keeper was found")|$rc|$(cat "$WORKDIR/u.relative.said" 2>/dev/null)|$([ -e "$WORKDIR/rel/u.relative" ] && echo there || echo gone)|$(in_kdir)"
# The whole path is the one the maker's folder resolves to, links in it followed.
check "#5053 and the swept line names it by its whole path" "$(printf '\tswept\t%s' "$(cd "$WORKDIR/rel" && pwd -P)/u.relative")" "$(cat "$WORKDIR/rel/relative.log" 2>/dev/null)"
check_eq "#5053 and goes to the log its maker named by a relative path, not to that name where the sweep ran" "absent" \
  "$([ -e "$WORKDIR/elsewhere/relative.log" ] && echo "written in the sweep's folder" || echo absent)"
FIFO_GATE_FAILED=""
# A pipe the keeper cannot link, here because every link is refused as across devices, is made
# and kept the old way, and the log says why. The stand in python3 runs the real keeper with
# os.link refusing.
export FIFO_GATE_LOG="$WORKDIR/unlinkable.log"
mkdir -p "$WORKDIR/across-bin"
printf '%s\n' '#!/usr/bin/env bash' \
  'exec "$REAL_PYTHON3" -I -c '"'"'import errno, os, runpy, sys' \
  'def across(*a, **k): raise OSError(errno.EXDEV, os.strerror(errno.EXDEV))' \
  'os.link = across' \
  'sys.argv = sys.argv[1:]' \
  'runpy.run_path(sys.argv[0], run_name="__main__")'"'"' "${@:2}"' > "$WORKDIR/across-bin/python3"
chmod +x "$WORKDIR/across-bin/python3"
t0=$SECONDS
REAL_PYTHON3="$(command -v python3)" PATH="$WORKDIR/across-bin:$PATH" HANG_S=3 fifo_gate_make --unheld "$WORKDIR/u.nolink"; rc=$?
check_eq "#5053 a pipe the keeper cannot link is still made, with no second name" "0|pipe|0" \
  "$rc|$([ -p "$WORKDIR/u.nolink" ] && echo pipe || echo none)|$(in_kdir -type p)"
check "#5053 and FIFO_GATE_LOG says it was unlinkable" "$(printf '\tunlinkable\t%s' "$WORKDIR/u.nolink")" "$(cat "$WORKDIR/unlinkable.log" 2>/dev/null)"
waiter r "$WORKDIR/u.nolink" "$WORKDIR/u.nolink.said" 2>/dev/null &
lreader=$!
in_open "$lreader" "$WORKDIR/u.nolink.said"
if before_limit "$t0" 3; then
  fifo_gate_reap "$lreader" "a reader at a pipe the keeper could not link" 2>/dev/null; rc=$?
  hang_wait '[ ! -e "$WORKDIR/u.nolink" ]'; gone=$?
  check_eq "#5053 and its wait is ended at its limit by its path, as before" "0|the reader ended 0|0" \
    "$rc|$(cat "$WORKDIR/u.nolink.said" 2>/dev/null)|$gone"
else
  echo "SUITE-PART-UNMEASURED whether a wait at a pipe the keeper could not link is ended at its limit, because the reader came only once the pipe's 3 s limit could have passed"
  kill -KILL "$lreader" 2>/dev/null; wait "$lreader" 2>/dev/null
  hang_wait '[ ! -e "$WORKDIR/u.nolink" ]'
fi
FIFO_GATE_FAILED=""
FIFO_GATE_KEEPER_DIR="$WORKDIR/plain-file" HANG_S=1 fifo_gate_make --unheld "$WORKDIR/u.nofolder"; rc=$?
check_eq "#5053 a keeper folder that cannot be used makes no pipe fail, and is logged as unlinkable" "0|yes" \
  "$rc|$(grep -q "$(printf '\tunlinkable\t%s' "$WORKDIR/u.nofolder")" "$WORKDIR/unlinkable.log" 2>/dev/null && echo yes || echo no)"
unset FIFO_GATE_LOG
# A path is bytes, and one that is not UTF-8 reaches the keeper as a string holding a lone
# surrogate. The lock carries it as written and gives it back the same, so a sweep acts on the
# pipe that was made.
roundtrip="$(python3 -I -B -c 'import os, runpy, sys, tempfile
keeper = runpy.run_path(sys.argv[1])
path = "/a/b\udcff/u.pipe"
fd, name = tempfile.mkstemp(dir=sys.argv[2])
keeper["write_all"](fd, keeper["record_bytes"](4242, 5, [path], "/a/log\udcfe"))
os.lseek(fd, 0, 0)
record = keeper["read_record"](fd)
print("same" if record and record["paths"] == [path] and record["log"] == "/a/log\udcfe" else "changed: %r" % (record,))' \
  "$DIR/lib/fifo-gate-keeper.py" "$WORKDIR" 2>&1)"
check_eq "#5053 a path holding a byte that is not UTF-8 comes back from the lock as it went in" "same" "$roundtrip"
# With no folder named, the second name is kept in this user's own temp folder, whatever TMPDIR
# says, so a suite that points TMPDIR into a folder it removes does not remove that name with it.
# Where the system names no such folder, the keeper's own lookup falls back to the temp folder
# TMPDIR names, and the removal takes the second name with it.
mkdir -p "$WORKDIR/own-tmp"
own_folder="$(unset FIFO_GATE_KEEPER_DIR; TMPDIR="$WORKDIR/own-tmp" python3 -I -B -c 'import runpy, sys
print(runpy.run_path(sys.argv[1])["keeper_folder"]())' "$DIR/lib/fifo-gate-keeper.py" 2>/dev/null)"
case "$own_folder" in
  "")
    check_eq "#5053 the keeper names the folder it keeps second names in" "a folder" "nothing" ;;
  "$WORKDIR/own-tmp"/*)
    echo "SUITE-PART-UNMEASURED a wait at a pipe removed with the folder TMPDIR named, because this system names no user temp folder (os.confstr 65537 gives none), so the keeper's folder follows TMPDIR: $own_folder" ;;
  *)
    ( unset FIFO_GATE_KEEPER_DIR; TMPDIR="$WORKDIR/own-tmp" FIFO_GATE_LOG="$WORKDIR/tmpdir.log" fifo_gate_make --unheld "$WORKDIR/own-tmp/u.tmpdir" )
    waiter r "$WORKDIR/own-tmp/u.tmpdir" "$WORKDIR/u.tmpdir.said" 2>/dev/null &
    oreader=$!
    in_open "$oreader" "$WORKDIR/u.tmpdir.said"
    rm -rf "$WORKDIR/own-tmp"
    fifo_gate_reap "$oreader" "a reader at an unheld pipe in a removed TMPDIR" 2>/dev/null; rc=$?
    hang_wait '[ -s "$WORKDIR/tmpdir.log" ]'
    check_eq "#5053 a wait at a pipe removed with the folder TMPDIR named is let go, by the removal" \
      "0|the reader ended 0|removed $WORKDIR/own-tmp/u.tmpdir" "$rc|$(cat "$WORKDIR/u.tmpdir.said" 2>/dev/null)|$(ends_in "$WORKDIR/tmpdir.log")" ;;
esac
# The pipes made only to sweep were made with a log in WORKDIR, and a keeper writes its last line
# when its pipe goes: ended now, none can write one into WORKDIR while the exit trap removes it.
rm -f "$WORKDIR/after.kill" "$WORKDIR/after.kill.2" "$WORKDIR/after.relative"
hang_wait '[ -z "$(pgrep -f "fifo-gate-keeper.py make .*$WORKDIR/after\." 2>/dev/null)" ]'
unset FIFO_GATE_KEEPER_DIR
FIFO_GATE_FAILED=""

# =================================================================================================
# 5. The scan, on probes, before the tree is asked (L1). Each shape that waits in the suite's own
#    shell is named; each that does not is left alone. The word that makes a pipe and the option
#    that leaves one unheld are assembled where a probe's text holds them, so the scan finds in this
#    file only the pipes this suite itself makes.
# =================================================================================================
_MK='mkf''ifo'
_UH='--unh''eld'
P="$WORKDIR/probe"; mkdir -p "$P/payload/hooks/lib" "$P/tools" "$P/bin" "$P/other"
PLIST="$P/payload/hooks/lib/fifo-gate-exceptions.tsv"
# The probes' own list: plain pipes and unheld ones, each named with a reason. Each entry is added
# with the probe it is for, since an entry for a file that is not there is a finding itself.
{
  printf '# kind\tfile\tpipe\treason\n'
  printf 'raw\tpayload/hooks/test-waits.sh\trec-gate.$i\ta probe of a listed plain pipe, which is still judged\n'
} > "$PLIST"
scan(){ python3 "$SCAN" --root "$P" --list "$PLIST"; }
{
  printf '%s\n' "$_MK \"\$W/rec-gate.\$i\""
  printf '%s\n' 'exec 3> "$W/rec-gate.3"'
  printf '%s\n' 'fifo_gate_make "$W/race.reached" "$W/race.go"'
  printf '%s\n' 'read -r said < "$W/race.reached"'
  printf '%s\n' 'GATE="$W/race.go"'
  printf '%s\n' 'printf go > "$GATE"'
  printf '%s\n' 'x="$(read -r v < "$W/race.reached"; echo "$v")"'
  printf '%s\n' 'fifo_gate_make "$W/report"'
  printf '%s\n' 'exec 4<>"$W/report"'
  printf '%s\n' 'read -r line <&4'
} > "$P/payload/hooks/test-waits.sh"
{
  printf '%s\n' 'echo plain > "$W/later"'
  printf '%s\n' 'fifo_gate_make "$W/later" "$W/gate.$tag"'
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
found="$(printf 'payload/hooks/test-waits.sh\npayload/hooks/test-spares.sh\n' | scan)"; rc=$?
check_eq "#5000 the scan exits 1 on a suite that waits at a pipe in its own shell" "1" "$rc"
check_eq "#5000 and names each line that does, in the file that does, and nothing in the file that does not" \
  "test-waits.sh:2 test-waits.sh:4 test-waits.sh:6 test-waits.sh:7 test-waits.sh:10" \
  "$(printf '%s\n' "$found" | sed -n 's|^payload/hooks/\([^:]*:[0-9]*\):.*|\1|p' | paste -sd ' ' -)"
check "#5000 an open that waits is named with its operator" "test-waits.sh:2: the suite's own shell opens a pipe it made with 3>, which waits for the other side with no limit; use lib/fifo-gate.sh" "$found"
check "#5000 a read with no limit from a held descriptor is named" "test-waits.sh:10: a read with no -t from descriptor 4, which the file holds on a pipe it made, waits as long as nobody writes" "$found"
found="$(printf 'payload/hooks/test-spares.sh\n' | scan)"; rc=$?
check_eq "#5000 the scan spares the background, quotes, a heredoc, <>, a read with -t, a comment and a plain file opened before its pipe is made" "0|" "$rc|$found"
found="$(printf 'payload/hooks/test-gone.sh\n' | scan 2>&1)"; rc=$?
check_eq "#5000 a listed suite that cannot be read exits 2, naming it" "2" "$rc"
check "#5000 and says it was not judged" "payload/hooks/test-gone.sh: could not be read, so it was not judged" "$found"
# A suite whose heredoc the shared reader cannot vouch for is not judged either, and says so, rather
# than passing as clean: past such a heredoc the reader's lines are not what bash runs.
printf 'cat <<E\\\nOF\nx\nEOF\n' > "$P/payload/hooks/test-unsure.sh"
found="$(printf 'payload/hooks/test-unsure.sh\n' | scan 2>&1)"; rc=$?
check_eq "#5000 a suite the reader cannot read for certain exits 2" "2" "$rc"
check "#5000 and says where and that it was not judged" "payload/hooks/test-unsure.sh:1: could not be read for certain (its opener is joined to the next line" "$found"

# A pipe made from a variable alone is followed by that variable (#5036), from the line that makes
# it to the line that removes it: past the removal the name is a plain file's again.
{
  printf '%s\n' "fifo_gate_make $_UH \"\$LEDGER\""
  printf '%s\n' ': >> "$LEDGER"'
  printf '%s\n' 'rm -f "$LEDGER" "$LEDGER.1"'
  printf '%s\n' 'printf old > "$LEDGER"'
  printf '%s\n' 'fifo_gate_make "${LEDGER}"'
  printf '%s\n' 'cat "$LEDGER" > "$W/copy" &'
  printf '%s\n' 'read -r x < "${LEDGER}"'
  printf '%s\n' 'echo y > "$OTHER"'
} > "$P/payload/hooks/test-bare.sh"
printf 'unheld\tpayload/hooks/test-bare.sh\t$LEDGER\ta probe\n' >> "$PLIST"
found="$(printf 'payload/hooks/test-bare.sh\n' | scan)"; rc=$?
check_eq "#5036 an open of a pipe made from a variable alone is named, while the pipe stands and not once it is removed" \
  "1|test-bare.sh:2 test-bare.sh:7" "$rc|$(printf '%s\n' "$found" | sed -n 's|^payload/hooks/\([^:]*:[0-9]*\):.*|\1|p' | paste -sd ' ' -)"

# The word that makes a pipe (#5036) is refused wherever a shell or Python file holds it outside
# the helper: as a command, in a comment, in quoted text, in a heredoc. The list names the pipes
# that may be made without the helper or made unheld, each with its reason, and nothing else passes.
{
  printf '%s\n' "# a comment that names $_MK"
  printf '%s\n' "$_MK \"\$W/listed\""
  printf '%s\n' "$_MK \"\$W/unlisted\""
  printf '%s\n' "stub '$_MK \"\$W/quoted\" && read -r _ < \"\$W/quoted\"'"
  printf '%s\n' 'cat > "$W/stand-in" <<SH'
  printf '%s\n' "$_MK \"\$W/heredoc\""
  printf '%s\n' 'SH'
  printf '%s\n' "fifo_gate_make $_UH \"\$W/waits\""
  printf '%s\n' "fifo_gate_make $_UH \"\$W/unlisted\""
  printf '%s\n' 'fifo_gate_make "$W/held"'
  printf '%s\n' "fifo_gate_make $_UH \"\$W/listed\""
  printf '%s\n' "$_MK \"\$W/listed-too\""
} > "$P/payload/hooks/test-words.sh"
printf 'raw\tpayload/hooks/test-words.sh\tlisted\ta probe\nunheld\tpayload/hooks/test-words.sh\twaits\ta probe\n' >> "$PLIST"
printf 'import os\nos.%s(path)\n' "$_MK" > "$P/tools/thing.py"
printf '%s "$1"\n' "$_MK" > "$P/payload/hooks/lib/a-library.sh"
printf '#!/usr/bin/env bash\n%s "$1"\n' "$_MK" > "$P/bin/run"
printf 'a note on %s\n' "$_MK" > "$P/notes.md"
printf 'os.%s(path)\n' "$_MK" > "$P/payload/hooks/lib/fifo-gate-keeper.py"
printf 'os.%s(path)\n' "$_MK" > "$P/other/fifo-gate-keeper.py"
WORDS='payload/hooks/test-words.sh
tools/thing.py
payload/hooks/lib/a-library.sh
bin/run
notes.md
payload/hooks/lib/fifo-gate-keeper.py
other/fifo-gate-keeper.py'
found="$(printf '%s\n' "$WORDS" | scan)"; rc=$?
check_eq "#5036 the scan exits 1 on a pipe made outside the helper" "1" "$rc"
check_eq "#5036 and names each line holding the word that the list does not name, in a suite, a library, a Python file and a script with no extension, and nowhere else" \
  "bin/run:2 other/fifo-gate-keeper.py:1 payload/hooks/lib/a-library.sh:1 payload/hooks/test-words.sh:1 payload/hooks/test-words.sh:11 payload/hooks/test-words.sh:12 payload/hooks/test-words.sh:3 payload/hooks/test-words.sh:4 payload/hooks/test-words.sh:6 payload/hooks/test-words.sh:9 tools/thing.py:2" \
  "$(printf '%s\n' "$found" | sed -n 's|^\([^:]*:[0-9]*\):.*|\1|p' | sort | paste -sd ' ' -)"
check "#5036 a pipe made outside the helper is told where to go" \
  "payload/hooks/test-words.sh:3: the word that makes a pipe, outside lib/fifo-gate.sh, where nothing ends a wait at the pipe; make it with fifo_gate_make, or name the pipe in payload/hooks/lib/fifo-gate-exceptions.tsv with its reason" "$found"
check "#5036 an unheld pipe the list does not name is refused as that" \
  "payload/hooks/test-words.sh:9: an unheld pipe that payload/hooks/lib/fifo-gate-exceptions.tsv does not name with its reason" "$found"
check "#5036 and a name listed as a plain pipe does not pass an unheld one" "payload/hooks/test-words.sh:11: an unheld pipe" "$found"
# An entry passes its own lines and no other line of its file: a line added later that holds the
# word and none of the file's listed names is refused, and so is one whose name only contains a
# listed name.
{
  printf '%s\n' "def $_MK(helper_pipe_path, *a, **kw):"
  printf '%s\n' "    real_$_MK(helper_pipe_path, *a, **kw)"
  printf '%s\n' "os.$_MK(path + \".late\")"
  printf '%s\n' "os.$_MK(other_helper_pipe_path)"
} > "$P/payload/hooks/test-standin.sh"
printf 'raw\tpayload/hooks/test-standin.sh\thelper_pipe_path\ta probe\n' > "$P/list-standin.tsv"
found="$(printf 'payload/hooks/test-standin.sh\n' | python3 "$SCAN" --root "$P" --list "$P/list-standin.tsv")"; rc=$?
check_eq "#5036 a line added to a listed file that holds the word and none of its listed names is refused, and the listed lines pass" \
  "1|test-standin.sh:3 test-standin.sh:4" "$rc|$(printf '%s\n' "$found" | sed -n 's|^payload/hooks/\([^:]*:[0-9]*\):.*|\1|p' | paste -sd ' ' -)"
# An entry names the pipe a line makes, never a word that only stands elsewhere on the line. A made
# path that is new is refused though a comment or a text beside it holds a listed name, and so is
# a second pipe on a line whose first is listed. A line that holds the word and calls nothing is
# named by a name in its code alone. The listed lines pass, by the last part of the path or by the
# whole argument, in the shell's form and in Python's.
{
  printf '%s\n' "fifo_gate_make $_UH \"\$W/waits\""
  printf '%s\n' "fifo_gate_make $_UH \"\$W/fresh\"  # as waits is"
  printf '%s\n' "fifo_gate_make $_UH \"\$W/waits\" \"\$W/second\""
  printf '%s\n' "fifo_gate_make $_UH \"\$WHOLE\""
  printf '%s\n' "if said=\"\$(fifo_gate_make $_UH \"\$W/waits\" 2>&1)\"; then :; fi"
  printf '%s\n' "made = make_pipe(\"$_UH\", os.path.join(d, \"ready.fifo\"))"
  printf '%s\n' "made = make_pipe(\"$_UH\", os.path.join(d, \"other.fifo\"))  # ready.fifo"
  printf '%s\n' "$_MK \"\$W/fresh\"  # listed"
  printf '%s\n' "$_MK \"\$W/listed\""
  printf '%s\n' "os.$_MK(fresh)  # kept_call"
  printf '%s\n' "kept_call, other = os.$_MK, 1"
  printf '%s\n' "print(\"kept_call\"); spare = os.$_MK"
} > "$P/payload/hooks/test-names.sh"
{
  printf 'unheld\tpayload/hooks/test-names.sh\twaits\ta probe\n'
  printf 'unheld\tpayload/hooks/test-names.sh\t$WHOLE\ta probe\n'
  printf 'unheld\tpayload/hooks/test-names.sh\tready.fifo\ta probe\n'
  printf 'raw\tpayload/hooks/test-names.sh\tlisted\ta probe\n'
  printf 'raw\tpayload/hooks/test-names.sh\tkept_call\ta probe\n'
} > "$P/list-names.tsv"
found="$(printf 'payload/hooks/test-names.sh\n' | python3 "$SCAN" --root "$P" --list "$P/list-names.tsv")"; rc=$?
check_eq "#5036 an entry passes the pipe a line makes and no line that only holds its name in a comment, in a text or beside another pipe" \
  "1|test-names.sh:2 test-names.sh:3 test-names.sh:7 test-names.sh:8 test-names.sh:10 test-names.sh:12" \
  "$rc|$(printf '%s\n' "$found" | sed -n 's|^payload/hooks/\([^:]*:[0-9]*\):.*|\1|p' | sort -t: -k2 -n | paste -sd ' ' -)"
# The list is held to the tree: an entry no line answers to, an entry for a file that is not there,
# and a line that is no entry are each named, and a list that cannot be read is a scan that judged
# nothing.
{
  cat "$PLIST"
  printf 'raw\tpayload/hooks/test-words.sh\tlong-gone\ta pipe this file made once\n'
  printf 'raw\tpayload/hooks/test-never-was.sh\tany\ta file that is not there\n'
  printf 'unheld\tpayload/hooks/test-words.sh\twaits\t\n'
  printf 'kept\tpayload/hooks/test-words.sh\twaits\ta kind that is not one\n'
  printf 'raw\tpayload/hooks/test-words.sh\tunlisted\n'
  printf 'raw\tpayload/hooks/test-words.sh\t%s\tthe word itself where a pipe is named\n' "$_MK"
  printf 'unheld\tpayload/hooks/test-words.sh\t%s\tthe option itself where a pipe is named\n' "$_UH"
} > "$P/list-stale.tsv"
found="$(printf '%s\n' "$WORDS" | python3 "$SCAN" --root "$P" --list "$P/list-stale.tsv")"; rc=$?
check_eq "#5036 a list with an entry nothing answers to fails the scan" "1" "$rc"
check "#5036 naming the entry whose pipe no line makes any longer" "list-stale.tsv:6: names a pipe (long-gone in payload/hooks/test-words.sh) that no line there makes any longer" "$found"
check "#5036 and the entry whose file is not there" "list-stale.tsv:7: names a pipe (any in payload/hooks/test-never-was.sh) that no line there makes any longer" "$found"
check "#5036 and an entry with no reason" "list-stale.tsv:8: is not an entry" "$found"
check "#5036 and an entry of no known kind" "list-stale.tsv:9: is not an entry" "$found"
check "#5036 and an entry cut short, which passes nothing" "list-stale.tsv:10: is not an entry" "$found"
check "#5036 and an entry that names the word itself as its pipe, which would pass every such line of the file" "list-stale.tsv:11: is not an entry" "$found"
check "#5036 and an entry that names the option itself as its pipe" "list-stale.tsv:12: is not an entry" "$found"
check "#5036 so the line it would have named is still refused" "payload/hooks/test-words.sh:3: the word that makes a pipe" "$found"
found="$(printf '%s\n' "$WORDS" | python3 "$SCAN" --root "$P" --list "$P/no-such-list.tsv" 2>&1)"; rc=$?
check_eq "#5036 a list that cannot be read exits 2" "2" "$rc"
check "#5036 and says nothing was judged" "no-such-list.tsv: the list of pipes made without the helper could not be read, so nothing was judged" "$found"

# =================================================================================================
# 6. The real tree: no suite's own shell waits at a pipe any way but through lib/fifo-gate.sh, and
#    no pipe is made outside it but those the list names.
# =================================================================================================
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "SUITE-PART-UNMEASURED the real tree, because $DIR/.. is not the payload of a claude-config checkout"
else
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  suites_n="$(printf '%s\n' "$FILES" | grep -c -E '(^|/)test-[^/]*\.sh$')"
  if [ "$suites_n" -gt 0 ]; then ok; else bad "#5000 the suites to judge were listed (lib/repo-files.sh gave none for $ROOT, so nothing was read)"; fi
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT")"; rc=$?
  check_eq "#5000 no suite's own shell waits at a pipe with no limit, and #5036 no pipe is made outside the helper unlisted" "0|" "$rc|$found"
  # The sleep queue suite's one pipe is the far HEAD its hung fetch reads, opened by git and by a
  # writer, never by the suite's own shell, so only a keeper bounds a wait at it. The pipe has to
  # wait as a plain one does, so it is unheld: made by the helper, and passed by its own entry.
  SQ=payload/hooks/test-sleep-queue.sh
  if [ ! -f "$ROOT/$SQ" ]; then
    echo "SUITE-PART-UNMEASURED the sleep queue suite's pipe, because $ROOT/$SQ is not there"
  else
    awk -F '\t' -v f="$SQ" '$2 != f' "$DIR/lib/fifo-gate-exceptions.tsv" > "$WORKDIR/list-no-sleep-queue.tsv"
    found="$(printf '%s\n' "$SQ" | python3 "$SCAN" --root "$ROOT" --list "$WORKDIR/list-no-sleep-queue.tsv")"; rc=$?
    check_eq "#5376 the sleep queue suite makes one pipe, and the scan refuses it where the list has no entry for the suite" "1|1" "$rc|$(printf '%s\n' "$found" | grep -c .)"
    check "#5376 and that pipe is made by the helper, unheld, so a keeper ends any wait at it" "$SQ:" "$(printf '%s\n' "$found" | grep -F 'an unheld pipe that')"
    found="$(printf '%s\n' "$SQ" | python3 "$SCAN" --root "$ROOT")"; rc=$?
    check_eq "#5376 the list's entry for the far HEAD passes it, and nothing else of the suite needs one" "0|" "$rc|$found"
    check_eq "#5376 the list holds one entry for the sleep queue suite, an unheld one for HEAD" "unheld HEAD" "$(awk -F '\t' -v f="$SQ" '$2 == f { print $1, $3 }' "$DIR/lib/fifo-gate-exceptions.tsv")"
  fi
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
