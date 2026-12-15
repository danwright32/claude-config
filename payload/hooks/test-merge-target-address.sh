#!/usr/bin/env bash
#
# test-merge-target-address.sh: lib/merge-target.sh with no python3 to read a command, a merge
# through GraphQL whose pull request is a node GitHub resolves, and the address a gh api call is
# sent to (#4599), held to where the real gh sends each spelling.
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

echo "merge-target: the reader those two answers need (#475)"

# mt__merge_selector reads the merge's own arguments with python3, where mt_pr_number used to fall
# back to grep. On a machine with no python3 the number and the repository BOTH come back empty,
# and every gate then refuses while describing a pull request it could not find rather than a
# reader that is not installed: two causes with one message, and the remedy it names cannot clear
# it (L11, claude-config#475).
#
# The tools the library needs are linked into a bare directory, so nothing else on this machine's
# PATH can answer for python3. Same shape as the no claude case in test-ai-review-on-push.sh.
nopy_root=$(mktemp -d)
NOPY="$nopy_root/bin"; mkdir -p "$NOPY"
for t in bash sh git grep sed awk tr cat cut head dirname basename env uname mkdir mv rm; do
  p="$(command -v "$t" 2>/dev/null)"; [ -n "$p" ] && ln -s "$p" "$NOPY/$t" 2>/dev/null
done
# The fixture's own premise, asserted rather than assumed: a bare directory that still reaches a
# python3 would make every case below pass for the wrong reason (L159).
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi

nopy() {  # $1 = a library function, $2.. = its arguments, run with no python3 on PATH
  PATH="$NOPY" "$NOPY/bash" -c '. "$1"; shift; "$@"' _ "$HOOK_DIR/lib/merge-target.sh" "$@" 2>&1
}

# The fault itself, stated rather than reasoned about: without python3 the shared reader answers
# nothing at all, so a named pull request and a named repository are both invisible.
eq "$(nopy mt__merge_selector "$MERGE 26 --repo danwright32/backstage --squash")" "" \
  "with no python3 the shared reader answers nothing"
eq "$(nopy mt_pr_number "$MERGE 26 --squash")" "" "so the number the command names is invisible"
eq "$(nopy mt_repo_flag "$MERGE 26 --repo danwright32/backstage --squash")" "" \
  "and so is the repository it names"

# Which is why the gates ask this, and say it by name.
if nopy mt_reader_missing >/dev/null 2>&1; then pass; else
  fail "with no python3 on PATH the library does not report its reader as missing"; fi
if mt_reader_missing; then
  fail "python3 is on PATH in this suite and the library still reports its reader as missing"
else pass; fi
# The cd in force for the merge is read by lib/shell-words.py (#1017). With python3 present but that
# file gone, ps_cd_target answers nothing and mt_repo_dir would judge the merge in the session
# directory, so the reader counts as missing then too (lessons review of #1056, L490).
if ( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt_reader_missing ); then pass; else
  fail "with lib/shell-words.py missing the library does not report its reader as missing"; fi
case "$( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt_reader_absent_why )" in
  *shell-words.py*) pass ;;
  *) fail "the sentence about an absent shell-words.py does not name it" ;;
esac

# GIT_DIR or GIT_WORK_TREE added to with += names another repository just as = does, whether it is
# exported first or read from the crude cut when the reader is gone (claude-config#4873).
for c in 'export GIT_DIR+=/x; git push origin HEAD:main' 'declare -x GIT_WORK_TREE+=/x; git push origin HEAD:main' \
  'export GIT_DIR=/x; git push origin HEAD:main'; do
  if mt__push_elsewhere "$c"; then pass; else fail "#4873 a push after $c is not seen as in another repository"; fi
done
for c in 'GIT_DIR+=/x git push origin HEAD:main' 'GIT_WORK_TREE+=/x git push origin HEAD:main' \
  'GIT_DIR=/x git push origin HEAD:main'; do
  if ( PS_SHELL_WORDS="$nopy_root/no-such-shell-words.py"; mt__push_elsewhere "$c" ); then pass; else
    fail "#4873 with no reader, a push behind ${c%% *} is not seen as in another repository"; fi
done
if mt__push_elsewhere 'NOTE+=/x git push origin HEAD:main'; then
  fail "#4873 control: a push behind another name added to is taken as in another repository"; else pass; fi

# The sentence every gate says it with, one vocabulary rather than one wording per gate (L613).
# It has to NAME the interpreter, or it is the message this issue exists to replace.
reader_why="$(mt_reader_absent_why)"
case "$reader_why" in
  *python3*) pass ;;
  *) fail "the sentence about the absent reader does not name it: $reader_why" ;;
esac
# And name a remedy that changes the state somebody is stuck in (L111): installing the reader,
# never naming a repository, which was never the fault here.
case "$reader_why" in
  *"on PATH"*) pass ;;
  *) fail "the sentence about the absent reader names no remedy: $reader_why" ;;
esac

# A wrapper route reads its number with the SHELL, so python3's absence changes nothing there and
# no gate has cause to refuse it. Without this the refusal above would be about a reader that run
# never needed (L324).
eq "$(nopy mt_pr_number "npm run merge -- 680")" "680" "a wrapper still names its number with no python3"
if nopy mt_is_pr_merge "npm run merge -- 680"; then
  fail "a wrapper route was read as the direct merge, which is what the refusal keys on"
else pass; fi


