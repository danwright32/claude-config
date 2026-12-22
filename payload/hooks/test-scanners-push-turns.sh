#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# --- PUSHES TAKE TURNS AT THE SCAN (claude-config#3536). Every push started every scanner at once,
#     and nothing spaced two pushes apart, so several agents pushing on a loaded Mac each ran the
#     whole selection beside the others' and every one of them was starved: on the night of
#     2026-11-23 seven pushes from five agents were stopped at the hard stop of 160 seconds, and two
#     more on 2026-11-25. Now one push at a time on this Mac scans, through the queue the full suite
#     runs already take turns in (lib/merge-turn.sh), and a push waits its turn inside the time the
#     gate has. Proved by condition, never a stopwatch (L290): the first push's scanner holds until
#     this suite releases it, and the second push's budget is made to end, by the file this suite
#     writes, while the first still holds the turn. Today the second push starts its own scanner at
#     once beside the first's; it must instead start nothing and refuse, saying it waited.
TURNSTATE="$TMPROOT/turn-state"
RTA="$(mkrepo turn-first)"; HOLDTA="$TMPROOT/hold-3536a"; : > "$HOLDTA"
add_held_scanner "$RTA" lambda "$HOLDTA" 0; commit_all "$RTA"
RTB="$(mkrepo turn-second)"; MU_COUNT="$TMPROOT/mu-3536.count"
add_counting_scanner "$RTB" mu "$MU_COUNT"; commit_all "$RTB"
TURN_B_ENDS="$TMPROOT/turn-b-ends"; : > "$TURN_B_ENDS"
turnfire_b(){ SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$TURN_B_ENDS" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$@"; }
# A push that must go through gets the gate's own budget, as every passing case here does, never an
# early end: that would fail a slow machine as out of time (L290).
turnfire_ok(){ SCANNERS_STATE_DIR="$TURNSTATE" fire "$@"; }
( SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=50 fire "$RTA" "git push" > "$TMPROOT/turn-a.out"; echo $? > "$TMPROOT/turn-a.rc" ) &
_turn_a=$!
if hang_wait '[ -s "$TMPROOT/lambda.pid" ]'; then
  note_held lambda
  o3536b="$(turnfire_b "$RTB" "git push")"; c3536b=$?
  # A scanner that never ran wrote no count file at all, which counted reads as nothing.
  _mu="$(counted "$MU_COUNT")"
  [ "$c3536b" -eq 2 ] && [ "${_mu:-0}" = "0" ] \
    && check "#3536 a push while another push's scan holds the turn starts no scanner of its own and is refused" ok \
    || check "#3536 a push while another push's scan holds the turn starts no scanner of its own and is refused" "exit=$c3536b mu runs=$(counted "$MU_COUNT") out=$o3536b"
  grep -q '^PUSH BLOCKED: out of time, and not a finding\. This push waited ' <<< "$o3536b" \
    && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
    || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o3536b"
  grep -q 'waited .* for its turn behind another push' <<< "$o3536b" && grep -q 'turn-first' <<< "$o3536b" \
    && grep -q 'Send the same push again' <<< "$o3536b" && ! grep -q 'did not finish in' <<< "$o3536b" \
    && check "#3536 and says it waited its turn behind the named checkout's push, and that the push can be sent again" ok \
    || check "#3536 and says it waited its turn behind the named checkout's push, and that the push can be sent again" "out=$o3536b"
  # A listing runs no scanner, so it takes no turn: with the turn held and the same early end, a
  # listing that waited would be refused at it.
  o3536l="$(SCANNERS_LIST=1 turnfire_b "$RTB" "git push")"; c3536l=$?
  [ "$c3536l" -eq 0 ] && grep -q '^SUITE .*test-mu.sh' <<< "$o3536l" \
    && check "#3536 a listing of the scanners takes no turn and answers while another push scans" ok \
    || check "#3536 a listing of the scanners takes no turn and answers while another push scans" "exit=$c3536l out=$o3536l"
