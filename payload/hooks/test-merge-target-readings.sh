#!/usr/bin/env bash
#
# test-merge-target-readings.sh: lib/merge-target.sh reading GitHub (mt_pr_view, the transient
# and final answers, every page of the workflow runs, what gh said, the pin a merge names), then
# the push library's reading of a command, in every position the shell has (#1040, #3252).
#
# test-merge-target.sh held every check of lib/merge-target.sh until it took 607 s and 606 s in two
# merge runs on 2026-12-14, over the 600 s cost ceiling run-all-tests.sh holds every suite to
# (#3575). Its checks are now five suites, each a share dealt by measured cost (claude-config#5172):
# test-merge-target.sh, -commands, -address, -readings and -documents. Every check is as it was, and
# lib/merge-target-harness.sh, which every one of them sources, says which holds what.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The world every suite of lib/merge-target.sh runs it in: the library, the counters, MERGE and the
# result line (lib/merge-target-harness.sh).
. "$HOOK_DIR/lib/merge-target-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-target-harness.sh is missing, so there is no world to run the library in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "merge-target: mt_pr_view asks for the other accounts only when the active one cannot answer (claude-config#1014)"
# `gh auth status` checks every logged in account's token with a request each (3 on the personal
# MacBook, measured 2026-10-09), and merge-when-ready.sh reads the pull request every minute, so
# listing the accounts before the active one has even been tried spent them on every look.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s|%s\n' "${GH_TOKEN:-active}" "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth status"*) printf 'Logged in to github.com account other1 (keyring)\n' ;;
  "auth token -u other1") printf 'tok-other1\n' ;;
  "pr view"*)
    if [ -z "${GH_TOKEN:-}" ] && [ -e "$MT_GH_ACTIVE_FAILS" ]; then echo "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" >&2; exit 1; fi
    printf '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}\n' ;;
  *) exit 3 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_GH_ACTIVE_FAILS="$ghstub/active-fails"
: > "$MT_GH_LOG"
got="$(PATH="$ghstub:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget)"
eq "$(printf '%s' "$got" | jq -r '.found')" "true" "the active account's answer is used"
eq "$(grep -c 'pr view' "$MT_GH_LOG")" "1" "the stub gh was asked for the pull request once"
eq "$(grep -c 'auth status' "$MT_GH_LOG")" "0" "and the other accounts are never listed when the active one answers"
: > "$MT_GH_LOG"; : > "$MT_GH_ACTIVE_FAILS"
got="$(PATH="$ghstub:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget)"
eq "$(printf '%s' "$got" | jq -r '.found, .account' | tr '\n' ' ')" "true other1 " "when the active account cannot see it, another account's answer is used"
eq "$(grep -c 'auth status' "$MT_GH_LOG")" "1" "and the accounts are listed once, after the active one failed"
eq "$(grep -c '^tok-other1|pr view' "$MT_GH_LOG")" "1" "and the pull request is asked again with that account's token"
# Under set -u, as merge-when-ready.sh runs it, with no other account to try: a clean "not found",
# never a shell error about an empty list (L486).
cat > "$ghstub/gh-none" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "auth status"*) exit 1 ;;
  *) echo "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" >&2; exit 1 ;;
esac
EOS
mkdir -p "$ghstub/none"; mv "$ghstub/gh-none" "$ghstub/none/gh"; chmod +x "$ghstub/none/gh"
got="$(set -u; PATH="$ghstub/none:$PATH" mt_pr_view 7 "number,state,url" acme/widget acme/widget 2>&1)"
eq "$(printf '%s' "$got" | jq -r '.found, .notFound' 2>/dev/null | tr '\n' ' ')" "false true " "under set -u with no other account, it answers not found rather than failing"
rm -rf "$ghstub"

echo "merge-target: mt_pr_view asks other accounts only when the answer can mean the repository is hidden (claude-config#1173)"
# "no pull requests found for branch" and "Could not resolve to a PullRequest" are answers GitHub
# can only give about a repository the account CAN see, so no other account can change them, and
# asking each one cost about 2 s per read (8 samples, 2026-10-13). "Could not resolve to a
# Repository" and a 404 are what a repository only another account can see looks like (measured
# 2026-08-30 on nursedexapp/nursedex), so those still go on to the other accounts. The active
# account's error text below is gh's own, captured from the real gh on 2026-10-13.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s|%s\n' "${GH_TOKEN:-active}" "$*" >> "$MT_GH_LOG"
case "$*" in
  "auth status"*) printf 'Logged in to github.com account other1 (keyring)\n' ;;
  "auth token -u other1") printf 'tok-other1\n' ;;
  "pr view"*)
    if [ -z "${GH_TOKEN:-}" ]; then cat "$MT_GH_ACTIVE_ERR" >&2; exit 1; fi
    if [ -s "$MT_GH_OTHER_ERR" ]; then cat "$MT_GH_OTHER_ERR" >&2; exit 1; fi
    printf '{"number":7,"state":"OPEN","url":"https://github.com/acme/widget/pull/7"}\n' ;;
  *) exit 3 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log" MT_GH_ACTIVE_ERR="$ghstub/active-err" MT_GH_OTHER_ERR="$ghstub/other-err"
