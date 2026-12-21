#!/usr/bin/env bash
#
# merge-run-wait.sh: the merge helper's wait on a behind head's run that tests the tree an update
# would make (claude-config#5589).
#
# Sourced by merge-when-ready.sh only, and part of it: run_wait reads the helper's state (view, head,
# base, base_tip, behind, slug, checks_took) and calls its say, clock and waits at the time it runs,
# so it works only inside the helper. The helper calls it just before it would update a behind head
# whose run has no failed job: it returns 0 when the update goes on, and 5 after waiting a look (or a
# pause for GitHub's rate limit), when the helper looks again. It sits in a file of its own because
# the command reader leaves a script over SCRIPT_MAX_BYTES (lib/shell-words.py) unread, and a script
# that runs a helper it cannot read is not seen to merge.
#
# Sourced. Defines functions and their state, and runs nothing but its settings.
#
# A pull request's run tests GitHub's merge commit of the head into the base's tip as it was when the
# run started. While the base has not moved since, that is the tree `gh pr update-branch` makes, so an
# update cancels a run of the very tree its new run will test, and the new run, with no green run of
# that tree to stand on (tools/ci-reuse-green-tree.sh), runs every suite again. So a run of the head
# still going is waited on when the log of its first finished job holds both of these:
#   actions/checkout's "HEAD is now at <short> Merge <head> into <base>", naming this head and the
#     base's tip now. It is GitHub's own message for the merge commit, whose first parent is the base
#     it names.
#   the reuse step's "This run tests commit <sha>, tree <tree>.", so a green run leaves a record of
#     its tree for the update's run to stand on. Where runs record no tree, waiting would only add a
#     second full run after the first, so the update does not wait.
# Once that run passes, the branch is still updated: block-red-merge.sh refuses a head that does not
# hold the base's tip (#766), and the new head's run stands on the one waited for. A failure stops the
# helper at its failed job check, as before. The base moving past the run's base, a log that cannot
# be read or lacks either line, and the wait's limit all update as before, each said. That the run
# passed is read from the run itself, never from no job being listed as going: its last job is
# created only once the others have finished. Any end but success updates as before, said so.
# A run none of whose jobs has finished has no log to read yet, so it is waited on for RUN_LEARN at
# most, until one has, and only when its workflow's file on the base prints the tree line.

# MWR_RUN_WAIT_SECONDS when set; else the longest of the repository's recent check runs and
# RUN_WAIT_SLACK more, or RUN_WAIT_DEFAULT when those were not measured, never past RUN_WAIT_CEILING.
# Settings, not measurements.
num_or_get "${MWR_RUN_WAIT_SECONDS:-}" ""; RUN_WAIT_SET="$num_r"
num_or_get "${MWR_RUN_LEARN_SECONDS:-}" 300; RUN_LEARN="$num_r"
RUN_WAIT_SLACK=300; RUN_WAIT_DEFAULT=1800; RUN_WAIT_CEILING=3600

# rw_logs: "<head> <run> <state> <base or ->" a line for each run whose log was read, so a log is
# read once. rw_key and rw_from: the wait under way and when it began. rw_over: a wait that reached
# its limit. rw_waited: "<head> <tip> <run>" of the run last waited on, for what is said once it ends.
rw_logs=""; rw_key=""; rw_from=0; rw_over=""; rw_waited=""

rw_bound_of(){   # sets rw_bound, in seconds, and rw_basis, what it rests on, as said
  local ck=""
  if [ -n "$RUN_WAIT_SET" ]; then rw_bound="$RUN_WAIT_SET"; rw_basis="MWR_RUN_WAIT_SECONDS"; return 0; fi
  case "${checks_took:-}" in ''|*[!0-9]*) ;; *) ck="$checks_took" ;; esac
  if [ -n "$ck" ]; then
    rw_bound=$(( ck + RUN_WAIT_SLACK ))
    rw_basis="the longest of $slug's recent check runs, $(dur "$ck"), and $(dur "$RUN_WAIT_SLACK") more"
  else
    rw_bound="$RUN_WAIT_DEFAULT"; rw_basis="$slug's recent check runs were not measured"
  fi
  [ "$rw_bound" -le "$RUN_WAIT_CEILING" ] && return 0
  rw_bound="$RUN_WAIT_CEILING"; rw_basis="$rw_basis, held to $(dur "$RUN_WAIT_CEILING")"
}

