#!/usr/bin/env bash
# ci-free-runners.sh: how many part jobs a run of the tests workflow may start, from the jobs other
# runs of this repository hold or wait for when its deal is made (claude-config#4523).
#
#   RUNNERS_REPO=<owner/name> RUNNERS_RUN_ID=<this run> RUNNERS_CAP=<the deal's cap> \
#     RUNNERS_DEALT_SECONDS=<the measured seconds the deal at the cap dealt in all> \
#     RUNNERS_EVENT=<this run's event> RUNNERS_BRANCH=<the branch whose older runs this run cancels> \
#     bash tools/ci-free-runners.sh
#
# A run that asks for more runners than other runs leave has its extra parts queue until those runs'
# jobs end, and fewer parts are longer parts, so neither is always quicker. This counts every job of
# every other in progress or queued run that is running or queued (each holds a runner or waits for
# one, whatever its workflow), estimates when each will give its runner back from how long it has
# been running, and answers the number of parts, from the floor to the cap, whose run should end
# soonest: a part past the free runners ends after it waits for one. Every estimate leans toward the
# cap, the deal as it was before this read, so fewer parts are dealt only where they win even when
# runners come back late. The cap is judged with every runner coming back soon: another run's part
# as soon as the quickest part measured, and a job that is not a part at once. Fewer parts are
# judged with them coming back late: a part at the least rate, and a job that is not a part never,
# since it may be another workflow's long build. A queued part counts from when it would start.
#
# The run reading is never counted, and neither are the older runs of this same workflow and its own
# concurrency group (same event, same branch), which its start cancels; RUNNERS_BRANCH is empty on
# main, where nothing is canceled. Runs of other workflows are always counted. The runners are shared
# by every repository of the account, and only this one is read, so the runners it finds free are a
# most, never a least.
#
# Output, for GITHUB_OUTPUT: max-parts=<n> and runners-said=<one line for the run's summary>. Exit 0
# always. Any answer it cannot read in full is NOT MEASURED, in words, with max-parts at the cap,
# which is the deal as it was before this read (L11); never a count of the part it could read.
#
# Input, from the environment:
#   RUNNERS_GH        the gh to call (default gh); the tests point it at a fake
#   RUNNERS_NOW       the time to measure from, in seconds since 1970 (default now); the tests set it
#   RUNNERS_WORKFLOW  this workflow's path (default .github/workflows/tests.yml)
set -uo pipefail

# A setting, not a measurement: the jobs GitHub's documentation says a Free account runs at once,
# the merge helper's MWR_POOL_LIMIT. The account's real limit is not known.
RUNNERS_TOTAL=20
# A setting, not a measurement: the 18 minutes #4355 holds a part job to. The floor is the fewest
# parts that keep the slowest part within it, worked out on each run from what that run dealt.
RUNNERS_PART_LIMIT=1080
# Measured: a part job's steps around its suites, the dealt seconds the slowest part of a run carries
# per second of its suites step at the least and in the middle, and the most any part carried, the
# quickest part. README "CI runs the suites as several jobs" gives each figure and the read only
# commands that measure them again; they are changed by measuring, never to fit a run.
RUNNERS_STEP_SECONDS=28
RUNNERS_RATE_LEAST=1.38
RUNNERS_RATE_MIDDLE=1.57
RUNNERS_RATE_QUICKEST=2.99

gh="${RUNNERS_GH:-gh}"
repo="${RUNNERS_REPO:-}"
self="${RUNNERS_RUN_ID:-}"
cap="${RUNNERS_CAP:-}"
dealt="${RUNNERS_DEALT_SECONDS:-}"
event="${RUNNERS_EVENT:-}"
branch="${RUNNERS_BRANCH:-}"
workflow="${RUNNERS_WORKFLOW:-.github/workflows/tests.yml}"
now="${RUNNERS_NOW:-$(date +%s)}"
SHARED="The $RUNNERS_TOTAL runners are shared by every repository of the account, and this read sees only this one."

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
[[ "$dealt" =~ ^[0-9]+$ ]] && [ "$dealt" -ge 1 ] || unmeasured "the deal's measured seconds were not given (RUNNERS_DEALT_SECONDS is '$dealt')"
[[ "$now" =~ ^[0-9]+$ ]] || unmeasured "the time to measure from is not a number of seconds ('$now')"
[[ "$self" =~ ^[0-9]+$ ]] || unmeasured "this run's id was not given (RUNNERS_RUN_ID is '$self')"
command -v jq > /dev/null 2>&1 || unmeasured "jq is not installed, so GitHub's answers could not be read"

# Every read goes through the floor of GitHub allowance kept for merges and status checks, so this
# read, made on every run, stops before it spends what they need. The read sits inside the
# workflow's 60 second limit (a timeout the workflow sets, not a measurement), and a read that fails
# already deals the cap, so a server error is not tried again.
. "$(dirname "${BASH_SOURCE[0]}")/../payload/hooks/lib/gh-allowance.sh" \
  || unmeasured "payload/hooks/lib/gh-allowance.sh could not be loaded, so the read could not keep the allowance floor and asked GitHub nothing"
