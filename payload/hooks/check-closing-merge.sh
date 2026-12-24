#!/usr/bin/env bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
#
# Refuse a pull request merge whose body closes an issue it says stays open (claude-config#1550),
# puts a closing word before an open pull request or mid sentence before an issue, or names a number
# that could not be looked up (claude-config#2464).
#
# GitHub honours a closing keyword before an issue reference wherever it sits in a pull request
# body, in a sentence saying the opposite included (L1018): "This does not close #4358" closed
# Overture #4358 on merge with three of its four slices unbuilt, and "The next PR ... closes #953"
# closed claude-config#953 a pull request early. check-closing-keyword.sh refuses that sentence as it
# is written, but only where it can see it: a body passed with --body-file, written through the API
# or the web, or edited later never passes through it. This reads the body GitHub actually holds, at
# the one moment the keyword takes effect.
#
# WHAT IS REFUSED. An issue GitHub lists in the pull request's closingIssuesReferences (the issues
# the merge will close, an issue linked by hand in the sidebar included) where the body puts the
# closing keyword in a negated, conditional, "which" or partial sentence, or also calls the change
# "Part of #N", or says #N stays open. The rule is lib/closing-keyword.py's, the one reading
# check-closing-keyword.sh asks too, so a sentence is judged the same written and merged (L263,
# L370). An issue GitHub does not list closes nothing and is not judged. Since claude-config#2464
# also any closing word before an open PULL REQUEST, which GitHub closes on merge but never lists
# (merging #2456 closed the open #2451 that way), and a listed issue whose closing word sits in the
# middle of a sentence rather than starting a line or sentence: every pair is looked up with gh, and
# a lookup that fails refuses, with its reason.
#
# MEASURED before shipping (L172, L147), over every merged pull request on 2026-10-24: 3 of 633 in
# claude-config and 12 of 1,925 in Overture would have been refused. Of the 15, 9 merges closed an
# issue their body meant to leave open, 4 relinked an issue already closed ("Follows #4036, which
# closed #3769"), and 2 refused a close the body did intend (Overture #2836, a heading ending "not
# fixed" above a paragraph starting "#2784"; Overture #4451, a squashed part's own "Part of #4356"
# kept in the body of the pull request that finished it). Each of those two clears by editing the
# body.
#
# EVERY REPOSITORY, every route to a merge (lib/merge-target.sh), one pull request per command
# (claude-config#1062). Where the body or its closing list cannot be read the merge is refused:
# cannot tell is never "nothing wrong" (L490). Its GitHub read has a budget inside the hook's
# timeout and is asked again while GitHub fails transiently, as the other merge gates do (#1061,
# #1081), and merge-when-ready.sh asks this gate before it merges as it asks every merge gate.
#
# Deliberate override: SKIP_CLOSING_CHECK=1 <the same command>, the one word check-closing-keyword.sh
# takes for the same rule, for a body that has to quote the broken phrasing (visible in the command).
#
# Seams, for the tests: CLOSING_READ_TRIES (3 in all), CLOSING_READ_RETRY_SECONDS (2),
# CLOSING_READ_BUDGET_SECONDS (15, against a hook timeout of 30; MT_GATE_READ_BUDGET_SECONDS, which
# merge-when-ready.sh sets, when it is unset), CLOSING_SLEEP (sleep), all chosen, not measured;
# CLOSING_KEYWORD_LIB (the detector file).

set -uo pipefail

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload=$(cat)

# Before every Bash command, so the commonest case leaves here before anything is loaded: a payload
# in which the first filter finds no route to a merge (lib/merge-first-words.sh says which
# payloads it sends on).
# shellcheck source=lib/merge-first-words.sh
{ . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || {
  # Without the filter nothing says which commands the reader is worth loading for. A payload
  # naming a merge is refused, naming the file; every other payload goes on to the reader, and
  # leaves here only where the filter itself would have had it leave, with python3 or jq missing.
  case "$payload" in
    *SKIP_CLOSING_CHECK=1*) ;;
    *merge*|*Merge*|*enqueuePullRequest*)
      echo "Cannot tell whether this merge closes an issue its body says stays open: check-closing-merge.sh could not load $HOOK_DIR/lib/merge-first-words.sh, or lib/script-run-words.sh beneath it, which says whether a command could merge a pull request at all, so this gate is not whole and whether the merge's body closes an issue it says stays open was not checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: SKIP_CLOSING_CHECK=1 <the same command>." >&2
      exit 2 ;;
  esac
  mfw_may_merge() { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }
}
mfw_may_merge "$payload" || exit 0