echo "merge-target: a merge through the GitHub API (claude-config#1181)"
# A GraphQL merge names a NODE, which GitHub resolves. A fake gh answers the lookup, logging each
# call, so the cases can say how often GitHub was asked.
NODE_DIR="$(mktemp -d)"
cat > "$NODE_DIR/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NODE_LOG"
case "$*" in
  "auth status"*) [ -n "${NODE_ACCOUNTS:-}" ] && for a in $NODE_ACCOUNTS; do printf '  Logged in to github.com account %s (keyring)\n' "$a"; done; exit 0 ;;
  "auth token"*) printf 'tok-%s\n' "$4"; exit 0 ;;
  "api graphql"*)
    if [ -n "${NODE_FAIL:-}" ]; then printf '%s\n' "$NODE_FAIL" >&2; exit 1; fi
    printf '%s\n' "${NODE_ANSWER:-}" ;;
esac
GH
chmod +x "$NODE_DIR/gh"
PR_NODE='{"data":{"node":{"__typename":"PullRequest","number":42,"repository":{"nameWithOwner":"acme/widget"}}}}'
GQL="gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\", expectedHeadOid: \"a1b2c3\"}) { clientMutationId } }'"
GQL_VAR="gh api graphql -f query='mutation(\$id: ID!, \$sha: GitObjectID) { mergePullRequest(input: {pullRequestId: \$id, expectedHeadOid: \$sha}) { clientMutationId } }' -f id=PR_kwDOA1 -f sha=d4e5f6"
node_q() {  # $1 = answer, $2 = failure, $3.. = a function and its arguments ; prints the function's output
  local a="$1" f="$2"; shift 2
  ( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$a" NODE_FAIL="$f"; "$@" )
}
eq "$(node_q "$PR_NODE" "" mt_pr_number "$GQL")" "42" "#1181 a GraphQL merge's number is its node's, as GitHub says"
eq "$(node_q "$PR_NODE" "" mt_repo_flag "$GQL")" "acme/widget" "#1181 and so is its repository"
eq "$(node_q "$PR_NODE" "" mt_pr_number "$GQL_VAR")" "42" "#1181 a node passed as a -f variable is read too"
grep -q 'id=PR_kwDOA1' "$NODE_DIR/log" && pass || fail "#1181 the lookup did not ask about the node the mutation names: $(cat "$NODE_DIR/log")"

# mt_api_merge_untold: the question every gate asks before mt_pr_number. Each route, and the pin.
untold() {  # $1 = answer, $2 = failure, $3 = command ; prints "rc|route|pin|why"
  ( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$1" NODE_FAIL="$2"
    mt_api_merge_untold "$3"; rc=$?; printf '%s|%s|%s|%s' "$rc" "$MT_API_ROUTE" "$MT_API_PIN" "$MT_API_WHY" )
}
eq "$(untold "" "" "gh api -X PUT repos/acme/widget/pulls/7/merge -f sha=a1b2c3")" "1|rest|a1b2c3|" "#1181 a REST merge is told, with the sha it pins"
eq "$(untold "$PR_NODE" "" "$GQL")" "1|graphql|a1b2c3|" "#1181 a GraphQL merge whose node resolves is told, with its expectedHeadOid"
eq "$(untold "$PR_NODE" "" "$GQL_VAR")" "1|graphql|d4e5f6|" "#1181 and a pin passed as a variable"
eq "$(untold "" "" "$MERGE 7 --squash")" "1|pr||" "#1181 gh pr merge is the direct route, never untold"
eq "$(untold "" "" "gh api repos/acme/widget/pulls/7/merge")" "1|||" "#1181 a GET of the merge endpoint is no merge"
eq "$(untold "" "" "ls")" "1|||" "#1181 nor is anything else"

# THE FAILURE PATHS: a merge whose pull request cannot be named is refused, never let through and
# never judged as the current branch's pull request (L75, L42).
got="$(untold "" "gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" "$GQL")"
case "$got" in 0\|graphql\|*"PR_kwDOA1"*"no logged-in account can see"*) pass ;; *) fail "#1181 a node GitHub cannot resolve is not refused by name: $got" ;; esac
eq "$(node_q "" "gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" mt_pr_number "$GQL")" "" "#1181 and names no number, so nothing reads the current branch's instead"
got="$(untold '{"data":{"node":{"__typename":"Issue"}}}' "" "$GQL")"
case "$got" in 0\|*"is a node of type Issue, not a pull request"*) pass ;; *) fail "#1181 a node that is an issue is not refused as one: $got" ;; esac
got="$(untold "" "error connecting to api.github.com" "$GQL")"
case "$got" in 0\|*"error connecting to api.github.com"*) pass ;; *) fail "#1181 a lookup that could not reach GitHub does not say what gh said: $got" ;; esac
# Asked as every logged-in account in turn, as mt_pr_view asks, and never with the shared one switched.
: > "$NODE_DIR/log"
( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_FAIL="gh: Could not resolve to a node with the global id of 'PR_kwDOA1'" NODE_ACCOUNTS="first second"; mt_api_merge_untold "$GQL" ) >/dev/null
eq "$(grep -c '^api graphql' "$NODE_DIR/log")" "3" "#1181 a node not found is asked of the active account and each other logged-in one"
if grep -q 'auth switch' "$NODE_DIR/log"; then fail "#1181 the lookup switched the shared gh account"; else pass; fi
got="$(untold "" "" "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \$id}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#1181 a node id nothing passes is not refused: $got" ;; esac
got="$(untold "" "" "gh api graphql -f query='mutation { a: mergePullRequest(input: {pullRequestId: \"PR_1\"}) { clientMutationId } b: mergePullRequest(input: {pullRequestId: \"PR_2\"}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"more than one pull request"*) pass ;; *) fail "#1181 two merges in one mutation are not refused: $got" ;; esac
got="$(untold "" "" "gh api graphql -F query=@merge.graphql")"
case "$got" in 0\|untold\|*"@merge.graphql"*) pass ;; *) fail "#1181 a document read from a file is not refused by name: $got" ;; esac
got="$(untold "" "" "gh api -X PUT 'repos/{owner}/widget/pulls/7/merge'")"
case "$got" in 0\|untold\|*"repos/{owner}/widget/pulls/7/merge"*) pass ;; *) fail "#1181 an endpoint whose repository cannot be told is not refused: $got" ;; esac

