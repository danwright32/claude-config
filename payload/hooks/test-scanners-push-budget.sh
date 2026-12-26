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
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}


add_held_locked_scanner(){
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
n="\$(cat "$TMPROOT/$2.tries" 2>/dev/null || echo 0)"; n=\$((n + 1)); echo "\$n" > "$TMPROOT/$2.tries"
if [ "\$n" -eq $4 ]; then
  echo \$\$ > "$TMPROOT/$2.pid"
  : > "$(budget_ready "$1")"
  i=0
  while [ -e "$3" ] && [ "\$i" -lt 600 ]; do sleep 0.1; i=\$((i+1)); done
  if [ -n "${5:-}" ]; then echo "scanner $2 ran"; exit ${5:-0}; fi
fi
echo "test suite: another run is already going: a suite run, process 4242 on here, started 30s ago. Refusing rather than queueing behind it." >&2
exit 5
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R2033="$(mkrepo lockbudget)"; HOLD2033="$TMPROOT/hold-2033"; : > "$HOLD2033"
add_scanner "$R2033" alpha 0; add_held_locked_scanner "$R2033" phi "$HOLD2033" 2; commit_all "$R2033"
o2033="$(HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$TMPROOT/lockbudget-state" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=60 SCANNERS_LOCK_POLL_SECONDS=2 \
          SCANNERS_BUDGET_SECONDS=40 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$R2033")" fire "$R2033" "git push")"; c2033=$?
note_held phi; rm -f "$HOLD2033"
[ "$c2033" -eq 2 ] \
  && check "#2033 a scanner still waiting its turn on the lock when the budget runs out blocks the push" ok \
  || check "#2033 a scanner still waiting its turn on the lock when the budget runs out blocks the push" "exit=$c2033 out=$o2033"
grep -q 'another test run' <<< "$o2033" && grep -q 'phi' <<< "$o2033" \
  && check "#2033 and says another test run held the lock, naming the scanner" ok \
  || check "#2033 and says another test run held the lock, naming the scanner" "out=$o2033"
grep -q 'did not finish in' <<< "$o2033" \
  && check "#2033 and never calls it a scanner that did not finish in the budget" "out=$o2033" \
  || check "#2033 and never calls it a scanner that did not finish in the budget" ok
grep -q 'process 4242' <<< "$o2033" \
  && check "#2033 and names the run holding the lock, from the refusal before the retry" ok \
  || check "#2033 and names the run holding the lock, from the refusal before the retry" "out=$o2033"
[ "$(cat "$TMPROOT/phi.tries" 2>/dev/null)" = "2" ] \
  && check "#3541 and the budget ended while the first retry was in flight" ok \
  || check "#3541 and the budget ended while the first retry was in flight" "tries=$(cat "$TMPROOT/phi.tries" 2>/dev/null)"
held_gone phi && check "#3541 and the held retry ends once released" ok \
  || check "#3541 and the held retry ends once released" "pid $(cat "$TMPROOT/phi.pid" 2>/dev/null) still running"