export GH_ALLOWANCE_GH="$gh" GH_ALLOWANCE_RETRIES="${GH_ALLOWANCE_RETRIES:-0}"
# One GitHub read: its answer on stdout, 75 when the floor held it. gh's own complaints are left out,
# as they always were; the floor's own lines, its warning that no allowance header was read among
# them, reach stderr, which the workflow prints. Its stderr goes to a file read before it returns:
# bash does not wait for a process substitution, so a filter there could print after the run ends.
api_err="$(mktemp "${TMPDIR:-/tmp}/ci-free-runners.XXXXXX")" \
  || unmeasured "no file could be made to hold a GitHub read's complaints, so the read asked GitHub nothing"
trap 'rm -f "$api_err"' EXIT
api(){ local rc; gha_gh api "$1" 2> "$api_err"; rc=$?; grep '^gh-allowance:' "$api_err" >&2; return "$rc"; }
# Why the floor holds this run, in its own words.
floor_said(){ if gha_stopped; then printf '%s' "$GHA_SAID"; else printf 'its GitHub allowance fell under the floor kept for merges'; fi; }

# Every in progress or queued run, as id, event, branch and workflow path. Pending runs (waiting on a
# concurrency group) have no jobs yet and hold no runner.
listed=""
for st in in_progress queued; do
  ans="$(api "repos/$repo/actions/runs?status=$st&per_page=100")"; rc=$?
  [ "$rc" -ne "$GHA_STOP_EXIT" ] || unmeasured "the GitHub allowance floor held the read of the list of $st runs, because $(floor_said)"
  [ "$rc" -eq 0 ] || unmeasured "the list of $st runs could not be read"
  rows="$(jq -r 'if (.workflow_runs | type) != "array" then error("not runs") else
      "TOTAL\t\(.total_count // (.workflow_runs | length))", (.workflow_runs[] | "\(.id)\t\(.event // "")\t\(.head_branch // "")\t\(.path // "")") end' <<< "$ans" 2> /dev/null)" \
    || unmeasured "the list of $st runs is not a list of runs ($(head -c 120 <<< "$ans" | tr '\n' ' '))"
  total="$(sed -n 's/^TOTAL\t//p' <<< "$rows")"
  [[ "$total" =~ ^[0-9]+$ ]] || unmeasured "the list of $st runs gave no count"
  [ "$total" -le 100 ] || unmeasured "$total $st runs are more than the 100 one page holds"
  listed="$listed$(grep -v '^TOTAL' <<< "$rows")"$'\n'
done

# One line per job holding or waiting for a runner: whether it is a part, its status, and when it
# started (0 when it has not).
held=""; others=0; left_out=0
while IFS=$'\t' read -r id ev br path; do
  [ -n "$id" ] || continue
  [ "$id" = "$self" ] && continue
  if [ -n "$branch" ] && [ "$path" = "$workflow" ] && [ "$ev" = "$event" ] && [ "$br" = "$branch" ] && [[ "$id" =~ ^[0-9]+$ ]] && [ "$id" -lt "$self" ]; then
    left_out=$((left_out + 1))
    echo "  run $id: $ev on $br, an older run of this workflow in this run's concurrency group, which cancels it: left out." >&2
    continue
  fi
  ans="$(api "repos/$repo/actions/runs/$id/jobs?per_page=100&filter=latest")"; rc=$?
  [ "$rc" -ne "$GHA_STOP_EXIT" ] || unmeasured "the GitHub allowance floor held the read of the jobs of run $id, because $(floor_said)"
  [ "$rc" -eq 0 ] || unmeasured "the jobs of run $id could not be read"
  jobs="$(jq -r 'def t(x): if (x | type) == "string" then (x | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) else 0 end;
      if (.jobs | type) != "array" then error("not jobs") else
      "TOTAL\t\(.total_count // (.jobs | length))",
      (.jobs[] | select(.status == "in_progress" or .status == "queued")
        | "\(if ((.name // "") | startswith("suites part")) then "part" else "other" end)\t\(.status)\t\(if .status == "in_progress" then t(.started_at) else 0 end)")
      end' <<< "$ans" 2> /dev/null)" \
    || unmeasured "the jobs of run $id are not a list of jobs"
  n_jobs="$(sed -n 's/^TOTAL\t//p' <<< "$jobs")"
  [[ "$n_jobs" =~ ^[0-9]+$ ]] || unmeasured "the jobs of run $id gave no count"
  [ "$n_jobs" -le 100 ] || unmeasured "run $id has $n_jobs jobs, more than the 100 one page holds"
  mine="$(grep -v '^TOTAL' <<< "$jobs" | grep . || true)"
  echo "  run $id: $ev on $br ($path), $(grep -c . <<< "$mine" || true) job(s) running or queued." >&2
  [ -n "$mine" ] || continue
  others=$((others + 1)); held="$held$mine"$'\n'