# One row per answer: the active account's error, then whether the other accounts are asked.
while IFS='|' read -r want_others active_err; do
  : > "$MT_GH_LOG"; : > "$MT_GH_OTHER_ERR"
  printf '%s\n' "$active_err" > "$MT_GH_ACTIVE_ERR"
  got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
  asked="$(grep -c 'auth status' "$MT_GH_LOG")"
  if [ "$want_others" = final ]; then
    eq "$asked" "0" "[$active_err] is final: the other accounts are not listed"
    eq "$(grep -c '^tok-' "$MT_GH_LOG")" "0" "[$active_err] is final: no other account's token asks again"
    eq "$(printf '%s' "$got" | jq -r '[.found, .notFound, .error, .wrongRepo] | map(tostring) | join(" ")')" "false true  " "[$active_err] answers not found, with no error"
  else
    eq "$asked" "1" "[$active_err] can mean the repository is hidden: the other accounts are listed"
    eq "$(printf '%s' "$got" | jq -r '.found, .account' | tr '\n' ' ')" "true other1 " "[$active_err] and the account that can see it answers"
  fi
done <<'ROWS'
final|no pull requests found for branch "fix/1173-no-pr-yet"
final|GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)
others|GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)
others|gh: Not Found (HTTP 404)
others|Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host
ROWS
# Failure paths. The active account cannot see the repository and the other account's read fails in
# transit: not found must not be claimed, because nobody who could see the repository answered.
: > "$MT_GH_LOG"
printf '%s\n' "GraphQL: Could not resolve to a Repository with the name 'acme/widget'. (repository)" > "$MT_GH_ACTIVE_ERR"
printf '%s\n' 'Post "https://api.github.com/graphql": read: connection reset by peer' > "$MT_GH_OTHER_ERR"
got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
eq "$(printf '%s' "$got" | jq -r '[.found, .notFound] | map(tostring) | join(" ")')" "false false" "a hidden repository whose other account then fails is not reported as not found"
eq "$(printf '%s' "$got" | jq -r '.error')" 'Post "https://api.github.com/graphql": read: connection reset by peer' "and it carries the other account's error"
# And the other way round: the active account's transport failure is never final, and another
# account's "no pull requests found" ends the walk there, still not claiming not found, because the
# active account's failure is unexplained.
: > "$MT_GH_LOG"
printf '%s\n' 'Post "https://api.github.com/graphql": read: connection reset by peer' > "$MT_GH_ACTIVE_ERR"
printf '%s\n' 'no pull requests found for branch "fix/1173-no-pr-yet"' > "$MT_GH_OTHER_ERR"
got="$(PATH="$ghstub:$PATH" mt_pr_view "" "number,state,url" acme/widget "")"
eq "$(printf '%s' "$got" | jq -r '[.found, .notFound] | map(tostring) | join(" ")')" "false false" "an unexplained failure from the active account still keeps not found from being claimed"
rm -rf "$ghstub"

echo "merge-target: mt_gh_transient tells a GitHub that did not answer from one that refused (claude-config#1061)"

# Worth asking again: the transport failed, or GitHub's own server did. The first two are the
# errors measured on 2026-10-09 reading the compare, word for word as gh printed them.
for e in \
  'Get "https://api.github.com/repos/a/b/compare/main...x": net/http: TLS handshake timeout' \
  'Get "https://api.github.com/repos/a/b/compare/main...x": read tcp 10.0.0.2:51234->140.82.112.6:443: read: connection reset by peer' \
  'Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host' \
  'read tcp 10.0.0.2:51234->140.82.112.6:443: i/o timeout' \
  'Post "https://api.github.com/graphql": EOF' \
  'HTTP 502: Bad Gateway (https://api.github.com/graphql)' \
  'gh: Server Error (HTTP 500)' \
  'HTTP 503: Service Unavailable' \
  'GraphQL: Something went wrong while executing your query. Please include `ABCD:1234` when reporting this issue.'; do
  if mt_gh_transient "$e"; then pass; else fail "a transport or server failure was not worth asking again: $e"; fi