# Resolved ONCE per gate: the gate asks mt_api_merge_untold in its own shell, and the number and the
# repository it reads afterwards, each in a subshell, take the remembered answer.
: > "$NODE_DIR/log"
got="$( export PATH="$NODE_DIR:$PATH" NODE_LOG="$NODE_DIR/log" NODE_ANSWER="$PR_NODE"
  mt_api_merge_untold "$GQL"; printf '%s|%s' "$(mt_pr_number "$GQL")" "$(mt_repo_flag "$GQL")" )"
eq "$got" "42|acme/widget" "#1181 the remembered answer is the one GitHub gave"
eq "$(grep -c '^api graphql' "$NODE_DIR/log")" "1" "#1181 one gate asks GitHub about the node once"


# The address rows below put NO_GH first on PATH; it is removed with the reader's stand ins.
mt_harness_no_gh
echo "merge-target: the address a gh api call is sent to (#4599)"

# gh sends a gh api call wherever its address leads, and the bare word graphql is one spelling of
# GitHub's GraphQL endpoint among several. Each row is one spelling: what is sent (g, a mutation
# that merges a pull request; r, a PUT of a pull request's merge endpoint), the flags in front, the
# address as typed, the address the real gh requests for it, and what the gates make of it:
# graphql or rest (read, and judged as any merge is), address (refused, because nothing here can
# place where it leads) or endpoint (refused, because its repository cannot be read). The rows are
# put to the reader first and to the real gh after, so the two are held to one list.
ADDR_ROWS="$(cat <<'ROWS'
g|-|graphql|https://api.github.com/graphql|graphql
g|-|/graphql|https://api.github.com/graphql|graphql
g|-|https://api.github.com/graphql|https://api.github.com/graphql|graphql
g|-|HTTPS://api.github.com/graphql|https://api.github.com/graphql|graphql
g|-|https://API.GITHUB.COM/graphql|https://API.GITHUB.COM/graphql|graphql
g|-|graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|/graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|https://api.github.com/graphql?x=1|https://api.github.com/graphql?x=1|graphql
g|-|graphql#f|https://api.github.com/graphql#f|graphql
g|-|graphql/|https://api.github.com/graphql/|address
g|-|/graphql/|https://api.github.com/graphql/|address
g|-|https://api.github.com/graphql/|https://api.github.com/graphql/|address
g|-|GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|/GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|Graphql|https://api.github.com/Graphql|address
g|-|https://api.github.com/GRAPHQL|https://api.github.com/GRAPHQL|address
g|-|//graphql|https://api.github.com//graphql|address
g|-|./graphql|https://api.github.com/./graphql|address
g|-|repos/../graphql|https://api.github.com/repos/../graphql|address
g|-|%67raphql|https://api.github.com/%67raphql|address
g|-|api/graphql|https://api.github.com/api/graphql|address
g|-|http://api.github.com/graphql|http://api.github.com/graphql|address
g|-|https://api.github.com:443/graphql|https://api.github.com:443/graphql|address
g|-|https://github.com/graphql|https://github.com/graphql|address
g|-|https://ghe.example.invalid/api/graphql|https://ghe.example.invalid/api/graphql|address
g|--hostname github.com|graphql|https://api.github.com/graphql|graphql
g|--hostname github.com|/graphql|https://api.github.com/graphql|graphql
g|--hostname GitHub.com|graphql|https://api.GitHub.com/graphql|graphql
g|--hostname GitHub.com|/graphql|https://api.GitHub.com/graphql|graphql
g|--hostname ghe.example.invalid|graphql|https://ghe.example.invalid/api/graphql|address
g|--hostname ghe.example.invalid|/graphql|https://ghe.example.invalid/api/v3/graphql|address
g|--hostname ghe.example.invalid|https://api.github.com/graphql|https://api.github.com/graphql|graphql
g|--hostname tenant.ghe.com|graphql|https://api.tenant.ghe.com/graphql|address
g|--hostname tenant.ghe.com|/graphql|https://api.tenant.ghe.com/graphql|address
g|--hostname www.github.com|graphql|https://api.www.github.com/graphql|address
g|--hostname github.localhost|graphql|http://api.github.localhost/graphql|address
r|-|repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|repos/acme/widget/pulls/7/merge/|https://api.github.com/repos/acme/widget/pulls/7/merge/|rest
r|-|https://api.github.com/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|repos/acme/widget/pulls/7/merge?x=1|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|rest
r|-|repos/acme/widget/pulls/7/merge#f|https://api.github.com/repos/acme/widget/pulls/7/merge#f|rest
r|-|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|https://api.github.com/repos/acme/widget/pulls/7/merge?x=1|rest
r|-|repos/acme/widget/pulls/7/Merge|https://api.github.com/repos/acme/widget/pulls/7/Merge|address
r|-|REPOS/acme/widget/pulls/7/merge|https://api.github.com/REPOS/acme/widget/pulls/7/merge|address
r|-|repos/acme/widget/pulls/7/./merge|https://api.github.com/repos/acme/widget/pulls/7/./merge|address
r|-|repos/acme/widget/pulls/7/x/../merge|https://api.github.com/repos/acme/widget/pulls/7/x/../merge|address
r|-|repos/x/../acme/widget/pulls/7/merge|https://api.github.com/repos/x/../acme/widget/pulls/7/merge|address
r|-|repos/acme/widget/pull%73/7/merge|https://api.github.com/repos/acme/widget/pull%73/7/merge|address
r|-|repos/acme/widget//pulls/7/merge|https://api.github.com/repos/acme/widget//pulls/7/merge|address
r|-|repos/acme/widget/pulls/7/merge//|https://api.github.com/repos/acme/widget/pulls/7/merge//|address
r|-|https://API.github.com/repos/acme/widget/pulls/7/merge|https://API.github.com/repos/acme/widget/pulls/7/merge|endpoint
r|--hostname ghe.example.invalid|repos/acme/widget/pulls/7/merge|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|rest
r|--hostname ghe.example.invalid|https://api.github.com/repos/acme/widget/pulls/7/merge|https://api.github.com/repos/acme/widget/pulls/7/merge|rest
r|-|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|https://ghe.example.invalid/api/v3/repos/acme/widget/pulls/7/merge|endpoint
g|-|graphql;x|https://api.github.com/graphql;x|address
g|-|%252525252525252567raphql|https://api.github.com/%252525252525252567raphql|address
r|-|repos/acme/widget/pull%252525252525252573/7/merge|https://api.github.com/repos/acme/widget/pull%252525252525252573/7/merge|address
g|-|/graphql;x|https://api.github.com/graphql;x|address
g|-|graphql,x|https://api.github.com/graphql,x|address
g|-|graphql:x|https://api.github.com/graphql:x|address
g|-|graphql!|https://api.github.com/graphql!|address
g|-|graphql-x|https://api.github.com/graphql-x|address
g|-|graphql\|https://api.github.com/graphql%5C|address
g|-|x\..\graphql|https://api.github.com/x%5C..%5Cgraphql|address
g|-|https://api.github.com/graphql;x|https://api.github.com/graphql;x|address
g|-|https://api.github.com/graphql\|https://api.github.com/graphql%5C|address
r|-|repos/acme/widget/pulls/7/merge;x|https://api.github.com/repos/acme/widget/pulls/7/merge;x|address
r|-|repos/acme/widget/pulls/7;x/merge|https://api.github.com/repos/acme/widget/pulls/7;x/merge|address
r|-|repos/acme/widget/pulls;x/7/merge|https://api.github.com/repos/acme/widget/pulls;x/7/merge|address
r|-|repos/acme/widget/pulls\7\merge|https://api.github.com/repos/acme/widget/pulls%5C7%5Cmerge|address
r|-|repos/acme/widget/pulls/7\merge|https://api.github.com/repos/acme/widget/pulls/7%5Cmerge|address
r|-|repos\acme\widget\pulls\7\merge|https://api.github.com/repos%5Cacme%5Cwidget%5Cpulls%5C7%5Cmerge|address
ROWS
)"
ADDR_DOC="-f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'"
addr_cmd() {  # $1 = g or r, $2 = the flags in front, or -, $3 = the address ; prints the command
  local flags=""
  [ "$2" = "-" ] || flags=" $2"
  case "$1" in
    g) printf "gh api%s '%s' %s" "$flags" "$3" "$ADDR_DOC" ;;
    r) printf "gh api%s -X PUT '%s'" "$flags" "$3" ;;
  esac
}
n_addr=0
while IFS='|' read -r a_kind a_flags a_addr a_url a_reads; do
  [ -n "$a_kind" ] || continue
  n_addr=$((n_addr + 1))
  c="$(addr_cmd "$a_kind" "$a_flags" "$a_addr")"
  got="$(untold "$PR_NODE" "" "$c")"
  case "$a_reads" in
    graphql|rest) eq "$got" "1|$a_reads||" "#4599 [$a_flags $a_addr] is read as a merge by the $a_reads route" ;;
    address)
      case "$got" in 0\|untold\|*"$a_url"*) pass ;; *) fail "#4599 [$a_flags $a_addr] is not refused as an address nothing here can place, naming $a_url: $got" ;; esac ;;
    endpoint)
      case "$got" in 0\|untold\|*"which repository its endpoint names"*) pass ;; *) fail "#4599 [$a_flags $a_addr] is not refused as an endpoint whose repository cannot be read: $got" ;; esac ;;
    *) fail "#4599 a row names a reading this suite does not know: [$a_reads]" ;;
  esac
  if PATH="$NO_GH:$PATH" mt_is_pr_merge "$c" </dev/null; then pass; else fail "#4599 [$a_flags $a_addr] is no merge to the question every gate asks first: $c"; fi
