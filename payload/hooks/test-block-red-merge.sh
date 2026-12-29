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

echo "block-red-merge: the commit pinned rule (#711)"

dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --delete-branch")
if denied "$out"; then pass; else
  fail "a plain gh pr merge was allowed in a repo that carries the pinned merge tool"
fi
if holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "the refusal does not name the command to use instead: $out"
fi
for glued in "gh>/dev/null pr merge 7 --squash" "gh pr>/dev/null merge 7 --squash" "gh pr merge>/dev/null 7 --squash" \
             "gh 2>/dev/null pr merge 7 --squash" "f() { gh pr merge 7 --squash; }; f"; do
  if denied "$(run_hook "$dir" "$glued")"; then pass; else
    fail "#3252 a plain merge was allowed in a repo that carries the pinned merge tool: $glued"
  fi
done
if denied "$(run_hook "$dir" "gh pr view>/dev/null 7 --json mergeable")"; then
  fail "#3252 control: a view with a redirection glued on was refused as a merge"; else pass; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a green rollup let a plain merge through in a repo with the tool"
fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the tool rule's own override did not let a pinned merge through"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "skipping the repo tool also skipped the commit pin: $out"
fi
if holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the refusal is not the pin rule's: $out"
fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "the pin's override let a plain merge past the repo tool rule: $out"
fi
if holds "$out" "SKIP_MERGE_TOOL=1"; then pass; else
  fail "the tool refusal does not name its own override: $out"
fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")"; then
  fail "naming both overrides did not let the merge through"
else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "a green PR pinned to the judged commit was blocked"
else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$RED")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a red PR was allowed to merge"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$RED")
for named in "bash -c '{gh,pr} merge 7 --squash'" "command {gh,pr} merge 7 --squash" "noglob {gh,pr,merge} 7 --squash" \
             "{gh,pr} merge 7 --squash" "env GH_TOKEN=x {gh,pr} merge 7 --squash" "if true; then command {gh,pr} merge 7; fi" \
             "{command,-p} {gh,pr} merge 7 --squash" "command {-p,gh} pr merge 7 --squash" "env {-i,gh} pr merge 7 --squash" \
             "find . -maxdepth 0 -exec {gh,pr} merge 7 --squash \\;" "script -q /dev/null {gh,pr} merge 7 --squash" \
             "find . -maxdepth 0 -exec {command,-p} {gh,pr} merge 7 --squash \\;" "find . -maxdepth 0 -exec {nohup,nice} {gh,pr} merge 7 --squash \\;" \
             "script -q /dev/null {command,-p} {gh,pr} merge 7 --squash"; do
  out=$(run_hook "$dir" "$named")
  if denied "$out" && says "$out" "not green"; then pass; else
    fail "#5128 a red pull request was allowed to merge behind a name in braces: $named: $out"
  fi
done
named="bash -c '{gh,pr} view 7'"
if denied "$(run_hook "$dir" "$named")"; then
  fail "#5128 control: a view behind a name in braces was refused as a merge"; else pass; fi
rm -rf "$dir"
dir=$(make_repo with-tool "$GREEN")
named="bash -c '{gh,pr} merge 7 --squash'"
if denied "$(run_hook "$dir" "$named")"; then pass; else
  fail "#5128 a plain merge behind a name in braces was allowed in a repo that carries the pinned merge tool"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$RED")
for worded in "gh {pr,merge} 7 --squash" "gh pr {merge,7} --squash" "gh pr {merge,--squash} 7" \
              "bash -c 'gh {pr,merge} 7 --squash'" "env GH_TOKEN=x gh {pr,merge} 7 --squash" "if true; then gh {pr,merge} 7; fi" \
              "nice -n {5,gh} pr merge 7 --squash" "{nice,-n} {5,gh} pr merge 7 --squash" "env -u {X,gh} pr merge 7 --squash" \
              "find . -maxdepth 0 {-exec,gh} pr merge 7 --squash \\;" "find . -maxdepth 0 -exec gh {pr,merge} 7 --squash \\;" \
              "script {-q,/dev/null,gh} pr merge 7 --squash" "A=\$[\$(echo 1)] gh {pr,merge} 7 --squash" \
              "gh pr {mer,--subject=x}ge 7 --squash" "gh pr mer{ge,ge} 7 --squash" "bash -c 'gh pr {mer,--subject=x}ge 7 --squash'"; do
  out=$(run_hook "$dir" "$worded")
  if denied "$out" && says "$out" "not green"; then pass; else
    fail "#5178 a red pull request was allowed to merge with braces among the command's words: $worded: $out"
  fi
done
for worded in "gh pr merge {7,--squash}" "gh pr merge 7 {--squash,--delete-branch}"; do
  if denied "$(run_hook "$dir" "$worded")"; then pass; else
    fail "#5178 a red pull request was allowed to merge with braces behind the word merge: $worded"
  fi
done
for worded in "gh {pr,view} 7" "gh pr view {7,--json,state}" "gh pr comment 7 --body '{pr,merge}'"; do
  if denied "$(run_hook "$dir" "$worded")"; then
    fail "#5178 control: a command that merges nothing was refused as a merge: $worded"; else pass; fi
