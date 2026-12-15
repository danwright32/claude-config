#!/usr/bin/env bash
# Turns a session's unfinished items into one /goal line, prints it, and copies it to the clipboard.
#
# Reads lines on stdin, fields separated by single tabs, no field empty:
#   item       <owner/repo>  <number>  <short label>  [<finish line for this item only>]
#   milestone  <owner/repo>  <number>
#   task       <words>                       (work with no issue, kept as written)
#   approve    <words>                       (a blocked step Dan approves, after "I approve")
#
# Each item and milestone is read live from GitHub, and a closed issue, a closed or merged pull
# request and a closed milestone are left out, each named on stderr with why. An item given twice
# the same way is written once; twice with different words, it is refused (64).
#
# Exit codes: 0 the line is printed and copied; 1 the line is printed but copying it failed; 2 every item is
# finished, nothing copied; 3 the line is past MAX, the length Claude Code's /goal documentation
# gives for a condition (not measured here), nothing copied; 4 an item's state could not be read, or is neither open nor closed, nothing
# copied (an unread item is never dropped, since it may be the open one); 64 the input is wrong;
# 75 GitHub's allowance fell under the floor kept for merges (hooks/lib/gh-allowance.sh), nothing
# copied, run it again after the reset it names.
set -uo pipefail

# Each item is a read, so the reads go through the allowance helper every bulk reader uses.
# shellcheck source=../../hooks/lib/gh-allowance.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/gh-allowance.sh" || {
  echo "goal-draft: hooks/lib/gh-allowance.sh could not be loaded, so the allowance kept for merges could not be kept. Nothing was read or copied." >&2
  exit 4
}

MAX=4000
FINISH='Each is merged and confirmed live unless it says otherwise, or stops with one line in handoff.md saying what it waits on.'
MILESTONE_STOP='any issue that needs me stops with one line in handoff.md saying what it waits on.'
# Tab is whitespace to read, so two tabs in a row would collapse and shift the fields after an empty
# one; reading on a byte that is not whitespace keeps every field where it was written.
SEP=$'\037'

repos=()     # owner/repo, first seen order
groups=()    # the items of repos[i], already written out
tasks=()
approvals=()
milestones=() # "N (title) in owner/repo", open ones only
seen_keys=()  # each item and milestone given, and beside it the whole line it was given with
seen_lines=()
dropped=0
work_lines=0

say() { printf '%s\n' "$*" >&2; }
bad() { say "goal-draft: $*"; exit 64; }

add_to_repo() { # add_to_repo <owner/repo> <written item>
  local i
  for i in "${!repos[@]}"; do
    if [[ "${repos[$i]}" == "$1" ]]; then groups[$i]="${groups[$i]}, $2"; return; fi
  done
  repos+=("$1")
  groups+=("$1 $2")
}

errf="$(mktemp "${TMPDIR:-/tmp}/goal-draft-err.XXXXXX")"
trap 'rm -f "$errf"' EXIT

input="$(tr -d '\r' | tr '\t' "$SEP")"

while IFS="$SEP" read -r kind a b c d rest || [[ -n "${kind:-}" ]]; do
  [[ -z "${kind:-}" ]] && continue
  [[ -z "${rest:-}" ]] || bad "a $kind line has more fields than it takes: $kind $a"
  case "$kind" in
    item|milestone)
      work_lines=$((work_lines + 1))
      [[ "$a" == */* && "$b" =~ ^[0-9]+$ ]] || bad "a $kind line needs <owner/repo> and a number, got: $a $b"
      if [[ "$kind" == item ]]; then
        [[ -n "$c" ]] || bad "$a#$b needs a short label"
        name="$a#$b"; path="issues"; filter='.state, (.pull_request.merged_at // "")'
      else
        [[ -z "$c$d" ]] || bad "a milestone line takes only <owner/repo> and a number: $a $b"
        name="$a milestone $b"; path="milestones"; filter='.state, .title'
      fi
      key="$kind $(printf '%s' "$a" | tr '[:upper:]' '[:lower:]')#$b"
      given="$kind|$a|$b|$c|$d"
      twice=
      for i in "${!seen_keys[@]}"; do
        if [[ "${seen_keys[$i]}" == "$key" ]]; then
          # Keeping either copy of two that differ would drop the other's label or finish line.
          [[ "${seen_lines[$i]}" == "$given" ]] || bad "$name is given twice with different words; give it once"
          twice=1
        fi
      done
      if [[ -n "$twice" ]]; then say "given twice, written once: $name"; continue; fi
      seen_keys+=("$key")
      seen_lines+=("$given")
      # gh's stderr (an error, or GH_DEBUG lines on a good read) is kept apart from the state it prints.
      got="$(gha_gh api "repos/$a/$path/$b" --jq "$filter" 2>"$errf")"; rc=$?
      if [[ $rc -eq $GHA_STOP_EXIT ]] && gha_stopped; then
        cat "$errf" >&2
        gha_stop_exit "goal-draft, copying nothing,"
      fi
      if [[ $rc -ne 0 ]]; then
        say "goal-draft: the state of $name could not be read ($(tr '\n' ' ' < "$errf")), so nothing was copied. Check it and run again."
        exit 4
      fi
      state="$(printf '%s\n' "$got" | sed -n 1p)"
      second="$(printf '%s\n' "$got" | sed -n 2p)"
      if [[ "$state" != open && "$state" != closed ]]; then
        say "goal-draft: GitHub gave $name the state \"$state\", neither open nor closed, so nothing was copied."
        exit 4
      fi
      if [[ "$kind" == item ]]; then
        if [[ -n "$second" ]]; then say "left out: $name ($c) is merged"; dropped=$((dropped + 1)); continue; fi
        if [[ "$state" == closed ]]; then say "left out: $name ($c) is closed"; dropped=$((dropped + 1)); continue; fi
        add_to_repo "$a" "#$b ($c${d:+: $d})"
      else
        if [[ "$state" == closed ]]; then say "left out: $name ($second) is closed"; dropped=$((dropped + 1)); continue; fi
        milestones+=("$b ($second) in $a")
      fi
      ;;
    task|approve)
      [[ -n "$a" && -z "$b$c$d" ]] || bad "a $kind line takes one field of words, got: $kind $a $b"
      if [[ "$kind" == task ]]; then tasks+=("$a"); work_lines=$((work_lines + 1)); else approvals+=("$a"); fi
      ;;
    *) bad "unknown line kind \"$kind\" (item, milestone, task or approve)" ;;
  esac
done <<EOF
$input
EOF

[[ "$work_lines" -gt 0 ]] || bad "no items were given (an approval needs an item, milestone or task to go with)"

if [[ $(( ${#groups[@]} + ${#tasks[@]} + ${#milestones[@]} )) -eq 0 ]]; then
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

# Printed before copying, so a failed copy still leaves the line to hand over another way.
printf '%s\n' "$line"
printf '%s' "$line" | pbcopy || { say "goal-draft: copying to the clipboard failed"; exit 1; }
