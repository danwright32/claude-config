#!/usr/bin/env bash
# merge-gap-report.sh: where the time between merges goes, for any repository the merge helper merges
# in (claude-config#4769, which took in #4366).
#
#   bash tools/merge-gap-report.sh --repo <owner/name> [--window 7d | --window <since>..<until>] [--windows 3]
#
# For each window it lists the pull requests merged into the default branch (merged at or after
# since, before until), in merge order, and for each consecutive pair measures the gap between the two
# merges. A gap is WAITING (a busy stretch) when the later pull request was already waiting as the
# earlier one merged: its helper had joined the line by then, from the helper's timing record
# (busy=joined), or, with no record, it had been opened by then (busy=opened, the nearest GitHub
# shows). Each waiting gap is split, clipped to the gap, into:
#
#   turn_wait            from the earlier merge until the later run took the turn      (record)
#   settle_wait          waiting for the base to be still before an update             (record)
#   update_to_first_job  from the last update (or the head's first run, with none) to its first job
#                        starting, which holds the runner queue                       (record)
#   ci                   from the first job starting to the checks seen green (record) or the last
#                        job finishing (GitHub)
#   lessons_review       the review finishing after the checks were green              (record)
#   approval_wait        an approval given after the checks (and review) were done     (GitHub)
#   poll_lag             from the last of those to the merge being sent                (record)
#   merge                from the merge sent to GitHub's merged time                   (record)
#   other                the gap less every part above, so the parts always add up      (record)
#   runner_queue         the longest any of the head's jobs waited between created and started,
#                        reported beside the split rather than in it
#   unsplit_before_ci, unsplit_after_green
#                        with no record, the stretches GitHub cannot split: from the earlier merge
#                        to the first job, and from green (or approval) to the merge
#
# A part nothing measured is left empty, never 0, and is summarized only over the gaps that measured
# it: turn_wait for a run that never took a turn, ci with no green seen (or no job started),
# lessons_review with no review seen or no green to time it from, and approval_wait with no green to
# time it from. A part that was
# measured and took no time is 0: settle_wait for a run that had none (the helper records every
# one), lessons_review for a review done before green, approval_wait when nobody approved or it came
# before the checks were done. The record is the helper's, $MWR_TIMINGS_DIR/<owner>/<repo>.jsonl (by default
# ~/.claude/state/merge-timings), on this Mac only, so merges made from the other Mac, by a teammate
# or on GitHub's website have none: they are counted as no_record (L90), never dropped. It first says
# how many records it read and how many lines of the file it skipped as not a JSON object. Only the
# waiting gaps' runs, jobs (each run's latest attempt, every page) and reviews are read, so a window
# costs a page of runs, a page of jobs for each of those runs and one of reviews per waiting gap, plus
# the listing and what the reuse and main_red lines read, and one GraphQL call per hundred merges for
# the tree line; the calls made are printed.
#
# Each window prints one line (merges, gaps, waiting gaps, the share of gaps under 20 minutes, the
# median waiting gap, merges with no record, calls) and a line per part (median, p75, how many gaps
# measured it, nearest rank). Then a line each about the window's runs and merges, each with its own
# calls:
#
#   reuse     of the window's green pull request runs that carry the step tests.yml runs only when a
#             run stands on an earlier green run of the same tree ("Reused a green run of this exact
#             tree", tools/ci-reuse-green-tree.sh), how many ran it rather than skipping it. Each
#             workflow's newest run is read first, and a workflow whose newest run has no such step is
#             counted apart, never run by run. With no run carrying the step it says unmeasured and
#             why, never 0.
#   main_red  of the window's failed push runs on the default branch, those whose commit merged a
#             pull request whose last pull request run of the same workflow was green: the main
#             failure the pull request's own run did not show, with their run ids; how many such pull
#             requests were red themselves, and how many runs could not be judged (no pull request
#             merged as that commit, or none of its runs of that workflow finished green or red).
#
#   tree      of the window's merges, how many have a merge commit whose tree is exactly the tree of
#             the head that merged, the code that passed its checks, read from GitHub's GraphQL API in
#             one query for each hundred merges (MERGE_GAP_TREE_BATCH, a test seam). A merge is judged
#             only where GitHub names its merge commit's tree and the pull request's last commit is
#             the head that merged; the rest are counted as could not be judged, never as a match.
#
#   ahead     of the window's merges whose timing record holds how its ahead test ended (the merge
#             line's outcome in the record's line value, claude-config#4772), how many had a tree CI
#             accepted: a hit, whose own run stood on the ahead test, and an observed-match, whose
#             own run named the ahead test as the run it would have stood on in a repository whose
#             reuse is switched off (claude-config#5126), so the two together are what reuse saves
#             or would save. The other outcomes are counted by name. It reads the records alone and
#             asks GitHub nothing; with no such merge it says unmeasured, never 0.
#
#   declines  of every run whose timing record ended in the window, merged or not, how many met a
#             decline or a cancel from the merge line, and how many runs met each reason, an
#             ineligible decline by its clause (declined:ineligible:queue). A run is counted once for
#             each reason, from line_why where the record has it and from its line value where it
#             does not; a bare declined:ineligible there is counted as
#             declined:ineligible:clause-not-recorded (claude-config#5486). It reads the records alone
#             and asks GitHub nothing; with no record ended in the window it says unmeasured, never 0.
#             Once, beside the count of records read, it says how many records hold an ineligible
#             decline that names no clause, when any do.
#
# reuse and main_red each refuse, as unmeasured too-many-runs, more runs to read than MERGE_GAP_MAX_RUNS (default
# 1000, the most GitHub lists for a filtered query); a refusal is not a failure of the report. With more than one window, a spread line gives the min, median and max
# of the median waiting gap over the windows that measured one (L395). A window with no merges says
# so; one GitHub did not answer for says UNMEASURED and what failed, and the exit is then 1. A read
# GitHub answered with a server error or a secondary rate limit on every one of the helper's tries
# is named in its own line, by its status ("GitHub answered HTTP 502 on each of 4 tries to ...").
#
# One run finishes the job (#4830): under the allowance floor it waits for GitHub's hourly reset and
# carries on, saying so on stderr (GH_ALLOWANCE_WAIT=0 stops it instead). It keeps a checkpoint of
# what it read for its repository, window and number of windows (gh-allowance.sh, THE CHECKPOINT),
# under ~/.claude/state/gh-checkpoints: a run stopped or killed part way, run again with the same
# arguments within a day, says it resumed, keeps the clock the stopped run's windows ended at, reads
# back what that run read and asks GitHub for the rest, and calls= counts only what it asked. The
# checkpoint is removed once a run measures every window; a run that left a window unmeasured keeps
# it, so the next run reads back what this one read. A window costs the calls above; at 4,500 calls an
# hour above the default floor, the hours a run takes are its calls over 4,500, each hour past the
# first one wait for the reset (an estimate from those figures, not a measurement).
#
# Output goes to $MERGE_GAP_DIR/<owner>/<repo>/ (by default ~/.claude/state/merge-gap, never
# committed): <stamp>-pairs.tsv, one row per gap of every window, and <stamp>-summary.txt, what was
# printed. MERGE_GAP_NOW (epoch seconds) is the clock the windows end at, a test seam; unset, the
# real clock. gh is reached through PATH. It reads only, and writes nothing but those two files and
# its checkpoint.
#
# Exit: 0 every window measured or empty, 1 GitHub did not answer for something a window needed, 75 it
# stopped at the GitHub allowance floor (what it printed is partial; run again, it resumes), 64 arguments it cannot read, 3
# the allowance helper (payload/hooks/lib/gh-allowance.sh) could not be loaded, so nothing was asked, 4
# another report with the same arguments still has the checkpoint open (the helper names its pid on
# stderr), so nothing was asked. Every
# number in this header is one the code sets or a definition, not measured.
set -uo pipefail

