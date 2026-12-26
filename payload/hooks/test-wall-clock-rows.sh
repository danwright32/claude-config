#!/usr/bin/env bash
# send-gate: scans hooks/ skills/ mods/
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/lib/wall-clock-rows.py"
YARD="$DIR/lib/wall_yardstick.py"
ROOT="${WALL_CLOCK_ROWS_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"

unset WALL_YARDSTICK_LOG WALL_YARDSTICK_PLANT WALL_YARDSTICK_UNIT WALL_YARDSTICK_TOOK
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/wall-clock-rows.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-wall-clock-rows: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

REF="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import wall_yardstick as w; print(w.REF_UNIT)' "$DIR/lib")"
case "$REF" in ''|*[!0-9.]*) check "the yardstick's quiet Mac reading is readable" "it read '$REF'"; REF=0.04 ;; esac
FOUR="$(awk -v r="$REF" 'BEGIN { printf "%.4f", 4 * r }')"

. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: $DIR/lib/hang-wait.sh could not be read, so its waits have no ceiling"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
run_row(){
  WALL_YARDSTICK_UNIT="$1" WALL_YARDSTICK_TOOK="$2" bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin row; shift; wall_within "$@"; echo "$?|$WALL_SAID"' _ "$DIR" "${@:3}" 2> "$TMPROOT/err"
}
r="$(run_row "$REF" 0 2)"
[ "${r%%|*}" = 0 ] && check "a subject inside its ceiling on a quiet Mac passes" ok || check "a subject inside its ceiling on a quiet Mac passes" "$r"
r="$(run_row "$REF" 2 1)"
[ "${r%%|*}" = 1 ] && check "a subject 2 s slow against a 1 s ceiling on a quiet Mac fails, the slowdown a row guards" ok \
  || check "a subject 2 s slow against a 1 s ceiling on a quiet Mac fails, the slowdown a row guards" "$r"
case "$r" in *"ceiling of 1.00 s (1 s on a quiet Mac, times 1.00"*) check "and the failure says the ceiling and the yardstick's factor" ok ;;
  *) check "and the failure says the ceiling and the yardstick's factor" "$r" ;; esac
r="$(run_row "$FOUR" 2 1)"
[ "${r%%|*}" = 0 ] && check "the same subject on a run four times slower passes, its ceiling scaled to 4 s" ok \
  || check "the same subject on a run four times slower passes, its ceiling scaled to 4 s" "$r"
r="$(run_row "$FOUR" 5 1)"
[ "${r%%|*}" = 1 ] && check "and a subject slower than even the scaled ceiling still fails" ok \
  || check "and a subject slower than even the scaled ceiling still fails" "$r"
r="$(run_row "$FOUR" 1.3 0.3 1.2)"
[ "${r%%|*}" = 0 ] && grep -q '^SUITE-PART-UNMEASURED row: .*reaches the 1.2 s the fault it guards takes' "$TMPROOT/err" \
  && check "a subject that took the fault's own wait, on a run where the scaled ceiling reaches it too, is said UNMEASURED, not passed in silence" ok \
  || check "a subject that took the fault's own wait, on a run where the scaled ceiling reaches it too, is said UNMEASURED, not passed in silence" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$REF" 1.3 0.3 1.2)"
[ "${r%%|*}" = 1 ] && [ ! -s "$TMPROOT/err" ] && check "the same subject on a quiet Mac fails: it waited out the fault" ok \
  || check "the same subject on a quiet Mac fails: it waited out the fault" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$FOUR" 0 0.3 1.2)"
[ "${r%%|*}" = 0 ] && [ ! -s "$TMPROOT/err" ] && check "a subject far under the fault passes on a slow run though the scaled ceiling reaches the fault: a fixed wait cannot end early" ok \
  || check "a subject far under the fault passes on a slow run though the scaled ceiling reaches the fault: a fixed wait cannot end early" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$REF" 0.6 0.3 1.2)"
[ "${r%%|*}" = 1 ] && [ ! -s "$TMPROOT/err" ] && check "a subject past its ceiling on a quiet Mac fails though it stopped short of the fault's full wait: a subject that ignores its own shorter deadline is the fault too" ok \
  || check "a subject past its ceiling on a quiet Mac fails though it stopped short of the fault's full wait: a subject that ignores its own shorter deadline is the fault too" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$FOUR" 1 0.2 1.2)"
[ "${r%%|*}" = 1 ] && [ ! -s "$TMPROOT/err" ] && check "and on a slow run, past the scaled ceiling and short of the fault, it fails too" ok \
  || check "and on a slow run, past the scaled ceiling and short of the fault, it fails too" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$FOUR" 0.6 0.3 1.2)"
[ "${r%%|*}" = 0 ] && [ ! -s "$TMPROOT/err" ] && check "while the same 0.6 s on a run four times slower is inside its scaled 1.2 s ceiling and passes" ok \
  || check "while the same 0.6 s on a run four times slower is inside its scaled 1.2 s ceiling and passes" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$REF" 0 1 3)"
[ "${r%%|*}" = 0 ] && [ ! -s "$TMPROOT/err" ] && check "and on a quiet Mac a quick subject passes and says nothing more" ok \
  || check "and on a quiet Mac a quick subject passes and says nothing more" "$r / $(cat "$TMPROOT/err")"
