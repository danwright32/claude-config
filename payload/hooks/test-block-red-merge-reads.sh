#!/usr/bin/env bash

set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/block-red-merge-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/block-red-merge-harness.sh is missing, so there is no fixture repository to judge. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "block-red-merge: the branch holds the base branch's current tip (#766)"

UPTODATE_PR='{"number":7,"baseRefName":"trunk","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7","mergeStateStatus":"CLEAN"}'
AHEAD='{"status":"ahead","ahead_by":2,"behind_by":0,"base_commit":{"sha":"ffffeeee00001111222233334444555566667777"}}'
SAME='{"status":"identical","ahead_by":0,"behind_by":0}'
PINNED="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
GH_COMPARE_LOG=""; export GH_COMPARE_LOG
compare_dir() {  # $1 = the pull request json ; sets dir and a fresh GH_COMPARE_LOG
  dir=$(make_repo without-tool "$1")
  GH_COMPARE_LOG="$dir/compare.log"; : > "$GH_COMPARE_LOG"
}
behind_refusal() { denied "$1" && holds "$1" "does not contain the current tip"; }

compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out"; then pass; else fail "a pull request 3 commits behind its base was merged: $out"; fi
if holds "$out" "3 commits behind trunk"; then pass; else fail "the refusal does not say how far behind, against which base: $out"; fi
if holds "$out" "gh pr update-branch 7 --repo acme/widget"; then pass; else fail "the refusal does not hand over the update command: $out"; fi
if says "$out" "wait for the new checks"; then pass; else fail "the refusal does not say to wait for the new checks: $out"; fi
if holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else fail "the refusal does not name its own override: $out"; fi
if holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash ."; then pass; else fail "#851 the refusal does not hand over the one step update, wait and merge: $out"; fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(MWR_DELETE_BRANCH=1 GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out" && holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops --delete-branch the helper was asked for: $out"; fi
out=$(MWR_DELETE_BRANCH=1 GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --squash --delete-branch --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ." && ! holds "$out" "--delete-branch --delete-branch"; then pass; else fail "#1351 a typed --delete-branch and the helper's word together name the flag once: $out"; fi
out=$(MWR_DELETE_BRANCH= GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$PINNED")
if behind_refusal "$out" && ! holds "$out" "--delete-branch"; then pass; else fail "#1351 the hint names --delete-branch nobody asked for: $out"; fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -s -d --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops a method and delete typed as -s -d: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -sd --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the hint drops a method and delete typed as one cluster, -sd: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 -r --body 'not -m, not --delete-branch' --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --rebase ." && ! holds "$out" "--merge ." && ! holds "$out" "--rebase --delete-branch"; then pass; else fail "#1351 the hint reads -r, and nothing out of the --body: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "echo -d --delete-branch && gh pr merge 7 -m --match-head-commit $HEAD_SHA")
if behind_refusal "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --merge ." && ! holds "$out" "--merge --delete-branch"; then pass; else fail "#1351 the hint takes a flag from a command that is not the merge: $out"; fi
rm -rf "$dir"

compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON='{"status":"behind","ahead_by":0,"behind_by":1}' run_hook "$dir" "$PINNED")
if behind_refusal "$out" && holds "$out" "1 commit behind trunk"; then pass; else
  fail "a pull request one commit behind was not refused in the singular: $out"
fi
rm -rf "$dir"

compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "an up to date green pinned pull request was refused: $out"; else pass; fi
if grep -qF "repos/acme/widget/compare/trunk...$HEAD_SHA" "$GH_COMPARE_LOG"; then pass; else
  fail "the comparison was not asked about this repository's base and the judged head: $(cat "$GH_COMPARE_LOG")"
fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$SAME" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "a head identical to its base tip was refused: $out"; else pass; fi
rm -rf "$dir"

compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "a comparison gh could not make was not refused as unreadable: $out"
fi
if holds "$out" "commits behind"; then fail "an unreadable base was reported as a measured distance: $out"; else pass; fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON='{}' run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read"; then pass; else
  fail "a comparison answer with no status was read as up to date: $out"
fi
rm -rf "$dir"
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"baseRefName":"trunk",//')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "base branch"; then pass; else
  fail "a pull request whose base gh did not name was merged: $out"
fi
rm -rf "$dir"

compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's#"url":"https://github.com/acme/widget/pull/7",##')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could name the repository"; then pass; else
  fail "a pull request in a repository nothing could name was merged: $out"
