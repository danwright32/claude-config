#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans hooks/ skills/ mods/ tests/ tools/
# No test judges its subject by the wall clock outside the shared yardstick (claude-config#5677).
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

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)" | sed '2,$s/^/  /'; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/wall-clock-rows.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "test-wall-clock-rows: refusing to run: throwaway directory came back as '$TMPROOT'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

REF="$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import wall_yardstick as w; print(w.REF_UNIT)' "$DIR/lib")"
case "$REF" in ''|*[!0-9.]*) check "the yardstick's quiet Mac reading is readable" "it read '$REF'"; REF=0.04 ;; esac
FOUR="$(awk -v r="$REF" 'BEGIN { printf "%.4f", 4 * r }')"

# ---------------------------------------------------------------------------
# The helper, with the yardstick's reading SET rather than measured, so each verdict is the one asked
# for on any machine (L290): a quiet Mac's reading, then one four times slower.
# ---------------------------------------------------------------------------
. "$DIR/lib/wall-yardstick.sh"
run_row(){   # <unit> <plant seconds> <ceiling> [fault] -> "<rc>" and the stderr in $TMPROOT/err
  WALL_YARDSTICK_UNIT="$1" WALL_YARDSTICK_PLANT="row=$2" bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin row; shift; wall_within "$@"; echo "$?|$WALL_SAID"' _ "$DIR" "${@:3}" 2> "$TMPROOT/err"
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
r="$(run_row "$FOUR" 0 1 3)"
[ "${r%%|*}" = 0 ] && grep -q '^SUITE-PART-UNMEASURED row: .*reaches the 3 s the fault it guards takes' "$TMPROOT/err" \
  && check "where the scaled ceiling reaches the fault's own wait, the row is said UNMEASURED, not passed in silence" ok \
  || check "where the scaled ceiling reaches the fault's own wait, the row is said UNMEASURED, not passed in silence" "$r / $(cat "$TMPROOT/err")"
r="$(run_row "$REF" 0 1 3)"
[ "${r%%|*}" = 0 ] && [ ! -s "$TMPROOT/err" ] && check "and below it, on a quiet Mac, the row judges and says nothing more" ok \
  || check "and below it, on a quiet Mac, the row judges and says nothing more" "$r / $(cat "$TMPROOT/err")"
r="$(bash -c '. "$1/lib/wall-yardstick.sh"; wall_within 5; echo "$?|$WALL_SAID"' _ "$DIR")"
[ "${r%%|*}" = 1 ] && check "a judgement with no wall_begin reading fails, never passes as instant" ok || check "a judgement with no wall_begin reading fails, never passes as instant" "$r"
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_PLANT='other=0,*=1' bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin any; wall_at_least 1; echo "$?"' _ "$DIR")"
[ "$r" = 0 ] && check "wall_at_least holds for a wait that lasted, and a plant of * reaches every row" ok \
  || check "wall_at_least holds for a wait that lasted, and a plant of * reaches every row" "$r"
r="$(WALL_YARDSTICK_UNIT="$REF" bash -c '. "$1/lib/wall-yardstick.sh"; wall_begin; wall_at_least 3; echo "$?"' _ "$DIR")"
[ "$r" = 1 ] && check "and fails one that did not" ok || check "and fails one that did not" "$r"
python3 "$YARD" within x 1 2 > /dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && check "the yardstick refuses a clock it cannot read" ok || check "the yardstick refuses a clock it cannot read" "exit $rc"
u="$(python3 "$YARD" unit)"
python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) > 0 else 1)' "$u" 2>/dev/null \
  && check "the yardstick reads a time above zero on this machine ($u s)" ok || check "the yardstick reads a time above zero on this machine" "it read '$u'"
r="$(WALL_YARDSTICK_UNIT="$REF" WALL_YARDSTICK_PLANT='row=1.5' python3 -c '
import sys
sys.path.insert(0, sys.argv[1])
import wall_yardstick as w
s = w.begin("row")
ok, said = w.within(s, 1)
print("%s|%s" % (ok, said))' "$DIR/lib")"
case "$r" in False\|*"ceiling of 1.0 s"*) check "a python row judges through the same helper, and fails its planted slowdown" ok ;;
  *) check "a python row judges through the same helper, and fails its planted slowdown" "$r" ;; esac

# ---------------------------------------------------------------------------
# The scan sees every spelling of a row, and none of what is not one, before the tree is asked (L1).
# The clock words are assembled, so this file holds no row for the scan to find.
# ---------------------------------------------------------------------------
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
  printf 'wall_begin row; run; wall_within 12 30 || fail\n'
} > "$TMPROOT/payload/hooks/test-probe.sh"
probe="$(printf 'payload/hooks/test-probe.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
probe_lines="$(printf '%s\n' "$probe" | awk -F: 'NF { printf "%s ", $2 }')"
[ "$probe_rc" = 1 ] && [ "$probe_lines" = "2 4 5 7 8 10 " ] \
  && check "shell and python rows are reported, and a hang ceiling, a deadline, a fixture's date, a comment and the helper are not" ok \
  || check "shell and python rows are reported, and a hang ceiling, a deadline, a fixture's date, a comment and the helper are not" "exit $probe_rc, lines '$probe_lines' where 2 4 5 7 8 10 were wanted:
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
cp "$TMPROOT/payload/hooks/test-probe.sh" "$TMPROOT/payload/hooks/probe-not-a-test.sh"
probe="$(printf 'payload/hooks/probe-not-a-test.sh\n' | python3 "$SCAN" --root "$TMPROOT")"; probe_rc=$?
[ "$probe_rc" = 0 ] && check "a file that is not a test is not judged" ok || check "a file that is not a test is not judged" "exit $probe_rc: $probe"

# ---------------------------------------------------------------------------
# The real tree: none at all, anywhere.
# ---------------------------------------------------------------------------
LEFT_TO_OTHERS="payload/skills/verification-guides/scripts/test_egress.py 5625
payload/skills/verification-guides/scripts/test_egress_refusing.py 5625
payload/skills/verification-guides/scripts/test_shoot_native.py 5625"
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "SUITE-PART-UNMEASURED the repository's own tests, because $DIR/.. is not the payload of a claude-config checkout"
else
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  tests_n="$(printf '%s\n' "$FILES" | grep -c -E '(^|/)(test-[^/]*\.sh|test_[^/]*\.py|[^/]*\.test\.ts)$')"
  [ "$tests_n" -gt 0 ] && check "the tests to judge were listed ($tests_n)" ok \
    || check "the tests to judge were listed" "lib/repo-files.sh gave no test for $ROOT, so nothing below was read"
  found="$(printf '%s\n' "$FILES" | python3 "$SCAN" --root "$ROOT")"; found_rc=$?
  while read -r left_path left_issue; do
    [ -n "$left_path" ] || continue
    left_n="$(printf '%s\n' "$found" | grep -c -F "$left_path:")"
    if [ "$left_n" -gt 0 ]; then
      echo "SUITE-PART-UNMEASURED $left_path: $left_n wall clock rows left to claude-config#$left_issue, whose work holds that file (claude-config#5677)"
      found="$(printf '%s\n' "$found" | grep -v -F "$left_path:")"
    else
      check "$left_path is held out of this check only while it has rows" "it has none left, so take it out of LEFT_TO_OTHERS in $(basename "$0")"
    fi
  done <<< "$LEFT_TO_OTHERS"
  [ -z "$found" ] && found_rc=0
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
