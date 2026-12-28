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

echo "merge-reader-growth: the lessons merge gate answers a plain run of a suite as long as the push gate's suites joined (#5708)"

json() { printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'; }
refused() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]] || [ "$2" = 2 ]; }
asked_from="$(cd "$HOOK_DIR/.." && pwd -P)"
gate_says() {
  printf '{"tool_name":"Bash","tool_input":{"command":%s},"cwd":%s}' "$(json "bash $1")" "$(json "$asked_from")" \
    | (cd "$asked_from" && HOME="$WORK/userhome" bash "$HOOK_DIR/lessons-merge-gate.sh" 2>&1)
}
SUITES="$WORK/suites"
mkdir -p "$SUITES/payload/hooks"
long_suite="$SUITES/payload/hooks/test-long-push.sh"
no_line_suite="$SUITES/payload/hooks/test-long-push-no-line.sh"
{
  printf '#!/usr/bin/env bash\n'
  for piece in "$HOOK_DIR/lib/require-tests-suite-harness.sh" "$HOOK_DIR"/test-require-tests-*.sh; do
    [ -f "$piece" ] || continue
    grep -v 'GIT_ALLOW' "$piece"
  done
} > "$no_line_suite"
{ printf '#!/usr/bin/env bash\nexport GIT_ALLOW_PROTOCOL=file\n'; tail -n +2 "$no_line_suite"; } > "$long_suite"
: > "$SUITES/payload/hooks/run-all-tests.sh"
git -C "$SUITES" init -q
git -C "$SUITES" add payload/hooks/run-all-tests.sh payload/hooks/test-long-push.sh payload/hooks/test-long-push-no-line.sh
long_names="$(grep -c push "$long_suite")"
if [ "$long_names" -gt 300 ]; then pass
else fail "control: the suite this builds, from lib/require-tests-suite-harness.sh and every test-require-tests-*.sh beside this file, names push on $long_names lines, 300 or fewer, so the rows below do not read a long suite"; fi
long_start=$SECONDS
long_out="$(gate_says "$long_suite")"; long_rc=$?
if [ "$long_rc" = 0 ] && ! refused "$long_out" "$long_rc"; then pass
else fail "lessons-merge-gate.sh refused a plain run of a suite that names push on $long_names lines (exit $long_rc): ${long_out:0:300}"; fi
echo "  lessons-merge-gate.sh answered in $((SECONDS - long_start)) seconds on $long_names lines naming push (load averages: $(sysctl -n vm.loadavg 2>/dev/null || cat /proc/loadavg 2>/dev/null))"
no_line_out="$(gate_says "$no_line_suite")"; no_line_rc=$?
if refused "$no_line_out" "$no_line_rc"; then pass
else fail "control: lessons-merge-gate.sh let through the same suite without its export GIT_ALLOW_PROTOCOL=file line (exit $no_line_rc), so the answer above is not of a reading of the file: ${no_line_out:0:300}"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