r="$(bash -c '. "$1/lib/wall-yardstick.sh"; wall_within 5; echo "$?|$WALL_SAID"' _ "$DIR")"
[ "${r%%|*}" = 1 ] && check "a judgement with no wall_begin reading fails, never passes as instant" ok || check "a judgement with no wall_begin reading fails, never passes as instant" "$r"
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_PLANT='other=0,*=1' bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin any; wall_at_least 1; echo "$?"' _ "$DIR")"
[ "$r" = 0 ] && check "wall_at_least holds for a wait that lasted, and a plant of * reaches every row" ok \
  || check "wall_at_least holds for a wait that lasted, and a plant of * reaches every row" "$r"
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_TOOK=0.5 bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin; wall_at_least 3; echo "$?"' _ "$DIR")"
[ "$r" = 1 ] && check "and fails one that did not" ok || check "and fails one that did not" "$r"
r="$(WALL_YARDSTICK_UNIT="$FOUR" WALL_YARDSTICK_TOOK=1 bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin row; wall_took; t="$WALL_TOOK"; wall_within_reference 0.5 0.3; a=$?; wall_within_reference 2.0 0.3; printf "%s|%s|%s|%s" "${t%%.*}" "$a" "$?" "$WALL_SAID"' _ "$DIR")"
case "$r" in "1|1|0|"*"plus 0.3 s"*) check "#5677 a row judged against a run of the same subject timed here is held to that run plus its slack, never scaled again by the yardstick" ok ;;
  *) check "#5677 a row judged against a run of the same subject timed here is held to that run plus its slack, never scaled again by the yardstick" "it said '$r'" ;; esac
r="$(WALL_YARDSTICK_UNIT="$REF" bash -c '. "$1/lib/wall-yardstick.sh"; printf "%s|%s|%s" "$(wall_deadline 30)" "$(wall_deadline 0)" "0$(wall_deadline 5)"' _ "$DIR")|$(WALL_YARDSTICK_UNIT="$FOUR" bash -c '. "$1/lib/wall-yardstick.sh"; wall_deadline 30' _ "$DIR")"
[ "$r" = "30|0|05|120" ] && check "#5677 a deadline kill's seconds are a quiet Mac's, scaled by a reading taken now and whole, and 0 stays 0" ok \
  || check "#5677 a deadline kill's seconds are a quiet Mac's, scaled by a reading taken now and whole, and 0 stays 0" "it said '$r' where 30|0|05|120 was wanted"
r="$(WALL_YARDSTICK_UNIT="$FOUR" bash -c '. "$1/lib/wall-yardstick.sh"; printf "%s|%s" "$(wall_deadline 15 34 kill-row)" "$(wall_deadline 5 34 kill-row)"' _ "$DIR" 2> "$TMPROOT/err")"
[ "$r" = "60|20" ] && [ "$(grep -c '^SUITE-PART-UNMEASURED kill-row: a kill at 60 s .*reaches the 34 s the fault it guards takes' "$TMPROOT/err")" = 1 ] \
  && check "#5677 a deadline kill scaled to its fault's own time says UNMEASURED, since the kill can no longer catch the fault; one still short of it says nothing" ok \
  || check "#5677 a deadline kill scaled to its fault's own time says UNMEASURED, since the kill can no longer catch the fault; one still short of it says nothing" "$r / $(cat "$TMPROOT/err")"
r="$(WALL_YARDSTICK_UNIT="$REF" bash -c '. "$1/lib/wall-yardstick.sh"; wall_deadline 15 34 kill-row' _ "$DIR" 2> "$TMPROOT/err")"
[ "$r" = 15 ] && [ ! -s "$TMPROOT/err" ] && check "and on a quiet Mac the same kill comes at its own seconds and says nothing" ok \
  || check "and on a quiet Mac the same kill comes at its own seconds and says nothing" "$r / $(cat "$TMPROOT/err")"
r="$(WALL_YARDSTICK_UNIT="$FOUR" bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin row; export WALL_YARDSTICK_UNIT="$2"; printf "%s|%s|%s|%s|%s" "$(wall_scaled 30)" "$(wall_scaled 2.5)" "$(wall_scaled 30 100)" "$(wall_scaled 30 10)" "$(wall_deadline 30)"' _ "$DIR" "$REF" 2> "$TMPROOT/err")"
[ "$r" = "120|10|100|30|30" ] && [ ! -s "$TMPROOT/err" ] \
  && check "#5677 wall_scaled scales every figure around a row from the one reading its wall_begin took, rounded up, never past the most it is given and never under its own seconds" ok \
  || check "#5677 wall_scaled scales every figure around a row from the one reading its wall_begin took, rounded up, never past the most it is given and never under its own seconds" "it said '$r' where 120|10|100|30|30 was wanted / $(cat "$TMPROOT/err")"
r="$(WALL_YARDSTICK_UNIT="$FOUR" bash -c '. "$1/lib/wall-yardstick.sh"; wall_scaled 30' _ "$DIR" 2> "$TMPROOT/err")"
[ "$r" = 120 ] && grep -q 'no wall_begin reading' "$TMPROOT/err" \
  && check "and with no wall_begin reading it says so and scales by a reading taken now" ok \
  || check "and with no wall_begin reading it says so and scales by a reading taken now" "$r / $(cat "$TMPROOT/err")"
r="$(WALL_YARDSTICK_UNIT=quiet bash -c '. "$1/lib/wall-yardstick.sh"; printf "%s|" "$(wall_deadline 30)"; python3 "$1/lib/wall_yardstick.py" unit' _ "$DIR")"
[ "$r" = "30|$(printf '%.4f' "$REF")" ] && check "#5677 a yardstick set to quiet reads as a quiet Mac, so a nested run applies the figures its parent scaled without scaling them again" ok \
  || check "#5677 a yardstick set to quiet reads as a quiet Mac, so a nested run applies the figures its parent scaled without scaling them again" "it said '$r'"
r="$(WALL_YARDSTICK_UNIT="$FOUR" python3 -B -c 'import os, sys; sys.path.insert(0, sys.argv[1]); import wall_yardstick as wy
s = wy.begin("row"); os.environ["WALL_YARDSTICK_UNIT"] = sys.argv[2]
print("%s|%s|%s" % (wy.scaled(s, 20), wy.scaled(s, 20, most=50), wy.scaled(s, 0)))' "$DIR/lib" "$REF" 2>&1)"
[ "$r" = "80|50|0" ] && check "#5677 wy.scaled does the same from python, from the reading wy.begin took, and 0 stays 0" ok \
  || check "#5677 wy.scaled does the same from python, from the reading wy.begin took, and 0 stays 0" "it said '$r' where 80|50|0 was wanted"