done
# Believed the first time: GitHub answered, and the answer was no. Unknown is never retried (L35).
for e in \
  'gh: Not Found (HTTP 404)' \
  'GraphQL: Could not resolve to a PullRequest with the number of 7. (repository.pullRequest)' \
  'HTTP 401: Bad credentials (https://api.github.com/graphql)' \
  'GraphQL: Pull request is not mergeable (mergePullRequest)' \
  'gh: Validation Failed (HTTP 422)' \
  'gh printed nothing' \
  ''; do
  if mt_gh_transient "$e"; then fail "an answer GitHub gave was treated as worth asking again: [$e]"; else pass; fi
done

echo "merge-target: mt_unfinished_runs reads every page of a commit's workflow runs (claude-config#1087)"
# gh api --paginate prints one object per page, so an unfinished run on the second page must still
# be seen, and an answer that is not the list is not an empty one.
ghstub="$(mktemp -d "${TMPDIR:-/tmp}/mt-ghstub.XXXXXX")"
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$MT_RUNS_MODE" in
  pages) printf '%s\n' '{"total_count":2,"workflow_runs":[{"name":"Fast","status":"completed"}]}' '{"total_count":2,"workflow_runs":[{"name":"CI","status":"pending"}]}' ;;
  done) printf '%s\n' '{"total_count":1,"workflow_runs":[{"name":"CI","status":"completed"}]}' ;;
  failed) printf '%s\n' '{"total_count":3,"workflow_runs":[{"id":41,"name":"tests","status":"completed","conclusion":"failure","run_attempt":1},{"id":42,"name":"lint","status":"completed","conclusion":"success","run_attempt":1}]}' '{"total_count":3,"workflow_runs":[{"id":43,"name":"tests","status":"completed","conclusion":"failure","run_attempt":2}]}' ;;
  junk) printf '%s\n' '{"message":"Not Found"}' ;;
  empty) ;;
  reset) echo 'read tcp 10.0.0.2:1->140.82.112.6:443: read: connection reset by peer' >&2; exit 1 ;;
  forbidden) echo 'gh: Resource not accessible by integration (HTTP 403)' >&2; exit 1 ;;
esac
EOS
chmod +x "$ghstub/gh"
export MT_GH_LOG="$ghstub/log"
for mode in pages done failed junk empty reset forbidden; do
  : > "$MT_GH_LOG"
  MT_RUNS_MODE="$mode" PATH="$ghstub:$PATH" mt_unfinished_runs acme/widget abc123 ""; rc=$?
  case "$mode" in
    pages) eq "$rc|$MT_RUNS_PENDING" "0|CI (pending)" "an unfinished run on the second page is seen" ;;
    done) eq "$rc|$MT_RUNS_PENDING|$MT_RUNS_FAILED" "0||" "every run finished reads as nothing pending and nothing failed" ;;
    # The completed failed runs, from every page, as id, attempt and name (claude-config#2537).
    failed) eq "$rc|$MT_RUNS_PENDING|$MT_RUNS_FAILED" "0||41	1	tests
43	2	tests" "every completed failed run is listed with its attempt, and no other" ;;
    junk) eq "$rc" "1" "an answer that is not a list of runs is a failed read, not an empty list" ;;
    empty) eq "$rc" "1" "no answer at all is a failed read, not an empty list" ;;
    reset) eq "$rc" "$MT_CONNECT_RC" "a reset connection is asked again, as the connection lost (#1735)" ;;
    forbidden) eq "$rc|$MT_RUNS_ERR" "1|gh: Resource not accessible by integration (HTTP 403)" "a refusal is believed, with GitHub's words" ;;
  esac
done
: > "$MT_GH_LOG"
eq "$(MT_RUNS_MODE=done PATH="$ghstub:$PATH" mt_unfinished_runs acme/widget abc123 "" ; cat "$MT_GH_LOG")" "api repos/acme/widget/actions/runs?head_sha=abc123&per_page=100 --paginate" "asked about that commit, every page"