done <<ADDR
$ADDR_ROWS
ADDR
# The control: a list that read as empty would agree with any reader at all (L98).
if [ "$n_addr" -ge 50 ]; then pass; else fail "#4599 the list of address spellings read as $n_addr rows"; fi

# A call gh does not send as GraphQL itself (any spelling but the bare word) carries its fields
# at the top of the body, so only a field written under variables[...] is a variable there. A
# decoy beside it names nothing, and the gates must ask GitHub about the node the mutation gets.
GQL_SLASH_VAR="gh api /graphql -f query='mutation(\$id: ID!, \$sha: GitObjectID) { mergePullRequest(input: {pullRequestId: \$id, expectedHeadOid: \$sha}) { clientMutationId } }'"
eq "$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f 'variables[id]=PR_kwDOA1' -f 'variables[sha]=d4e5f6'")" "1|graphql|d4e5f6|" "#4599 a node and a pin written under variables[...] are read for /graphql"
: > "$NODE_DIR/log"
eq "$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f id=PR_decoy -f 'variables[id]=PR_kwDOA1'")" "1|graphql||" "#4599 a field beside variables[id] is no variable for /graphql"
if grep -q 'id=PR_kwDOA1' "$NODE_DIR/log" && ! grep -q 'PR_decoy' "$NODE_DIR/log"; then pass
else fail "#4599 the lookup for /graphql did not ask about the node under variables[id], or asked about the decoy: $(cat "$NODE_DIR/log")"; fi
got="$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f id=PR_kwDOA1")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#4599 a node passed as a plain field to /graphql, which gh sends as no variable, is not refused: $got" ;; esac
got="$(untold "$PR_NODE" "" "$GQL_SLASH_VAR -f 'variables={\"id\":\"PR_kwDOA1\"}'")"
case "$got" in 0\|untold\|*"pull request id it names cannot be read"*) pass ;; *) fail "#4599 variables sent to /graphql as one string, which nothing here reads, are not refused: $got" ;; esac
eq "$(untold "$PR_NODE" "" "gh api /graphql -f query='mutation(\$input: MergePullRequestInput!) { mergePullRequest(input: \$input) { clientMutationId } }' -f 'variables[input][pullRequestId]=PR_kwDOA1'")" "1|graphql||" "#4599 a whole input written under variables[input] is read for /graphql"
eq "$(untold "$PR_NODE" "" "$GQL_VAR")" "1|graphql|d4e5f6|" "#4599 control: the bare word still takes a plain field as a variable"