python3 "$YARD" within x 1 2 > /dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && check "the yardstick refuses a clock it cannot read" ok || check "the yardstick refuses a clock it cannot read" "exit $rc"
cross_seen=0; cross_bad=""
for py in python3 /usr/bin/python3; do
  command -v "$py" > /dev/null 2>&1 || continue
  cross_seen=$((cross_seen + 1))
  start="$(WALL_YARDSTICK_UNIT="$REF" "$py" -B "$YARD" begin cross)"
  window_wait 2 false; cross_window=$?
  [ "$cross_window" = 1 ] || cross_bad="$cross_bad [the window between the two processes ended $cross_window]"
  got="$(WALL_YARDSTICK_UNIT="$REF" "$py" -B "$YARD" within "${start%% *}" "${start#* }" 30)"
  took="$(printf '%s' "$got" | awk '{ print $2 }')"
  awk -v t="$took" 'BEGIN { exit !(t + 0 >= 0.9 && t + 0 < 300) }' || cross_bad="$cross_bad [$py $("$py" --version 2>&1): began '$start', judged '$got']"
done
[ "$cross_seen" -ge 1 ] && [ -z "$cross_bad" ] \
  && check "#5677 a span begun in one process and judged in another reads the time between them, on every python3 here, 3.9's included, whose time.monotonic starts again in each process" ok \
  || check "#5677 a span begun in one process and judged in another reads the time between them, on every python3 here, 3.9's included, whose time.monotonic starts again in each process" "interpreters tried $cross_seen:$cross_bad"
WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_PLANT='row=2s' python3 -B "$YARD" begin row > /dev/null 2> "$TMPROOT/err"; rc=$?
[ "$rc" != 0 ] && grep -q 'row=2s' "$TMPROOT/err" \
  && check "#5677 a planted slowdown the yardstick cannot read stops the row, naming the value, rather than planting nothing" ok \
  || check "#5677 a planted slowdown the yardstick cannot read stops the row, naming the value, rather than planting nothing" "exit $rc / $(cat "$TMPROOT/err")"
u="$(python3 "$YARD" unit)"
python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) > 0 else 1)' "$u" 2>/dev/null \
  && check "the yardstick reads a time above zero on this machine ($u s)" ok || check "the yardstick reads a time above zero on this machine" "it read '$u'"
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_PLANT='row=1.5' python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import wall_yardstick as w
s = w.begin("row")
ok, said = w.within(s, 1)
print("%s|%s" % (ok, said))' "$DIR/lib")"
case "$r" in False\|*"ceiling of 1.0 s"*) check "a python row judges through the same helper, and fails its planted slowdown" ok ;;
  *) check "a python row judges through the same helper, and fails its planted slowdown" "$r" ;; esac
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_TOOK=1 python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import wall_yardstick as w
s = w.begin("row")
print("%s|%s" % (w.at_least(s, 1)[0], w.at_least(s, 30)[0]))' "$DIR/lib")"
[ "$r" = "True|False" ] && check "a python lower bound holds for a wait that lasted, and fails one that did not" ok \
  || check "a python lower bound holds for a wait that lasted, and fails one that did not" "it said '$r' where True|False was wanted"
WALL_YARDSTICK_LOG="$TMPROOT/log" run_row "$FOUR" 1.3 0.3 1.2 > /dev/null
WALL_YARDSTICK_LOG="$TMPROOT/log" WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_TOOK=0.5 python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import wall_yardstick as w
w.within(w.begin("py"), 2, what="a python row")' "$DIR/lib"
r="$(awk -F '\t' '{ printf "%s|%s|%s|%s|%s;", $1, $2, $4, $5, $7 }' "$TMPROOT/log" 2>&1)"
[ "$r" = "row|unmeasured|0.3|4.00|1.2;a python row|within|2|1.00|-;" ] \
  && check "every judgement, shell or python, is recorded by its name, verdict, ceiling, factor and fault where WALL_YARDSTICK_LOG names a file" ok \
  || check "every judgement, shell or python, is recorded by its name, verdict, ceiling, factor and fault where WALL_YARDSTICK_LOG names a file" "it recorded '$r'"
r="$(WALL_YARDSTICK_PLANT='row=1.5' python3 -B -c '
import subprocess, sys, time
from unittest import mock
sys.path.insert(0, sys.argv[1])
import wall_yardstick as w
with mock.patch.object(subprocess, "run", side_effect=AssertionError("the test stand in")), mock.patch.object(subprocess, "Popen", side_effect=AssertionError("the test stand in")), mock.patch.object(time, "monotonic", return_value=0.0):
    s = w.begin("row")
    ok, said = w.within(s, 1)
print("%s|%s" % (ok, said))' "$DIR/lib")"
took_py="${r#*|took }"; took_py="${took_py%% *}"
awk -v t="$took_py" 'BEGIN { exit !(t + 0 >= 1.5) }' \
  && check "a python row inside a test that stands in for subprocess and the clock still spawns and times for real" ok \
  || check "a python row inside a test that stands in for subprocess and the clock still spawns and times for real" "$r"

