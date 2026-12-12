#!/usr/bin/env bash
# Tests for tools/clock-mix.py, and the scan itself over every shell suite in the repository: no case
# makes the same call twice, once on a pinned clock and once on the real one (claude-config#4987).
# The first fixture is the real case: test-merge-ahead.sh as it stood before #4985, which ran the
# price helper with GH_ALLOWANCE_NOW=1796938000 and then ran it again on the real clock, and turned
# main red once the real date passed the pin by a day.
#
# This catches the shell shape on the day it is written. Every other way a test can lean on the
# real date (another spelling, another language, a fixture date) is found by the nightly run at a
# shifted clock, .github/workflows/shifted-clock.yml.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/clock-mix.py"
REPO="$(bash "$DIR/../payload/hooks/lib/checkout-root.sh" "$DIR/../payload" 2>/dev/null || true)"
if [ -z "$REPO" ]; then
  echo "SUITE-NOT-RUN $DIR/../payload is not the payload of a claude-config checkout, so there is no tree to scan."
  exit 0
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/clock-mix.XXXXXXXX")" || WORK=""
case "${WORK%/}" in ''|/) echo "FAIL: no throwaway folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;; esac
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; [ -z "${2:-}" ] || echo "  ${2:0:3000}"; }
has(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1" "expected to contain [$2], got: $3"; fi; }
lacks(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1" "expected NOT to contain [$2], got: $3"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then ok; else bad "$1" "exit $3, expected $2: $4"; fi; }

# scan <name> <text>: writes the text as a suite and scans it alone; sets out and rc. The fixtures
# spell each clock setting with an @ (X_@NOW=), taken out here, so this file holds none of the shape
# it forbids and the scan of the real tree does not find its own fixtures.
scan(){
  mkdir -p "$WORK/t"
  printf '%s\n' "${2//@/}" > "$WORK/t/test-$1.sh"
  out="$(printf 't/test-%s.sh\n' "$1" | python3 -B "$TOOL" --root "$WORK" 2>"$WORK/err")"; rc=$?
}
# found <what> <name> <line> <call>: the last scan found the call at that line of test-<name>.sh, in
# the finding's own words. Exit 1 alone is not enough: a crash exits 1 too.
found(){
  exits "$1" 1 "$rc" "$out"
  has "... in the finding's own words" "t/test-$2.sh:$3: \`$4\` runs on the real clock, and line" "$out"
  lacks "... and not a crash" "Traceback" "$out$(cat "$WORK/err")"
}

# ---- the real case: test-merge-ahead.sh before #4985 ----
scan before4985 'world; echo 502 > "$FX/remaining"
out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_@NOW=1796938000 GHA_FAKE_ALLOWANCE="core 0 5000 1796938557" GHA_FAKE_REMAINING_FILE="$FX/remaining" price)"
check_eq "a price stopped at the floor" "price: unreadable allowance-floor calls=4" "$out"
out="$(GH_ALLOWANCE_WAIT=0 price)"
check_eq "run again, it gives the same price" "$WHOLE" "$out"'
exits "the run again on the real clock, in the case that pinned it, is found" 1 "$rc" "$out"
has "... naming its line and the line that pinned it" "t/test-before4985.sh:4: \`price\` runs on the real clock, and line 2 makes the same call with GH_ALLOWANCE_NOW=1796938000" "$out"
has "... and saying what to do" "so set GH_ALLOWANCE_NOW here too" "$out"

# ---- and as #4985 fixed it: both runs pinned ----
scan after4985 'out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_@NOW=1796938000 price)"
AGAIN=1796938600
out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_@NOW=$AGAIN price)"'
exits "the same case with both runs pinned is clean" 0 "$rc" "$out"

# ---- every way a pin is fixed ----
scan viavar 'T0=1796938000
code(){ bash "$HOOK"; }
DRAFT_@NOW=$((T0 + 60)) code
code'
exits "a pin through arithmetic on a variable set to digits is a pin" 1 "$rc" "$out"
has "... and the call without it is named" "t/test-viavar.sh:4:" "$out"
scan viajq 'export WHEN="$(jq -rn '"'"'"2026-11-30T00:00:01Z" | fromdateiso8601'"'"')"
X_@CLOCK="$WHEN" bash "$TOOL" check
bash "$TOOL" check'
found "a pin to a date parsed from literal text is a pin" viajq 3 'bash "$TOOL" check'
scan viadate 'MY_@TODAY=$(date -u -d "2026-12-10" +%s) run_it
run_it'
found "a pin to date -d of literal text is a pin" viadate 2 'run_it'
scan inbackticks 'x=`A_@NOW=5 tick`; y=`tick`'
found "calls inside backticks are read" inbackticks 1 'tick'
# The names a clock setting can have: one whole part of the name, alone or between underscores.
scan barenow '@NOW=1796938000 tick
tick'
found "a setting named NOW alone is a clock" barenow 2 'tick'
scan bareclock '@CLOCK=1796938000 tick
tick'
found "... and CLOCK alone" bareclock 2 'tick'
scan baretoday '@TODAY=1796938000 tick
tick'
found "... and TODAY alone" baretoday 2 'tick'
scan inaword 'UNKNOWN=1796938000 tick
tick'
exits "a name holding NOW inside a word is not a clock" 0 "$rc" "$out"
# A redirect to a file descriptor is part of its call, never where one call ends.
scan redirect 'X_@NOW=1796938000 run 2>&1 | tail -1
run 2>&1 | tail -1'
found "a call redirecting to a descriptor is read whole" redirect 2 'run 2>&1'
scan redirects 'X_@NOW=1796938000 run >&2 first
run >&2 second'
exits "... so two calls differing after the redirect are not the same call" 0 "$rc" "$out"
scan closefd 'X_@NOW=1796938000 run <&- one
run <&- two'
exits "... nor after a descriptor closed" 0 "$rc" "$out"
scan continued 'out="$(A_@NOW=1796938000 \
  bash "$TOOL" price)"