done
rm -rf "$dir"
dir=$(make_repo with-tool "$GREEN")
worded="gh {pr,merge} 7 --squash"
if denied "$(run_hook "$dir" "$worded")"; then pass; else
  fail "#5178 a plain merge with braces among its words was allowed in a repo that carries the pinned merge tool"
fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
if denied "$(run_hook "$dir" "gh pr view 7")"; then
  fail "the hook blocked a command that was not a merge"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-npm-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash --delete-branch")
if denied "$out"; then pass; else
  fail "a plain gh pr merge was allowed in a repo that carries a shell merge wrapper"
fi
if holds "$out" "npm run merge -- 7"; then pass; else
  fail "the refusal does not name the wrapper's own command: $out"
fi
if holds "$out" "wait_for_checks"; then
  fail "the refusal names the other repo's tool: $out"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-npm-tool "$GREEN")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the visible override did not let the merge through for the shell wrapper"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-npm-tool "$RED")
if denied "$(run_hook "$dir" "SKIP_MERGE_TOOL=1 gh pr merge 7 --squash")"; then pass; else
  fail "a red PR was allowed through once the pinned-tool rule was overridden"
fi
rm -rf "$dir"

echo "block-red-merge: a directory holding more than one checkout (#346)"

dir=$(make_repo without-tool "$GREEN")
mkdir -p "$dir/other/.git"
out=$(run_hook_above "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a merge run above two checkouts was allowed, so the gate picked one of them: $out"
fi
if { holds "$out" "$dir/repo" && holds "$out" "$dir/other"; }; then pass; else
  fail "the refusal does not name both checkouts it was torn between: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook_above "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "a merge run above a single checkout was blocked"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: the merge is pinned to the commit that was judged (#345)"

dir=$(make_repo without-tool "$GREEN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green pull request was merged without pinning the commit its checks were read for: $out"
fi
if holds "$out" "--match-head-commit $HEAD_SHA"; then pass; else
  fail "the refusal does not name the command to run instead: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN")
other=0000000000000000000000000000000000000000
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $other")
if denied "$out"; then pass; else
  fail "a merge pinned to a commit the gate never judged was allowed: $out"
fi
if { holds "$out" "$HEAD_SHA" && holds "$out" "$other"; }; then pass; else
  fail "the refusal does not name both the judged commit and the one the command pinned: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN_NO_HEAD")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green rollup with no head commit in it was merged unpinned: $out"
fi
if says "$out" "head commit"; then pass; else
  fail "the refusal does not say the head commit could not be read: $out"
fi
if holds "$out" "--match-head-commit $HEAD_SHA"; then
  fail "it told the person to pin a commit it had just said it could not read: $out"
else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN_NO_HEAD")
out=$(run_hook "$dir" "ALLOW_BEHIND_MERGE=1 gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "with the up to date rule stood down, a green rollup with no head commit was merged unpinned: $out"
fi
if says "$out" "cannot be pinned to the commit those checks were actually run for"; then pass; else
  fail "the pin rule's own no head refusal was not the one reached: $out"
fi
if holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "the pin rule's no head refusal does not name its own override: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$GREEN")
if denied "$(run_hook "$dir" "ALLOW_UNPINNED_MERGE=1 gh pr merge 7 --squash")"; then
  fail "the visible override did not let an unpinned merge through"
else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$RED")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a red pull request was allowed once the pin rule was added"
fi
if says "$out" "not green"; then pass; else
  fail "a red pull request was refused for the wrong reason: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo with no CI at all was blocked for not pinning a commit nothing had judged"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: a pull request with no checks at all (#131)"

dir=$(make_repo with-ci "$NONE_CONFLICTING")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a conflicting PR with no checks was allowed through: $out"
fi
if says "$out" "conflict"; then pass; else
  fail "the refusal does not say the branch conflicts, which is the one thing that explains it: $out"
fi
if { says "$out" "rebase" || says "$out" "merge the base"; }; then pass; else
  fail "the refusal does not say what to do about it: $out"
fi
rm -rf "$dir"

dir=$(make_repo with-ci "$NONE_CLEAN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a PR with no checks was allowed in a repo whose workflows run on pull requests: $out"
fi
if says "$out" "conflict"; then
  fail "it blamed a conflict when the branch merges cleanly: $out"
else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo with no CI at all was blocked for having no checks"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-ci-not-on-prs "$NONE_CLEAN")
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then
  fail "a repo whose workflows never run on pull requests was blocked: it has no PR checks to wait for"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-ci "$NONE_UNKNOWN")
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "an unknown mergeable state with no checks was allowed through: $out"
fi
if says "$out" "conflict"; then
  fail "it asserted a conflict GitHub had not confirmed: $out"
else pass; fi
rm -rf "$dir"

dir=$(make_repo with-ci "$(printf '%s' "$NONE_CONFLICTING" | jq -c --arg sha "$HEAD_SHA" '. + {headRefName: "feat/x", headRefOid: $sha}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the visible override did not let a pinned no-checks merge through"
else pass; fi
out=$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash")
if denied "$out" && holds "$out" "ALLOW_UNPINNED_MERGE=1"; then pass; else
  fail "#4867 the checks override let a no-checks merge through unpinned, and the pin has a word of its own: $out"
fi
rm -rf "$dir"

echo "block-red-merge: repos the active gh account cannot see (nursedex, 2026-08-30)"

make_remote_repo() {
  local dir; dir=$(mktemp -d)
  mkdir -p "$dir/repo" "$dir/bin"
  ( cd "$dir/repo" && git init -q && git remote add origin "https://github.com/$1.git" )

  if [ "$2" = "second-account-green" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*)
    printf 'Logged in to github.com account danwright32 (keyring)\n'
    printf 'Logged in to github.com account nursedexapp (keyring)\n'
    ;;
  *"auth token -u nursedexapp"*) printf 'tok-nursedexapp\n' ;;
  *"auth token -u "*) printf 'tok-other\n' ;;
  *"pr view"*)
    if [ "${GH_TOKEN:-}" = "tok-nursedexapp" ]; then
      printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7"}'
    fi
    ;;
esac
SH
  fi

  if [ "$2" = "second-account-red" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account nursedexapp (keyring)\n' ;;
  *"auth token -u "*) printf 'tok-nursedexapp\n' ;;
  *"pr view"*)
    if [ "${GH_TOKEN:-}" = "tok-nursedexapp" ]; then
      printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"FAILURE"}],"headRefOid":"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678","url":"https://github.com/acme/widget/pull/7"}'
    fi
    ;;