echo "merge-target: mt_remote_path says what gh said, so a dropped connection can be asked again (claude-config#1096)"
# It printed only present, absent or unknown, so a caller could not tell a dropped connection from a
# refusal and refused on the first. Now it is a reader: 0 answered, 2 transient, MT_CONNECT_RC when
# the network to GitHub failed (#1735), 1 anything else.
cat > "$ghstub/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MT_GH_LOG"
case "$MT_PATH_MODE" in
  present) echo '{}' ;;
  absent) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  timeout) echo 'Get "https://api.github.com/repos/acme/widget/contents/x": net/http: TLS handshake timeout' >&2; exit 1 ;;
  forbidden) echo 'gh: Resource not accessible by integration (HTTP 403)' >&2; exit 1 ;;
  silent) exit 1 ;;
  chatty) { echo; echo 'gh: Resource not accessible by integration (HTTP 403)'; awk 'BEGIN { for (i = 1; i <= 20000; i++) print "more detail " i }'; } >&2; exit 1 ;;
esac
EOS
chmod +x "$ghstub/gh"
for mode in present absent timeout forbidden silent chatty; do
  MT_PATH_MODE="$mode" PATH="$ghstub:$PATH" mt_remote_path acme/widget tools/x ""; rc=$?
  case "$mode" in
    present) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "0|present|" "a path that is there is present" ;;
    absent) eq "$rc|$MT_REMOTE_STATE" "0|absent" "gh's own 404 is an answer: absent" ;;
    timeout) eq "$rc|$MT_REMOTE_STATE" "$MT_CONNECT_RC|unknown" "a TLS handshake timeout is unknown and asked again, as the connection (#1735)" ;;
    forbidden) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a refusal is unknown, believed at once, with GitHub's words" ;;
    silent) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh exited 1" "a failure gh says nothing about is unknown and not asked again" ;;
    # Its first non blank line, read from an error text far past a pipe buffer: the reader keeps
    # that line and reads on to the end rather than leaving at it (claude-config#1042, L183).
    chatty) eq "$rc|$MT_REMOTE_STATE|$MT_REMOTE_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a long error is reported by its first non blank line" ;;
  esac
done

echo "merge-target: mt_api_read keeps what GitHub answered, read by mt_remote_path's rule (claude-config#1529)"
# The merge check reads files, comments and a compare from GitHub, and needs their CONTENT, which
# mt_remote_path throws away. One reader under both, so which answers count as absent and which are
# asked again cannot drift between them (L370).
export MT_GH_LOG="$ghstub/log"
api_out="$ghstub/answer"
for mode in present absent timeout forbidden; do
  : > "$MT_GH_LOG"; printf 'stale' > "$api_out"
  MT_PATH_MODE="$mode" PATH="$ghstub:$PATH" mt_api_read "$api_out" "" -H "Accept: application/vnd.github.raw" "repos/acme/widget/contents/x?ref=abc"; rc=$?
  case "$mode" in
    present) eq "$rc|$MT_READ_STATE|$MT_READ_ERR|$(cat "$api_out")" "0|ok||{}" "an answer lands in the file named" ;;
    absent) eq "$rc|$MT_READ_STATE" "0|absent" "gh's own 404 is an answer: absent" ;;
    timeout) eq "$rc|$MT_READ_STATE" "$MT_CONNECT_RC|unknown" "a TLS handshake timeout is asked again, as the connection (#1735)" ;;
    forbidden) eq "$rc|$MT_READ_STATE|$MT_READ_ERR" "1|unknown|gh: Resource not accessible by integration (HTTP 403)" "a refusal is believed, in GitHub's words" ;;
  esac
done
eq "$(cat "$MT_GH_LOG")" "api -H Accept: application/vnd.github.raw repos/acme/widget/contents/x?ref=abc" "every argument reaches gh api as given"
rm -rf "$ghstub"

echo "merge-target: mt_merge_pin, the one reading of the commit a merge pins (claude-config#1529)"
# block-red-merge.sh read the pin inline; the verification merge check needs the same answer, and a
# second reading is how a flag after a pipe came to count in one gate and not the other (#382, L613).
pin_of(){ ( mt_api_merge_untold "$1" >/dev/null 2>&1; mt_merge_pin "$1"; printf '%s|%s' "$MT_PIN_SHA" "${MT_PIN_BOUNDS:+found}" ); }
eq "$(pin_of "$MERGE 7 --squash --match-head-commit abc123")" "abc123|found" "a pin on the merge itself"
eq "$(pin_of "$MERGE 7 --squash --match-head-commit=abc123")" "abc123|found" "a pin written with ="
eq "$(pin_of "$MERGE 7 --squash")" "|found" "no pin"
eq "$(pin_of "$MERGE 7 --squash 2>&1 | cat --match-head-commit abc123")" "|found" "a flag after a pipe pins nothing"
eq "$(pin_of "gh api -X PUT repos/acme/widget/pulls/7/merge -f sha=abc123")" "abc123|" "the REST merge's sha="
pin_cmd="$MERGE 7 --squash"
mt_api_merge_untold "$pin_cmd" >/dev/null 2>&1; mt_merge_pin "$pin_cmd 2>&1 | tail -1"
eq "$MT_PIN_INV_END" "${#pin_cmd}" "where the invocation ends, for a suggestion that puts the flag on it"


