#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_world
mpr_gates
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/block-red-merge.sh"

echo "merge-push-route: every merge gate the hooks block registers, what stands in front of a push (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  # What stands in front of a push that can reach the default branch: the forms the fifth review
  # found passing every gate are refused, and a command of the harmless set there is not.
  while IFS='|' read -r repo cmd; do
    [ -n "$cmd" ] || continue
    case "$repo" in FB) repo="$FB" ;; RB) repo="$RB" ;; esac
    out="$(gate "$h" "$repo" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<'FRONT'
RB|git reset --hard --pathspec-from-file=/dev/null feature && git push origin main
RB|git branch {-f,main,feature} && git push origin main
FB|git push origin feature:m{ai,xx}n
RB|git branch -u origin/topic && git pull && git push origin main
RB|git worktree add -B main ../wt feature && git push origin main
RB|git symbolic-ref refs/heads/main refs/heads/feature && git push origin main
RB|git -c alias.sync='branch -f main feature' sync && git push origin main
RB|git --attr-source HEAD branch -f main feature && git push origin main
RB|git -c remote.origin.fetch=+refs/heads/topic:refs/heads/main fetch origin && git push origin main
RB|./move.sh; git push origin main
RB|f() { git push origin main; }; git branch -f main feature; f
RB|trap 'git push origin main' EXIT; git branch -f main feature
RB|(sleep 1; git push origin main) & git branch -f main feature
RB|for i in 1; do git push origin main; git branch -f main feature; done
RB|git branch -f main feature && git push origin :
RB|git checkout main && git pull && git push
FRONT
  for c in 'git status && git push origin main' 'git fetch --prune && git push' "cd $OWN && git log --oneline -3 && git push origin HEAD"; do
    out="$(gate "$h" "$OWN" "$c")"
    if refused "$out"; then fail "control: $h refused a push of main behind a command of the harmless set: $c: $out"; else pass; fi
  done
  out="$(gate "$h" "$FB" 'git commit --allow-empty -m x && git push origin feature')"
  if refused "$out"; then fail "control: $h refused a commit in front of a branch pushed to its own name: $out"; else pass; fi
  # A push of main piped into readers of its output is judged by the checkout. Piped into anything
  # else, or with anything run beside it, it is refused.
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    out="$(gate "$h" "$OWN" "$cmd")"
    if refused "$out"; then fail "control: $h refused a push of main piped into readers of its output: [$cmd]: $out"; else pass; fi
  done <<'READERS'
git push origin main | tail -3
git push origin main | tail -n 5
git push origin main 2>&1 | tail -20
git push origin main | head -5
git push origin main | grep -v x
git push origin main | grep -E "a|b"
git push origin main | cat
git push origin main | grep x | tail -2
git push origin main | cut -c1-200
git push origin main | cut -d: -f1
git push origin main 2>&1 | cut -c1-300 | tail -5
git push origin main | wc -l
git push origin main | wc -c
READERS
done <<< "$merge_gates"
# A merge of a pull request behind each word in front, through the gate that reads its checks: the
# stand in pull request is red, so a merge that is read is refused.
out="$(gate block-red-merge.sh "$FEAT" 'gh pr view 7')"
if refused "$out"; then fail "control: block-red-merge.sh refused a command that only reads the pull request: $out"; else pass; fi
while IFS= read -r form; do
  [ -n "$form" ] || continue
  cmd="${form//@X@/gh pr merge 7 --squash}"
  out="$(gate block-red-merge.sh "$FEAT" "$cmd")"
  if refused "$out"; then pass; else fail "block-red-merge.sh let through a merge of a red pull request: [$cmd]: $out"; fi
done <<< "$FRONT_WORDS"

mpr_harness_result
