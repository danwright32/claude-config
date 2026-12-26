#!/bin/bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
unset HOOK_TESTS_RUNNING HOOK_TIME_TESTED HOOK_TIME_OFF _SC_SUPERVISED PS_READING

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
passed=0; failed=0
pass() { passed=$((passed + 1)); }
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }

T="$(mktemp -d "${TMPDIR:-/tmp}/hook-time.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home/hooks/lib"
cp "$HERE/lib/hook-time.sh" "$HERE/lib/hook-time.pl" "$T/home/hooks/lib/"
cat > "$T/home/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 7, "onFailure": "block"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 12}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/plain-gate.sh"}]}
]}}
JSON
make_gate() {
  printf '%s\n' '#!/bin/bash' '. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true' "$2" > "$T/home/hooks/$1"
  chmod +x "$T/home/hooks/$1"
}
make_gate fake-gate.sh 'cat > /dev/null; sleep 0.4; printf "%s\n" "{\"decision\":\"block\"}"; exit 2'
make_gate plain-gate.sh 'cat > /dev/null; exit 0'
make_gate kept-child.sh 'cat > /dev/null; sleep 6 & exit 0'
make_gate killed-gate.sh 'cat > /dev/null; exec sleep 30'
make_gate group-gate.sh 'cat > /dev/null; sleep 30'
make_gate child-gate.sh 'cat > /dev/null; sleep 0.5; ps -A -o ppid= -o command= | awk -v p=$$ '"'"'$1 == p && /hook-time[.]pl/'"'"' > "$KIDS"'
make_gate inner-gate.sh 'cat > /dev/null; exit 0'
make_gate suite-run-gate.sh 'cat > /dev/null; exit 0'
make_gate after-inner.sh 'cat > /dev/null; exit 0'
make_gate after-suite-run.sh 'cat > /dev/null; exit 0'
LOG="$T/home/state/hook-times.tsv"

wait_line() {
  local i=0
  while [ "$i" -lt 200 ]; do
    grep -q "	$1	" "$LOG" 2>/dev/null && return 0
    sleep 0.1; i=$((i + 1))
  done
  return 1
}
field() { grep "	$1	" "$LOG" | tail -1 | cut -f "$2"; }

echo "hook-time: a hook's answer and exit code pass through unchanged (#5688)"
out="$(printf '%s' '{"tool_input":{"command":"echo SECRET-WORD-5688"}}' | "$T/home/hooks/fake-gate.sh")"; rc=$?
if [ "$rc" = 2 ]; then pass; else fail "the gate's exit code was $rc, not 2"; fi
if [ "$out" = '{"decision":"block"}' ]; then pass; else fail "the gate's output changed: [$out]"; fi

echo "hook-time: each run records its name, time, limit and load, and never the command (#5688)"
if wait_line fake-gate.sh; then pass; else fail "no line for fake-gate.sh in $LOG"; fi
ms="$(field fake-gate.sh 3)"
if [ -n "$ms" ] && [ "$ms" -ge 380 ] && [ "$ms" -lt 5000 ]; then pass; else fail "fake-gate.sh ran about 400 ms, recorded [$ms]"; fi
if [ "$(field fake-gate.sh 4)" = 7 ]; then pass; else fail "the limit recorded was [$(field fake-gate.sh 4)], not the strictest registered, 7"; fi
case "$(field fake-gate.sh 5)" in [0-9]*.[0-9]*) pass ;; *) fail "the load recorded was [$(field fake-gate.sh 5)]" ;; esac
if grep -q SECRET-WORD-5688 "$LOG"; then fail "the record holds the command's text"; else pass; fi
printf '%s' '{}' | "$T/home/hooks/plain-gate.sh"
if wait_line plain-gate.sh && [ "$(field plain-gate.sh 4)" = 600 ]; then pass; else fail "a registration with no timeout is not recorded with Claude Code's default of 600: [$(field plain-gate.sh 4)]"; fi

echo "hook-time: the hook's own life is timed, not a child it leaves running (#5688)"
printf '%s' '{}' | "$T/home/hooks/kept-child.sh" > /dev/null 2>&1
if wait_line kept-child.sh && [ "$(field kept-child.sh 3)" -lt 4000 ]; then pass; else fail "a hook that left a child running was recorded as [$(field kept-child.sh 3)] ms"; fi

echo "hook-time: a hook killed at its limit is still recorded (#5688)"
"$T/home/hooks/killed-gate.sh" < /dev/null > /dev/null 2>&1 &
gate_pid=$!
sleep 1
kill -KILL "$gate_pid"
if wait_line killed-gate.sh; then pass; else fail "a killed hook left no line"; fi
wait "$gate_pid" 2>/dev/null

echo "hook-time: a hook killed with its whole process group is still recorded (#5688)"
/usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' "$T/home/hooks/group-gate.sh" < /dev/null > /dev/null 2>&1 &
group_pid=$!
sleep 1
kill -KILL -- "-$group_pid"
if wait_line group-gate.sh; then pass; else fail "a hook killed with its process group left no line"; fi
wait "$group_pid" 2>/dev/null

echo "hook-time: the recorder is no child of the hook's shell, so no wait of the hook's can be held by it (#5688)"
export KIDS="$T/kids"
printf '%s' '{}' | "$T/home/hooks/child-gate.sh"
if [ -f "$KIDS" ] && [ ! -s "$KIDS" ]; then pass; else fail "the hook's shell has the recorder as its child: [$(cat "$KIDS" 2>/dev/null)]"; fi

