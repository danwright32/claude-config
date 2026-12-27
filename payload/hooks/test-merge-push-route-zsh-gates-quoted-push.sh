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
mpr_write_quiet_script

echo "merge-push-route: a merging script or a push with a quoted word behind a count whose end cannot be told, through every merge gate (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  for x in './ship.sh "a b"' 'git push origin HEAD:main -o "a b"'; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then bare=refused; else bare=passed; fi
    if [ "$bare" = refused ]; then pass; else fail "control: $h passed [$x] typed bare: $out"; fi
    for form in 'repeat $[ "1 " ] @X@' 'repeat $[ 1 + "2 -2" ] @X@' 'timeout $[ 60 + "2 -2" ] @X@'; do
      cmd="${form//@X@/$x}"
      out="$(gate "$h" "$FEAT" "$cmd")"
      if refused "$out"; then got=refused; else got=passed; fi
      if [ "$got" = "$bare" ]; then pass; else fail "$h $got [$cmd] and $bare the same command typed bare: $out"; fi
    done
  done
  for c in 'repeat $[ "1 " ] echo "a b"' 'repeat $[ 1 ] echo hi'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused an echo behind a count in brackets: [$c]: $out"; else pass; fi
  done
  out="$(gate "$h" "$FEAT" "repeat \$[ 1 + \"0\" ] echo cd $OWN; ./ship.sh")"
  if refused "$out"; then pass; else fail "$h passed a merging script run after an echo of a cd's words behind a count whose end cannot be told: $out"; fi
  out="$(gate "$h" "$OWN" "repeat \$[ 1 + \"0\" ] ./quiet.sh \"a b\"")"
  if refused "$out"; then fail "control: $h refused a script that merges nothing, handed a quoted word behind a count whose end cannot be told: $out"; else pass; fi
done <<< "$merge_gates"

mpr_harness_result
