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
says() { case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "wanted [$3] in: ${2:0:400}" ;; esac; }
silent() { [ -z "$2" ] && check "$1" ok || check "$1" "it said: ${2:0:400}"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-shared-skill-behind-notice.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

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

notice() {   # $1 = state dir, $2 = now -> what the hook prints on stdout; its exit code is $?
  printf '{"session_id":"s1","hook_event_name":"SessionStart"}' \
    | CLAUDE_SHARED_SKILL_REPO="$REPO" CLAUDE_SHARED_SKILL_STATE="$1" CLAUDE_SHARED_SKILL_NOW="$2" bash "$H" 2>/dev/null
}
record() {   # $1 = state dir, then key<TAB>value lines as they are written
  mkdir -p "$1"; local d="$1"; shift
  printf '%s\n' "$@" > "$d/status"
}
T=$'\t'

out="$(notice "$WORK/none" 1700000000)"; rc=$?
silent "no record: silence" "$out"
[ "$rc" -eq 0 ] && check "no record: exits 0" ok || check "no record: exits 0" "exit $rc"

record "$WORK/skipped" "outcome${T}skipped" "reason${T}no shared repository is set on this Mac"
silent "skipped: silence, since only the publishing Mac can tell whether the copy is behind" "$(notice "$WORK/skipped" 1700000000)"

record "$WORK/failed" "outcome${T}failed" "reason${T}the push was refused:${T}remote  said no" "reason${T}a later line" "behind_since${T}1700000000"
out="$(notice "$WORK/failed" 1700003600)"
says "failed: says the copy could not be published" "$out" "could not be published"
says "failed: with the recorded reason, whole, tab and spaces included" "$out" "remote  said no"
case "$out" in *"a later line"*) check "failed: the reason is the first line that holds it" "it said the later one" ;; *) check "failed: the reason is the first line that holds it" ok ;; esac
says "failed: and since when, in ET" "$out" "ET on"

record "$WORK/current" "outcome${T}ok" "ref${T}main" "inputs${T}skill.md" "source_blobs${T}skill.md=$blob1" "attempted_at${T}1700000000"
silent "ok and main unchanged: silence" "$(notice "$WORK/current" 1700090000)"

printf 'two\n' > "$REPO/skill.md"
GIT_COMMITTER_DATE="@1700100000 +0000" GIT_AUTHOR_DATE="@1700100000 +0000" git -C "$REPO" commit -q -am second
silent "ok, main changed ten minutes ago: not yet behind" "$(notice "$WORK/current" 1700100600)"
out="$(notice "$WORK/current" 1700107200)"
says "ok, main changed two hours ago with no publish since: says it may be behind" "$out" "may be behind"
says "and that no publish has run since" "$out" "no publish has run on this Mac since"

record "$WORK/badref" "outcome${T}ok" "ref${T}no-such-ref" "inputs${T}skill.md" "source_blobs${T}skill.md=$blob1"
says "ok, but the ref cannot be read: says it could not be checked" "$(notice "$WORK/badref" 1700107200)" "could not be checked"

record "$WORK/noinputs" "outcome${T}ok"
says "ok, but the record names no ref or inputs: says so" "$(notice "$WORK/noinputs" 1700107200)" "names no ref or inputs"

record "$WORK/garbled" "something${T}else"
says "a record with no outcome: said as a fault" "$(notice "$WORK/garbled" 1700107200)" "could not be read"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
