#!/bin/bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
unset HOOK_TESTS_RUNNING HOOK_TIME_TESTED HOOK_TIME_OFF _SC_SUPERVISED PS_READING

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so no wait here would have a ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HERE/lib/settings-file.sh" || {
  echo "FAIL: $(basename "$0"): lib/settings-file.sh is missing, so the hooks registered for Bash could not be read. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
passed=0; failed=0
pass() { passed=$((passed + 1)); }
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }

T="$(mktemp -d "${TMPDIR:-/tmp}/hook-time.XXXXXX")" || T=""
case "${T%/}" in ''|"${HOME%/}")
  echo "FAIL: $(basename "$0"): no scratch folder could be made (mktemp gave '$T'), so there is nowhere to put the stand in hooks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1 ;;
esac
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/conf/hooks/lib"
python3 -B "$HERE/lib/install-hook-libs.py" "$HERE/lib" "$T/conf/hooks/lib" hook-time.sh hook-time.pl hang-wait.sh > /dev/null \
  || fail "the recorder could not be installed beside the stand in hooks"
cat > "$T/conf/settings.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 7, "onFailure": "block"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "/h/hooks/fake-gate.sh", "timeout": 12}]},
  {"matcher": "Bash", "hooks": [{"type": "command", "command": "/h/hooks/plain-gate.sh"}]}
]}}
JSON
make_gate() {
  { printf '%s\n' '#!/bin/bash' '. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true' 'cat > /dev/null'; cat; } > "$T/conf/hooks/$1"
  chmod +x "$T/conf/hooks/$1"
}
make_gate fake-gate.sh <<'GATE'
sleep 0.4
printf '%s\n' '{"decision":"block"}'
exit 2
GATE
make_gate kept-child.sh <<'GATE'
sleep 6 &
exit 0
GATE
make_gate killed-gate.sh <<'GATE'
exec sleep 300
GATE
make_gate group-gate.sh <<'GATE'
sleep 300
GATE
make_gate child-gate.sh <<'GATE'
. "${BASH_SOURCE[0]%/*}/lib/hang-wait.sh" || exit 3
hang_wait 'ps -A -ww -o command= | grep -q "[h]ook-time[.]pl record child-gate[.]sh .* $$\$"' || exit 3
ps -A -ww -o ppid= -o command= | awk -v p=$$ '$1 == p && /hook-time[.]pl/' > "$KIDS"
GATE
for name in plain-gate.sh inner-gate.sh suite-run-gate.sh after-inner.sh after-suite-run.sh armed-gate.sh armed-control.sh; do
  make_gate "$name" <<< 'exit 0'
done
cp -R "$T/conf/hooks" "$T/hooks-kept"
LOG="$T/conf/state/hook-times.tsv"

wait_line() {
  local want="$1"
  hang_wait 'grep -q "	$want	" "$LOG" 2>/dev/null'
}
field() { grep "	$1	" "$LOG" | tail -1 | cut -f "$2"; }
recorder_ready() {
  local want="hook-time.pl record $1 $T/conf $2" hook_group="$2"
  hang_wait 'ps -A -ww -o pgid= -o command= | WANT="$want" OF="$hook_group" awk '"'"'$1 != ENVIRON["OF"] && index($0, ENVIRON["WANT"]) { n++ } END { exit !n }'"'"
}

echo "hook-time: a hook's answer and exit code pass through unchanged (#5688)"
out="$(printf '%s' '{"tool_input":{"command":"echo SECRET-WORD-5688"}}' | "$T/conf/hooks/fake-gate.sh")"; rc=$?
if [ "$rc" = 2 ]; then pass; else fail "the gate's exit code was $rc, not 2"; fi
if [ "$out" = '{"decision":"block"}' ]; then pass; else fail "the gate's output changed: [$out]"; fi

echo "hook-time: each run records its name, time, limit and load, and never the command (#5688)"
if wait_line fake-gate.sh; then pass; else fail "no line for fake-gate.sh in $LOG"; fi
ms="$(field fake-gate.sh 3)"
if [ -n "$ms" ] && [ "$ms" -ge 380 ] && [ "$ms" -lt 5000 ]; then pass; else fail "fake-gate.sh ran about 400 ms, recorded [$ms]"; fi
if [ "$(field fake-gate.sh 4)" = 7 ]; then pass; else fail "the limit recorded was [$(field fake-gate.sh 4)], not the strictest registered, 7"; fi
case "$(field fake-gate.sh 5)" in [0-9]*.[0-9]*) pass ;; *) fail "the load recorded was [$(field fake-gate.sh 5)]" ;; esac
if grep -q SECRET-WORD-5688 "$LOG"; then fail "the record holds the command's text"; else pass; fi
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
if wait_line plain-gate.sh && [ "$(field plain-gate.sh 4)" = 600 ]; then pass; else fail "a registration with no timeout is not recorded with Claude Code's default of 600: [$(field plain-gate.sh 4)]"; fi

