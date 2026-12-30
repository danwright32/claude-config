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

echo "block-red-merge: the merge-line/ refusal holds under ALLOW_RED_MERGE=1 (#4839)"

OVER="ALLOW_RED_MERGE=1 gh pr merge 7 --squash"
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4839 under the override a pull request whose branch is under merge-line/ was not refused, naming it: $out"; fi
if holds "$out" "ALLOW_RED_MERGE"; then
  fail "#4839 the refusal under the override offers an override, and that rule has none: $out"
else pass; fi
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -f merge_method=squash")"
if denied "$out" && holds "$out" "merge-line/7-on-6"; then pass; else
  fail "#4839 under the override a merge through the GitHub API of a merge-line/ branch was not refused: $out"; fi
rm -rf "$dir"

OVER_PINNED="$OVER --match-head-commit $HEAD_SHA"
for branch in feat/x feat/merge-line/x merge-lines/x; do
  dir=$(make_repo without-tool "$(with_branch "$RED" "$branch")")
  out="$(run_hook "$dir" "$OVER_PINNED")"
  if denied "$out"; then
    fail "#4839 the override no longer lets a red pull request from $branch through: $out"
  else pass; fi
  rm -rf "$dir"
done
dir=$(make_repo with-ci "$(with_branch "$NONE_CONFLICTING" feat/x | jq -c --arg sha "$HEAD_SHA" '. + {headRefOid: $sha}')")
if denied "$(run_hook "$dir" "$OVER_PINNED")"; then
  fail "#4839 the override no longer lets a pull request with no checks through"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 under the override, in a repository with its own merge tool, a plain merge was not refused by the tool's rule: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6" && says "$out" "never merged"; then pass; else
  fail "#4839 under the override, in a repository with its own merge tool, a merge-line/ branch was not refused for being one: $out"; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 5 --squash && gh pr merge 7 --squash")"
if denied "$out" && says "$out" "more than one pull request"; then pass; else
  fail "#4839 under the override a command merging two pull requests was not refused: $out"; fi
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh api graphql -F query=@merge.graphql")"
if denied "$out" && holds "$out" "@merge.graphql"; then pass; else
  fail "#4839 under the override a merge through the GitHub API that nothing can name was not refused: $out"; fi
mkdir -p "$dir/other/.git"
out="$(run_hook_above "$dir" "$OVER")"
if denied "$out" && holds "$out" "$dir/repo" && holds "$out" "$dir/other"; then pass; else
  fail "#4839 under the override a merge run above two checkouts was not refused, naming both: $out"; fi
rm -rf "$dir"

