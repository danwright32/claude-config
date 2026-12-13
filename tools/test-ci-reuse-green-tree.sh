#!/usr/bin/env bash
# tools/ci-reuse-green-tree.sh decides whether a pull request run, or a push to main (which since
# #4772 may also stand on the merge line's own ahead run), may stand on an earlier green run of EXACTLY the same tree
# instead of running the suites again (claude-config#2690). It may only say
# yes on proof (L312): an index artifact named for the tree, a completed green run of this
# repository's own tests.yml that is not a fork's, and the commit that run tested, read by its own
# sha from GitHub, holding exactly this tree and belonging to that run. The run must be a pull
# request's, or one started by hand with the ahead input on a merge-line/ branch (and then on a
# merge of exactly two parents whose first parent holds the tree of this run's base,
# claude-config#5018), on its first
# attempt, never one that itself reused, on this run's Node, and its workflow files main's
# (claude-config#4771). Every other answer, an API that fails included, is the full suite.
#
# Driven against a fake gh that serves fixtures, so every refusal is reached on purpose. Each case
# asserts the helper's exit code and its stdout, which the workflow appends to GITHUB_OUTPUT: a
# reuse is the reused-run line, and a full suite is no such line at all.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/ci-reuse-green-tree.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the helper's API reading cannot be exercised"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.reusetree.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-reuse-green-tree: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

REPO="owner/repo"
T="1111111111111111111111111111111111111111"     # the tree this run tests
OTHER_T="2222222222222222222222222222222222222222"
S="aaaa000000000000000000000000000000000001"     # the commit the earlier run tested
HEAD="bbbb000000000000000000000000000000000002"  # that run's pull request head
BASE="cccc000000000000000000000000000000000003"  # the first parent of the commit the earlier run tested
NOW_BASE="dddd000000000000000000000000000000000004" # this run's base: main under its pull request, or before its push
BASE_T="6666666666666666666666666666666666666666"  # the tree both of those hold
OLDER="eeee000000000000000000000000000000000005"
RUN=900
ME=901
ART=77
NODE="v24.11.1"                                   # the Node of this run and of the earlier run's parts
W="3333333333333333333333333333333333333333"     # the workflows folder, in the tested commit and on main
OTHER_W="4444444444444444444444444444444444444444"
STEP="Reused a green run of this exact tree"      # the step a run that stood on another one runs