usage(){ echo "merge-gap-report: $1" >&2; echo "usage: bash tools/merge-gap-report.sh --repo <owner/name> [--window 7d | --window <since>..<until>] [--windows N]" >&2; exit 64; }
repo=""; window="7d"; windows=3
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) repo="${2:-}"; shift 2 ;;
    --window) window="${2:-}"; shift 2 ;;
    --windows) windows="${2:-}"; shift 2 ;;
    *) usage "$1 is not an argument it takes." ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage "--repo must be owner/name."
[[ "$windows" =~ ^[1-9][0-9]*$ ]] || usage "--windows must be a whole number from 1."
for t in gh jq; do command -v "$t" >/dev/null 2>&1 || usage "$t is not on PATH."; done

now="${MERGE_GAP_NOW:-}"; case "$now" in ''|*[!0-9]*) now="$(date +%s)" ;; esac
iso_re='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
if [[ "$window" =~ ^([1-9][0-9]*)d$ ]]; then
  len=$(( BASH_REMATCH[1] * 86400 )); last_until="$now"
elif [[ "$window" =~ ^($iso_re)\.\.($iso_re)$ ]]; then
  s="$(jq -rn --arg t "${BASH_REMATCH[1]}" '$t | fromdateiso8601')"; last_until="$(jq -rn --arg t "${BASH_REMATCH[2]}" '$t | fromdateiso8601')"
  len=$(( last_until - s )); [ "$len" -gt 0 ] || usage "--window must start before it ends."
else
  usage "--window is <N>d or <since>..<until> in UTC, like 2026-12-01T00:00:00Z..2026-12-08T00:00:00Z."
fi
first_since=$(( last_until - windows * len ))
iso(){ jq -rn --argjson t "$1" '$t | todateiso8601'; }