# Every mutation that merges is refused at an address nothing places, and so is a body that only
# names one, since what stands at that address and how it reads the body are both unknown.
got="$(untold "" "" "gh api graphql/ -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_x\"}) { clientMutationId } }'")"
case "$got" in 0\|untold\|*"https://api.github.com/graphql/"*) pass ;; *) fail "#4599 auto merge turned on at an address nothing places is not refused: $got" ;; esac
got="$(untold "" "" "gh api GRAPHQL -f query='query { viewer { login } }' -f note=mergePullRequest")"
case "$got" in 0\|untold\|*"https://api.github.com/GRAPHQL"*) pass ;; *) fail "#4599 a body naming the mutation outside its query, at an address nothing places, is not refused: $got" ;; esac
# The harmless side: a read is no merge at any address, and neither is a body that names the
# mutation where the address is plainly no GraphQL endpoint.
ADDR_LOOK="-f query='query { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: 7) { mergeable } } }'"
for a in /graphql https://api.github.com/graphql GRAPHQL graphql/ %67raphql "'graphql;x'" "'graphql\\'" "--hostname ghe.example.invalid graphql"; do
  eq "$(untold "" "" "gh api $a $ADDR_LOOK")" "1|||" "#4599 control: a read sent to [$a] is no merge"
done
eq "$(untold "" "" "gh api repos/acme/widget/issues -f title=x -f body='it should call mergePullRequest'")" "1|||" "#4599 control: an issue naming the mutation, sent where no GraphQL endpoint stands, is no merge"
eq "$(untold "" "" "gh api -X PATCH repos/graphql/graphql-js -f description='a client, with no mutation named'")" "1|||" "#4599 control: a write to a repository whose name starts with the word graphql, naming no merge, is no merge"
eq "$(untold "" "" "gh api 'repos/acme/widget/pulls/7/merge?x=1'")" "1|||" "#4599 control: a GET of the merge endpoint with a query string is no merge"
eq "$(untold "" "" "gh api 'repos/acme/widget/pulls/7/./merge'")" "1|||" "#4599 control: a GET of a merge endpoint nothing places is no merge"
# gh fills {owner}, {repo} and {branch}, and their :name forms, in from the checkout before it
# sends the call, so an address holding one anywhere but repos/{owner}/{repo} ends wherever that
# checkout says: on a branch named graphql, {branch} is GitHub's GraphQL address.
for a in "'{branch}'" ":branch" "'/{branch}'" "'gra{branch}'" "'{repo}'" "'{owner}'"; do
  got="$(untold "$PR_NODE" "" "gh api $a $ADDR_DOC")"
  case "$got" in 0\|untold\|*"nothing here can place"*) pass ;; *) fail "#4599 a merge mutation sent to the placeholder address [$a] is not refused as an address nothing here can place: $got" ;; esac
