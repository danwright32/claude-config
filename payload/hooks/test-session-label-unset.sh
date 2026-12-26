#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm 120 || exit $?
. "$HERE/lib/settings-file.sh"

HOOK="$HERE/session-label-unset.sh"
SETTINGS="$(hook_settings_file "$HERE/..")"
LABEL=CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() {
  if [ "$2" = ok ]; then
    pass=$((pass + 1))
    echo "ok: $1"
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}
start() { printf '{"session_id":"s1","hook_event_name":"SessionStart"}' | env CLAUDE_ENV_FILE="$1" bash "$HOOK" 2>&1; }

ENVF="$WORK/envfile"
printf 'export KEPT=yes\n' > "$ENVF"
out="$(start "$ENVF")"
rc=$?
{ [ "$rc" -eq 0 ] && [ -z "$out" ]; } && check "the hook exits 0 and says nothing" ok || check "the hook exits 0 and says nothing" "rc=$rc out=$out"
start "$ENVF" > /dev/null
lines="$(wc -l < "$ENVF" | tr -d ' ')"
[ "$lines" = 2 ] && check "a second start adds no second line, and the lines already there stay" ok || check "a second start adds no second line, and the lines already there stay" "$(cat "$ENVF")"

for sh in /bin/bash /bin/zsh; do
  if [ ! -x "$sh" ]; then
    echo "SUITE-PART-UNMEASURED the line in $sh, because $sh is not on this machine"
    continue
  fi
  got="$(env "$LABEL=The outer session" "$sh" -c "$(cat "$ENVF")
: && env" 2>&1)"
  case "$got" in
    *"$LABEL"*) check "$sh: a program a command starts is not handed the session's name" "it still holds $LABEL" ;;
    *KEPT=yes*) check "$sh: a program a command starts is not handed the session's name" ok ;;
    *) check "$sh: a program a command starts is not handed the session's name" "env did not run: $got" ;;
  esac
  got="$(env -u "$LABEL" "$sh" -euc "$(cat "$ENVF")
: && echo ran" 2>&1)"
  [ "$got" = ran ] && check "$sh: with no name set the line is silent and the command still runs" ok || check "$sh: with no name set the line is silent and the command still runs" "$got"
done

out="$(printf '{}' | env -u CLAUDE_ENV_FILE bash "$HOOK" 2>&1)"
rc=$?
case "$rc:$out" in
  0:*"no CLAUDE_ENV_FILE"*) check "with no env file the hook says what that leaves" ok ;;
  *) check "with no env file the hook says what that leaves" "rc=$rc out=$out" ;;
esac
out="$(start "$WORK/absent/envfile")"
rc=$?
case "$rc:$out" in
  0:*"could not be written"*) check "an env file it cannot write is said" ok ;;
  *) check "an env file it cannot write is said" "rc=$rc out=$out" ;;
esac

wired="$(jq '[.hooks.SessionStart[].hooks[] | select(.command | endswith("/hooks/session-label-unset.sh"))] | length' "$SETTINGS" 2>&1)"
[ "$wired" = 1 ] && check "the hook runs once at every session start" ok || check "the hook runs once at every session start" "$wired"

if grep -q "env.set('$LABEL'" "$HERE/../mods/auto-session-name/hooks/register.ts" 2> /dev/null; then
  check "the name cleared is the one the naming mod sets" ok
else
  check "the name cleared is the one the naming mod sets" "auto-session-name does not set $LABEL"
fi

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