max_runs="${MERGE_GAP_MAX_RUNS:-1000}"; [[ "$max_runs" =~ ^[1-9][0-9]*$ ]] || usage "MERGE_GAP_MAX_RUNS must be a whole number from 1."
# Pull requests asked for in one GraphQL query, a test seam; GitHub's first: argument stops at 100.
# Read with the other settings, so a run refused for one has asked nothing and opened no checkpoint.
tree_batch="${MERGE_GAP_TREE_BATCH:-100}"; [[ "$tree_batch" =~ ^[1-9][0-9]*$ ]] && [ "$tree_batch" -le 100 ] || usage "MERGE_GAP_TREE_BATCH must be a whole number from 1 to 100."
# Every call goes through the allowance floor (payload/hooks/lib/gh-allowance.sh, #4841). Once an
# answer leaves the hour's allowance under it, the report waits for GitHub's reset and carries on,
# so one run finishes; with GH_ALLOWANCE_WAIT=0 it stops at its next call instead, exit 75. The
# helper's notices (a wait, a retry) reach stderr through descriptor 4, since gh's own messages are
# kept from it.
TOOLS_DIR="${BASH_SOURCE[0]%/*}"; [ "$TOOLS_DIR" != "${BASH_SOURCE[0]}" ] || TOOLS_DIR=.
. "$TOOLS_DIR/../payload/hooks/lib/gh-allowance-checkpoint.sh" || {
  echo "merge-gap-report: payload/hooks/lib/gh-allowance-checkpoint.sh or gh-allowance.sh could not be loaded, so the report could not keep the allowance floor and asked GitHub nothing." >&2
  exit 3
}
export GH_ALLOWANCE_WAIT="${GH_ALLOWANCE_WAIT:-1}"
if [ -z "${GH_ALLOWANCE_NOTICE_FD:-}" ]; then exec 4>&2; export GH_ALLOWANCE_NOTICE_FD=4; fi
# calls counts every try GitHub was asked, the helper's tries again after a server error or a
# secondary rate limit included, and no answer read back from the checkpoint. A read that failed on
# either on every try is
# named in the report beside what it leaves unmeasured. The helper counts tries for the whole run,
# which a parent that exported its run id shares, so only those made after this report started count.
gha_read_counts
calls=0; replays=0; tries="$GHA_N_TRIES"
api(){   # sets ans; never in a substitution, so a stop ends the report itself
  local rc r w
  calls=$((calls + 1)); ans="$(gha_gh api "$@" 2>/dev/null)"; rc=$?
  gha_read_replays; r="$GHA_N_REPLAYS"; [ "$r" = "$replays" ] || { replays="$r"; calls=$((calls - 1)); }
  gha_read_counts; r="$GHA_N_TRIES"; [ "$r" = "$tries" ] || { calls=$((calls + r - tries)); tries="$r"; }
  [ "$rc" -ne "$GHA_STOP_EXIT" ] || gha_stop_exit "the merge gap report"
  if [ "$rc" -ne 0 ] && w="$(gha_failed)"; then
    case "$w" in
      "HTTP 5"*) say "merge-gap: GitHub answered $w to gh api $1, a server error, not the allowance." ;;
      *) say "merge-gap: GitHub answered $w to gh api $1, a secondary rate limit, not the hourly allowance." ;;
    esac
  fi
  return "$rc"
}

work="$(mktemp -d)" || usage "could not make a temporary folder."
trap 'rm -rf "$work"' EXIT
summary="$work/summary"; : > "$summary"
say(){ printf '%s\n' "$1"; printf '%s\n' "$1" >> "$summary"; }
failed=""

# The checkpoint (gh-allowance.sh, THE CHECKPOINT): the same repository, window and number of windows
# is the same report, so one stopped or killed part way and run again within a day reads back what it
# had read and asks GitHub for the rest. It keeps the clock of the run it resumes, so a relative
# window ends where that run's did. It is closed when the report ends whole, and kept when a window
# went unmeasured, so the next run asks only for what failed.
ckpt=0; gha_checkpoint_open merge-gap-report "$repo $window $windows" || ckpt=$?
# Another report with the same arguments is still going, which the helper has named on stderr.
[ "$ckpt" != 2 ] || exit 4
if [ "$ckpt" = 0 ]; then
  now="$(gha_checkpoint_value now "$now")"
  if [ -n "$GHA_CKPT_RESUMED" ]; then
    say "merge-gap: resumed the run started at $(gha_et "$GHA_CKPT_RESUMED"), reading back the $GHA_CKPT_KEPT answers it kept; its windows end at $(iso "$now")."
  fi
fi
if [[ "$window" =~ ^[1-9][0-9]*d$ ]]; then last_until="$now"; first_since=$(( last_until - windows * len )); fi
out_dir="${MERGE_GAP_DIR:-$HOME/.claude/state/merge-gap}/$repo"
stamp="$(jq -rn --argjson t "$now" '$t | strftime("%Y%m%dT%H%M%SZ")')"

# read_pages <endpoint ending in per_page=100> <key> <out file>: every page of a listing answered as
# {total_count, <key>: [...]}, one item a line into <out file>. 0 read GitHub's whole count, 1 GitHub
# did not answer, 2 it gave no count, 3 short of its count; got and total say how far it came.
read_pages(){
  local base="$1" key="$2" out="$3" page=1 n
  got=0; total=""; : > "$out"
  while :; do
    api "$base&page=$page" && printf '%s' "$ans" | jq -e --arg k "$key" '(.[$k] | type) == "array"' >/dev/null 2>&1 || return 1
    total="$(printf '%s' "$ans" | jq -r '.total_count // empty')"
    case "$total" in ''|*[!0-9]*) return 2 ;; esac
    n="$(printf '%s' "$ans" | jq --arg k "$key" '.[$k] | length')"
    printf '%s' "$ans" | jq -c --arg k "$key" '.[$k][]' >> "$out"
    got=$((got + n))
    { [ "$got" -ge "$total" ] || [ "$n" -eq 0 ]; } && break
    page=$((page + 1))
  done
  [ "$got" -eq "$total" ] || return 3
}

# The helper's records for this repository: one JSON object a line. Each line is parsed alone, so a
# line that is not one (cut short by a full disk, say) is skipped and counted, and never takes the
# records after it with it.
rec_file="${MWR_TIMINGS_DIR:-$HOME/.claude/state/merge-timings}/$repo.jsonl"
if [ -f "$rec_file" ]; then
  jq -R -c 'fromjson? | select(type == "object")' "$rec_file" 2>/dev/null | jq -sc . > "$work/records"
  rec_read="$(jq length "$work/records")"
  rec_lines="$(grep -c '[^[:space:]]' "$rec_file")"
  say "timing records: $rec_read read, $(( rec_lines - rec_read )) lines skipped that are not a JSON object, from $rec_file"
  # A record kept no reason beside its line value before line_why (version 3), so an ineligible
  # decline there names no clause. Keyed on the field, never on a version number (L255).
  unclaused="$(jq '[.[] | select((has("line_why") | not) and .line == "declined:ineligible")] | length' "$work/records" 2>/dev/null)" || unclaused=""
  case "$unclaused" in
    ''|*[!0-9]*) say "timing records: whether any holds declined:ineligible with no clause could not be read" ;;
    0) ;;
    *) say "timing records: $unclaused hold declined:ineligible with no clause, written before version 3, so which clause declined them cannot be told" ;;
  esac