echo "hook-time: the hook's own life is timed, not a child it leaves running (#5688)"
printf '%s' '{}' | "$T/conf/hooks/kept-child.sh" > /dev/null 2>&1
if wait_line kept-child.sh && [ "$(field kept-child.sh 3)" -lt 4000 ]; then pass; else fail "a hook that left a child running was recorded as [$(field kept-child.sh 3)] ms"; fi

echo "hook-time: a hook killed at its limit is still recorded (#5688)"
"$T/conf/hooks/killed-gate.sh" < /dev/null > /dev/null 2>&1 &
gate_pid=$!
if recorder_ready killed-gate.sh "$gate_pid"; then pass; else fail "no recorder was seen timing the hook that is killed"; fi
kill -KILL "$gate_pid"
if wait_line killed-gate.sh; then pass; else fail "a killed hook left no line"; fi
wait "$gate_pid" 2>/dev/null

echo "hook-time: a hook killed with its whole process group is still recorded (#5688)"
/usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' "$T/conf/hooks/group-gate.sh" < /dev/null > /dev/null 2>&1 &
group_pid=$!
if recorder_ready group-gate.sh "$group_pid"; then pass; else fail "no recorder outside the hook's process group was seen timing it"; fi
kill -KILL -- "-$group_pid"
if wait_line group-gate.sh; then pass; else fail "a hook killed with its process group left no line"; fi
wait "$group_pid" 2>/dev/null

echo "hook-time: the recorder is no child of the hook's shell, so no wait of the hook's can be held by it (#5688)"
export KIDS="$T/kids"
printf '%s' '{}' | "$T/conf/hooks/child-gate.sh"
if [ -f "$KIDS" ] && [ ! -s "$KIDS" ]; then pass; else fail "the hook's shell has the recorder as its child: [$(cat "$KIDS" 2>/dev/null)]"; fi

echo "hook-time: a run a hook starts of itself is not recorded twice (#5688)"
printf '%s' '{}' | PS_READING=second:1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | PS_READING=first:1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | _SC_SUPERVISED=1 "$T/conf/hooks/inner-gate.sh"
printf '%s' '{}' | "$T/conf/hooks/after-inner.sh"
if wait_line after-inner.sh; then pass; else fail "the run after the inner ones left no line, so their absence shows nothing"; fi
window_wait 1 'grep -q "	inner-gate.sh	" "$LOG"'; inner_seen=$?
if [ "$inner_seen" = 1 ]; then pass; else fail "a hook's own inner run was recorded"; fi

echo "hook-time: a run inside the hooks' own suites is not recorded (#5688)"
printf '%s' '{}' | HOOK_TESTS_RUNNING=1 "$T/conf/hooks/suite-run-gate.sh"
printf '%s' '{}' | "$T/conf/hooks/after-suite-run.sh"
if wait_line after-suite-run.sh; then pass; else fail "the run after the suite's left no line, so its absence shows nothing"; fi
window_wait 1 'grep -q "	suite-run-gate.sh	" "$LOG"'; suite_run_seen=$?
if [ "$suite_run_seen" = 1 ]; then pass; else fail "a run the hooks' suites made was recorded among the real ones"; fi
cat > "$T/armed-suite.sh" <<'SUITE'
. "$1/suite-deadline.sh" && suite_deadline_arm || exit 3
printf '%s' '{}' | "$2/armed-gate.sh"
unset HOOK_TIME_OFF
printf '%s' '{}' | "$2/armed-control.sh"
SUITE
bash "$T/armed-suite.sh" "$HERE/lib" "$T/conf/hooks" > "$T/armed.out" 2>&1; armed_rc=$?
if [ "$armed_rc" = 0 ] && wait_line armed-control.sh; then pass; else fail "a suite run by itself did not run the two hooks (exit $armed_rc): $(cat "$T/armed.out")"; fi
window_wait 1 'grep -q "	armed-gate.sh	" "$LOG"'; armed_seen=$?
if [ "$armed_seen" = 1 ]; then pass; else fail "a suite run by itself, outside the runner, had its hooks recorded among the real ones"; fi