echo "merge-target: a gate run by merge-when-ready.sh takes its read budget from it (claude-config#1615)"
# A typed merge's gate is killed by the harness at its timeout, so it keeps a budget well inside it;
# the same gate asked by merge-when-ready.sh runs under no such timeout, and on 2026-10-23, at a load
# average of 342, its 15 seconds were spent before it could read areas.json, twice.
eq "$(mt_gate_read_budget "" 15)" "15" "a gate's own budget when nothing names another"
eq "$(MT_GATE_READ_BUDGET_SECONDS=90 mt_gate_read_budget "" 15)" "90" "the budget merge-when-ready.sh hands it"
eq "$(MT_GATE_READ_BUDGET_SECONDS=90 mt_gate_read_budget 3 15)" "3" "a test's own setting wins"
eq "$(MT_GATE_READ_BUDGET_SECONDS=lots mt_gate_read_budget "" 15)" "15" "a budget that is not a number is not believed"

echo "merge-target: the push library's reading, not one of its own (claude-config#1040)"
# This file read commands with its own pair, a bash heredoc stripper then a python segment cutter,
# beside the reader lib/push-scope.sh uses, and two readers of one command drift (L613, L370): the
# stripper had a blind spot the push reader did not, and neither knew what the other did with a
# comment, a pipe or a substitution. It reads ps__read's records now, so the answers below are the
# ones it gave before the switch, measured on main on 2026-10-12, except where a line says it is a
# deliberate change and why.
#   answer  = "<is a gh merge> <merges by any route> pr=<number> repo=<--repo or link>"
corpus_answer() {
  local a=n b=n
  mt_is_pr_merge "$1" && a=y
  mt_runs_merge "$1" && b=y
  printf '%s %s pr=%s repo=%s' "$a" "$b" "$(mt_pr_number "$1")" "$(mt_repo_flag "$1")"
}
same() {  # same <answer> <command>
  eq "$(corpus_answer "$2")" "$1" "#1040 the same answer after the switch: $(printf '%s' "$2" | tr '\n' '~')"
}
same "y y pr=7 repo=" "$MERGE 7 --squash"
same "y y pr=7 repo=" "cd /tmp && $MERGE 7"
same "n n pr= repo=" "gh pr view 7"
same "y y pr=42 repo=" "GH_TOKEN=abc $MERGE 42"
same "y y pr=7 repo=" "GH_TOKEN=\$(gh auth token -u x; true) $MERGE 7"
same "y y pr=7 repo=acme/widget" "GH_TOKEN=\"\$(gh auth token -u x)\" $MERGE 7 --repo acme/widget"
same "y y pr=42 repo=" "git fetch origin ; $MERGE 42"
same "y y pr=42 repo=" "/opt/homebrew/bin/$MERGE 42"
same "n n pr= repo=" "echo \"$MERGE 7\""
same "n n pr= repo=" "echo '$MERGE 7; done'"
same "n n pr= repo=" "cat <<EOF"$'\n'"$MERGE 7"$'\n'"EOF"
same "y y pr=8 repo=" "cat <<'EOF'"$'\n'"don't; $MERGE 7"$'\n'"EOF"$'\n'"$MERGE 8"
same "n n pr= repo=" "gh issue create --body \"run $MERGE 5 later\""
same "y y pr=123 repo=cli/cli" "$MERGE https://github.com/cli/cli/pull/123 --squash"
same "y y pr=7 repo=danwright32/claude-config" "$MERGE 7 --repo danwright32/claude-config --squash --delete-branch"
same "y y pr=7 repo=" "$MERGE --match-head-commit abc123 7"
same "y y pr=9 repo=" "$MERGE --body 42 9"
same "n y pr=680 repo=" "npm run merge -- 680"
same "n n pr= repo=" "npm run merge-ready 680"
same "n y pr=77 repo=" "venv/bin/python tools/wait_for_checks.py 77 --merge"
same "n n pr= repo=" "python3 tools/wait_for_checks.py 77"
same "n y pr=12 repo=" "\$PY tools/wait_for_checks.py 12 --merge"
same "n y pr=31 repo=" "./scripts/merge-when-green.sh 31"
same "y y pr=7 repo=" "$MERGE 7 && echo merged"
same "y y pr=7 repo=" "$MERGE 7 | tee log"
same "y y pr=7 repo=" "(cd /tmp && $MERGE 7)"
same "y y pr=7 repo=" "echo hi # ; $MERGE 7"
same "n n pr= repo=" "# $MERGE 7"
same "y y pr=7 repo=" "$MERGE 7; $MERGE 8"
same "y y pr=1 repo=" "cd /a && $MERGE 1; cd /b && $MERGE 2"
same "y y pr=7 repo=" "PR_REVIEW_READ=abcdef $MERGE 7"
same "y y pr=4 repo=" "echo \$'it\\'s'; $MERGE 4"
same "n n pr= repo=" "git commit -m \"merge the thing\" && git push"
same "y y pr=7 repo=" "echo don't; $MERGE 7"
eq "$(mt_presented_read_key "PR_REVIEW_READ=abcdef $MERGE 7" mt_runs_merge)" "abcdef" "#1040 the read key in front of a merge is still read"
eq "$(mt_presented_read_key "PR_REVIEW_READ=abcdef echo; $MERGE 7" mt_runs_merge)" "" "#1040 and one in front of another command is still not"
# Deliberate changes, each the shell's own reading, which the bash cut got wrong:
#   a merge the shell runs after a pipe, inside a subshell or inside a command substitution was not
#   seen at all, so no merge gate judged it;
same "y y pr=7 repo=" "echo x | $MERGE 7"
same "y y pr=7 repo=" "($MERGE 7)"
same "y y pr=7 repo=" "X=\$($MERGE 7)"
#   a merge behind a reserved word (then, do, {, !, time) or behind rtk was read by its first three
#   whitespace words, `then gh pr`, so it was no merge to any merge gate (the next section);
same "y y pr=9 repo=" "rtk $MERGE 9 --squash"
same "y y pr=7 repo=" "if true; then $MERGE 7; fi"
same "y y pr=7 repo=" "{ $MERGE 7; }"
#   and a command that runs no merge names no pull request: the number used to be read from the
#   whole command when no command was a merge, which with no heredoc stripper left would read a
#   number out of a heredoc body (this line, unchanged from main, is that guard).
same "n n pr= repo=" "cat <<EOF"$'\n'"$MERGE 7"$'\n'"EOF"$'\n'"echo merged"