add_late_head(){
  local bin="$TMPROOT/$(basename "$1").latebin"
  mkdir -p "$bin"
  cat > "$bin/head" <<EOF
#!/usr/bin/env bash
if [ -e "$(budget_ready "$1")" ] && [ -e "$2" ]; then
  rm -f "$2"
  i=0
  until [ "\$i" -ge 600 ]; do
    for o in "$3"/runs/*/*/out; do
      grep -q '$4' "\$o" 2>/dev/null && [ -f "\${o%/out}/rc" ] && break 2
    done
    sleep 0.1; i=\$((i+1))
  done
fi
exec /usr/bin/head "\$@"
EOF
  chmod +x "$bin/head"
  printf '%s' "$bin"
}
latefire(){
  PATH="$2:$PATH" HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$3" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=60 SCANNERS_LOCK_POLL_SECONDS=2 \
    SCANNERS_BUDGET_SECONDS=40 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$1")" fire "$1" "git push"
}
LOCKLINE_RE='^test suite: another run is already going'
R3541="$(mkrepo latelock)"; HOLD3541="$TMPROOT/hold-3541"; : > "$HOLD3541"; LATESTATE="$TMPROOT/latelock-state"
add_scanner "$R3541" alpha 0; add_held_locked_scanner "$R3541" late "$HOLD3541" 1; commit_all "$R3541"
LATEBIN="$(add_late_head "$R3541" "$HOLD3541" "$LATESTATE" "$LOCKLINE_RE")"
o3541="$(latefire "$R3541" "$LATEBIN" "$LATESTATE")"; c3541=$?
note_held late; rm -f "$HOLD3541"
[ "$c3541" -eq 2 ] && grep -q 'another test run' <<< "$o3541" && grep -q 'test-late.sh' <<< "$o3541" \
  && check "#3541 a first try that refuses on the lock just after the budget ran out is said as a lock refusal" ok \
  || check "#3541 a first try that refuses on the lock just after the budget ran out is said as a lock refusal" "exit=$c3541 out=$o3541"
grep -q -e 'reads the WHOLE repository fails' -e 'no FAIL line' <<< "$o3541" \
  && check "#3541 and is never reported as a failing scanner" "out=$o3541" \
  || check "#3541 and is never reported as a failing scanner" ok
grep -q 'tried again' <<< "$o3541" \
  && check "#3541 and never says a try that was never repeated was tried again" "out=$o3541" \
  || check "#3541 and never says a try that was never repeated was tried again" ok
[ "$(cat "$TMPROOT/late.tries" 2>/dev/null)" = "1" ] \
  && check "#3541 and the refusal came from the first try, the one in flight at the budget" ok \
  || check "#3541 and the refusal came from the first try, the one in flight at the budget" "tries=$(cat "$TMPROOT/late.tries" 2>/dev/null)"
held_gone late && check "#3541 and the held first try ends once released" ok \
  || check "#3541 and the held first try ends once released" "pid $(cat "$TMPROOT/late.pid" 2>/dev/null) still running"

R3541a="$(mkrepo lateretrypass)"; HOLD3541a="$TMPROOT/hold-3541a"; : > "$HOLD3541a"; ST3541a="$TMPROOT/lateretrypass-state"
add_scanner "$R3541a" alpha 0; add_held_locked_scanner "$R3541a" rpass "$HOLD3541a" 2 0; commit_all "$R3541a"
o3541a="$(latefire "$R3541a" "$(add_late_head "$R3541a" "$HOLD3541a" "$ST3541a" '^scanner rpass ran')" "$ST3541a")"; c3541a=$?
note_held rpass; rm -f "$HOLD3541a"
[ "$c3541a" -eq 2 ] && grep -q 'another test run' <<< "$o3541a" && grep -q 'is not known' <<< "$o3541a" \
  && check "#3541 a retry in flight when the budget ended still refuses the push when it passes just after" ok \
  || check "#3541 a retry in flight when the budget ended still refuses the push when it passes just after" "exit=$c3541a out=$o3541a"
[ "$(cat "$TMPROOT/rpass.tries" 2>/dev/null)" = "2" ] && held_gone rpass \
  && check "#3541 and that retry was released and passed" ok \
  || check "#3541 and that retry was released and passed" "tries=$(cat "$TMPROOT/rpass.tries" 2>/dev/null)"

R3541b="$(mkrepo latefailsib)"; HOLD3541b="$TMPROOT/hold-3541b"; : > "$HOLD3541b"; ST3541b="$TMPROOT/latefailsib-state"
add_locked_scanner "$R3541b" gammab 0 1; add_held_locked_scanner "$R3541b" lateb "$HOLD3541b" 1; commit_all "$R3541b"
o3541b="$(latefire "$R3541b" "$(add_late_head "$R3541b" "$HOLD3541b" "$ST3541b" "$LOCKLINE_RE")" "$ST3541b")"; c3541b=$?
note_held lateb; rm -f "$HOLD3541b"
[ "$c3541b" -eq 2 ] && grep -q 'another test run' <<< "$o3541b" && grep -q 'test-lateb.sh' <<< "$o3541b" \
  && check "#3541 a late lock refusal beside a failing scanner is said as the lock" ok \
  || check "#3541 a late lock refusal beside a failing scanner is said as the lock" "exit=$c3541b out=$o3541b"