_SEC='SECO''NDS'; _D='date +''%s'; _M='time.mono''tonic()'; _P='perfor''mance.now()'; _N='Date.n''ow()'
mkdir -p "$TMPROOT/payload/hooks" "$TMPROOT/payload/mods/m/tests"
{
  printf 't0=$%s\n' "$_SEC"
  printf '[ $((%s - t0)) -lt 12 ] && echo ok\n' "$_SEC"
  printf 's=$(%s); run; took=$(( $(%s) - s ))\n' "$_D" "$_D"
  printf '[ "$took" -le 5 ] || fail\n'
  printf 't1=$(%s); [ $((t1 - s)) -lt 5 ] || fail\n' "$_D"
  printf 'start = %s\n' "$_M"
  printf 'print(%s - start < 5)\n' "$_M"
  printf 'self.assertLess(%s - start, 4)\n' "$_M"
  printf 'spent = %s - start\n' "$_M"
  printf 'ok = spent < 4\n'
  printf '[ $((%s - t0)) -lt "$HANG_S" ] || fail\n' "$_SEC"
  printf 'deadline=$((%s + 30)); [ "$%s" -ge "$deadline" ] && break\n' "$_SEC" "$_SEC"
  printf 'old=$(( $(%s) - 3600 ))\n' "$_D"
  printf '# [ $((%s - t0)) -lt 12 ] a comment\n' "$_SEC"
  printf 'wall_begin row; run; wall_within 12 30 || fail "$WALL_SAID"\n'
} > "$TMPROOT/payload/hooks/test-probe.sh"
probe="$(printf 'payload/hooks/test-probe.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 4 5 7 8 10 " ] \
  && check "shell and python rows are reported, and the shared hang ceiling, a deadline, a fixture's date, a comment and the helper are not" ok \
  || check "shell and python rows are reported, and the shared hang ceiling, a deadline, a fixture's date, a comment and the helper are not" "exit $probe_rc, lines '$probe_lines' where 2 4 5 7 8 10 were wanted:
$probe"
_DU='date -u +''%s'; _HR='Time::Hi''Res'; _PT='time.ti''me()'; _TO='time''out'; _BR='bounded''_run'; _FT='from ti''me import'
{
  printf 's=$(%s); run\n' "$_DU"
  printf '[ $(( $(%s) - s )) -lt 5 ] || fail\n' "$_DU"
  printf '%s=0\n' "$_SEC"
  printf 'run\n'
  printf '[ "$%s" -lt 5 ] || fail\n' "$_SEC"
  printf '(( %s < 5 )) || fail\n' "$_SEC"
  printf "now(){ perl -M%s=time -e 'printf \"%%.3f\", time'; }\n" "$_HR"
  printf 't0="$(now)"; run; t1="$(now)"\n'
  printf "secs=\"\$(awk -v a=\"\$t0\" -v b=\"\$t1\" 'BEGIN { printf \"%%.2f\", b - a }')\"\n"
  printf 'best="$secs"\n'
  printf "awk -v s=\"\$best\" -v b=\"\$BOUND\" 'BEGIN { exit !(s > b) }' && fail\n"
  printf "pnow(){ python3 -c 'import time; print(%s)'; }\n" "$_PT"
  printf "p0=\$(pnow); run; ptook=\$(awk -v a=\"\$p0\" -v b=\"\$(pnow)\" 'BEGIN { print int(b - a) }')\n"
  printf '[ "$ptook" -lt 3 ] || fail\n'
  printf '%s 10 run_it || fail\n' "$_TO"
  printf '%s "$BOUND" run_it\n' "$_BR"
  printf '%s "$(wall_deadline 10)" run_it\n' "$_BR"
  printf "echo '%s 30 git push'\n" "$_TO"
  printf 'run "#1478 through it" "%s 30 git commit"\n' "$_TO"
  printf 'deadline=$((%s + 30)); [ "$%s" -ge "$deadline" ] && break\n' "$_SEC" "$_SEC"
  printf '[ $((%s - t0)) -lt "${FAKE_HANG_S:-300}" ] || break\n' "$_SEC"
  printf '[ $((%s - t0)) -lt "$LOOKUP_HANG_S" ] || break\n' "$_SEC"
  printf '%s 0 run_it\n' "$_BR"
  printf 'for zero in 00 000; do %s "$zero" run_it; done\n' "$_BR"
  printf 'times="$times $(( t1 - t0 ))"\n'
  printf "median=\"\$(printf '%%s\\\\n' \$times | sort -n | sed -n 2p)\"\n"
  printf '[ "$median" -lt 3000 ] || fail\n'
  printf "ratio=\"\$(awk -v s=\"\$secs\" -v b=\"\$best\" 'BEGIN { printf \"%%.1f\", b / s }')\"\n"
  printf '[ "$ratio" -le 8 ] || fail\n'
} > "$TMPROOT/payload/hooks/test-forms.sh"
probe="$(printf 'payload/hooks/test-forms.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 5 6 11 14 15 16 22 27 " ] \
  && check "#5677 date -u, a reset SECONDS, a clock read in a function by perl or python, a span carried into a median, a bound merely named HANG and a deadline kill by timeout or bounded_run are reported, and a deadline the yardstick scales, a zero deadline, the shared hang ceiling, a ratio, quoted text and a moment are not" ok \
  || check "#5677 date -u, a reset SECONDS, a clock read in a function by perl or python, a span carried into a median, a bound merely named HANG and a deadline kill by timeout or bounded_run are reported, and a deadline the yardstick scales, a zero deadline, the shared hang ceiling, a ratio, quoted text and a moment are not" "exit $probe_rc, lines '$probe_lines' where 2 5 6 11 14 15 16 22 27 were wanted:
$probe"
{
  printf '%s monotonic\n' "$_FT"
  printf 'start = monotonic()\n'
  printf 'run()\n'
  printf 'assert monotonic() - start < 5\n'
  printf '%s perf_counter as pc\n' "$_FT"
  printf 't = pc()\n'
  printf 'took = pc() - t\n'
  printf 'self.assertLess(took, 3)\n'
  printf 'while not done() and pc() - t < float(os.environ.get("FAKE_HANG_S", "300")):\n'
} > "$TMPROOT/payload/hooks/test_forms.py"
probe="$(printf 'payload/hooks/test_forms.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "4 8 " ] \
  && check "#5677 a clock imported from time by name, aliased or not, is still a clock" ok \
  || check "#5677 a clock imported from time by name, aliased or not, is still a clock" "exit $probe_rc, lines '$probe_lines' where 4 8 were wanted:
$probe"
{
  printf 'HANG_S=5\n'
  printf 't0=$%s\n' "$_SEC"
  printf '[ $((%s - t0)) -lt "$HANG_S" ] || fail\n' "$_SEC"
} > "$TMPROOT/payload/hooks/test-own-hang.sh"
probe="$(printf 'payload/hooks/test-own-hang.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
[ "$probe_rc" = 1 ] && [ "$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')" = "3 " ] \
  && check "#5677 a suite that sets the hang ceiling to its own number is judged by that number" ok \
  || check "#5677 a suite that sets the hang ceiling to its own number is judged by that number" "exit $probe_rc: $probe"