done <<< "$listed"

note=""
[ "$left_out" -eq 0 ] || note=" ($left_out older run(s) of $branch, which this run cancels, left out)"

# The decision, in one place. For k parts from the floor to the cap: the run ends about W + T/(k R)
# from now, where W is the wait for the (k - free)th runner another job gives back (none when k parts
# fit in the free runners), T the deal's measured seconds and R the middle rate. Each job gives its
# runner back on two clocks. Soon: another run's part at the quickest rate, any other job at once.
# Late: a part at the least rate, and a job that is not a part never, since it may be a long build of
# another workflow. The cap is judged on the soon clock and fewer parts on the late one, so fewer
# parts are dealt only where they end sooner even then. Ties go to the cap.
decided="$(awk -F'\t' -v T="$dealt" -v C="$cap" -v N="$RUNNERS_TOTAL" -v L="$RUNNERS_PART_LIMIT" -v S="$RUNNERS_STEP_SECONDS" \
    -v RL="$RUNNERS_RATE_LEAST" -v RM="$RUNNERS_RATE_MIDDLE" -v RQ="$RUNNERS_RATE_QUICKEST" -v now="$now" '
  function sorted(a, n,   i, j, v) { for (i = 2; i <= n; i++) { v = a[i]; j = i - 1; while (j >= 1 && a[j] > v) { a[j + 1] = a[j]; j-- } a[j + 1] = v } }
  function wait_for(a, need) { if (need <= 0) return 0; return (need <= busy) ? a[need] : a[busy] }
  BEGIN { NEVER = 1e12 }
  NF >= 3 {
    busy++; if ($1 == "part") parts++
    ran = ($2 == "in_progress" && $3 > 0) ? now - $3 : 0
    if ($1 != "part") { soon[busy] = 0; late[busy] = NEVER }
    else {
      soon[busy] = T / (C * RQ) + S - ran; if (soon[busy] < 0) soon[busy] = 0
      late[busy] = T / (C * RL) + S - ran; if (late[busy] < 0) late[busy] = 0
    }
  }
  END {
    sorted(soon, busy); sorted(late, busy)
    free = N - busy; if (free < 0) free = 0
    f = T / ((L - S) * RL); floor = int(f); if (floor < f) floor++
    if (floor < 1) floor = 1
    over = 0; if (floor > C) { floor = C; over = 1 }
    capwait = wait_for(soon, C - free); capend = capwait + T / (C * RM)
    best = C; bestend = capend; bestwait = capwait
    for (k = floor; k < C; k++) {
      w = wait_for(late, k - free)
      if (w >= NEVER) continue
      e = w + T / (k * RM)
      if (e < bestend - 0.5) { best = k; bestend = e; bestwait = w }
    }
    printf "%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", busy, parts + 0, free, floor, over, best, bestend + 0.5, bestwait + 0.5, capwait + 0.5, capend + 0.5
  }' <<< "$held")" || unmeasured "the estimate could not be worked out"
IFS=$'\t' read -r busy parts free floor over best bestend bestwait capwait capend <<< "$decided"
[[ "$best" =~ ^[0-9]+$ ]] && [ "$best" -ge 1 ] && [ "$best" -le "$cap" ] || unmeasured "the estimate gave '$best' parts"

floor_said="the floor at this run's $dealt measured seconds is $floor part(s), the fewest that keep a part within ${RUNNERS_PART_LIMIT}s"
[ "$over" -eq 0 ] || floor_said="at this run's $dealt measured seconds even the cap of $cap parts may not keep a part within ${RUNNERS_PART_LIMIT}s"
if [ "$busy" -eq 0 ]; then
  answer "$cap" "Free runners: no job of another run was running or queued$note, so this run deals into at most its cap of $cap parts. $SHARED"
fi
said="Free runners: $busy job(s) of $others other run(s) were running or queued ($parts of them part jobs)$note, leaving $free of the $RUNNERS_TOTAL runners"
if [ "$free" -ge "$cap" ]; then
  answer "$cap" "$said, so this run deals into at most its cap of $cap parts. $SHARED"
fi
if [ "$best" -eq "$cap" ]; then
  answer "$cap" "$said. Its cap of $cap parts should wait about ${capwait}s for runners and end about ${capend}s from now, and no fewer parts, down to the floor, should end sooner if other runs' jobs give their runners back late ($floor_said), so this run deals into at most its cap of $cap parts. $SHARED"
fi
answer "$best" "$said. $best parts should end about ${bestend}s from now even if other runs' jobs give their runners back late (waiting about ${bestwait}s), and its cap of $cap parts about ${capend}s if they give them back soon (waiting about ${capwait}s for runners), so this run deals into at most $best parts ($floor_said). $SHARED"
