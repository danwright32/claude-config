#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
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
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/nightly-suite.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
case "$WORK" in /*) ;; *) echo "FAIL: WORK is not an absolute path. Refusing to run."; exit 1 ;; esac

REAL_AGENTS="$HOME/Library/LaunchAgents"
real_agents(){ local f; for f in "$REAL_AGENTS"/com.claudesync.*.plist; do [ -f "$f" ] && printf '%s %s\n' "$f" "$(cksum < "$f")"; done; true; }
REAL_BEFORE="$(real_agents)"

STUBS="$WORK/bin"; mkdir -p "$STUBS"
LOADED="$WORK/loaded"; NOTIFIED="$WORK/notified"
cat > "$STUBS/launchctl" <<STUB
#!/bin/bash
touch "$LOADED"
case "\$1" in
  load)   l="\$(basename "\$2" .plist)"; grep -qxF "\$l" "$LOADED" || printf '%s\n' "\$l" >> "$LOADED" ;;
  unload) grep -vxF "\$(basename "\$2" .plist)" "$LOADED" > "$LOADED.tmp"; mv "$LOADED.tmp" "$LOADED" ;;
  list)   printf 'PID\tStatus\tLabel\n'; while IFS= read -r l; do printf -- '-\t0\t%s\n' "\$l"; done < "$LOADED" ;;
esac
exit 0
STUB
cat > "$STUBS/notifier" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$NOTIFIED"
STUB
chmod +x "$STUBS/launchctl" "$STUBS/notifier"
RUNPATH="$STUBS:$PATH"
if [ "$(PATH="$RUNPATH" command -v launchctl)" != "$STUBS/launchctl" ]; then
  echo "FAIL: the stub launchctl is not the one on PATH, so this suite would reach the real launchd. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
FSWATCH="$WORK/fswatch"; printf '#!/bin/bash\ntrue\n' > "$FSWATCH"; chmod +x "$FSWATCH"

export SYNC_PS_FIXTURE="$WORK/ps-none"; : > "$SYNC_PS_FIXTURE"
export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_NO_HOOK_TESTS=1
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e

FAKEHOME="$WORK/mac"; OWN="$FAKEHOME/.claude"; AGENTS="$FAKEHOME/Library/LaunchAgents"
mkdir -p "$OWN/state/sessions" "$OWN/hooks" "$AGENTS"
cp "$PAY/run-all-tests.sh" "$OWN/hooks/run-all-tests.sh"
cp -R "$PAY/lib" "$OWN/hooks/lib"
RUN_CLOCK_SET="$WORK/run-clock"; printf '100\n' > "$RUN_CLOCK_SET"
printf '#!/usr/bin/env bash\nsleep "${NS_SLEEP:-2}"\nif [ -n "${NS_TAKES:-}" ]; then read -r at < "%s"; echo "$((at + NS_TAKES))" > "%s"; fi\necho "SUITE-RESULT passed=1 failed=0"\n' "$RUN_CLOCK_SET" "$RUN_CLOCK_SET" > "$OWN/hooks/test-ns-slow.sh"
printf '#!/usr/bin/env bash\nif [ -e "%s/fails" ]; then echo "FAIL: on purpose"; echo "SUITE-RESULT passed=0 failed=1"; exit 1; fi\nsleep "${NS_TWO_SLEEP:-0}"\necho "SUITE-RESULT passed=1 failed=0"\n' "$WORK" > "$OWN/hooks/test-ns-two.sh"
chmod +x "$OWN/hooks/"test-ns-*.sh
bare="$WORK/remote.git"; git init -q --bare -b main "$bare"
CLONE="$WORK/clone"; git clone -q "$bare" "$CLONE" 2>/dev/null
git -C "$CLONE" checkout -q -b main 2>/dev/null
printf 'seed\n' > "$CLONE/README"; git -C "$CLONE" add README
git -C "$CLONE" commit -q -m seed; git -C "$CLONE" push -q -u origin main 2>/dev/null
: > "$LOADED"; : > "$NOTIFIED"

run(){
  local cmd="$1"; shift
  env -u SYNC_LAUNCHAGENTS -u SYNC_NO_LAUNCHCTL -u SYNC_CLONE_REGISTRY -u SYNC_ZSHRC -u SYNC_HOLD_FILE \
    -u SYNC_WATCH_PID_FILE -u SYNC_LOG_FILE -u SYNC_RETIRED_FILE -u SYNC_NO_HOOK_TESTS -u HOOK_TESTS_RUNNING \
    -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT -u HOOK_TESTS_DEADLINE -u CI \
    HOME="$FAKEHOME" PATH="$RUNPATH" CLAUDE_HOME="$OWN" SYNC_REPO="$CLONE" SYNC_FSWATCH="$FSWATCH" \
    SYNC_NO_NOTIFY=0 SYNC_NOTIFIER="$STUBS/notifier" CLAUDE_SUITE_RUN_ID= \
    SYNC_POLL_INTERVAL=0.1 SYNC_HOOK_TESTS_TIMEOUT=1 SYNC_SUITE_STOP_GRACE=2 \
    LOAD_AVERAGE_CMD="echo 1" LOAD_AVERAGE_CORES=12 HOOK_TESTS_SLOT_DIR="$WORK/slot" HOOK_TESTS_JOBS="${NS_JOBS:-2}" \
    HOOK_TESTS_RUN_CLOCK="$RUN_CLOCK_SET" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_FLAKE_RECHECK=0 \
    bash "$SCRIPT" "$cmd" "$@" 2>&1
}
REC="$OWN/state/nightly-suite/last-run"
rec(){ mkdir -p "$OWN/state/nightly-suite"; printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" > "$REC"; }
NOW="$(date +%s)"
LABEL="com.claudesync.nightly-suite"

# ==== 1. install-autosync writes the nightly agent beside the sync agents ====
out="$(run status)"
check "not installed: status says so and names the installer" has "$out" "nightly full suite run: not installed"
out="$(run install-autosync)"
check "install-autosync: writes the nightly agent" test -f "$AGENTS/$LABEL.plist"
check "install-autosync: the agent runs nightly-suite" grep -q '<string>nightly-suite</string>' "$AGENTS/$LABEL.plist"
check "install-autosync: once a night, at a set hour" grep -q '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer>' "$AGENTS/$LABEL.plist"
check "install-autosync: loads it" grep -qxF "$LABEL" "$LOADED"
check "install-autosync: says it installed it" has "$out" "Installed the nightly full run of the hook suite"

# ==== 2. a missing agent where the sync agents are installed is said by stuck ====
rm -f "$AGENTS/$LABEL.plist"
out="$(run stuck)"
check "stuck: a Mac with the sync agents but no nightly agent is told" has "$out" "nightly-suite-not-installed	"
out="$(run install-autosync)"

# ==== 3. a clean run: every suite, its own limit, nothing said ====
: > "$NOTIFIED"
out="$(run nightly-suite)"; rc=$?
check "clean run: exits 0" test "$rc" -eq 0
check "clean run: runs every suite, past the receive's one second limit, and passes" has "$out" "all 2 of its suites"
check "clean run: records passed" grep -q '	passed	' "$REC"
check "clean run: posts nothing" test ! -s "$NOTIFIED"
out="$(run stuck)"
check "clean run: stuck says nothing about it" lacks "$out" "nightly-suite"
out="$(run status)"
check "clean run: status says when it last ran and that it passed" has "$out" "nightly full suite run: installed, last ran"

# ==== 4. a failed run notifies once and stays on stuck ====
: > "$WORK/fails"
out="$(run nightly-suite)"; rc=$?
check "failed run: exits 1" test "$rc" -eq 1
check "failed run: posts one notification" test "$(wc -l < "$NOTIFIED" | tr -d ' ')" = 1
check "failed run: the notification says it was the nightly run" grep -q 'nightly full run' "$NOTIFIED"
check "failed run: records failed, naming the suite" grep -q '	failed	.*test-ns-two.sh' "$REC"
out="$(run stuck)"
check "failed run: stuck says it, naming the suite" has "$out" "nightly-suite-failed	"
rm -f "$WORK/fails"

# ==== 5. a run that cannot finish in its own limit notifies too ====
: > "$NOTIFIED"
out="$(NS_SLEEP=30 SYNC_NIGHTLY_SUITE_TIMEOUT=3 run nightly-suite)"; rc=$?
check "unfinished run: exits 1" test "$rc" -eq 1
check "unfinished run: records incomplete" grep -q '	incomplete	' "$REC"
check "unfinished run: notifies" grep -q 'could not finish' "$NOTIFIED"
out="$(run stuck)"
check "unfinished run: stuck says it" has "$out" "nightly-suite-incomplete	"

# ==== 6. a missed run is noticed ====
rec "$(( NOW - 3 * 86400 ))" passed 10 "$(( NOW - 3 * 86400 ))" -
out="$(run stuck)"
check "missed: a last run three days old is overdue" has "$out" "nightly-suite-overdue	"
rec "$(( NOW - 3600 ))" passed 10 "$(( NOW - 3600 ))" -
out="$(run stuck)"
check "missed: an hour old is not" lacks "$out" "nightly-suite-overdue"
rec "$(( NOW - 3600 ))" slotwait 0 "$(( NOW - 3 * 86400 ))" "it waited for the slot"
out="$(run stuck)"
check "missed: a run last night that verified nothing, after three days without a verdict, is overdue" has "$out" "nightly-suite-overdue	"
rm -f "$REC"
python3 -c 'import os,sys; t=float(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$AGENTS/$LABEL.plist" "$(( NOW - 3 * 86400 ))"
out="$(run stuck)"
check "missed: installed three days ago and never run is overdue" has "$out" "never finished a run"
printf 'garbage\n' > "$REC"
out="$(run stuck)"
check "missed: an unreadable record is said, not read as fine" has "$out" "nightly-suite-unreadable	"

SLOW="$OWN/state/nightly-suite/slow"
: > "$NOTIFIED"
out="$(run nightly-suite)"
check "slow suites: a run whose suites are all quick says so in its own output, with the limit" has "$out" "No suite took more than 500 seconds (2 of 2 timed)"
check "slow suites: and posts nothing" test ! -s "$NOTIFIED"
out="$(NS_JOBS=1 NS_TAKES=9 SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"; rc=$?
check "slow suites: a run that passes with one past the limit still exits 0" test "$rc" -eq 0
check "slow suites: it posts one notification" test "$(wc -l < "$NOTIFIED" | tr -d ' ')" = 1
check "slow suites: the notification names the suite" grep -q 'test-ns-slow.sh' "$NOTIFIED"
check "slow suites: and never the quick one" lacks "$(cat "$NOTIFIED")" "test-ns-two.sh"
out="$(run stuck)"
check "slow suites: stuck says it, with the limit the run was held to" has "$out" "past the 5 second limit"
check "slow suites: naming the suite" has "$out" "test-ns-slow.sh (9 seconds)"
check "slow suites: and no failure, since every suite passed" lacks "$out" "nightly-suite-failed"
: > "$NOTIFIED"; : > "$WORK/fails"
out="$(NS_JOBS=1 NS_TAKES=9 SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
out="$(run stuck)"
check "slow suites: a failed run's slow suite is said beside the failure" has "$out" "nightly-suite-slow	"
check "slow suites: and the failure is still said" has "$out" "nightly-suite-failed	"
rm -f "$WORK/fails"
: > "$NOTIFIED"
out="$(NS_SLEEP=30 SYNC_NIGHTLY_SUITE_TIMEOUT=3 SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
check "slow suites: a run stopped before it timed the slow one goes on naming it" has "$(run stuck)" "test-ns-slow.sh (9 seconds)"
check "slow suites: and never says none was slow" lacks "$out" "No suite took more than"
check "slow suites: nor posts it again, having timed none past the limit" lacks "$(cat "$NOTIFIED")" "past the 5 second limit"
: > "$NOTIFIED"
out="$(NS_SLEEP=30 NS_TWO_SLEEP=30 SYNC_NIGHTLY_SUITE_TIMEOUT=3 SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
check "slow suites: a run that timed no suite posts that" grep -q 'could not tell how long any suite took' "$NOTIFIED"
out="$(run stuck)"
check "slow suites: and stuck says it" has "$out" "nightly-suite-slow-unmeasured	"
check "slow suites: beside the slow one still known" has "$out" "test-ns-slow.sh (9 seconds)"
cp "$SLOW" "$WORK/slow-before"
printf '#!/usr/bin/env bash\nif [ -n "${NS_REFUSES:-}" ]; then echo "SUITE-NOT-RUN on purpose"; exit 2; fi\n' > "$WORK/refusing"; tail -n +2 "$OWN/hooks/test-ns-slow.sh" >> "$WORK/refusing"
cp "$WORK/refusing" "$OWN/hooks/test-ns-slow.sh"
out="$(NS_REFUSES=1 SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
check "slow suites: control: the slow one could not run that night" grep -q 'test-ns-slow.sh	NOT RUN	' "$CLONE/.hook-tests"
check "slow suites: one that could not run is still named" has "$(run stuck)" "test-ns-slow.sh (9 seconds)"
cp "$OWN/hooks/run-all-tests.sh" "$WORK/real-runner.sh"
printf '#!/usr/bin/env bash\necho "stopped before any suite"; exit 1\n' > "$OWN/hooks/run-all-tests.sh"
rm -rf "$CLONE/.hook-tests-suites"
out="$(SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
check "slow suites: control: that night's record lists no suite" lacks "$(cat "$CLONE/.hook-tests")" "suite	"
check "slow suites: a night that listed no suite goes on naming the slow one" has "$(run stuck)" "test-ns-slow.sh (9 seconds)"
cat > "$OWN/hooks/run-all-tests.sh" <<'STOPPED'
#!/usr/bin/env bash
mkdir -p "$HOOK_TESTS_RESULTS"
printf '1\ttest-ns-slow.sh\n2\ttest-ns-two.sh\n' > "$HOOK_TESTS_RESULTS/suites"
echo 0 > "$HOOK_TESTS_RESULTS/1.rc"
echo 1 > "$HOOK_TESTS_RESULTS/1.sec"
echo 'results=kept' > "$HOOK_TESTS_BEGUN_FILE"
exit 1
STOPPED
cp "$WORK/slow-before" "$SLOW"; : > "$NOTIFIED"; chmod 000 "$SLOW"
out="$(SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
chmod 600 "$SLOW"
check "slow suites: control: a stopped night records the slow one as finished in time" grep -q 'test-ns-slow.sh	exited 0	1s' "$CLONE/.hook-tests"
check "slow suites: a list of slow suites that could not be read is left as it was" cmp -s "$SLOW" "$WORK/slow-before"
check "slow suites: and that is posted" grep -q 'could not work out which suites were slow' "$NOTIFIED"
cp "$WORK/slow-before" "$SLOW"
out="$(SYNC_NIGHTLY_SUITE_SLOW=5 run nightly-suite)"
check "slow suites: one that finished in time on a stopped night is no longer named" lacks "$(run stuck)" "test-ns-slow.sh"
cp "$WORK/real-runner.sh" "$OWN/hooks/run-all-tests.sh"
rm -f "$SLOW"; mkdir -p "$SLOW/in-the-way"; : > "$NOTIFIED"; chmod 500 "$OWN/state/nightly-suite"
out="$(run nightly-suite)"
chmod 700 "$OWN/state/nightly-suite"; rmdir "$SLOW/in-the-way" "$SLOW"
check "slow suites: a list that cannot be written is posted" grep -q 'could not record which suites were slow' "$NOTIFIED"
cp "$WORK/slow-before" "$SLOW"
cp "$OWN/hooks/run-all-tests.sh" "$WORK/real-runner.sh"; rm -f "$OWN/hooks/run-all-tests.sh"
out="$(run nightly-suite)"
check "slow suites: a night that ran nothing leaves what the last run found" cmp -s "$SLOW" "$WORK/slow-before"
cp "$WORK/real-runner.sh" "$OWN/hooks/run-all-tests.sh"
: > "$NOTIFIED"
out="$(run nightly-suite)"
check "slow suites: the next run with none past the limit clears it" lacks "$(run stuck)" "nightly-suite-slow"
check "slow suites: and posts nothing" test ! -s "$NOTIFIED"
printf 'garbage\n' > "$SLOW"
check "slow suites: a record that cannot be read is said, never read as none slow" has "$(run stuck)" "nightly-suite-slow-unreadable	"
printf 'at\t%s\n' "$NOW" > "$SLOW"
check "slow suites: and so is one cut off after its time" has "$(run stuck)" "nightly-suite-slow-unreadable	"

check "the real launch agents on this Mac were not touched" test "$REAL_BEFORE" = "$(real_agents)"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
