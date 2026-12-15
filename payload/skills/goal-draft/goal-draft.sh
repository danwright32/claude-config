#!/usr/bin/env bash
# Turns a session's unfinished items into one /goal line, prints it, and copies it to the clipboard.
#
# Reads lines on stdin, fields separated by tabs:
#   item       <owner/repo>  <number>  <short label>  [<finish line for this item only>]
#   milestone  <owner/repo>  <number>
#   task       <words>                       (work with no issue, kept as written)
#   approve    <words>                       (a blocked step Dan approves, after "I approve")
#
# Each item and milestone is read live from GitHub, and a closed issue, a closed or merged pull
# request and a closed milestone are left out, each named on stderr with why.
#
# Exit codes: 0 the line is printed and copied; 2 every item is finished, nothing copied; 3 the line
# is past the 4000 characters a /goal condition may hold, nothing copied; 4 an item's state could
# not be read, nothing copied (an unread item is never dropped, since it may be the open one);
# 64 the input is wrong.
set -uo pipefail

MAX=4000
FINISH='Each is merged and confirmed live unless it says otherwise, or stops with one line in handoff.md saying what it waits on.'
MILESTONE_STOP='any issue that needs me stops with one line in handoff.md saying what it waits on'

repos=()     # owner/repo, first seen order
groups=()    # the items of repos[i], already written out
tasks=()
approvals=()
milestones=() # "N (title) in owner/repo", open ones only
dropped=0
lines=0

say() { printf '%s\n' "$*" >&2; }

state_of() { # state_of <owner/repo> <issues|milestones> <number>: prints gh's two lines, or fails
  gh api "repos/$1/$2/$3" --jq "$([[ "$2" == issues ]] && echo '.state, (.pull_request.merged_at // "")' || echo '.state, .title')"
}

add_to_repo() { # add_to_repo <owner/repo> <written item>
  local i
  for i in "${!repos[@]}"; do
    if [[ "${repos[$i]}" == "$1" ]]; then groups[$i]="${groups[$i]}, $2"; return; fi
  done
  repos+=("$1")
  groups+=("$1 $2")
}

while IFS=$'\t' read -r kind a b c d || [[ -n "${kind:-}" ]]; do
  [[ -z "${kind:-}" ]] && continue
  lines=$((lines + 1))
  case "$kind" in
    item|milestone)
      [[ "$a" == */* && "$b" =~ ^[0-9]+$ ]] || { say "goal-draft: a $kind line needs <owner/repo> and a number, got: $a $b"; exit 64; }
      kindpath=$([[ "$kind" == item ]] && echo issues || echo milestones)
      if ! got="$(state_of "$a" "$kindpath" "$b" 2>&1)"; then
        say "goal-draft: the state of $a$([[ "$kind" == item ]] && echo "#$b" || echo " milestone $b") could not be read ($got), so nothing was copied. Check it and run again."
        exit 4
      fi
      state="$(printf '%s\n' "$got" | sed -n 1p)"
      second="$(printf '%s\n' "$got" | sed -n 2p)"
      if [[ "$kind" == item ]]; then
        [[ -n "$c" ]] || { say "goal-draft: $a#$b needs a short label"; exit 64; }
        if [[ -n "$second" ]]; then say "left out: $a#$b ($c) is merged"; dropped=$((dropped + 1)); continue; fi
        if [[ "$state" != open ]]; then say "left out: $a#$b ($c) is $state"; dropped=$((dropped + 1)); continue; fi
        add_to_repo "$a" "#$b ($c${d:+: $d})"
      else
        if [[ "$state" != open ]]; then say "left out: $a milestone $b ($second) is $state"; dropped=$((dropped + 1)); continue; fi
        milestones+=("$b ($second) in $a")
      fi
      ;;
    task)    [[ -n "$a" ]] || { say "goal-draft: a task line needs its words"; exit 64; }; tasks+=("$a") ;;
    approve) [[ -n "$a" ]] || { say "goal-draft: an approve line needs its words"; exit 64; }; approvals+=("$a") ;;
    *) say "goal-draft: unknown line kind \"$kind\" (item, milestone, task or approve)"; exit 64 ;;
  esac
done

[[ "$lines" -gt 0 ]] || { say "goal-draft: no items were given"; exit 64; }

open_count=$(( ${#groups[@]} + ${#tasks[@]} + ${#milestones[@]} ))
if [[ "$open_count" -eq 0 ]]; then
  say "goal-draft: nothing is left to do: every item given ($dropped) is finished, so no goal was copied."
  exit 2
fi

if [[ ${#milestones[@]} -eq 1 && ${#groups[@]} -eq 0 && ${#tasks[@]} -eq 0 ]]; then
  goal="complete and close milestone ${milestones[0]}; $MILESTONE_STOP"
else
  parts=()
  for m in ${milestones[@]+"${milestones[@]}"}; do parts+=("milestone $m (complete and close it)"); done
  for g in ${groups[@]+"${groups[@]}"}; do parts+=("$g"); done
  for t in ${tasks[@]+"${tasks[@]}"}; do parts+=("$t"); done
  joined="$(printf '%s; ' "${parts[@]}")"
  goal="Finish ${joined%; }. $FINISH"
fi
for ap in ${approvals[@]+"${approvals[@]}"}; do goal="$goal I approve ${ap%.}."; done

line="/goal $goal"
if [[ ${#line} -gt $MAX ]]; then
  say "goal-draft: the line is ${#line} characters, past the $MAX a /goal condition may hold, so nothing was copied. Shorten the labels or split the night."
  exit 3
fi

printf '%s' "$line" | pbcopy || { say "goal-draft: copying to the clipboard failed"; exit 1; }
printf '%s\n' "$line"
