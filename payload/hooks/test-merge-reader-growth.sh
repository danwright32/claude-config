#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-growth.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
export MT_SIGNIN_LEDGER_DIR="$WORK/ledger"
# shellcheck source=lib/merge-target.sh
. "$HOOK_DIR/lib/merge-target.sh"

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

REPO="$WORK/repo"
mkdir -p "$REPO/.git" "$REPO/scripts" "$WORK/long" "$WORK/userhome"

echo "merge-reader-growth: a script of echo and grep lines naming push costs about four times the work at four times the length (#5708)"

inert_steps_of() {
  local n=0
  {
    while [ "$n" -lt "$1" ]; do
      printf 'echo "then git push origin topic-%0*d"\n' "$((5 + n % 50))" "$n"
      printf 'grep -c push notes-%0*d.txt\n' "$((5 + (n * 7) % 50))" "$n"
      n=$((n + 1))
    done
    printf 'git push origin topic\n'
  } > "$REPO/scripts/inert-$1.sh"
  : > "$WORK/long/inert-$1"
  ( set -T; trap 'printf x >&9' DEBUG; mt_runs_merge "bash scripts/inert-$1.sh" "$REPO" ) 9>> "$WORK/long/inert-$1" || :
  wc -c < "$WORK/long/inert-$1" | tr -d ' '
}
inert_few_pairs=40
inert_many_pairs=$((inert_few_pairs * 4))
inert_few="$(inert_steps_of "$inert_few_pairs")"
inert_many="$(inert_steps_of "$inert_many_pairs")"
if [ "$inert_few" -gt "$((inert_few_pairs * 40))" ]; then pass
else fail "control: reading a script of $inert_few_pairs pairs of echo and grep lines counted $inert_few commands, too few to be the reading, so the trap counted nothing"; fi
if [ "$inert_many" -le "$((inert_few * 5))" ]; then pass
else fail "a script of $inert_many_pairs pairs of echo and grep lines naming push cost $inert_many commands to read where one of $inert_few_pairs pairs cost $inert_few: more than five times the work for four times the lines"; fi
if mt_runs_merge "bash scripts/inert-$inert_many_pairs.sh" "$REPO"; then fail "control: the script of echo and grep lines was read as a merge ($MT_ROUTE_WHY), so the count above is of another answer"; else pass; fi

echo "merge-reader-growth: the lessons merge gate answers a plain run of the push gate's own suite well inside its 45 seconds, in wall clock and in processor time (#5708)"

json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || [ "$2" = 2 ]; }
push_suite="$HOOK_DIR/test-require-tests-before-push.sh"
push_suite_dir="$(cd "$HOOK_DIR/.." && pwd -P)"
push_suite_bound=30
push_suite_cpu_bound=20
cpu_ms() { awk 'NR == 2 { split($1, u, "m"); split($2, y, "m"); sub("s", "", u[2]); sub("s", "", y[2]); printf "%d", (u[1] * 60 + u[2] + y[1] * 60 + y[2]) * 1000 }' "$1"; }
if [ -f "$push_suite" ] && [ "$(grep -c push "$push_suite")" -gt 300 ]; then pass
else fail "control: $push_suite is missing or names push on 300 lines or fewer, so the row below does not time the file it is about"; fi
times > "$WORK/cpu-before"
push_suite_start=$SECONDS
push_suite_out="$(printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "bash $push_suite")" "$(json "$push_suite_dir")" \
  | (cd "$push_suite_dir" && HOME="$WORK/userhome" bash "$HOOK_DIR/lessons-merge-gate.sh" 2>&1))"; push_suite_rc=$?
push_suite_took=$((SECONDS - push_suite_start))
times > "$WORK/cpu-after"
push_suite_cpu=$(( ($(cpu_ms "$WORK/cpu-after") - $(cpu_ms "$WORK/cpu-before")) / 1000 ))
if [ "$push_suite_rc" = 0 ] && ! refused "$push_suite_out" "$push_suite_rc"; then pass
else fail "control: lessons-merge-gate.sh refused a plain run of the push gate's own suite (exit $push_suite_rc): ${push_suite_out:0:300}"; fi
if [ "$push_suite_took" -le "$push_suite_bound" ]; then pass
else fail "lessons-merge-gate.sh took $push_suite_took seconds on bash $push_suite, more than $push_suite_bound of its 45 second limit (load averages: $(sysctl -n vm.loadavg 2>/dev/null))"; fi
if [ "$push_suite_cpu" -gt 0 ]; then pass
else fail "control: the processor time of the gate's run read as $push_suite_cpu seconds, so the row below measures nothing"; fi
if [ "$push_suite_cpu" -le "$push_suite_cpu_bound" ]; then pass
else fail "lessons-merge-gate.sh spent $push_suite_cpu seconds of processor time on bash $push_suite, more than $push_suite_cpu_bound (load averages: $(sysctl -n vm.loadavg 2>/dev/null))"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
