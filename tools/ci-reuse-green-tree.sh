#!/usr/bin/env bash
# ci-reuse-green-tree.sh: may this pull request run, or this push to main, stand on an earlier green
# run of EXACTLY the same tree, rather than running every suite again? (claude-config#2690, #2717,
# #4772)
#
# Dan's choice, 2026-11-10: keep the merge gate that refuses a head behind main (#766) exactly as it
# is, and make the run that follows `gh pr update-branch` cheap instead, when the tree it produces has
# already passed. L312: skip only on PROOF of an identical tree, never on a path or a trigger.
#
# The proof, every part read from GitHub at the moment of deciding:
#   1. an index artifact named green-tree-<tree>, which tests.yml's `suite` job uploads only at the
#      end of a FULL run whose deal and every part passed (never from a run that itself reused);
#   2. the run that uploaded it, read by its id: completed, conclusion success, on its first
#      attempt, this repository's own .github/workflows/tests.yml, and its head repository this
#      one, never a fork's; not this run itself; and the same head the index names;
#   3. the kind of run it is (claude-config#4771): a pull request run, or a run started by hand
#      with the ahead input on a merge-line/ branch. A run object carries no inputs, so the input
#      is read from the two marks tests.yml leaves, the run's name "ahead <branch>" and its
#      record's ahead=true with that branch as its ref, and both are needed. A run by hand must
#      also have been started, and never run again, by an account main's merge line switch
#      (.claude/merge-ahead.json) lists in its accounts, read from main at the moment of deciding;
#      a switch that cannot be read, or names none, stands on no run by hand. No other kind of
#      run is ever stood on;
#   4. that run's jobs: it ran the suites itself. A run that stood on an earlier one runs the step
#      named in reuse_step below and a full run skips it, so reuse never chains;
#   5. the Node its suites ran on, from its record, which must be this run's: Node comes with the
#      runner's image, so two runs of one tree can be on two versions;
#   6. the commit that run tested, recorded in the artifact and then read from GitHub BY ITS SHA
#      (L179): it must hold exactly this tree, and it must belong to that run, which is the run's
#      own head for a run by hand, and for a pull request the merge commit GitHub tested, whose
#      parents include that run's head. A run by hand's commit must also be a merge of exactly
#      two parents, the shape the merge line builds (claude-config#5018): such a run has no pull
#      request base, so tests.yml runs alone only the suite sections changed since its commit's
#      first parent, and the tip of a branch of several commits had the sections its earlier
#      commits changed never run alone. For the same reason that first parent must hold the tree
#      of THIS run's base, the commit tests.yml's own such step would read the change from (the
#      pull request's base, or what main was at before the push), each read from GitHub by its
#      sha: a merge made by hand whose first parent already holds the change has two parents
#      too, and its run ran no section alone;
#   7. the workflow files of that commit, which must be main's as main stands now: a tree that
#      changes how the suites are run is never proof for another run.
# Anything else, including any API call failing or an answer that will not parse, is the full suite.
#
# A pull request run consumes either kind of proof, and so does a push to main: the merge it follows
# was tested as exactly this tree, so that run is the verdict for this commit, and a red main still
# names its commit (claude-config#594), since a commit whose tree never passed runs in full. Dan
# chose a pull request run only on 2026-11-10 (claude-config#2717). The merge line adds one more
# (claude-config#4772): after a merge line hit, the pull request's own run stood on the ahead run, so
# the push stands on that same ahead run, one hop, never two (rule 4 refuses a run that itself
# reused), and only on one the line's account started on a merge-line/ branch (rule 3). A sync push
# from a Mac makes a tree no run tested, so it runs in full. A push anywhere else and a run by hand
# always run in full.
#
# Input, from the environment:
#   REUSE_REPO    owner/name the run belongs to (github.repository)
#   REUSE_TREE    the tree this run would test (git rev-parse HEAD^{tree} of its checkout)
#   REUSE_EVENT   github.event_name
#   REUSE_REF     github.ref, read for a push: only a push to refs/heads/main reuses
#   REUSE_RUN_ID  github.run_id, so a run never stands on its own record
#   REUSE_NODE    this run's Node (node --version); a run that names none reuses nothing
#   REUSE_BASE    this run's base, a commit: github.event.pull_request.base.sha, or for a push
#                 github.event.before. Read only to stand on a run started ahead (rule 6); a run
#                 that names none stands on no such run
#   REUSE_GH      the gh to call (default gh); the tests point it at a fake
# Output: on a reuse ONLY, three lines on stdout for GITHUB_OUTPUT, reused-run=, reused-sha= and
# reused-url=. Every decision, either way, is explained on stderr, which is the job's log.
# Exit 0 for both decisions; the workflow treats any other exit as the full suite as well.
set -uo pipefail

