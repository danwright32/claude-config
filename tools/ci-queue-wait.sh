#!/usr/bin/env bash
# How long the jobs of one workflow run waited for a runner, for that run's summary page
# (claude-config#4355).
#
#   bash tools/ci-queue-wait.sh <the jobs API's answer for one run attempt, as a file>
#
# The tests workflow works out how many part jobs a run starts from what the suites measured, up to
# a cap, so a run can ask for more runners than the account's plan runs at once, and a job asked for
# past that waits in GitHub's queue. This says, from each job's created and started times, how many
# jobs waited a median and at most how long, how many part jobs ran and the most at once, and prints
# a ::warning:: line naming every job that waited more than QUEUE_WAIT_LIMIT seconds (60, the
# "How to tell it worked" line of #4355 and the merge helper's MWR_POOL_WAIT_SECONDS). The plain
# lines are for the summary page, the ::warning:: line for the log, where GitHub shows it on the run.
#
# It reports and never fails: it exits 0 whatever it read. An answer it cannot read, or one with no
# jobs, is said as NOT MEASURED with what it got, never as a run that did not wait (L11, L90), and a
# job with no start time is named the same way. Only this run's jobs are read: whether the account's
# other runs held the runners is what the merge helper's pool note counts when it sees a wait.
#
# With QUEUE_WAIT_RECORD naming a file, the slowest job's wait (its started_at less its created_at,
# as the jobs API gives them) and that job's name are written there as slowest-wait=<seconds> and
# slowest-job=<name>, which tools/ci-cold-cost-streak.sh reads back over main's last runs
# (claude-config#4523). Where a job has no start time it could be the slowest, so nothing is kept,
# and the summary says so either way.
set -uo pipefail

LIMIT="${QUEUE_WAIT_LIMIT:-60}"
case "$LIMIT" in ''|*[!0-9]*) LIMIT=60 ;; esac
f="${1:-}"
RECORD="${QUEUE_WAIT_RECORD:-}"
[ -z "$RECORD" ] || rm -f "$RECORD"

not_kept(){ [ -z "$RECORD" ] || echo "No wait is kept for the check over main's last runs: $1"; }
say_unmeasured(){ echo "Waiting for a runner: NOT MEASURED, $1"; not_kept "this run's wait was not measured."; exit 0; }

[ -n "$f" ] && [ -f "$f" ] || say_unmeasured "because the jobs of this run were not read (no answer at '${f:-<none given>}')."
if ! report="$(jq -r --argjson lim "$LIMIT" '
  if (.jobs | type) != "array" then error("not a list of jobs") else .jobs end
  | def t(x): if (x | type) == "string" then (x | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) else null end;
    map({name: (.name // "a job"), c: t(.created_at), s: t(.started_at), e: t(.completed_at)}) as $all
  | ($all | map(select(.c != null and .s != null) | . + {w: ([.s - .c, 0] | max)})) as $m
  | ($all | map(select(.c == null or .s == null) | .name)) as $none
  | if ($all | length) == 0 then "NONE"
    elif ($m | length) == 0 then "NOSTART\t\($none | join(", "))"
    else
      ($m | map(.w) | sort) as $w
      | ($w | length) as $n
      | (if $n % 2 == 1 then $w[($n - 1) / 2] else (($w[$n / 2 - 1] + $w[$n / 2]) / 2 | floor) end) as $med
      | ($m | max_by(.w)) as $top
      | ($m | map(select(.name | startswith("suites part")))) as $parts
      | ([$all[] | .e // empty, .s // empty] | max) as $end
      | ([$parts[] | {at: .s, d: 1}, {at: (.e // $end), d: -1}] | sort_by(.at, .d)
          | reduce .[] as $x ({n: 0, most: 0}; .n += $x.d | .most = ([.most, .n] | max)) | .most) as $most
      | "\($n) jobs of this run waited a median \($med)s and at most \($top.w)s (\($top.name)) between being created and starting on a runner. \($parts | length) part jobs, at most \($most) running at once.",
        (if ($none | length) > 0 then "Waiting for a runner: NOT MEASURED for \($none | join(", ")), which GitHub gives no start time." else empty end),
        ($m | map(select(.w > $lim)) | if length > 0 then
          "::warning title=Jobs waited for a runner::\(map("\(.name) waited \(.w)s") | join("; ")), more than the \($lim)s a job should wait. GitHub runs only so many jobs at once for the account, and this run starts one job per part; the merge helper counts the jobs that were running when it sees a wait like this."
        else empty end),
        (if ($none | length) == 0 then "RECORD\t\($top.w)\t\($top.name)" else "NORECORD" end)
    end' "$f" 2>/dev/null)"; then
  say_unmeasured "because the answer read for this run's jobs is not a list of jobs: $(head -c 200 "$f" | tr '\n' ' ')"
fi
case "$report" in
  NONE) say_unmeasured "because the answer read for this run's jobs holds no jobs." ;;
  NOSTART*) say_unmeasured "because no job of this run has a start time (${report#NOSTART	})." ;;
esac
rec="$(grep -E '^(RECORD|NORECORD)' <<< "$report")"
report="$(grep -vE '^(RECORD|NORECORD)' <<< "$report")"
# The first line is the summary; the lines after it already say what they are.
printf '%s\n' "$report" | awk 'NR == 1 { print "Waiting for a runner: " $0; next } { print }'
if [ -n "$RECORD" ]; then
  case "$rec" in
    RECORD*)
      IFS=$'\t' read -r _ wait job <<< "$rec"
      if printf 'slowest-wait=%s\nslowest-job=%s\n' "$wait" "$job" > "$RECORD" 2> /dev/null; then
        echo "The slowest job's wait, ${wait}s ($job), is kept for the check over main's last runs."
      else
        rm -f "$RECORD"
        not_kept "$RECORD could not be written."
      fi ;;
    *) not_kept "a job of this run has no start time, so the slowest wait is not known." ;;
  esac
fi
exit 0
