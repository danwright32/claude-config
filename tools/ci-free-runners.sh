#!/usr/bin/env bash
# ci-free-runners.sh: how many part jobs a run of the tests workflow may start, from the jobs other
# runs of this repository hold or wait for when its deal is made (claude-config#4523).
#
#   RUNNERS_REPO=<owner/name> RUNNERS_RUN_ID=<this run> RUNNERS_CAP=<the deal's cap> \
#     RUNNERS_EVENT=<this run's event> RUNNERS_BRANCH=<the branch whose older runs this run cancels> \
#     bash tools/ci-free-runners.sh
#
# A run that starts while another holds runners and asks for more parts than are left has the rest
# queue until the other run ends. So this counts every job of every other in progress or queued run
# of the repository that is running or queued (each holds a runner or waits for one, whatever its
# workflow), and answers the runners left: never more than the cap, never fewer than RUNNERS_FLOOR.
# The run reading is never counted, and neither are the older runs of its own concurrency group
# (same event, same branch), which its start cancels; RUNNERS_BRANCH is empty on main, where
# nothing is canceled.
#
# Output, for GITHUB_OUTPUT: max-parts=<n> and runners-said=<one line for the run's summary>. Exit 0
# always. Any answer it cannot read in full is NOT MEASURED, in words, with max-parts at the cap,
# which is the deal as it was before this read (L11); never a count of the part it could read.
#
# Input, from the environment:
#   RUNNERS_GH  the gh to call (default gh); the tests point it at a fake
set -uo pipefail

# A setting, not a measurement: the jobs GitHub's documentation says a Free account runs at once,
# the merge helper's MWR_POOL_LIMIT. The account's real limit is not known.
RUNNERS_TOTAL=20
# A setting, not a measurement: the fewest parts a run deals into however few runners are left.
# Fewer parts are longer parts, and this keeps the slowest one under the 18 minutes #4355 holds a
# part to, at the most measured seconds the deal has dealt and the least measured seconds a part
# runs per second of wall clock. README "CI runs the suites as several jobs" gives those figures
# and the read only commands that measure them again; it is changed by measuring, never to fit a run.
RUNNERS_FLOOR=9

gh="${RUNNERS_GH:-gh}"
repo="${RUNNERS_REPO:-}"
self="${RUNNERS_RUN_ID:-}"
cap="${RUNNERS_CAP:-}"
event="${RUNNERS_EVENT:-}"
branch="${RUNNERS_BRANCH:-}"

answer(){ # answer <max parts> <said>
  printf 'max-parts=%s\nrunners-said=%s\n' "$1" "$(printf '%s' "$2" | tr '\n' ' ')"
  exit 0
}
unmeasured(){ # unmeasured <why>: the deal as it was before this read, said
  echo "Free runners: not measured: $1" >&2
  answer "$cap" "Free runners: NOT MEASURED, $1, so this run deals into at most its cap of $cap parts, as it would without this read."
}

[[ "$cap" =~ ^[0-9]+$ ]] && [ "$cap" -ge 1 ] \
  || { cap=""; answer "" "Free runners: NOT MEASURED, no cap was given (RUNNERS_CAP is '${RUNNERS_CAP:-}'), so this read names no number of parts."; }
[ -n "$repo" ] || unmeasured "no repository was named"
command -v jq > /dev/null 2>&1 || unmeasured "jq is not installed, so GitHub's answers could not be read"

# Every in progress or queued run, as id, event and branch. Pending runs (waiting on a concurrency
# group) have no jobs yet and hold no runner.
listed=""
for st in in_progress queued; do
  ans="$("$gh" api "repos/$repo/actions/runs?status=$st&per_page=100" 2> /dev/null)" \
    || unmeasured "the list of $st runs could not be read"
  rows="$(jq -r 'if (.workflow_runs | type) != "array" then error("not runs") else
      "TOTAL\t\(.total_count // (.workflow_runs | length))", (.workflow_runs[] | "\(.id)\t\(.event // "")\t\(.head_branch // "")") end' <<< "$ans" 2> /dev/null)" \
    || unmeasured "the list of $st runs is not a list of runs ($(head -c 120 <<< "$ans" | tr '\n' ' '))"
  total="$(sed -n 's/^TOTAL\t//p' <<< "$rows")"
  [[ "$total" =~ ^[0-9]+$ ]] || unmeasured "the list of $st runs gave no count"
  [ "$total" -le 100 ] || unmeasured "$total $st runs are more than the 100 one page holds"
  listed="$listed$(grep -v '^TOTAL' <<< "$rows")"$'\n'
done

busy=0; parts=0; others=0; left_out=0
while IFS=$'\t' read -r id ev br; do
  [ -n "$id" ] || continue
  [ "$id" = "$self" ] && continue
  if [ -n "$branch" ] && [ "$ev" = "$event" ] && [ "$br" = "$branch" ]; then
    left_out=$((left_out + 1))
    echo "  run $id: $ev on $br, in this run's concurrency group, which cancels it: left out." >&2
    continue
  fi
  ans="$("$gh" api "repos/$repo/actions/runs/$id/jobs?per_page=100&filter=latest" 2> /dev/null)" \
    || unmeasured "the jobs of run $id could not be read"
  counts="$(jq -r 'if (.jobs | type) != "array" then error("not jobs") else
      [(.total_count // (.jobs | length)),
       ([.jobs[] | select(.status != "completed" and .status != "waiting")] | length),
       ([.jobs[] | select(.status != "completed" and .status != "waiting") | select((.name // "") | startswith("suites part"))] | length)]
      | @tsv end' <<< "$ans" 2> /dev/null)" \
    || unmeasured "the jobs of run $id are not a list of jobs"
  IFS=$'\t' read -r n_jobs n_busy n_parts <<< "$counts"
  [ "$n_jobs" -le 100 ] || unmeasured "run $id has $n_jobs jobs, more than the 100 one page holds"
  echo "  run $id: $ev on $br, $n_busy job(s) running or queued, $n_parts of them part jobs." >&2
  [ "$n_busy" -eq 0 ] && continue
  busy=$((busy + n_busy)); parts=$((parts + n_parts)); others=$((others + 1))
done <<< "$listed"

note=""
[ "$left_out" -eq 0 ] || note=" ($left_out run of $branch, which this run cancels, left out)"
[ "$left_out" -le 1 ] || note=" ($left_out runs of $branch, which this run cancels, left out)"
if [ "$busy" -eq 0 ]; then
  answer "$cap" "Free runners: no job of another run was running or queued$note, so this run deals into at most its cap of $cap parts."
fi
free=$((RUNNERS_TOTAL - busy))
[ "$free" -ge 0 ] || free=0
said="Free runners: $busy job(s) of $others other run(s) were running or queued ($parts of them part jobs)$note, leaving $free of the $RUNNERS_TOTAL runners"
if [ "$free" -ge "$cap" ]; then
  answer "$cap" "$said, so this run deals into at most its cap of $cap parts."
elif [ "$free" -ge "$RUNNERS_FLOOR" ]; then
  answer "$free" "$said, so this run deals into at most $free parts, fewer than its cap of $cap, so none of them waits for another run's to end."
fi
most="$RUNNERS_FLOOR"
[ "$cap" -ge "$most" ] || most="$cap"
answer "$most" "$said, fewer than the floor of $RUNNERS_FLOOR parts, so this run deals into at most $most parts and those past $free wait for a runner. The floor keeps the slowest part within the time a part is held to."
