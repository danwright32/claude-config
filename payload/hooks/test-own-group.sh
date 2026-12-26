#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$DIR/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-own-group.XXXXXX")"
case "${WORK%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: $(basename "$0"): refusing to run: the throwaway directory came back as '$WORK'."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$WORK"' EXIT

if ! . "$DIR/lib/own-group.sh" 2>/dev/null || ! declare -F og_start og_wait og_said >/dev/null; then
  echo "FAIL: $DIR/lib/own-group.sh is missing, or does not define og_start, og_wait and og_said, so there is no library to test."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1" | sed '2,$s/^/  /'; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1200}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:1200}')"; fi; }
gone(){ ! kill -0 "$1" 2>/dev/null; }
group_of(){ ps -o pgid= -p "$1" 2>/dev/null | tr -d ' '; }

held() {
  /bin/bash -c 'echo $$ > "$1/grandchild.new"; mv "$1/grandchild.new" "$1/grandchild.pid"
    t0=$SECONDS
    while [ -e "$1/hold" ] && [ $((SECONDS - t0)) -lt "$((FAKE_HANG_S * 2))" ]; do /bin/sleep 0.1; done' held "$WORK"
}
speaks() { echo "to out"; echo "to err" >&2; read -r line; echo "read $line"; return 3; }

: > "$WORK/hold"
og_start "$WORK/said" /dev/null /dev/null /dev/null held; rc=$?
leader="$OG_PID"
check_eq "a command is started" "0" "$rc"
hang_wait '[ -s "$WORK/grandchild.pid" ]' || bad "the started command reached the step it holds"
grandchild="$(cat "$WORK/grandchild.pid" 2>/dev/null)"
check_eq "the shell it runs in leads a process group of its own" "$leader" "$(group_of "$leader")"
check_eq "and what that shell starts is in the same group" "$leader" "$(group_of "${grandchild:-0}")"
[ "$(group_of "$leader")" != "$(group_of $$)" ] && ok || bad "a group that is not the caller's"
kill -HUP -- "-$leader" 2>/dev/null
if [ -n "$grandchild" ] && hang_wait 'gone "$grandchild"'; then ok
else bad "a hangup to the group ends what the command started (pid '${grandchild:-none}' is still running)"; kill -KILL "${grandchild:-0}" 2>/dev/null; fi
og_wait "$leader"
rm -f "$WORK/hold"

: > "$WORK/hold"; rm -f "$WORK/grandchild.pid"
( og_start "$WORK/said-held" /dev/null /dev/null /dev/null held; echo "$OG_PID" > "$WORK/held.pid" ) 2> "$WORK/caller-stderr"
held_pid="$(cat "$WORK/held.pid" 2>/dev/null)"
hang_wait '[ -s "$WORK/grandchild.pid" ]' || bad "the command started by a caller that has gone reached its step"
if [ -x /usr/sbin/lsof ] && [ -n "$held_pid" ]; then
  open_files="$(/usr/sbin/lsof -p "$held_pid" 2>/dev/null)"
  check "lsof could read the open files of the started shell" "$held_pid" "$open_files"
  if [[ "$open_files" != *"caller-stderr"* ]]; then ok
  else bad "the started shell does not hold its caller's standard error open after the caller has gone"; echo "  open: $(grep caller-stderr <<< "$open_files")"; fi
else
  echo "SUITE-PART-UNMEASURED whether the started shell holds its caller's standard error, because /usr/sbin/lsof is not here or no process id was kept"
fi
rm -f "$WORK/hold"
[ -n "$held_pid" ] && { hang_wait 'gone "$held_pid"' || kill -KILL -- "-$held_pid" 2>/dev/null; }
check_eq "and the caller's own standard error took nothing from the start" "" "$(cat "$WORK/caller-stderr")"

printf 'the line\n' > "$WORK/in"
og_start "$WORK/said2" "$WORK/in" "$WORK/out" "$WORK/err" speaks
og_wait "$OG_PID"; rc=$?
check_eq "og_wait gives the command's own exit code" "3" "$rc"
check_eq "its input is the file named" "to out
read the line" "$(cat "$WORK/out")"
check_eq "and its standard error goes to the file named" "to err" "$(cat "$WORK/err")"