own_missed=""
while IFS= read -r form; do
  { printf '%s\n' "$form"; printf 't0=$%s\n' "$_SEC"; printf '[ $((%s - t0)) -lt "$HANG_S" ] || fail\n' "$_SEC"; } > "$TMPROOT/payload/hooks/test-own-hang.sh"
  probe="$(printf 'payload/hooks/test-own-hang.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
  [ "$probe_rc" = 1 ] && [ "$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')" = "3 " ] || own_missed="$own_missed [$form]"
done <<'FORMS'
export HANG_S=5 OTHER=1
HANG_S=5  # a short one
: "${HANG_S:=5}"
readonly HANG_S=5
declare -i HANG_S=5
if true; then HANG_S=5; fi
for HANG_S in 5; do :; done
FAKE_HANG_S=5 run_stand_in
HANG_S=5 && run
HANG_S=5 || true
HANG_S=5 | cat
FORMS
{ printf 'out="$(HANG_S=1 gate_wait never)"\n'; printf 't0=$%s\n' "$_SEC"; printf '[ $((%s - t0)) -lt "$HANG_S" ] || fail\n' "$_SEC"; } > "$TMPROOT/payload/hooks/test-own-hang.sh"
probe="$(printf 'payload/hooks/test-own-hang.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
[ "$probe_rc" = 0 ] && check "#5677 a hang ceiling handed to one command of the lib under test is not the suite's own, so the suite's comparison still reads the shared one" ok \
  || check "#5677 a hang ceiling handed to one command of the lib under test is not the suite's own, so the suite's comparison still reads the shared one" "exit $probe_rc: $probe"
[ -z "$own_missed" ] && check "#5677 the hang ceiling set to a number of its own is seen however it is set: export beside another name, a trailing comment, :=, readonly, declare, after then, by for, and before a command" ok \
  || check "#5677 the hang ceiling set to a number of its own is seen however it is set: export beside another name, a trailing comment, :=, readonly, declare, after then, by for, and before a command" "not seen:$own_missed"
{ printf 'export HANG_S="${SUITE_HANG_SECONDS:-300}" OTHER=1\n'; printf 't0=$%s\n' "$_SEC"; printf '[ $((%s - t0)) -lt "$HANG_S" ] || fail\n' "$_SEC"; } > "$TMPROOT/payload/hooks/test-own-hang.sh"
probe="$(printf 'payload/hooks/test-own-hang.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
[ "$probe_rc" = 0 ] && check "and one set from the shared ceiling beside another name is still the shared ceiling" ok \
  || check "and one set from the shared ceiling beside another name is still the shared ceiling" "exit $probe_rc: $probe"
own_missed=""
while IFS= read -r form; do
  { printf '%s perf_counter as pc\n' "$_FT"; printf '%s\n' "$form"; printf 't = pc()\n'; printf 'while not done() and pc() - t < float(os.environ.get("FAKE_HANG_S", "300")):\n'; } > "$TMPROOT/payload/hooks/test_own_hang.py"
  probe="$(printf 'payload/hooks/test_own_hang.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
  [ "$probe_rc" = 1 ] && [ "$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')" = "4 " ] || own_missed="$own_missed [$form]"
done <<'FORMS'
os.environ["FAKE_HANG_S"] = "5"
env = {"FAKE_HANG_S": "5", "PATH": path}
os.environ.setdefault("FAKE_HANG_S", "5")
FORMS
[ -z "$own_missed" ] && check "#5677 and in python, a suite putting its own number in the environment as the hang ceiling is judged by that number" ok \
  || check "#5677 and in python, a suite putting its own number in the environment as the hang ceiling is judged by that number" "not seen:$own_missed"
{
  printf 'if %s 5 run_it; then :; fi\n' "$_TO"
  printf 'while %s 5 poll; do :; done\n' "$_TO"
  printf '%s -s KILL 5 run_it\n' "$_TO"
  printf '%s 5s run_it\n' "$_TO"
  printf 'LC_ALL=C %s 5 run_it\n' "$_TO"
  printf '%s -s KILL "$(wall_deadline 5)" run_it\n' "$_TO"
  printf 'if %s "$(wall_deadline 5)" run; then :; fi\n' "$_TO"
  printf '%s 0s run_it\n' "$_TO"
} > "$TMPROOT/payload/hooks/test-forms.sh"
probe="$(printf 'payload/hooks/test-forms.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "1 2 3 4 5 " ] \
  && check "#5677 a deadline kill after if or while, with a signal option, in seconds with a unit, or behind a variable setting is reported, and a scaled or zero one is not" ok \
  || check "#5677 a deadline kill after if or while, with a signal option, in seconds with a unit, or behind a variable setting is reported, and a scaled or zero one is not" "exit $probe_rc, lines '$probe_lines' where 1 2 3 4 5 were wanted:
$probe"
{
  printf 'while ! %s 5 poll; do :; done\n' "$_TO"
  printf 'if ! %s 5 run_it; then fail; fi\n' "$_TO"
  printf '! %s 5 run_it\n' "$_TO"
  printf 'until ! %s 5 poll; do :; done\n' "$_BR"
  printf 'run || ! %s 5 run_it\n' "$_TO"
  printf 'env LC_ALL=C %s 5 run_it\n' "$_TO"
  printf 'command %s 5 run_it\n' "$_TO"
  printf 'exec %s 5 run_it\n' "$_TO"
  printf 'nice -n 5 %s 5 run_it\n' "$_TO"
  printf 'T=5; %s "$T" run_it\n' "$_TO"
  printf 'while ! %s "$(wall_deadline 5)" poll; do :; done\n' "$_TO"
  printf 'Z=0; %s "$Z" run_it\n' "$_TO"
} > "$TMPROOT/payload/hooks/test-forms.sh"
probe="$(printf 'payload/hooks/test-forms.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "1 2 3 4 5 6 7 8 9 10 " ] \
  && check "#5677 a deadline kill after !, behind env, command, exec or nice, or of a name set on the same line is reported, and a scaled or zero one is not" ok \
  || check "#5677 a deadline kill after !, behind env, command, exec or nice, or of a name set on the same line is reported, and a scaled or zero one is not" "exit $probe_rc, lines '$probe_lines' where 1 2 3 4 5 6 7 8 9 10 were wanted:
$probe"
_IO='import os, ti''me as t'; _ST='from ti''me import *'
{
  printf '%s\n' "$_IO"
  printf 's = t.monotonic()\n'
  printf 'assert t.monotonic() - s < 5\n'
  printf '%s\n' "$_ST"
  printf 'p = perf_counter()\n'
  printf 'assert perf_counter() - p < 5\n'
} > "$TMPROOT/payload/hooks/test_forms.py"
probe="$(printf 'payload/hooks/test_forms.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "3 6 " ] \
  && check "#5677 time imported beside another module under another name, and every clock taken by from time import *, are clocks too" ok \
  || check "#5677 time imported beside another module under another name, and every clock taken by from time import *, are clocks too" "exit $probe_rc, lines '$probe_lines' where 3 6 were wanted:
$probe"
_IT='import ti''me as t'; _DT='from date''time import datetime'; _DN='date''time.now()'
{
  printf '%s\n' "$_IT"
  printf 's = t.monotonic()\n'
  printf 'run()\n'
  printf 'assert t.monotonic() - s < 5\n'
  printf '%s\n' "$_DT"
  printf 'd0 = %s\n' "$_DN"
  printf 'took = (%s - d0).total_seconds()\n' "$_DN"
  printf 'assert took < 3\n'
} > "$TMPROOT/payload/hooks/test_forms.py"
probe="$(printf 'payload/hooks/test_forms.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "4 8 " ] \
  && check "#5677 time imported under another name, and datetime.now(), are clocks too" ok \
  || check "#5677 time imported under another name, and datetime.now(), are clocks too" "exit $probe_rc, lines '$probe_lines' where 4 8 were wanted:
$probe"
{
  printf 'const t = %s\n' "$_P"
  printf 'expect(%s - t).toBeLessThan(100)\n' "$_P"
  printf 'const took = %s - t\n' "$_P"
  printf 'expect(took).toBeLessThan(50)\n'
  printf 'const a = %s\n' "$_N"
  printf 'expect(%s - a < 10).toBe(true)\n' "$_N"
  printf 'const at = %s - 86400000\n' "$_N"
  printf 'const ratio = took / Math.max(other, 0.05)\n'
  printf 'expect(ratio).toBeLessThan(4)\n'
  printf 'return %s - t\n' "$_P"
} > "$TMPROOT/payload/mods/m/tests/probe.test.ts"
probe="$(printf 'payload/mods/m/tests/probe.test.ts\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 4 6 " ] \
  && check "a mod test's span held to a bound is reported, and a fixture's date, a ratio of two spans and a span handed back are not" ok \
  || check "a mod test's span held to a bound is reported, and a fixture's date, a ratio of two spans and a span handed back are not" "exit $probe_rc, lines '$probe_lines' where 2 4 6 were wanted:
$probe"
mkdir -p "$TMPROOT/tests"
{
  printf 'now="$(%s)"; start="$(%s)"\n' "$_D" "$_D"
  printf 'RUN_CEILING="$(wall_deadline 30)"\n'
  printf 'if [ "$(( now - start ))" -ge "$RUN_CEILING" ]; then why=ceiling; break; fi\n'
  printf 'RUN_FLAT=30\n'
  printf 'if [ "$(( now - start ))" -ge "$RUN_FLAT" ]; then why=ceiling; break; fi\n'
  printf '[ "$(( now - start ))" -ge 5 ] && echo slow\n'
} > "$TMPROOT/tests/test-claude-sync.sh"
probe="$(printf 'tests/test-claude-sync.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "5 6 " ] \
  && check "#5677 a span held to a bound the yardstick scaled (a name set from wall_deadline) is not reported, and one held to a flat number, named or not, is, in the sync suite as anywhere" ok \
  || check "#5677 a span held to a bound the yardstick scaled (a name set from wall_deadline) is not reported, and one held to a flat number, named or not, is, in the sync suite as anywhere" "exit $probe_rc, lines '$probe_lines' where 5 6 were wanted:
$probe"
{
  printf '_given="$SUITE_TIMEOUT"\n'
  printf 'CEIL="$(wall_deadline "$SUITE_TIMEOUT")"\n'
  printf 'suite_deadline_arm "$(( _given + 60 ))"\n'
  printf 'suite_deadline_arm "$(( $(wall_scaled "$_given") + 60 ))"\n'
  printf 'wall_begin row; out="$(run_it)"\n'
  printf 'wall_within 8 15; rc=$?; took="$WALL_TOOK"\n'
  printf 'check "row" "$([ "$rc" = 0 ] && echo ok || echo "took=${took}s")"\n'
  printf 'wall_begin row2; out="$(run_it)"\n'
  printf 'wall_within 8 15; rc=$?; said="$WALL_SAID"\n'
  printf 'check "row2 ($said)" \\\n'
  printf '  "[ $rc = 0 ]"\n'
  printf 'wall_begin row3; run_it\n'
  printf 'if wall_within 5; then pass; else\n'
  printf '  fail "row3 took $WALL_TOOK s"; fi\n'
  printf 'wall_begin row4; run_it\n'
  printf 'if wall_within 5; then pass; else\n'
  printf '  fail "row4 $WALL_SAID"; fi\n'
  printf 'wall_begin row5; run_it; wall_within 5 && n=$((n + 1)); words="$words; $WALL_SAID"\n'
  printf 'wall_begin row6; out="$(run_it)"; wall_took; t="$WALL_TOOK"\n'
  printf 'check "row6" "took ${t}s"\n'
} > "$TMPROOT/tests/test-armed.sh"
probe="$(printf 'tests/test-armed.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "3 7 13 " ] \
  && check "#5677 a fixed margin added to a figure the yardstick scales elsewhere, and a timed row's failure that drops the ceiling it was judged by, are reported; one scaled from the same reading, and a message carrying WALL_SAID, are not" ok \
  || check "#5677 a fixed margin added to a figure the yardstick scales elsewhere, and a timed row's failure that drops the ceiling it was judged by, are reported; one scaled from the same reading, and a message carrying WALL_SAID, are not" "exit $probe_rc, lines '$probe_lines' where 3 7 13 were wanted:
