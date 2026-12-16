#!/usr/bin/env bash
# Tests for what the payload write gate decides when lib/pid-lock.sh is missing beside
# lib/sync-clone.sh (claude-config#3601).
#
# The gate reads the watcher through lib/sync-clone.sh, which reads a process through
# lib/pid-lock.sh. With that file missing, a pid file that names a process settles nothing about
# it, a process that has gone included, so the write is refused and the refusal names the missing
# file. With the library there, the same pid file naming a process that has gone lets the write
# through, which is the control each refusal here is read against.
#
# A suite of its own, apart from test-payload-write-gate.sh, which is already long
# (claude-config#3957). No watcher process is started: without the library none is ever read.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-no-pid-lock: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"
[ -f "$DIR/lib/pid-lock.sh" ] || not_run "needs lib/pid-lock.sh beside it, for the control"

# What the EXIT trap removes must be a folder made for this suite, never nothing, the folder this
# suite was started from, the root, the home folder or the temporary folder itself: refuse to run
# instead. test-lock-suites-scratch-guard.sh runs this suite against each of those answers.
FIX="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-no-pid-lock.XXXXXXXX")" || FIX=""
_tmp="${TMPDIR:-/tmp}"
case "${FIX%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}") echo "test-payload-write-gate-no-pid-lock: refusing to run: throwaway directory came back as '$FIX'." >&2; exit 2 ;;
esac
FIX="$(cd "$FIX" && pwd -P)" || exit 2
trap 'rm -rf "$FIX"' EXIT

# A development checkout, which is what a watcher can reach: a real git checkout with a payload.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/tests" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/tests/a.sh"
git init -q "$FIX/dev" 2>/dev/null
[ -e "$FIX/dev/.git" ] || not_run "the fixture checkout could not be made a git checkout"

# The gate as an install that lost the one file: a copy with its own lib folder, pid-lock.sh removed.
mkdir -p "$FIX/nolib"
cp "$HOOK" "$FIX/nolib/payload-write-gate.sh"
cp -RL "$DIR/lib" "$FIX/nolib/lib"
rm -f "$FIX/nolib/lib/pid-lock.sh"
[ -f "$FIX/nolib/lib/sync-clone.sh" ] && [ ! -e "$FIX/nolib/lib/pid-lock.sh" ] \
  && check "(fixture) the copied gate has sync-clone.sh and no pid-lock.sh beside it" ok \
  || check "(fixture) the copied gate has sync-clone.sh and no pid-lock.sh beside it" "$(ls "$FIX/nolib/lib" 2>&1 | tr '\n' ' ')"

# Two pid files: one naming a process that has gone, a child that ended and was collected, and one
# naming a process that is running and is no watcher, this suite's own shell.
( exit 0 ) & GONE=$!
wait "$GONE"
printf '%s\n' "$GONE" > "$FIX/gone.pid"
printf '%s\n' "$$" > "$FIX/running.pid"
NOPIDF="$FIX/nosuchpidfile"
HOLD="$FIX/hold"

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID
edit(){ # edit <gate> <file path> <pid file> -> OUT what the gate said, RC its exit code
  OUT="$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s"}}' "$FIX/dev" "$2" \
    | env SYNC_WATCH_PID_FILE="$3" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$1" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, wanted 2: $OUT"; fi; }
allowed(){ if [ "$RC" -eq 0 ]; then check "$1" ok; else check "$1" "exit $RC, wanted 0: $OUT"; fi; }
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "'$2' not in: $OUT" ;; esac; }
unsaid(){ case "$OUT" in *"$2"*) check "$1" "it said '$2'" ;; *) check "$1" ok ;; esac; }
UNREAD_WORDS="could not read whether a watch daemon is live"
LIVE_WORDS="a watch daemon is live on this Mac running from another clone"

echo "payload write gate without lib/pid-lock.sh: a pid file naming a process that has gone"
edit "$HOOK" "$FIX/dev/payload/LESSONS.md" "$FIX/gone.pid"
allowed "(control) with the library beside it, a pid file naming a process that has gone lets a payload Edit through"
edit "$FIX/nolib/payload-write-gate.sh" "$FIX/dev/payload/LESSONS.md" "$FIX/gone.pid"
refused "without the library, the same Edit is refused, since nothing there could test that process"
says "and the refusal says the watcher could not be read" "$UNREAD_WORDS"
says "and names the process the pid file names" "names process $GONE"
says "and gives the missing library as the reason" "lib/pid-lock.sh, which reads a process, could not be loaded"
says "and the command that shows it is missing" "ls -l $FIX/nolib/lib/pid-lock.sh"
says "and the file it refused" "$FIX/dev/payload/LESSONS.md"
unsaid "and never that a watcher is live, which nothing there saw" "$LIVE_WORDS"

echo "payload write gate without lib/pid-lock.sh: a pid file naming a running process that is no watcher"
edit "$HOOK" "$FIX/dev/payload/LESSONS.md" "$FIX/running.pid"
allowed "(control) with the library beside it, a pid file naming a running process that is no watcher lets the Edit through"
edit "$FIX/nolib/payload-write-gate.sh" "$FIX/dev/payload/LESSONS.md" "$FIX/running.pid"
refused "without the library, the same Edit is refused"
says "and its refusal gives the missing library as the reason too" "lib/pid-lock.sh, which reads a process, could not be loaded"

echo "payload write gate without lib/pid-lock.sh: what is still let through"
edit "$FIX/nolib/payload-write-gate.sh" "$FIX/dev/payload/LESSONS.md" "$NOPIDF"
allowed "with no pid file there is no process to read, and the Edit is let through"
edit "$FIX/nolib/payload-write-gate.sh" "$FIX/dev/tests/a.sh" "$FIX/gone.pid"
allowed "and a write outside payload is not refused over a library it never needed"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
