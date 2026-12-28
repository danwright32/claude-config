#!/usr/bin/env bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no stand in gh. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$HOOK_DIR/lib/gh-merge-gates-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/gh-merge-gates-harness.sh is missing, so there is no stand in gh and no guard to run a merge through. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/bin/gh" "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/lib/gh-stdin-words.txt" "$HOOK_DIR/lib/merge-selector.py" "$HOOK_DIR/block-red-merge.sh" "$HOOK_DIR/check-work-names-merge.sh" "$HOOK_DIR/pr-review-gate.sh" "$HOOK_DIR/require-changelog-tag.sh" "$HOOK_DIR/require-verification-run.sh" "$HOOK_DIR/work_names_publish_gate.py"
gmg_world
gmg_doc_files

echo "gh-merge-gates: a pair of braces beside a document in a file, and two merges in one command (#5243, #5178)"

printf 'import sys\nsys.exit(3 if "--merge" in sys.argv else 0)\n' > "$WORK/judge-refuses-merges.py"
export DESIGN_SCORE_GATE_PY="$WORK/judge-refuses-merges.py"
gmg_gates_listed
twos5178=0
for g in $merge_gates; do
  out="$(gate "$g" "$FEAT" 'gh api graphql -F query=@land.graphql -Hx:{a,b}')"
  if refused "$out"; then pass; else fail "#5243 $g did not refuse a call holding a pair whose document, in a file, merges: $out"; fi
  out="$(gate "$g" "$FEAT" 'gh api graphql -F query=@look.graphql -Hx:{a,b}')"
  if refused "$out"; then fail "#5243 control: $g refused a call holding a pair whose document only reads: $out"; else pass; fi
  for c in 'git {-cx.y=pu,pu}sh origin HEAD:main' 'git push origin feature:m{ai,xx}n' 'gh pr mer{ge,ge} 7 --squash'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if holds "$out" "more than one pull request"; then fail "#5178 $g counts [$c], one merge, as two: $out"; else pass; fi
  done
  for row in 'gh pr merge 7 --squash; gh pr merge merge 8 --squash|gh pr merge 7 --squash; gh pr mer{ge,ge} 8 --squash' \
    'gh pr merge merge 7 --squash; gh pr merge 8 --squash|gh pr mer{ge,ge} 7 --squash; gh pr merge 8 --squash' \
    'gh pr merge 7 --squash --subject "a,b"; gh pr merge 8 --squash|gh pr merge 7 --squash --subject "{a,b}"; gh pr merge 8 --squash'; do
    plain="${row%%|*}"; braced="${row#*|}"
    holds "$(gate "$g" "$FEAT" "$plain")" "more than one pull request" || continue
    twos5178=$((twos5178 + 1))
    out="$(gate "$g" "$FEAT" "$braced")"
    if holds "$out" "more than one pull request"; then pass; else fail "#5178 $g refuses [$plain] as two merges and not [$braced]: $out"; fi
  done
done
if [ "$twos5178" -ge 9 ]; then pass; else fail "#5178 control: the gates refused only $twos5178 of the plain commands as two merges, so the rows for two merges were asked of few commands or none"; fi
unset DESIGN_SCORE_GATE_PY
if declare -F bp_holds_pair >/dev/null; then
  for c in 'gh pr mer{ge,ge} 7' 'cp notes.txt{,.bak}' '{"tool_name":"Bash","tool_input":{"command":"git {-cx.y=pu,pu}sh origin main"}}' \
    'git pus{h..h} origin main' 'echo {1..3}' '{"tool_name":"Bash","tool_input":{"command":"{g..g}it pus{h..h} origin main"}}'; do
    if bp_holds_pair "$c"; then pass; else fail "#5243 bp_holds_pair finds no pair in [$c]"; fi
  done
  for c in '{"tool_name":"Bash","tool_input":{"command":"ls -la"},"cwd":"/x"}' "awk '{print \$1, \$2}' notes.txt" \
    "python3 -c 'd = {\"a\": 1, \"b\": 2}'" 'echo {1 .. 3}' 'echo ../{x}' 'git stash show stash@{0}' "jq '{a: .x, b: .y}' f.json"; do
    if bp_holds_pair "$c"; then fail "#5243 control: bp_holds_pair finds a pair in [$c], which holds none the shells expand"; else pass; fi
  done
else
  fail "#5243 lib/merge-first-words.sh brings no bp_holds_pair, the one test for a pair of braces that can make a merge's words"
fi

mpr_harness_result
