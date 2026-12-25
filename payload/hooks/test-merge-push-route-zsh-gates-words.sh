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
mpr_zsh_words
mpr_zsh_forms

echo "merge-push-route: what merges nothing behind a word only zsh reads, a cd in a group and a brace, through every merge gate (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  for c in 'noglob ls' 'repeat 3 echo x' 'nocorrect git status' 'noglob git push origin feature' 'noglob gh pr view 7' 'for x (1 2) echo $x' \
    'repeat 3 echo hi' 'repeat $(( 2 )) print x' 'repeat "2" echo hi' 'timeout $(( 60 )) ls' 'repeat 2 ( echo hi )' 'for x (1) ( ls )'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused a command that merges nothing behind a word of zsh's: [$c]: $out"; else pass; fi
  done
  out="$(gate "$h" "$OWN" "repeat 1 ( cd $FEAT; ./ship.sh )")"
  if refused "$out"; then pass; else fail "$h passed a merging script run after a cd in a group behind repeat and its count: $out"; fi
  for c in 'echo { gh pr merge 7 }' 'echo noglob gh pr merge 7' 'git commit -m "repeat 1 gh pr merge 7"' 'echo for x (1) gh pr merge 7' \
    "printf '%s\n' function { gh pr merge 7; }" 'grep { gh pr merge 7 } notes.txt' 'echo { git push origin HEAD:main }' 'echo { ./ship.sh }'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "$h refused a command for a merge named only in its arguments: [$c]: $out"; else pass; fi
  done
  for c in '{ true } always {git push origin HEAD:main }' 'if [[ -z x ]] { true } else {git push origin HEAD:main }'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$h passed a push to the default branch glued to the brace that opens a group: [$c]: $out"; fi
  done
done <<< "$merge_gates"

mpr_harness_result