else
  check "#3536 the first push's scanner started" "it never recorded its process id; first push: $(cat "$TMPROOT/turn-a.out" 2>/dev/null)"
fi
rm -f "$HOLDTA"
wait "$_turn_a"
[ "$(cat "$TMPROOT/turn-a.rc" 2>/dev/null)" = "0" ] \
  && check "#3536 the push holding the turn goes through once its scan finishes" ok \
  || check "#3536 the push holding the turn goes through once its scan finishes" "exit=$(cat "$TMPROOT/turn-a.rc" 2>/dev/null) out=$(cat "$TMPROOT/turn-a.out" 2>/dev/null)"
# Once the turn is free the same push takes it and is scanned.
rm -f "$TURN_B_ENDS"
o3536b2="$(turnfire_ok "$RTB" "git push")"; c3536b2=$?
[ "$c3536b2" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "1" ] \
  && check "#3536 once the turn is free the waiting push takes it and is scanned" ok \
  || check "#3536 once the turn is free the waiting push takes it and is scanned" "exit=$c3536b2 mu runs=$(counted "$MU_COUNT") out=$o3536b2"

# A HOLDER THAT DIED NEVER BLOCKS THE NEXT (L409, L617). Proved by killing a real holder rather
# than by a ticket written by hand: a push holding the turn has its whole run killed, as the hard stop
# does, and leaves its ticket behind; the next push passes over it and is scanned.
RTC="$(mkrepo turn-killed)"; HOLDTC="$TMPROOT/hold-3536c"; : > "$HOLDTC"
add_held_scanner "$RTC" nu "$HOLDTC" 0; commit_all "$RTC"
( SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=50 fire "$RTC" "git push" > /dev/null; echo $? > "$TMPROOT/turn-c.rc" ) &
_turn_c=$!
_tc_pid=""
if hang_wait '[ -s "$TMPROOT/nu.pid" ]'; then
  note_held nu
  for _tf in "$TURNSTATE"/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _tc_pid="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
fi
if [ -n "$_tc_pid" ] && kill -0 "$_tc_pid" 2>/dev/null; then
  kill -KILL -- "-$_tc_pid" 2>/dev/null || kill -KILL "$_tc_pid" 2>/dev/null
  wait "$_turn_c"
  printf 'changed\n' > "$RTB/payload/hooks/changed-3536.sh"; commit_all "$RTB"
  o3536d="$(turnfire_ok "$RTB" "git push")"; c3536d=$?
  [ "$c3536d" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "2" ] \
    && check "#3536 a push whose holder was killed mid scan is not blocked by the ticket it left" ok \
    || check "#3536 a push whose holder was killed mid scan is not blocked by the ticket it left" "exit=$c3536d mu runs=$(counted "$MU_COUNT") out=$o3536d"
else
  check "#3536 a push holding the turn left a ticket naming its run" "no live pid found in $(ls -R "$TURNSTATE/turn" 2>/dev/null | tr '\n' ' ')"
  wait "$_turn_c"
fi
rm -f "$HOLDTC"

# A GATE KILLED OUTRIGHT DOES NOT LEAVE ITS RUN HOLDING THE TURN (claude-config#4359). The gate's
# own process is killed with a signal it cannot act on, while its run waits on a held scanner with
# the budget the gate ships with. The run is found by the process id on the turn's ticket and the
# gate by being that run's parent. The gate's timer must then end the run. That it was ended, and
# did not end because its scan finished, is read from the file the held scanner keeps for as long
# as it holds and removes when it finishes. State and temporary folders of its own, since a gate
# killed this way leaves its ticket and its folder behind.
RTK="$(mkrepo gate-killed)"; HOLDTK="$TMPROOT/hold-4359k"; : > "$HOLDTK"
add_held_scanner "$RTK" xi "$HOLDTK" 0; commit_all "$RTK"
READYTK="$(budget_ready "$RTK")"
mkdir -p "$TMPROOT/gate-killed-tmp"
( TMPDIR="$TMPROOT/gate-killed-tmp" SCANNERS_STATE_DIR="$TMPROOT/gate-killed-state" fire "$RTK" "git push" > /dev/null; echo $? > "$TMPROOT/gate-killed.rc" ) &
_gk_bg=$!
_gk_run=""; _gk_gate=""
if hang_wait '[ -e "$READYTK" ]'; then
  note_held xi
  for _tf in "$TMPROOT"/gate-killed-state/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _gk_run="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
  [ -n "$_gk_run" ] && _gk_gate="$(ps -o ppid= -p "$_gk_run" 2>/dev/null | tr -d ' ')"