gh="${REUSE_GH:-gh}"
repo="${REUSE_REPO:-}"
tree="${REUSE_TREE:-}"
event="${REUSE_EVENT:-}"
ref="${REUSE_REF:-}"
me="${REUSE_RUN_ID:-}"
node="${REUSE_NODE:-}"
base="${REUSE_BASE:-}"
workflow_path=".github/workflows/tests.yml"
# The step of tests.yml that only a run standing on an earlier one runs.
reuse_step="Reused a green run of this exact tree"

full(){ echo "Running the full suite: $*" >&2; exit 0; }
is_sha(){ [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }
# The shape tests.yml accepts before it writes a Node into a record.
is_node(){ [[ "$1" =~ ^v[0-9]+(\.[0-9]+)*$ ]]; }

case "$event" in
  pull_request) ;;
  push) [ "$ref" = refs/heads/main ] \
      || full "only a push to main reuses an earlier green run, and this push is to '${ref:-no ref named}'." ;;
  *) full "only a pull request run or a push to main reuses an earlier green run, and this is a '$event' run." ;;
esac
is_sha "$tree" || full "the tree to test came through as '$tree', which is not a full hash."
[ -n "$repo" ] || full "no repository was named."
is_node "$node" || full "this run named '$node' as its Node, which is not a version, and an earlier run counts only on the same Node."
command -v jq > /dev/null 2>&1 || full "could not read GitHub's answers: jq is not installed."

name="green-tree-$tree"

# 1. The index. Newest first; only the newest live record is considered, so an odd one is a full
# suite rather than a hunt for one that passes.
arts="$("$gh" api "repos/$repo/actions/artifacts?name=$name&per_page=20" 2> /dev/null)" \
  || full "could not search for a record of tree $tree (the artifacts API call failed)."
art="$(jq -c '[.artifacts[] | select(.expired == false)] | sort_by(.created_at) | reverse | .[0] // empty' <<< "$arts" 2> /dev/null)" \
  || full "could not read the artifacts API's answer for tree $tree."
[ -n "$art" ] || full "no earlier green run of tree $tree is on record (no live $name artifact)."
run_id="$(jq -r '.workflow_run.id // empty' <<< "$art")"
index_head="$(jq -r '.workflow_run.head_sha // empty' <<< "$art")"
[[ "$run_id" =~ ^[0-9]+$ ]] || full "the record of tree $tree names no run."
[ "$run_id" != "$me" ] || full "the only record of tree $tree is this run's own."

# 2. The run, read by its id.
run="$("$gh" api "repos/$repo/actions/runs/$run_id" 2> /dev/null)" \
  || full "could not read run $run_id, which recorded tree $tree."
fields="$(jq -r '[.status, (.conclusion // ""), .path, .repository.full_name, (.head_repository.full_name // ""), .head_sha, .event, .html_url, .run_attempt, (.head_branch // ""), (.actor.login // ""), (.triggering_actor.login // ""), (.display_title // "")] | map(tostring) | join("\u001f")' <<< "$run" 2> /dev/null)" \
  || full "could not read the answer for run $run_id."
# Split on the unit separator, never a tab: a tab is whitespace to read, so two in a row (an empty
# conclusion, a deleted fork's null head repository) would collapse and shift every later field.
# The title is last because it is free text: whatever it holds stays in its own field.
IFS=$'\x1f' read -r status conclusion path run_repo head_repo run_head run_event url attempt branch actor trigger title <<< "$fields"
[ "$status" = completed ] || full "run $run_id, which recorded tree $tree, is $status, not completed."
[ "$conclusion" = success ] || full "run $run_id, which recorded tree $tree, ended in ${conclusion:-no conclusion}, not success."
[ "$path" = "$workflow_path" ] || full "run $run_id is of workflow $path, not $workflow_path."
[ "$run_repo" = "$repo" ] || full "run $run_id belongs to $run_repo, not $repo."
[ "$head_repo" = "$repo" ] || full "run $run_id tested a fork's head ($head_repo), and a fork's run is never proof here."
is_sha "$run_head" || full "run $run_id has no head commit."
[ "$run_head" = "$index_head" ] || full "run $run_id's head is $run_head but its record names head $index_head."
[ "$attempt" = 1 ] || full "run $run_id passed on attempt $attempt, and only a run that passed on its first attempt is stood on."

