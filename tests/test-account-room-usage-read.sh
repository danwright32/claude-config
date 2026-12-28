#!/bin/bash
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$ROOT/payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite has no ceiling for its waits. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
READ="$ROOT/payload/mods/account-room/bin/usage-read.py"
pass=0; fail=0
same(){
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: ${2:0:1500}"; echo "  actual:   ${3:0:1500}"; fi
}
if ! command -v python3 >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED the usage report's reader runs under python3, which this machine lacks"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
fi
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-account-room-usage.XXXXXX")"
trap 'rm -rf "$TMPROOT"' EXIT
BASE="$TMPROOT/state/account-room/fable-week-acct"
RAN="$TMPROOT/ran"
GATE="$TMPROOT/gate"
T0=1791115200000
EVERY=1800000

cat > "$TMPROOT/report.sh" <<'SH'
#!/bin/bash
echo "in $PWD" >> "$1"
echo "a report"
echo "a word on standard error" >&2
exit "$2"
SH
cat > "$TMPROOT/held.sh" <<'SH'
#!/bin/bash
echo "$$" >> "$1"
for ((look = 0; look < 6000; look++)); do
  [ -e "$2" ] && break
  sleep 0.05
done
echo "a report"
SH
ask(){
  python3 -I "$READ" --base "$BASE" --now "$1" --every "$EVERY" -- "${@:2}"
}
runs(){ if [ -f "$RAN" ]; then wc -l < "$RAN" | tr -d ' '; else echo 0; fi; }

out="$(ask "$T0" bash "$TMPROOT/report.sh" "$RAN" 0)"
same "the first ask runs the command and hands back its exit code and both its outputs" \
  '{"outcome": "ran", "code": 0, "stdout": "a report\n", "stderr": "a word on standard error\n"}' "$out"
same "the command runs in the state folder, never in the project the session is in" "in $(cd "$TMPROOT/state/account-room" && pwd -P)" "$(sed 's#^in /var/#in /private/var/#' "$RAN")"
same "when the read started is on disk" "$T0" "$(cat "$BASE.started")"

out="$(ask $((T0 + EVERY - 1)) bash "$TMPROOT/report.sh" "$RAN" 0)"
same "inside the 30 minutes nothing is run" '{"outcome": "not-due", "last": 1791115200000} 1' "$out $(runs)"
out="$(ask $((T0 - 5)) bash "$TMPROOT/report.sh" "$RAN" 0)"
same "a session whose clock was read a moment before the last read started runs nothing" '{"outcome": "not-due", "last": 1791115200000} 1' "$out $(runs)"

out="$(ask $((T0 + EVERY)) bash "$TMPROOT/report.sh" "$RAN" 7)"
same "30 minutes on it runs again, and a command that fails is handed back as its own code" \
  '{"outcome": "ran", "code": 7, "stdout": "a report\n", "stderr": "a word on standard error\n"} 2' "$out $(runs)"
out="$(ask $((T0 + EVERY + 60000)) bash "$TMPROOT/report.sh" "$RAN" 0)"
same "a read that failed is not run again before its 30 minutes are up" '{"outcome": "not-due", "last": 1791117000000} 2' "$out $(runs)"

rm -f "$RAN" "$BASE.started"
ask "$T0" bash "$TMPROOT/held.sh" "$RAN" "$GATE" > "$TMPROOT/first" 2>&1 &
first=$!
hang_wait '[ -s "$RAN" ]' || same "the first of two sessions started its read" yes no
second="$(ask $((T0 + EVERY)) bash "$TMPROOT/report.sh" "$RAN" 0)"
same "while one session reads, another due at the same moment makes no second read" '{"outcome": "held"} 1' "$second $(runs)"
: > "$GATE"
wait "$first"
same "the first read still comes back whole" '{"outcome": "ran", "code": 0, "stdout": "a report\n", "stderr": ""}' "$(cat "$TMPROOT/first")"

rm -f "$RAN" "$GATE" "$BASE.started"
python3 -I "$READ" --base "$BASE" --now "$T0" --every "$EVERY" -- bash "$TMPROOT/held.sh" "$RAN" "$GATE" > /dev/null 2>&1 &
holder=$!
hang_wait '[ -s "$RAN" ]' || same "the holder started its read" yes no
kill -KILL "$holder"
wait "$holder" 2>/dev/null
out="$(ask $((T0 + 1)) bash "$TMPROOT/report.sh" "$RAN" 0)"
same "a claim dies with its holder: what stops the next read is the 30 minutes, not the claim" '{"outcome": "not-due", "last": 1791115200000}' "$out"
out="$(ask $((T0 + EVERY)) true)"
same "and 30 minutes on the next session reads, though what the holder ran is still there" '{"outcome": "ran", "code": 0, "stdout": "", "stderr": ""}' "$out"
: > "$GATE"
hang_wait '! kill -0 "$(cat "$RAN")" 2>/dev/null' || same "what the dead holder ran has ended" yes no

printf 'half a num' > "$BASE.started"
out="$(ask "$T0" true)"
same "a start time that cannot be read is no start time, and is written afresh" "{\"outcome\": \"ran\", \"code\": 0, \"stdout\": \"\", \"stderr\": \"\"} $T0" "$out $(cat "$BASE.started")"

ask "$((T0 + EVERY))" "$TMPROOT/no-such-program" > "$TMPROOT/out" 2> "$TMPROOT/err"; code=$?
same "a command that cannot be started fails, with nothing said on standard output" "1 " "$code $(cat "$TMPROOT/out")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