fi
# Pid 1 is launchd, which a gate whose parent has gone is handed to, so it is never the gate.
if _wn_got="$(whole_above_zero "$_gk_gate")" && [ "$_wn_got" != 1 ]; then _gk_gate="$_wn_got"; else _gk_gate=""; fi
if [ -n "$_gk_run" ] && [ -n "$_gk_gate" ] && kill -0 "$_gk_run" 2>/dev/null; then
  kill -KILL "$_gk_gate" 2>/dev/null
  if hang_wait '! kill -0 "$_gk_run" 2>/dev/null' && [ -e "$READYTK" ] && [ -e "$HOLDTK" ]; then
    check "#4359 a gate killed outright has its run ended by its timer, while the scanner it waited on still holds" ok
  else
    check "#4359 a gate killed outright has its run ended by its timer, while the scanner it waited on still holds" "run pid $_gk_run still running: $(kill -0 "$_gk_run" 2>/dev/null && echo yes || echo no), its scanner still holding: $([ -e "$READYTK" ] && echo yes || echo no)"
    kill -KILL -- "-$_gk_run" 2>/dev/null || kill -KILL "$_gk_run" 2>/dev/null
  fi
else
  check "#4359 a push waiting on a held scanner left a ticket naming its run, whose parent is its gate" "run='${_gk_run:-none}' gate='${_gk_gate:-none}' in $(ls -R "$TMPROOT/gate-killed-state/turn" 2>/dev/null | tr '\n' ' ')"
fi
rm -f "$HOLDTK"
wait "$_gk_bg" 2>/dev/null
held_gone xi || check "#4359 and the scanner that gate had started ends once it is let go" "pid $(cat "$TMPROOT/xi.pid" 2>/dev/null) still running"

# A GATE KILLED OUTRIGHT LEAVES NO SCANNER WITHOUT A KEY RUNNING INTO THE NEXT PUSH (claude-config#4809).
# Without a key for what its scanners read, a gate's scanners are its own to stop, and a gate killed
# outright stops nothing. Staged with a copy of the gate whose listing of the files that differ from
# the commit fails, so it has no key, carrying the libraries a real push loads, and a held scanner
# that writes down, as it starts, whether the copy an earlier push started is still running. The gate
# is killed as in the case above; the next push must have stopped that copy before it starts its own.
F4809="$TMPROOT/fakehooks-4809"; mkdir -p "$F4809/lib"
cp "$H" "$F4809/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$F4809/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh suite-arms-check.sh hook-notice.sh load-average.sh merge-turn.sh pid-lock.sh recorded-pid.sh \
  || check "#4809 the install of the keyless gate's helpers" "the install refused"