$probe"
{
  printf 'started = wy.begin("x")\n'
  printf 'done = subprocess.run(cmd, timeout=20)\n'
  printf 'quick, said = wy.within(started, 10, 20)\n'
  printf 'row(quick, "x", said)\n'
  printf 'started = wy.begin("y")\n'
  printf 'done = subprocess.run(cmd, timeout=wy.scaled(started, 20))\n'
  printf 'quick, said = wy.within(started, 10, 20)\n'
  printf 'row(quick, "y", said)\n'
  printf 'quick, _ = wy.within(started, 10)\n'
  printf 'done = subprocess.run(cmd, timeout=20)\n'
} > "$TMPROOT/tests/test_armed.py"
probe="$(printf 'tests/test_armed.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 9 " ] \
  && check "#5677 a fixed timeout= inside a span the yardstick judges, and a judgement whose words are thrown away, are reported in python; one scaled from the span's own reading, and one outside any span, are not" ok \
  || check "#5677 a fixed timeout= inside a span the yardstick judges, and a judgement whose words are thrown away, are reported in python; one scaled from the span's own reading, and one outside any span, are not" "exit $probe_rc, lines '$probe_lines' where 2 9 were wanted:
$probe"
{
  printf '%s\n' 'wall_begin hung'
  printf '%s\n' '_k="$(wall_scaled 4)"; _far="$(wall_scaled 600)"'
  printf '%s\n' '_k2=$_k'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet SUITE_TIMEOUT=$_k SUITE_STALL_TIMEOUT=0 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet SUITE_TIMEOUT=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet SUITE_TIMEOUT=$_far \'
  printf '%s\n' '  SUITE_STALL_TIMEOUT=$_raw SUITE_POLL_INTERVAL=1 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet SUITE_TIMEOUT=$_k2 bash run 2>&1)"'
  printf '%s\n' 'out="$(SUITE_TIMEOUT=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet TIMEOUT=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet DEADLINE=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet WAIT_S=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet TIMEOUT_SECONDS=4 bash run 2>&1)"'
  printf '%s\n' 'out="$(WALL_YARDSTICK_UNIT=quiet TIMEOUT=$_k bash run 2>&1)"'
} > "$TMPROOT/tests/test-quiet.sh"
probe="$(printf 'tests/test-quiet.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "5 7 10 11 12 13 " ] \
  && check "#5677 a nested run pinned to the quiet yardstick and handed a deadline its parent did not scale is reported, bare TIMEOUT, DEADLINE, WAIT_S and TIMEOUT_SECONDS included; one handed a figure from wall_scaled, a copy of one, or 0, and an unpinned run, are not" ok \
  || check "#5677 a nested run pinned to the quiet yardstick and handed a deadline its parent did not scale is reported, bare TIMEOUT, DEADLINE, WAIT_S and TIMEOUT_SECONDS included; one handed a figure from wall_scaled, a copy of one, or 0, and an unpinned run, are not" "exit $probe_rc, lines '$probe_lines' where 5 7 10 11 12 13 were wanted:
$probe"
_HR='Time::Hi''Res'
{
  printf "now(){ perl -M%s=time -e 'printf \"%%.3f\", time'; }\n" "$_HR"
  printf 'answer(){ t0="$(now)"; run_it; t1="$(now)"; SECS="$(awk -v a="$t0" -v b="$t1" '"'"'BEGIN { printf "%%.2f", b - a }'"'"')"; }\n'
  printf 'got="$( answer "$FIX/a.json"; printf '"'"'%%s'"'"' "$SECS" )"\n'
  printf 'awk -v s="$got" '"'"'BEGIN { exit !(s + 0 < 3) }'"'"' && echo ok\n'
  printf 'echoed="$( answer "$FIX/b.json"; echo "$SECS" )"\n'
  printf 'awk -v e="$echoed" '"'"'BEGIN { exit !(3 > e + 0) }'"'"' && echo ok\n'
  printf 'path="$FIX/$SECS.txt"\n'
} > "$TMPROOT/payload/hooks/test-forms.sh"
probe="$(printf 'payload/hooks/test-forms.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "4 6 " ] \
  && check "#5677 a span printed out of a command substitution that names a path, and judged in awk past a + 0, is reported" ok \
  || check "#5677 a span printed out of a command substitution that names a path, and judged in awk past a + 0, is reported" "exit $probe_rc, lines '$probe_lines' where 4 6 were wanted:
$probe"
for ext in tsx mjs; do
  cp "$TMPROOT/payload/mods/m/tests/probe.test.ts" "$TMPROOT/payload/mods/m/tests/probe.test.$ext"
  probe="$(printf 'payload/mods/m/tests/probe.test.%s\n' "$ext" | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
  probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
  [ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 4 6 " ] \
    && check "#5677 a .test.$ext test is read as a typescript one is" ok \
    || check "#5677 a .test.$ext test is read as a typescript one is" "exit $probe_rc, lines '$probe_lines' where 2 4 6 were wanted"
done
cp "$TMPROOT/payload/mods/m/tests/probe.test.ts" "$TMPROOT/payload/mods/m/tests/probe.test.js"
probe="$(printf 'payload/mods/m/tests/probe.test.js\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 4 6 " ] \
  && check "#5677 a javascript test is read as a typescript one is" ok \
  || check "#5677 a javascript test is read as a typescript one is" "exit $probe_rc, lines '$probe_lines' where 2 4 6 were wanted:
