#!/usr/bin/env bash
# Tests for the ssh wiring of sleep_worktree's fetch in lib/sleep-queue.sh: a fetch from an ssh
# origin goes through the ssh program the caller names, handed the connect options the library
# adds, and a hang in it is stopped at the fetch's deadline together with the ssh.
#
# These rows were in test-sleep-queue.sh until that suite took the line that keeps git on this
# machine, under which git starts no ssh program (claude-config#5376), so this suite must never
# take that line. It pushes nothing, which is what lets a run of it alone by path past the merge
# gates without the line; the runner runs it with every other suite.
#
# Nothing leaves this machine: the origin's host is under .invalid, which never resolves, and its
# ssh is a script that records its arguments, says it started, and only waits.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/sleep-queue.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check_eq(){ if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '${3:0:600}')"; fi; }
check_has(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected to contain '$2', got '${3:0:600}')"; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: $LIB does not exist"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

export HOME="$WORK/home"
mkdir -p "$HOME/.claude/state/sleep" "$WORK/bin"
# shellcheck source=/dev/null
. "$LIB"

# A repository whose origin is an ssh address. The far repository is a local one, which the fetch
# never reaches: the ssh program below answers for it.
git -c init.defaultBranch=main init -q "$WORK/seed"
git -C "$WORK/seed" -c user.email=t@t -c user.name=t commit -q --allow-empty -m first
git clone -q --bare "$WORK/seed" "$WORK/demo.git"
git clone -q "$WORK/demo.git" "$WORK/hangrepo"
git -C "$WORK/hangrepo" config remote.origin.url git@sleep-queue.invalid:danwright32/demo.git

# The ssh stand-in: records its arguments, when it started, then its pid, then waits 30s (a setting,
# not measured) and ends.
printf '#!/bin/sh\necho "$*" > "%s.args"\ndate +%%s > "%s.started"\necho $$ > "%s.pid"\nexec sleep 30\n' \
  "$WORK/hang" "$WORK/hang" "$WORK/hang" > "$WORK/bin/hang-ssh"
chmod +x "$WORK/bin/hang-ssh"

# The fetch's deadline counts from the ssh saying it started (SLEEP_DEADLINE_FROM, #950), so the row
# measures the deadline, not how soon a busy machine starts the ssh.
out="$(GIT_SSH_COMMAND="$WORK/bin/hang-ssh" SLEEP_DEADLINE_FROM="$WORK/hang.pid" SLEEP_FETCH_TIMEOUT=2 sleep_worktree "$WORK/hangrepo" 33 2>&1)"; rc=$?
t1=$(date +%s)
check_eq "a fetch hung in its ssh gives the issue back" 2 "$rc"
check_has "saying it was stopped at its deadline" "took longer than 2s and was stopped" "$out"
started="$(cat "$WORK/hang.started" 2>/dev/null)"
check_eq "and returns well inside the hang" yes "$([ -n "$started" ] && [ $((t1 - started)) -lt 15 ] && echo yes || echo "no, started '$started', returned $t1")"
hp="$(cat "$WORK/hang.pid" 2>/dev/null)"
check_eq "the fetch ran the ssh program the caller named" ran "$([ -n "$hp" ] && echo ran || echo never)"
check_eq "and it is stopped with the fetch, not left running" stopped "$([ -n "$hp" ] && kill -0 "$hp" 2>/dev/null && echo running || echo stopped)"
args="$(cat "$WORK/hang.args" 2>/dev/null)"
check_has "handed the connect timeout the library adds" "-o ConnectTimeout=30" "$args"
check_has "and the keepalive it adds" "-o ServerAliveInterval=15 -o ServerAliveCountMax=4" "$args"
check_has "for the origin's host" "git@sleep-queue.invalid" "$args"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