set +m
og_start "$WORK/said3" /dev/null /dev/null /dev/null true; og_wait "$OG_PID"
case "$-" in *m*) bad "a caller without job control is left without it" ;; *) ok ;; esac
set -m
og_start "$WORK/said3" /dev/null /dev/null /dev/null true; og_wait "$OG_PID"
case "$-" in *m*) ok ;; *) bad "a caller with job control is left with it" ;; esac
set +m

OG_PID=stale
og_start "$WORK/no-such-folder/said" /dev/null /dev/null /dev/null touch "$WORK/started"
rc=$?
check_eq "with no file for what bash says, nothing is started" "1" "$rc"
check_eq "and no process id is given" "" "$OG_PID"
[ ! -e "$WORK/started" ] && ok || bad "and the command did not run"

line_for(){ printf '%s: child setpgid (%s to %s): Operation not permitted' "$1" "$2" "$2"; }
s="$WORK/said-cases"
line_for gate.sh 4242 > "$s"; echo 4242 > "$s.led"
check_eq "bash's line for this start is not passed on once its shell was seen leading its group" "" "$(og_said "$s" 4242 2>&1)"
: > "$s.led"
check_eq "it is passed on when the shell was never seen leading its group" "$(line_for gate.sh 4242)" "$(og_said "$s" 4242 2>&1)"
echo 4242 > "$s.led"
check_eq "and when it names another process" "$(line_for gate.sh 4242)" "$(og_said "$s" 4243 2>&1)"
echo 4243 > "$s.led"
check_eq "and when the mark left by an earlier start names another shell" "$(line_for gate.sh 4242)" "$(og_said "$s" 4242 2>&1)"
rm -f "$s.led"
check_eq "and when no mark was written, with nothing said of the missing mark" "$(line_for gate.sh 4242)" "$(og_said "$s" 4242 2>&1)"
echo 4242 > "$s.led"
check_eq "and when no process is named to the reader" "$(line_for gate.sh 4242)" "$(og_said "$s" "" 2>&1)"
{ echo "gate.sh: /tmp/x/out: Is a directory"; line_for gate.sh 4242; echo; echo "gate.sh: fork: Resource temporarily unavailable"; } > "$s"
check_eq "every other line bash said is passed on, in order" "gate.sh: /tmp/x/out: Is a directory
gate.sh: fork: Resource temporarily unavailable" "$(og_said "$s" 4242 2>&1 | grep .)"
printf 'gate.sh: child setpgid (4242 to 4242): Operation not permitted, and more' > "$s"
check_eq "a line that only begins like bash's is passed on" "gate.sh: child setpgid (4242 to 4242): Operation not permitted, and more" "$(og_said "$s" 4242 2>&1)"
: > "$s"
check_eq "an empty file says nothing" "" "$(og_said "$s" 4242 2>&1)"
check_eq "nor does a missing one" "" "$(og_said "$WORK/none" 4242 2>&1)"

starts="${OWN_GROUP_STARTS:-3000}"
case "$starts" in ''|*[!0-9]*) starts=3000 ;; esac
i=0; raced=0; led=0; : > "$WORK/passed-on"
while [ "$i" -lt "$starts" ]; do
  og_start "$WORK/said-many" /dev/null /dev/null /dev/null true || { bad "start $i was made"; break; }
  og_wait "$OG_PID"
  if [ -s "$WORK/said-many" ]; then
    raced=$((raced + 1))
    [ "$(cat "$WORK/said-many.led" 2>/dev/null)" = "$OG_PID" ] && led=$((led + 1))
  fi
  og_said "$WORK/said-many" "$OG_PID" 2>> "$WORK/passed-on"
  i=$((i + 1))
done
check_eq "$starts starts pass on nothing bash said about them" "" "$(cat "$WORK/passed-on")"
check_eq "every start that drew bash's line found its shell leading its own group" "$raced" "$led"
echo "bash's line came on $raced of $starts starts (none passed on; the case above is not measured on a run where it came on none)"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
