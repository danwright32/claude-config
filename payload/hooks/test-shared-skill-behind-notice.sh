#!/usr/bin/env bash
# Tests for shared-skill-behind-notice.sh (claude-config#4692): what it says at session start for
# each state of the publisher's record, read against a throwaway repository standing in for the
# sync clone. The publisher that writes the record is tested in the repository's
# tests/test-shared-skill-publish.sh; this suite is installed beside the hook and needs neither.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/shared-skill-behind-notice.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-shared-skill-behind-notice.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
printf '{"session_id":"s1","hook_event_name":"SessionStart"}' > "$WORK/input"

# Every run keeps the hook's stdout, stderr and exit code apart, so a hook that is missing, crashes
# or prints an error is never read as one that chose to say nothing. Each silent case is followed
# by its control, the same fixture with one field changed so that the hook must speak: a harness
# that cannot run the hook fails the pair.
OUT=""; ERR=""; RC=0
run_hook() {   # $1 = state dir, $2 = now -> OUT, ERR, RC
  CLAUDE_SHARED_SKILL_REPO="$REPO" CLAUDE_SHARED_SKILL_STATE="$1" CLAUDE_SHARED_SKILL_NOW="$2" \
    bash "$H" < "$WORK/input" > "$WORK/stdout" 2> "$WORK/stderr"
  RC=$?
  OUT="$(cat "$WORK/stdout")"; ERR="$(cat "$WORK/stderr")"
}
silent() {   # $1 = case: the last run exited 0 with nothing on stdout or stderr
  if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then check "$1" ok
  else check "$1" "exit $RC, stdout [${OUT:0:200}], stderr [${ERR:0:200}]"; fi
}
says() {   # $1 = case, $2 = words: the last run exited 0 and its stdout, which Claude Code reads, holds them
  if [ "$RC" -ne 0 ]; then check "$1" "exit $RC, stderr [${ERR:0:300}]"
  else case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "wanted [$2] in stdout: ${OUT:0:400}" ;; esac; fi
}

# Git runs with no system config and a global config holding only an identity, so no setting of
# this Mac's names a program git would start.
printf '[user]\n\tname = t\n\temail = t@e\n' > "$WORK/gitconfig"
export GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0

REPO="$WORK/repo"
git init -q -b main "$REPO"
printf 'one\n' > "$REPO/skill.md"
git -C "$REPO" add skill.md
GIT_COMMITTER_DATE="@1700000000 +0000" GIT_AUTHOR_DATE="@1700000000 +0000" git -C "$REPO" commit -q -m first
blob1="$(git -C "$REPO" rev-parse main:skill.md)"

record() {   # $1 = state dir, then key<TAB>value lines as they are written
  mkdir -p "$1"; local d="$1"; shift
  printf '%s\n' "$@" > "$d/status"
}
T=$'\t'

run_hook "$WORK/none" 1700000000
silent "no record: exit 0 and silence on both streams"
record "$WORK/none-control" "outcome${T}failed" "reason${T}the push was refused"
run_hook "$WORK/none-control" 1700000000
says "no record, control: the same folder holding a failed record speaks" "could not be published"

record "$WORK/skipped" "outcome${T}skipped" "reason${T}no shared repository is set on this Mac"
run_hook "$WORK/skipped" 1700000000
silent "skipped: exit 0 and silence, since only the publishing Mac can tell whether the copy is behind"
record "$WORK/skipped-control" "outcome${T}failed" "reason${T}no shared repository is set on this Mac"
run_hook "$WORK/skipped-control" 1700000000
says "skipped, control: the same record with outcome failed speaks" "could not be published"

record "$WORK/failed" "outcome${T}failed" "reason${T}the push was refused:${T}remote  said no" "reason${T}a later line" "behind_since${T}1700000000"
run_hook "$WORK/failed" 1700003600
says "failed: says the copy could not be published" "could not be published"
says "failed: with the recorded reason, whole, tab and spaces included" "remote  said no"
if [ "$RC" -eq 0 ] && [[ "$OUT" == *"remote  said no"* ]] && [[ "$OUT" != *"a later line"* ]]; then
  check "failed: the reason said is the first line that holds it, and only that one" ok
else
  check "failed: the reason said is the first line that holds it, and only that one" "exit $RC, stdout [${OUT:0:400}]"
fi
# behind_since 1700000000 is 5:13 PM ET on Nov 14 (2023), with GNU date on Linux and BSD date on macOS alike.
says "failed: and since when, in ET" "5:13 PM ET on Nov 14"

record "$WORK/current" "outcome${T}ok" "ref${T}main" "inputs${T}skill.md" "source_blobs${T}skill.md=$blob1" "attempted_at${T}1700000000"
run_hook "$WORK/current" 1700090000
silent "ok and main unchanged: exit 0 and silence on both streams"
record "$WORK/current-control" "outcome${T}ok" "ref${T}main" "inputs${T}skill.md" "source_blobs${T}skill.md=0000000000000000000000000000000000000000" "attempted_at${T}1700000000"
run_hook "$WORK/current-control" 1700090000
says "ok and main unchanged, control: the same record naming another published text speaks" "may be behind"

printf 'two\n' > "$REPO/skill.md"
GIT_COMMITTER_DATE="@1700100000 +0000" GIT_AUTHOR_DATE="@1700100000 +0000" git -C "$REPO" commit -q -am second
run_hook "$WORK/current" 1700100600
silent "ok, main changed ten minutes ago: exit 0 and silence, not yet behind"
run_hook "$WORK/current" 1700107200
says "ok, main changed two hours ago with no publish since (the control of ten minutes): says it may be behind" "may be behind"
says "and that no publish has run since" "no publish has run on this Mac since"

record "$WORK/badref" "outcome${T}ok" "ref${T}no-such-ref" "inputs${T}skill.md" "source_blobs${T}skill.md=$blob1"
run_hook "$WORK/badref" 1700107200
says "ok, but the ref cannot be read: says it could not be checked" "could not be checked"

record "$WORK/noinputs" "outcome${T}ok"
run_hook "$WORK/noinputs" 1700107200
says "ok, but the record names no ref or inputs: says so" "names no ref or inputs"

record "$WORK/garbled" "something${T}else"
run_hook "$WORK/garbled" 1700107200
says "a record with no outcome: said as a fault" "could not be read"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
