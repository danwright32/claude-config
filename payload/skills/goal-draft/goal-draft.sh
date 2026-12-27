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

APPROVAL_STEMS = [
    "approv", "authoriz", "authoris", "allow", "permit", "permiss", "consent", "sanction",
    "endors", "bless", "grant", "okay", "cleared", "clearance", "proceed", "hereby",
    "green light", "greenlight", "green lit", "greenlit",
    "sign off", "signs off", "signed off", "signing off", "signoff",
    "go ahead", "goes ahead", "going ahead", "goahead",
]
STEM_PREFIXES = ["un", "pre", "re", "auto"]
APPROVAL_WORDS = ["ok", "oks", "okd", "oked", "o k", "lgtm"]
PERSON_WORDS = [
    "i", "im", "ive", "me", "my", "we", "weve", "our", "ours",
    "you", "youre", "youve", "youll", "youd", "your", "yours",
    "dan", "dans", "daniel", "daniels",
]
GO_AHEAD_PHRASES = [
    "without asking", "without waiting", "without checking",
    "no need to ask", "no need to wait",
    "do not ask", "do not wait", "don t ask", "don t wait", "dont ask", "dont wait",
    "never ask", "never wait",
    "claude may", "claude can", "session may", "session can", "sessions may", "sessions can",
    "agent may", "agent can", "agents may", "agents can",
    "feel free", "is free to", "are free to", "good to go", "safe to", "yes",
]
PLAIN_SPACES = " \n"
BLANK_SYMBOL = "\u2800"
LETTERS_WITH_NO_ACCENT_TO_DROP = str.maketrans({
    "\u0131": "i", "\u00f8": "o", "\u0142": "l", "\u0111": "d", "\u00f0": "d", "\u0127": "h",
    "\u0167": "t", "\u014b": "n", "\u00fe": "th", "\u00e6": "ae", "\u0153": "oe",
})
UNREADABLE = "a character that cannot be read plainly (an invisible one, a space that is not a plain space, or a letter with no plain Latin form)"


def any_of(entries):
    return "(?:" + "|".join(entries) + ")"


LISTS = [
    ("an approval word", rf"\b(?:{any_of(STEM_PREFIXES)}?{any_of(APPROVAL_STEMS)}\w*|{any_of(APPROVAL_WORDS)}\b)"),
    ("a word that speaks for or to a person", rf"\b{any_of(PERSON_WORDS)}\b"),
    ("words telling the reader to go ahead", rf"\b{any_of(GO_AHEAD_PHRASES)}\b"),
]


def read_plainly(ch):
    if ch in PLAIN_SPACES:
        return True
    if unicodedata.category(ch)[0] in "CZ" or ch == BLANK_SYMBOL:
        return False
    return not ch.isalpha() or ord(ch) < 0x250 or 0x1E00 <= ord(ch) <= 0x1EFF


def without_marks(title):
    kept = []
    for ch in unicodedata.normalize("NFKD", title):
        if unicodedata.category(ch)[0] != "M":
            kept.append(ch)
        elif not unicodedata.combining(ch) and kept and kept[-1].isalpha():
            return None
    return "".join(kept)


def wording(title):
    if not all(read_plainly(ch) for ch in unicodedata.normalize("NFC", title)):
        return UNREADABLE
    unmarked = without_marks(title)
    if unmarked is None:
        return UNREADABLE
    plain = unmarked.casefold().translate(LETTERS_WITH_NO_ACCENT_TO_DROP)
    if any(ch.isalpha() and not ch.isascii() for ch in plain):
        return UNREADABLE
    words = re.sub(r"[^a-z0-9]+", " ", plain).strip()
    for label, pattern in LISTS:
        if re.search(pattern, words):
            return label
    return None


found = wording(sys.stdin.buffer.read().decode("utf-8", "surrogateescape"))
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
        wording="$(approval_wording "$title" 2>"$errf")"; rc=$?
        if [[ $rc -ne 0 && $rc -ne $APPROVAL_WORDING_FOUND ]]; then
          check_said="$(tail -n 1 "$errf" | cut -c 1-200)"
          say "goal-draft: the title of $name could not be checked (python3, which makes the check, ended with $rc${check_said:+: $check_said}), so nothing was copied. Check that python3 runs, then run this again."
          exit 4
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND && "$state" == closed ]]; then
          say "left out: $name is closed (its title is not shown here, since the title check refused it)"; dropped=$((dropped + 1)); continue
        fi
        if [[ $rc -eq $APPROVAL_WORDING_FOUND ]]; then
          say "goal-draft: the title of $name on GitHub holds ${wording:-wording the title check refuses}, so it cannot go in a /goal line: no goal was drafted, nothing was copied, and the title is not repeated here. Sleep mode reads the words of a goal as Dan's, and its approvals come only from approve lines. Tell Dan which milestone it is. To go on now, give the milestone's open issues as item lines in place of the milestone line, each labeled in your own words and never the title's. Only Dan or the milestone's owner renames it on GitHub, never this session."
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