unchecked() {
  holds "$1" '"systemMessage"' && holds "$1" "merge-line/" && says "$1" "could not be checked" \
    && says "$1" "up to date rule" && says "$1" "commit pin" && ! denied "$1"
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
BRM_SLEEP_LOG="$(mktemp)"; export BRM_SLEEP_LOG
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" BRM_OVERRIDE_READ_SECONDS=3600 run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out"; then pass; else
  fail "#4839 under the override a pull request GitHub would not answer about was not let through with a notice that its branch could not be checked (rc=$rc): $out"; fi
if holds "$out" "TLS handshake timeout"; then pass; else
  fail "#4839 the notice does not say what GitHub answered: $out"; fi
if [ "$(sleeps)" = 2 ]; then pass; else fail "#4839 under the override the read of the branch was not tried three times in all ($(sleeps) waits)"; fi
rm -f "$f"
: > "$BRM_SLEEP_LOG"
f=$(fails_file "$TLS")
out="$(GH_VIEW_FAILS="$f" BRM_OVERRIDE_READ_SECONDS=3600 run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "merge-line/7-on-6"; then pass; else
  fail "#4839 under the override a read that failed once and then answered did not refuse the merge-line/ branch: $out"; fi
rm -f "$f" "$BRM_SLEEP_LOG"; unset BRM_SLEEP_LOG; rm -rf "$dir"
dir=$(make_repo without-tool "$RED")
out="$(run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out" && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && says "$out" "named no branch"; then pass; else
  fail "#4839 under the override a pull request whose view names no branch was not let through with a notice that its branch could not be checked (rc=$rc): $out"; fi
rm -rf "$dir"

GH_HOLD_SECONDS="${SUITE_HANG_SECONDS:-300}"
case "$GH_HOLD_SECONDS" in ''|*[!0-9]*) GH_HOLD_SECONDS=300 ;; esac
hang_gh() {
  cat > "$1/bin/gh" <<EOF
#!/usr/bin/env bash
sleep $GH_HOLD_SECONDS &
printf '%s\n' "\$\$" "\$!" >> "$1/gh-held.pids"
wait
: > "$1/gh-ended"
EOF
  chmod +x "$1/bin/gh"
}
held_left() {
  local p left=""
  for p in $(cat "$1/gh-held.pids" 2>/dev/null); do
    if kill -0 "$p" 2>/dev/null; then left="$left $p"; kill -9 "$p" 2>/dev/null; fi
  done
  printf '%s' "$left"
}
BRM_SPENT="gh was not asked: the 2 seconds block-red-merge.sh gives its reads under ALLOW_RED_MERGE=1 were spent"
spent_unasked() {
  [ ! -s "$1/gh-held.pids" ] && holds "$2" "$BRM_SPENT"
}
judge_never_answers() {
  local dir="$1" out="$2" rc="$3" left
  if spent_unasked "$dir" "$out"; then
    echo "SUITE-PART-UNMEASURED #4839 the hook waiting on a gh that never answers and asking it once only, because under load the 2 seconds the override gives its reads were spent before gh was asked, which the hook said (#5465)"
    if [ "$rc" -eq 0 ] && unchecked "$out"; then pass; else
      fail "#4839 under the override, with the time for its reads spent before gh was asked, the merge was not let through with a notice saying so (rc=$rc): $out"; fi
  else
    if [ "$rc" -eq 0 ] && [ ! -e "$dir/gh-ended" ] && [ -s "$dir/gh-held.pids" ]; then pass; else
      fail "#4839 under the override the hook waited on a gh that never answers (rc=$rc, gh ended by itself: $([ -e "$dir/gh-ended" ] && echo yes || echo no)): $out"; fi
    if unchecked "$out" && says "$out" "did not answer"; then pass; else
      fail "#4839 under the override a branch that could not be read in time was not let through with a notice saying so: $out"; fi
    if [ "$(grep -c . "$dir/gh-held.pids" 2>/dev/null)" = 2 ]; then pass; else
      fail "#4839 once the time for the override's reads was spent, gh was asked again: $(grep -c . "$dir/gh-held.pids" 2>/dev/null) pids, two to a call"; fi
  fi
  left="$(held_left "$dir")"
  if [ -z "$left" ]; then pass; else fail "#4839 the gh that was stopped left processes running:$left"; fi
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
judge_never_answers "$dir" "$out" "$rc"
rm -rf "$dir"
judge_never_names() {
  local dir="$1" out="$2" rc="$3" left
  if spent_unasked "$dir" "$out"; then
    echo "SUITE-PART-UNMEASURED #4839 the hook waiting on a gh that never names an API merge's pull request, because under load the 2 seconds the override gives its reads were spent before gh was asked, which the hook said (#5465)"
  elif [ "$rc" -eq 0 ] && [ ! -e "$dir/gh-ended" ] && [ -s "$dir/gh-held.pids" ]; then pass; else
    fail "#4839 under the override the hook waited on a gh that never names an API merge's pull request (rc=$rc): $out"; fi
  if [ "$rc" -eq 0 ] && denied "$out" && holds "$out" "GitHub could not say which pull request that is"; then pass; else
    fail "#4839 under the override an API merge GitHub never named was not refused: $out"; fi
  left="$(held_left "$dir")"
  if [ -z "$left" ]; then pass; else fail "#4839 the gh that was stopped left processes running:$left"; fi
}
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "ALLOW_RED_MERGE=1 $(GQL_MUT mergePullRequest "")" 2>/dev/null)"; rc=$?
judge_never_names "$dir" "$out" "$rc"
rm -rf "$dir"
forced_spent() {
  local dir out rc judged
  dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
  hang_gh "$dir"
  out="$(BASH_ENV="$(clock_at 2)" BRM_OVERRIDE_READ_SECONDS=2 run_hook "$dir" "$3" 2>/dev/null)"; rc=$?
  "$2" "$dir" "$out" "$rc" > "$dir/judged"
  judged="$(cat "$dir/judged")"
  case "$judged" in
    "SUITE-PART-UNMEASURED "*"were spent before gh was asked"*) case "$judged" in *FAIL*) fail "#5465 $1, forced to spend its time before gh was asked, failed: $judged" ;; *) pass ;; esac ;;
    *) fail "#5465 $1, forced to spend its time before gh was asked, did not say it was unmeasured: $judged (hook said: $out)" ;;
  esac
  rm -rf "$dir"
}
forced_spent "a gh that never answers" judge_never_answers "$OVER"
forced_spent "a gh that never names an API merge's pull request" judge_never_names "ALLOW_RED_MERGE=1 $(GQL_MUT mergePullRequest "")"
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
hang_gh "$dir"
out="$(BASH_ENV="$(clock_at 3600)" run_hook "$dir" "$OVER" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out" && holds "$out" "the 25 seconds" && says "$out" "gh was not asked"; then pass; else
  fail "#4839 the override's reads are not given 25 seconds when nothing sets the time (rc=$rc): $out"; fi
