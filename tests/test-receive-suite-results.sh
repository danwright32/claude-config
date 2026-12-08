#!/usr/bin/env bash
# What a receive's hook suite leaves on disk when it is stopped, and what `.hook-tests` says about
# each suite (claude-config#4432).
#
# On the personal MacBook the receive's suite was stopped at its 1800 second limit on every run
# from 2026-11-09 to 2026-12-04 but one, near 2026-11-21, and the record it left, `.hook-tests`,
# held 50 lines of the runner's own source on 2026-12-04: bash's notice for each killed lane quotes
# the whole lane, about 25 lines, and the record kept only the last 50 lines of output. The per
# suite exit statuses and times were in the runner's work folder, which it removes when it is
# stopped, so a stopped run said nothing about any suite.
#
# This suite holds:
#   1. A stopped run leaves each finished suite's exit status and seconds on disk, and nothing for
#      a suite that did not finish.
#   2. `.hook-tests` names every suite the run found: what each finished one said and its seconds,
#      and that the others did not finish.
#   3. The deadline counts from when the runner holds the full suite slot, never from the start of
#      its wait for it.
#   4. A run that reaches its report gives each suite the runner's own verdict in the record, and
#      results an earlier run left that the runner could not remove are never listed as this run's.
#   5. Bash's notices for killed lanes, which quote the runner's source, never reach the record of
#      a stopped run, and the runner's own lines do.
#
# Everything runs as a fixture home: CLAUDE_HOME and SYNC_REPO are throwaways in WORK, and the REAL
# runner and its library are installed by the pull. The pull's deadline is judged on a clock that
# stands still until the two quick suites have their results on disk and the third has started, and
# then moves 1000 seconds a read, so the stop comes at a moment this suite sets rather than one it
# races (L290, L524). The clock also moves once it has been read 400 times, so a build that never
# writes a result still ends, and fails the checks below rather than hanging.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
PAY="$HERE/../payload/hooks"
. "$PAY/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,30p' | sed 's/^/    /'
  fi
  return 0
}
# Every pattern on ONE line, so two halves of different sentences cannot pass it.
line_has(){   # $1 = text  $2.. = fixed strings
  local cur="$1" p
  [ -n "$cur" ] || return 1
  shift
  for p in "$@"; do cur="$(printf '%s\n' "$cur" | grep -F -- "$p")" || return 1; done
  [ -n "$cur" ]
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/receive-suite-results.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1

H="$WORK/home"; mkdir -p "$H/hooks"; echo '{"hooks":{}}' > "$H/settings.json"
R="$WORK/repo"; mkdir -p "$R/payload/hooks"
T="$WORK/t"; mkdir -p "$T"
RES="$R/.hook-tests-suites"
# This checkout's own results folder, every file and its checksum, or that there is none.
rs_own_results(){
  if [ -d "$HERE/../.hook-tests-suites" ]; then
    find "$HERE/../.hook-tests-suites" -type f -exec cksum {} + 2>/dev/null | sort
  else
    echo absent
  fi
}
OWN_BEFORE="$(rs_own_results)"
cp "$PAY/run-all-tests.sh" "$R/payload/hooks/run-all-tests.sh"
cp -R "$PAY/lib" "$R/payload/hooks/lib"

# Three suites. a passes, b fails, c marks that it started and then never ends while RS_HANG is set.
# Each appends its name to runs, so a check can count what ran.
cat > "$R/payload/hooks/test-rs-a.sh" <<SUITE
#!/usr/bin/env bash
echo a >> "$T/runs"
echo "SUITE-RESULT passed=1 failed=0"
SUITE
cat > "$R/payload/hooks/test-rs-b.sh" <<SUITE
#!/usr/bin/env bash
echo b >> "$T/runs"
echo "FAIL: b fails on purpose"
echo "SUITE-RESULT passed=0 failed=1"
exit 1
SUITE
cat > "$R/payload/hooks/test-rs-c.sh" <<SUITE
#!/usr/bin/env bash
echo c >> "$T/runs"
if [ -n "\${RS_HANG:-}" ]; then
  : > "$T/c-started"
  while :; do sleep 3600 & wait "\$!" || true; done
fi
echo "SUITE-RESULT passed=1 failed=0"
SUITE
chmod +x "$R/payload/hooks/"test-rs-*.sh
arrive(){ printf '# marker %s\n' "$1" > "$R/payload/hooks/rs-marker.sh"; }

printf '5000000\n' > "$T/now"
cat > "$T/clock" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/now")"
reads="\$(( \$(cat "$T/reads" 2>/dev/null || echo 0) + 1 ))"; echo "\$reads" > "$T/reads"
done_n="\$(ls "$RES" 2>/dev/null | grep -c '\.rc\$')"
if { [ -f "$T/c-started" ] && [ "\$done_n" -ge 2 ]; } || [ "\$reads" -ge 400 ]; then
  printf '%s\n' "\$(( n + 1000 ))" > "$T/now.\$\$" && mv -f "$T/now.\$\$" "$T/now"
fi
printf '%s\n' "\$n"
CLK
chmod +x "$T/clock"

rs_pull(){ # rs_pull [env assignments...] -> the pull's output
  rm -f "$T/reads"
  env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_HOLD \
    -u HOOK_TESTS_SLOT_SLEEP -u CI -u HOOK_TESTS_RUNNING -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT \
    -u HOOK_TESTS_DEADLINE -u HOOK_TESTS_DEADLINE_RESERVE -u HOOK_TESTS_JOB_STARTED -u HOOK_TESTS_NOW \
    -u HOOK_TESTS_LIVE_BRACKETED -u HOOK_TESTS_LIVE_BRACKETED_RUN \
    CLAUDE_HOME="$H" SYNC_REPO="$R" SYNC_LOCK="$WORK/lock" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
    SYNC_POLL_INTERVAL=0.05 SYNC_HOOK_TESTS_TIMEOUT=1800 SYNC_SUITE_STOP_GRACE=2 \
    SYNC_TEST_SUITE_CLOCK="$T/clock" LOAD_AVERAGE_CMD="echo 1" LOAD_AVERAGE_CORES=12 \
    HOOK_TESTS_SLOT_DIR="$WORK/slot" HOOK_TESTS_JOBS=3 HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= \
    HOOK_TESTS_FLAKE_RECHECK=0 "$@" bash "$SCRIPT" pull 2>&1
}

# ---- 1. a run stopped at its deadline keeps each finished suite's result ----
arrive one
out1="$(rs_pull RS_HANG=1)"
rec1="$(cat "$R/.hook-tests" 2>/dev/null)"
[ -z "${RS_DEBUG:-}" ] || printf '=== pull ===\n%s\n=== record ===\n%s\n' "$out1" "$rec1" >&2
check "(fixture) the pull ran all three suites and the third was still running when it stopped" \
  "[ -f '$T/c-started' ] && grep -q '^outcome=incomplete' '$R/.hook-tests'" "$out1
$rec1"
check "a stopped run leaves the exit status and whole seconds of each suite that finished, on disk" \
  "[ \"\$(cat '$RES/hooks%2Ftest-rs-a.sh.rc' 2>/dev/null)\" = 0 ] && [ \"\$(cat '$RES/hooks%2Ftest-rs-b.sh.rc' 2>/dev/null)\" = 1 ] \
   && grep -qE '^[0-9]+\$' '$RES/hooks%2Ftest-rs-a.sh.sec' && grep -qE '^[0-9]+\$' '$RES/hooks%2Ftest-rs-b.sh.sec'" \
  "$(ls -la "$RES" 2>&1)"
check "and what each said, beside them" \
  "grep -q 'b fails on purpose' '$RES/hooks%2Ftest-rs-b.sh.out'" "$(ls -la "$RES" 2>&1)"
check "and no result at all for the suite that did not finish" \
  "[ ! -e '$RES/hooks%2Ftest-rs-c.sh.rc' ]" "$(ls -la "$RES" 2>&1)"
check "(fixture) each of the three suites ran once" \
  "[ \"\$(sort '$T/runs' | tr '\n' ' ')\" = 'a b c ' ]" "$(cat "$T/runs" 2>&1)"

# ---- 2. the record names every suite, and holds none of the runner's source ----
check ".hook-tests names the suite that passed, with its exit status and seconds" \
  "grep -qE '^suite	test-rs-a\\.sh	exited 0	[0-9]+s\$' <<< \"\$rec1\"" "$rec1"
check ".hook-tests names the suite that failed, with its exit status and seconds" \
  "grep -qE '^suite	test-rs-b\\.sh	exited 1	[0-9]+s\$' <<< \"\$rec1\"" "$rec1"
check ".hook-tests names the suite that was still running when the run was stopped" \
  "grep -qE '^suite	test-rs-c\\.sh	did not finish	-\$' <<< \"\$rec1\"" "$rec1"

# ---- 3. the deadline starts once the full suite slot is taken ----
# A stand in builder's run holds the slot. The runner's slot wait moves the shared clock on 120
# seconds a look and the holder ends once ten minutes have passed on it; the pull's own reads move
# it 120 seconds once suite c has started. Every number here is set by this suite, not measured.
# The suite's start and the clock at the stop are compared, so ten minutes spent in the queue show
# as a run of less than the whole deadline.
SLOT="$WORK/slot"
printf '%s\n' 1000000 > "$T/now"; rm -f "$T/c-started"
cat > "$T/clock-move" <<CLK
#!/usr/bin/env bash
printf '%s\n' "\$1" > "$T/now.\$\$" && mv -f "$T/now.\$\$" "$T/now"
CLK
cat > "$T/slot-clock" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/now")"
"$T/clock-move" "\$(( n + 120 ))"
[ "\$n" -ge 1000600 ] && [ -f "$T/holder" ] && kill "\$(cat "$T/holder")" 2>/dev/null
printf '%s\n' "\$n"
CLK
cat > "$T/pull-clock" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/now")"
[ -f "$T/c-started" ] && "$T/clock-move" "\$(( n + 120 ))"
printf '%s\n' "\$n"
CLK
chmod +x "$T/clock-move" "$T/slot-clock" "$T/pull-clock"
# The suite that hangs records the clock when it starts.
cat > "$R/payload/hooks/test-rs-c.sh" <<SUITE
#!/usr/bin/env bash
echo c >> "$T/runs"
if [ -n "\${RS_HANG:-}" ]; then
  cat "$T/now" > "$T/c-start-time"
  : > "$T/c-started"
  while :; do sleep 3600 & wait "\$!" || true; done
fi
echo "SUITE-RESULT passed=1 failed=0"
SUITE
( sleep 900 > /dev/null 2>&1 < /dev/null & printf '%s\n' "$!" > "$T/holder" ) < /dev/null > /dev/null 2>&1
printf '%s\n' '. "$1" || exit 1; TURN_PID="$2"; TURN_PID_START=""' \
  'MWR_TURN_DIR="$3" turn_open "full-run"; turn_join "/work/trees/a-builder" "$(cat "$4")" || exit 1' \
  'turn_look "$(cat "$4")" 999999' > "$T/hold.drive"
bash "$T/hold.drive" "$PAY/lib/merge-turn.sh" "$(cat "$T/holder")" "$SLOT" "$T/now" > /dev/null 2>&1
check "(fixture) the stand in holder's ticket is in the slot's queue" \
  "grep -q -E '^[0-9]+\$' <<< \"\$(ls '$SLOT/full-run' 2>/dev/null)\""
arrive three
out3="$(rs_pull RS_HANG=1 SYNC_TEST_SUITE_CLOCK="$T/pull-clock" HOOK_TESTS_SLOT_NOW="$T/slot-clock" \
  HOOK_TESTS_SLOT_POLL=0.2 HOOK_TESTS_SLOT_SAY_EVERY=600 HOOK_TESTS_SLOT_HOLD=999999)"
end3="$(cat "$T/now")"; start3="$(cat "$T/c-start-time" 2>/dev/null)"
[ -z "${RS_DEBUG:-}" ] || printf '=== pull ===\n%s\n=== record ===\n%s\n' "$out3" "$(cat "$R/.hook-tests")" >&2
kill "$(cat "$T/holder")" 2>/dev/null
check "(fixture) the run waited for the slot, then started the suite that hangs" \
  "[ -f '$T/c-started' ] && grep -q \"took this Mac's full suite slot after waiting\" <<< \"\$out3\$(cat '$R/.hook-tests')\"" "$out3"
check "the suite had the whole 1800s on the clock after the slot was taken (started at $start3, stopped by $end3)" \
  "[ -n '$start3' ] && [ \$(( $end3 - ${start3:-0} )) -ge 1800 ]" "$out3"
check "and the pull says it ran 1800s and how long it waited for the slot first" \
  "line_has \"\$out3\" 'could NOT be completed here' 'still running after 1800s' 'waited' 'full suite slot'" "$out3"

# ---- 4. a run that reaches its report: the record says each suite's verdict ----
# The slot is free now. Nothing hangs, so the run ends by itself and b's failure fails it, on a
# clock that stands still, so no deadline can come first.
printf '#!/usr/bin/env bash\necho 7000000\n' > "$T/still-clock"; chmod +x "$T/still-clock"
arrive four
out4="$(rs_pull SYNC_TEST_SUITE_CLOCK="$T/still-clock")"
rec4="$(cat "$R/.hook-tests" 2>/dev/null)"
check "(fixture) the run reached its report and failed on b" "grep -q '^outcome=failed' '$R/.hook-tests'" "$out4
$rec4"
check "the record gives the runner's own verdict for each suite, with its seconds" \
  "grep -qE '^suite	test-rs-a\\.sh	ok	[0-9]+s\$' <<< \"\$rec4\" \
   && grep -qE '^suite	test-rs-b\\.sh	FAIL	[0-9]+s\$' <<< \"\$rec4\" \
   && grep -qE '^suite	test-rs-c\\.sh	ok	[0-9]+s\$' <<< \"\$rec4\"" "$rec4"

# ---- 4b. results an earlier run left that cannot be removed are never read as this run's ----
# A directory named like an exit status cannot be removed by the runner's rm -f, so it stays.
mkdir -p "$RES/hooks%2Ftest-rs-gone.sh.rc"
arrive four-b
out4b="$(rs_pull SYNC_TEST_SUITE_CLOCK="$T/still-clock")"
rec4b="$(cat "$R/.hook-tests" 2>/dev/null)"
check "a run whose results folder could not be emptied lists no suite in the record from it, and says why" \
  "grep -q '^outcome=failed' '$R/.hook-tests' && ! grep -q '^suite	' <<< \"\$rec4b\" \
   && grep -q 'could not be removed' <<< \"\$rec4b\"" "$out4b
$rec4b"
rmdir "$RES/hooks%2Ftest-rs-gone.sh.rc"

# ---- 5. bash's notices for killed lanes never fill the record ----
# A stand in runner prints what the real one printed when it was stopped on 2026-12-04: its own
# lines, then for each lane killed under it bash's notice, which quotes the lane's whole source,
# here 60 lines of it, more than the 50 the record used to keep. Then it never ends, and the pull
# stops it. Its output is copied to a file too, the control that the notices were there to keep out.
cat > "$R/payload/hooks/run-all-tests.sh" <<STANDIN
#!/usr/bin/env bash
{
  echo "run-all-tests: launch order: test-rs-c.sh test-rs-b.sh test-rs-a.sh"
  echo "run-all-tests progress: 1 of 3 suite(s) finished, 1s in, test-rs-b.sh exited 1"
  i=0
  while [ "\$i" -lt 2 ]; do
    echo "\${BASH_SOURCE[0]}: line 2056: 6192\$i Killed: 9  ( _run_at=\"\\\$SECONDS\"; SECONDS=0;"
    n=0
    while [ "\$n" -lt 29 ]; do echo "    HOOK_TESTS_SLOTS=\"\\\${LANES[\\\$lane]}\" bash \"\\\$suite\" > \"\\\$WORK/\\\$idx.out\" 2>&1; _src=\\\$?"; n=\$(( n + 1 )); done
    i=\$(( i + 1 ))
  done
} | tee "$T/standin-said"
: > "$T/standin-hung"
while :; do sleep 3600 & wait "\$!" || true; done
STANDIN
chmod +x "$R/payload/hooks/run-all-tests.sh"
cat > "$T/standin-clock" <<CLK
#!/usr/bin/env bash
n="\$(cat "$T/now")"
[ -f "$T/standin-hung" ] && "$T/clock-move" "\$(( n + 1000 ))"
printf '%s\n' "\$n"
CLK
chmod +x "$T/standin-clock"
out5="$(rs_pull SYNC_TEST_SUITE_CLOCK="$T/standin-clock")"
rec5="$(cat "$R/.hook-tests" 2>/dev/null)"
check "(fixture) the stand in printed bash's notices for two killed lanes, and was stopped" \
  "[ \"\$(grep -c 'Killed: 9' '$T/standin-said')\" = 2 ] && [ \"\$(grep -c '_src=' '$T/standin-said')\" -gt 50 ] \
   && grep -q '^outcome=incomplete' '$R/.hook-tests'" "$out5
$rec5"
check ".hook-tests from a stopped run holds none of the notices, which quote the runner's own source" \
  "! grep -qE 'Killed: 9|_src=' <<< \"\$rec5\"" "$rec5"
check "and it keeps the runner's own lines" \
  "grep -q '^run-all-tests progress: 1 of 3 suite(s) finished' <<< \"\$rec5\"" "$rec5"

# ---- where the writes landed (L322) ----
# This checkout's own folder may hold a real receive's results when it is a sync clone, so the
# check is that this suite left it exactly as it found it.
check "every result this suite caused is inside the fixture clone, and this checkout's own results are as they were" \
  "[ -d '$RES' ] && [ \"\$(rs_own_results)\" = \"\$OWN_BEFORE\" ]" "$(rs_own_results)"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