# The fake gh. Every response is a file in the case's directory, and a missing file is the API
# failing, as gh does: a message on stderr and a non zero exit. Each call is logged.
mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
serve(){ if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
case "$1 $2" in
  "api repos/owner/repo/actions/artifacts?name="*) serve artifacts.json ;;
  # Before the run route, which would otherwise answer a jobs read as a run.
  "api repos/owner/repo/actions/runs/"*"/attempts/1/jobs?per_page=100")
    id="${2#repos/owner/repo/actions/runs/}"; serve "jobs-${id%%/*}.json" ;;
  "api repos/owner/repo/actions/runs/"*) serve "run-${2##*/}.json" ;;
  # One listing of .github per ref, filed under the ref's last part: a commit's sha, or main.
  "api repos/owner/repo/contents/.github?ref="*) serve "contents-${2##*[=/]}.json" ;;
  "api repos/owner/repo/git/commits/"*) serve "commit-${2##*/}.json" ;;
  # The merge line's switch on main, raw, naming the accounts whose ahead runs are stood on.
  "api repos/owner/repo/contents/.claude/merge-ahead.json?ref=refs/heads/main") serve switch.json ;;
  "run download")
    id="$3"; shift 3; dir=""
    while [ $# -gt 0 ]; do case "$1" in -D|--dir) dir="$2"; shift 2 ;; *) shift ;; esac; done
    [ -f "$FAKE/artifact-$id.txt" ] || { echo "no artifact" >&2; exit 1; }
    mkdir -p "$dir" && cp "$FAKE/artifact-$id.txt" "$dir/tested.txt" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$TMPROOT/bin/gh"

# One case directory, holding the green, matching proof; each case then breaks one part of it.
n=0
fresh(){ # fresh -> sets C to a new case directory holding a valid proof: a pull request run, which
  # tested GitHub's merge commit, a commit whose parents include that run's head
  n=$((n + 1)); C="$TMPROOT/case$n"; mkdir -p "$C"
  cat > "$C/artifacts.json" <<JSON
{"total_count":1,"artifacts":[{"id":$ART,"name":"green-tree-$T","expired":false,"created_at":"2026-11-10T20:00:00Z","workflow_run":{"id":$RUN,"repository_id":5,"head_repository_id":5,"head_branch":"x","head_sha":"$HEAD"}}]}
JSON
  run_json pull_request "$HEAD" success completed "$REPO" ".github/workflows/tests.yml" > "$C/run-$RUN.json"
  commit_json "$S" "$T" "$BASE" "$HEAD" > "$C/commit-$S.json"
  # The first parent of that commit and this run's base: two commits holding one tree, as the
  # head of the pull request holding the turn and its squash on main do.
  commit_json "$BASE" "$BASE_T" "$OLDER" > "$C/commit-$BASE.json"
  commit_json "$NOW_BASE" "$BASE_T" "$OLDER" > "$C/commit-$NOW_BASE.json"
  # The record, line for line as tests.yml's "Write down the tree this run proved" step writes it.
  printf 'sha=%s\ntree=%s\nrun=%s\nahead=false\nref=refs/pull/7/merge\nactor=someone\nnode=%s\n' "$S" "$T" "$RUN" "$NODE" > "$C/artifact-$RUN.txt"
  jobs_json skipped > "$C/jobs-$RUN.json"
  contents_json "$W" > "$C/contents-$S.json"
  contents_json "$W" > "$C/contents-main.json"
  printf '{"enabled":true,"testAhead":true,"depth":2,"workflows":["tests.yml"],"accounts":["line-runner"]}\n' > "$C/switch.json"
}
push_proof(){ # push_proof -> case $C's proof becomes a push run's, which tested its own head
  run_json push "$S" success completed "$REPO" ".github/workflows/tests.yml" > "$C/run-$RUN.json"
  sed -i.bak "s/\"head_sha\":\"$HEAD\"/\"head_sha\":\"$S\"/" "$C/artifacts.json"
  commit_json "$S" "$T" "$BASE" > "$C/commit-$S.json"
  record_set ref refs/heads/main
}
ahead_proof(){ # ahead_proof [branch] -> case $C's proof becomes a run started by hand with the ahead
  # input on that branch (merge-line/x unless given), which tested its own head: the merge the
  # line builds, whose two parents are the pull request holding the turn and the one behind it
  local b="${1:-merge-line/x}"
  mutate "run-$RUN.json" --arg b "$b" --arg s "$S" \
    '.event = "workflow_dispatch" | .head_sha = $s | .head_branch = $b | .display_title = "ahead " + $b | .actor.login = "line-runner" | .triggering_actor.login = "line-runner"'
  mutate artifacts.json --arg s "$S" '.artifacts[0].workflow_run.head_sha = $s'
  commit_json "$S" "$T" "$BASE" "$HEAD" > "$C/commit-$S.json"
  record_set ahead true; record_set ref "refs/heads/$b"; record_set actor line-runner
}
mutate(){ # mutate <file in the case> <jq arguments>... -> rewrites that answer through jq
  local f="$C/$1"; shift
  jq -c "$@" "$f" > "$f.new" && mv "$f.new" "$f"
}
record_set(){ # record_set <key> <value> -> that line of the record now holds the value
  sed -i.bak "s|^$1=.*|$1=$2|" "$C/artifact-$RUN.txt"
}
record_drop(){ # record_drop <key> -> the record has no such line
  sed -i.bak "/^$1=/d" "$C/artifact-$RUN.txt"
}
run_json(){ # run_json <event> <head sha> <conclusion> <status> <head repo> <path>
  printf '{"id":%s,"event":"%s","head_sha":"%s","conclusion":"%s","status":"%s","path":"%s","html_url":"https://github.com/%s/actions/runs/%s","repository":{"full_name":"%s"},"head_repository":{"full_name":"%s"},"run_attempt":1,"head_branch":"fix/a-change","display_title":"A change (#7)","actor":{"login":"someone"}}\n' \
    "$RUN" "$1" "$2" "$3" "$4" "$6" "$REPO" "$RUN" "$REPO" "$5"
}
# The jobs of a run in the two shapes measured on real runs: a full run has the reuse step skipped
# in every part and in the fan in, and a run that reused has it concluded success.
jobs_json(){ # jobs_json <conclusion of the reuse step>
  local c="$1" job jobs=""
  for job in "suites part 1" "suites part 2" suite; do
    jobs="$jobs${jobs:+,}{\"name\":\"$job\",\"conclusion\":\"success\",\"steps\":[{\"name\":\"Record when the job started\",\"conclusion\":\"success\"},{\"name\":\"$STEP\",\"conclusion\":\"$c\"}]}"
  done
  printf '{"total_count":4,"jobs":[{"name":"deal","conclusion":"success","steps":[{"name":"A green run of this exact tree","conclusion":"success"}]},%s]}\n' "$jobs"
}
# GitHub's listing of the .github folder at one ref: the workflows folder carries its tree's hash.
contents_json(){ # contents_json <hash of the workflows folder>
  printf '[{"name":"CODEOWNERS","sha":"5555555555555555555555555555555555555555","type":"file"},{"name":"workflows","sha":"%s","type":"dir"}]\n' "$1"
}
commit_json(){ # commit_json <sha> <tree> <parent>...
  local sha="$1" tree="$2" p parents=""; shift 2
  for p in "$@"; do parents="$parents${parents:+,}{\"sha\":\"$p\"}"; done
  printf '{"sha":"%s","tree":{"sha":"%s"},"parents":[%s]}\n' "$sha" "$tree" "$parents"
}
decide(){ # decide [event] [tree] -> sets out, err, rc for the helper run against case $C. The
  # run's base is $NOW_BASE unless DECIDE_BASE names another, or names none.
  : > "$C/calls"
  out="$(FAKE="$C" REUSE_GH="$TMPROOT/bin/gh" REUSE_REPO="$REPO" REUSE_TREE="${2:-$T}" REUSE_EVENT="${1:-pull_request}" REUSE_RUN_ID="$ME" \
    REUSE_REF="${DECIDE_REF-refs/pull/7/merge}" REUSE_NODE="${DECIDE_NODE-$NODE}" REUSE_BASE="${DECIDE_BASE-$NOW_BASE}" bash "$HELPER" 2> "$C/err")"; rc=$?
  err="$(cat "$C/err")"
}
# A full suite: exit 0, no reuse line, and a log line saying the full suite runs and why.
full_because(){ # full_because <label> <word the reason must hold>
  if [ "$rc" -ne 0 ]; then check "$1" "exit $rc: $(tail -2 <<< "$err" | tr '\n' ' ')"
  elif grep -q '^reused-run=' <<< "$out"; then check "$1" "it reused: $out"
  elif ! grep -qi 'full suite' <<< "$err"; then check "$1" "the log does not say the full suite runs: $err"
  elif ! grep -qi -- "$2" <<< "$err"; then check "$1" "the reason does not mention '$2': $err"
  else check "$1" ok; fi
}

# 1. The proof holds: the run is named in the output, and the log says which run and commit. The
# run is a pull request's, so the commit it recorded is GitHub's merge commit, tied to the run by
# holding the run's head among its parents.
fresh; decide
if [ "$rc" -eq 0 ] && grep -qx "reused-run=$RUN" <<< "$out" && grep -qx "reused-sha=$S" <<< "$out" \
  && grep -qx "reused-url=https://github.com/$REPO/actions/runs/$RUN" <<< "$out" \
  && grep -q "$RUN" <<< "$err" && grep -q "$S" <<< "$err"; then
  check "#2690 a green pull request run whose merge commit holds this exact tree is reused, and the run and commit it reused are named" ok
else
  check "#2690 a green pull request run whose merge commit holds this exact tree is reused, and the run and commit it reused are named" "rc=$rc out=[$(tr '\n' ' ' <<< "$out")] err=[$(tr '\n' ' ' <<< "$err")]"
fi

# 3. A different tree.
fresh; commit_json "$S" "$OTHER_T" "$BASE" "$HEAD" > "$C/commit-$S.json"; decide
full_because "#2690 a run whose commit holds a different tree runs the full suite" "tree"

# 4. A red run, and one still running.
fresh; run_json pull_request "$HEAD" failure completed "$REPO" ".github/workflows/tests.yml" > "$C/run-$RUN.json"; decide
full_because "#2690 a red run runs the full suite" "failure"
fresh; run_json pull_request "$HEAD" "" in_progress "$REPO" ".github/workflows/tests.yml" > "$C/run-$RUN.json"; decide
full_because "#2690 a run not yet finished runs the full suite" "in_progress"
# An empty field must stay in its own place, so the log names the real reason (no conclusion).
fresh; run_json pull_request "$HEAD" "" completed "$REPO" ".github/workflows/tests.yml" > "$C/run-$RUN.json"; decide
full_because "#2690 a completed run with no conclusion runs the full suite, and says so" "no conclusion"

# 5. No earlier run of this tree at all, and only an expired one.
fresh; printf '{"total_count":0,"artifacts":[]}\n' > "$C/artifacts.json"; decide
full_because "#2690 a tree with no earlier green run runs the full suite" "no "
fresh; sed -i.bak 's/"expired":false/"expired":true/' "$C/artifacts.json"; decide
full_because "#2690 a tree whose only record has expired runs the full suite" "no "

# 6. The API failing at each read.
fresh; rm "$C/artifacts.json"; decide
full_because "#2690 the artifact search failing runs the full suite" "could not"
fresh; rm "$C/run-$RUN.json"; decide
full_because "#2690 the run read failing runs the full suite" "could not"
fresh; rm "$C/commit-$S.json"; decide
full_because "#2690 the commit read failing runs the full suite" "could not"
fresh; rm "$C/artifact-$RUN.txt"; decide
full_because "#2690 the record download failing runs the full suite" "could not"
fresh; printf 'not json at all\n' > "$C/artifacts.json"; decide
full_because "#2690 an answer that is not JSON runs the full suite" "could not"

# 7. A run that is not this repository's own tests.yml.
fresh; run_json pull_request "$HEAD" success completed "someone/fork" ".github/workflows/tests.yml" > "$C/run-$RUN.json"; decide
full_because "#2690 a fork's run runs the full suite" "fork"
fresh; run_json pull_request "$HEAD" success completed "$REPO" ".github/workflows/other.yml" > "$C/run-$RUN.json"; decide
full_because "#2690 a run of another workflow runs the full suite" "workflow"

# 8. The recorded commit not belonging to the run.
fresh; ahead_proof; mutate "run-$RUN.json" --arg h "$HEAD" '.head_sha = $h'
mutate artifacts.json --arg h "$HEAD" '.artifacts[0].workflow_run.head_sha = $h'; decide
full_because "#2690 a run by hand whose recorded commit is not its own runs the full suite" "belong"
fresh; commit_json "$S" "$T" "$BASE" "$OTHER_T" > "$C/commit-$S.json"; decide
full_because "#2690 a pull request run whose recorded merge commit has another head runs the full suite" "belong"
fresh; printf 'sha=%s\ntree=%s\nrun=%s\n' "$S" "$T" 12345 > "$C/artifact-$RUN.txt"; decide
full_because "#2690 a record naming a different run runs the full suite" "run"
fresh; printf 'tree=%s\n' "$T" > "$C/artifact-$RUN.txt"; decide
full_because "#2690 a record naming no commit runs the full suite" "commit"
fresh; sed -i.bak 's/"head_sha":"[0-9a-f]*"/"head_sha":"ffff000000000000000000000000000000000009"/' "$C/artifacts.json"; decide
full_because "#2690 an index whose run head differs from the run's own runs the full suite" "head"

# 9. This run's own record (a re-run of the same run) is never its own proof.
fresh; sed -i.bak "s/\"id\":$RUN,\"repository_id\"/\"id\":$ME,\"repository_id\"/" "$C/artifacts.json"; decide
full_because "#2690 a run never stands on its own record" "this run"

# 10. A push to main may stand on a pull request run that passed on exactly this tree, the run the
# merge just followed (Dan, 2026-11-10, claude-config#2717), or on the ahead run that pull request
# run stood on (case 4772 below). A run by hand, a push anywhere but main, and a push to main whose
# only proof is another push run all run in full.
fresh; DECIDE_REF=refs/heads/main decide push
grep -qx "reused-run=$RUN" <<< "$out" && [ "$rc" -eq 0 ] \
  && check "#2717 a push to main whose exact tree passed in a pull request run reuses that run" ok \
  || check "#2717 a push to main whose exact tree passed in a pull request run reuses that run" "rc=$rc out=[$out] err=[$err]"
fresh; push_proof; DECIDE_REF=refs/heads/main decide push
full_because "#2717 a push to main whose only proof is another push run runs the full suite" "pull request"
fresh; DECIDE_REF=refs/heads/other decide push
full_because "#2717 a push anywhere but main runs the full suite" "main"
fresh; DECIDE_REF= decide push
full_because "#2717 a push that names no ref runs the full suite" "main"
fresh; DECIDE_REF=refs/heads/main decide push "$OTHER_T"
full_because "#2717 a push to main whose tree differs from the pull request run's runs the full suite" "tree"
for ev in workflow_dispatch schedule; do
  fresh; DECIDE_REF=refs/heads/main decide "$ev"
  full_because "#2690 a $ev run runs the full suite" "pull request"
  [ ! -s "$C/calls" ] \
    && check "#2690 and a $ev run makes no API call" ok \
    || check "#2690 and a $ev run makes no API call" "called: $(tr '\n' ' ' < "$C/calls")"
done

# 11. A tree that is not a full hash is refused before anything is asked.
fresh; decide pull_request "abc"; full_because "#2690 a tree that is not a full hash runs the full suite" "tree"

# 12. gh itself missing is the API failing, not a crash.
fresh; : > "$C/calls"
out="$(FAKE="$C" REUSE_GH="$TMPROOT/bin/no-such-gh" REUSE_REPO="$REPO" REUSE_TREE="$T" REUSE_EVENT=pull_request REUSE_RUN_ID="$ME" REUSE_NODE="$NODE" bash "$HELPER" 2> "$C/err")"; rc=$?
err="$(cat "$C/err")"
full_because "#2690 no gh on the runner runs the full suite" "could not"

# 13. Which runs may be stood on (claude-config#4771). A pull request run, or a run started by hand
# with the ahead input on a merge-line/ branch, and no other kind.
reused_ok(){ # reused_ok <label> [words the log must hold]...
  local label="$1" w; shift
  if [ "$rc" -ne 0 ] || ! grep -qx "reused-run=$RUN" <<< "$out"; then check "$label" "rc=$rc out=[$out] err=[$err]"; return; fi
  for w in "$@"; do
    grep -qF -- "$w" <<< "$err" || { check "$label" "the log does not name '$w': $err"; return; }
  done
  check "$label" ok
}
fresh; ahead_proof; decide
reused_ok "#4771 a run started ahead on a merge-line/ branch, named so and recorded so, is reused, and the log names its ref and who started it" \
  "refs/heads/merge-line/x" "line-runner"
fresh; push_proof; decide
full_because "#4771 a pull request never stands on a push run of its tree" "push run"
# After a hit, a push to main may stand on the ahead run that produced its tree, one hop and never
# two, and only on one the merge line's own account started on a merge-line/ branch: the tree was
# already proved there (claude-config#4772).
fresh; ahead_proof; DECIDE_REF=refs/heads/main decide push
reused_ok "#4772 a push to main stands on the ahead run its account started on a merge-line/ branch, and says who started it" \
  "refs/heads/merge-line/x" "line-runner"
fresh; ahead_proof; jobs_json success > "$C/jobs-$RUN.json"; DECIDE_REF=refs/heads/main decide push
full_because "#4772 a push to main never stands on an ahead run that itself reused" "itself reused"
fresh; jobs_json success > "$C/jobs-$RUN.json"; DECIDE_REF=refs/heads/main decide push
full_because "#4772 a push to main never takes a second hop, through a pull request run that stood on another" "itself reused"
fresh; ahead_proof; mutate "run-$RUN.json" '.actor.login = "someone"'; DECIDE_REF=refs/heads/main decide push
full_because "#4772 a push to main never stands on an ahead run another account started" "someone"
fresh; ahead_proof; mutate "run-$RUN.json" '.triggering_actor.login = "someone"'; DECIDE_REF=refs/heads/main decide push
full_because "#4772 a push to main never stands on an ahead run another account ran again or started" "someone"
fresh; ahead_proof "fix/a-change"; DECIDE_REF=refs/heads/main decide push
full_because "#4772 a push to main never stands on a run started by hand outside merge-line/" "started by hand on 'fix/a-change'"
fresh; ahead_proof; mutate "run-$RUN.json" '.actor.login = "someone"'; decide
full_because "#4772 a pull request never stands on an ahead run another account started either" "someone"
fresh; ahead_proof; rm -f "$C/switch.json"; decide
full_because "#4772 an ahead run is never stood on when main's switch naming the line's accounts cannot be read" "switch"
fresh; ahead_proof; printf '{"enabled":true}\n' > "$C/switch.json"; decide
full_because "#4772 an ahead run is never stood on when main's switch names no accounts" "accounts"
fresh; ahead_proof; printf '{"enabled":true,"accounts":["line-runner",""]}\n' > "$C/switch.json"
mutate "run-$RUN.json" '.actor.login = null | .triggering_actor.login = null'; decide
full_because "#4772 an empty account in main's switch never lets a run GitHub names nobody for be stood on" "one that is empty"
fresh; DECIDE_REF=refs/heads/main decide push
[ "$(grep -c 'merge-ahead.json' "$C/calls")" = 0 ] \
  && check "#4772 a pull request run's proof needs no read of the switch" ok \
  || check "#4772 a pull request run's proof needs no read of the switch" "called: $(tr '\n' ' ' < "$C/calls")"

# This repository's own switch (.claude/merge-ahead.json, claude-config#5018), served as main will
# hold it: a run started ahead by each account it lists is stood on, by a pull request and by a
# push to main, and one any other account started is not. tests/test-merge-line-switch.sh holds
# the rest of the file.
OWN_SWITCH="$DIR/../.claude/merge-ahead.json"
own_accounts="$(jq -r '.accounts[] | strings' "$OWN_SWITCH" 2> /dev/null)"
[ -n "$own_accounts" ] \
  && check "#5018 this repository's own switch names the accounts whose ahead runs are stood on" ok \
  || check "#5018 this repository's own switch names the accounts whose ahead runs are stood on" "no account could be read from $OWN_SWITCH"
own_proof(){ # own_proof <login> -> an ahead run that login started, against this repository's switch
  fresh; ahead_proof; cp "$OWN_SWITCH" "$C/switch.json" 2> /dev/null || rm -f "$C/switch.json"
  mutate "run-$RUN.json" --arg a "$1" '.actor.login = $a | .triggering_actor.login = $a'; record_set actor "$1"
}
while IFS= read -r who; do
  [ -n "$who" ] || continue
  own_proof "$who"; decide
  reused_ok "#5018 a pull request stands on an ahead run started by $who, whom this repository's switch lists" "refs/heads/merge-line/x" "$who"
  own_proof "$who"; DECIDE_REF=refs/heads/main decide push
  reused_ok "#5018 a push to main stands on an ahead run started by $who, whom this repository's switch lists" "refs/heads/merge-line/x" "$who"
done <<< "$own_accounts"
own_proof an-account-the-switch-does-not-list; decide
full_because "#5018 an ahead run started by an account this repository's switch does not list is never stood on" "an-account-the-switch-does-not-list"

# The ahead input leaves two marks, the run's name and a line of its record, and both are needed.
# A run by hand without the input, or with it false, has neither: GitHub's own title and ahead=false.
fresh; ahead_proof; mutate "run-$RUN.json" '.display_title = "tests"'; record_set ahead false; decide
full_because "#4771 a run by hand started without the ahead input, or with it false, is never stood on" "without the ahead input"
fresh; ahead_proof; record_set ahead false; decide
full_because "#4771 a run named as started ahead whose record says ahead=false is never stood on" "its record says ahead='false'"
fresh; ahead_proof; record_drop ahead; decide
full_because "#4771 a run named as started ahead whose record has no ahead line is never stood on" "its record says ahead=''"
fresh; ahead_proof; mutate "run-$RUN.json" '.display_title = "tests"'; decide
full_because "#4771 a run recorded as started ahead whose name does not say so is never stood on" "its name is 'tests'"
fresh; ahead_proof; mutate "run-$RUN.json" '.display_title = "ahead merge-line/y"'; decide
full_because "#4771 a run named as started ahead on another branch than its own is never stood on" "its name is 'ahead merge-line/y'"

# Only on a merge-line/ branch, and the record's ref must be that branch.
fresh; ahead_proof "fix/a-change"; decide
full_because "#4771 a run started ahead on a branch outside merge-line/ is never stood on" "started by hand on 'fix/a-change'"
fresh; ahead_proof "x/merge-line/y"; decide
full_because "#4771 a run started ahead on a branch that only holds merge-line/ inside its name is never stood on" "started by hand on 'x/merge-line/y'"
fresh; ahead_proof; record_set ref refs/heads/merge-line/other; decide
full_because "#4771 a run started ahead whose record names another branch is never stood on" "names ref 'refs/heads/merge-line/other'"
fresh; ahead_proof; record_set ref refs/tags/merge-line/x; decide
full_because "#4771 a run started ahead on a tag named like a merge-line/ branch is never stood on" "names ref 'refs/tags/merge-line/x'"

# Only the merge the line builds (claude-config#5018). A run by hand has no pull request base, so
# tests.yml runs alone only the suite sections changed since its commit's first parent. A commit
# that is no merge of two leaves the sections its earlier commits changed never run alone.
fresh; ahead_proof; commit_json "$S" "$T" "$BASE" > "$C/commit-$S.json"; decide
full_because "#5018 a run started ahead on a commit with one parent, the tip of a branch of several commits, is never stood on" "has 1 parent"
fresh; ahead_proof; commit_json "$S" "$T" "$BASE" > "$C/commit-$S.json"; DECIDE_REF=refs/heads/main decide push
full_because "#5018 a push to main never stands on a run started ahead on a commit with one parent either" "has 1 parent"
fresh; ahead_proof; commit_json "$S" "$T" "$BASE" "$HEAD" "$OTHER_T" > "$C/commit-$S.json"; decide
full_because "#5018 a run started ahead on a merge of three is never stood on" "has 3 parent"
fresh; ahead_proof; commit_json "$S" "$T" > "$C/commit-$S.json"; decide
full_because "#5018 a run started ahead on a commit with no parent is never stood on" "has 0 parent"
fresh; ahead_proof; mutate "commit-$S.json" 'del(.parents)'; decide
full_because "#5018 a run started ahead on a commit whose parents GitHub does not list is never stood on" "tested ahead, could not be read"

# The first parent of that merge must hold the tree of this run's base (claude-config#5018). Two
# parents is the line's shape, not proof of what the run was built on: a merge made by hand whose
# first parent already holds the change has two parents as well, and the step that runs each
# changed suite section alone read that run's change from its first parent, so it ran nothing
# alone. tests.yml hands this run's base over, the one its own such step reads from.
fresh; ahead_proof; decide
reused_ok "#5018 a pull request stands on a run started ahead whose first parent holds the tree of the pull request's base, and the log names both commits" \
  "$BASE" "$NOW_BASE"
fresh; ahead_proof; DECIDE_REF=refs/heads/main decide push
reused_ok "#5018 a push to main stands on a run started ahead whose first parent holds the tree main had before the push, and the log names both commits" \
  "$BASE" "$NOW_BASE"
fresh; ahead_proof; DECIDE_BASE="$BASE" decide
reused_ok "#5018 a run started ahead on a merge whose first parent is this run's base itself, as one built by hand on main's tip is, is stood on" "$BASE"
fresh; ahead_proof; commit_json "$BASE" "$OTHER_T" "$OLDER" > "$C/commit-$BASE.json"; decide
full_because "#5018 a run started ahead on a merge whose first parent already holds the change, a tree this pull request's base does not hold, is never stood on" \
  "holds tree $OTHER_T, and this run's base $NOW_BASE holds tree $BASE_T"
fresh; ahead_proof; commit_json "$BASE" "$OTHER_T" "$OLDER" > "$C/commit-$BASE.json"; DECIDE_REF=refs/heads/main decide push
full_because "#5018 a push to main never stands on a run started ahead whose first parent holds another tree than main had before the push" \
  "holds tree $OTHER_T, and this run's base $NOW_BASE holds tree $BASE_T"
fresh; ahead_proof; commit_json "$NOW_BASE" "$OTHER_T" "$OLDER" > "$C/commit-$NOW_BASE.json"; decide
full_because "#5018 a run started ahead is never stood on once this run's base holds another tree than the one it was built on" \
  "this run's base $NOW_BASE holds tree $OTHER_T"
# The first parent, never the second: the base's tree under the second parent proves nothing.
fresh; ahead_proof; commit_json "$S" "$T" "$HEAD" "$BASE" > "$C/commit-$S.json"
commit_json "$HEAD" "$OTHER_T" "$OLDER" > "$C/commit-$HEAD.json"; decide
full_because "#5018 a run started ahead whose second parent, not its first, holds the base's tree is never stood on" "first parent $HEAD"
fresh; ahead_proof; DECIDE_BASE="" decide
full_because "#5018 a run started ahead is never stood on by a run that was handed no base" "named '' as its base"
[ "$(grep -c "git/commits/$BASE" "$C/calls")" = 0 ] \
  && check "#5018 and with no base named the first parent is not read" ok \
  || check "#5018 and with no base named the first parent is not read" "called: $(tr '\n' ' ' < "$C/calls")"
fresh; ahead_proof; DECIDE_BASE=main decide
full_because "#5018 a base that is a branch's name, not a commit, stands on no run started ahead" "named 'main' as its base"
fresh; ahead_proof; DECIDE_BASE=0000000000000000000000000000000000000000 decide
full_because "#5018 a base GitHub has no commit for, as a first push names, stands on no run started ahead" "could not read commit 0000000000000000000000000000000000000000, this run's base"
fresh; ahead_proof; rm "$C/commit-$NOW_BASE.json"; decide
full_because "#5018 the read of this run's base failing runs the full suite" "could not read commit $NOW_BASE, this run's base"
fresh; ahead_proof; rm "$C/commit-$BASE.json"; decide
full_because "#5018 the read of the first parent failing runs the full suite" "could not read commit $BASE, the first parent"
fresh; ahead_proof; printf '{"sha":"%s"}\n' "$BASE" > "$C/commit-$BASE.json"; decide
full_because "#5018 a first parent whose answer names no tree runs the full suite" "could not read commit $BASE, the first parent"
fresh; ahead_proof; printf 'not json at all\n' > "$C/commit-$NOW_BASE.json"; decide
full_because "#5018 a base whose answer is not JSON runs the full suite" "could not read commit $NOW_BASE, this run's base"
fresh; ahead_proof; mutate "commit-$S.json" '.parents[0] = {}'; decide
full_because "#5018 a run started ahead whose first parent GitHub does not name is never stood on" "names no first parent"
# A pull request run's proof is judged as it always was: it needs no base and reads none.
fresh; DECIDE_BASE="" decide
reused_ok "#5018 a pull request run is still stood on by a run that was handed no base"
[ "$(grep -c -e "git/commits/$BASE" -e "git/commits/$NOW_BASE" "$C/calls")" = 0 ] \
  && check "#5018 and a pull request run's proof reads neither its first parent nor a base" ok \
  || check "#5018 and a pull request run's proof reads neither its first parent nor a base" "called: $(tr '\n' ' ' < "$C/calls")"
fresh; commit_json "$NOW_BASE" "$OTHER_T" "$OLDER" > "$C/commit-$NOW_BASE.json"; DECIDE_REF=refs/heads/main decide push
reused_ok "#5018 a push to main still stands on a pull request run of its tree whatever its own base holds"

# R9: a run that itself stood on an earlier run is never stood on, so reuse never chains.
fresh; jobs_json success > "$C/jobs-$RUN.json"; decide
full_because "#4771 a run that itself reused an earlier run is never stood on" "itself reused"
fresh; mutate "jobs-$RUN.json" --arg s "$STEP" 'del(.jobs[].steps[] | select(.name == $s))'; decide
full_because "#4771 a run none of whose jobs has the reuse step is never stood on" "has the step"
fresh; mutate "jobs-$RUN.json" --arg s "$STEP" '(.jobs[1].steps[] | select(.name == $s) | .conclusion) = "success"'; decide
full_because "#4771 a run one of whose jobs reused is never stood on" "itself reused"
fresh; mutate "jobs-$RUN.json" '.total_count = 101'; decide
full_because "#4771 a run whose jobs do not all fit the one page read is never stood on" "do not fit the one page"
fresh; rm "$C/jobs-$RUN.json"; decide
full_because "#4771 the jobs read failing runs the full suite" "could not read the jobs of run"
fresh; printf 'not json at all\n' > "$C/jobs-$RUN.json"; decide
full_because "#4771 a jobs answer that is not JSON runs the full suite" "could not read the answer for the jobs"

# Only a run that passed on its first attempt.
fresh; mutate "run-$RUN.json" '.run_attempt = 2'; decide
full_because "#4771 a run that passed on a second attempt is never stood on" "passed on attempt 2"
fresh; mutate "run-$RUN.json" 'del(.run_attempt)'; decide
full_because "#4771 a run that names no attempt is never stood on" "passed on attempt null"

# The workflow files of the tested commit must be main's.
fresh; contents_json "$OTHER_W" > "$C/contents-$S.json"; decide
full_because "#4771 a pull request run whose tree holds other workflow files than main's is never stood on" "main's"
fresh; ahead_proof; contents_json "$OTHER_W" > "$C/contents-$S.json"; decide
full_because "#4771 a run started ahead whose tree holds other workflow files than main's is never stood on" "main's"
fresh; contents_json "$OTHER_W" > "$C/contents-main.json"; decide
full_because "#4771 a run whose workflow files main has since moved on from is never stood on" "main's"
fresh; rm "$C/contents-$S.json"; decide
full_because "#4771 the read of the tested commit's workflow files failing runs the full suite" "could not read the workflow files of commit"
fresh; rm "$C/contents-main.json"; decide
full_because "#4771 the read of main's workflow files failing runs the full suite" "could not read the workflow files of main"
fresh; printf 'not json at all\n' > "$C/contents-main.json"; decide
full_because "#4771 a workflow files answer that is not JSON runs the full suite" "could not read the workflow files of main"
fresh; printf '[{"name":"workflows","sha":"%s","type":"file"}]\n' "$W" > "$C/contents-$S.json"; decide
full_because "#4771 a listing with no workflows folder runs the full suite" "could not read the workflow files of commit"

# The Node the earlier run's suites ran on must be this run's.
fresh; record_set node v22.21.0; decide
full_because "#4771 a run whose suites ran on another Node is never stood on" "on Node v22.21.0, and this run has Node $NODE"
fresh; record_set node ""; decide
full_because "#4771 a record that names no Node is never stood on" "names no Node"
fresh; printf 'sha=%s\ntree=%s\nrun=%s\n' "$S" "$T" "$RUN" > "$C/artifact-$RUN.txt"; decide
full_because "#4771 a record written before records named a Node is never stood on" "names no Node"
for node in "" "24.11.1" "v24.11.1 extra"; do
  fresh; DECIDE_NODE="$node" decide
  full_because "#4771 a run handed '$node' as its own Node runs the full suite" "this run named '$node' as its Node"
  [ ! -s "$C/calls" ] \
    && check "#4771 and a run handed '$node' as its own Node makes no API call" ok \
    || check "#4771 and a run handed '$node' as its own Node makes no API call" "called: $(tr '\n' ' ' < "$C/calls")"
done

# The step name the helper looks for in an earlier run's jobs is the workflow's own, or every run
# would read as one whose jobs have no such step, and nothing would ever be reused.
helper_step="$(sed -n 's/^reuse_step="\(.*\)"$/\1/p' "$HELPER")"
if [ -z "$helper_step" ]; then
  check "#4771 the reuse step the helper looks for is a step of tests.yml" "the helper names no reuse_step"
elif [ "$helper_step" != "$STEP" ]; then
  check "#4771 the reuse step the helper looks for is a step of tests.yml" "the helper looks for '$helper_step' and this suite's jobs hold '$STEP'"
elif ! grep -qxF -- "      - name: $helper_step" "$DIR/../.github/workflows/tests.yml"; then
  check "#4771 the reuse step the helper looks for is a step of tests.yml" "tests.yml has no step named '$helper_step'"
else
  check "#4771 the reuse step the helper looks for is a step of tests.yml" ok
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