echo "merge-target: a merge in every command position the shell has (claude-config#1040)"
# The merge head reader took the first three whitespace words of each command, so the words that only
# open or continue a compound command (then, do, else, {, !, time) or rtk in front stood where gh
# should, and the merge walked past every merge gate. It now reads each command from its command
# name on, past those words and any leading assignments, from the one reading (ps__read).
for w in "if true; then $MERGE 7 --squash; fi" \
         "if true; then"$'\n'"  $MERGE 7 --squash"$'\n'"fi" \
         "{ $MERGE 7 --squash; }" \
         "( $MERGE 7 --squash )" \
         "while false; do $MERGE 7; done" \
         "! $MERGE 7" \
         "time $MERGE 7" \
         "rtk $MERGE 7 --squash" \
         "/usr/local/bin/rtk $MERGE 7" \
         "GH_TOKEN=abc $MERGE 7" \
         "if true; then GH_TOKEN=\$(gh auth token -u x) $MERGE 7; fi" \
         "{ X=\"a b\" rtk $MERGE 7; }"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#1040 a merge in command position was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#1040 and it names its pull request: $(printf '%s' "$w" | tr '\n' '~')"
done
for w in "if true; then npm run merge -- 7; fi" "{ ./scripts/merge-when-green.sh 7; }" "then \$PY tools/wait_for_checks.py 7 --merge"; do
  if mt_runs_merge "$w"; then pass; else fail "#1040 a merge tool behind a reserved word was not read as a merge: $w"; fi
done
eq "$(mt_repo_flag "if true; then $MERGE 7 --repo acme/widget; fi")" "acme/widget" "#1040 the repository a merge behind then names"
eq "$(mt_presented_read_key "if true; then PR_REVIEW_READ=abc123 $MERGE 7; fi" mt_runs_merge)" "abc123" "#1040 a read key in front of a merge behind then"
# And words that only look like these stay arguments: a reserved word is one only where a command starts.
for w in "echo then $MERGE 7" "echo { $MERGE 7 }" "echo rtk $MERGE 7" "git commit -m \"then $MERGE 7\""; do
  if mt_runs_merge "$w"; then fail "#1040 a merge named in an argument was read as a merge: $w"; else pass; fi
