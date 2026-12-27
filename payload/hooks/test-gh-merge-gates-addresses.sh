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

echo "gh-merge-gates: a merge in a file at another spelling of the address, typed and through the guard (#4360)"

gmg_gates_listed
for g in $merge_gates; do
  for c in 'gh api /graphql -F query=@land.graphql' 'gh api https://api.github.com/graphql --input body.json' \
    'gh api GRAPHQL -F query=@land.graphql' 'gh api %67raphql --input body.json' 'gh api GRAPHQL -F query=@gone.graphql' \
    "gh api '{branch}' --input body.json" "gh api '{repo}' -F query=@land.graphql" "gh api '{owner}' --input body.json" \
    'gh api :repo --input body.json' 'gh api :owner -F query=@land.graphql'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], whose merge is in a file or whose file cannot be read: $out"; fi
  done
  for c in "gh api GRAPHQL -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    "gh api graphql/ -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    "gh api --hostname ghe.example.invalid graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'" \
    'gh api -X PUT repos/acme/widget/pulls/7/./merge'; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then pass; else fail "$g did not refuse the typed call [$c], which merges at an address nothing here can place: $out"; fi
  done
  for c in 'gh api /graphql -F query=@look.graphql' 'gh api GRAPHQL --input look.json' 'gh api %67raphql -F query=@look.graphql' \
    "gh api '{repo}' --input look.json" "gh api 'repos/{owner}/{repo}/issues/7/comments' -F body=@land.graphql"; do
    out="$(gate "$g" "$FEAT" "$c")"
    if refused "$out"; then fail "$g refused the typed call [$c], whose file only reads: $out"; else pass; fi
  done
done
out="$(gate block-red-merge.sh "$FEAT" 'gh api GRAPHQL -F query=@land.graphql')"
if holds "$out" "https://api.github.com/GRAPHQL" && holds "$out" "nothing here can place"; then pass; else fail "the typed refusal does not name the address gh would ask and say nothing here can place it: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql -F query=@land.graphql')"
if holds "$out" "land.graphql" && holds "$out" "merges a pull request"; then pass; else fail "the typed refusal does not name the file and say it merges a pull request: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql -F query=@gone.graphql')"
if holds "$out" "gone.graphql" && holds "$out" "could not be read"; then pass; else fail "the typed refusal does not name the file that could not be read: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" 'gh api graphql --input /dev/stdin')"
if holds "$out" "/dev/stdin" && holds "$out" "could not be read"; then pass; else fail "the typed refusal does not name the standard input device as what could not be read: $out"; fi


mpr_harness_result