if [ ! -e "$dir/gh-held.pids" ]; then pass; else
  fail "#4839 with the time for the override's reads spent before the first, gh was asked anyway"; fi
left="$(held_left "$dir")"
rm -rf "$dir"

T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/whole-number.sh"
dir=$(make_repo without-tool "$(with_branch "$RED" merge-line/7-on-6)")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "gh pr merge 7 --squash" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "lib/whole-number.sh"; then pass; else
  fail "#4839 a gate without lib/whole-number.sh did not refuse a merge, naming the file (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! holds "$out" "bounded-run:"; then pass; else
  fail "#4839 under the override a gate without lib/whole-number.sh gave lib/bounded-run.sh's complaint as gh's answer (rc=$rc): $out"; fi
rm -rf "$dir" "$T"

echo "block-red-merge: ALLOW_RED_MERGE=1 lifts the rules about the checks and no other (#4867)"

export BRM_OVERRIDE_READ_SECONDS=3600
red_at="$(with_branch "$RED" feat/x)"
claims_green() { says "$1" "is green" || says "$1" "reads green"; }

dir=$(make_repo without-tool "$red_at")
GH_RUNS_LOG="$dir/runs-log"; GH_COMPARE_LOG="$dir/compare-log"; export GH_RUNS_LOG GH_COMPARE_LOG
out="$(run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a red pull request, up to date and pinned, was not let through with nothing said (rc=$rc): $out"; fi
if [ "$(grep -c . "$GH_COMPARE_LOG" 2>/dev/null)" = 1 ]; then pass; else
  fail "#4867 under the override the head was not compared with its base once: $(cat "$GH_COMPARE_LOG" 2>/dev/null)"; fi
if [ ! -s "$GH_RUNS_LOG" ]; then pass; else
  fail "#4867 under the override the workflow runs were read, and no answer about them could change what the gate does: $(cat "$GH_RUNS_LOG")"; fi
unset GH_RUNS_LOG GH_COMPARE_LOG

