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

echo "merge-push-route: a merge, a merging script or a push behind a count whose end cannot be told, through every merge gate (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  for x in 'gh pr merge 7 --squash' './ship.sh' 'git push origin HEAD:main'; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then bare=refused; else bare=passed; fi
    case "$x" in
      gh*) ;;
      *) if [ "$bare" = refused ]; then pass; else fail "control: $h passed [$x] typed bare: $out"; fi ;;
    esac
    for form in 'repeat $[ "1 " ] @X@' 'repeat $[ 1 + "2 -2" ] @X@' 'timeout $[ 60 + "2 -2" ] @X@'; do
      cmd="${form//@X@/$x}"
      out="$(gate "$h" "$FEAT" "$cmd")"
      if refused "$out"; then got=refused; else got=passed; fi
      if [ "$got" = "$bare" ]; then pass; else fail "$h $got [$cmd] and $bare the same command typed bare: $out"; fi
    done
  done
done <<< "$merge_gates"

mpr_harness_result