cat > "$F4809/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
S4809="$TMPROOT/keyless-killed-state"; mkdir -p "$TMPROOT/keyless-killed-tmp"
R4809="$(mkrepo keyless-killed)"; HOLD4809="$TMPROOT/hold-4809"; : > "$HOLD4809"; READY4809="$TMPROOT/keyless-killed.ready"
cat > "$R4809/payload/hooks/test-rho.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
prev="\$(cat "$TMPROOT/rho.pid" 2>/dev/null)"
if [ -n "\$prev" ] && kill -0 "\$prev" 2>/dev/null; then echo beside >> "$TMPROOT/rho.starts"; else echo alone >> "$TMPROOT/rho.starts"; fi
echo \$\$ > "$TMPROOT/rho.pid"
echo \$\$ >> "$HELD_PIDS"
: > "$READY4809"
n=0
while [ -e "$HOLD4809" ] && [ "\$n" -lt 1200 ]; do sleep 0.1; n=\$((n+1)); done
rm -f "$READY4809"
exit 0
EOF
chmod +x "$R4809/payload/hooks/test-rho.sh"; commit_all "$R4809"
fire4809(){ TMPDIR="$TMPROOT/keyless-killed-tmp" SCANNERS_STATE_DIR="$S4809" H="$F4809/scanners-before-push.sh" fire "$@"; }
( fire4809 "$R4809" "git push" > /dev/null ) &
_kk_bg=$!
_kk_run=""; _kk_gate=""; _kk_scan=""
if hang_wait '[ -e "$READY4809" ]'; then
  _kk_scan="$(cat "$TMPROOT/rho.pid" 2>/dev/null)"
  for _tf in "$S4809"/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _kk_run="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
  [ -n "$_kk_run" ] && _kk_gate="$(ps -o ppid= -p "$_kk_run" 2>/dev/null | tr -d ' ')"