out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "#4867 under the override an unpinned merge was not refused by the pin, naming its word and the commit to pin: $out"; fi
if claims_green "$out"; then fail "#4867 the pin's refusal under the override calls a red pull request green: $out"; else pass; fi
if holds "$out" "ALLOW_RED_MERGE=1"; then pass; else
  fail "#4867 the pin's refusal under the override does not say the override lifts no other rule: $out"; fi
out="$(run_hook "$dir" "$OVER --match-head-commit 0000000000000000000000000000000000000000")"
if denied "$out" && says "$out" "a different commit" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 under the override a merge pinned to another commit was not refused by the pin: $out"; fi
if claims_green "$out"; then fail "#4867 the refusal of another commit's pin under the override calls a red pull request green: $out"; else pass; fi
out="$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the pin's own word together did not let a red, unpinned merge through (rc=$rc): $out"; fi

out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "$OVER_PINNED")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && holds "$out" "3 commits behind main"; then pass; else
  fail "#4867 under the override a pull request behind its base was not refused by the up to date rule: $out"; fi
if claims_green "$out"; then fail "#4867 the up to date refusal under the override calls a red pull request green: $out"; else pass; fi
out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 $OVER")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "#4867 the override and the pin's word together let a pull request behind its base through: $out"; fi
out="$(GH_COMPARE_JSON="$BEHIND3" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the up to date rule's own word together did not let a red, behind, pinned merge through (rc=$rc): $out"; fi
out="$(GH_COMPARE_FAIL=1 run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && ! holds "$out" '"systemMessage"'; then pass; else
  fail "#4867 under the override a comparison GitHub would not make was not refused by the up to date rule: $out"; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$red_at")
out="$(run_hook "$dir" "$OVER_PINNED")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 under the override a plain merge in a repository carrying its own merge tool was not refused by that rule: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the tool rule's own word together did not let a red, pinned merge through (rc=$rc): $out"; fi
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/merge-caller.sh"
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "lib/merge-caller.sh"; then pass; else
  fail "#4867 under the override a gate without lib/merge-caller.sh did not refuse a plain merge in a repository carrying its own merge tool, naming the file: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$red_at")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a gate without lib/merge-caller.sh refused a merge in a repository that carries no merge tool (rc=$rc): $out"; fi
rm -rf "$dir" "$T"
two_repos FAILURE
pr_json other/repo FAILURE | jq -c '. + {headRefName: "feat/x"}' > "$dir/prs/other_repo"
out="$(GH_API_BROKEN=1 run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>/dev/null)"
if denied "$out" && says "$out" "could not tell whether other/repo" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 under the override a named repository GitHub would not say carries a merge tool was not refused by the tool's rule: $out"; fi
mkdir -p "$dir/remote/repos/other/repo/contents/tools"
: > "$dir/remote/repos/other/repo/contents/tools/wait_for_checks.py"
out="$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN")"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 under the override a merge named by --repo skipped that repository's own merge tool: $out"; fi
out="$(run_hook "$dir" "SKIP_MERGE_TOOL=1 ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the override and the tool rule's own word together did not let a red, pinned merge named by --repo through (rc=$rc): $out"; fi
out="$(GH_OFFLINE=1 run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo $PIN" 2>/dev/null)"
if unchecked "$out" && holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "#4867 the notice for a pull request not read in a named repository does not name the merge tool's rule as unchecked: $out"; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(with_branch "$NONE_CLEAN" feat/x)")
out="$(run_hook "$dir" "$OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 under the override a merge in a repository with no checks and no CI was not let through as it is without it (rc=$rc): $out"; fi
rm -rf "$dir"
dir=$(make_repo with-ci "$(with_branch "$NONE_CLEAN" feat/x)")
out="$(run_hook "$dir" "$OVER")"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && says "$out" "did not report its head commit"; then pass; else
  fail "#4867 under the override a pull request with no checks where some were due, and no head commit named, was not refused by the up to date rule: $out"; fi
out="$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 $OVER")"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && says "$out" "did not report its head commit"; then pass; else
  fail "#4867 the override and the up to date rule's word together let a merge that cannot be pinned through: $out"; fi