# What the log of job $2 of run $1 says: sets rw_state (known, none or unread), rw_base and rw_why.
# Returns 5 when GitHub refused the read for its rate limit, after pausing.
rw_read_log(){
  local out rc line mh
  rw_state=""; rw_base=""; rw_why=""
  # Every text below goes to a reader that may stop early as a here-string, never down a pipe: under
  # pipefail a writer cut off by SIGPIPE fails the pipeline, and a found line reads as missing.
  line="$(awk -v h="$head" -v r="$1" '$1 == h && $2 == r { print $3, $4; exit }' <<< "$rw_logs")"
  if [ -n "$line" ]; then
    rw_state="${line%% *}"; rw_base="${line#* }"; [ "$rw_base" != - ] || rw_base=""
    return 0
  fi
  out="$(gh_as api "repos/$slug/actions/jobs/$2/logs" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    if ghp_rate_limited "$out"; then rate_pause "the log of job $2 of run $1" "$out"; return 5; fi
    rw_state=unread; rw_why="${out:0:200}"; return 0
  fi
  line="$(grep -m 1 -o -E 'HEAD is now at [0-9a-f]+ Merge [0-9a-f]{40} into [0-9a-f]{40}' <<< "$out")"
  mh=""; [ -z "$line" ] || read -r _ _ _ _ _ _ mh _ rw_base <<< "$line"
  rw_state=none
  if [ -z "$line" ]; then
    rw_why="does not name the merge commit it tests"
  elif [ "$mh" != "$head" ]; then
    rw_why="names head ${mh:0:7}, not this one"; rw_base=""
  elif ! grep -q -E 'This run tests commit [0-9a-f]{40}, tree [0-9a-f]{40}\.' <<< "$out"; then
    rw_why="does not say it records its tree for a later run to stand on"
  else
    rw_state=known
  fi
  rw_logs="$rw_logs$head $1 $rw_state ${rw_base:--}"$'\n'
  return 0
}

# How run $1 itself stands, from GitHub's runs API: sets rw_end (going, unread, or the run's
# conclusion as GitHub spells it) and rw_why. Returns 5 after pausing for GitHub's rate limit.
rw_run_end(){
  local out rc st
  rw_end=unread; rw_why=""
  out="$(gh_as api "repos/$slug/actions/runs/$1" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    if ghp_rate_limited "$out"; then rate_pause "run $1" "$out"; return 5; fi
    rw_why="${out:0:200}"; return 0
  fi
  st="$(printf '%s' "$out" | jq -r '.status // ""' 2>/dev/null)"
  case "$st" in
    '') rw_why="GitHub's answer named no status" ;;
    completed)
      rw_end="$(printf '%s' "$out" | jq -r '.conclusion // ""' 2>/dev/null)"
      [ -n "$rw_end" ] || { rw_end=unread; rw_why="GitHub's answer named no conclusion for a completed run"; } ;;
    *) rw_end=going ;;
  esac
  return 0
}

# Whether workflow $1 (its name, as the rollup gives it) prints the tree line, read once a run from
# the workflow files on the base in this checkout. Only a run of such a workflow is waited on before
# any of its jobs has finished: elsewhere no run records a tree, and a wait would only delay.
rw_tw=""; rw_tw_read=""
rw_tree_workflow(){
  local f n
  if [ -z "$rw_tw_read" ]; then
    rw_tw_read=1
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      n="$(git -C "$top" show "$f" 2>/dev/null)" || continue
      n="$(sed -n -E "s/^name:[[:space:]]*[\"']?([^\"']*)[\"']?[[:space:]]*\$/\\1/p" <<< "$n")"; n="${n%%$'\n'*}"
      [ -z "$n" ] || rw_tw="$rw_tw$n"$'\n'
    done <<< "$(git -C "$top" grep -l -F 'This run tests commit' "origin/$base" -- .github/workflows 2>/dev/null)"
  fi
  [ -n "$1" ] || return 1
  case $'\n'"$rw_tw" in *$'\n'"$1"$'\n'*) return 0 ;; esac
  return 1
}