done
for a in "repos/acme/widget/pulls/7/{branch}" "repos/acme/widget/pulls/{branch}/merge" "repos/acme/{branch}/pulls/7/merge" "repos/acme/widget/pulls/7/{repo}" "repos/acme/widget/pulls/{branch}" "repos/acme/widget/pulls/:branch"; do
  got="$(untold "" "" "gh api -X PUT '$a' -f merge_method=squash")"
  case "$got" in 0\|untold\|*"https://api.github.com/$a"*) pass ;; *) fail "#4599 a PUT of [$a], which the checkout may make a merge endpoint, is not refused as an address nothing here can place: $got" ;; esac
done
# The same call holding none of a merge's words: the word is what the checkout fills in, or is
# written with an escape or in other capitals, and the call is read all the same.
for a in "repos/acme/widget/pulls/7/{repo}" "repos/acme/widget/pulls/7/%6Derge" "repos/acme/widget/pulls/7/MERGE" "repos/acme/widget/pulls/7/mERGE" "repos/acme/widget/pulls/7/%4D%45%52%47%45" "repos/acme/widget/pulls/7/{branch}" "repos/acme/widget/pulls/7/:branch" "repos/acme/widget/pulls/7/{owner}" "repos/acme/widget/pulls/{branch}"; do
  got="$(untold "" "" "gh api -X PUT '$a'")"
  case "$got" in 0\|untold\|*"https://api.github.com/$a"*) pass ;; *) fail "#4599 a PUT of [$a], which holds none of a merge's words and may be a merge endpoint, is not refused as an address nothing here can place: $got" ;; esac
  if mt_is_pr_merge "gh api -X PUT '$a'" && mt_runs_merge "gh api -X PUT '$a'"; then pass; else fail "#4599 a PUT of [$a], which holds none of a merge's words, is not read as a merge by both questions"; fi
  eq "$(untold "" "" "gh api '$a'")" "1|||" "#4599 control: a GET of [$a] is no merge"
done
for call in "gh api --method PUT 'repos/acme/widget/pulls/7/{repo}'" "gh api 'repos/acme/widget/pulls/7/{repo}' -f sha=a1b2c3" "gh api --method PUT repos/acme/widget/pulls/7/%6Derge" "gh api repos/acme/widget/pulls/7/%6Derge -f sha=a1b2c3"; do
  got="$(untold "" "" "$call")"
  case "$got" in 0\|untold\|*"nothing here can place"*) pass ;; *) fail "#4599 [$call], which holds none of a merge's words and is no GET, is not refused as an address nothing here can place: $got" ;; esac
done
eq "$(untold "" "" "gh api -X PUT 'repos/{owner}/{repo}/issues/7/labels' -f 'labels[]=bug'")" "1|||" "#4599 control: a PUT to a path in the checkout's repository that names no merge is no merge"
eq "$(untold "" "" "gh api -X PATCH 'repos/{owner}/{repo}' -f description=x")" "1|||" "#4599 control: a change to the checkout's repository, whose address ends in a placeholder, is no merge"
eq "$(untold "" "" "gh api -X POST 'repos/acme/widget/issues/7/comments' -f body='100%25 done'")" "1|||" "#4599 control: a comment holding an escape, sent where no merge endpoint stands, is no merge"
eq "$(untold "" "" "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'")" "1|rest||" "#4599 control: gh's placeholders for the repository, where gh's own form has them, are read as before"
eq "$(untold "" "" "gh api -X PUT 'repos/:owner/:repo/pulls/7/merge'")" "1|rest||" "#4599 control: and so are their :name forms"
eq "$(untold "" "" "gh api -X PATCH 'repos/{owner}/{repo}' -f allow_merge_commit=false")" "1|||" "#4599 control: a change to the checkout's repository that names the word merge is no merge"
eq "$(untold "" "" "gh api -X DELETE 'repos/{owner}/{repo}/git/refs/heads/{branch}' -f note=merged")" "1|||" "#4599 control: deleting the checkout's branch is no merge"
# A whole address is where gh sends the call whatever --hostname says, so the repository is the
# address's own.
eq "$(mt_repo_flag "gh api --hostname ghe.example.invalid -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge")" "acme/widget" "#4599 a whole address names its own host, whatever --hostname says"
eq "$(mt_repo_flag "gh api --hostname ghe.example.invalid -X PUT repos/acme/widget/pulls/7/merge")" "ghe.example.invalid/acme/widget" "#4599 control: --hostname still names the host of an address written without one"
eq "$(mt_pr_number "gh api -X PUT 'repos/acme/widget/pulls/7/merge?x=1'")" "7" "#4599 a merge endpoint with a query string names its number"
eq "$(mt_repo_flag "gh api -X PUT 'repos/acme/widget/pulls/7/merge?x=1'")" "acme/widget" "#4599 and its repository"

# The real gh, asked where it sends each spelling above. Every connection is handed to a proxy on
# a closed local port, so no request leaves this machine; what is sent is a read, with a token
# that is none, and a merge endpoint is asked with GET. gh logs the request before it connects.
# A guard or a stand in for gh is a script, and the real one is a program.
ADDR_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mt-addr.XXXXXX")"
ADDR_CLOSED="http://127.0.0.1:1"
# gh asks git for the checkout's branch and remote, so git's own folder is on the path it is given.
addr_git="$(command -v git 2>/dev/null)"; addr_git="${addr_git%/*}"
real_gh=""
IFS=: read -r -a addr_path <<<"${PATH:-}"
for d in "${addr_path[@]}"; do
  [ -n "$d" ] && [ -f "$d/gh" ] && [ -x "$d/gh" ] || continue
  [ "$(LC_ALL=C head -c 2 "$d/gh" 2>/dev/null | LC_ALL=C tr -d '\000')" = "#!" ] && continue
  real_gh="$d/gh"; break
