#!/usr/bin/env bash
# Tests for lib/recorded-pid.sh (claude-config#1909): the one rule for a process id written down
# moments ago whose command line cannot vouch for it yet. PR #1897 found the scanners gate reading
# the empty command line a Linux process shows inside execve as "the run I recorded is gone", and
# fixed it there; this is that rule moved to one place, so every site that checks a recorded id by
# its command line applies the same one (L370).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/recorded-pid.sh"

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
eq(){ if [ "$2" = "$3" ]; then ok; else bad "$1 (wanted '$2', got '$3')"; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: there is no shared rule at $LIB, so each site that checks a recorded process id by its command line keeps its own copy, or none"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

# Asked in a shell of its own each time, so nothing one case defines reaches the next.
young(){   # young <pid> <recorded at> -> the helper's exit code
  bash -c '. "$1"; recorded_pid_young "$2" "$3"; echo $?' _ "$LIB" "$1" "$2"
}
# The same, recorded <seconds> before the clock is read in that same shell, so the age is set by the
# case rather than by how long this suite took to reach it (L290).
young_ago(){   # young_ago <pid> <seconds> -> the helper's exit code
  bash -c '. "$1"; recorded_pid_young "$2" "$(( $(date +%s) - $3 ))"; echo $?' _ "$LIB" "$1" "$2"
}

now="$(date +%s)"
# A process of this suite's own, so nothing here can reach anything else, ended by the trap. Kept, and
# safe to keep (L1035, #2040): it sleeps ten minutes against the seconds this suite takes, so it ends
# only when the trap kills it, and the trap reaps it at once, after the last line has been printed.
sleep 600 </dev/null >/dev/null 2>&1 &
LIVE=$!
stop_live(){ kill -9 "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null; }
trap stop_live EXIT
# A pid that is certainly not running: one this suite started and has reaped.
sleep 0 & DEAD=$!; wait "$DEAD" 2>/dev/null

eq "#1909 the window is one minute, the setting #1897 chose" 60 "$(bash -c '. "$1"; printf %s "$RECORDED_PID_YOUNG"' _ "$LIB")"
eq "#1909 a running process recorded moments ago counts as itself" 0 "$(young_ago "$LIVE" 0)"
# Well inside the minute rather than at its edge, so a second ticking over between the two reads of
# the clock cannot carry it across.
eq "#1909 and so does one recorded 50 seconds ago" 0 "$(young_ago "$LIVE" 50)"
eq "#1909 one recorded 61 seconds ago does not" 1 "$(young_ago "$LIVE" 61)"
eq "#1909 nor one recorded an hour ago: its id may since belong to anything" 1 "$(young_ago "$LIVE" 3600)"
eq "#1909 a process that is not running never counts, however recently it was recorded" 1 "$(young_ago "$DEAD" 0)"
eq "#1909 a recording time in the future is not believed" 1 "$(young_ago "$LIVE" -3600)"
eq "#1909 an unreadable recording time is not believed" 1 "$(young "$LIVE" "")"
eq "#1909 nor one that is not a number" 1 "$(young "$LIVE" "soon")"
eq "#1909 an empty pid is not a process" 1 "$(young "" "$now")"
eq "#1909 nor one that is not a number" 1 "$(young "12x" "$now")"
# kill -0 0 signals this process's own group and succeeds, so 0 would read as running.
eq "#1909 and 0, which kill -0 answers for the whole process group, is not a process" 1 "$(young 0 "$now")"

# A process the shell may not signal (under a sandbox that refuses signals, or another account's)
# answers kill -0 with exit 1, as a gone one does, and only the words differ (claude-config#4163). The
# stand in refuses kill -0 for a live pid in the words bash uses, and passes everything else to the
# real kill, so a pid that has gone still says so.
REFUSING_KILL='kill(){ if [ "${1:-}" = -0 ] && [ "$#" -eq 2 ] && builtin kill -0 "$2" 2>/dev/null; then echo "bash: kill: ($2) - Operation not permitted" >&2; return 1; fi; builtin kill "$@"; }'
young_refused(){   # young_refused <pid> <seconds ago> -> the helper's exit code, kill -0 refused
  bash -c 'eval "$4"; . "$1"; recorded_pid_young "$2" "$(( $(date +%s) - $3 ))"; echo $?' _ "$LIB" "$1" "$2" "$REFUSING_KILL"
}
eq "#4163 a running process the shell may not signal, recorded moments ago, still counts as itself" 0 "$(young_refused "$LIVE" 0)"
eq "#4163 but not once the minute is past, whatever the refusal" 1 "$(young_refused "$LIVE" 3600)"
eq "#4163 control: a process that has gone still never counts when kill -0 refuses the living" 1 "$(young_refused "$DEAD" 0)"
# A copy with no pid-lock.sh beside it keeps the young process rule, reading kill -0 as it did before
# pid_running: installed with what it sources, then pid-lock.sh removed on purpose.
NOLOCK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.recorded-nolock.XXXXXXXX")" || NOLOCK=""
case "${NOLOCK%/}" in ''|/) bad "#4163 no throwaway folder for the copy without pid-lock.sh ('$NOLOCK')"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1 ;; esac
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOLOCK" recorded-pid.sh >/dev/null || bad "#4163 recorded-pid.sh could not be installed into $NOLOCK"
rm -f "$NOLOCK/pid-lock.sh"
# Asked through a driver that names the copy by its path written out, which the Slack drafts gate
# can follow where a sourced "$1" is not (claude-config#2538).
printf '. %q\nrecorded_pid_young "$1" "$(date +%%s)"; echo $?\n' "$NOLOCK/recorded-pid.sh" > "$NOLOCK/driver.sh"
eq "#4163 a copy with no pid-lock.sh beside it still counts a running process recorded moments ago" 0 \
  "$(bash "$NOLOCK/driver.sh" "$LIVE")"
eq "#4163 and still never counts a process that has gone" 1 "$(bash "$NOLOCK/driver.sh" "$DEAD")"
rm -rf "$NOLOCK"

# Every site that checks a recorded id by its command line takes the rule from here, never from a
# window of its own (L370, L613). A site's own copy of the minute is what this replaced.
for site in scanners-before-push.sh lib/suite-deadline.sh; do
  if grep -Eq '^[^#]*\. .*lib/recorded-pid\.sh|^[^#]*\. .*/recorded-pid\.sh' "$DIR/$site"; then ok
  else bad "#1909 $site takes the rule from lib/recorded-pid.sh"; fi
done
if grep -Eq '^[^#]*_SC_RUN_YOUNG' "$DIR/scanners-before-push.sh"; then
  bad "#1909 the scanners gate no longer keeps a young run window of its own"
else ok; fi

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