echo "hook-time: a run a hook starts of itself is not recorded twice (#5688)"
printf '%s' '{}' | PS_READING=second:1 "$T/home/hooks/inner-gate.sh"
printf '%s' '{}' | PS_READING=first:1 "$T/home/hooks/inner-gate.sh"
printf '%s' '{}' | _SC_SUPERVISED=1 "$T/home/hooks/inner-gate.sh"
printf '%s' '{}' | "$T/home/hooks/after-inner.sh"
if wait_line after-inner.sh; then pass; else fail "the run after the inner ones left no line, so their absence shows nothing"; fi
sleep 1
if grep -q "	inner-gate.sh	" "$LOG"; then fail "a hook's own inner run was recorded"; else pass; fi

echo "hook-time: a run inside the hooks' own suites is not recorded (#5688)"
printf '%s' '{}' | HOOK_TESTS_RUNNING=1 "$T/home/hooks/suite-run-gate.sh"
printf '%s' '{}' | "$T/home/hooks/after-suite-run.sh"
if wait_line after-suite-run.sh; then pass; else fail "the run after the suite's left no line, so its absence shows nothing"; fi
sleep 1
if grep -q "	suite-run-gate.sh	" "$LOG"; then fail "a run the hooks' suites made was recorded among the real ones"; else pass; fi

echo "hook-time: the time counts from the hook's own start, not the recorder's (#5688)"
sleep 3 &
late_pid=$!
sleep 1.5
/usr/bin/perl "$T/home/hooks/lib/hook-time.pl" record late-start.sh "$T/home" "$late_pid" < /dev/null
late_ms="$(field late-start.sh 3)"
if [ -n "$late_ms" ] && [ "$late_ms" -ge 2800 ] && [ "$late_ms" -lt 4200 ]; then pass; else fail "a hook that ran 3 s, its recorder started 1.5 s in, was recorded as [$late_ms] ms"; fi
wait "$late_pid" 2>/dev/null

echo "hook-time: the record is capped and rotated (#5688)"
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
printf '%s' '{}' | "$T/home/hooks/plain-gate.sh"
i=0; while [ "$i" -lt 200 ] && [ ! -f "$LOG.1" ]; do sleep 0.1; i=$((i + 1)); done
if [ -f "$LOG.1" ] && [ "$(wc -l < "$LOG.1")" -ge 9000 ]; then pass; else fail "a record past its cap was not moved aside"; fi
if wait_line plain-gate.sh && [ "$(wc -l < "$LOG")" -lt 10 ]; then pass; else fail "the record was not started again after the cap"; fi
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
rm -f "$LOG.1"
for k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do printf '%s' '{}' | "$T/home/hooks/plain-gate.sh" & done
wait
i=0; while [ "$i" -lt 300 ] && [ "$(grep -c '	plain-gate.sh	' "$LOG" "$LOG.1" 2>/dev/null | awk -F: '{ s += $2 } END { print s + 0 }')" -lt 20 ]; do sleep 0.1; i=$((i + 1)); done
if [ "$(grep -c '	old.sh	' "$LOG.1" 2>/dev/null)" = 9000 ]; then pass; else fail "twenty recorders ending together lost the moved aside record: $(grep -c '	old.sh	' "$LOG.1" 2>/dev/null) of 9000 old lines left"; fi

echo "hook-time: the report names each hook past a third of its limit (#5688)"
printf '%s\n' "2026-01-01T00:00:00-0500	slow-gate.sh	4200	10	99.1" "2026-01-01T00:00:00-0500	quick-gate.sh	90	10	99.1" >> "$LOG"
report="$(/usr/bin/perl "$T/home/hooks/lib/hook-time.pl" report "$T/home")"
if printf '%s\n' "$report" | grep -q '^slow-gate.sh	1	4200	4200	10	yes$'; then pass; else fail "the report does not name slow-gate.sh as near its limit: $report"; fi
if printf '%s\n' "$report" | grep -q '^quick-gate.sh	.*	yes$'; then fail "the report names quick-gate.sh as near its limit"; else pass; fi

echo "hook-time: nothing is recorded where no settings.json sits above the hooks (#5688)"
rm -f "$T/home/settings.json"; rm -rf "$T/home/state"
printf '%s' '{}' | "$T/home/hooks/plain-gate.sh"
sleep 1
if [ -e "$T/home/state" ]; then fail "a hooks folder with no settings.json beside it wrote a record"; else pass; fi

echo "hook-time: every hook registered before a Bash command records its time (#5688)"
missing=""; checked=0
names="$(jq -r '.hooks.PreToolUse[] | select(.matcher as $m | "Bash" | test("^(" + $m + ")$")) | .hooks[] | select(has("if") | not) | .command | sub(".*/"; "")' "$HERE/../settings.hooks.json")"; jq_rc=$?
while IFS= read -r name; do
  [ -n "$name" ] && [ -f "$HERE/$name" ] || continue
  checked=$((checked + 1))
  head -5 "$HERE/$name" | grep -qF '. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true' || missing+=" $name"
done <<< "$(printf '%s\n' "$names" | sort -u)"
if [ "$jq_rc" = 0 ] && [ "$checked" -gt 20 ]; then pass; else fail "the hooks registered for Bash could not be listed (jq exit $jq_rc, $checked checked), so nothing was checked"; fi
if [ -z "$missing" ]; then pass; else fail "these hooks run before every Bash command and record no time:$missing"; fi

printf 'SUITE-RESULT passed=%d failed=%d\n' "$passed" "$failed"
[ "$failed" = 0 ]