done
gh_asks() {  # gh api's arguments ; prints what the real gh logs of the request it makes
  ( cd "$ADDR_DIR" && env -i PATH="/usr/bin:/bin${addr_git:+:$addr_git}" HOME="$ADDR_DIR" GH_CONFIG_DIR="$ADDR_DIR/gh" \
      GH_TOKEN=not-a-token GH_ENTERPRISE_TOKEN=not-a-token GH_NO_UPDATE_NOTIFIER=1 GH_PROMPT_DISABLED=1 \
      NO_COLOR=1 GH_DEBUG=api HTTPS_PROXY="$ADDR_CLOSED" HTTP_PROXY="$ADDR_CLOSED" ALL_PROXY="$ADDR_CLOSED" \
      "$real_gh" api "$@" 2>&1 </dev/null )
}
gh_sent_to() { printf '%s\n' "$1" | sed -n 's/^\* Request to //p' | sed -n 1p; }
addr_unmeasured=""
if [ -z "$real_gh" ]; then
  addr_unmeasured="no gh that is a program is on PATH"
else
  # Asked first of a host that does not exist: only a gh that hands its connection to the closed
  # proxy is asked about GitHub's own address after it.
  probe="$(gh_asks --hostname ghe.example.invalid graphql -f 'query=query{__typename}')"
  case "$probe" in
    *"Request to https://ghe.example.invalid/api/graphql"*"proxyconnect"*"127.0.0.1:1: connect: connection refused"*) ;;
    *) addr_unmeasured="$real_gh did not log its request and stop at the closed proxy $ADDR_CLOSED when asked about a host that does not exist ($(printf '%s' "$probe" | tail -1))" ;;
  esac
fi
if [ -n "$addr_unmeasured" ]; then
  echo "SUITE-PART-UNMEASURED #4599: where the real gh sends each spelling of a gh api address, because $addr_unmeasured"
else
  n_asked=0
  while IFS='|' read -r a_kind a_flags a_addr a_url a_reads; do
    [ -n "$a_kind" ] || continue
    n_asked=$((n_asked + 1))
    [ "$a_flags" = "-" ] && a_flags=""
    # shellcheck disable=SC2086 # the flags are two words by design
    case "$a_kind" in
      g) out="$(gh_asks $a_flags "$a_addr" -f 'query=query{__typename}')" ;;
      *) out="$(gh_asks $a_flags "$a_addr")" ;;
    esac
    eq "$(gh_sent_to "$out")" "$a_url" "#4599 the real gh's request for [$a_flags $a_addr]"
    case "$out" in
      *"127.0.0.1:1: connect: connection refused"*) pass ;;
      *) fail "#4599 the real gh's request for [$a_flags $a_addr] did not stop at the closed proxy: $(printf '%s' "$out" | tail -1)" ;;
    esac
  done <<ADDR
$ADDR_ROWS
ADDR
  eq "$n_asked" "$n_addr" "#4599 the real gh was asked about every row the reader was"
  # Which fields gh sends as variables, which the reader's reading of a node rests on.
  out="$(gh_asks graphql -f 'query=query($a:String){__typename}' -f a=1 -f 'variables[b]=2')"
  case "$out" in *'GraphQL variables: {"a":"1","variables":{"b":"2"}}'*) pass ;; *) fail "#4599 the real gh no longer sends every field of the bare word graphql as a variable: $out" ;; esac
  out="$(gh_asks /graphql -f 'query=query($a:String){__typename}' -f a=1 -f 'variables[b]=2' -f 'variables[input][c]=3')"
  case "$out" in *'GraphQL variables: {"b":"2","input":{"c":"3"}}'*) pass ;; *) fail "#4599 the real gh no longer sends only the fields under variables[...] as variables for /graphql: $out" ;; esac
  out="$(gh_asks /graphql -f 'query=query{__typename}' -f 'variables[id]=A' -f 'variables=B')"
  case "$out" in *"Request to"*) fail "#4599 the real gh now sends a call that writes variables both ways, which the reader takes as one it refuses to send: $out" ;; *) pass ;; esac
  # What gh fills in for a placeholder, asked in a throwaway checkout whose branch is named
  # graphql and whose repository is named merge.
  if git -C "$ADDR_DIR" init -q -b graphql >/dev/null 2>&1 \
    && git -C "$ADDR_DIR" remote add origin https://github.com/acme/merge.git >/dev/null 2>&1; then
    eq "$(gh_sent_to "$(gh_asks '{branch}' -f 'query=query{__typename}')")" "https://api.github.com/graphql" "#4599 the real gh's request for [{branch}] on a branch named graphql"
    eq "$(gh_sent_to "$(gh_asks ':branch' -f 'query=query{__typename}')")" "https://api.github.com/graphql" "#4599 the real gh's request for [:branch] on a branch named graphql"
    eq "$(gh_sent_to "$(gh_asks 'gra{branch}' -f 'query=query{__typename}')")" "https://api.github.com/gragraphql" "#4599 the real gh fills a placeholder in the middle of a word"
    eq "$(gh_sent_to "$(gh_asks '{repo}')")" "https://api.github.com/merge" "#4599 the real gh's request for [{repo}] in a repository named merge"
    eq "$(gh_sent_to "$(gh_asks 'repos/acme/widget/pulls/7/{repo}')")" "https://api.github.com/repos/acme/widget/pulls/7/merge" "#4599 the real gh's request for a merge endpoint whose last word is [{repo}]"
    eq "$(gh_sent_to "$(gh_asks 'repos/{owner}/{repo}/pulls/7/merge')")" "https://api.github.com/repos/acme/merge/pulls/7/merge" "#4599 the real gh's request for gh's own form of the checkout's repository"
    # A branch's name may hold slashes, and gh keeps them.
    if git -C "$ADDR_DIR" symbolic-ref HEAD refs/heads/7/merge >/dev/null 2>&1; then
      eq "$(gh_sent_to "$(gh_asks 'repos/acme/widget/pulls/{branch}')")" "https://api.github.com/repos/acme/widget/pulls/7/merge" "#4599 the real gh's request for [pulls/{branch}] on a branch named 7/merge"
    else
      echo "SUITE-PART-UNMEASURED #4599: what the real gh fills in for a branch whose name holds a slash, because git could not name the throwaway checkout's branch 7/merge in $ADDR_DIR"
    fi
  else
    echo "SUITE-PART-UNMEASURED #4599: what the real gh fills in for a placeholder in a gh api address, because git could not make a throwaway checkout on a branch named graphql in $ADDR_DIR"
  fi