fi
if [ -s "$GH_COMPARE_LOG" ]; then fail "the comparison was asked without a repository to name"; else pass; fi
rm -rf "$dir"

compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"CLEAN"/"BEHIND"/')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if behind_refusal "$out"; then pass; else fail "GitHub reporting the branch BEHIND was ignored: $out"; fi
rm -rf "$dir"
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"CLEAN"/"UNKNOWN"/')"
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "an UNKNOWN merge state refused a branch the comparison read as up to date: $out"; else pass; fi
rm -rf "$dir"

compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $PINNED")
if denied "$out"; then fail "the up to date rule's own override did not let a behind merge through: $out"; else pass; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 gh pr merge 7 --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the up to date override also skipped the commit pin: $out"
fi
rm -rf "$dir"
compare_dir "$(printf '%s' "$UPTODATE_PR" | sed 's/"SUCCESS"/"FAILURE"/')"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $PINNED")
if denied "$out" && holds "$out" "is not green"; then pass; else
  fail "the up to date override let a red pull request through: $out"
fi
rm -rf "$dir"
compare_dir "$UPTODATE_PR"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")
if behind_refusal "$out"; then pass; else fail "the pin's override let a behind branch through: $out"; fi
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "SKIP_MERGE_TOOL=1 $PINNED")
if behind_refusal "$out"; then pass; else fail "the merge tool override let a behind branch through: $out"; fi
rm -rf "$dir"

compare_dir "$NONE_CLEAN"
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then fail "a repo with no checks was refused for being behind: $out"; else pass; fi
if [ -s "$GH_COMPARE_LOG" ]; then fail "a repo with no checks was asked the up to date question"; else pass; fi
rm -rf "$dir"

two_repos_766() {
  dir=$(make_two_repos)
  FIXTURE="$dir"; GH_CALL_LOG="$dir/gh-calls.log"; GH_COMPARE_LOG="$dir/compare.log"
  export FIXTURE GH_CALL_LOG; : > "$GH_CALL_LOG"; : > "$GH_COMPARE_LOG"
  printf '{"number":7,"baseRefName":"develop","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"url":"https://github.com/other/repo/pull/7","headRefOid":"%s"}' "$HEAD_SHA" > "$dir/prs/other_repo"
}
two_repos_766
out=$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "gh pr merge 7 --repo other/repo $PINNED")
if behind_refusal "$out" && holds "$out" "gh pr update-branch 7 --repo other/repo" && holds "$out" "behind develop"; then pass; else
  fail "a behind merge named by --repo was not refused about that repository: $out"
fi
if grep -qF "repos/other/repo/compare/develop...$HEAD_SHA" "$GH_COMPARE_LOG"; then pass; else
  fail "the comparison was not asked of the repository the merge names: $(cat "$GH_COMPARE_LOG")"
fi
out=$(GH_COMPARE_JSON="$AHEAD" run_hook "$dir" "gh pr merge 7 --repo other/repo $PINNED")
if denied "$out"; then fail "an up to date merge named by --repo was refused: $out"; else pass; fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG
GH_COMPARE_LOG=""

echo "block-red-merge: every merge in a command is judged, not only the first (#1062)"

dir=$(make_repo without-tool "$GREEN")
dir2=$(make_repo without-tool "$GREEN")
cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
  *"/compare/"*) printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}' ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"pr view 8"*) printf '%s\n' '$RED' ;;
  *"pr view"*) printf '%s\n' '$GREEN' ;;
esac
EOF
chmod +x "$dir/bin/gh"
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "control: the first merge alone, green and pinned, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA; cd $dir2/repo && gh pr merge 8 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a second merge, of a red pull request in another checkout, was let through on the first one's green: $out"
fi
if says "$out" "more than one pull request"; then pass; else
  fail "the refusal does not say the command merges more than one pull request: $out"
fi
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA && gh pr merge 8 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a second merge of another pull request in the same checkout was let through: $out"
fi
rm -rf "$dir" "$dir2"

echo "block-red-merge: a merge behind a cd nothing can read is not the session's pull request (#5151)"

