#!/usr/bin/env bash
# The real tree, dealt into the parts CI runs as separate jobs (claude-config#2463): every suite
# git tracks is in exactly one part, and every part has work. A suite in no part would run in no
# job and read as a pass (L96, L98). The count it is held to is git's, not the runner's discovery,
# so the two readings are independent. The deal is the runner's HOOK_TESTS_DEAL=auto, which runs no
# suite, so this stays cheap enough for the push gate that runs every suite listing the repository
# (scanners-before-push.sh). How the deal refuses, and the workflow that uses it, are held in
# tests/test-ci-workflow.sh.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
RUNNER="$ROOT/payload/hooks/run-all-tests.sh"
WF="$ROOT/.github/workflows/tests.yml"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

# A copy with no repository has nothing tracked to compare against.
if ! git -C "$ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  echo "SUITE-NOT-RUN $ROOT is not a git checkout, so what it tracks cannot be read"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
fi

# The deal job's own settings, never restated (claude-config#4355): it deals into as many parts as
# keep each under a target of measured seconds, up to a cap.
setting(){ sed 's/[[:space:]]#.*$//' "$WF" | awk -v k="$1" '{ l = $0; sub(/^[[:space:]]+/, "", l) } index(l, k ":") == 1 { v = substr(l, length(k) + 2); gsub(/[[:space:]]/, "", v); print v; exit }'; }
# shellcheck source=../payload/hooks/lib/whole-number.sh
. "$ROOT/payload/hooks/lib/whole-number.sh"
mode="$(setting HOOK_TESTS_DEAL)"; target="$(setting HOOK_TESTS_DEAL_PART_SECONDS)"; cap="$(setting HOOK_TESTS_DEAL_MAX_PARTS)"
if [ "$mode" = auto ] && _t="$(whole_above_zero "$target")" && _c="$(whole_above_zero "$cap")"; then
  target="$_t"; cap="$_c"
  check "#4355 the workflow deals into parts worked out from a target ($target s) up to a cap ($cap)" ok
else
  check "#4355 the workflow deals into parts worked out from a target up to a cap" "HOOK_TESTS_DEAL '$mode', target '$target', cap '$cap'"; target=600; cap=4
fi

tracked="$(git -C "$ROOT" ls-files | grep -E '(^|/)test-[^/]*\.sh$' | grep -v '^payload/hooks/run-all-tests\.sh$' | sort)" # tracked-only: the runner deals what git tracks, so the deal must cover exactly that
# deal_covers <label> <target> <parts wanted, or empty for any>: the real tree dealt with nothing
# measured, so the deal is the same on every machine. Every tracked suite is in exactly one part, the
# parts are 1 to n with no gap, and n is what was wanted.
deal_covers(){
  local label="$1" real_deal rc dealt dupes missing parts_used n want
  real_deal="$(HOOK_TESTS_ROOT="$ROOT" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL=auto HOOK_TESTS_DEAL_PART_SECONDS="$2" HOOK_TESTS_DEAL_MAX_PARTS="$cap" bash "$RUNNER" 2>/dev/null)"; rc=$?
  dealt="$(printf '%s\n' "$real_deal" | awk -F'\t' 'NF >= 2 { print $2 }' | sort)"
  dupes="$(printf '%s\n' "$dealt" | uniq -d | awk 'NR <= 3' | tr '\n' ' ')"
  missing="$(comm -23 <(printf '%s\n' "$tracked") <(printf '%s\n' "$dealt" | sort -u) | awk 'NR <= 3' | tr '\n' ' ')"
  [ "$rc" -eq 0 ] && [ -n "$tracked" ] && [ -z "$missing" ] \
    && check "#2463 $label: every tracked suite ($(printf '%s\n' "$tracked" | grep -c .)) is dealt to some part of the real tree" ok \
    || check "#2463 $label: every tracked suite is dealt to some part of the real tree" "rc=$rc, in no part: ${missing:-none}"
  [ -z "$dupes" ] && [ -n "$dealt" ] \
    && check "#2463 $label: and none is dealt twice" ok \
    || check "#2463 $label: and none is dealt twice" "twice: ${dupes:-nothing dealt}"
  parts_used="$(printf '%s\n' "$real_deal" | awk -F'\t' 'NF >= 2 { print $1 }' | sort -n -u | tr '\n' ' ')"
  n="$(printf '%s\n' "$real_deal" | awk -F'\t' 'NF >= 2 { print $1 }' | sort -n -u | grep -c .)"
  want="$(seq 1 "$n" | tr '\n' ' ')"
  [ "$n" -ge 1 ] && [ "$parts_used" = "$want" ] && { [ -z "$3" ] || [ "$n" -eq "$3" ]; } \
    && check "#2463 $label: each of the $n parts has work, and no other part exists" ok \
    || check "#2463 $label: each part has work, no other part exists, and there are ${3:-some}" "parts: '$parts_used'"
}
# The workflow's own target: with nothing measured every suite costs one second, so a part or two.
deal_covers "at the workflow's target" "$target" ""
# A target of one second asks for a part per suite, so the deal stops at the cap: the most part jobs a
# run can start, each with work and every suite in exactly one of them.
deal_covers "at the cap" 1 "$cap"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