# shellcheck source=lib/merge-target.sh
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; } || {
  # A library this gate cannot load is not a merge with nothing to check (claude-config#1900,
  # L10). The first filter sent this payload on, so it may be a merge by any route (a merge's
  # words, a push, graphql, a script file it may run), and it is refused, naming the file.
  case "$payload" in *SKIP_CLOSING_CHECK=1*) exit 0 ;; esac
  echo "Cannot tell whether this merge closes an issue its body says stays open: check-closing-merge.sh could not load $HOOK_DIR/lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether this command merges a pull request and which one, so whether its body closes an issue it says stays open could not be checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: SKIP_CLOSING_CHECK=1 <the same command>." >&2
  exit 2
}

DETECTOR="${CLOSING_KEYWORD_LIB:-$HOOK_DIR/lib/closing-keyword.py}"
OVERRIDE="Deliberate override, for a body that has to quote the phrasing: SKIP_CLOSING_CHECK=1 <the same command>."

# On stderr with exit 2 rather than through deny(), which builds its JSON with jq, one of the tools
# that can be missing.
refuse_no_reader() {  # $1 = the absence clause, $2 = what it costs, $3 = what to install
  echo "Cannot tell whether this merge closes an issue its body says stays open: $(ps_reader_absent_why "$1" "$2" "$3") $OVERRIDE" >&2
  exit 2
}

if ps_reader_missing jq python3; then
  case "$payload" in
    *SKIP_CLOSING_CHECK=1*) exit 0 ;;
    *)
      refuse_no_reader "neither jq nor python3 is on PATH" \
        "check-closing-merge.sh reads this command out of the hook payload, which is JSON, with one of them, so with neither installed it cannot tell whether this command merges a pull request at all, let alone which one." \
        "jq or python3" ;;
  esac
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing, and this gate let the merge
# through (claude-config#1944). A payload still unreadable is judged by its words (#1922).
payload="$(ps_clean_payload "$payload")"
parsed=$(ps_parse_payload "$payload" raw) \
  || mt_unparsed_refuse "$payload" check-closing-merge.sh SKIP_CLOSING_CHECK "a merge of a pull request" '*merge*' '*Merge*' '*enqueuePullRequest*'
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"

mt_runs_merge "$command" "$cwd" "$payload" || exit 0

# Matched with the shell's own regex, never a producer piped into a quiet grep, which short circuits
# under pipefail (test-pipefail-shortcircuit.sh, L183).
skip_re='(^|[[:space:];&|])SKIP_CLOSING_CHECK=1([[:space:]]|$)'
[[ "$command" =~ $skip_re ]] && exit 0