grep -q 'test-gammab.sh' <<< "$o3541b" && grep -q 'FAIL: scanner gammab found something' <<< "$o3541b" \
  && check "#3541 and still names the failing scanner with its FAIL line" ok \
  || check "#3541 and still names the failing scanner with its FAIL line" "out=$o3541b"
held_gone lateb && check "#3541 and that held first try ends once released" ok \
  || check "#3541 and that held first try ends once released" "pid $(cat "$TMPROOT/lateb.pid" 2>/dev/null) still running"

R3541c="$(mkrepo latebusysib)"; HOLD3541c="$TMPROOT/hold-3541c"; HOLDSIB3541c="$TMPROOT/hold-3541c-sib"; : > "$HOLD3541c"; : > "$HOLDSIB3541c"
ST3541c="$TMPROOT/latebusysib-state"
add_held_scanner "$R3541c" sibc "$HOLDSIB3541c" 0; add_held_locked_scanner "$R3541c" latec "$HOLD3541c" 1; commit_all "$R3541c"
o3541c="$(latefire "$R3541c" "$(add_late_head "$R3541c" "$HOLD3541c" "$ST3541c" "$LOCKLINE_RE")" "$ST3541c")"; c3541c=$?
note_held latec; note_held sibc; rm -f "$HOLD3541c" "$HOLDSIB3541c"
[ "$c3541c" -eq 2 ] && grep -q 'another test run' <<< "$o3541c" && grep -q 'test-latec.sh' <<< "$o3541c" \
  && check "#3541 a late lock refusal beside a scanner still running is said as the lock" ok \
  || check "#3541 a late lock refusal beside a scanner still running is said as the lock" "exit=$c3541c out=$o3541c"
grep -q 'test-sibc.sh: running for' <<< "$o3541c" \
  && check "#3541 and still names the scanner that did not finish" ok \
  || check "#3541 and still names the scanner that did not finish" "out=$o3541c"
held_gone latec && held_gone sibc && check "#3541 and both held scanners end once released" ok \
  || check "#3541 and both held scanners end once released" "pids $(cat "$TMPROOT/latec.pid" "$TMPROOT/sibc.pid" 2>/dev/null | tr '\n' ' ')"

R4359="$(mkrepo waitspass)"; HOLD4359="$TMPROOT/hold-4359"; : > "$HOLD4359"
add_scanner "$R4359" alpha 0; add_held_scanner "$R4359" omicron "$HOLD4359" 0 alpha; commit_all "$R4359"
READY4359="$(budget_ready "$R4359")"
printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$R4359" > "$TMPROOT/4359.payload"
rm -f "$TMPROOT/4359.rc" "$TMPROOT/4359.out" "$TMPROOT/4359.err"
( SCANNERS_STATE_DIR="$TMPROOT/waitspass-state" \
    bounded_run "$(wall_deadline 120)" bash -c 'bash "$1" < "$2" > "$3" 2> "$4"' _ "$H" "$TMPROOT/4359.payload" "$TMPROOT/4359.out" "$TMPROOT/4359.err"
  echo "$BOUNDED_RC" > "$TMPROOT/4359.rc.new"; mv "$TMPROOT/4359.rc.new" "$TMPROOT/4359.rc" ) &
_bg4359=$!
hang_wait '[ -s "$TMPROOT/4359.rc" ] || [ -e "$READY4359" ]' \
  || check "#4359 a push whose scanner is held reached that scanner, or answered" "neither came inside the hang ceiling"