fi
if _wn_got="$(whole_above_zero "$_kk_gate")" && [ "$_wn_got" != 1 ]; then _kk_gate="$_wn_got"; else _kk_gate=""; fi
if [ -n "$_kk_run" ] && [ -n "$_kk_gate" ] && [ -n "$_kk_scan" ]; then
  grep -q -x "owner $_kk_run" "$S4809"/unkeyed/* 2>/dev/null \
    && check "#4809 a scanner started without a key is recorded under a run key naming the gate run that started it" ok \
    || check "#4809 a scanner started without a key is recorded under a run key naming the gate run that started it" "run=$_kk_run records: $(cat "$S4809"/unkeyed/* 2>/dev/null | tr '\n' ' ')"
  kill -KILL "$_kk_gate" 2>/dev/null
  hang_wait '! kill -0 "$_kk_run" 2>/dev/null' \
    || check "#4809 the killed gate's run is ended by its timer" "run pid $_kk_run still running"
  wait "$_kk_bg" 2>/dev/null
  # Seen running once its gate and run have gone, so the stop below can only be the next push's.
  kill -0 "$_kk_scan" 2>/dev/null \
    && check "#4809 the scanner a killed gate started without a key is still running once that gate has gone" ok \
    || check "#4809 the scanner a killed gate started without a key is still running once that gate has gone" "pid $_kk_scan had already ended"
  ( fire4809 "$R4809" "git push" > "$TMPROOT/keyless-killed.out2"; echo $? > "$TMPROOT/keyless-killed.rc2" ) &
  _kk_bg2=$!
  hang_wait '[ "$(grep -c . "$TMPROOT/rho.starts" 2>/dev/null)" -ge 2 ]'
  [ "$(sed -n 2p "$TMPROOT/rho.starts" 2>/dev/null)" = alone ] \
    && check "#4809 the next push stops the scanner a killed gate started without a key before it starts its own" ok \
    || check "#4809 the next push stops the scanner a killed gate started without a key before it starts its own" "its scanner started $(sed -n 2p "$TMPROOT/rho.starts" 2>/dev/null || echo never) the earlier one, pid $_kk_scan running now: $(kill -0 "$_kk_scan" 2>/dev/null && echo yes || echo no)"
  rm -f "$HOLD4809"
  wait "$_kk_bg2" 2>/dev/null
  [ "$(cat "$TMPROOT/keyless-killed.rc2" 2>/dev/null)" = 0 ] && grep -q 'stopped 1 scanner(s) an earlier push had started without a key' "$TMPROOT/keyless-killed.out2" \
    && check "#4809 and the push goes through saying what it stopped" ok \
    || check "#4809 and the push goes through saying what it stopped" "exit=$(cat "$TMPROOT/keyless-killed.rc2" 2>/dev/null) out=$(head -c 900 "$TMPROOT/keyless-killed.out2" 2>/dev/null)"
  [ -z "$(ls -A "$S4809/unkeyed" 2>/dev/null)" ] \
    && check "#4809 and no record of a run without a key is left once both pushes have gone" ok \
    || check "#4809 and no record of a run without a key is left once both pushes have gone" "left: $(cat "$S4809"/unkeyed/* 2>/dev/null | tr '\n' ' ')"
else
  check "#4809 a keyless push waiting on a held scanner left a ticket naming its run, whose parent is its gate" "run='${_kk_run:-none}' gate='${_kk_gate:-none}' scanner='${_kk_scan:-none}'"
  rm -f "$HOLD4809"; wait "$_kk_bg" 2>/dev/null
fi
rm -f "$HOLD4809"
[ -n "$_kk_scan" ] && { hang_wait '! kill -0 "$_kk_scan" 2>/dev/null' || kill -KILL "$_kk_scan" 2>/dev/null; }

# THE RUNS OF A GATE RUN STILL GOING ARE NEVER STOPPED (claude-config#4809). Staged as a record whose
# gate run is this suite's own shell, alive, and whose run is a held process leading a session of its
# own, its command line naming its folder as a gate's run does. A push must leave both alone.
LIVE4809="$TMPROOT/keyless-live-run"; HOLDL4809="$TMPROOT/hold-4809-live"; mkdir -p "$LIVE4809" "$S4809/unkeyed"; : > "$HOLDL4809"
_kl_pid="$(perl -e 'use POSIX (); my $pid = fork(); exit 1 unless defined $pid;
  if ($pid == 0) { POSIX::setsid(); open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null");
    exec("bash", "-c", q{n=0; while [ -e "$1" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n+1)); done}, "staged-run", @ARGV); exit 127 }
  print $pid' "$HOLDL4809" "$LIVE4809")"
printf '%s' "$_kl_pid" > "$LIVE4809/pid"; date +%s > "$LIVE4809/started"; echo "$_kl_pid" >> "$HELD_PIDS"
printf 'owner %s\nstartc %s\nrun %s\n' "$$" "$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$$" | sed -e 's/^ *//' -e 's/ *$//')" "$LIVE4809" > "$S4809/unkeyed/live.staged"
fire4809 "$R4809" "git push" > "$TMPROOT/keyless-live.out"; _kl_rc=$?
if [ -n "$_kl_pid" ] && kill -0 "$_kl_pid" 2>/dev/null && [ -f "$S4809/unkeyed/live.staged" ]; then
  check "#4809 a push leaves the runs of a gate run still going, and their record" ok
else
  check "#4809 a push leaves the runs of a gate run still going, and their record" "exit=$_kl_rc staged run pid ${_kl_pid:-none} running: $(kill -0 "$_kl_pid" 2>/dev/null && echo yes || echo no) record there: $([ -f "$S4809/unkeyed/live.staged" ] && echo yes || echo no)"
fi
rm -f "$HOLDL4809"
[ -n "$_kl_pid" ] && { hang_wait '! kill -0 "$_kl_pid" 2>/dev/null' || kill -KILL -- "-$_kl_pid" 2>/dev/null; }