if claims_green "$out"; then fail "#4867 the pin's refusal of a head nobody named calls a pull request with no checks green: $out"; else pass; fi
out="$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 the three words together did not let a pull request with no checks and no head commit named through (rc=$rc): $out"; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$red_at")
f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" run_hook "$dir" "$OVER" 2>/dev/null)"
if unchecked "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 the notice for a pull request not read does not name the up to date rule and the commit pin by their words: $out"; fi
if holds "$out" "SKIP_MERGE_TOOL"; then
  fail "#4867 the notice names the merge tool's rule as unchecked in a checkout, where it was asked before the read: $out"
else pass; fi
rm -f "$f"; f=$(fails_file "$TLS" "$TLS" "$TLS" "$TLS" "$TLS")
out="$(GH_VIEW_FAILS="$f" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 $OVER" 2>/dev/null)"
if holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && ! denied "$out" && ! says "$out" "up to date rule" && ! says "$out" "commit pin"; then pass; else
  fail "#4867 the notice for a pull request not read names the up to date rule or the commit pin as unchecked when each rule's own word was given: $out"; fi
rm -f "$f"; rm -rf "$dir"

echo "block-red-merge: under ALLOW_RED_MERGE=1 the merge tool's rule is asked before a pull request is let through unread (#4867)"

bin_lacking() {
  local out p
  out="$(bin_without "$@")"
  p="$(command -v ps 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$out/ps" 2>/dev/null
  for p in "${@:2}"; do [ "$p" != gh ] || rm -f "$out/gh"; done
  printf '%s' "$out"
}
tool_refused() {
  { denied "$NOREAD_OUT" || [ "$NOREAD_RC" -eq 2 ]; } && ! holds "$NOREAD_OUT" '"systemMessage"' \
    && holds "$NOREAD_OUT" "SKIP_MERGE_TOOL=1" && holds "$NOREAD_OUT" "tools/wait_for_checks.py"
}
let_by_unread() { [ "$NOREAD_RC" -eq 0 ] && unchecked "$NOREAD_OUT"; }
names_tool_rule() { says "$1" "merge tool's rule"; }
for lacking in gh jq python3; do
  dir=$(make_repo with-tool "$red_at")
  bin="$(bin_lacking "$dir" "$lacking")"
  if PATH="$bin" bash -c 'command -v "$1" >/dev/null 2>&1' _ "$lacking"; then
    fail "#4867 control: the bare directory still reaches a $lacking, so the rows without it measure nothing"
  else pass; fi
  run_hook_on "$dir" "$bin" "$OVER_PINNED"
  if tool_refused; then pass; else
    fail "#4867 with $lacking missing, the override alone let a plain merge through in a checkout carrying its own merge tool (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  run_hook_on "$dir" "$bin" "SKIP_MERGE_TOOL=1 $OVER_PINNED"
  if let_by_unread && ! names_tool_rule "$NOREAD_OUT"; then pass; else
    fail "#4867 with $lacking missing, the override and the tool rule's own word did not let the merge through with the notice of the rules left unchecked, the tool's rule not among them (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  rm -rf "$dir"
  dir=$(make_repo without-tool "$red_at")
  bin="$(bin_lacking "$dir" "$lacking")"
  run_hook_on "$dir" "$bin" "$OVER_PINNED"
  if let_by_unread; then pass; else
    fail "#4867 with $lacking missing, the override did not let a merge through unread in a checkout carrying no merge tool (rc=$NOREAD_RC): $NOREAD_OUT"; fi
  if [ "$lacking" = python3 ]; then
    if names_tool_rule "$NOREAD_OUT"; then pass; else
      fail "#4867 with python3 missing the notice does not name the merge tool's rule, and nothing read whether the command names another repository: $NOREAD_OUT"; fi
  elif names_tool_rule "$NOREAD_OUT"; then
    fail "#4867 with $lacking missing the notice names the merge tool's rule as unchecked in a checkout that was read and carries none: $NOREAD_OUT"
  else pass; fi
  rm -rf "$dir"