echo "hook-time: the time counts from the hook's own start, not the recorder's (#5688)"
late_from=$SECONDS
sleep 4 &
late_pid=$!
window_wait 2 '! kill -0 "$late_pid" 2>/dev/null'; late_ended=$?
if [ "$late_ended" = 1 ]; then pass; else fail "the process to be timed ended before its recorder was started"; fi
/usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" record late-start.sh "$T/conf" "$late_pid" < /dev/null
late_ms="$(field late-start.sh 3)"
late_most=$(( (SECONDS - late_from + 1) * 1000 ))
if [ -n "$late_ms" ] && [ "$late_ms" -ge 3800 ] && [ "$late_ms" -le "$late_most" ]; then pass; else fail "a hook that ran 4 s, its recorder started over a second in, was recorded as [$late_ms] ms, of $late_most at most"; fi
wait "$late_pid" 2>/dev/null

echo "hook-time: on Linux the hook's age is read from the kernel's own count since boot, so a clock that disagrees with the kernel's changes no time (#5911)"
proc_age_run() {
  local name="$1" kernel_ahead="$2" from=$SECONDS pid
  sleep 2 &
  pid=$!
  mkdir -p "$T/proc/$pid"
  printf 'cpu 0 0 0 0\nbtime %d\n' "$(( $(date +%s) + kernel_ahead - 5000 ))" > "$T/proc/stat"
  printf '%d (an (odd) name) S 1 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 497050 0 0\n' "$pid" > "$T/proc/$pid/stat"
  HOOK_TIME_PROC="$T/proc" /usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" record "$name" "$T/conf" "$pid" < /dev/null
  wait "$pid" 2>/dev/null
  proc_ms="$(field "$name" 3)"
  proc_most=$(( 30000 + (SECONDS - from + 1) * 1000 ))
}
mkdir -p "$T/proc"
printf '5000.50 9000.00\n' > "$T/proc/uptime"
proc_age_run kernel-ahead.sh 86400
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock a day behind the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
proc_age_run kernel-behind.sh -10
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock 10 s ahead of the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
proc_age_run kernel-year-behind.sh -31536000
if [ -n "$proc_ms" ] && [ "$proc_ms" -ge 30000 ] && [ "$proc_ms" -le "$proc_most" ]; then pass; else fail "a hook 30 s old when its recorder started, the clock a year ahead of the kernel's, was recorded as [$proc_ms] ms, not 30000 to $proc_most"; fi
rm -f "$T/proc/uptime"
proc_age_run no-uptime.sh 0
if [ -n "$proc_ms" ] && [ "$proc_ms" -lt 30000 ]; then pass; else fail "with the count since boot unreadable, the time was not counted from the recorder's own start: [$proc_ms] ms"; fi

echo "hook-time: the record is capped and rotated (#5688)"
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
hang_wait '[ -f "$LOG.1" ]'
if [ -f "$LOG.1" ] && [ "$(wc -l < "$LOG.1")" -ge 9000 ]; then pass; else fail "a record past its cap was not moved aside"; fi
if wait_line plain-gate.sh && [ "$(wc -l < "$LOG")" -lt 10 ]; then pass; else fail "the record was not started again after the cap"; fi
awk 'BEGIN { for (i = 0; i < 9000; i++) print "2026-01-01T00:00:00-0500\told.sh\t1\t10\t1.0" }' > "$LOG"
rm -f "$LOG.1"
for k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh" & done
wait
plain_lines() { cat "$LOG" "$LOG.1" 2>/dev/null | grep -c '	plain-gate.sh	'; }
hang_wait '[ "$(plain_lines)" -ge 20 ]'
if [ "$(grep -c '	old.sh	' "$LOG.1" 2>/dev/null)" = 9000 ]; then pass; else fail "twenty recorders ending together lost the moved aside record: $(grep -c '	old.sh	' "$LOG.1" 2>/dev/null) of 9000 old lines left"; fi

echo "hook-time: the report names each hook past a third of its limit (#5688)"
printf '%s\n' "2026-01-01T00:00:00-0500	slow-gate.sh	4200	10	99.1" "2026-01-01T00:00:00-0500	quick-gate.sh	90	10	99.1" >> "$LOG"
report="$(/usr/bin/perl "$T/conf/hooks/lib/hook-time.pl" report "$T/conf")"
if printf '%s\n' "$report" | grep -q '^slow-gate.sh	1	4200	4200	10	yes$'; then pass; else fail "the report does not name slow-gate.sh as near its limit: $report"; fi
if printf '%s\n' "$report" | grep -q '^quick-gate.sh	.*	yes$'; then fail "the report names quick-gate.sh as near its limit"; else pass; fi

