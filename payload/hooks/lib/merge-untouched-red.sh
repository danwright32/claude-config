#!/usr/bin/env bash
#
# merge-untouched-red.sh: how merge-when-ready.sh tells a red the pull request did not cause, and
# the one update or rerun it makes past one (claude-config#4777).
#
# Sourced by merge-when-ready.sh only, which it is part of: its functions read the helper's state
# (head, base, pr, slug, view) and call the helper's own readers and writers (with_retries,
# ut_api_read, borrow_clone, pr_change_lists, say_once, tm_add and the rest) at the time they run.
# It sits in a file of its own because the command reader leaves a script over SCRIPT_MAX_BYTES
# (lib/shell-words.py) unread, and a script that runs a helper it cannot read is not seen to merge.
#
#   untouched_red    whether the head's red is one the pull request did not cause, judged once
#                    per head: 0, 1 with uc_why, or 5 when GitHub paused this session's reads.
#   uc_spent, uc_claim, uc_count
#                    the record of passes per pull request, and the timing record of each.
#   untouched_rerun  the up to date head's one rerun past such a red.
#
# Sourced. Defines functions and their state, and runs nothing.

# A RED THE PULL REQUEST DID NOT CAUSE (claude-config#4777). The stop on a behind head with a failed
# job also catches reds no commit on the branch can fix: a flaky suite, or a base broken since fixed.
# So a red is read as not this pull request's, and the head updated past it (or, up to date, its
# failed jobs rerun once, see untouched_rerun), only when every one of these holds, and stops as
# before otherwise:
#   - every failed job FAILED (never timed out or failed to start), its run's latest attempt has no
#     job timed out, and the job has exactly one failed step;
#   - every canceled job of that attempt carries GitHub's note that a newer run of its concurrency
#     group superseded it, and no note that it reached its time limit (GitHub may report a job that
#     reached its time limit as canceled, so a cancel with any other note is read as not knowing);
#   - every failed job carries the runner's note naming its failed suites, or the fan in's note that
#     it is red only because a part of the same run was, beside a job of that run carrying the first
#     (lib/suites-failed-note.sh); a note naming anything but a suite is not knowing;
#   - main's latest finished run of each workflow concerned passed (a canceled or skipped run is
#     passed over), so main is green for every suite, the named ones included;
#   - none of the suites is one the pull request touches, read by the one rule the untested step
#     uses (lib/touched-suites.sh) against the head's tree, fetched into a clone of its own, and
#     every file it changes or deletes is one a suite could name (a file the rule cannot key leaves
#     what it touches unread);
#   - the pull request has not had that kind of pass already (see uc_spent).
# Nothing here ever merges: block-red-merge.sh judges the newest run of every check, as always.
# Judged once per head. Returns 0 (sets uc_said, uc_runs, uc_suites), 1 (sets uc_why), or 5 when
# GitHub paused this session's reads, which decides nothing.
uc_for=""; uc_rc=1; uc_why=""; uc_said=""; uc_runs=""; uc_suites=""; uc_pass_for=""
uc_no(){ uc_why="$1"; uc_rc=1; uc_for="$head"; uc_cleanup; return 1; }
uc_get(){   # uc_get <what is read> <API path>: 0 with the answer in ut_ans, 5 to look again, or uc_no
  local rrc
  ut_q="$2"
  with_retries "$1" ut_api_read; rrc=$?
  [ "$rrc" -eq 5 ] && return 5
  [ "$rrc" -eq 0 ] && return 0
  uc_no "$(signin_or_unread "$1" "$rrc")"
}
uc_join(){ awk 'NF { a[++n] = $0 } END { for (i = 1; i <= n; i++) printf "%s%s", a[i], (i == n ? "" : (i == n - 1 ? " and " : ", ")) }'; }
untouched_red(){
  local rows id run name result runs="" jobs n_jobs listed bad steps notes msg entries rc wid attempt wf
  local b mains="" main_id main_c elsewhere="" named="" tip paths missing s cid cname superseded="" loaded
  [ "$uc_for" = "$head" ] && return "$uc_rc"
  uc_why=""; uc_said=""; uc_runs=""; uc_suites=""
  rows="$(failed_verdicts | jq -r '"\(.url | capture("/job/(?<i>[0-9]+)").i)\t\(.url | capture("/runs/(?<r>[0-9]+)/").r)\t\(.result)\t\(.name)"' 2>/dev/null)"
  [ -n "$rows" ] || { uc_no "its failed jobs could not be read from GitHub's answer"; return 1; }
  # The notes first: a job with none, as in every repository whose runner writes none, is decided by
  # one read.
  while IFS=$'\t' read -r id run result name; do
    [ -n "$id" ] || continue
    case "$result" in
      TIMED_OUT) uc_no "job $name of run $run timed out"; return 1 ;;
      FAILURE) ;;
      *) uc_no "job $name of run $run failed to start"; return 1 ;;
    esac
    uc_get "what job $name of run $run said failed" "repos/$slug/check-runs/$id/annotations?per_page=100"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    notes="$(printf '%s' "$ut_ans" | jq -c --arg a "$SUITES_FAILED_TITLE" --arg b "$SUITES_FAILED_ELSEWHERE_TITLE" \
      '[.[]? | select(.title == $a or .title == $b) | {t: .title, m: (.message // "")}]' 2>/dev/null)" \
      || { uc_no "what job $name of run $run said could not be read (GitHub's answer would not parse: ${ut_ans:0:200})"; return 1; }
    case "$(printf '%s' "$notes" | jq -r 'length')" in
      1) ;;
      0) uc_no "job $name of run $run carries no note naming which suites failed"; return 1 ;;
      *) uc_no "job $name of run $run carries more than one note naming why it is red"; return 1 ;;
    esac
    if [ "$(printf '%s' "$notes" | jq -r '.[0].t')" = "$SUITES_FAILED_ELSEWHERE_TITLE" ]; then
      elsewhere="$elsewhere $run"
    else
      msg="$(printf '%s' "$notes" | jq -r '.[0].m')"
      entries="$(suites_failed_entries "$msg")"; rc=$?
      case "$rc" in
        0) uc_suites="$uc_suites$entries"$'\n'; named="$named $run" ;;
        2) uc_no "job $name of run $run carries a note naming no suite"; return 1 ;;
        *) uc_no "job $name of run $run is red for $entries, which is not a suite"; return 1 ;;
      esac
    fi
    case " $runs " in *" $run "*) ;; *) runs="$runs $run" ;; esac
  done <<< "$rows"
  for run in $elsewhere; do
    case " $named " in *" $run "*) ;; *) uc_no "a job of run $run says it is red only because another job was, and no job of that run names a suite"; return 1 ;; esac
  done
  b="$(jq -rn --arg b "$base" '$b | @uri')"
  for run in $runs; do
    uc_get "workflow run $run" "repos/$slug/actions/runs/$run"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    read -r wid attempt wf <<< "$(printf '%s' "$ut_ans" | jq -r '"\(.workflow_id // "")\t\(.run_attempt // "")\t\(.name // "its workflow")"' 2>/dev/null | tr '\t' ' ')"
    case "$wid$attempt" in ''|*[!0-9]*) uc_no "GitHub's answer for workflow run $run named no workflow or attempt (${ut_ans:0:200})"; return 1 ;; esac
    uc_get "the jobs of workflow run $run" "repos/$slug/actions/runs/$run/jobs?filter=latest&per_page=100"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    jobs="$ut_ans"
    read -r n_jobs listed <<< "$(printf '%s' "$jobs" | jq -r '"\(.total_count // -1) \(.jobs | length)"' 2>/dev/null)"
    [ -n "$listed" ] && [ "$n_jobs" = "$listed" ] || { uc_no "the jobs of workflow run $run could not all be read (GitHub listed ${listed:-none} of ${n_jobs:-an unknown number})"; return 1; }
    bad="$(printf '%s' "$jobs" | jq -r '[.jobs[] | select(.conclusion == "timed_out") | .name] | first // empty')"
    [ -z "$bad" ] || { uc_no "$bad of run $run timed out"; return 1; }
    # A canceled job is told apart by GitHub's own note on it, never by how long it ran.
    while IFS=$'\t' read -r cid cname; do
      [ -n "$cid" ] || continue
      uc_get "what GitHub said on canceling $cname of run $run" "repos/$slug/check-runs/$cid/annotations?per_page=100"; rc=$?
      [ "$rc" -eq 0 ] || return "$rc"
      case "$(printf '%s' "$ut_ans" | jq -r '[.[]? | .message // ""] as $m
          | if any($m[]; test("exceeded the maximum execution time"; "i")) then "limit"
            elif any($m[]; test("^Canceling since a higher priority waiting request for .+ exists$")) then "superseded"
            else "other" end' 2>/dev/null)" in
        superseded) superseded="$superseded$cname of run $run"$'\n' ;;
        limit) uc_no "$cname of run $run was canceled, and GitHub's notes on it say it reached its time limit"; return 1 ;;
        *) uc_no "$cname of run $run was canceled, and GitHub's notes on it do not say a newer run superseded it"; return 1 ;;
      esac
    done <<< "$(printf '%s' "$jobs" | jq -r '.jobs[] | select(.conclusion == "cancelled") | "\(.id)\t\(.name)"' 2>/dev/null)"
    while IFS=$'\t' read -r id s result name; do
      [ -n "$id" ] && [ "$s" = "$run" ] || continue
      steps="$(printf '%s' "$jobs" | jq -r --argjson i "$id" '[.jobs[] | select(.id == $i)] | if length == 0 then "none" else ([.[0].steps[]? | select(.conclusion == "failure")] | length) end' 2>/dev/null)"
      [ "$steps" = 1 ] && continue
      if [ "$steps" = none ]; then uc_no "job $name is not in the latest attempt of run $run"
      else uc_no "job $name of run $run has ${steps:-an unknown number of} failed steps, so its note does not say why all of it is red"; fi
      return 1
    done <<< "$rows"
    uc_get "$base's runs of workflow $wf" "repos/$slug/actions/workflows/$wid/runs?branch=$b&status=completed&per_page=20"; rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    read -r main_id main_c <<< "$(printf '%s' "$ut_ans" | jq -r '[.workflow_runs[]? | select(.conclusion | IN("cancelled", "skipped", "neutral", "stale") | not)] | first // {} | "\(.id // "") \(.conclusion // "")"' 2>/dev/null)"
    [ -n "$main_id" ] || { uc_no "$base has no finished run of $wf among its latest 20 to say it is green"; return 1; }
    [ "$main_c" = success ] || { uc_no "$base's latest finished run of $wf (run $main_id) ended $main_c"; return 1; }
    mains="$mains$wf (run $main_id)"$'\n'
    uc_runs="${uc_runs:+$uc_runs }$run"
  done
  uc_suites="$(printf '%s' "$uc_suites" | awk 'NF && !seen[$0]++')"
  # Which of them the pull request touches, read against the head's own tree.
  origin_is_slug || { uc_no "this checkout's origin is not $slug, so which suites #$pr touches cannot be read here"; return 1; }
  uc_cleanup
  uc_dir="$(mktemp -d "${TMPDIR:-/tmp}/mwr-untouched.XXXXXX" 2>/dev/null)" || { uc_dir=""; uc_no "no folder could be made to read which suites #$pr touches"; return 1; }
  borrow_clone "$uc_dir/wt" || { uc_no "no clone could be made to read which suites #$pr touches"; return 1; }
  if ! s="$(git_as "$uc_dir/wt" fetch -q --no-tags "$origin_url" "+refs/pull/$pr/head:refs/mwr/head" "+refs/heads/$base:refs/mwr/base" 2>&1)"; then
    uc_no "fetching #$pr's head and $base to read which suites it touches failed (${s:0:300})"; return 1
  fi
  tip="$(git -C "$uc_dir/wt" rev-parse refs/mwr/head 2>/dev/null)"
  [ "$tip" = "$head" ] || { uc_no "GitHub's head of #$pr is at ${tip:0:7}, not ${head:0:7}, which this run judged"; return 1; }
  pr_change_lists "$uc_dir/wt" "$uc_dir" || { uc_no "$pcl_why"; return 1; }
  printf '%s\n' "$uc_suites" | awk '{ print $1 }' | LC_ALL=C sort -u > "$uc_dir/names"
  paths="$(suite_paths "$uc_dir/names" "$uc_dir/tree")"
  missing="$(printf '%s\n' "$paths" | awk -F'\t' '$2 == "" { print $1 }' | sed -n 1p)"
  [ -z "$missing" ] || { uc_no "the tree at ${head:0:7} does not hold $missing exactly once, so whether #$pr touches it cannot be read"; return 1; }
  printf '%s\n' "$paths" | cut -f2 > "$uc_dir/paths"
  mkdir -p "$uc_dir/s" && git -C "$uc_dir/wt" archive --output="$uc_dir/scripts.tar" refs/mwr/head -- '*.sh' 2>/dev/null \
    && tar -xf "$uc_dir/scripts.tar" -C "$uc_dir/s" 2>/dev/null \
    || { uc_no "the suites and the libraries they source could not be read at ${head:0:7}"; return 1; }
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    [ -f "$uc_dir/s/$s" ] || { uc_no "suite $s could not be read at ${head:0:7}"; return 1; }
  done < "$uc_dir/paths"
  touched_suites_pick "$uc_dir" "$uc_dir/s" "this pull request" || { uc_no "the suites at ${head:0:7} could not be read to tell which of them #$pr touches"; return 1; }
  if [ -s "$uc_dir/unread" ]; then
    uc_no "$(awk -F'\t' 'NR == 1 { print $1 " sources " $2 }' "$uc_dir/unread"), which could not be read at ${head:0:7}, so whether #$pr touches it is not known"
    return 1
  fi
  if [ -s "$uc_dir/chosen" ]; then
    uc_no "this pull request touches $(awk -F'\t' '{ n = split($1, p, "/"); print p[n] " (" $2 ")" }' "$uc_dir/chosen" | uc_join)"
    return 1
  fi
  loaded="$(awk 'FILENAME == ARGV[1] { every[$0] = 1; next } ($0 in every)' "$uc_dir/everywhere" "$uc_dir/changed" "$uc_dir/deleted")" \
    || { uc_no "whether #$pr changes a library nearly every suite sources could not be read at ${head:0:7}"; return 1; }
  if [ -n "$loaded" ]; then
    uc_no "this pull request changes $(printf '%s\n' "$loaded" | uc_join), which nearly every suite sources, so the red may be its own"
    return 1
  fi
  if [ -s "$uc_dir/cannot" ]; then
    uc_no "this pull request changes $(cut -f1 "$uc_dir/cannot" | uc_join), which no suite can name alone (another file in the tree has a path ending the same way), so whether it touches the failed suites cannot be read"
    return 1
  fi
  uc_cleanup
  case "$(printf '%s\n' "$mains" | grep -c .)" in
    1) mains="$base's latest run of $(printf '%s' "$mains" | uc_join) passed" ;;
    *) mains="$base's latest runs of $(printf '%s' "$mains" | uc_join) passed" ;;
  esac
  uc_said="failed only in $(printf '%s\n' "$uc_suites" | sed 's/ FLAKY$/ (FLAKY)/' | uc_join), which this pull request does not touch, and $mains"
  [ -z "$superseded" ] || uc_said="$uc_said ($(printf '%s' "$superseded" | uc_join) was canceled because a newer run superseded it)"
  uc_rc=0; uc_for="$head"
  return 0
}
# One pass through past a red the pull request did not cause, written to the timing record, so a
# flake that cost a run or an update stays counted.
uc_count(){   # uc_count <update|rerun>
  tm_add tm_untouched "$(jq -nc --arg k "$1" --argjson at "$(now)" --arg h "$head" --arg r "$uc_runs" --arg s "$uc_suites" \
    '{kind: $k, at: $at, head: $h, runs: ($r | split(" ") | map(select(length > 0))), suites: ($s | split("\n") | map(select(length > 0)))}')"
}
# PASSES ARE COUNTED PER PULL REQUEST, ACROSS RUNS. A red misread as not this pull request's (a suite
# reaching changed code without naming it) costs a run for each pass, so one update and one rerun
# past such a red are the most a pull request gets, and then it stops as before. Each is recorded
# before it is sent, as <kind> <head> <time> under MWR_UNTOUCHED_DIR/<owner>/<repo>/<pr>, where a
# restart or a later run of this helper reads it. A record that cannot be read or written is no pass.
UC_RECORDS="${MWR_UNTOUCHED_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/merge-untouched}"
uc_own=" "
# uc_spent <update|rerun>: 0, with uc_why set, when the pull request has had that pass or the record
# cannot be read; 1 when it may have it. The one this run recorded for this head is its own.
uc_spent(){
  local f line kind h
  f="$UC_RECORDS/$slug/$pr"
  [ -e "$f" ] || return 1
  [ -f "$f" ] && [ -r "$f" ] || { uc_why="the record of its passes past such a red, $f, could not be read"; return 0; }
  line="$(awk -v k="$1" -v h="$head" -v own="$uc_own" '$1 == k && !($2 == h && index(own, " " $1 ":" $2 " ")) { print $1 " " $2; exit }' "$f" 2>/dev/null)" \
    || { uc_why="the record of its passes past such a red, $f, could not be read"; return 0; }
  [ -n "$line" ] || return 1
  read -r kind h <<< "$line"
  if [ "$kind" = update ]; then uc_why="it has already been updated once past a red it did not cause (from head ${h:0:7}), the most it is"
  else uc_why="its failed jobs have already been rerun once past a red it did not cause (at head ${h:0:7}), the most they are"; fi
  return 0
}
uc_claim(){   # uc_claim <update|rerun>: records the pass before it is sent; 1, with uc_why set, when it cannot
  case "$uc_own" in *" $1:$head "*) return 0 ;; esac
  mkdir -p "$UC_RECORDS/$slug" 2>/dev/null && printf '%s %s %s\n' "$1" "$head" "$(now)" 2>/dev/null >> "$UC_RECORDS/$slug/$pr" \
    || { uc_why="the pass could not be recorded in $UC_RECORDS, so a restart could not read it"; return 1; }
  uc_own="$uc_own$1:$head "
}
# AN UP TO DATE HEAD RED ONLY FROM SUITES IT DOES NOT TOUCH (claude-config#4777): its failed jobs are
# rerun once (gh run rerun --failed) rather than left to the gate's stop, and the newest run is then
# judged as every run is. A run already on a later attempt, rerun by this helper or anyone, is never
# rerun again, so a red that comes back stops at block-red-merge.sh as before. Returns 0 with
# ur_said set while that rerun is to be waited on, and 1 to let the gates decide.
ur_for=""; ur_at=""; ur_runs=""; ur_said=""
untouched_rerun(){
  local failed rc run attempt out st
  failed="$(failed_jobs_now)" || return 1
  [ -n "$failed" ] || return 1
  if [ "$ur_for" = "$head" ]; then
    # Rerun by this run: waited on until GitHub shows the new attempt, for no longer than GRACE.
    for run in $ur_runs; do
      out="$(gh_as api "repos/$slug/actions/runs/$run" 2>/dev/null </dev/null | jq -r '.run_attempt // ""' 2>/dev/null)"
      if [ "$out" = 1 ] && [ $(( $(now) - ur_at )) -lt "$GRACE" ]; then
        ur_said="the rerun of run $run has not shown on GitHub yet"; return 0
      fi
    done
    return 1
  fi
  untouched_red; rc=$?
  if [ "$rc" -eq 5 ]; then ur_said="GitHub paused this session's reads while reading why it is red"; return 0; fi
  if [ "$rc" -ne 0 ]; then
    say_once "uc:$head" "Head ${head:0:7} has a failed job ($failed), and it is not rerun as a red this pull request did not cause: $uc_why."
    return 1
  fi
  if uc_spent rerun; then
    say_once "uc-capped:$head" "Head ${head:0:7}: $uc_why, so they are not rerun again."
    return 1
  fi
  # Read again just before: a rerun another helper sent shows as the run queued or running before
  # every answer gives its new attempt.
  for run in $uc_runs; do
    read -r st attempt <<< "$(gh_as api "repos/$slug/actions/runs/$run" 2>/dev/null </dev/null | jq -r '"\(.status // "") \(.run_attempt // "")"' 2>/dev/null)"
    case "$st:$attempt" in
      completed:1) ;;
      completed:[0-9]*)
        say_once "uc-again:$head" "Head ${head:0:7}: run $run is on attempt $attempt, so it has had its rerun and is not rerun again."
        return 1 ;;
      :*|completed:*) say_once "uc-unread:$head" "Head ${head:0:7}: whether run $run is running again could not be read from GitHub, so it is not rerun."; return 1 ;;
      *) say_once "uc-running:$head" "Head ${head:0:7}: run $run is $st on GitHub, so it is not rerun."; return 1 ;;
    esac
  done
  if ! uc_claim rerun; then
    say_once "uc-unrecorded:$head" "Head ${head:0:7}: $uc_why, so its failed jobs are not rerun."
    return 1
  fi
  for run in $uc_runs; do
    if ! out="$(gh_as run rerun "$run" --failed --repo "$slug" 2>&1 </dev/null)"; then
      say_once "uc-refused:$head" "Head ${head:0:7}: GitHub refused to rerun the failed jobs of run $run (${out:0:300}), so the gates decide on it as it stands."
      return 1
    fi
  done
  ur_for="$head"; ur_at="$(now)"; ur_runs="$uc_runs"; head_since="$ur_at"
  uc_count rerun
  case "$uc_runs" in *" "*) run="runs ${uc_runs// / and }" ;; *) run="run $uc_runs" ;; esac
  say "Head ${head:0:7} is up to date with $base, and its run's failed jobs $uc_said, so the failed jobs of $run were rerun once. The newest run is judged as every run is, and red again it stops."
  ur_said="the failed jobs of $run rerun once, as a red this pull request did not cause"
  return 0
}