done
# The same cost as before: a merge behind then is one reading, and no assignment split of its own.
CNT="$(mktemp -d "${TMPDIR:-/tmp}/mt-count.XXXXXXXX")"
mkdir -p "$CNT/bin"
printf '#!/bin/bash\nprintf "start\\n" >> "%s/log"\nexec "%s" "$@"\n' "$CNT" "$(command -v python3)" > "$CNT/bin/python3"
chmod +x "$CNT/bin/python3"
PATH="$CNT/bin:$PATH" bash -c '. "$1"; mt_runs_merge "$2"; mt_presented_read_key "$2" mt_runs_merge' _ "$HOOK_DIR/lib/merge-target.sh" "if true; then GH_TOKEN=x PR_REVIEW_READ=abc $MERGE 7; fi" >/dev/null
n="$( [ -f "$CNT/log" ] && wc -l < "$CNT/log" | tr -d ' ' || printf 0)"
eq "$n" "1" "#1040 a merge behind then and two assignments is read with one python start"
rm -rf "$CNT"

# One reading per command, counted in python3 starts rather than seconds (L224): the questions a
# merge gate asks of one merge, in one shell, start the reader once and the merge's own argument
# reader once per question that needs it (mt_pr_number, mt_repo_flag). Six on main.
CNT="$(mktemp -d "${TMPDIR:-/tmp}/mt-count.XXXXXXXX")"
mkdir -p "$CNT/bin"
printf '#!/bin/bash\nprintf "start\\n" >> "%s/log"\nexec "%s" "$@"\n' "$CNT" "$(command -v python3)" > "$CNT/bin/python3"
chmod +x "$CNT/bin/python3"
got="$(PATH="$CNT/bin:$PATH" bash -c '. "$1"; mt_is_pr_merge "$2" && mt_runs_merge "$2" && printf "%s|%s" "$(mt_pr_number "$2")" "$(mt_repo_flag "$2")"' _ "$HOOK_DIR/lib/merge-target.sh" "$MERGE 7 --repo acme/widget --squash")"
eq "$got" "7|acme/widget" "#1040 the counted questions are answered right"
n="$( [ -f "$CNT/log" ] && wc -l < "$CNT/log" | tr -d ' ' || printf 0)"
if [ "$n" -le 3 ] && [ "$n" -ge 1 ]; then pass; else fail "#1040 four questions of one merge started python $n times, wanted 1 to 3"; fi
rm -rf "$CNT"

# And no second reader can come back: this file never asks lib/shell-words.py for a reading of its
# own, only for the assignment split the push library has no use for, and the segment cutter it used
# is gone from the reader (L613: the component and the guard in one change).
own="$(grep -nE 'SHELL_WORDS"?[[:space:]]+(read|commands|words|gitdir|segments)' "$HOOK_DIR/lib/merge-target.sh")"
eq "$own" "" "#1040 merge-target.sh reads no command with a reader of its own"
eq "$(grep -c 'strip_heredocs' "$HOOK_DIR/lib/merge-target.sh")" "0" "#1040 and strips no heredoc of its own"
printf 'a; b' | python3 "$HOOK_DIR/lib/shell-words.py" segments >/dev/null 2>&1
eq "$?" "64" "#1040 the segment cutter is gone from the reader"

# mt_review_allowed hands an advisory allow over as one JSON object, built by lib/hook-notice.sh
# (claude-config#1906). With neither jq nor python3 it used to say it on stderr with exit 1, and the
# review gates that call it carry onFailure block, which refuses the call on exit 1: an allow would
# have become a refusal. With nothing on PATH it must still exit 0 with valid JSON, a newline in the
# verdict included.
ra_out="$(env PATH="/nonexistent-mt-path" AR_ADVISORY_LEAD="Advisory" "$BASH" -c '. "$0/lib/merge-target.sh"; mt_review_allowed pr-review-gate "Advisory, minor findings:
- one" ; echo "fell through"' "$HOOK_DIR" 2>/dev/null)"; ra_rc=$?
eq "$ra_rc" "0" "#1906 an advisory allow with no jq or python3 exits 0, not the 1 onFailure block refuses"
eq "$(printf '%s' "$ra_out" | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
    print(d["systemMessage"] == "pr-review-gate: Advisory, minor findings:\n- one", d["hookSpecificOutput"]["hookEventName"], d["hookSpecificOutput"]["additionalContext"] == d["systemMessage"])