deny() {
  jq -nc --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

ps_reader_missing jq && refuse_no_reader "jq is not on PATH" \
  "check-closing-merge.sh reads GitHub's answer about this pull request with it, so with jq absent nothing here can tell which issues the merge will close." \
  "jq"

command -v gh >/dev/null 2>&1 || deny "Cannot tell whether this merge closes an issue its body says stays open: gh is not on PATH, so GitHub cannot be asked which issues it will close. $OVERRIDE"

# One pull request per command: the body read below is one pull request's.
if span_why="$(mt_merge_span_why "$command" "$cwd")"; then
  deny "Cannot judge which issues this merge closes: $span_why $OVERRIDE"
fi

# A merge through the GitHub API whose pull request cannot be named (#1181).
if mt_api_merge_untold "$command"; then
  deny "Cannot judge which issues this merge closes: $MT_API_WHY $OVERRIDE"
fi

if mt_is_pr_merge "$command" && mt_reader_missing; then
  deny "Cannot tell whether this merge closes an issue its body says stays open: $(mt_reader_absent_why) $OVERRIDE"
fi

repo_flag="$(mt_repo_flag "$command")"
cd "$(mt_repo_dir "$command" "$cwd")" 2>/dev/null || true
local_slug=$(mt_remote_slug)
slug="${repo_flag:-$local_slug}"
pr=$(mt_pr_number "$command")

# The read is asked again while GitHub fails transiently, inside a budget measured from the start of
# this hook in the shell's own SECONDS, through mt_retry_read, the one retry loop the merge gates use.
# A refused sign in, or a network to GitHub that failed on every try, refuses in its own words
# (mt_unanswered_said), never as GitHub being unreadable (claude-config#1615, #1728, L11).
ck_num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
READ_TRIES="$(ck_num "${CLOSING_READ_TRIES:-}" 3)"
READ_WAIT="$(ck_num "${CLOSING_READ_RETRY_SECONDS:-}" 2)"
READ_DEADLINE="$(mt_gate_read_budget "${CLOSING_READ_BUDGET_SECONDS:-}" 15)"
READ_SLEEP="${CLOSING_SLEEP:-sleep}"
BUDGET_SPENT="this hook's read budget of $READ_DEADLINE seconds was spent before it could be read"

read_view(){
  if [ "$SECONDS" -gt "$READ_DEADLINE" ]; then
    envelope=$(jq -nc --arg e "$BUDGET_SPENT" '{found: false, wrongRepo: "", notFound: false, error: $e}')
    return 1
  fi
  envelope=$(mt_pr_view "$pr" "number,url,body,closingIssuesReferences" "$slug" "$repo_flag")
  mt_view_class "$envelope"
}
mt_retry_read "$READ_TRIES" "$READ_WAIT" "$READ_SLEEP" "$READ_DEADLINE" "" read_view; view_rc=$?

if [ "$(printf '%s' "$envelope" | jq -r '.found // false' 2>/dev/null)" != "true" ]; then
  searched="$(mt_searched_repo "$repo_flag" "$local_slug" "$PWD")"
  searched_why="$(mt_searched_why "$repo_flag" "$local_slug" "$PWD")"
  pr_label="$(mt_pr_label "$pr")"
  wrong=$(printf '%s' "$envelope" | jq -r '.wrongRepo // ""' 2>/dev/null)
  [ -n "$wrong" ] && deny "Refusing to merge: the only answer gh gave was about $wrong, not about $slug, and judging one pull request's body while merging another judges neither. $OVERRIDE"
  # NOT FOUND is not "GitHub could not be read" (L11): the remedy is naming the right repository.
  if [ "$(printf '%s' "$envelope" | jq -r '.notFound // false' 2>/dev/null)" = "true" ]; then
    deny "Refusing to merge: no $pr_label was found in $searched under any logged-in account, so there is no body here to judge. It was looked for there because $searched_why. If it lives in another repository, name that repository with --repo owner/name on the merge, or cd into its checkout before the merge."
  fi
  gh_error=$(printf '%s' "$envelope" | jq -r '.error // ""' 2>/dev/null)
  if said="$(mt_unanswered_said "$view_rc" "the $pr_label in $searched" "$gh_error")"; then
    [ "$view_rc" = "$MT_CONNECT_RC" ] && said="$said. Tried within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
    deny "Cannot tell whether this merge closes an issue its body says stays open: $said. $OVERRIDE"
  fi
  budget=""
  [ "$view_rc" = 2 ] && budget=", and GitHub did not answer within this hook's read budget ($READ_TRIES tries, $READ_DEADLINE seconds)"
  deny "Cannot tell whether this merge closes an issue its body says stays open: GitHub could not be read for the $pr_label in $searched under any logged-in account (${gh_error:-gh printed nothing})$budget. $OVERRIDE"
fi

view=$(printf '%s' "$envelope" | jq -c '.view')
number=$(printf '%s' "$view" | jq -r '.number // ""')
# The repository the answer is about, from its own URL, since mt_pr_view proved it is the one asked.
api_slug=$(printf '%s' "$view" | jq -r '.url // ""' | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/[0-9]+$#\1#p')
closing_count=$(printf '%s' "$view" | jq -r 'if (.closingIssuesReferences | type) == "array" then (.closingIssuesReferences | length) else "unread" end' 2>/dev/null)
case "$closing_count" in
  ''|unread) deny "Cannot tell whether this merge closes an issue its body says stays open: GitHub's answer about the pull request carried no list of the issues it closes. $OVERRIDE" ;;
esac
# An empty list is not a merge that closes nothing: GitHub never lists a pull request there, yet
# closes one named after a closing word, and merging #2456 closed the open pull request #2451 that
# way (claude-config#2464). So the body is read whenever it holds a closing word at all. This test
# is only a sieve, deliberately too broad (any of the three stems, any case, anywhere), so it can let
# a body through to the detector that holds no pair but never stop one that does; the rule is the
# detector's alone (L370).
if [ "$closing_count" = 0 ]; then
  body_lc=$(printf '%s' "$view" | jq -r '.body // ""' | tr '[:upper:]' '[:lower:]')
  case "$body_lc" in *clos*|*fix*|*resolv*) ;; *) exit 0 ;; esac