# 3. The kind of run it is.
case "$run_event" in
  pull_request) ;;
  workflow_dispatch)
    [[ "$branch" == merge-line/?* ]] \
      || full "run $run_id was started by hand on '$branch', and only one started ahead on a merge-line/ branch is stood on."
    [ "$title" = "ahead $branch" ] \
      || full "run $run_id was started by hand without the ahead input: its name is '$title', not 'ahead $branch'."
    # Who started it, against the accounts main's switch names: anyone who can push may start a
    # run by hand, and only the merge line's own runs are stood on.
    switch="$("$gh" api "repos/$repo/contents/.claude/merge-ahead.json?ref=refs/heads/main" -H "Accept: application/vnd.github.raw" 2> /dev/null)" \
      || full "could not read main's merge line switch (.claude/merge-ahead.json), which names the accounts whose runs started ahead are stood on."
    jq -e '(.accounts | type) == "array" and (.accounts | length) > 0 and all(.accounts[]; type == "string" and length > 0)' <<< "$switch" > /dev/null 2>&1 \
      || full "main's merge line switch names no accounts, or names one that is empty, so no run started ahead is stood on."
    for who in "$actor" "$trigger"; do
      jq -e --arg a "$who" '.accounts | index($a)' <<< "$switch" > /dev/null 2>&1 \
        || full "run $run_id was started ahead by '${actor:-nobody GitHub names}' and run by '${trigger:-nobody GitHub names}', and only an account main's merge line switch lists is stood on."
    done
    ;;
  *) full "run $run_id is a $run_event run, and only a pull request run, or a run started ahead on a merge-line/ branch, is stood on." ;;
esac

# 4. Its jobs: it ran the suites itself. One page holds a full run's jobs several times over, so
# a run with more is not read further.
jobs="$("$gh" api "repos/$repo/actions/runs/$run_id/attempts/1/jobs?per_page=100" 2> /dev/null)" \
  || full "could not read the jobs of run $run_id, which say whether it ran the suites itself."
ran="$(jq -r --arg step "$reuse_step" '
  if (.total_count | type) != "number" or .total_count != (.jobs | length) then "more than one page"
  else [.jobs[].steps[]? | select(.name == $step) | .conclusion // ""]
    | if length == 0 then "no such step" elif all(. == "skipped") then "itself" else "reused" end
  end' <<< "$jobs" 2> /dev/null)" \
  || full "could not read the answer for the jobs of run $run_id."
case "$ran" in
  itself) ;;
  reused) full "run $run_id itself reused an earlier run, and a run that did is never stood on." ;;
  "no such step") full "no job of run $run_id has the step '$reuse_step', so it cannot be told whether it ran the suites itself." ;;
  *) full "the jobs of run $run_id do not fit the one page read, so it cannot be told whether it ran the suites itself." ;;
esac

# 5. Its record: what it was started as, and the Node its suites ran on.
dl="$(mktemp -d "${TMPDIR:-/tmp}/reuse-green-tree.XXXXXXXX")" || full "could not make a directory to download the record into."
trap 'rm -rf "$dl"' EXIT
"$gh" run download "$run_id" -R "$repo" -n "$name" -D "$dl" > /dev/null 2>&1 \
  || full "could not download the record $name from run $run_id."
[ -f "$dl/tested.txt" ] || full "could not find tested.txt in the record from run $run_id."
recorded(){ sed -n "/^$1=/{s/^$1=//p;q;}" "$dl/tested.txt"; }
tested="$(recorded sha)"
recorded_run="$(recorded run)"
is_sha "$tested" || full "the record from run $run_id names no tested commit."
[ "$recorded_run" = "$run_id" ] || full "the record names run '$recorded_run', but it was uploaded by run $run_id."
if [ "$run_event" = workflow_dispatch ]; then
  recorded_ahead="$(recorded ahead)"
  recorded_ref="$(recorded ref)"
  [ "$recorded_ahead" = true ] \
    || full "run $run_id is named as started ahead, but its record says ahead='$recorded_ahead', not true."
  [ "$recorded_ref" = "refs/heads/$branch" ] \
    || full "run $run_id is named as started ahead on $branch, but its record names ref '$recorded_ref', not refs/heads/$branch."
fi
recorded_node="$(recorded node)"
is_node "$recorded_node" || full "the record from run $run_id names no Node its suites ran on (it says '$recorded_node')."
[ "$recorded_node" = "$node" ] || full "run $run_id ran its suites on Node $recorded_node, and this run has Node $node."

# 6. The commit it tested, read from GitHub by the sha its record names.
commit="$("$gh" api "repos/$repo/git/commits/$tested" 2> /dev/null)" \
  || full "could not read commit $tested, which run $run_id tested."