if [ -e "$READY4359" ] && [ ! -e "$TMPROOT/4359.rc" ] && [ -e "$HOLD4359" ]; then
  check "#4359 a push whose scanner is still running waits for it, with no answer yet" ok
else
  check "#4359 a push whose scanner is still running waits for it, with no answer yet" "exit=$(cat "$TMPROOT/4359.rc" 2>/dev/null) said=$(head -c 600 "$TMPROOT/4359.err" 2>/dev/null)"
fi
note_held omicron; rm -f "$HOLD4359"
wait "$_bg4359" 2>/dev/null
[ "$(cat "$TMPROOT/4359.rc" 2>/dev/null)" = 0 ] \
  && check "#4359 and goes through once they finish clean, with no second push" ok \
  || check "#4359 and goes through once they finish clean, with no second push" "exit=$(cat "$TMPROOT/4359.rc" 2>/dev/null) out=$(_o4359="$(cat "$TMPROOT/4359.out" "$TMPROOT/4359.err" 2>/dev/null)"; printf '%s' "${_o4359:0:1200}")"
grep -q 'whole tree scan(s) passed before this push' "$TMPROOT/4359.out" 2>/dev/null \
  && check "#4359 saying what it scanned" ok \
  || check "#4359 saying what it scanned" "out=$(head -c 600 "$TMPROOT/4359.out" 2>/dev/null)"
[ "$(held_runs omicron)" = "1" ] && check "#4359 after one run of the scanner it waited for" ok \
  || check "#4359 after one run of the scanner it waited for" "omicron runs=$(held_runs omicron)"

R1881="$(mkrepo outoftime)"; HOLD1881="$TMPROOT/hold-1881"; : > "$HOLD1881"
add_scanner "$R1881" alpha 0; add_held_scanner "$R1881" omega "$HOLD1881" 0 alpha; commit_all "$R1881"
wall_begin scanners-budget-held
o1881="$(budgetfire "$R1881" "git push")"; c1881=$?
wall_within 15 60; _took_rc=$?
note_held omega
[ "$c1881" -eq 2 ] && check "#1881 a scanner still running when the gate's budget runs out blocks the push" ok \
  || check "#1881 a scanner still running when the gate's budget runs out blocks the push" "exit=$c1881 out=$o1881"
grep -q -E 'did not finish in ([2-9]|1[0-9]) seconds' <<< "$o1881" \
  && check "#1881 and says the scanners ran out of time, with the budget" ok \
  || check "#1881 and says the scanners ran out of time, with the budget" "out=$o1881"
grep -q '^PUSH BLOCKED: out of time, and not a finding\.' <<< "$o1881" \
  && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
  || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o1881"
grep -q 'payload/hooks/test-omega.sh' <<< "$o1881" && ! grep -q 'payload/hooks/test-alpha.sh' <<< "$o1881" \
  && check "#1881 and names the scanner that did not finish, not the one that passed" ok \
  || check "#1881 and names the scanner that did not finish, not the one that passed" "out=$o1881"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881" \
  && check "#1881 and does not call a scanner that never finished a failing one" "out=$o1881" \
  || check "#1881 and does not call a scanner that never finished a failing one" ok
grep -q 'still running in the background' <<< "$o1881" && grep -q 'push again once' <<< "$o1881" \
  && check "#1881 and says the scanner is still running in the background, and to push again once it finishes" ok \
  || check "#1881 and says the scanner is still running in the background, and to push again once it finishes" "out=$o1881"
_outfile="$(awk '/output: / { sub(/^.*output: /, ""); print; exit }' <<< "$o1881")"
[ -n "$_outfile" ] && grep -q '^scanner omega started$' "$_outfile" 2>/dev/null \
  && check "#1881 and names the file the running scanner writes its output to" ok \
  || check "#1881 and names the file the running scanner writes its output to" "file=${_outfile:-none named} out=$o1881"
[ "$_took_rc" = 0 ] && check "#1881 and returns at its budget, the running scanner holding none of its output" ok \
  || check "#1881 and returns at its budget, the running scanner holding none of its output" "$WALL_SAID"
