#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# Refuse a session's ordinary command to put the changelog/announce label on a pull request until
# Dan has approved the wording that pull request would carry (claude-config#3666; his words for the
# feature: "it should ask me before applying the label"). And refuse a write to the record of what
# he approved, which only his own answer in the picker adds to, and a session's command that runs
# the library that writes that record in any form but the two that only read (claude-config#3703).
#
# The rule, the commands it reads and its messages live in announce_label_gate.py. This is only the
# wrapper: leave at once on a call naming none of the label, the record's folder, the library that
# writes the record or the milestone helper (the comment above judged_call, below, says each in
# full), run the gate, and refuse when the gate itself fails, since a gate that did not run is not
# one that found nothing (L98).
#
# One more call is read, and never refused for what it is (claude-config#3669): a Bash call that runs
# the milestone helper, create-milestone.sh. Before it runs, Dan's answers about whether a feature is
# announced to agents are read from this session's pickers into the record, where the helper's own
# question, which reads the record only, finds them.
#
# This is the EARLY refusal, for the ordinary routes. A label put on by a route it cannot read (a
# name built at run time, a script, GitHub's own page) is not seen here and still cannot merge: the
# merge gate, require-changelog-tag.sh, is what holds that an announcement merges only on wording
# Dan approved.
#
# Every refusal is a deny, never a question: a permission prompt shows the command and not the
# wording, and sleep mode can answer one with Dan asleep (db-write-ask.sh). No override: the remedy
# is always open, ask him with the picker the refusal describes.
#
# Seams, for the tests: ANNOUNCE_APPROVALS_DIR (read by lib/announce-approval.py) names another
# record, and ANNOUNCE_LABEL_GITHUB_SECONDS shortens the wait on GitHub (it can only shorten it).

set -uo pipefail

payload="$(cat)"

# Every Bash call and every file edit reaches this hook, so the commonest call leaves here, before
# anything is loaded: only one naming the label, the record's folder, the library that writes the
# record (lib/announce-approval.py, by its file name), or the milestone helper (create-milestone.sh,
# by its file name, claude-config#3669: the case below says what such a call is judged for) is
# judged. The library's name was missing here, so a command running it to write an approval from a
# made up transcript named none of the three there were then and left at this test
# (claude-config#3703). Matched in the C
# locale, so a byte that is not UTF-8 cannot hide the words after it, and in any letter case, since
# GitHub matches a label's name in either. A slash JSON wrote as an escape is matched too.
# The match in any letter case is this test's alone: it is switched off again before returning, so
# the libraries loaded below find the shell matching as it always does.
judged_call() {
  local LC_ALL=C found=1
  shopt -s nocasematch
  case "$1" in
    *changelog/announce*|*'changelog\/announce'*|*announce-approvals*|*announce-approval.py*) found=0 ;;
    # The milestone helper (claude-config#3669). Its plan may carry Dan's answer about announcing
    # the feature, which the helper takes only from the record, and only a hook writes his answer
    # there: so the call that runs the helper is where this hook reads his picker in. It is judged
    # for nothing else, and it is refused only when this hook itself cannot run.
    *create-milestone.sh*) found=0 ;;
  esac
  shopt -u nocasematch
  return "$found"
}
# A pair of braces the shells expand makes the label's name in a payload that holds it nowhere
# (`--add-label=changelog/a{nnounce,}`, claude-config#5178), so a payload holding one is read.
# Which payload holds one is lib/brace-pair.sh's to say, loaded from this file's own folder. No
# shell reads a file edit, whose text holds such pairs all the time, so one is not asked: its
# tool's name stands in the payload's own quotes, which a quote inside a command never is.
case "${BASH_SOURCE[0]}" in */*) BP_DIR="${BASH_SOURCE[0]%/*}" ;; *) BP_DIR=. ;; esac
# shellcheck source=lib/brace-pair.sh
{ . "$BP_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
pair_in_call() {
  case "$payload" in *'"tool_name":"'[EMNW]*|*'"tool_name": "'[EMNW]*) return 1 ;; esac
  bp_holds_pair "$payload"
}
judged_call "$payload" || pair_in_call || exit 0

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HERE="${BASH_SOURCE[0]%/*}" ;; *) HERE=. ;; esac
HERE="$(cd "${HERE:-/}" && pwd)"

JUDGES="one that puts the changelog/announce label on a pull request, or writes the record of the announcement wording Dan approved, or runs the library that writes it, or runs the milestone helper, before which Dan's answer about announcing the feature is read into that record"

# The shared reader cleans the payload before python3 parses it (claude-config#1944). Past the test
# above this may be a call it judges, so a library that will not load is refused, naming the file
# (#1900).
# shellcheck source=lib/push-scope.sh
. "$HERE/lib/push-scope.sh" 2>/dev/null || {
  echo "ANNOUNCE LABEL: announce-label-ask.sh could not load $HERE/lib/push-scope.sh, which cleans this hook's input before it is read, so whether this call is $JUDGES could not be checked. Reinstall the hooks with claude-sync pull." >&2
  exit 2
}
payload="$(ps_clean_payload "$payload")"
# A payload nothing can read as a call is judged by its words (#1922, #2057): refused when it names
# the label, the record or the library, naming the payload, and passed otherwise. It looks for the
# four spellings judged_call above knows those three by, and not for the milestone helper's name,
# which is read for and never refused over (claude-config#3669): a call running the helper whose
# payload cannot be read goes ahead, and the helper refuses in its own words when the record holds
# no answer of Dan's. They are matched in any letter case: GitHub reads a label's name so, and a Mac's
# disk reads the record's folder so. The words are looked for in a lower case copy of the payload,
# so the refusal names what it found as a person writes it and never as a pattern.
ps_parse_payload "$payload" raw >/dev/null \
  || ps_unparsed_refuse "$(printf '%s' "$payload" | LC_ALL=C tr '[:upper:]' '[:lower:]')" announce-label-ask.sh - "$JUDGES" '*changelog/announce*' '*changelog\\/announce*' '*announce-approvals*' '*announce-approval.py*'

if ! command -v python3 >/dev/null 2>&1; then
  echo "ANNOUNCE LABEL: python3 is not on PATH, so announce-label-ask.sh could not tell whether this call is $JUDGES. A gate that did not run is not one that found nothing. Install python3 and run the command again." >&2
  exit 2
fi

err="$(mktemp)"
trap 'rm -f "$err"' EXIT
out="$(printf '%s' "$payload" | GATE_DIR="$HERE" python3 -B "$HERE/announce_label_gate.py" 2>"$err")"
rc=$?

if [ "$rc" -ne 0 ]; then
  echo "ANNOUNCE LABEL: announce-label-ask.sh failed (rc=$rc), so whether this call is $JUDGES could not be checked. A gate that did not run is not one that found nothing. $(tr '\n' ' ' <"$err" 2>/dev/null | cut -c1-600)" >&2
  exit 2
fi

printf '%s' "$out"
exit 0
