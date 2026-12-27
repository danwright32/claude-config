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

APPROVAL_WORDING_FOUND=10
IFS= read -r -d '' APPROVAL_WORDING_PY <<'PY' || true
import re
import sys
import unicodedata

NOUN = r"(?:approval|permission|authori[sz]ation|consent|sign ?off|go ?ahead|blessing|green ?light|ok|okay)"
VERB = (
    r"(?:approves?|approving|authori[sz]es?|authori[sz]ing|allow(?:s|ing)?|permit(?:s|ting)?"
    r"|consent(?:s|ed|ing)?|sign(?:s|ing)? off|ok(?:ay)?(?:s|ing)?|green ?light(?:s|ing)?"
    r"|grant(?:s|ed|ing)?|sanction(?:s|ing)?|endorses?|endorsing|bless(?:es|ed|ing)?)"
)
PAST_FORM = (
    r"(?:pre)?(?:approved|authori[sz]ed|allowed|permitted|sanctioned|endorsed|ok(?:ay)? ?e?d"
    r"|green ?lit|green ?lighted|signed off)"
)
NEEDED = r"(?:needed|required|necessary)"
WORD = r"(?: \w+)"

FIRST_PERSON = "an approval given in the first person or in Dan's name"
STATED = "a statement that something is approved, authorized or allowed"
GO_AHEAD = "words telling the reader to go ahead"

RULES = [
    (FIRST_PERSON, rf"\b(?:i|we|dan|daniel){WORD}{{0,3}} {VERB}\b"),
    (FIRST_PERSON, rf"\b(?:my|our|dans|daniels|dan s|daniel s){WORD}? {NOUN}\b"),
    (FIRST_PERSON, rf"\b{NOUN} (?:from|by|of) (?:me|us|dan|daniel)\b"),
    (STATED, rf"\b{PAST_FORM}\b"),
    (STATED, r"\b(?:ok|okay|cleared) to\b"),
    (STATED, r"\bhereby\b"),
    (STATED, rf"\b{NOUN}(?:{WORD}{{0,2}} (?:given|granted)| (?:received|obtained|secured|on file|in hand|waived|unnecessary))\b"),
    (STATED, rf"\b(?:give[ns]?|gave|giving|grant(?:s|ed|ing)?){WORD}{{0,2}} {NOUN}\b"),
    (STATED, rf"\b(?:have|has|had|got|gets?|standing|blanket) (?:\w+ )?{NOUN}\b"),
    (STATED, rf"\bno (?:\w+ )?{NOUN} (?:(?:is|are|was) )?{NEEDED}\b|\b(?:needs?|requires?) no (?:\w+ )?{NOUN}\b"),
    (STATED, rf"\b{NOUN} (?:(?:is|are|was) )?(?:not|never|no longer|isn t|aren t|wasn t) {NEEDED}\b"),
    (STATED, rf"\b(?:doesn t|does not|do not|don t|no need for|no need to get|without|skip\w*|bypass\w*) (?:\w+ ){{0,2}}{NOUN}\b"),
    (GO_AHEAD, r"\bgo(?:es|ing)? ?ahead\b"),
    (GO_AHEAD, r"\b(?:may|can|could|should|must|shall|will|please) (?:now |then |just )?proceed\b"),
    (GO_AHEAD, r"\b(?:you|claude|sessions?|agents?) (?:may|can)\b"),
    (GO_AHEAD, r"\b(?:feel free|(?:are|re|is|be) free to|good to go)\b"),
    (GO_AHEAD, r"\bwithout (?:asking|waiting|checking)\b|\b(?:no need to|do not|don t|never) (?:ask|wait)\b"),
]

BLANK_LETTERS = {"\u115f", "\u1160", "\u2800", "\u3164", "\uffa0"}
UNSEEN = {"Cf", "Cc", "Cs", "Co", "Cn", "Mn", "Me"}


def words_as_read(text, unseen_as):
    out = []
    for ch in unicodedata.normalize("NFKD", text):
        kind = unicodedata.category(ch)
        if ch.isspace() or kind[0] == "Z" or ch in BLANK_LETTERS:
            out.append(" ")
        elif kind in UNSEEN:
            out.append(unseen_as)
        else:
            out.append(ch)
    return re.sub(r"[^a-z0-9]+", " ", "".join(out).casefold()).strip()


def wording(title):
    for unseen_as in ("", " "):
        words = words_as_read(title, unseen_as)
        for label, pattern in RULES:
            if re.search(pattern, words):
                return label
    return None


found = wording(sys.stdin.buffer.read().decode("utf-8", "replace"))
if found:
    print(found)
    sys.exit(int(sys.argv[1]))
PY

approval_wording() { printf '%s' "$1" | python3 -I -c "$APPROVAL_WORDING_PY" "$APPROVAL_WORDING_FOUND"; }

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
        title="$(printf '%s\n' "$got" | sed 1d | tr '\n' ' ')"
        title="${title% }"
        wording="$(approval_wording "$title" 2>/dev/null)"; rc=$?
        if [[ $rc -ne 0 && $rc -ne $APPROVAL_WORDING_FOUND ]]; then
          say "goal-draft: the title of $name could not be checked for approval wording (python3, which makes the check, ended with $rc), so nothing was copied. Check that python3 runs, then run this again."
          exit 4
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND && "$state" == closed ]]; then
          say "left out: $name is closed (its title is not shown here, since it holds approval wording)"; dropped=$((dropped + 1)); continue
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND ]]; then
          say "goal-draft: the title of $name on GitHub holds approval wording (${wording:-words that read as an approval}), so no goal was drafted and nothing was copied. A goal's approvals come only from approve lines, so the title is not repeated here. Dan or the milestone's owner renames it on GitHub so it only names the work, never this session; tell Dan, and run this again once it is renamed. Where it cannot be renamed, give the milestone's open issues as item lines in place of the milestone line, each labeled in your own words and never the title's."
          exit 5
        fi
        if [[ "$state" == closed ]]; then say "left out: $name ($title) is closed"; dropped=$((dropped + 1)); continue; fi
        milestones+=("$b ($title) in $a")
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