_slowpid="$(cat "$TMPROOT/omega.pid" 2>/dev/null)"
_slowpg="$(ps -o pgid= -p "$_slowpid" 2>/dev/null | tr -d ' ')"
_mypg="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')"
if [ -z "$_slowpid" ]; then
  check "#1881 and the scanner it left is still running, in a process group of its own" "the held scanner never recorded its process id"
elif kill -0 "$_slowpid" 2>/dev/null && [ -n "$_slowpg" ] && [ "$_slowpg" != "$_mypg" ]; then
  check "#1881 and the scanner it left is still running, in a process group of its own" ok
else
  check "#1881 and the scanner it left is still running, in a process group of its own" "pid=$_slowpid alive=$(kill -0 "$_slowpid" 2>/dev/null && echo yes || echo no) its group=${_slowpg:-none} this suite's=$_mypg"
fi

o1881r="$(budgetfire "$R1881" "git push")"; c1881r=$?
[ "$c1881r" -eq 2 ] && grep -q 'still running in the background' <<< "$o1881r" \
  && check "#1881 a push while the scanner still runs is refused again" ok \
  || check "#1881 a push while the scanner still runs is refused again" "exit=$c1881r out=$o1881r"
[ "$(held_runs omega)" = "1" ] && check "#1881 and does not start a second copy of the running scanner" ok \
  || check "#1881 and does not start a second copy of the running scanner" "omega runs=$(held_runs omega)"

rm -f "$HOLD1881"
held_gone omega || check "#1881 the held scanner finished once released" "it is still running"
o1881b="$(budgetfire "$R1881" "git push")"; c1881b=$?
[ "$c1881b" -eq 0 ] && check "#1881 a push after the scanner finished and passed in the background goes through" ok \
  || check "#1881 a push after the scanner finished and passed in the background goes through" "exit=$c1881b out=$o1881b"
[ "$(held_runs omega)" = "1" ] && grep -q '1 more were skipped' <<< "$o1881b" \
  && check "#1881 and counts the background pass rather than running it again, and skips the one that passed in time" ok \
  || check "#1881 and counts the background pass rather than running it again, and skips the one that passed in time" "omega runs=$(held_runs omega) out=$o1881b"
o1881b2="$(budgetfire "$R1881" "git push")"; c1881b2=$?
[ "$c1881b2" -eq 0 ] && grep -q 'All 2 whole tree scan(s) had already passed' <<< "$o1881b2" && [ "$(held_runs omega)" = "1" ] \
  && check "#1881 and the background pass is remembered for the push after" ok \
  || check "#1881 and the background pass is remembered for the push after" "exit=$c1881b2 omega runs=$(held_runs omega) out=$o1881b2"

R1881k="$(mkrepo bgtwice)"; HOLD1881k="$TMPROOT/hold-1881k"; : > "$HOLD1881k"
add_held_scanner "$R1881k" kappa "$HOLD1881k" 0; commit_all "$R1881k"
( budgetfire "$R1881k" "git push" > "$TMPROOT/twice-1.out"; echo $? > "$TMPROOT/twice-1.rc" ) &
_tw1=$!
( budgetfire "$R1881k" "git push" > "$TMPROOT/twice-2.out"; echo $? > "$TMPROOT/twice-2.rc" ) &
_tw2=$!
wait "$_tw1" "$_tw2"
note_held kappa
[ "$(cat "$TMPROOT/twice-1.rc" 2>/dev/null)" = "2" ] && [ "$(cat "$TMPROOT/twice-2.rc" 2>/dev/null)" = "2" ] && [ "$(held_runs kappa)" = "1" ] \
  && check "#1881 two pushes of one tree at once start the scanner once" ok \
  || check "#1881 two pushes of one tree at once start the scanner once" "exits=$(cat "$TMPROOT/twice-1.rc" "$TMPROOT/twice-2.rc" 2>/dev/null | tr '\n' ',') kappa runs=$(held_runs kappa); push 1: $(grep -m1 -e 'test-kappa' -e 'were stopped' -e 'still running' "$TMPROOT/twice-1.out" 2>/dev/null); push 2: $(grep -m1 -e 'test-kappa' -e 'were stopped' -e 'still running' "$TMPROOT/twice-2.out" 2>/dev/null)"