$probe"
{
  printf '%s=0\n' "$_SEC"
  printf 'run\n'
  printf 'took=$%s\n' "$_SEC"
  printf 'if [ "$took" -le 25 ]; then ok; fi\n'
  printf "[ '\$took' -lt 15 ]\n"
  printf "[ \$((\$%s)) -lt 15 ]\n" "$_SEC"
  printf "s=\$EPOCH%s\n" "$_SEC"
  printf "[ '\$((EPOCH%s - s))' -lt 5 ]\n" "$_SEC"
} > "$TMPROOT/payload/hooks/test-forms.sh"
probe="$(printf 'payload/hooks/test-forms.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "4 5 6 8 " ] \
  && check "#5677 a reset clock copied into a name and compared later, a span in single quotes, and EPOCHSECONDS read bare in arithmetic are reported" ok \
  || check "#5677 a reset clock copied into a name and compared later, a span in single quotes, and EPOCHSECONDS read bare in arithmetic are reported" "exit $probe_rc, lines '$probe_lines' where 4 5 6 8 were wanted:
$probe"
{
  printf 'import time\n'
  printf 'raised, named = %s, e.timeout\n' "$_M"
  printf 'print(%s - raised < 15)\n' "$_M"
  printf 'x, y = 1, %s\n' "$_M"
  printf 'assert %s - y < 5\n' "$_M"
  printf 'assert %s - named < 5\n' "$_M"
} > "$TMPROOT/payload/hooks/test_forms.py"
probe="$(printf 'payload/hooks/test_forms.py\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "3 5 " ] \
  && check "#5677 a clock read in a tuple assignment is credited to the name in its own place, and the name beside it is not a clock" ok \
  || check "#5677 a clock read in a tuple assignment is credited to the name in its own place, and the name beside it is not a clock" "exit $probe_rc, lines '$probe_lines' where 3 5 were wanted:
$probe"
cp "$TMPROOT/payload/hooks/test-probe.sh" "$TMPROOT/payload/hooks/probe-not-a-test.sh"
probe="$(printf 'payload/hooks/probe-not-a-test.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
[ "$probe_rc" = 0 ] && check "a file that is not a test is not judged" ok || check "a file that is not a test is not judged" "exit $probe_rc: $probe"
{
  printf 'began=$%s\n' "$_SEC"
  printf "cat > \"\$W/fixture.py\" <<'EOS'\n"
  printf 'def old(pid):\n'
  printf '    began = kernel_began(pid)\n'
  printf '    return time.time() - began > 60\n'
  printf 'EOS\n'
  printf "cat > \"\$W/stub.py\" <<'EOS'\n"
  printf 'began = %s\n' "$_M"
  printf 'assert %s - began < 5\n' "$_M"
  printf 'EOS\n'
  printf '[ $((%s - began)) -lt 9 ] || fail\n' "$_SEC"
} > "$TMPROOT/payload/hooks/test-heredoc.sh"
probe="$(printf 'payload/hooks/test-heredoc.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "9 11 " ] \
  && check "a heredoc is a program of its own: a name its body sets from no clock is not one the script around it set from the clock, and a row in its body is still reported" ok \
  || check "a heredoc is a program of its own: a name its body sets from no clock is not one the script around it set from the clock, and a row in its body is still reported" "exit $probe_rc, lines '$probe_lines' where 9 11 were wanted:
$probe"
for after in 'echo "SUITE-PART-UNMEASURED $row, because every reading was slow"' 'check "$row" "every reading was slow"'; do
  {
    printf 'tries=0\n'
    printf 'while [ "$tries" -lt 5 ]; do\n'
    printf '  tries=$((tries + 1)); s=$(%s); got="$(read_it)"; took=$(( $(%s) - s ))\n' "$_D" "$_D"
    printf '  if [ "$took" -le 1 ]; then is "$row" "$got" "$want"; return; fi\n'
    printf 'done\n'
    printf '%s\n' "$after"
  } > "$TMPROOT/payload/hooks/test-retry.sh"
  probe="$(printf 'payload/hooks/test-retry.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
  case "$after" in
    *UNMEASURED*) [ "$probe_rc" = 0 ] && check "a reading retried while slow, said UNMEASURED once every try was slow, judges nothing by the clock and is not reported" ok \
      || check "a reading retried while slow, said UNMEASURED once every try was slow, judges nothing by the clock and is not reported" "exit $probe_rc: $probe" ;;
    *) [ "$probe_rc" = 1 ] && [ "$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')" = "4 " ] \
      && check "and the same loop that fails once every try was slow is reported" ok \
      || check "and the same loop that fails once every try was slow is reported" "exit $probe_rc: $probe" ;;
  esac
done

if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "SUITE-PART-UNMEASURED the repository's own tests, because $DIR/.. is not the payload of a claude-config checkout"
else
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  tests_n="$(printf '%s\n' "$FILES" | grep -c -E '(^|/)(test-[^/]*\.sh|test_[^/]*\.py|[^/]*\.test\.(ts|tsx|js|mjs))$')"
  [ "$tests_n" -gt 0 ] && check "the tests to judge were listed ($tests_n)" ok \
    || check "the tests to judge were listed" "lib/repo-files.sh gave no test for $ROOT, so nothing below was read"
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT")"; found_rc=$?
  [ "$found_rc" = 0 ] && [ -z "$found" ] \
    && check "no test judges its subject by the wall clock outside the shared yardstick" ok \
    || check "no test judges its subject by the wall clock outside the shared yardstick" "exit $found_rc; these do, and a busy Mac fails them with nothing broken:
$found
  Time the subject with wall_begin and judge it with wall_within <quiet Mac seconds> [<the fault's own wait>]
  from hooks/lib/wall-yardstick.sh (wall_yardstick.begin and within from python), or judge a count
  of the work done, or the ratio of two spans timed turn about in the same run, instead."
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