fi
[ -n "$api_slug" ] || deny "Cannot tell whether this merge closes an issue its body says stays open: GitHub's answer about the pull request named no repository, so a bare #N in its body cannot be read as an issue. $OVERRIDE"

# The detector needs python3, asked only now that the body is known to hold a closing word, so a
# machine without it loses nothing on the merges whose body holds none (L54).
command -v python3 >/dev/null 2>&1 || deny "Cannot tell whether this merge closes an issue its body says stays open: $(ps_detector_absent_why "python3 is not on PATH" "check-closing-merge.sh reads the body through lib/closing-keyword.py, so with it absent nothing here can tell a sentence that closes an issue from one that says it stays open." "python3") $OVERRIDE"
[ -f "$DETECTOR" ] || deny "Cannot tell whether this merge closes an issue its body says stays open: $DETECTOR is missing, and it is the rule this gate applies. Restore it with claude-sync pull. $OVERRIDE"

# Its stderr is kept apart, so a warning Python prints on the way is never read as a finding.
DET_ERR=$(mktemp "${TMPDIR:-/tmp}/closing-merge-det.XXXXXX") || DET_ERR=/dev/null
# The detector looks every pair up with gh, inside what is left of the hook's 30 seconds after the
# read above, keeping 3 back, at most 10 and at least 1, all chosen and not measured
# (claude-config#2464). A lookup past it refuses, with that reason, never passes.
lookup_budget=$((27 - SECONDS)); [ "$lookup_budget" -gt 10 ] && lookup_budget=10; [ "$lookup_budget" -lt 1 ] && lookup_budget=1
findings=$(printf '%s' "$view" | CLOSING_LOOKUP_BUDGET_SECONDS="${CLOSING_LOOKUP_BUDGET_SECONDS:-$lookup_budget}" python3 "$DETECTOR" pr "$api_slug" 2>"$DET_ERR"); det_rc=$?
det_why=$(awk 'NF { last = $0 } END { print last }' "$DET_ERR" 2>/dev/null | cut -c1-300)
[ "$DET_ERR" = /dev/null ] || rm -f "$DET_ERR"
[ "$det_rc" -eq 0 ] || deny "Cannot tell whether this merge closes an issue its body says stays open: lib/closing-keyword.py gave no verdict (exit $det_rc${det_why:+: $det_why}). That is the detector failing, not the body passing. $OVERRIDE"
[ -n "$findings" ] || exit 0

deny "Refusing to merge PR #${number:-$pr}: GitHub will close every issue and pull request its body puts a closing word in front of, whatever the sentence around it says (L1018), and this body does that to:

$findings

Reword each phrase quoted above with gh pr edit ${number:-$pr} --body-file <file>, and merge again. Before a pull request, or an issue this pull request does NOT finish, write \"Part of #N\", \"Refs #N\" or \"Supersedes #N\" instead of the closing word. An issue it DOES finish goes on a line of its own starting \"Closes #N\", and any sentence saying it does not comes out. A lookup that failed clears once GitHub answers for that number. An issue linked by hand in the pull request's sidebar is closed the same way, so unlink it there if it should stay open. $OVERRIDE"