# A PUSH REFUSED AFTER IT STOPPED AN EARLIER PUSH'S SCANNER SAYS SO TOO (claude-config#4809). Staged
# as a record whose gate run has ended (a process this suite started and waited for) over a held
# run, and a push whose own scanner fails.
DEAD4809="$TMPROOT/keyless-dead-run"; HOLDD4809="$TMPROOT/hold-4809-dead"; mkdir -p "$DEAD4809"; : > "$HOLDD4809"
_kd_pid="$(perl -e 'use POSIX (); my $pid = fork(); exit 1 unless defined $pid;
  if ($pid == 0) { POSIX::setsid(); open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null");
    exec("bash", "-c", q{n=0; while [ -e "$1" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n+1)); done}, "staged-run", @ARGV); exit 127 }
  print $pid' "$HOLDD4809" "$DEAD4809")"
printf '%s' "$_kd_pid" > "$DEAD4809/pid"; date +%s > "$DEAD4809/started"; echo "$_kd_pid" >> "$HELD_PIDS"
: & _kd_owner=$!; wait "$_kd_owner"
printf 'owner %s\nstartc \nrun %s\n' "$_kd_owner" "$DEAD4809" > "$S4809/unkeyed/dead.staged"
RF4809="$(mkrepo keyless-refused)"; add_scanner "$RF4809" sigma 1; commit_all "$RF4809"
o4809f="$(fire4809 "$RF4809" "git push" 2>&1)"; c4809f=$?
if [ "$c4809f" -eq 2 ] && grep -q 'stopped 1 scanner(s) an earlier push had started without a key' <<< "$o4809f" \
   && hang_wait '! kill -0 "$_kd_pid" 2>/dev/null'; then
  check "#4809 a push refused after it stopped an earlier push's scanner says it stopped it" ok
else
  check "#4809 a push refused after it stopped an earlier push's scanner says it stopped it" "exit=$c4809f staged run running: $(kill -0 "$_kd_pid" 2>/dev/null && echo yes || echo no) out=${o4809f:0:900}"
fi
rm -f "$HOLDD4809" "$S4809/unkeyed/dead.staged"
[ -n "$_kd_pid" ] && { hang_wait '! kill -0 "$_kd_pid" 2>/dev/null' || kill -KILL -- "-$_kd_pid" 2>/dev/null; }

# A SCANNER RUN THAT COULD NOT BE RECORDED STILL RUNS, AND THE PUSH SAYS SO (claude-config#4809). The
# folder for the records is a plain file here, so nothing can be written into it.
S4809u="$TMPROOT/keyless-unrecorded-state"; mkdir -p "$S4809u"; : > "$S4809u/unkeyed"
RU4809="$(mkrepo keyless-unrecorded)"; add_scanner "$RU4809" tau 0; commit_all "$RU4809"
o4809u="$(TMPDIR="$TMPROOT/keyless-killed-tmp" SCANNERS_STATE_DIR="$S4809u" H="$F4809/scanners-before-push.sh" fire "$RU4809" "git push" 2>&1)"; c4809u=$?
[ "$c4809u" -eq 0 ] && grep -q '1 whole tree scan(s) passed' <<< "$o4809u" \
  && grep -q "could not be recorded in ${S4809u}/unkeyed" <<< "$o4809u" \
  && check "#4809 a scanner run that could not be recorded still runs, and the push names the folder it could not write" ok \
  || check "#4809 a scanner run that could not be recorded still runs, and the push names the folder it could not write" "exit=$c4809u out=${o4809u:0:900}"