rm -f "$HOLD1881k"

FAKEPS="$TMPROOT/fakeps"; mkdir -p "$FAKEPS"
_realps="$(command -v ps)"
cat > "$FAKEPS/ps" <<EOF
#!/usr/bin/env bash
case " \$* " in *" command= "*) exit 0 ;; esac
exec "$_realps" "\$@"
EOF
chmod +x "$FAKEPS/ps"
R1881x="$(mkrepo bgexec)"; HOLD1881x="$TMPROOT/hold-1881x"; : > "$HOLD1881x"
add_held_scanner "$R1881x" chi "$HOLD1881x" 0; commit_all "$R1881x"
budgetfire "$R1881x" "git push" >/dev/null
note_held chi
o1881x="$(PATH="$FAKEPS:$PATH" budgetfire "$R1881x" "git push")"; c1881x=$?
note_held chi
[ "$c1881x" -eq 2 ] && [ "$(held_runs chi)" = "1" ] && grep -q 'still running in the background' <<< "$o1881x" \
  && check "#1881 a run whose command line cannot be read yet, started moments ago, is adopted rather than started twice" ok \
  || check "#1881 a run whose command line cannot be read yet, started moments ago, is adopted rather than started twice" "exit=$c1881x chi runs=$(held_runs chi) out=$o1881x"
rm -f "$HOLD1881x"