else
  echo '[]' > "$work/records"
  say "timing records: none, as $rec_file does not exist"
fi

# Every closed pull request into the default branch updated since the oldest window began, read once.
list_ok=""; def=""
if api "repos/$repo" && def="$(printf '%s' "$ans" | jq -r '.default_branch // empty' 2>/dev/null)" && [ -n "$def" ]; then
  : > "$work/pulls"; page=1; list_ok=1
  while :; do
    if ! api "repos/$repo/pulls?state=closed&base=$def&sort=updated&direction=desc&per_page=100&page=$page" \
      || ! printf '%s' "$ans" | jq -e 'type == "array"' >/dev/null 2>&1; then
      list_ok=""; break
    fi
    printf '%s' "$ans" | jq -c '.[]' >> "$work/pulls"
    n="$(printf '%s' "$ans" | jq 'length')"
    oldest="$(printf '%s' "$ans" | jq -r '[.[].updated_at | fromdateiso8601] | min // 0')"
    # A short page is the last one, and a page reaching back past the oldest window is far enough.
    [ "$n" -lt 100 ] && break
    [ "$oldest" -lt "$first_since" ] && break
    page=$((page + 1))
  done
fi

# The shared rule, read by both passes: the merges of a window, each with its record and whether it
# was waiting when the merge before it landed.
JQ_DEFS='
def t: if . == null then null else sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 end;
def merges($s; $u): [.[] | select(.merged_at != null) | {n: .number, created: (.created_at | t), merged: (.merged_at | t), head: .head.sha}
  | select(.merged >= $s and .merged < $u)] | unique_by(.n) | sort_by(.merged);