done
dir=$(make_repo with-tool "$red_at")
bin="$(bin_lacking "$dir" gh)"
run_hook_on "$dir" "$bin" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo other/repo --squash --match-head-commit $HEAD_SHA"
if let_by_unread && names_tool_rule "$NOREAD_OUT"; then pass; else
  fail "#4867 with gh missing, a merge naming another repository was judged by this checkout's merge tool, or its notice left the tool's rule out (rc=$NOREAD_RC): $NOREAD_OUT"; fi
rm -rf "$dir"
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/bounded-run.sh"
dir=$(make_repo with-tool "$red_at")
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"
if denied "$out" && holds "$out" "SKIP_MERGE_TOOL=1" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "#4867 without lib/bounded-run.sh, the override alone let a plain merge through in a checkout carrying its own merge tool: $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "SKIP_MERGE_TOOL=1 $OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && unchecked "$out" && holds "$out" "lib/bounded-run.sh" && ! names_tool_rule "$out"; then pass; else
  fail "#4867 without lib/bounded-run.sh, the override and the tool rule's own word did not let the merge through with the notice (rc=$rc): $out"; fi
rm -rf "$dir" "$T"

echo "block-red-merge: every pass under ALLOW_RED_MERGE=1 of a command the gate could not read names the rules left unchecked (#4867)"

all_unchecked() { unchecked "$1" && names_tool_rule "$1"; }
dir=$(make_repo with-tool "$red_at")
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"; rm -f "$T/lib/merge-target.sh"
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "gh pr merge 7 --squash" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && holds "$out" "lib/merge-target.sh"; then pass; else
  fail "#4867 control: a gate without lib/merge-target.sh did not refuse a merge, naming the file (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && all_unchecked "$out" && holds "$out" "lib/merge-target.sh"; then pass; else
  fail "#4867 under the override a gate without lib/merge-target.sh let the command through without naming the rules left unchecked (rc=$rc): $out"; fi
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "ALLOW_BEHIND_MERGE=1 ALLOW_UNPINNED_MERGE=1 SKIP_MERGE_TOOL=1 $OVER" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && ! says "$out" "up to date rule" && ! says "$out" "commit pin" && ! names_tool_rule "$out"; then pass; else
  fail "#4867 the notice of a command not read names a rule as unchecked whose own word is in the payload (rc=$rc): $out"; fi
rm -rf "$T"
T="$(mktemp -d)"
cp "$HOOK" "$T/block-red-merge.sh"; cp -RL "${HOOK%/*}/lib" "$T/lib"
python3 - "$T/lib/merge-read.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
assert s.count("mt_check_verdicts() {") == 1
open(p, "w").write(s.replace("mt_check_verdicts() {", "mt_check_verdicts_not_yet_written() {"))
PY
out="$(HOOK="$T/block-red-merge.sh" run_hook "$dir" "$OVER_PINNED" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && all_unchecked "$out" && holds "$out" "mt_check_verdicts"; then pass; else
  fail "#4867 under the override a gate beside a lib/merge-read.sh without mt_check_verdicts let the command through without naming the rules left unchecked (rc=$rc): $out"; fi
rm -rf "$T"
noread="$(bin_without "$dir" jq python3)"
run_hook_on "$dir" "$noread" "$OVER_PINNED"
if [ "$NOREAD_RC" -eq 0 ] && all_unchecked "$NOREAD_OUT" && says "$NOREAD_OUT" "jq" && says "$NOREAD_OUT" "python3"; then pass; else
  fail "#4867 under the override, with neither jq nor python3, the command was let through without naming the rules left unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi
raw_hook() {
  NOREAD_OUT="$(printf '%s' "$1" | (cd "$dir/repo" && PATH="$dir/bin:$PATH" bash "$HOOK" 2>&1))"
  NOREAD_RC=$?
}
raw_hook 'this is not json: gh pr merge 7 --squash'
if [ "$NOREAD_RC" -eq 2 ] && holds "$NOREAD_OUT" "could not read its hook payload"; then pass; else
  fail "#4867 control: a payload that is not JSON and names a merge was not refused as one the gate could not read (rc=$NOREAD_RC): $NOREAD_OUT"; fi
raw_hook 'this is not json: ALLOW_RED_MERGE=1 gh pr merge 7 --squash'
if [ "$NOREAD_RC" -eq 0 ] && all_unchecked "$NOREAD_OUT" && says "$NOREAD_OUT" "could not be read as a call"; then pass; else
  fail "#4867 under the override a payload that is not JSON and names a merge was let through without naming the rules left unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi
raw_hook 'this is not json: ALLOW_RED_MERGE=1 ls -la'
if [ "$NOREAD_RC" -eq 0 ] && [ -z "$NOREAD_OUT" ]; then pass; else
  fail "#4867 a payload that is not JSON, holds the override and names no merge was not passed with nothing said (rc=$NOREAD_RC): $NOREAD_OUT"; fi
rm -rf "$dir"

echo "block-red-merge: under ALLOW_RED_MERGE=1 an answer naming no branch still has its base and its pin asked (#4867)"

dir=$(make_repo without-tool "$RED")
out="$(run_hook "$dir" "$OVER" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1" && holds "$out" "$HEAD_SHA"; then pass; else
  fail "#4867 under the override an unpinned merge of a pull request whose view names its head commit and no branch was not refused by the commit pin: $out"; fi
out="$(GH_COMPARE_JSON='{"status":"diverged","ahead_by":1,"behind_by":3}' run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"
if denied "$out" && holds "$out" "ALLOW_BEHIND_MERGE=1"; then pass; else
  fail "#4867 under the override a merge behind its base, of a pull request whose view names no branch, was not refused by the up to date rule: $out"; fi
out="$(run_hook "$dir" "$OVER_PINNED" 2>/dev/null)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out" && holds "$out" '"systemMessage"' && holds "$out" "merge-line/" && says "$out" "named no branch" \
   && ! says "$out" "up to date rule" && ! says "$out" "commit pin" && ! says "$out" "nothing here read the pull request"; then pass; else
  fail "#4867 under the override a pinned, up to date merge of a pull request whose view names no branch was not let through with a notice naming the rule about merge-line/ alone (rc=$rc): $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$GREEN")
out="$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass; else
  fail "#4867 control: without the override a green, pinned merge whose view names no branch was not let through with nothing said (rc=$rc): $out"; fi
rm -rf "$dir"
unset BRM_OVERRIDE_READ_SECONDS

echo "block-red-merge: where the merge line is on, a merge goes through merge-when-ready.sh (claude-config#5099)"
line_at() {
  mkdir -p "$1/$3"
  case "$2" in
    on) printf 'last-clean on\nfailed 0\n' > "$1/$3/switch" ;;
    off) printf 'last-clean off\nfailed 0\n' > "$1/$3/switch" ;;
    absent) printf 'last-clean on\nfailed 0\nlast-read absent 1797189208\n' > "$1/$3/switch" ;;
    none) rm -f "$1/$3/switch" ;;
  esac
}
LINE_MERGE="gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
line_hook() {
  HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$1/line" HOME="$1/home" run_hook "$1" "$2"
}
dir=$(make_repo without-tool "$GREEN")
line_at "$dir/line" on acme/widget
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line" && holds "$out" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash" \
   && holds "$out" "SKIP_MERGE_LINE=1"; then pass; else
  fail "#5099 a green, pinned merge typed in a repository whose merge line is on was not refused with the helper command and the override word: $out"; fi
