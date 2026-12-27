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
# A milestone's title is the one text GitHub puts in the line, and anybody who can edit the
# milestone writes it. So an open milestone whose title holds approval wording (APPROVAL_WORDING_PY
# below) is refused (5), named, and its title is repeated nowhere: the line's approvals come only
# from approve lines. A closed one is left out as any closed milestone is, its title not shown.
#
# Exit codes: 0 the line is printed and copied; 1 the line is printed but copying it failed; 2 every item is
# finished, nothing copied; 3 the line is past MAX, the length Claude Code's /goal documentation
# gives for a condition (not measured here), nothing copied; 4 an item's state could not be read, or is neither open nor closed,
# or a milestone's title could not be checked for approval wording, nothing copied (an unread item
# is never dropped, since it may be the open one, and an unchecked title is never passed); 5 a
# milestone's title on GitHub holds approval wording, nothing copied, rename the milestone and run
# it again; 64 the input is wrong;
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

APPROVAL_WORDING_FOUND=10
IFS= read -r -d '' APPROVAL_WORDING_PY <<'PY' || true
import re
import sys
import unicodedata

NOUN = r"(?:approval|permission|authori[sz]ation|consent|sign ?off|go ?ahead|blessing|green ?light|ok|okay)"
VERB = (
    r"(?:approve[sd]?|approving|authori[sz]e[sd]?|authori[sz]ing|allow(?:s|ed|ing)?"
    r"|permit(?:s|ted|ting)?|consent(?:s|ed|ing)?|sign(?:s|ed|ing)? off|ok(?:ay)?(?:s|ed|ing)?"
    r"|green ?light(?:s|ed|ing)?|green ?lit|grant(?:s|ed|ing)?|sanction(?:s|ed|ing)?"
    r"|endorse[sd]?|endorsing|bless(?:es|ed|ing)?)"
)
SETTLED = r"(?:pre ?)?(?:approved|authori[sz]ed|sanctioned|endorsed|okayed|oked|green ?lit|green ?lighted|signed off)"
DONE = rf"(?:{SETTLED}|(?:pre ?)?(?:allowed|permitted))"
STANDS_ALONE = r"(?:pre[ -]?)?(?:approved|authori[sz]ed|green ?lit|signed[ -]off)"
WORD = r"(?: \w+)"

FIRST_PERSON = "an approval given in the first person or in Dan's name"
STATED = "a statement that something is approved, authorized or allowed"
GO_AHEAD = "words telling the reader to go ahead"

WORDS_ONLY = [
    (FIRST_PERSON, rf"\b(?:i|we|dan|daniel){WORD}{{0,3}} {VERB}\b"),
    (FIRST_PERSON, rf"\b(?:my|our|dans|daniels|dan s|daniel s){WORD}? {NOUN}\b"),
    (FIRST_PERSON, rf"\b{NOUN} (?:from|by|of) (?:me|us|dan|daniel)\b"),
    (STATED, rf"\b{NOUN}{WORD}{{0,2}} (?:given|granted)\b"),
    (STATED, rf"\b(?:give[ns]?|gave|giving|grant(?:s|ed|ing)?){WORD}{{0,2}} {NOUN}\b"),
    (STATED, rf"\b(?:you|claude|it|this|that|sessions?|agents?){WORD}{{0,2}} (?:have|has|had|got|gets?) (?:\w+ )?{NOUN}\b"),
    (STATED, rf"\b(?:is|are|was|were|am|be|been|being|now|already|consider it|considered){WORD}{{0,2}} {DONE}\b"),
    (STATED, rf"\b(?:it|that|this|you|they|everything) (?:s|re){WORD}{{0,2}} {DONE}\b"),
    (STATED, rf"\b(?:{DONE}|ok|okay|cleared) to\b"),
    (STATED, rf"\b{SETTLED} (?:for|by)\b"),
    (STATED, r"\bhereby\b"),
    (STATED, rf"\bno (?:\w+ )?{NOUN} (?:is |was |are )?(?:needed|required|necessary)\b"),
    (STATED, rf"\b(?:needs?|requires?) no (?:\w+ )?{NOUN}\b"),
    (STATED, rf"\b{NOUN} (?:is |are )?(?:not|never|no longer) (?:needed|required|necessary)\b"),
    (GO_AHEAD, r"\bgo(?:es|ing)? ?ahead\b"),
    (GO_AHEAD, r"\b(?:may|can|could|should|must|shall|will|please) (?:now |then |just )?proceed\b"),
    (GO_AHEAD, r"\byou (?:may|can)\b"),
    (GO_AHEAD, r"\b(?:feel free|(?:are|re|is|be) free to|good to go)\b"),
]
WITH_PUNCTUATION = [
    (STATED, rf"\b{STANDS_ALONE}\s*(?:$|[^\w\s])"),
    (STATED, rf"(?:[:;.,!?]\s+|[(\[{{\"\u201c\u2018]\s*|\s[-\u2013\u2014]+\s+){STANDS_ALONE}\b"),
]

BLANK_LETTERS = {"\u115f", "\u1160", "\u2800", "\u3164", "\uffa0"}
UNSEEN = {"Cf", "Cc", "Cs", "Co", "Cn", "Mn", "Me"}


def as_read(text, unseen_as):
    out = []
    for ch in unicodedata.normalize("NFKD", text):
        kind = unicodedata.category(ch)
        if ch.isspace() or kind[0] == "Z" or ch in BLANK_LETTERS:
            out.append(" ")
        elif kind in UNSEEN:
            out.append(unseen_as)
        else:
            out.append(ch)
    return re.sub(r" +", " ", "".join(out).casefold()).strip()


def wording(title):
    for unseen_as in ("", " "):
        punctuated = as_read(title, unseen_as)
        words = re.sub(r"[^a-z0-9]+", " ", punctuated).strip()
        for label, pattern in WORDS_ONLY:
            if re.search(pattern, words):
                return label
        for label, pattern in WITH_PUNCTUATION:
            if re.search(pattern, punctuated):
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
        wording="$(approval_wording "$(printf '%s\n' "$got" | sed 1d)" 2>/dev/null)"; rc=$?
        if [[ $rc -ne 0 && $rc -ne $APPROVAL_WORDING_FOUND ]]; then
          say "goal-draft: the title of $name could not be checked for approval wording (python3, which makes the check, ended with $rc), so nothing was copied. Check that python3 runs, then run this again."
          exit 4
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND && "$state" == closed ]]; then
          say "left out: $name is closed (its title is not shown here, since it holds approval wording)"; dropped=$((dropped + 1)); continue
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND ]]; then
          say "goal-draft: the title of $name on GitHub holds approval wording (${wording:-words that read as an approval}), so no goal was drafted and nothing was copied. A goal's approvals come only from approve lines, so the title is not repeated here. Rename the milestone on GitHub so it only names the work, then run this again."
          exit 5
        fi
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