run_wait(){
  local runs r j w url wait_run="" learn_run="" key bound what waited
  [ -n "$base_tip" ] || return 0
  # Each Actions run of the head with a job not finished, its first finished job (- for none) and
  # its workflow's name.
  runs="$(printf '%s' "$view" | jq -r '[.statusCheckRollup[]? | select((.detailsUrl // "") | test("/actions/runs/[0-9]+/job/[0-9]+"))
      | {r: (.detailsUrl | capture("/runs/(?<r>[0-9]+)/").r), j: (.detailsUrl | capture("/job/(?<j>[0-9]+)").j | tonumber), done: (.status == "COMPLETED"), w: (.workflowName // "")}]
    | group_by(.r)[] | select(any(.[]; .done | not)) | "\(.[0].r) \([.[] | select(.done) | .j] | min // "-") \(.[0].w)"' 2>/dev/null)" || runs=""
  # The run waited on has no job listed as going: judged by the run itself, since every job can have
  # finished before the one that records its tree is created, and a canceled job is no failed job.
  if [ -n "$rw_waited" ] && [ "$rw_waited" = "$head $base_tip ${rw_waited##* }" ]; then
    r="${rw_waited##* }"; url="https://github.com/$slug/actions/runs/$r"
    case $'\n'"$runs" in *$'\n'"$r "*) ;; *)
      rw_run_end "$r" || return 5
      case "$rw_end" in
        going) wait_run="$r" ;;
        success) rw_waited=""
          say_once "rw-passed:$head:$r" "Head ${head:0:7}: its run passed with $base at ${base_tip:0:7}, still $base's tip ($url), so the branch is updated now, and the new head's run can stand on that run's tree." ;;
        unread) rw_waited=""
          say_once "rw-end:$head:$r" "Head ${head:0:7}: no job of its run $url is going, but the run itself could not be read ($rw_why), so whether it passed is not known, and the branch is updated now as before." ;;
        *) rw_waited=""
          say_once "rw-end:$head:$r" "Head ${head:0:7}: its run $url ended $rw_end, not a pass, so the branch is updated now as before." ;;
      esac ;;
    esac
  fi
  while read -r r j w; do
    [ -n "$r" ] || continue
    url="https://github.com/$slug/actions/runs/$r"
    if [ "$j" = - ]; then rw_tree_workflow "$w" && learn_run="$r"; continue; fi
    rw_read_log "$r" "$j" || return 5
    case "$rw_state" in
      known)
        if [ "$rw_base" = "$base_tip" ]; then wait_run="$r"
        else say_once "rw-older:$head:$r:$base_tip" "Head ${head:0:7}: its run $url tests it merged with $base at ${rw_base:0:7}, and $base has moved to ${base_tip:0:7} since, so the update does not wait for it."; fi ;;
      unread) say_once "rw-unread:$head:$r" "Head ${head:0:7}: the log of its run $url could not be read ($rw_why), so which tree it tests is not known, and the update does not wait for it." ;;
      none) say_once "rw-none:$head:$r" "Head ${head:0:7}: the log of its run $url $rw_why, so the update does not wait for it." ;;
    esac
  done <<< "$runs"
  if [ -n "$wait_run" ]; then
    r="$wait_run"; rw_bound_of; bound="$rw_bound"; what="is still going"
  elif [ -n "$learn_run" ]; then
    r="$learn_run"; bound="$RUN_LEARN"; rw_basis="MWR_RUN_LEARN_SECONDS"
    what="has not finished a job, so which tree it tests is not known,"
  else
    return 0
  fi
  url="https://github.com/$slug/actions/runs/$r"
  key="$head $base_tip $r ${wait_run:+tree}"
  [ "$rw_over" != "$key" ] || return 0
  if [ "$key" != "$rw_key" ]; then rw_key="$key"; now_get; rw_from="$now_r"; fi
  now_get; waited=$(( now_r - rw_from ))
  if [ "$waited" -ge "$bound" ]; then
    rw_over="$key"
    say "Head ${head:0:7}: its run $url $what after $(dur "$waited") of waiting, the limit of $(dur "$bound") ($rw_basis), so the branch is updated now as before, which cancels that run."
    return 0
  fi
  out_of_time "is behind $base, waiting for its run $url"
  if [ -n "$wait_run" ]; then
    rw_waited="$head $base_tip $r"
    wait_a_look "run:$r" "Head ${head:0:7}: $behind behind $base, but its run $url tests it merged with $base at ${base_tip:0:7}, still $base's tip, the tree an update would make, so it is waited on rather than canceled by an update (for up to $(dur "$bound"): $rw_basis)." grows
  else
    wait_a_look "run-learn:$r" "Head ${head:0:7}: $behind behind $base, and its run $url has not finished a job yet, so which tree it tests cannot be read yet; waiting up to $(dur "$bound") ($rw_basis) for one before updating." grows
  fi
  return 5
}