R1881y="$(mkrepo bgstranger)"; HOLD1881y="$TMPROOT/hold-1881y"; : > "$HOLD1881y"
add_held_scanner "$R1881y" upsilon "$HOLD1881y" 0; commit_all "$R1881y"
o1881y="$(budgetfire "$R1881y" "git push")"
note_held upsilon
_ydir="$(awk '/output: / { sub(/^.*output: /, ""); sub(/\/out$/, ""); print; exit }' <<< "$o1881y")"
_yleader="$(cat "$_ydir/pid" 2>/dev/null)"
[ -n "$_yleader" ] && kill -9 -- "-$_yleader" 2>/dev/null
held_gone upsilon
hang_wait '! kill -0 "${_yleader:-0}" 2>/dev/null'
( perl -e 'setpgrp(0, 0); exec "sleep", "30"' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$TMPROOT/stranger.pid" ) </dev/null >/dev/null 2>&1
_stranger="$(cat "$TMPROOT/stranger.pid" 2>/dev/null)"
printf '%s' "$_stranger" > "$_ydir/pid"
rm -f "$_ydir/rc"
printf '%s\n' "$(( $(date +%s) - 3600 ))" > "$_ydir/started"
rm -f "$(budget_ready "$R1881y")"
o1881y2="$(budgetfire "$R1881y" "git push")"; c1881y2=$?
note_held upsilon
if [ -z "$_ydir" ]; then
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" "the first push named no output file: $o1881y"
elif kill -0 "$_stranger" 2>/dev/null && [ "$(held_runs upsilon)" = "2" ] && [ "$c1881y2" -eq 2 ]; then
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" ok
else
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" "stranger alive=$(kill -0 "$_stranger" 2>/dev/null && echo yes || echo no) upsilon runs=$(held_runs upsilon) exit=$c1881y2"
fi
kill -9 "$_stranger" 2>/dev/null
rm -f "$HOLD1881y"

PLDIR="$TMPROOT/pidlock"; mkdir -p "$PLDIR"
perl -e 'exit 0' & _deadpid=$!; wait "$_deadpid"
printf '%s\n' "$_deadpid" > "$PLDIR/dead.lock"
bash -c '. "$1/lib/pid-lock.sh" && take_pid_lock "$2" 3' _ "$DIR" "$PLDIR/dead.lock"; _plrc=$?
[ "$_plrc" -eq 0 ] && [ "$(cat "$PLDIR/dead.lock" 2>/dev/null)" != "$_deadpid" ] && [ ! -e "$PLDIR/dead.lock.break" ] \
  && check "#1897 pid-lock.sh takes over a lock whose holder has died" ok \
  || check "#1897 pid-lock.sh takes over a lock whose holder has died" "rc=$_plrc lock holds $(cat "$PLDIR/dead.lock" 2>/dev/null)"
printf '%s\n' "$$" > "$PLDIR/live.lock"
wall_begin pid-lock-live-holder
bash -c '. "$1/lib/pid-lock.sh" && take_pid_lock "$2" 1' _ "$DIR" "$PLDIR/live.lock"; _plrc=$?
wall_within 15; _took_rc=$?
[ "$_plrc" -eq 1 ] && [ "$(cat "$PLDIR/live.lock" 2>/dev/null)" = "$$" ] && [ "$_took_rc" = 0 ] \
  && check "#1897 pid-lock.sh leaves a live holder's lock alone and gives up at its deadline" ok \
  || check "#1897 pid-lock.sh leaves a live holder's lock alone and gives up at its deadline" "rc=$_plrc, $WALL_SAID, lock holds $(cat "$PLDIR/live.lock" 2>/dev/null)"

R1881f="$(mkrepo bgfail)"; HOLD1881f="$TMPROOT/hold-1881f"; : > "$HOLD1881f"
add_held_scanner "$R1881f" sigma "$HOLD1881f" 1; commit_all "$R1881f"
o1881f="$(budgetfire "$R1881f" "git push")"; c1881f=$?
note_held sigma
rm -f "$HOLD1881f"
held_gone sigma || check "#1881 the failing held scanner finished once released" "it is still running"
o1881f2="$(budgetfire "$R1881f" "git push")"; c1881f2=$?
[ "$c1881f" -eq 2 ] && [ "$c1881f2" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881f2" \
  && grep -q 'test-sigma.sh' <<< "$o1881f2" && grep -q 'scanner sigma finished' <<< "$o1881f2" && [ "$(held_runs sigma)" = "1" ] \
  && check "#1881 a scanner that failed in the background is reported as failing, from its own run" ok \
  || check "#1881 a scanner that failed in the background is reported as failing, from its own run" "exits=$c1881f,$c1881f2 sigma runs=$(held_runs sigma) out=$o1881f2"
o1881f3="$(budgetfire "$R1881f" "git push")"; c1881f3=$?
[ "$c1881f3" -eq 2 ] && [ "$(held_runs sigma)" = "2" ] \
  && check "#1881 and the push after that runs it afresh, since a failure is never remembered" ok \
  || check "#1881 and the push after that runs it afresh, since a failure is never remembered" "exit=$c1881f3 sigma runs=$(held_runs sigma) out=$o1881f3"

R1881s="$(mkrepo bgsibling)"; HOLD1881s="$TMPROOT/hold-1881s"; : > "$HOLD1881s"
add_scanner "$R1881s" gamma 1; add_held_scanner "$R1881s" rho "$HOLD1881s" 0 gamma; commit_all "$R1881s"
budgetfire "$R1881s" "git push" >/dev/null
note_held rho
rm -f "$HOLD1881s"
held_gone rho || check "#1881 the sibling case's held scanner finished once released" "it is still running"
o1881s2="$(budgetfire "$R1881s" "git push")"; c1881s2=$?
_rho_after_read="$(held_runs rho)"
o1881s3="$(budgetfire "$R1881s" "git push")"; c1881s3=$?
[ "$c1881s2" -eq 2 ] && [ "$c1881s3" -eq 2 ] && [ "$_rho_after_read" = "1" ] && [ "$(held_runs rho)" = "2" ] \
  && check "#1881 a background pass read beside a failing scanner is not remembered, so the next push runs it again" ok \
  || check "#1881 a background pass read beside a failing scanner is not remembered, so the next push runs it again" "exits=$c1881s2,$c1881s3 rho runs=$_rho_after_read then $(held_runs rho)"

R1881t="$(mkrepo bgtree)"; HOLD1881t="$TMPROOT/hold-1881t"; : > "$HOLD1881t"
add_held_scanner "$R1881t" tau "$HOLD1881t" 0; commit_all "$R1881t"
o1881t="$(budgetfire "$R1881t" "git push")"; c1881t=$?
note_held tau
_taupid1="$(cat "$TMPROOT/tau.pid" 2>/dev/null)"
echo "a change" > "$R1881t/changed.txt"; commit_all "$R1881t"
rm -f "$(budget_ready "$R1881t")"
o1881t2="$(budgetfire "$R1881t" "git push")"; c1881t2=$?
note_held tau
_taupid2="$(cat "$TMPROOT/tau.pid" 2>/dev/null)"
if [ -n "$_taupid1" ] && kill -0 "$_taupid1" 2>/dev/null; then
  check "#1881 a changed tree stops the run left for the old one" "the old run $_taupid1 is still alive"
else
  check "#1881 a changed tree stops the run left for the old one" ok
fi
[ "$c1881t2" -eq 2 ] && [ "$(held_runs tau)" = "2" ] && [ -n "$_taupid2" ] && [ "$_taupid2" != "$_taupid1" ] \
  && kill -0 "$_taupid2" 2>/dev/null && grep -q 'still running in the background' <<< "$o1881t2" \
  && check "#1881 and starts one for the new tree, refusing until it finishes" ok \
  || check "#1881 and starts one for the new tree, refusing until it finishes" "exit=$c1881t2 tau runs=$(held_runs tau) pids=$_taupid1,$_taupid2 out=$o1881t2"
rm -f "$HOLD1881t"

R1881c="$(mkrepo outoftimefail)"; HOLD1881c="$TMPROOT/hold-1881c"; : > "$HOLD1881c"
add_scanner "$R1881c" gamma 1; add_held_scanner "$R1881c" psi "$HOLD1881c" 0 gamma; commit_all "$R1881c"
o1881c="$(budgetfire "$R1881c" "git push")"; c1881c=$?
note_held psi; rm -f "$HOLD1881c"
[ "$c1881c" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881c" \
  && grep -q 'test-gamma.sh' <<< "$o1881c" && grep -q 'test-psi.sh' <<< "$o1881c" \
  && grep -q -E 'did not finish in ([2-9]|1[0-9]) seconds' <<< "$o1881c" \
  && check "#1881 a failure inside the budget is reported as one, with the scanner that ran out of time named too" ok \
  || check "#1881 a failure inside the budget is reported as one, with the scanner that ran out of time named too" "exit=$c1881c out=$o1881c"

R1881d="$(mkrepo intime)"; add_scanner "$R1881d" alpha 0; add_scanner "$R1881d" beta 0; commit_all "$R1881d"
o1881d="$(budgetfire "$R1881d" "git push")"; c1881d=$?
[ "$c1881d" -eq 0 ] && check "#1881 fast scanners inside the same budget let the push through" ok \
  || check "#1881 fast scanners inside the same budget let the push through" "exit=$c1881d out=$o1881d"

R1881e="$(mkrepo badbudget)"; add_scanner "$R1881e" alpha 0; commit_all "$R1881e"
o1881e="$(SCANNERS_STATE_DIR="$BUDGETSTATE" SCANNERS_BUDGET_SECONDS=soon fire "$R1881e" "git push")"; c1881e=$?
[ "$c1881e" -eq 0 ] && check "#1881 an unreadable budget falls back to the default rather than refusing every push" ok \
  || check "#1881 an unreadable budget falls back to the default rather than refusing every push" "exit=$c1881e out=$o1881e"

scanners_harness_result