out="$(bash "$TOOL" \
  price)"'
exits "a call continued over lines is read whole" 1 "$rc" "$out"
has "... and named by its first line" "t/test-continued.sh:3: \`bash \"\$TOOL\" price\` runs on the real clock, and line 1" "$out"

# ---- what is not the shape ----
scan realderived 'LATER="$(( $(date +%s) + 3600 ))"
out="$(MEMORY_BACKUP_@NOW="$LATER" mb drill 2>&1)"
out="$(mb drill 2>&1)"'
exits "a pin read from the real clock moves with it, so it is not a pin" 0 "$rc" "$out"
scan otherargs 'out=$(ACCOUNT_ROOM_@NOW="$NOW" /bin/sh "$BIN/browser.sh" signed-out)
out=$(/bin/sh "$BIN/browser.sh" logout)
NOW=1791245000'
exits "a different call (other arguments) is not the same call" 0 "$rc" "$out"
scan twocases 'X_@NOW=1796938000 tick

tick'
exits "the same call in another case (after a blank line) is not judged" 0 "$rc" "$out"
scan wholefile 'export HOOK_@NOW=1796938000
HOOK_@NOW=1796938100 fire
fire'
exits "a setting assigned for the whole file is carried by every call" 0 "$rc" "$out"
scan inbody 'NOW=5
sweep(){ bash "$MA" sweep --now "${SWEEP_NOW:-$NOW}"; }
SWEEP_@NOW=99 sweep
sweep'
exits "a function whose own body sets the clock carries it" 0 "$rc" "$out"
scan unresolved 'start(){ P_@NOW="$1" bash "$HOOK"; }
P_@NOW="$2" bash "$HOOK"
bash "$HOOK"'
exits "a value it cannot resolve is not judged" 0 "$rc" "$out"
scan comment '# X_@NOW=1796938000 tick
tick'
exits "a comment is not a call" 0 "$rc" "$out"
scan notseam 'WAIT=0 tick
tick'
exits "a setting that is not a clock is not judged" 0 "$rc" "$out"
scan notasuite 'X_@NOW=1 tick
tick'
mv "$WORK/t/test-notasuite.sh" "$WORK/t/notasuite.sh"
out="$(printf 't/notasuite.sh\n' | python3 -B "$TOOL" --root "$WORK" 2>&1)"; rc=$?
exits "a file not named test-*.sh is not read" 0 "$rc" "$out"
has "... and says how many suites it read" "read 0 shell suite(s)" "$out"
out="$(printf '' | python3 -B "$TOOL" --root "$WORK/none" 2>&1)"; rc=$?
exits "a root that is not a folder cannot be scanned" 2 "$rc" "$out"
scan locked 'tick'
chmod 000 "$WORK/t/test-locked.sh"
if [ -r "$WORK/t/test-locked.sh" ]; then
  echo "SUITE-PART-UNMEASURED an unreadable listed suite: $WORK/t/test-locked.sh is still readable with no permissions (run as root?), so one cannot be made here"
else
  out="$(printf 't/test-locked.sh\n' | python3 -B "$TOOL" --root "$WORK" 2>&1)"; rc=$?
  exits "a listed suite that cannot be read stops the scan as unable to run, not as a finding" 2 "$rc" "$out"
  has "... naming it" "t/test-locked.sh" "$out"
  lacks "... and not as a crash" "Traceback" "$out"
fi
chmod 644 "$WORK/t/test-locked.sh"

# ---- the real tree ----
files="$(bash "$DIR/../payload/hooks/lib/repo-files.sh" "$REPO" 2>/dev/null)"
[ -n "$files" ] && ok || bad "the files to judge were listed" "lib/repo-files.sh gave nothing for $REPO"
out="$(printf '%s\n' "$files" | python3 -B "$TOOL" --root "$REPO" 2>"$WORK/err")"; rc=$?
read_n="$(sed -n 's/^clock-mix: read \([0-9]*\) shell suite(s)$/\1/p' "$WORK/err")"
[ "${read_n:-0}" -ge 100 ] && ok || bad "the scan read the repository's shell suites" "it read ${read_n:-none}: $(cat "$WORK/err")"
exits "no shell suite in the repository makes one call on a pinned clock and again on the real one" 0 "$rc" "$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