out="$(line_hook "$dir" "SKIP_MERGE_TOOL=1 gh api -X PUT repos/acme/widget/pulls/7/merge -f merge_method=squash -f sha=$HEAD_SHA" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a merge through the GitHub API in a repository whose merge line is on was not refused by the line's rule: $out"; fi
out="$(line_hook "$dir" "SKIP_MERGE_LINE=1 $LINE_MERGE" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 the line rule's own word did not let a green, pinned merge through (rc=$rc): $out"; fi
out="$(line_hook "$dir" "SKIP_MERGE_LINE=1 gh pr merge 7 --squash" 2>&1)"
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#5099 SKIP_MERGE_LINE=1 lifted the commit pin as well as its own rule: $out"; fi
out="$(line_hook "$dir" "bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --repo acme/widget --squash --delete-branch" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 typing the helper's own command in a repository whose merge line is on was refused (rc=$rc): $out"; fi
rm -rf "$dir"; dir=$(make_repo without-tool "$RED"); line_at "$dir/line" on acme/widget
out="$(line_hook "$dir" "ALLOW_RED_MERGE=1 $LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 ALLOW_RED_MERGE=1 lifted the merge line's rule on a pull request it read: $out"; fi
rm -rf "$dir"; dir=$(make_repo without-tool ""); line_at "$dir/line" on acme/widget
printf 'gh: Not Found (HTTP 404)\n%.0s' 1 2 3 4 5 6 > "$dir/view-fails"
out="$(GH_VIEW_FAILS="$dir/view-fails" line_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --repo acme/widget --squash --match-head-commit $HEAD_SHA" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 ALLOW_RED_MERGE=1 let a merge through unread past the merge line's rule: $out"; fi
rm -rf "$dir"; dir=$(make_repo without-tool "$GREEN")
for state in off none absent; do
  line_at "$dir/line" "$state" acme/widget
  out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
    fail "#5099 a merge was refused by the line's rule where its switch is $state (rc=$rc): $out"; fi
done
line_at "$dir/line" on acme/widget; : > "$dir/line/OFF"
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 a merge was refused by the line's rule while the line's OFF file stands (rc=$rc): $out"; fi
rm -f "$dir/line/OFF"
rm -rf "$dir/line"; line_at "$dir/line" on Acme/Widget
out="$(line_hook "$dir" "$LINE_MERGE" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a switch kept under Acme/Widget was not read for the pull request in acme/widget: $out"; fi
rm -rf "$dir/line"; line_at "$dir/line" on acme/widget
printf '#!/usr/bin/env bash\ncd "$2/repo" && PATH="$2/bin:$PATH" bash "$3" < "$1"\n' > "$dir/fake-mwr.sh"
cp "$dir/fake-mwr.sh" "$dir/other-name.sh"
printf '{"tool_input":{"command":"%s"},"cwd":"%s"}' "$LINE_MERGE" "$dir/repo" > "$dir/payload.json"
out="$(HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$dir/line" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/fake-mwr.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! denied "$out"; then pass; else
  fail "#5099 the merge made from under a run of the helper's file was refused by the line's rule (rc=$rc): $out"; fi
out="$(HOOK_TESTS_RUNNING=1 MWR_LINE_DIR="$dir/line" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/other-name.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 a copy of the helper under another name was taken for the helper: $out"; fi
line_at "$dir/home/.claude/state/merge-line" on acme/widget
out="$(env -u HOOK_TESTS_RUNNING MWR_LINE_DIR="$dir/elsewhere" HOME="$dir/home" BRM_HELPER_FILE="$dir/fake-mwr.sh" bash "$dir/fake-mwr.sh" "$dir/payload.json" "$dir" "$HOOK" 2>&1)"
if denied "$out" && says "$out" "merge line"; then pass; else
  fail "#5099 without the test marker MWR_LINE_DIR or BRM_HELPER_FILE was read, so a session could point either away for a real merge: $out"; fi
rm -rf "$dir"

brm_result
