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

echo "gh-merge-gates: a pair of braces that makes a merge's words (#5243)"

printf 'import sys\nsys.exit(3 if "--merge" in sys.argv else 0)\n' > "$WORK/judge-refuses-merges.py"
BUILT=(
  'gh pr merge --subject=xge 7 --squash|gh pr {mer,--subject=x}ge 7 --squash'
  'gh pr merge merge 7 --squash|gh pr mer{ge,ge} 7 --squash'
  'gh api -X PUT repos/acme/widget/pulls/7/merge -Hx:ge|gh api -X PUT {repos/acme/widget/pulls/7/mer,-Hx:}ge'
  'npm run merge merge|npm run mer{ge,ge}'
  'git -cx.y=push push origin HEAD:main|git {-cx.y=pu,pu}sh origin HEAD:main'
  'curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge https://api.github.com/repos/acme/widget/pulls/7/merge|curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/mer{ge,ge}'
)
for row in "${BUILT[@]}"; do
  plain="${row%%|*}"; braced="${row#*|}"
  case "$braced" in *merge*|*Merge*|*push*) fail "control: the braced command [$braced] holds a word the gates' text tests look for, so it does not test a pair that makes one" ;; *) pass ;; esac
  for sh in bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    made="$("$sh" -c "echo $braced")"
    if [ "$made" = "$plain" ]; then pass; else fail "#5243 control: $sh makes [$made] of [$braced], not [$plain]"; fi
  done
done
export DESIGN_SCORE_GATE_PY="$WORK/judge-refuses-merges.py"
gmg_gates_listed
for g in $merge_gates; do
  judged=0
  for row in "${BUILT[@]}"; do
    plain="${row%%|*}"; braced="${row#*|}"
    refused "$(gate "$g" "$FEAT" "$plain")" || continue
    judged=$((judged + 1))
    out="$(gate "$g" "$FEAT" "$braced")"
    if refused "$out"; then pass; else fail "#5243 $g refuses [$plain] and did not refuse [$braced], which the shells make into it: $out"; fi
  done
  if [ "$judged" -ge 3 ]; then pass; else fail "#5243 control: $g refused only $judged of the plain merges, so its rows above were asked of few commands or none"; fi
  for c in 'gh pr vi{ew,ew} 7' 'mkdir -p a/{b,c}' 'gh issue list --label {a,b}' 'npm run te{st,st}' \
    'git {status,-s}' 'git pu{ll,ll} origin main' 'git diff main -- src/{a,b}.ts'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "#5243 control: $g refused [$c], whose braces make no merge: $out"; else pass; fi
  done
done

mpr_harness_result