UNREAD_CD='behind a cd that cannot be read before the command runs'
dir=$(make_repo without-tool "$NONE_CLEAN")
out=$(run_hook "$dir" 'gh pr merge --squash')
if denied "$out"; then fail "#5151 control: a merge of a pull request with no checks, in a repository with no CI, was refused: $out"; else pass; fi
out=$(run_hook "$dir" 'cd "$X" && gh pr merge --squash')
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a variable went through on the session's pull request, which has no checks and so asks for no pin: $out"
fi
out=$(run_hook "$dir" "cd $dir/no-such-folder && gh pr merge 7 --squash")
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a folder that is not there went through on the session's pull request: $out"
fi
out=$(run_hook "$dir" 'cd "$X" && ALLOW_RED_MERGE=1 gh pr merge --squash')
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 the override let through a merge behind a cd to a variable: $out"
fi
rm -rf "$dir"
dir=$(make_repo without-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "#5151 control: a green, pinned merge behind no cd was refused: $out"; else pass; fi
out=$(run_hook "$dir" "cd \"\$X\" && gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out" && says "$out" "$UNREAD_CD"; then pass; else
  fail "#5151 a merge behind a cd to a variable went through pinned to the head of the session's pull request: $out"
fi
out=$(run_hook "$dir" 'cd "$X" && gh pr merge 7 --squash')
if denied "$out" && says "$out" "$UNREAD_CD" && ! says "$out" "is green"; then pass; else
  fail "#5151 a merge behind a cd to a variable was answered with the session's pull request's checks: $out"
fi
out=$(run_hook "$dir" "cd $dir/repo && gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then fail "#5151 control: a green, pinned merge behind a cd that can be read was refused: $out"; else pass; fi
rm -rf "$dir"

echo "block-red-merge: a fast check reporting first is not the head's CI (#1087)"

RUNS_CI_PENDING='{"total_count":2,"workflow_runs":[{"name":"CI","status":"pending","conclusion":null},{"name":"Merge-gap guard","status":"completed","conclusion":"success"}]}'
RUNS_DONE='{"total_count":2,"workflow_runs":[{"name":"CI","status":"completed","conclusion":"success"},{"name":"Merge-gap guard","status":"completed","conclusion":"success"}]}'
FAST_ONLY='{"number":7,"baseRefName":"main","url":"https://github.com/acme/widget/pull/7","statusCheckRollup":[{"__typename":"CheckRun","name":"merge-gap","workflowName":"Merge-gap guard","conclusion":"SUCCESS","startedAt":"2026-10-12T22:24:49Z"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"}'
PINNED="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
dir=$(make_repo without-tool "$FAST_ONLY")
GH_RUNS_LOG="$dir/runs.log"; export GH_RUNS_LOG
out=$(GH_RUNS_JSON="$RUNS_CI_PENDING" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "a head whose CI run had not registered its checks was allowed on one fast green check: $out"; fi
if holds "$out" "CI (pending)"; then pass; else fail "the refusal does not name the run still to report: $out"; fi
if holds "$out" "merge-when-ready.sh 7"; then pass; else fail "the refusal does not hand over the helper that waits for it: $out"; fi
out=$(MWR_DELETE_BRANCH=1 GH_RUNS_JSON="$RUNS_CI_PENDING" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch ."; then pass; else fail "#1351 the pending runs hint drops --delete-branch the helper was asked for: $out"; fi
if grep -qF "repos/acme/widget/actions/runs?head_sha=$HEAD_SHA" "$GH_RUNS_LOG"; then pass; else
  fail "the runs were not read for the judged head in this repository: $(cat "$GH_RUNS_LOG")"
fi
out=$(GH_RUNS_JSON="$RUNS_DONE" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "control: every run finished and every check green was refused: $out"; else pass; fi
out=$(GH_RUNS_JSON='{"message":"Not Found"}' run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not read which workflow runs"; then pass; else
  fail "an unreadable runs answer was read as nothing still to come: $out"
fi
rm -rf "$dir"
unset GH_RUNS_LOG

echo "block-red-merge: the gate's own reads are asked again on a dropped connection (#1081)"

BRM_SLEEP_LOG="$(mktemp)"; export BRM_SLEEP_LOG
RESET='Get "https://api.github.com/repos/acme/widget/compare/main...x": read tcp 10.0.0.2:51234->140.82.112.6:443: read: connection reset by peer'

dir=$(make_repo without-tool "$GREEN")
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a pull request read that failed once with a TLS timeout refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the pull request read was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "TLS handshake timeout"; then pass; else fail "#1081 a pull request read that never answered did not refuse naming the error: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1081 a read that kept failing was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1081 a pull request GitHub says is not there was allowed: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a real answer (not found) was asked again ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a compare that was reset once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
out=$(GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out" && says "$out" "could not read"; then pass; else fail "#1081 a compare that kept failing with a server error was not refused: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1081 a compare that kept failing was not tried three times ($(sleeps) waits)"; fi

: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1081 a runs read that failed once with a 502 refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1081 the runs read was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Resource not accessible by integration (HTTP 403)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "HTTP 403"; then pass; else fail "#1081 a runs read GitHub refused was not refused naming GitHub's answer: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a refusal (403) was asked again ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BRM_READ_BUDGET_SECONDS=0 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1081 with no retry budget left a failed compare was allowed: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1081 a retry was made past the budget ($(sleeps) waits)"; fi
rm -f "$f"

: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BASH_ENV="$(clock_at 99)" BRM_READ_BUDGET_SECONDS=100 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#3220 a retry was made with 99 of the budget's 100 seconds spent ($(sleeps) waits): $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(BRM_READ_BUDGET_SECONDS=100 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#3220 with the budget unspent a compare reset once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#3220 with the budget unspent the compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; BASH_ENV="$(clock_at 11)" GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#3220 the gate's default budget made a retry after 11 seconds spent ($(sleeps) waits): $out"; fi
rm -f "$f"

echo "block-red-merge: a refused sign in is asked again, and said as one (claude-config#1615)"
SIGNIN='HTTP 401: Requires authentication (https://api.github.com/graphql)'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SIGNIN")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a pull request read refused once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the refused sign in was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SIGNIN" "$SIGNIN" "$SIGNIN" "$SIGNIN" "$SIGNIN")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times reading the pull request #7"; then pass; else fail "#1615 a pull request read refused every time was not refused as a refused sign in: $out"; fi
if holds "$out" "gh pr view failed"; then fail "#1615 a refused sign in was said as gh failing: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a compare refused once refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the refused compare was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times"; then pass; else fail "#1615 a compare refused every time was not refused as a refused sign in: $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)" "gh: Requires authentication (HTTP 401)")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "GitHub refused the sign in 3 times"; then pass; else fail "#1615 a runs read refused every time was not refused as a refused sign in: $out"; fi
rm -f "$f"

echo "block-red-merge: a network to GitHub that failed every try is refused as that (claude-config#1728)"
DIAL='Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL" "$DIAL" "$DIAL")
out=$(GH_VIEW_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading the pull request #7"; then pass; else fail "#1728 a pull request read whose network failed every try was not refused as the connection: $out"; fi
if holds "$out" "gh pr view failed"; then fail "#1728 a failed connection was said as gh failing to read the pull request: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET" "$RESET" "$RESET")
out=$(GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "lost the connection to GitHub 3 times reading whether PR #7 contains the current tip of its base branch"; then pass; else fail "#1728 a compare whose connection was lost every try was not refused as the connection lost: $out"; fi
if holds "$out" "comparison of the two did not answer"; then fail "#1728 a lost connection was said as GitHub's comparison not answering: $out"; else pass; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL")
out=$(GH_RUNS_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading which workflow runs GitHub has"; then pass; else fail "#1728 a runs read whose network failed every try was not refused as the connection: $out"; fi
rm -f "$f"

echo "block-red-merge: asked by merge-when-ready.sh, it takes the helper's read budget (claude-config#1615)"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out" && [ "$(sleeps)" = 0 ]; then pass; else fail "#1615 a retry past the gate's own budget was made ($(sleeps) waits): $out"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$RESET")
out=$(unset BRM_READ_BUDGET_SECONDS; MT_GATE_READ_BUDGET_SECONDS=3600 BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAILS="$f" run_hook "$dir" "$PINNED")
if denied "$out"; then fail "#1615 a retry inside the helper's budget was not made: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1615 the retry inside the helper's budget was not waited for once ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
out=$(unset BRM_READ_BUDGET_SECONDS; MT_GATE_READ_BUDGET_SECONDS=3600 BRM_READ_RETRY_SECONDS=20 GH_COMPARE_FAIL=1 run_hook "$dir" "$PINNED")
if denied "$out"; then pass; else fail "#1615 a compare that never answered was allowed inside the helper's budget: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a red merge in every command position is refused (#1040)"
dir=$(make_repo without-tool "$RED")
for c in "if true; then gh pr merge 7 --squash; fi" "{ gh pr merge 7 --squash; }" "rtk gh pr merge 7 --squash" \
         "while false; do gh pr merge 7 --squash; done" "( GH_TOKEN=x gh pr merge 7 --squash )"; do
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1040 a red merge written as [$c] was not refused as red: $out"; fi
done
rm -rf "$dir"

echo "block-red-merge: a --repo merge's reads of that repository are asked again too (#1096)"

SLOW='Get "https://api.github.com/repos/other/repo/contents/tools/wait_for_checks.py": net/http: TLS handshake timeout'
two_repos SUCCESS
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SLOW")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "#1096 a merge tool probe that timed out once refused a green merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1096 the merge tool probe was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "TLS handshake timeout"; then pass
else fail "#1096 a merge tool probe that never answered did not refuse naming what gh said: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1096 a probe that kept failing was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Resource not accessible by integration (HTTP 403)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "HTTP 403"; then pass; else fail "#1096 a probe GitHub refused was not refused naming GitHub's answer: $out"; fi
if [ "$(sleeps)" = 0 ]; then pass; else fail "#1096 a refusal (403) of the probe was asked again ($(sleeps) waits)"; fi
rm -f "$f"
NOAUTH='gh: Requires authentication (HTTP 401)'
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$NOAUTH" "$NOAUTH" "$NOAUTH" "$NOAUTH" "$NOAUTH")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "GitHub refused the sign in 3 times"; then pass
else fail "#1615 a merge tool probe whose sign in was refused every time did not refuse as a refused sign in: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1615 the refused probe was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL" "$DIAL" "$DIAL")
out=$(GH_API_FAILS="$f" run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "could not connect to GitHub 3 times"; then pass
else fail "#1728 a merge tool probe whose network failed every time did not refuse as the connection: $out"; fi
if holds "$out" "GitHub did not answer that question"; then fail "#1728 a failed connection was said as GitHub not answering: $out"; else pass; fi
rm -f "$f"
rm -rf "$dir"
two_repos none
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out"; then fail "#1096 a workflows probe that failed once with a 502 refused the merge: $out"; else pass; fi
if [ "$(sleeps)" = 1 ]; then pass; else fail "#1096 the workflows probe was not asked again after one wait ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "gh: Server Error (HTTP 502)" "gh: Server Error (HTTP 502)" "gh: Server Error (HTTP 502)")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out" && says "$out" "did not answer whether other/repo has any workflows" && holds "$out" "HTTP 502"; then pass
else fail "#1096 a workflows probe that never answered did not refuse naming what gh said: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#1096 the workflows probe was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$DIAL" "$DIAL" "$DIAL")
out=$(GH_API_FAILS="$f" run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "could not connect to GitHub 3 times reading whether other/repo has any workflows"; then pass
else fail "#1728 a workflows probe whose network failed every time did not refuse as the connection: $out"; fi
rm -f "$f"
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG
rm -f "$BRM_SLEEP_LOG"; unset BRM_SLEEP_LOG

echo "block-red-merge: a merge through the GitHub API is judged as gh pr merge is (claude-config#1181)"

REST="gh api -X PUT repos/other/repo/pulls/7/merge -f merge_method=squash"
NODE_OTHER='{"data":{"node":{"__typename":"PullRequest","number":7,"repository":{"nameWithOwner":"other/repo"}}}}'

two_repos SUCCESS
out=$(run_hook "$dir" "$REST -f sha=$HEAD_SHA")
if denied "$out"; then fail "#1181 a green REST merge pinned to its head was refused: $out"; else pass; fi
if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1181 a REST merge did not make the gate read the pull request its endpoint names: $(cat "$GH_CALL_LOG")"; fi
rm -rf "$dir"

two_repos FAILURE
out=$(run_hook "$dir" "$REST -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else fail "#1181 a red REST merge was not refused as red: $out"; fi
out=$(run_hook "$dir" "gh api --method=put /repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red REST merge spelled --method=put with a leading slash was not refused: $out"; fi
out=$(run_hook "$dir" "rtk gh api -XPUT repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red REST merge behind rtk was not refused: $out"; fi
rm -rf "$dir"

two_repos SUCCESS
out=$(run_hook "$dir" "$REST")
if denied "$out" && holds "$out" "-f sha=$HEAD_SHA"; then pass; else fail "#1181 an unpinned REST merge was not told to add -f sha=: $out"; fi
out=$(run_hook "$dir" "$REST -f sha=0000000000000000000000000000000000000000")
if denied "$out" && holds "$out" "pins 0000000000000000000000000000000000000000"; then pass; else fail "#1181 a REST merge pinned to another commit was not refused: $out"; fi
rm -rf "$dir"

two_repos SUCCESS
out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT mergePullRequest ", expectedHeadOid: \"$HEAD_SHA\"")")
if denied "$out"; then fail "#1181 a green GraphQL merge pinned to its head was refused: $out"; else pass; fi
if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1181 a GraphQL merge did not make the gate read the pull request its node is: $(cat "$GH_CALL_LOG")"; fi
out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT mergePullRequest "")")
if denied "$out" && holds "$out" "expectedHeadOid" && holds "$out" "$HEAD_SHA"; then pass; else fail "#1181 an unpinned GraphQL merge was not told to add expectedHeadOid: $out"; fi
rm -rf "$dir"
two_repos FAILURE
for field in mergePullRequest enablePullRequestAutoMerge enqueuePullRequest; do
  out=$(GH_NODE_JSON="$NODE_OTHER" run_hook "$dir" "$(GQL_MUT "$field" ", expectedHeadOid: \"$HEAD_SHA\"")")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red pull request merged by $field was not refused as red: $out"; fi
done
rm -rf "$dir"

two_repos SUCCESS
out=$(GH_NODE_FAIL="gh: Could not resolve to a node with the global id of 'PR_x'" run_hook "$dir" "$(GQL_MUT mergePullRequest "")")
if denied "$out" && holds "$out" "GitHub could not say which pull request that is"; then pass; else fail "#1181 a GraphQL merge whose node cannot be resolved was not refused by name: $out"; fi
if asked_about "pr view"; then fail "#1181 a node that could not be resolved was judged as some pull request anyway: $(cat "$GH_CALL_LOG")"; else pass; fi
out=$(run_hook "$dir" "gh api graphql -F query=@merge.graphql")
if denied "$out" && holds "$out" "@merge.graphql"; then pass; else fail "#1181 a GraphQL document read from a file was not refused: $out"; fi
rm -rf "$dir"

two_repos FAILURE
: > "$GH_CALL_LOG"
for c in "gh api repos/other/repo/pulls/7/merge" "gh api -X GET repos/other/repo/pulls/7/merge" \
         "gh api -X PUT repos/other/repo/pulls/7 -f title=merge" \
         "gh api graphql -f query='query { repository(owner: \"other\", name: \"repo\") { pullRequest(number: 7) { mergeable } } }'"; do
  out=$(run_hook "$dir" "$c")
  if [ -z "$out" ]; then pass; else fail "#1181 a gh api call that merges nothing was not let through untouched [$c]: $out"; fi
done
if [ -s "$GH_CALL_LOG" ]; then fail "#1181 a gh api call that merges nothing made the gate ask GitHub: $(cat "$GH_CALL_LOG")"; else pass; fi
rm -rf "$dir"

two_repos FAILURE
for c in "env GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN" "env -u GH_HOST GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN" \
         "sudo -u dan -E gh pr merge 7 --repo other/repo $PIN" \
         "sudo env GH_TOKEN=x rtk gh api -X PUT repos/other/repo/pulls/7/merge -f sha=$HEAD_SHA"; do
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1181 a red merge behind a runner was not refused as red [$c]: $out"; fi
done
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "env GH_TOKEN=x gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "#1181 a green merge behind env, pinned to its head, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "sudo gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else fail "#1181 an unpinned merge behind sudo was not told to pin: $out"; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f sha=$HEAD_SHA")
if denied "$out" && holds "$out" "not through the GitHub API"; then pass; else fail "#1181 an API merge in a repo with its own merge tool was not refused for the tool: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a repository flag in front of the subcommand (claude-config#1186)"

two_repos FAILURE
for c in "gh -R other/repo pr merge 7 $PIN" "gh --repo=other/repo pr merge 7 $PIN" "rtk gh -Rother/repo pr merge 7 $PIN" \
         "gh pr -R other/repo merge 7 $PIN" "gh -R other/repo api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f sha=$HEAD_SHA"; do
  : > "$GH_CALL_LOG"
  out=$(run_hook "$dir" "$c")
  if denied "$out" && holds "$out" "is not green"; then pass; else fail "#1186 a red merge with the repository flag in front was not refused as red [$c]: $out"; fi
  if asked_about "pr view 7 --repo other/repo"; then pass; else fail "#1186 the gate did not read the pull request in the repository the flag names [$c]: $(cat "$GH_CALL_LOG")"; fi
done
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "gh -R other/repo pr merge 7 $PIN")
if denied "$out"; then fail "#1186 a green merge with the repository flag in front, pinned to its head, was refused: $out"; else pass; fi
out=$(run_hook "$dir" "gh -R other/repo pr merge 7 --squash")
if denied "$out" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else fail "#1186 an unpinned merge with the repository flag in front was not told to pin: $out"; fi
rm -rf "$dir"

two_repos SUCCESS
: > "$GH_CALL_LOG"
out=$(run_hook "$dir" "gh -R nonsense pr merge 7 $PIN")
if denied "$out" && holds "$out" 'as \"nonsense\"' && holds "$out" 'owner/name'; then pass; else fail "#1186 a merge naming the repository nonsense was not refused by name: $out"; fi
if asked_about "pr view"; then fail "#1186 a merge naming an unreadable repository was judged as some pull request anyway: $(cat "$GH_CALL_LOG")"; else pass; fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG

echo "block-red-merge: a verdict read that yields nothing refuses, never passes as green (#4604)"
ONE_FAILED_TEST=$(rollup_of "$(run_json tests test COMPLETED FAILURE "$T1")")
dir=$(make_repo without-tool "$ONE_FAILED_TEST")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else fail "#4604 control: one failed check was not refused as red: $out"; fi

stale="$(mktemp -d)"
cp "$HOOK" "$stale/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$stale/lib"
python3 - "$stale/lib/merge-read.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
assert s.count("mt_check_verdicts() {") == 1
open(p, "w").write(s.replace("mt_check_verdicts() {", "mt_check_verdicts_not_yet_written() {"))
PY
out="$(printf '{"tool_input":{"command":"gh pr merge 7 --squash --match-head-commit %s"},"cwd":"%s"}' "$HEAD_SHA" "$dir/repo" \
  | (cd "$dir/repo" && PATH="$dir/bin:$PATH" bash "$stale/block-red-merge.sh" 2>&1))"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "mt_check_verdicts"; then pass; else
  fail "#4604 the gate beside a lib/merge-read.sh without mt_check_verdicts did not refuse naming it (exit $rc): $out"; fi
rm -rf "$stale"

jqfail="$dir/jq-fails-verdicts"; mkdir -p "$jqfail"
printf '#!/usr/bin/env bash\ncase "$*" in *"def dated"*) echo "jq: error: simulated" >&2; exit 5 ;; esac\nexec %s "$@"\n' "$(command -v jq)" > "$jqfail/jq"
chmod +x "$jqfail/jq"
out="$(printf '{"tool_input":{"command":"gh pr merge 7 --squash --match-head-commit %s"},"cwd":"%s"}' "$HEAD_SHA" "$dir/repo" \
  | (cd "$dir/repo" && PATH="$jqfail:$dir/bin:$PATH" bash "$HOOK" 2>/dev/null))"
if denied "$out" && says "$out" "could not read"; then pass; else
  fail "#4604 the gate did not refuse when its verdict read failed: $out"; fi
rm -rf "$dir"

echo "block-red-merge: a branch under merge-line/ is never merged (#4770)"

dir=$(make_repo without-tool "$(with_branch "$GREEN" merge-line/7-on-6)")
view_log="$dir/view-log"
out="$(GH_VIEW_LOG="$view_log" run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"
if denied "$out"; then pass; else
  fail "#4770 a green, pinned pull request whose branch is under merge-line/ was allowed: $out"; fi
if holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4770 the refusal does not name the branch and say why: $out"; fi
if grep -q -- '--json [^ ]*headRefName' "$view_log" 2>/dev/null; then pass; else
  fail "#4770 the gate's read of the pull request does not ask for its branch: $(cat "$view_log" 2>/dev/null)"; fi
if [ "$(grep -c . "$view_log" 2>/dev/null)" = 1 ]; then pass; else
  fail "#4770 the branch cost a read of its own: $(cat "$view_log" 2>/dev/null)"; fi
rm -rf "$dir"

for branch in feat/x feat/merge-line/x merge-lines/x; do
  dir=$(make_repo without-tool "$(with_branch "$GREEN" "$branch")")
  out="$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"
  if denied "$out"; then
    fail "#4770 a green, pinned pull request from $branch was blocked: $out"
  else pass; fi
  rm -rf "$dir"
done

brm_result