def record($recs; $m): [$recs[] | select(.pr == $m.n and .outcome == "merged" and ((.merge_sent // [])[-1] // 0) <= $m.merged + 600)] | sort_by(.ended) | last;
def pairs($recs): . as $ms | [range(1; $ms | length) | . as $i | $ms[$i - 1].merged as $p | $ms[$i] as $x
  | record($recs; $x) as $r
  | {prev: $ms[$i - 1].n, x: $x, p: $p, m: $x.merged, r: $r,
     busy: (if $r != null then (if ((($r.turn_joined // []) | min) // $r.started) <= $p then "joined" else "no" end)
            elif $x.created <= $p then "opened" else "no" end)}];
'

window_report(){   # window_report <since epoch> <until epoch>
  local ws="$1" wu="$2" label n nums id
  label="$(iso "$ws")..$(iso "$wu")"
  if [ -z "$list_ok" ]; then say "merge-gap: window $label UNMEASURED: GitHub did not answer for the closed pull requests into the default branch."; failed=1; return; fi
  jq -s --argjson s "$ws" --argjson u "$wu" "$JQ_DEFS merges(\$s; \$u)" "$work/pulls" > "$work/merges"
  n="$(jq length "$work/merges")"
  if [ "$n" -eq 0 ]; then say "merge-gap: window $label merges=0: no gaps to measure."; return; fi
  # The details of the waiting gaps' later pull requests: runs created before the merge, their jobs,
  # and the approvals.
  : > "$work/details"
  nums="$(jq -r --slurpfile recs "$work/records" "$JQ_DEFS pairs(\$recs[0])[] | select(.busy != \"no\") | \"\(.x.n) \(.x.head) \(.m)\"" "$work/merges")"
  while read -r num head merged; do
    [ -n "$num" ] || continue
    # The head's runs, every page, and then each run's jobs, every page, of its latest attempt: the
    # attempt whose result the merge waited on. A read short of GitHub's own count is unmeasured,
    # never measured as if whole. The jobs rule is merge-ahead.sh's run_jobs, kept here because that
    # script runs as a child and is never sourced, and because pricing needs every attempt where this
    # needs the latest.
    read_pages "repos/$repo/actions/runs?head_sha=$head&per_page=100" workflow_runs "$work/page"
    case $? in
      0) ;;
      3) say "merge-gap: window $label UNMEASURED: the runs of #$num came back $got of $total."; failed=1; return ;;
      *) say "merge-gap: window $label UNMEASURED: GitHub did not answer for the runs of #$num."; failed=1; return ;;
    esac
    jq -c --argjson m "$merged" 'select((.created_at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) <= $m) | .id' "$work/page" > "$work/runs-$num"
    : > "$work/jobs-$num"
    while read -r id; do
      read_pages "repos/$repo/actions/runs/$id/jobs?filter=latest&per_page=100" jobs "$work/page"
      case $? in
        0) cat "$work/page" >> "$work/jobs-$num" ;;
        2) say "merge-gap: window $label UNMEASURED: GitHub gave no count of the jobs of run $id of #$num."; failed=1; return ;;
        3) say "merge-gap: window $label UNMEASURED: the jobs of run $id of #$num came back $got of $total."; failed=1; return ;;
        *) say "merge-gap: window $label UNMEASURED: GitHub did not answer for the jobs of run $id of #$num."; failed=1; return ;;
      esac
    done < "$work/runs-$num"
    if ! api "repos/$repo/pulls/$num/reviews?per_page=100" || ! printf '%s' "$ans" | jq -e 'type == "array"' >/dev/null 2>&1; then
      say "merge-gap: window $label UNMEASURED: GitHub did not answer for the reviews of #$num."; failed=1; return
    fi
    printf '%s' "$ans" > "$work/reviews-$num"
    jq -nc --argjson n "$num" --slurpfile jobs "$work/jobs-$num" --slurpfile rv "$work/reviews-$num" --argjson m "$merged" "$JQ_DEFS"'
      {n: $n, jobs: [$jobs[] | {created: (.created_at | t), started: (.started_at | t), completed: (.completed_at | t)}],
       approved: ([$rv[0][] | select(.state == "APPROVED") | .submitted_at | t | select(. <= $m)] | max)}' >> "$work/details"
  done <<< "$nums"
  jq -s . "$work/details" > "$work/details.json"
  jq -r --slurpfile recs "$work/records" --slurpfile det "$work/details.json" --arg label "$label" --arg calls "$calls" "$JQ_DEFS"'
    def ov($a; $b; $p; $m): if $a == null or $b == null then null else ([([$b, $m] | min) - ([$a, $p] | max), 0] | max) end;
    def nmax($xs): [$xs[] | select(. != null)] | max;
    def cell: if . == null then "" else tostring end;
    def rank($xs; $q): ($xs | sort) as $s | if ($s | length) == 0 then null else $s[(([($q * ($s | length)) | ceil, 1] | max) - 1)] end;
    . as $ms
    | ($det[0] | map({key: (.n | tostring), value: .}) | from_entries) as $d
    | [pairs($recs[0])[] | . as $g | ($g.m - $g.p) as $gap | $d[$g.x.n | tostring] as $dd
       | {prev: $g.prev, pr: $g.x.n, gap: $gap, busy: $g.busy, record: (if $g.r then "yes" else "no" end)}
       + (if $g.busy == "no" or $dd == null then {} else
           ($dd.jobs) as $j
           | ([$j[].started | select(. != null)] | min) as $fs
           | ([$j[].completed | select(. != null)] | max) as $lc
           | ([$j[].created | select(. != null)] | min) as $fc
           | {runner_queue: ([$j[] | select(.started != null and .created != null) | .started - .created] | max)}
           + (if $g.r then
               $g.r as $r | $g.p as $p | $g.m as $m
               | ([($r.turn_taken // [])[] | select(. <= $m)] | max) as $tk
               | ([($r.updates // [])[] | select(. <= $m)] | max) as $up
               | ((([($r.checks_green // [])[] | select(.head == $g.x.head)] | last) // (($r.checks_green // []) | last)) | .at?) as $gr
               | ((([($r.review_done // [])[] | select(.head == $g.x.head)] | last) // (($r.review_done // []) | last)) | .at?) as $rv
               | (($r.merge_sent // []) | last) as $sent
               | $dd.approved as $ap
               | nmax([$gr, $rv]) as $done
               | {turn_wait: ov($p; $tk; $p; $m),
                  settle_wait: ([($r.settle_waits // [])[] | ov(.from; .to; $p; $m)] | add // 0),
                  update_to_first_job: ov($up // $fc; $fs; $p; $m),
                  ci: ov($fs; $gr; $p; $m),
                  lessons_review: (if $rv == null or $gr == null then null elif $rv > $gr then ov($gr; $rv; $p; $m) else 0 end),
                  approval_wait: (if $gr == null then null elif $ap != null and $ap > $done then ov($done; $ap; $p; $m) else 0 end),
                  poll_lag: ov(nmax([$gr, $rv, $ap]); $sent; $p; $m),
                  merge: ov($sent; $m; $p; $m)}
               | . + {other: ($gap - ([.turn_wait, .settle_wait, .update_to_first_job, .ci, .lessons_review, .approval_wait, .poll_lag, .merge] | map(. // 0) | add))}
             else
               $g.p as $p | $g.m as $m | $dd.approved as $ap
               | {ci: ov($fs; $lc; $p; $m),
                  approval_wait: (if $lc == null then null elif $ap != null and $ap > $lc then ov($lc; $ap; $p; $m) else 0 end),
                  unsplit_before_ci: ov($p; $fs; $p; $m),
                  unsplit_after_green: ov(nmax([$lc, $ap]); $m; $p; $m)}
             end)
         end)] as $rows
    | ["turn_wait","settle_wait","update_to_first_job","ci","lessons_review","approval_wait","poll_lag","merge","other","runner_queue","unsplit_before_ci","unsplit_after_green"] as $parts
    | ($rows | map(select(.busy != "no"))) as $busy
    | ([$ms[] | . as $m | select((record($recs[0]; $m)) == null)] | length) as $norec
    | "SUMMARY\tmerge-gap: window \($label) merges=\($ms | length) pairs=\($rows | length) busy=\($busy | length) under_20m=\([$rows[] | select(.gap < 1200)] | length)/\($rows | length) busy_median_gap=\(rank([$busy[].gap]; 0.5) | if . == null then "unmeasured" else "\(.)s" end) no_record=\($norec) calls=\($calls)",
      ($parts[] as $k | [$busy[] | .[$k] | select(. != null)] as $v | select(($v | length) > 0)
        | "SUMMARY\t  part \($k): median=\(rank($v; 0.5))s p75=\(rank($v; 0.75))s n=\($v | length)"),
      "MEDIAN\t\(rank([$busy[].gap]; 0.5) // "")",
      ($rows[] | . as $row | "ROW\t" + ([$row.prev, $row.pr, $row.gap, $row.busy, $row.record] + [$parts[] | $row[.]] | map(cell) | join("\t")))
  ' "$work/merges" > "$work/out" || { say "merge-gap: window $label UNMEASURED: the gaps could not be worked out from what GitHub answered."; failed=1; return; }
  while IFS=$'\t' read -r kind rest; do
    case "$kind" in SUMMARY) say "$rest" ;; esac
  done < "$work/out"
  grep '^MEDIAN' "$work/out" | cut -f2 | grep . >> "$work/medians"
  grep '^ROW' "$work/out" | cut -f2- >> "$work/pairs"
}

REUSE_STEP="Reused a green run of this exact tree"
# reuse_step <run id>: sets st to success when any job of the run ran the reuse step (the run stood
# on an earlier one), skipped when its jobs carry the step and skipped it (a full run), none when no
# job carries it. Never called in a substitution, so its calls are counted.
reuse_step(){
  read_pages "repos/$repo/actions/runs/$1/jobs?filter=latest&per_page=100" jobs "$work/rjobs" || return $?
  st="$(jq -rs --arg s "$REUSE_STEP" '[.[].steps[]? | select(.name == $s) | .conclusion] | if length == 0 then "none" elif any(. == "success") then "success" else "skipped" end' "$work/rjobs")"
}
# reuse_unread <read_pages result> <run id> <window label>: says why a run's jobs could not be read
# for the reuse, each cause in its own words, and marks the report failed.
reuse_unread(){
  case "$1" in
    2) say "reuse: window $3 UNMEASURED: GitHub gave no count of the jobs of run $2." ;;
    3) say "reuse: window $3 UNMEASURED: the jobs of run $2 came back $got of $total." ;;
    *) say "reuse: window $3 UNMEASURED: GitHub did not answer for the jobs of run $2." ;;
  esac
  failed=1
}

reuse_report(){   # reuse_report <since epoch> <until epoch>
  local label="$(iso "$1")..$(iso "$2")" c0="$calls" wf id seen="" probes=0 marked=0 reused=0 unmarked=0 need n st
  read_pages "repos/$repo/actions/runs?event=pull_request&status=success&created=$(iso "$1")..$(iso $(( $2 - 1 )))&per_page=100" workflow_runs "$work/green"
  case $? in
    0) ;;
    3) say "reuse: window $label UNMEASURED: the green pull request runs came back $got of $total."; failed=1; return ;;
    *) say "reuse: window $label UNMEASURED: GitHub did not answer for the green pull request runs."; failed=1; return ;;
  esac
  n="$(grep -c . "$work/green")"
  if [ "$n" -eq 0 ]; then say "reuse: window $label unmeasured: no green pull request run in the window, calls=$((calls - c0))"; return; fi
  # Each workflow's newest run first: it says whether that workflow carries the step at all.
  jq -r '.workflow_id' "$work/green" | awk '!s[$0]++' > "$work/wfs"
  probes="$(grep -c . "$work/wfs")"
  if [ "$probes" -gt "$max_runs" ]; then
    say "reuse: window $label unmeasured: too-many-runs $probes to read, over the limit of $max_runs (MERGE_GAP_MAX_RUNS), calls=$((calls - c0))"; return
  fi
  : > "$work/marked"
  while read -r wf; do
    [ -n "$wf" ] || continue
    id="$(jq -r --arg w "$wf" 'select((.workflow_id | tostring) == $w) | .id' "$work/green" | sed -n 1p)"
    reuse_step "$id" || { reuse_unread $? "$id" "$label"; return; }
    if [ "$st" = none ]; then
      unmarked=$(( unmarked + $(jq -r --arg w "$wf" 'select((.workflow_id | tostring) == $w) | .id' "$work/green" | grep -c .) ))
    else
      printf '%s %s\n' "$wf" "$st" >> "$work/marked"
    fi
  done < "$work/wfs"
  need=$(( probes + n - unmarked - $(grep -c . "$work/marked") ))
  if [ "$need" -gt "$max_runs" ]; then
    say "reuse: window $label unmeasured: too-many-runs $need to read, over the limit of $max_runs (MERGE_GAP_MAX_RUNS), calls=$((calls - c0))"; return
  fi
  while read -r wf st; do
    [ -n "$wf" ] || continue
    marked=$((marked + 1)); [ "$st" = success ] && reused=$((reused + 1))
    seen="$(jq -r --arg w "$wf" 'select((.workflow_id | tostring) == $w) | .id' "$work/green" | sed 1d)"
    while read -r id; do
      [ -n "$id" ] || continue
      reuse_step "$id" || { reuse_unread $? "$id" "$label"; return; }
      marked=$((marked + 1)); [ "$st" = success ] && reused=$((reused + 1))
    done <<< "$seen"
  done < "$work/marked"
  if [ "$marked" -eq 0 ]; then
    say "reuse: window $label unmeasured: none of the $n green pull request runs carries the step \"$REUSE_STEP\", so nothing GitHub records tells a reused run from a full one, calls=$((calls - c0))"
  else
    say "reuse: window $label reused=$reused/$marked green pull request runs carrying the step \"$REUSE_STEP\"; $unmarked more are of workflows without it, calls=$((calls - c0))"
  fi
}

main_red_report(){   # main_red_report <since epoch> <until epoch>
  local label="$(iso "$1")..$(iso "$2")" c0="$calls" n id wf sha head verdict green_ids="" green=0 pr_red=0 unjudged=0
  if [ -z "$def" ]; then say "main_red: window $label UNMEASURED: GitHub did not answer for the repository's default branch."; failed=1; return; fi
  read_pages "repos/$repo/actions/runs?branch=$def&event=push&status=failure&created=$(iso "$1")..$(iso $(( $2 - 1 )))&per_page=100" workflow_runs "$work/red"
  case $? in
    0) ;;
    3) say "main_red: window $label UNMEASURED: the failed push runs on $def came back $got of $total."; failed=1; return ;;
    *) say "main_red: window $label UNMEASURED: GitHub did not answer for the failed push runs on $def."; failed=1; return ;;
  esac
  n="$(grep -c . "$work/red")"
  if [ "$n" -gt "$max_runs" ]; then
    say "main_red: window $label unmeasured: too-many-runs $n to judge, over the limit of $max_runs (MERGE_GAP_MAX_RUNS), calls=$((calls - c0))"; return
  fi
  jq -r '"\(.id) \(.workflow_id) \(.head_sha)"' "$work/red" > "$work/red-list"
  while read -r id wf sha; do
    [ -n "$id" ] || continue
    if ! api "repos/$repo/commits/$sha/pulls?per_page=100" || ! printf '%s' "$ans" | jq -e 'type == "array"' >/dev/null 2>&1; then
      say "main_red: window $label UNMEASURED: GitHub did not answer for the pull request merged as the commit of run $id."; failed=1; return
    fi
    head="$(printf '%s' "$ans" | jq -r --arg s "$sha" '[.[] | select(.merge_commit_sha == $s) | .head.sha] | first // empty')"
    if [ -z "$head" ]; then unjudged=$((unjudged + 1)); continue; fi
    read_pages "repos/$repo/actions/runs?head_sha=$head&event=pull_request&per_page=100" workflow_runs "$work/prruns"
    case $? in
      0) ;;
      3) say "main_red: window $label UNMEASURED: the pull request runs behind run $id came back $got of $total."; failed=1; return ;;
      *) say "main_red: window $label UNMEASURED: GitHub did not answer for the pull request runs behind run $id."; failed=1; return ;;
    esac
    # The pull request's last run of the workflow that failed on main.
    verdict="$(jq -rs --arg w "$wf" '[.[] | select((.workflow_id | tostring) == $w)] | sort_by(.created_at) | last | .conclusion // "none"' "$work/prruns")"
    case "$verdict" in
      success) green=$((green + 1)); green_ids="$green_ids${green_ids:+ }$id" ;;
      failure|timed_out) pr_red=$((pr_red + 1)) ;;
      *) unjudged=$((unjudged + 1)) ;;
    esac
  done < "$work/red-list"
  say "main_red: window $label red_after_green_pr=$green${green_ids:+ (runs ${green_ids// /, })} of $n failed push runs on main; $pr_red whose pull request was red itself; $unjudged could not be judged, calls=$((calls - c0))"
}

tree_report(){   # tree_report <since epoch> <until epoch>
  local label="$(iso "$1")..$(iso "$2")" c0="$calls" n chunk num q same diff unj
  if [ -z "$list_ok" ]; then say "tree: window $label UNMEASURED: GitHub did not answer for the closed pull requests into the default branch."; failed=1; return; fi
  jq -s -r --argjson s "$1" --argjson u "$2" "$JQ_DEFS merges(\$s; \$u) | .[].n" "$work/pulls" > "$work/tree-nums"
  n="$(grep -c . "$work/tree-nums")"
  if [ "$n" -eq 0 ]; then say "tree: window $label merges=0: no merge to compare, calls=0"; return; fi
  : > "$work/tree-verdicts"
  # The window's merges, tree_batch to a line, each line one query naming each pull request p<number>.
  awk -v b="$tree_batch" '{ printf "%s%s", $0, (NR % b == 0 ? "\n" : " ") } END { if (NR % b) printf "\n" }' "$work/tree-nums" > "$work/tree-chunks"
  while read -r chunk; do
    [ -n "$chunk" ] || continue
    q="query { repository(owner: \"${repo%%/*}\", name: \"${repo#*/}\") {"
    for num in $chunk; do
      q="$q p$num: pullRequest(number: $num) { headRefOid mergeCommit { oid tree { oid } } commits(last: 1) { nodes { commit { oid tree { oid } } } } }"
    done
    q="$q } }"
    if ! api graphql -f query="$q" || ! printf '%s' "$ans" | jq -e '(.errors | not) and ((.data.repository | type) == "object")' >/dev/null 2>&1; then
      say "tree: window $label UNMEASURED: GitHub did not answer for the trees of the merges."; failed=1; return
    fi
    # A merge is judged only where GitHub names its merge commit's tree and the pull request's last
    # commit is the head that merged.
    printf '%s' "$ans" | jq -r --arg nums "$chunk" '.data.repository as $r | $nums | split(" ")[] | $r["p" + .] as $p
      | if $p == null or ($p.mergeCommit.tree.oid // null) == null then "unjudged"
        else (($p.commits.nodes // []) | last) as $c
          | if $c == null or $c.commit.oid != $p.headRefOid or ($c.commit.tree.oid // null) == null then "unjudged"
            elif $c.commit.tree.oid == $p.mergeCommit.tree.oid then "same" else "different" end
        end' >> "$work/tree-verdicts"
  done < "$work/tree-chunks"
  same="$(grep -c '^same$' "$work/tree-verdicts")"; diff="$(grep -c '^different$' "$work/tree-verdicts")"; unj="$(grep -c '^unjudged$' "$work/tree-verdicts")"
  say "tree: window $label same_tree=$same/$((same + diff)) merges whose merge commit has the merged head's tree; $unj of $n could not be judged, calls=$((calls - c0))"
}

# From the timing records alone: a merge's record is the one the gaps are split by (record), and its
# line value is an ahead test's outcome only when after-update wrote it.
ahead_report(){   # ahead_report <since epoch> <until epoch>
  local label="$(iso "$1")..$(iso "$2")" out
  if [ -z "$list_ok" ]; then say "ahead: window $label UNMEASURED: GitHub did not answer for the closed pull requests into the default branch."; failed=1; return; fi
  out="$(jq -s -r --argjson s "$1" --argjson u "$2" --slurpfile recs "$work/records" "$JQ_DEFS"'
    def ended: . == "hit" or . == "observed-match" or . == "miss-tree" or . == "reused-other" or . == "full-despite-match" or startswith("wasted-");
    [merges($s; $u)[] | record($recs[0]; .) | select(. != null) | .line | select(type == "string" and ended)] as $o
    | ($o | map(select(. == "hit")) | length) as $h | ($o | map(select(. == "observed-match")) | length) as $m
    | ($o | map(select(. != "hit" and . != "observed-match")) | group_by(.) | map("\(.[0])=\(length)") | join(", ")) as $rest
    | if ($o | length) == 0 then "unmeasured: no merge in the window has a record holding how its ahead test ended"
      else "accepted=\($h + $m)/\($o | length) ahead tests whose tree CI accepted, of the merges whose record holds how its ahead test ended: hit=\($h) (its own run stood on it), observed-match=\($m) (it would have with reuse on, which is switched off there); the rest: \(if $rest == "" then "none" else $rest end)"
      end' "$work/pulls" 2>/dev/null)" || out=""
  if [ -z "$out" ]; then say "ahead: window $label UNMEASURED: the timing records could not be read for what the merge line did."; failed=1; return; fi
  say "ahead: window $label $out, calls=0"
}

# From the timing records alone, every run whose record ended in the window, merged or not: each
# decline and cancel it met, a run counted once for each reason. line_why holds every one a run met;
# a record without it has only its line value, the last thing the line did.
declines_report(){   # declines_report <since epoch> <until epoch>
  local label="$(iso "$1")..$(iso "$2")" out
  out="$(jq -r --argjson s "$1" --argjson u "$2" '
    def kept: startswith("declined:") or startswith("canceled:");
    [.[] | select((.ended | type) == "number" and .ended >= $s and .ended < $u)] as $runs
    | [$runs[] | (if (.line_why | type) == "array" then [.line_why[] | .line? | select(type == "string")]
                  else [.line | select(type == "string")] end)
       | map(select(kept) | if . == "declined:ineligible" then "declined:ineligible:clause-not-recorded" else . end) | unique
       | select(length > 0)] as $met
    | ([$met[][]] | group_by(.) | map("\(.[0])=\(length)") | join(", ")) as $by
    | if ($runs | length) == 0 then "unmeasured: no timing record ended in the window"
      elif ($met | length) == 0 then "runs=\($runs | length), of which none met a decline or cancel"
      else "runs=\($runs | length), of which \($met | length) met a decline or cancel; runs by reason: \($by)" end' "$work/records" 2>/dev/null)" || out=""
  if [ -z "$out" ]; then say "declines: window $label UNMEASURED: the timing records could not be read for the line's declines and cancels."; failed=1; return; fi
  say "declines: window $label $out, calls=0"
}

printf 'prev\tpr\tgap\tbusy\trecord\tturn_wait\tsettle_wait\tupdate_to_first_job\tci\tlessons_review\tapproval_wait\tpoll_lag\tmerge\tother\trunner_queue\tunsplit_before_ci\tunsplit_after_green\n' > "$work/pairs"
: > "$work/medians"
for (( i = 0; i < windows; i++ )); do
  window_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
  reuse_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
  main_red_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
  tree_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
  ahead_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
  declines_report $(( last_until - (i + 1) * len )) $(( last_until - i * len ))
done
if [ "$windows" -gt 1 ]; then
  if [ -s "$work/medians" ]; then
    say "$(sort -n "$work/medians" | jq -sr --arg w "$windows" 'sort as $s | ($s | length) as $n | "spread busy_median_gap: min=\($s[0])s median=\($s[(($n + 1) / 2 | floor) - 1])s max=\($s[-1])s over \($n) of \($w) windows"')"
  else
    say "spread busy_median_gap: unmeasured, no window had a waiting gap."
  fi
fi
if mkdir -p "$out_dir" 2>/dev/null && cp "$work/pairs" "$out_dir/$stamp-pairs.tsv" 2>/dev/null && cp "$summary" "$out_dir/$stamp-summary.txt" 2>/dev/null; then
  echo "Files: $out_dir/$stamp-pairs.tsv and $out_dir/$stamp-summary.txt"
else
  echo "merge-gap-report: could not write the report files under $out_dir; what is printed above is all there is." >&2
  failed=1
fi
# A whole report closes its checkpoint. One with a window left unmeasured keeps it, so the answers
# it did read are not lost to one that failed: run again, it asks only for the rest.
if [ -z "$failed" ]; then
  gha_checkpoint_close
  exit 0
fi
if [ -n "${GHA_CHECKPOINT:-}" ]; then
  gha_checkpoint_release
  echo "merge-gap: kept the checkpoint, since something went unmeasured: the same report run again within a day reads back what this one read and asks GitHub only for the rest." >&2
fi
exit 1