esac
SH
  fi

  if [ "$2" = "wrong-repo" ]; then
    cat > "$dir/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_CALL_LOG"
case "$*" in
  *"/compare/"*)
    printf '%s\n' "$*" >> "${GH_COMPARE_LOG:-/dev/null}"
    if [ -n "${GH_COMPARE_FAIL:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ -n "${GH_COMPARE_TOKEN:-}" ] && [ "${GH_TOKEN:-}" != "$GH_COMPARE_TOKEN" ]; then
      echo "gh: Not Found (HTTP 404)" >&2; exit 1
    fi
    if [ -n "${GH_COMPARE_JSON:-}" ]; then printf '%s\n' "$GH_COMPARE_JSON"
    else printf '%s\n' '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
    ;;
  *"/actions/runs"*) printf '%s\n' '{"total_count":0,"workflow_runs":[]}' ;;
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*)
    printf '%s\n' '{"number":7,"baseRefName":"main","statusCheckRollup":[{"name":"tests","conclusion":"SUCCESS"}],"url":"https://github.com/someone/else/pull/7"}'
    ;;
esac
SH
  fi

  chmod +x "$dir/bin/gh"
  printf '%s' "$dir"
}

dir=$(make_remote_repo acme/widget second-account-green)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
out=$(GH_COMPARE_TOKEN=tok-nursedexapp run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "a green pull request was blocked because the ACTIVE account cannot see the repo: $out"
else pass; fi

if grep -q "auth switch" "$GH_CALL_LOG"; then
  fail "the hook ran gh auth switch, which changes the shared active account"
else pass; fi

if grep -q "auth token -u" "$GH_CALL_LOG"; then pass; else
  fail "the hook never asked for a scoped token, so the fallback was not exercised"
fi
rm -rf "$dir"

dir=$(make_remote_repo acme/widget second-account-red)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
if denied "$(run_hook "$dir" "gh pr merge 7 --squash")"; then pass; else
  fail "a FAILING check reached through the scoped-token fallback was allowed to merge"
fi
rm -rf "$dir"

dir=$(make_remote_repo acme/widget wrong-repo)
GH_CALL_LOG="$dir/gh-calls.log"; export GH_CALL_LOG; : > "$GH_CALL_LOG"
out=$(run_hook "$dir" "gh pr merge 7 --squash")
if denied "$out"; then pass; else
  fail "a green rollup about a DIFFERENT repo was accepted as this pull request's verdict"
fi
case "$out" in
  *someone/else*) pass ;;
  *) fail "the refusal does not name the repo it was actually told about: $out" ;;
esac
rm -rf "$dir"
unset GH_CALL_LOG

echo "block-red-merge: each check is judged by its NEWEST run on the head commit (#382)"

T2='2026-09-14T17:28:36Z'
SUITE_GREEN=$(run_json CI suite COMPLETED SUCCESS "$T1")
KW_OLD_FAIL=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED FAILURE "$T1")
KW_NEW_PASS=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED SUCCESS "$T2")
KW_OLD_PASS=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED SUCCESS "$T1")
KW_NEW_FAIL=$(run_json "Pull request description" "Closing keywords GitHub reads" COMPLETED FAILURE "$T2")

for order in "$KW_OLD_FAIL,$KW_NEW_PASS" "$KW_NEW_PASS,$KW_OLD_FAIL"; do
  dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if denied "$out"; then
    fail "a failed run superseded by a passing run of the same check was counted against the merge: $out"
  else pass; fi
  rm -rf "$dir"
done

for order in "$KW_OLD_PASS,$KW_NEW_FAIL" "$KW_NEW_FAIL,$KW_OLD_PASS"; do
  dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_red "$out"; then pass; else
    fail "a check whose NEWEST run failed was allowed because an older run had passed: $out"
  fi
  if holds "$out" "Closing keywords GitHub reads=FAILURE"; then pass; else
    fail "the refusal does not name the check whose newest run failed: $out"
  fi
  rm -rf "$dir"
done

dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$KW_OLD_PASS" \
  "$(run_json "Pull request description" "Closing keywords GitHub reads" IN_PROGRESS "" "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a check whose newest run is still in progress was read as green from an older pass: $out"
fi
if holds "$out" "Closing keywords GitHub reads=PENDING"; then pass; else
  fail "the refusal does not say the newest run is pending: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of "$SUITE_GREEN" "$KW_OLD_PASS" \
  "$(run_json "Pull request description" "Closing keywords GitHub reads" QUEUED "" "0001-01-01T00:00:00Z")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a queued rerun with no start time was outranked by an older pass: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json lint test COMPLETED FAILURE "$T1")" "$(run_json unit test COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a failing job was hidden by a newer job of the same name in a DIFFERENT workflow: $out"
fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of \
  '{"name":"tests","conclusion":"FAILURE"}' '{"name":"tests","conclusion":"SUCCESS"}')")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "an undated pass was taken as superseding an undated failure: $out"
fi
rm -rf "$dir"
dated_pass=$(printf '{"name":"tests","conclusion":"SUCCESS","startedAt":"%s"}' "$T2")
dir=$(make_repo without-tool "$(rollup_of '{"name":"tests","conclusion":"FAILURE"}' "$dated_pass")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a dated pass was taken as superseding a failure nobody could date: $out"
fi
if holds "$out" "tests=FAILURE"; then pass; else
  fail "the undated failure was not the reason for the refusal: $out"
fi
rm -rf "$dir"

zero_fail=$(run_json CI suite COMPLETED FAILURE "0001-01-01T00:00:00Z")
dir=$(make_repo without-tool "$(rollup_of "$zero_fail" "$(run_json CI suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a failure whose start time was gh's zero time was treated as the oldest run: $out"
fi
rm -rf "$dir"

for order in "$(run_json CI suite COMPLETED FAILURE "$T2"),$(run_json CI suite COMPLETED SUCCESS "$T2")" \
             "$(run_json CI suite COMPLETED SUCCESS "$T2"),$(run_json CI suite COMPLETED FAILURE "$T2")"; do
  dir=$(make_repo without-tool "$(rollup_of "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_red "$out"; then pass; else
    fail "a failure started in the same second as a pass was hidden by it: $out"
  fi
  rm -rf "$dir"
done

dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json CI suite IN_PROGRESS "" "$T1")" "$(run_json CI suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out"; then pass; else
  fail "a run still in progress was hidden by a pass that started after it: $out"
fi
rm -rf "$dir"

legacy_old=$(printf '{"__typename":"StatusContext","context":"ci/legacy","state":"FAILURE","startedAt":"%s"}' "$T1")
legacy_new=$(printf '{"__typename":"StatusContext","context":"ci/legacy","state":"SUCCESS","startedAt":"%s"}' "$T2")
dir=$(make_repo without-tool "$(rollup_of "$legacy_old" "$legacy_new")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "a commit status whose newest report passed was refused on an older one: $out"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: a workflow that skipped every job tested nothing (claude-config#5018)"

refused_skipped() { denied "$1" && holds "$1" "is not green: " && holds "$1" "skipped every job"; }
PART_RAW='suites part ${{ matrix.part }}'
SK_DEAL=$(run_json tests deal COMPLETED SKIPPED "$T1")
SK_PARTS=$(run_json tests "$PART_RAW" COMPLETED SKIPPED "$T1")
SK_SUITE=$(run_json tests suite COMPLETED SKIPPED "$T1")
OTHER_GREEN=$(run_json "account limits app" app COMPLETED SUCCESS "$T1")

dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_skipped "$out"; then pass; else
  fail "#5018 a pull request whose only workflow skipped every job was let through as green: $out"; fi
if holds "$out" "tests skipped every job" && holds "$out" "deal" && holds "$out" "suite"; then pass; else
  fail "#5018 the refusal does not name the workflow that ran nothing and its jobs: $out"; fi
if holds "$out" "ALLOW_RED_MERGE=1"; then pass; else
  fail "#5018 the refusal does not name the word that lifts a rule about the checks: $out"; fi
rm -rf "$dir"

for order in "$OTHER_GREEN,$SK_DEAL,$SK_PARTS,$SK_SUITE" "$SK_SUITE,$SK_PARTS,$SK_DEAL,$OTHER_GREEN"; do
  dir=$(make_repo without-tool "$(rollup_of "$order")")
  out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
  if refused_skipped "$out"; then pass; else
    fail "#5018 a workflow that skipped every job was let through beside another workflow's green check: $out"; fi
  if holds "$out" "account limits app skipped"; then
    fail "#5018 the workflow that ran was named as one that skipped every job: $out"; else pass; fi
  rm -rf "$dir"
done

dir=$(make_repo without-tool "$(rollup_of \
  "$(run_json tests suite COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" "the shift on the runner, a year ahead" COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" "the shift on the runner, a day behind" COMPLETED SUCCESS "$T1")" \
  "$(run_json "suites at a shifted clock" deal COMPLETED SKIPPED "$T1")" \
  "$(run_json "suites at a shifted clock" 'suites part ${{ matrix.part }}, ${{ needs.deal.outputs.name }}' COMPLETED SKIPPED "$T1")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 control: a workflow with skipped jobs beside jobs that ran was refused: $out"; else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal COMPLETED SUCCESS "$T2")" "$(run_json tests "suites part 1" COMPLETED SUCCESS "$T2")" \
  "$(run_json tests suite COMPLETED SUCCESS "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 a skipped run superseded by a run that passed was still refused: $out"; else pass; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal IN_PROGRESS "" "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "deal=PENDING"; then pass; else
  fail "#5018 a skipped run whose later run is still going was not refused as pending: $out"; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" \
  "$(run_json tests deal COMPLETED SUCCESS "$T2")" "$(run_json tests suite COMPLETED FAILURE "$T2")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "suite=FAILURE"; then pass; else
  fail "#5018 a skipped run whose later run failed was not refused on the failure: $out"; fi
rm -rf "$dir"

STAMP_RAN='2026-09-14T17:49:01Z'; STAMP_SKIP='2026-09-14T17:49:04Z'
DOC_SKIP=$(run_json "Doc links" "Doc links" COMPLETED SKIPPED "$STAMP_SKIP")
dir=$(make_repo without-tool "$(rollup_of "$DOC_SKIP" "$(run_json "Doc links" "Doc links" COMPLETED SUCCESS "$STAMP_RAN")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 a run that passed was refused on a skipped run of the same check stamped after it: $out"; else pass; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$(run_json "Doc links" "Doc links" COMPLETED FAILURE "$STAMP_RAN")" "$DOC_SKIP")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=FAILURE"; then pass; else
  fail "#5018 a run that failed was not refused on its failure beside a skipped run stamped after it: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$DOC_SKIP" "$(run_json "Doc links" "Doc links" IN_PROGRESS "" "$STAMP_RAN")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=PENDING"; then pass; else
  fail "#5018 a run still going was not waited on beside a skipped run stamped after it: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$(run_json "Doc links" "Doc links" COMPLETED FAILURE "$STAMP_RAN")" \
  "$(run_json "Doc links" "Doc links" COMPLETED SUCCESS "$STAMP_SKIP")" "$(run_json "Doc links" "Doc links" COMPLETED SKIPPED "")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_red "$out" && holds "$out" "Doc links=FAILURE"; then pass; else
  fail "#5018 an undated skipped run let a later pass hide a failure that every run counted for: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$DOC_SKIP")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if refused_skipped "$out" && holds "$out" "Doc links skipped every job (Doc links)"; then pass; else
  fail "#5018 a skipped run with no run of its check that ran was let through: $out"; fi
rm -rf "$dir"

dir=$(make_repo without-tool "$(rollup_of "$(run_json tests suite COMPLETED SUCCESS "$T1")" \
  '{"__typename":"CheckRun","workflowName":"","name":"preview","status":"COMPLETED","conclusion":"SKIPPED","startedAt":"2026-09-14T17:20:00Z","detailsUrl":"https://preview.example.com/deployments/41"}')")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if denied "$out"; then
  fail "#5018 control: a skipped check of no workflow was refused: $out"; else pass; fi
rm -rf "$dir"

unplaced_refused() { denied "$1" && holds "$1" "names no workflow for" && holds "$1" "ALLOW_RED_MERGE=1"; }
no_wf() {
  jq -nc --arg n "$1" --arg u "$2" '{__typename:"CheckRun",name:$n,status:"COMPLETED",conclusion:"SKIPPED",startedAt:"2026-09-14T17:20:00Z"}
    + (if $u == "" then {} else {detailsUrl:$u} end)'
}
ACTIONS_JOB="https://github.com/acme/widget/actions/runs/61/job/1"
dir=$(make_repo without-tool "$(rollup_of "$(no_wf deal "$ACTIONS_JOB")" "$(no_wf suite "$ACTIONS_JOB")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out" && holds "$out" "deal, suite"; then pass; else
  fail "#5018 skipped Actions jobs with no workflow name were let through, or the refusal does not name them: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$(no_wf suite "$ACTIONS_JOB")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out"; then pass; else
  fail "#5018 a skipped Actions job with no workflow name was let through beside another workflow's green check: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$OTHER_GREEN" "$(no_wf mystery "")")")
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")
if unplaced_refused "$out" && holds "$out" "mystery"; then pass; else
  fail "#5018 a skipped check with no workflow name and no details link was let through: $out"; fi
rm -rf "$dir"
dir=$(make_repo without-tool "$(rollup_of "$(no_wf suite "$ACTIONS_JOB")" | jq -c '. + {headRefName: "feat/x"}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "#5018 the checks' override did not lift the refusal of a skipped job that could not be placed"; else pass; fi
rm -rf "$dir"

said_rc() { ( . "$DIR/lib/merge-read.sh" >/dev/null 2>&1; printf '%s' "$1" | mt_skipped_said >/dev/null 2>&1; echo $? ); }
for bad in '' 'null' '{}' '[] []' 'not json'; do
  if [ "$(said_rc "$bad")" = 0 ]; then
    fail "#5018 mt_skipped_said answered none for [$bad], which is not a list of verdicts"; else pass; fi
done
if [ "$(said_rc '[]')" = 0 ]; then pass; else
  fail "#5018 control: mt_skipped_said did not answer for an empty list of verdicts"; fi
if [ "$(said_rc '[{"name":"deal","result":"SKIPPED","url":"","workflow":""}]')" = 3 ]; then pass; else
  fail "#5018 mt_skipped_said did not return 3 for a skipped check it cannot place"; fi

dir=$(make_repo without-tool "$(rollup_of "$SK_DEAL" "$SK_PARTS" "$SK_SUITE" | jq -c '. + {headRefName: "feat/x"}')")
if denied "$(run_hook "$dir" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "#5018 the checks' override did not lift the rule about a workflow that skipped every job"; else pass; fi
rm -rf "$dir"

echo "block-red-merge: the pin goes on the gh invocation, not after a pipe (#382)"

reason_of() {
  printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null
}
dir=$(make_repo without-tool "$GREEN")
while IFS= read -r line; do
  [ -n "$line" ] || continue
  given="${line%% => *}"
  expected="${line#* => }"
  expected="${expected//SHA/$HEAD_SHA}"
  out=$(reason_of "$(run_hook "$dir" "$given")")
  if holds "$out" "Run: $expected . "; then pass; else
    fail "the pinned suggestion for [$given] is not [$expected]: $out"
  fi
done <<'CASES'
gh pr merge 7 --squash --delete-branch 2>&1 | cat => gh pr merge 7 --squash --delete-branch --match-head-commit SHA 2>&1 | cat
gh pr merge 7 --squash && echo merged => gh pr merge 7 --squash --match-head-commit SHA && echo merged
gh pr merge 7 --squash; echo done => gh pr merge 7 --squash --match-head-commit SHA; echo done
echo start && gh pr merge 7 --squash | tail -1 => echo start && gh pr merge 7 --squash --match-head-commit SHA | tail -1
gh pr merge 7 --squash => gh pr merge 7 --squash --match-head-commit SHA
gh pr merge 7 --squash --body "a | b; c" | cat => gh pr merge 7 --squash --body "a | b; c" --match-head-commit SHA | cat
env GH_TOKEN=x gh pr merge 7 --squash | cat => env GH_TOKEN=x gh pr merge 7 --squash --match-head-commit SHA | cat
rtk gh pr --squash=true merge 7; echo done => rtk gh pr --squash=true merge 7 --match-head-commit SHA; echo done
sudo gh --squash=true pr merge 7 2>&1 | tail -1 => sudo gh --squash=true pr merge 7 --match-head-commit SHA 2>&1 | tail -1
CASES

out=$(run_hook "$dir" "gh pr merge 7 --squash 2>&1 | cat --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a pin handed to the command after the pipe was accepted as pinning the merge: $out"
fi
out=$(run_hook "$dir" "gh pr merge 7 --squash && echo --match-head-commit $HEAD_SHA")
if denied "$out"; then pass; else
  fail "a pin written into a later command was accepted as pinning the merge: $out"
fi
out=$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA 2>&1 | cat")
if denied "$out"; then
  fail "a piped merge pinned on the gh invocation was refused: $out"
else pass; fi
rm -rf "$dir"

MERGE_CMD="gh pr me""rge"
dir=$(make_repo without-tool "$RED")
note="cat > docs/merge-notes.md <<'EOF'
The gate resolves the number; then $MERGE_CMD 7 --squash is what runs
EOF"
out=$(run_hook "$dir" "$note")
if denied "$out"; then fail "a heredoc about merging was refused as a merge: $out"; else pass; fi
out=$(run_hook "$dir" "gh issue comment 5 --body \"then run $MERGE_CMD\"")
if denied "$out"; then fail "an issue comment about merging was refused as a merge: $out"; else pass; fi
out=$(run_hook "$dir" "$MERGE_CMD 7 --squash")
if denied "$out"; then pass; else fail "a red pull request merged, so the cases above prove nothing: $out"; fi
out=$(run_hook "$dir" "cat > docs/merge-notes.md <<EOF
merged: \$($MERGE_CMD 7 --squash)
EOF")
if denied "$out"; then pass; else fail "#2053 a red merge in an unquoted heredoc body's substitution was not judged: $out"; fi
out=$(run_hook "$dir" "cat > docs/merge-notes.md <<'EOF'
merged: \$($MERGE_CMD 7 --squash)
EOF")
if denied "$out"; then fail "#2053 a merge in a quoted heredoc body, which is text, was refused: $out"; else pass; fi
rm -rf "$dir"

dir=$(make_repo with-tool "$GREEN")
out=$(run_hook "$dir" "venv/bin/python tools/wait_for_checks.py 7 --merge")
if denied "$out"; then fail "the gate refused PET's own pinned tool: $out"; else pass; fi
rm -rf "$dir"
dir=$(make_repo with-npm-tool "$GREEN")
out=$(run_hook "$dir" "npm run merge -- 7")
if denied "$out"; then fail "the gate refused the merge route it tells people to use: $out"; else pass; fi
rm -rf "$dir"

own_list=$(grep -nE '^[^#]*\[ -f "(tools|\.github|scripts)/' "$(dirname "$HOOK")/block-red-merge.sh" || true)
if [ -n "$own_list" ]; then
  fail "the gate tests for a merge tool's file itself instead of asking the declaration: $own_list"
else pass; fi
if grep -q 'mt_pinned_tool' "$(dirname "$HOOK")/block-red-merge.sh"; then pass; else
  fail "the gate does not read the shared tool declaration"; fi

echo "block-red-merge: the repository the merge names, not the session's folder (#463)"

two_repos SUCCESS
out=$(GH_COMPARE_JSON='{"status":"diverged","ahead_by":2,"behind_by":3}' run_hook "$dir" "gh pr -R other/repo merge 7 -s -d --match-head-commit $HEAD_SHA")
if denied "$out" && holds "$out" "merge-when-ready.sh 7 --repo other/repo --squash --delete-branch ."; then pass; else fail "#1351 the hint drops the method and delete of a merge with -R before merge: $out"; fi
rm -rf "$dir"

for form in "--repo other/repo" "-R other/repo" "--repo=other/repo"; do
  two_repos SUCCESS
  out=$(run_hook "$dir" "gh pr merge 7 $form $PIN")
  if denied "$out"; then fail "a green pull request named by [$form] was refused: $out"; else pass; fi
  if asked_about "pr view 7 --repo other/repo"; then pass; else
    fail "[$form] did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
  fi
  rm -rf "$dir"
done

two_repos FAILURE
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "a red pull request named by --repo was not refused as red: $out"
fi
rm -rf "$dir"

named="GH_REPO=other/repo command {gh,pr} merge 7 $PIN"
two_repos FAILURE
out=$(run_hook "$dir" "$named")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "#5128 a red pull request named by GH_REPO in front of a gh in braces was not refused as red: $out"
fi
if asked_about "other/repo"; then pass; else
  fail "#5128 GH_REPO in front of a gh in braces did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
fi
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "$named")
if denied "$out"; then fail "#5128 control: a green pull request named by GH_REPO in front of a gh in braces was refused: $out"; else pass; fi
rm -rf "$dir"
named="GH_REPO=other/repo {command,-p} {gh,pr} merge 7 $PIN"
two_repos FAILURE
out=$(run_hook "$dir" "$named")
if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
  fail "#5128 a red pull request named by GH_REPO in front of a runner and a gh in braces was not refused as red: $out"
fi
if asked_about "other/repo"; then pass; else
  fail "#5128 GH_REPO in front of a runner and a gh in braces did not make the gate ask gh about other/repo: $(cat "$GH_CALL_LOG")"
fi
rm -rf "$dir"
two_repos SUCCESS
out=$(run_hook "$dir" "$named")
if denied "$out"; then fail "#5128 control: a green pull request named by GH_REPO in front of a runner and a gh in braces was refused: $out"; else pass; fi
rm -rf "$dir"
for worded in "gh {--repo,other/repo} pr merge 7 $PIN" "gh pr {merge,7} --repo other/repo $PIN" \
              "gh {pr,merge,7} {--repo,other/repo} $PIN"; do
  two_repos FAILURE
  out=$(run_hook "$dir" "$worded")
  if denied "$out" && holds "$out" "is not green: tests=FAILURE"; then pass; else
    fail "#5178 a red pull request whose repository or number the braces make was not refused as red: $worded: $out"
  fi
  if asked_about "other/repo"; then pass; else
    fail "#5178 a repository the braces make did not make the gate ask gh about other/repo: $worded: $(cat "$GH_CALL_LOG")"
  fi
  rm -rf "$dir"
done
two_repos SUCCESS
for worded in "gh pr merge 7 {--repo,other/repo} $PIN" "gh pr merge {7,--repo,other/repo} $PIN"; do
  out=$(run_hook "$dir" "$worded")
  if denied "$out"; then pass; else fail "#5178 a merge refused for the command as typed was allowed once its braces were written out: $worded"; fi
done
out=$(run_hook "$dir" "gh pr {merge,7} --repo other/repo $PIN")
if denied "$out"; then fail "#5178 control: a green pull request merged by a subcommand the braces make was refused: $out"; else pass; fi
rm -rf "$dir"

two_repos SUCCESS
out=$(run_hook "$dir" "H=\$(echo 7) ; cd $dir/other && gh pr merge 7 $PIN")
if denied "$out"; then fail "a green merge behind a cd after an assignment was refused: $out"; else pass; fi
out=$(run_hook "$dir" "cd ../other && gh pr merge 7 $PIN")
if denied "$out"; then fail "a green merge behind a relative cd was refused: $out"; else pass; fi
rm -rf "$dir"

two_repos SUCCESS
out=$(run_hook "$dir" "gh pr merge 7 --repo nobody/there $PIN")
if denied "$out"; then pass; else fail "a pull request that does not exist was allowed to merge: $out"; fi
if says "$out" "no pull request #7 was found in nobody/there"; then pass; else
  fail "the not found refusal does not say so, naming the repository searched: $out"
fi
if holds "$out" "Cannot verify CI" || holds "$out" "ALLOW_RED_MERGE"; then
  fail "the not found refusal reads as an unconfirmed verdict or offers the override: $out"
else pass; fi
out=$(run_hook "$dir" "gh pr merge 7 $PIN")
if denied "$out" && says "$out" "no pull request #7 was found in acme/widget"; then pass; else
  fail "the not found refusal from the session folder does not name acme/widget: $out"
fi
rm -rf "$dir"

two_repos SUCCESS
out=$(GH_OFFLINE=1 run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "Cannot verify CI" && holds "$out" "other/repo"; then pass; else
  fail "gh failing to answer was not refused as unverifiable, naming the repository: $out"
fi
if says "$out" "was found in"; then fail "a gh failure was reported as the pull request not existing: $out"; else pass; fi
rm -rf "$dir"

two_repos SUCCESS
mkdir -p "$dir/remote/repos/other/repo/contents/tools"
: > "$dir/remote/repos/other/repo/contents/tools/wait_for_checks.py"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && holds "$out" "wait_for_checks.py 7 --merge"; then pass; else
  fail "a merge named by --repo skipped that repository's own merge tool: $out"
fi
rm -rf "$dir"
two_repos SUCCESS
mkdir -p "$dir/repo/tools"; : > "$dir/repo/tools/wait_for_checks.py"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out"; then fail "the session folder's merge tool was demanded for another repository: $out"; else pass; fi
rm -rf "$dir"
two_repos SUCCESS
out=$(GH_API_BROKEN=1 run_hook "$dir" "gh pr merge 7 --repo other/repo $PIN")
if denied "$out" && says "$out" "could not tell whether other/repo"; then pass; else
  fail "an unreadable tool probe did not refuse in its own words: $out"
fi
rm -rf "$dir"

two_repos none
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo --squash")
if denied "$out"; then fail "a named repository with no workflows was blocked for having no checks: $out"; else pass; fi
mkdir -p "$dir/remote/repos/other/repo/contents/.github"
: > "$dir/remote/repos/other/repo/contents/.github/workflows"
out=$(run_hook "$dir" "gh pr merge 7 --repo other/repo --squash")
if denied "$out" && holds "$out" "other/repo"; then pass; else
  fail "a named repository that has workflows was merged with no checks: $out"
fi
rm -rf "$dir"
unset FIXTURE GH_CALL_LOG

echo "block-red-merge: the reader the shared library needs (#475)"

nopython_bin() {  # $1 = a fixture dir holding bin/gh ; prints a bin directory with no python3
  local out="$1/nopython" t p
  mkdir -p "$out"
  for t in bash sh git jq grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm; do
    p="$(command -v "$t" 2>/dev/null)"
    [ -n "$p" ] && [ "$p" != "$1/bin/$t" ] && ln -s "$p" "$out/$t" 2>/dev/null
  done
  ln -s "$1/bin/gh" "$out/gh" 2>/dev/null
  printf '%s' "$out"
}

dir=$(make_repo without-tool "$GREEN")
nopy="$(nopython_bin "$dir")"
if PATH="$nopy" bash -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so this case measures nothing"
else pass; fi
out=$(printf '{"tool_input":{"command":%s},"cwd":%s}' \
  "$(printf '%s' "gh pr merge 7 --squash --match-head-commit $HEAD_SHA" \
     | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
  "$(printf '%s' "$dir/repo" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" \
  | (cd "$dir/repo" && PATH="$nopy" bash "$HOOK"))
if denied "$out"; then pass; else
  fail "with no python3 the gate merged a pull request it could not identify: $out"; fi
if says "$out" "python3"; then pass; else
  fail "the refusal does not name the reader that is missing: $out"; fi
if says "$out" "was found in"; then
  fail "the missing reader was reported as the pull request not existing: $out"; else pass; fi
if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the control case refused a green pinned merge, so the case above proves nothing"
else pass; fi
rm -rf "$dir"

echo "block-red-merge: the reader the PAYLOAD needs (#480)"

dir=$(make_repo without-tool "$GREEN")
noread="$(bin_without "$dir" jq python3)"
if PATH="$noread" bash -c 'command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a jq or a python3, so these cases measure nothing"
else pass; fi

run_hook_on "$dir" "$noread" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
if [ "$NOREAD_RC" -eq 2 ]; then pass; else
  fail "with no payload reader at all the gate allowed the merge (rc=$NOREAD_RC): $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "jq"; then pass; else
  fail "the refusal does not name jq, which is one of the two readers that is missing: $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "python3"; then pass; else
  fail "the refusal does not name python3, the other reader it would have accepted: $NOREAD_OUT"; fi

run_hook_on "$dir" "$noread" "ls -la"
if [ "$NOREAD_RC" -eq 0 ] && [ -z "$NOREAD_OUT" ]; then pass; else
  fail "an ordinary command was refused because the payload could not be read (rc=$NOREAD_RC): $NOREAD_OUT"; fi

run_hook_on "$dir" "$noread" "ALLOW_RED_MERGE=1 gh pr merge 7 --squash"
if [ "$NOREAD_RC" -eq 0 ] && says "$NOREAD_OUT" "could not be checked"; then pass; else
  fail "the visible override did not clear the unreadable payload refusal, saying what went unchecked (rc=$NOREAD_RC): $NOREAD_OUT"; fi

nojq="$(bin_without "$dir" jq)"
if PATH="$nojq" bash -c 'command -v jq >/dev/null 2>&1'; then
  fail "the bare directory still reaches a jq, so this case measures nothing"
else pass; fi
if PATH="$nojq" bash -c 'command -v python3 >/dev/null 2>&1'; then pass; else
  fail "the bare directory has no python3 either, so this case cannot separate the two"; fi
run_hook_on "$dir" "$nojq" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA"
if [ "$NOREAD_RC" -eq 2 ]; then pass; else
  fail "with no jq the gate allowed the merge (rc=$NOREAD_RC): $NOREAD_OUT"; fi
if says "$NOREAD_OUT" "jq"; then pass; else
  fail "the refusal does not name jq: $NOREAD_OUT"; fi

if denied "$(run_hook "$dir" "gh pr merge 7 --squash --match-head-commit $HEAD_SHA")"; then
  fail "the control case refused a green pinned merge, so the cases above prove nothing"
else pass; fi
rm -rf "$dir"

brm_result