# A LIVE HOLDER STUCK PAST THE HARD STOP is passed over (L523): no gate run lives past the hard
# stop's cap from its start (a setting the gate sets, not a measurement), so a ticket that has held
# the turn longer is not a push being scanned. Staged with a live process this suite owns and a mark
# saying it took the turn long before.
sleep 300 </dev/null >/dev/null 2>&1 &
_stuck=$!
_stuck_dir=""
for _sd in "$TURNSTATE"/turn/*/; do [ -d "$_sd" ] && { _stuck_dir="$_sd"; break; }; done
if [ -n "$_stuck_dir" ]; then
  printf 'pr %s\npid %s\nstart %s\njoined %s\norder 2\n' "stuck-checkout" "$_stuck" "$(ps -o lstart= -p "$_stuck" | sed -e 's/^ *//' -e 's/ *$//')" "$(( $(date +%s) - 1000 ))" > "${_stuck_dir}999"
  printf '%s %s\n' "$(( $(date +%s) - 1000 ))" "$_stuck" > "${_stuck_dir}999.head"
  printf 'changed again\n' > "$RTB/payload/hooks/changed-3536.sh"; commit_all "$RTB"
  o3536s="$(turnfire_ok "$RTB" "git push")"; c3536s=$?
  [ "$c3536s" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "3" ] && [ ! -e "${_stuck_dir}999" ] \
    && check "#3536 a live holder that has held the turn past the hard stop is passed over, and its ticket removed" ok \
    || check "#3536 a live holder that has held the turn past the hard stop is passed over, and its ticket removed" "exit=$c3536s mu runs=$(counted "$MU_COUNT") ticket left=$([ -e "${_stuck_dir}999" ] && echo yes || echo no) out=$o3536s"
  grep -q 'stuck-checkout' <<< "$o3536s" \
    && check "#3536 and the push says which holder it passed over" ok \
    || check "#3536 and the push says which holder it passed over" "out=$o3536s"
else
  check "#3536 the gate keeps its turn in a folder under its state folder" "found none under $TURNSTATE/turn"
fi
kill -9 "$_stuck" 2>/dev/null; wait "$_stuck" 2>/dev/null

# --- a push carrying a second copy of the settings lookup is refused (claude-config#3859). The scan
#     that keeps lib/settings-file.sh the only lookup reads every suite the payload ships, so a copy
#     in any one of them fails it. The fixture holds the real suite, the shell libraries it loads,
#     and plain suites enough to clear that suite's own floor on how many it must have read, so the
#     planted copy is all that differs between the two pushes. The first push must say a scan RAN:
#     going through is also what a gate that never selected the suite does (L98).
R3859="$(mkrepo settingscopy)"
: > "$R3859/claude-sync"
mkdir -p "$R3859/payload/hooks/lib"
cp "$DIR"/lib/*.sh "$R3859/payload/hooks/lib/"
cp "$DIR/test-settings-file.sh" "$R3859/payload/hooks/test-settings-file.sh"
_i3859=1
while [ "$_i3859" -le 55 ]; do add_plain "$R3859" "pad$_i3859"; _i3859=$(( _i3859 + 1 )); done
commit_all "$R3859"
o3859a="$(fire "$R3859" "git push")"; c3859a=$?
[ "$c3859a" -eq 0 ] && grep -q -F '1 whole tree scan(s) passed' <<< "$o3859a" \
  && check "#3859 with every suite asking the shared settings lookup, the settings file suite is run and the push goes through" ok \
  || check "#3859 with every suite asking the shared settings lookup, the settings file suite is run and the push goes through" "exit=$c3859a out=$o3859a"
# The spelling is handed to printf apart from the path before it, so no line of this suite holds
# the copy it plants, which the real scan would report here.
printf '#!/usr/bin/env bash\nSETTINGS="$DIR/../%s"\necho "plain ownlookup ran"\nexit 0\n' "settings.hooks.json" > "$R3859/payload/hooks/test-ownlookup.sh"
commit_all "$R3859"
o3859b="$(fire "$R3859" "git push")"; c3859b=$?
[ "$c3859b" -eq 2 ] && check "#3859 a push carrying a second copy of the settings lookup is refused" ok \
  || check "#3859 a push carrying a second copy of the settings lookup is refused" "exit=$c3859b out=$o3859b"
grep -q -F '=== payload/hooks/test-settings-file.sh ' <<< "$o3859b" && grep -q -F 'its own copy of the settings lookup' <<< "$o3859b" \
  && check "#3859 and the refusal names the settings file suite and the copy it found" ok \
  || check "#3859 and the refusal names the settings file suite and the copy it found" "out=$o3859b"

scanners_harness_result
