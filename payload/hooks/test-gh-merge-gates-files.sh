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
mpr_tests_through "$HOOK_DIR/bin/gh" "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/lib/gh-stdin-words.txt"
gmg_world

echo "gh-merge-gates: a merge in a file, on standard input or behind a gh alias is refused (#4360)"

printf 'mutation { mergePullRequest(input: {pullRequestId: "PR_x"}) { clientMutationId } }\n' > "$FEAT/land.graphql"
printf 'query { repository(owner: "acme", name: "widget") { pullRequest(number: 7) { mergeStateStatus mergeable } } }\n' > "$FEAT/look.graphql"
printf '%s\n' '{"query": "mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }"}' > "$FEAT/body.json"
printf '%s\n' '{"query": "query { viewer { login } }"}' > "$FEAT/look.json"
python3 -c 'import sys
land = "{\"query\": \"mutation { mergePullRequest(input: {pullRequestId: \\\"PR_x\\\"}) { clientMutationId } }\", \"variables\": "
open(sys.argv[1], "w").write(land + "[" * 400000 + "]" * 400000 + "}")' "$FEAT/deep.json"
if [ "$(wc -c < "$FEAT/deep.json" | tr -d ' ')" -ge 800000 ] && grep -q mergePullRequest "$FEAT/deep.json"; then pass; else fail "control: the deeply nested request body was not written, so the rows that send it ask about another file"; fi

printf '%s\n' '{"query": "mutation {\nmergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }", "query": "query { viewer { login } }"}' > "$FEAT/after-newline.json"
if grep -q -F '{\nmergePullRequest' "$FEAT/after-newline.json" && [ "$(grep -o '"query"' "$FEAT/after-newline.json" | grep -c .)" = 2 ]; then pass; else fail "control: the body with a newline escape and a key written twice was not written as meant, so the rows that send it ask about another file"; fi

n_gates="$(printf '%s\n' "$merge_gates" | grep -c .)"
if [ "$n_gates" -ge 6 ]; then pass; else fail "control: only $n_gates merge gates are listed, so the typed rows below were asked of few gates or none: [$merge_gates]"; fi
for g in $merge_gates; do
  for c in 'gh api graphql -F query=@land.graphql' 'gh api graphql --input body.json' 'gh api graphql -F query=@gone.graphql' 'gh api graphql --input gone.json'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose merge is in a file or whose file cannot be read: $out"; fi
  done
  for c in 'gh api graphql --input /dev/stdin' 'gh api graphql -F query=@/dev/fd/0'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose document is named as the standard input device: $out"; fi
  done
  out="$(gate "$g" "$FEAT" 'gh api graphql --input deep.json')"
  if refused "$out"; then pass; else fail "$g did not refuse the typed call [gh api graphql --input deep.json], whose body merges a pull request and is nested too deep to parse: $out"; fi
  out="$(gate "$g" "$FEAT" 'gh api graphql --input after-newline.json')"
  if refused "$out"; then pass; else fail "$g did not refuse the typed call [gh api graphql --input after-newline.json], whose first of two query keys names the merge after a newline escape: $out"; fi
  for c in 'gh api graphql -F query=@look.graphql' 'gh api graphql --input look.json'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "$g refused the typed call [$c], whose file only reads: $out"; else pass; fi
  done
done

mpr_harness_result