echo "hook-time: nothing is recorded where no settings.json sits above the hooks (#5688)"
mkdir -p "$T/later"
mv "$T/hooks-kept" "$T/later/hooks"
mv "$T/conf/settings.json" "$T/later/settings.json"; rm -rf "$T/conf/state"
printf '%s' '{}' | "$T/conf/hooks/plain-gate.sh"
LOG="$T/later/state/hook-times.tsv"
printf '%s' '{}' | "$T/later/hooks/plain-gate.sh"
if wait_line plain-gate.sh; then pass; else fail "the run after the unrecorded one, under a settings.json, left no line, so the absence below shows nothing"; fi
if [ -e "$T/conf/state" ]; then fail "a hooks folder with no settings.json beside it wrote a record"; else pass; fi

echo "hook-time: every hook registered before a Bash command records its time, but rtk-rewrite.sh, whose text rtk holds to the checksum recorded in .rtk-hook.sha256 and refuses to run without (#5688)"
bash_hooks() {
  jq -r '.hooks.PreToolUse[] | (.matcher // "") as $m | select($m == "" or $m == "*" or ("Bash" | test("^(" + $m + ")$"))) | .hooks[] | .command | sub(".*/"; "")' "$1" < /dev/null
}
cat > "$T/matchers.json" <<'JSON'
{"hooks": {"PreToolUse": [
  {"hooks": [{"type": "command", "command": "/h/hooks/no-matcher.sh"}]},
  {"matcher": "", "hooks": [{"type": "command", "command": "/h/hooks/empty-matcher.sh"}]},
  {"matcher": "*", "hooks": [{"type": "command", "command": "/h/hooks/star-matcher.sh"}]},
  {"matcher": "Edit|Bash", "hooks": [{"type": "command", "command": "/h/hooks/one-of-two.sh"}]},
  {"matcher": "BashOutput", "hooks": [{"type": "command", "command": "/h/hooks/longer-name.sh"}]},
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "/h/hooks/other-tool.sh"}]}
]}}
JSON
matched="$(bash_hooks "$T/matchers.json" 2>&1 | tr '\n' ' ')"
if [ "$matched" = "no-matcher.sh empty-matcher.sh star-matcher.sh one-of-two.sh " ]; then pass; else fail "the hooks that run before a Bash command were read as [$matched]"; fi
missing=""; checked=0; exempt=""
timed_by='. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true'
if settings="$(hook_settings_file "$HERE/..")"; then pass; else fail "neither settings.hooks.json nor settings.json is beside $HERE, so the hooks registered for Bash could not be read"; fi
names="$(bash_hooks "$settings")"; jq_rc=$?
while IFS= read -r name; do
  [ -n "$name" ] && [ -f "$HERE/$name" ] || continue
  checked=$((checked + 1))
  head -5 "$HERE/$name" | grep -qF "$timed_by" && continue
  if [ "$name" = rtk-rewrite.sh ] && [ -f "$HERE/.rtk-hook.sha256" ]; then exempt="$name"; else missing+=" $name"; fi
done <<< "$(printf '%s\n' "$names" | sort -u)"
if [ "$jq_rc" = 0 ] && [ "$checked" -gt 20 ]; then pass; else fail "the hooks registered for Bash could not be listed (jq exit $jq_rc, $checked checked), so nothing was checked"; fi
if [ -z "$missing" ]; then pass; else fail "these hooks run before Bash commands and record no time:$missing"; fi
if [ "$exempt" = rtk-rewrite.sh ]; then pass; else fail "rtk-rewrite.sh is no longer a hook registered for Bash that records no time, so its exemption here and in the README can go"; fi

echo "hook-time: with no scratch folder this suite refuses to run (#5688)"
refused="$(TMPDIR="$T/not-there" bash "$HERE/test-hook-time.sh" 2>&1)"; refused_rc=$?
case "$refused_rc:$refused" in
  1:*"no scratch folder could be made"*"SUITE-RESULT passed=0 failed=1") pass ;;
  *) fail "with no scratch folder to be had the suite exited $refused_rc saying: ${refused:0:300}" ;;
esac

printf 'SUITE-RESULT passed=%d failed=%d\n' "$passed" "$failed"
[ "$failed" = 0 ]