commit_tree="$(jq -r '.tree.sha // empty' <<< "$commit" 2> /dev/null)" \
  || full "could not read the answer for commit $tested."
[ "$commit_tree" = "$tree" ] || full "commit $tested, which run $run_id tested, holds tree ${commit_tree:-none}, not $tree."
if [ "$tested" != "$run_head" ]; then
  [ "$run_event" = pull_request ] \
    || full "commit $tested does not belong to run $run_id, a $run_event run whose own commit is $run_head."
  jq -e --arg h "$run_head" '[.parents[].sha] | index($h)' <<< "$commit" > /dev/null 2>&1 \
    || full "commit $tested does not belong to run $run_id: it is not a merge of that run's head $run_head."
fi
# A run by hand has no pull request base, so tests.yml runs alone only the suite sections changed
# since its commit's first parent. The merge line builds each tree it tests as one merge of two
# parents, the pull request holding the turn and then the one behind it, and no other shape is
# stood on: the tip of a branch of several commits had the sections its earlier commits changed
# never run alone.
if [ "$run_event" = workflow_dispatch ]; then
  parents="$(jq -r 'if (.parents | type) == "array" then .parents | length else "unread" end' <<< "$commit" 2> /dev/null)" || parents=unread
  case "$parents" in
    2) ;;
    ''|unread) full "the parents of commit $tested, which run $run_id tested ahead, could not be read, and only a merge of exactly two parents is stood on." ;;
    *) full "commit $tested, which run $run_id tested ahead, has $parents parent(s), and only a merge of exactly two, the shape the merge line builds, is stood on." ;;
  esac
  # Two parents is the shape, not proof of what the run was built on. Its sections were run alone
  # against its first parent, and this run's would be against its base, so the two must hold one
  # tree: the line builds on the head of the pull request holding the turn, and main after that
  # one's squash holds the same tree under another commit, which is why trees are compared.
  is_sha "$base" \
    || full "this run named '$base' as its base, which is not a commit, and a run started ahead is stood on only when its first parent holds the tree of this run's base."
  first="$(jq -r '.parents[0].sha // empty' <<< "$commit" 2> /dev/null)" || first=""
  is_sha "$first" || full "commit $tested, which run $run_id tested ahead, names no first parent."
  tree_of(){ # tree_of <commit> -> the tree it holds, or nothing
    local c
    c="$("$gh" api "repos/$repo/git/commits/$1" 2> /dev/null)" || return 1
    jq -r '.tree.sha // empty' <<< "$c" 2> /dev/null
  }
  first_tree="$(tree_of "$first")" && is_sha "$first_tree" \
    || full "could not read commit $first, the first parent of commit $tested, which run $run_id tested ahead."
  base_tree="$(tree_of "$base")" && is_sha "$base_tree" \
    || full "could not read commit $base, this run's base."
  [ "$first_tree" = "$base_tree" ] \
    || full "commit $tested, which run $run_id tested ahead, was built on its first parent $first, which holds tree $first_tree, and this run's base $base holds tree $base_tree, so the suite sections that run ran alone are not the ones this run would."
fi

# 7. Its workflow files against main's. GitHub's listing of .github gives the workflows folder the
# hash of everything in it, so two equal hashes are two equal sets of workflow files.
workflows_at(){ # workflows_at <ref> -> that hash, or nothing
  local listing
  listing="$("$gh" api "repos/$repo/contents/.github?ref=$1" 2> /dev/null)" || return 1
  jq -r '[.[] | select(.name == "workflows" and .type == "dir") | .sha] | if length == 1 then .[0] else empty end' <<< "$listing" 2> /dev/null
}
tested_workflows="$(workflows_at "$tested")" && is_sha "$tested_workflows" \
  || full "could not read the workflow files of commit $tested, which run $run_id tested."
main_workflows="$(workflows_at refs/heads/main)" && is_sha "$main_workflows" \
  || full "could not read the workflow files of main."
[ "$tested_workflows" = "$main_workflows" ] \
  || full "the workflow files of commit $tested, which run $run_id tested, are not main's ($tested_workflows against $main_workflows)."

started=""
if [ "$run_event" = workflow_dispatch ]; then
  started=" That run was started ahead on refs/heads/$branch by ${actor:-nobody GitHub names}, on a merge whose first parent $first holds the tree of this run's base $base."
fi
echo "Reusing run $run_id ($url): it passed on commit $tested, whose tree is exactly this run's tree $tree. The suites are NOT run again in this run.$started" >&2
printf 'reused-run=%s\nreused-sha=%s\nreused-url=%s\n' "$run_id" "$tested" "$url"