fi
rm -rf "$ADDR_DIR"
rm -rf "$NODE_DIR"

# With no python3, a gh api call naming a merge cannot be told from a read, so it is answered as a
# merge and every gate refuses by naming the reader, rather than letting it through as nothing (L490).
if nopy mt_is_pr_merge "gh api -X PUT repos/acme/widget/pulls/7/merge" >/dev/null; then pass; else
  fail "#1181 with no python3 an API merge read as no merge at all"; fi
if nopy mt_is_pr_merge "gh api repos/acme/widget/issues/7" >/dev/null; then
  fail "#1181 with no python3 a gh api call naming no merge was read as one"; else pass; fi
# And the reader is the selector file too: without it the merge's own words cannot be read.
if ( MT_SELECTOR="$nopy_root/no-such-selector.py"; mt_reader_missing ); then pass; else
  fail "#1181 with lib/merge-selector.py missing the library does not report its reader as missing"; fi
case "$( MT_SELECTOR="$nopy_root/no-such-selector.py"; mt_reader_absent_why )" in
  *merge-selector.py*) pass ;;
  *) fail "#1181 the sentence about an absent merge-selector.py does not name it" ;;
esac

# EVERY MERGE GATE asks it. A gate that judges a merge by mt_pr_number without asking first would judge
# an API merge it cannot name as the current branch's pull request, so each one is listed from the
# hooks block, not by hand (L96), and must call mt_api_merge_untold before its first mt_pr_number.
. "$HOOK_DIR/lib/settings-file.sh"
SETTINGS_FILE="$(hook_settings_file "$HOOK_DIR/..")"
. "$HOOK_DIR/lib/merge-gates.sh"
merge_gates="$(mg_gate_files "$SETTINGS_FILE" "$HOOK_DIR")"
case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "#1181 control: the hooks block lists no block-red-merge.sh as a merge gate: [$merge_gates]" ;; esac
while IFS= read -r h; do
  [ -n "$h" ] || continue
  ask="$(grep -n 'mt_api_merge_untold "\$command"' "$HOOK_DIR/$h" | awk -F: 'NR == 1 { print $1 }')"
  first="$(grep -n 'mt_pr_number "\$command"' "$HOOK_DIR/$h" | awk -F: 'NR == 1 { print $1 }')"
  if [ -n "$ask" ] && { [ -z "$first" ] || [ "$ask" -lt "$first" ]; }; then pass; else
    fail "#1181 $h judges a merge without asking mt_api_merge_untold before its first mt_pr_number"; fi
done <<< "$merge_gates"
# And none of them is registered behind an `if` filter: Claude Code then runs it only for commands the
# filter names, and `Bash(gh pr merge*)` kept block-red-merge.sh and the changelog gate from ever
# seeing an API merge, or the changelog gate a repo's own merge tool, whatever their recogniser said.
behind_if="$(jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | select(.if != null) | .command' "$SETTINGS_FILE" 2>/dev/null \
  | sed 's#.*/##' | sort -u)"
filtered=""
while IFS= read -r h; do
  [ -n "$h" ] || continue
  case $'\n'"$merge_gates"$'\n' in *$'\n'"$h"$'\n'*) filtered+="$h " ;; esac
done <<< "$behind_if"
eq "$filtered" "" "#1181 no merge gate is registered behind an if filter narrower than its recogniser"
rm -rf "$NO_GH"

# With no python3 nothing reads a GraphQL document gh api takes from a file (#4360), so the call is
# answered as a merge, as a gh api call naming a merge is, and a gate refuses it by naming the
# missing reader. The folder is the session's, which is what asks for the file to be read.
out="$(nopy mt_runs_merge "gh api graphql -F query=@look.graphql" "$nopy_root")"; rc=$?
eq "$rc" "0" "#4360 with no python3 a document from a file is answered as a merge: $out"
out="$(nopy mt_runs_merge "gh api graphql -f query='query { viewer { login } }'" "$nopy_root")"; rc=$?
eq "$rc" "1" "#4360 control: with no python3 a document written in the command, naming no merge, is none: $out"

rm -rf "$nopy_root"

mt_harness_result