except Exception as e:
    print("broken: %s" % e)')" "True PreToolUse True" "#1906 and prints one valid object, newline kept, for Dan and for the session"
# A clean allow is handed over the same way (#1924). It was printed plain, and a PreToolUse hook's
# plain stdout on exit 0 goes to the debug log, so "finished with 0 findings" and the allow that
# says a repeated finding was already answered ("Shown here so an answer that no longer holds can
# still be acted on") reached nobody, and a review that ran clean read exactly like one that never
# ran (L98).
ra_out="$(env AR_ADVISORY_LEAD="Advisory, minor findings:" "$BASH" -c '. "$0/lib/merge-target.sh"; mt_review_allowed pr-review-push-gate "The lessons review of x at abc1234 finished with 0 findings." ; echo "fell through"' "$HOOK_DIR" 2>/dev/null)"; ra_rc=$?
eq "$ra_rc" "0" "#1924 a clean allow exits 0"
eq "$(printf '%s' "$ra_out" | python3 -c 'import json, sys
try:
    d = json.load(sys.stdin)
    print(d["systemMessage"] == "pr-review-push-gate: The lessons review of x at abc1234 finished with 0 findings.", d["hookSpecificOutput"]["hookEventName"], d["hookSpecificOutput"]["additionalContext"] == d["systemMessage"])
except Exception as e:
    print("broken: %s" % e)')" "True PreToolUse True" "#1924 and is one object Dan sees as a systemMessage and the session reads, not plain stdout nobody sees"

echo "merge-target: a redirection glued to a word, and a function's body (claude-config#3252)"
# `gh>/dev/null pr merge 7` merges. The reader split on spaces only, so the merge question saw a
# program named gh>/dev/null, or a subcommand named 2>/dev/null or pr>/dev/null, and the first command
# of a function's body as a program named f(), and the merge walked past every merge gate.
for w in "gh>/dev/null pr merge 7 --squash" \
         "gh pr>/dev/null merge 7 --squash" \
         "gh pr merge>/dev/null 7 --squash" \
         "rtk>/dev/null gh pr merge 7" \
         "f() { gh pr merge 7 --squash; }; f" \
         "f() ( gh pr merge 7 --squash ); f"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3252 a merge was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3252 and it names its pull request: $w"
done
# A redirection among the merge's words (claude-config#3322). The shell takes it out wherever it
# stands, so each of these merges pull request 7. The selector cut `2>/dev/null` into a word 2, an
# operator and a target, so between gh and pr it read a subcommand named 2 and no pull request (the
# gates then judged the current branch's), and after merge it read pull request 2.
for w in "gh 2>/dev/null pr merge 7" \
         "gh pr 2>/dev/null merge 7" \
         "gh pr merge 2>/dev/null 7 --squash" \
         "gh pr merge 2> /dev/null 7 --squash" \
         "gh pr merge 9>&2 7" \
         "gh pr merge --squash > 5 7" \
         "gh pr merge 7 2>&1" \
         "rtk gh 2>/dev/null pr merge 7"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3322 a merge was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3322 and it names its pull request: $w"
done
# The same for a merge through the API: the endpoint is the first word that is no redirection.
for w in "gh api>/dev/null -X PUT repos/o/x/pulls/7/merge" \
         "gh api 2>/dev/null -X PUT repos/o/x/pulls/7/merge" \
         "gh api -X PUT 2> /dev/null repos/o/x/pulls/7/merge"; do
  if mt_is_pr_merge "$w" && mt_runs_merge "$w"; then pass; else fail "#3322 a merge through the API was not read as a merge: $w"; fi
  eq "$(mt_pr_number "$w")" "7" "#3322 and it names its pull request: $w"
done
# Controls: a quoted word that only looks like a redirection is a word. As a message it takes
# nothing after it with it, and as the pull request it is no number, so none is named.
eq "$(mt_pr_number "gh pr merge --body '>' 7")" "7" "#3322 control: a quoted > that is the body does not take the pull request for its target"
eq "$(mt_pr_number "gh pr merge '2>' 7")" "7" "#3322 control: a quoted 2> is a word, and the number after it is still the pull request"
eq "$(mt_pr_number "gh pr merge '>7'")" "" "#3322 control: a quoted >7 is no pull request number"
for w in "echo gh>/dev/null pr merge 7" "git commit -m 'gh>/dev/null pr merge 7'" "gh pr view>/dev/null 7 --json mergeable"; do
  if mt_runs_merge "$w"; then fail "#3252 control: a merge named in an argument, or a view, was read as a merge: $w"; else pass; fi
done

mt_harness_result
