#!/usr/bin/env bash
set -uo pipefail

gh="${REUSE_GH:-gh}"
repo="${REUSE_REPO:-}"
event="${REUSE_EVENT:-}"
sha="${REUSE_SHA:-}"
head="${REUSE_HEAD:-}"
author="${REUSE_AUTHOR:-}"
workflow_ref="${REUSE_WORKFLOW_REF:-}"
me="${REUSE_RUN_ID:-}"
jobs_named="${REUSE_JOBS:-}"
now="${REUSE_NOW:-$(date +%s)}"
STANDS_SECONDS=86400

full(){ echo "Running in full: $*" >&2; exit 0; }
is_sha(){ [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }

[ "$event" = pull_request ] \
  || full "only a pull request's own run stands on a run started ahead of it, and this is a '$event' run."
[ -n "$repo" ] || full "no repository was named."
is_sha "$sha" || full "the commit this run tests came through as '$sha', which is not a whole commit id."
is_sha "$head" || full "this run names no head of its pull request (it says '$head')."
[ -n "$author" ] || full "this run names no author of its pull request, and only a run that author started is stood on."
[[ "$now" =~ ^[0-9]+$ ]] || full "this runner's clock came through as '$now', which is not a time."
command -v jq > /dev/null 2>&1 || full "could not read GitHub's answers: jq is not installed."

path="${workflow_ref#"$repo"/}"; path="${path%%@*}"
[[ "$workflow_ref" == "$repo"/* ]] && [[ "$path" =~ ^\.github/workflows/[A-Za-z0-9_.-]+\.ya?ml$ ]] \
  || full "this run's workflow came through as '$workflow_ref', which names no workflow file of $repo under .github/workflows."
file="${path##*/}"

wanted=()
while IFS= read -r name; do
  name="${name#"${name%%[![:space:]]*}"}"; name="${name%"${name##*[![:space:]]}"}"
  [ -z "$name" ] || wanted+=("$name")
done <<< "${jobs_named//,/$'\n'}"
[ "${#wanted[@]}" -gt 0 ] || full "this run names no job to stand for, and a reuse stands only for jobs the run started ahead ran itself."

parents_of(){ jq -r '[.parents[]?.sha] | join(" ")' <<< "$1" 2> /dev/null; }
tree_of(){ jq -r '.tree.sha // empty' <<< "$1" 2> /dev/null; }

mine="$("$gh" api "repos/$repo/git/commits/$sha" 2> /dev/null)" \
  || full "could not read commit $sha, which this run tests."
tree="$(tree_of "$mine")"
is_sha "$tree" || full "commit $sha, which this run tests, names no tree."
read -r -a mine_parents <<< "$(parents_of "$mine")"
[ "${#mine_parents[@]}" -eq 2 ] \
  || full "commit $sha, which this run tests, has ${#mine_parents[@]} parent(s), and only a merge of the base and the pull request's head is stood for."
base="${mine_parents[0]}"
[ "${mine_parents[1]}" = "$head" ] \
  || full "the second parent of commit $sha, which this run tests, is ${mine_parents[1]}, which is not the pull request's head $head."
is_sha "$base" || full "commit $sha, which this run tests, names no base as its first parent."

listed="$("$gh" api "repos/$repo/actions/workflows/$file/runs?event=workflow_dispatch&status=success&per_page=100" 2> /dev/null)" \
  || full "could not list the runs of $path started by hand."
found="$(jq -c --arg t "$tree" --arg me "$me" '
  if (.workflow_runs | type) != "array" then error("no list") else
  [.workflow_runs[] | select((.head_branch // "") | startswith("merge-line/")) | select(.head_commit.tree_id == $t) | select((.id | tostring) != $me)]
  | sort_by(.created_at) | reverse | .[0] // empty end' <<< "$listed" 2> /dev/null)" \
  || full "could not read GitHub's list of the runs of $path started by hand."
[ -n "$found" ] || full "no run of $path started ahead on a merge-line/ branch tested tree $tree, the tree of head $head on base $base."
run_id="$(jq -r '.id // empty' <<< "$found")"
listed_head="$(jq -r '.head_sha // empty' <<< "$found")"
[[ "$run_id" =~ ^[0-9]+$ ]] || full "the run listed for tree $tree names no id."

run="$("$gh" api "repos/$repo/actions/runs/$run_id" 2> /dev/null)" \
  || full "could not read run $run_id, which the list names for tree $tree."
fields="$(jq -r '[.status, (.conclusion // ""), .path, .repository.full_name, (.head_repository.full_name // ""), .head_sha, .event, .run_attempt, (.head_branch // ""), (.actor.login // ""), (.triggering_actor.login // ""), (.created_at // "")] | map(tostring) | join("\u001f")' <<< "$run" 2> /dev/null)" \
  || full "could not read the answer for run $run_id."
IFS=$'\x1f' read -r status conclusion run_path run_repo head_repo run_head run_event attempt branch actor trigger created <<< "$fields"
[ "$status" = completed ] || full "run $run_id is $status, not completed."
[ "$conclusion" = success ] || full "run $run_id ended in ${conclusion:-no conclusion}, not success."
[ "$run_path" = "$path" ] || full "run $run_id is of workflow $run_path, not $path."
[ "$run_repo" = "$repo" ] || full "run $run_id belongs to $run_repo, not $repo."
[ "$head_repo" = "$repo" ] || full "run $run_id tested the head of '${head_repo:-no repository GitHub names}', and a fork's run is never stood on."
[ "$run_event" = workflow_dispatch ] || full "run $run_id is a $run_event run, and only a run started by hand ahead of the pull request is stood on."
[[ "$branch" == merge-line/?* ]] || full "run $run_id was started by hand on '$branch', and only one started on a merge-line/ branch is stood on."
[ "$attempt" = 1 ] || full "run $run_id passed on attempt $attempt, and only a run that passed on its first attempt is stood on."
[ "$actor" = "$author" ] || full "run $run_id was started by '${actor:-nobody GitHub names}', and only a run the pull request's author $author started is stood on."
[ "$trigger" = "$author" ] || full "run $run_id was run by '${trigger:-nobody GitHub names}', and only a run the pull request's author $author ran is stood on."
is_sha "$run_head" || full "run $run_id has no head commit."
[ "$run_head" = "$listed_head" ] || full "run $run_id's head is $run_head, and the list named $listed_head for it."
[ "$run_id" != "$me" ] || full "run $run_id is this run itself."

began="$(jq -rn --arg at "$created" '$at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601' 2> /dev/null)" || began=""
[[ "$began" =~ ^[0-9]+$ ]] || full "run $run_id names no time it was started (it says '$created')."
age=$(( now - began ))
[ "$age" -ge 0 ] || full "run $run_id is stamped later than this runner's clock reads now, so how long ago it ran is not known."
[ "$age" -lt "$STANDS_SECONDS" ] \
  || full "run $run_id was started $(( age / 3600 )) hours ago, and a run is stood on for 24 hours, as long as the opening check's pass stands."

tested="$("$gh" api "repos/$repo/git/commits/$run_head" 2> /dev/null)" \
  || full "could not read commit $run_head, which run $run_id tested."
tested_tree="$(tree_of "$tested")"
[ "$tested_tree" = "$tree" ] || full "commit $run_head, which run $run_id tested, holds tree ${tested_tree:-none}, not $tree."
tested_parents="$(parents_of "$tested")"
[ "$tested_parents" = "$base $head" ] \
  || full "commit $run_head, which run $run_id tested, has the parents '$tested_parents', not exactly this run's base $base then its head $head."

jobs="$("$gh" api "repos/$repo/actions/runs/$run_id/attempts/1/jobs?per_page=100" 2> /dev/null)" \
  || full "could not read the jobs of run $run_id, which say what it ran itself."
jq -e '(.total_count | type) == "number" and (.jobs | type) == "array" and .total_count == (.jobs | length)' <<< "$jobs" > /dev/null 2>&1 \
  || full "the jobs of run $run_id do not fit the one page read, so what it ran itself cannot be told."
for name in "${wanted[@]}"; do
  ran="$(jq -r --arg n "$name" '[.jobs[] | select((.name // "") as $j | $j == $n or ($j | startswith($n + " (")) or ($j | startswith($n + " / ")))]
    | if length == 0 then "none"
      elif any(.[]; .conclusion != "success") then (map(select(.conclusion != "success"))[0] | "ended\u001f\(.name)\u001f\(.conclusion // "no result")")
      elif any(.[]; (.steps | type) != "array" or (.steps | length) == 0) then (map(select((.steps | type) != "array" or (.steps | length) == 0))[0] | "nosteps\u001f\(.name)\u001f")
      else ([.[] | .name as $j | .steps[] | select(.conclusion != "success") | "step\u001f\($j)\u001f\(.name // "with no name")\u001f\(.conclusion // "no result")"] | if length == 0 then "ran" else .[0] end)
      end' <<< "$jobs" 2> /dev/null)" \
    || full "could not read the answer for the jobs of run $run_id."
  IFS=$'\x1f' read -r how job what result <<< "$ran"
  case "$how" in
    ran) ;;
    none) full "run $run_id has no job named '$name', so it did not run what this run would." ;;
    ended) full "in run $run_id job '$job' ended as $what, and a reuse stands only for jobs that run ran to success itself." ;;
    nosteps) full "the answer for run $run_id names no step of job '$job', so whether it ran every step this run would cannot be told." ;;
    step) full "in run $run_id job '$job' did not run its step '$what' ($result), and a step a run started by hand leaves out would then run in neither run. A reuse stands only for a job whose every step ran to success." ;;
    *) full "could not read the answer for the jobs of run $run_id." ;;
  esac
done

url="https://github.com/$repo/actions/runs/$run_id"
echo "NOT RUN AGAIN. Tree $tree already passed in run $url on commit $run_head, which the opening check started ahead of this pull request on $branch for exactly head $head on base $base. These jobs are not run again in this run: $(IFS=,; printf '%s' "${wanted[*]}")." >&2
printf 'reused=true\nreused-jobs=,%s,\nreused-run=%s\nreused-sha=%s\nreused-url=%s\n' "$(IFS=,; printf '%s' "${wanted[*]}")" "$run_id" "$run_head" "$url"
