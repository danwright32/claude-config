#!/usr/bin/env bash
#
# review-before-pr-gate.sh
# Claude Code PreToolUse(Bash) hook.
#
# Refuse `gh pr create` while a review of the branch it opens on is still running, or has findings
# nobody has read (claude-config#4358). A fix for what a review finds, pushed after the pull
# request opened, starts every check again, so every review a session runs on its own change
# finishes before the first push and the pull request opens on commits already reviewed. One rule
# for every change, with no size below which it does not apply. review-after-pr-nudge.sh meets the
# same rule from the other side: a review agent started after the pull request opened.
#
# THE OPENING CHECK IS READ FIRST (claude-config#5136), from a record this hook does not write.
# lib/pr-opening-check.sh is the command a session runs before opening: it brings the branch up to
# date with its base and runs on that head what CI would. In a repository with whole repository
# checks that is those checks. In one with none it is the repository's own pull request CI,
# started on the base plus the head through the merge line (claude-config#5640), and a repository
# with neither is asked for nothing, unless its hold is switched on (claude-config#5694), where a
# pull request workflow nothing can run before the opening holds it. Either takes minutes where this hook has one. Its `verdict` verb answers for the pull request's exact head, and a head
# with no pass is refused before either review below is asked, since that head is about to change.
# A pass is for one commit, and the pull request opens on origin's copy of the branch, so the pass
# counts only while origin's copy, as last fetched, is that commit. It is also for one base: the
# verdict is asked for the base the command names with --base, and when it names none judges
# against the one gh opens on: the branch's gh-merge-base setting, else origin's default branch.
#
# TWO REVIEWS ARE READ, each from a record this hook does not write.
#   The lessons review of the head (lib/pr-review.sh). `check --gate push` is the push gate's
#     question, asked of the pull request's branch and head: exit 0 passes, exit 3 is a review not
#     finished (one that did not exist is started, in the background and not waited for, so the
#     step answers at once: claude-config#5410; where the push of that head skipped the review, the
#     refusal says so by name, REVIEW SKIPPED AT PUSH, and where the start before died, START FAILED,
#     naming the file that keeps why). The push gate always names the base the review
#     reads from; this hook names one only when the command does, with --base. Exit 1 is two
#     things, told apart by the record's status (the `outcome` verb): status ok is findings no
#     push or merge has read; any other status, one this hook has never met included, is a review
#     that did not finish as a review (too large, failed, timed out), which is neither of the two
#     cases, so the pull request is not held for it and the hook says so. Findings are read where
#     they always were, by a push presenting their key from a folder standing on the branch, so a
#     refusal here names that push.
#   The review agents the session declared for the branch (lib/review-agents.py), from the
#     session's own transcript. No field of an Agent call says which branch it reviews, and a
#     description holding "review" is as often a builder of review work, so a reviewer's brief
#     carries the line `REVIEWS BRANCH: <branch>` and the reader takes only that, read past the
#     marks a model puts around it. An agent is held for only while it has not reported: FINDINGS
#     UNREAD, for an agent, is a report queued and not yet shown to the session, and a report shown
#     and not acted on holds nothing. A reviewer that had finished and is then sent a message is
#     running again, until the report of that run is shown. The reader's header has the rules and
#     the record shapes they are read from.
#
# WHICH BRANCH. The pull request's own, never the folder's: an orchestrating session names it with
# --head, from a folder standing on another branch. --head is resolved in a checkout of the
# repository the command names (po_checkout_slug in lib/pr-opening.sh, over the merge gate's own
# lookup), and with no --head the folder's branch is the one.
#
# THE ANSWERS, each in its own words:
#   STILL RUNNING      refused: a review, or the opening check, has not finished
#   FINDINGS UNREAD    refused: a review finished and what it found has not been read
#   CHECK NOT PASSED   refused: the opening check of the head failed, naming each check that did,
#                      or never ran, or stopped without finishing, or passed and the pass no
#                      longer stands, or left a record the check did not write, or passed on a
#                      commit that is not the one origin holds for the branch, or is held on a
#                      workflow nothing can run before the opening (verdict 8), each in its
#                      own words
#   RECORD NOT READ    refused: this hook could not read what it judges by (the transcript, which
#                      must be the session's own, by its name and the id its lines carry, and
#                      need not hold the call being judged yet; a brief with a line that BEGINS with the
#                      label and names no one branch, while that agent has not reported (the
#                      words anywhere else in a line are prose and are not read); the
#                      folder the call runs in, where the payload names none; the
#                      lessons review's files; the opening check's record; which branch or
#                      repository the command names; a command opening more than one pull
#                      request). It is never called one of the three cases.
#   passed             everything else, in silence, unless a review ended without reporting or
#                      the opening check set a failure aside as the base's own (MAIN IS RED, said
#                      as the pull request opens), or named a workflow it could not run ahead
#                      (NOT RUN BEFORE OPENING) or a head the hold's list does not hold (NOT
#                      HELD), said the same way. A gh pr create that only prints (--help, -h,
#                      --dry-run) opens nothing and passes before anything is asked.
# The three cases say what to do next. RECORD NOT READ says what could not be read, and the next
# step where there is one.
#
# ITS OWN TIME (claude-config#4715). The gate ends its own run before the limit Claude Code gives
# it, and refuses as RECORD NOT READ, naming the step it was in and how long it had run: ended at
# that limit by Claude Code, nothing of the gate's is said. The numbers are where the run is split
# off, below, and the mechanism is lib/gate-budget.sh. The reader's wait for the call is cut to
# what is left of the time the gate gives its waits, and a call not in the record when that wait
# was cut is RECORD NOT READ too, never passed as a record that is behind. For the suite, read
# only under the hooks' test marker: REVIEW_BEFORE_PR_BUDGET_SECONDS, a shorter time for waits,
# and REVIEW_BEFORE_PR_STOP_WHEN, a file whose presence brings the stop.
#
# A RECORD THAT HAS STOPPED changes the words of an answer and never the answer
# (claude-config#4653). Claude Code can stop writing a session's calls to its record while the
# session goes on working, and then no report, stop or later call of that session is ever read
# here. The reader says so where the record does not hold the call and its newest line of the
# conversation is older than the shared reader's margin. That is what was read, and not why, so
# the words are that the record reads as stopped: a Mac that slept in the middle of a turn reads
# the same way once. An opening that passes then says so, to the session and to Dan, in place of
# saying the call was not written yet. One that is refused for a review agent is refused under
# the same case, and where it would have named a wait or a stop it says to read the agent's
# report, which reaches the session whatever the record holds, and to run the opening once more.
# The remedy named for a record that still reads as stopped then is a new session.
#
# There is no override. A review agent that will never report (the session was restarted under it)
# is ended with a TaskStop naming its agent id, read from TaskStop's ANSWER and never from the call
# alone: an answer that it stopped the agent, or that no task by that id is there or running in
# this session, ends the wait, and a TaskStop a hook refused, or one not yet answered, ends
# nothing. Each refusal for an agent still running names the id to stop. A stop ends the hold only
# for a run that has not reported: an agent whose report is queued and not shown, its first or a
# later run's, stays FINDINGS UNREAD whatever a TaskStop answered, and its refusal names no stop:
# that report is shown when the turn ends. A reviewer that reported, was sent another message and
# was then stopped holds nothing. The notice a stop itself leaves queued is told from a report by
# its status (killed) and holds nothing, so the stop a refusal names does pass the opening.
# TaskStop takes a task's id and never a call's, so a call the record holds no agent id for (no
# result line, or a launch in a shape the reader does not know that names none) is ended by
# nothing a session can call: it ends when its result or its report is written to the record, or
# when the notice of a stop that carries the call's id is shown. Where none of those ever will be,
# or a queued report was lost with a restart of the session, the refusal names the one way left:
# Dan opening the pull request from a new session.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat)"

# It runs before EVERY Bash command, so the commonest case leaves before anything is loaded: a
# payload that does not hold gh as a word of its own and the group word pr after it. Never the
# action: `gh pr new` is gh pr create. The letters alone decide nothing, because every payload
# names the session's record, under a home folder whose name can hold gh and then a folder named
# projects. What stands before gh in the payload is a character no word holds, or the end of a
# JSON escape (a line break before gh is written \n there). A word written across a backslash and
# line break is in the payload in two pieces, so a payload that holds that pair, by any way JSON
# spells it, is not answered here (claude-config#3739).
#
# gh is taken in any letter case: on the file system a Mac ships with, which does not tell names
# apart by case, GH and Gh run gh. And it is asked as ONE regular expression, read byte by byte,
# never as a case pattern with two stars: bash tries the second star again from every gh, so a
# payload naming gh many times with no pr after it takes time in the square of its size, seconds
# on a large payload. The expression is anchored at the start by ^.* so it is tried from one
# place: unanchored, the Linux C library tries it again from every gh and scans to the end each
# time for a pr, which is the same square (measured 2026-12-06 on Ubuntu: 37 s at 0.96 MB,
# 0.009 s anchored), while the Mac's library is linear either way.
NAMES_GH_PR='^.*([^A-Za-z0-9_]|\\[nrtbf]|\\u[0-9A-Fa-f]{4})[Gg][Hh][^A-Za-z0-9_].*pr'
names_gh_pr() {   # $1 = text as the payload spells it
  local LC_ALL=C
  [[ "$1" =~ $NAMES_GH_PR ]]
}
# A pair of braces the shells expand makes either word in a payload that holds neither (`env -u
# {X,g}h pr create`, claude-config#5178), so a payload holding one is read. Which payload holds
# one is lib/brace-pair.sh's to say.
# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
case "$payload" in
  *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*) ;;
  *) names_gh_pr "$payload" || bp_holds_pair "$payload" || exit 0 ;;
esac

# Could this call open a pull request, asked where nothing can read the command as the shell would
# (a library or both readers missing)? By the command's own text, cut from the payload in bash:
# the payload's other fields (the record's path, the folder, the call's description) name gh and
# pr on calls that open nothing, the one that repairs the install among them. A command that
# cannot be cut out is judged by the whole payload. What follows a command is taken from the same
# match, never by removing a prefix, which bash 3.2 does in the square of the text's size.
# A command holding a pair of braces could open one too: the pair can make gh and pr, and nothing
# here can write it out. could_by says which of the two the answer rests on, for the refusal.
could_by=words
could_open() {
  local rest="$payload" v found=1
  local re='"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"(.*)$'
  while [[ "$rest" =~ $re ]]; do
    found=0
    v="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[3]}"
    v="${v//'\\\n'/}"   # a word written across a backslash and line break, joined as the shell joins it
    case "$v" in *'\u000'[aA]*|*'\u005'[cC]*) return 0 ;; esac
    names_gh_pr "\"$v\"" && return 0
    # v is still spelled as the payload spells it (a quote behind a backslash, a backslash
    # twice), so it is asked as a payload: asked bare it is read as a command, where those
    # spellings cut no word.
    if bp_holds_pair "{\"tool_input\":{\"command\":\"$v\"}}"; then could_by=pair; return 0; fi
  done
  [ "$found" -eq 0 ] && return 1
  case "$payload" in *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*) return 0 ;; esac
  names_gh_pr "$payload" && return 0
  bp_holds_pair "$payload" && could_by=pair
}

# One line a refusal in a ledger beside the lessons review's (pr-opening-refusals.tsv in its state
# folder), tab separated: when (seconds), the case or cases, the repository as GitHub names it,
# the branch, the head. Only what RESOLVED is written: a repository once a checkout of it was
# found, a branch and its head once the branch was found in that checkout, and a dash before
# that, so no word of the command that named nothing goes in, and no path. Past LEDGER_BYTES the
# file is set aside as one older file (.1, replacing the one before) and a new one begun, so the
# two together stay under twice that size.
#
# The write runs in a shell of its own with every error dropped, after the refusal is printed,
# and is stopped at LEDGER_SECONDS if it has not returned (a ledger that is a pipe nobody reads
# never would): a write that fails or hangs changes neither what the gate answered nor its exit.
LEDGER_BYTES=2000000
LEDGER_SECONDS=5
led_cases=""; led_repo=""; led_branch=""; led_head=""
ledger_write() {
  set +eu
  # The state folder's one home. Without it no line is written, and the gate answers as it did.
  . "$HOOK_DIR/lib/ai-review-common.sh" || true
  [ -n "${AR_STATE_DIR:-}" ] || return 0
  local file="$AR_STATE_DIR/pr-opening-refusals.tsv" max="${REVIEW_BEFORE_PR_LEDGER_BYTES:-$LEDGER_BYTES}" repo branch
  case "$max" in ''|*[!0-9]*) max="$LEDGER_BYTES" ;; esac
  plain() { case "$1" in ''|*[!A-Za-z0-9._/@+=#-]*) printf -- '-' ;; *) printf '%s' "${1:0:200}" ;; esac; }
  repo="$(plain "$led_repo")"
  case "$repo" in */*/*|/*|.*) repo="-" ;; esac
  branch="$(plain "$led_branch")"
  case "$branch" in /*|.*) branch="-" ;; esac
  mkdir -p "$AR_STATE_DIR" || return 0
  if [ -f "$file" ] && [ "$(wc -c < "$file" | tr -d ' ')" -ge "$max" ]; then mv -f "$file" "$file.1"; fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "${led_cases:-RECORD NOT READ}" "$repo" "$branch" "$(plain "$led_head")" >> "$file"
}
# The write, bounded by a sleep this shell starts first: the writer ends that sleep when it
# returns, and this shell waits for the sleep, so it goes on at once after a write that returned
# and at the bound after one that did not, which it then stops. The writer is one process, so the
# stop reaches whatever it is blocked in. Both are this shell's own children until it has waited
# for them, so neither stop can reach another process, and this shell writes nothing between
# their start and those waits. Called with its stderr dropped, so nothing bash says of a stopped
# job reaches the refusal.
ledger_bounded() {
  local limit="${REVIEW_BEFORE_PR_LEDGER_SECONDS:-$LEDGER_SECONDS}" nap writer
  case "$limit" in ''|*[!0-9]*) limit="$LEDGER_SECONDS" ;; esac
  sleep "$limit" >/dev/null 2>&1 </dev/null &
  nap=$!
  ( ledger_write; kill "$nap" ) >/dev/null 2>&1 </dev/null &
  writer=$!
  wait "$nap"
  kill -9 "$writer"
  wait "$writer"
  return 0
}

# A refusal made inside the run the gate times is marked as made before its ledger line is
# written (lib/gate-budget.sh), so a stop that comes during that write passes the refusal on and
# adds neither a second refusal nor a second line.
refuse() { printf '%s\n' "$1" >&2; declare -F gb_refused >/dev/null && gb_refused; ledger_bounded 2>/dev/null; exit 2; }
WHY="A fix pushed after a pull request opens starts every check again, so every review of a branch finishes before its pull request opens (claude-config#4358)."
not_read() { led_cases="RECORD NOT READ"; refuse "Refusing to open the pull request: RECORD NOT READ: $1 Whether a review of this branch is still running or has unread findings is therefore not known, and a pull request is not opened unjudged. $WHY"; }

# The libraries it reads through (merge-target.sh sources push-scope.sh). Missing, it cannot tell
# an opening from anything else, so it refuses only what could be one, by its command's own text.
# Where it cannot tell what the command is, the refusal is of the command, which may open nothing
# (gh pr view is refused here too), never of an opening.
not_told() {
  local holds="names gh and then pr"
  [ "$could_by" = pair ] && holds="holds a pair of braces or a word cut by a quote or a backslash that can make gh and pr"
  led_cases="RECORD NOT READ"; refuse "Refusing this command, which $holds: RECORD NOT READ: $1 It may open a pull request, and one is not opened unjudged. $WHY"; }
# Every function of theirs it calls is checked, since a library of another version can load
# without one, and an unknown command answers as if the command opened nothing.
if ! . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null \
  || ! declare -F ps_is_gh_pr_create mt_review_checkout mt_command_segments ps_clean_payload ps_both_readings >/dev/null \
  || ! declare -F ps_parse_payload ps_payload_text ps_unparsed_refuse ps_repo_dirs ps_reader_missing ps_reader_absent_why >/dev/null; then
  could_open || exit 0
  not_told "lib/merge-target.sh or lib/push-scope.sh is missing beside review-before-pr-gate.sh, or is not the version this gate reads with, so it cannot tell whether this command opens a pull request. Reinstall the hooks with claude-sync pull, which this gate does not refuse, then run this command again."
fi
if ! . "$HOOK_DIR/lib/pr-opening.sh" 2>/dev/null \
  || ! declare -F po_opening_words po_gh_lowered po_checkout_slug po_missing po__switch_written >/dev/null; then
  could_open || exit 0
  not_told "lib/pr-opening.sh is missing beside review-before-pr-gate.sh, or is not the version this gate reads with, so it cannot tell whether this command opens a pull request, or on which branch. Reinstall the hooks with claude-sync pull, which this gate does not refuse, then run this command again."
fi
needs_gap="$(po_missing)"
if [ -n "$needs_gap" ]; then
  could_open || exit 0
  not_told "lib/pr-opening.sh reads through $needs_gap, which lib/merge-target.sh and lib/push-scope.sh beside review-before-pr-gate.sh do not provide, so they are not the version it reads with, and it cannot tell whether this command opens a pull request. Reinstall the hooks with claude-sync pull, which this gate does not refuse, then run this command again."
fi
# The shared reading tells an opening from any other gh pr command with lib/shell-words.py.
# Without that file it takes every command naming gh and then pr for an opening, so gh pr view
# would be judged, and refused, as an opening of the folder's branch.
if [ ! -f "$HOOK_DIR/lib/shell-words.py" ]; then
  could_open || exit 0
  not_told "lib/shell-words.py is missing beside review-before-pr-gate.sh, and the shared reading tells an opening of a pull request from any other gh pr command with it, so it cannot tell whether this command opens one. Reinstall the hooks with claude-sync pull, which this gate does not refuse, then run this command again."
fi
if ps_reader_missing jq python3; then
  could_open || exit 0
  not_told "$(ps_reader_absent_why "neither jq nor python3 is on PATH" "review-before-pr-gate.sh reads the command with one of them, so it cannot tell an opening of a pull request from anything else." "jq or python3")"
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 60
if ! parsed="$(ps_parse_payload "$payload" segmented)"; then
  # Nothing read the call, so its words decide, gh standing as a word of its own as at the first
  # filter: the letters alone are in every payload.
  names_gh_pr "$(ps_payload_text "$payload")" || exit 0
  led_cases="RECORD NOT READ"; ledger_bounded 2>/dev/null
  # The shared refusal prints the pattern that matched with its stars taken off, as the word the
  # payload names, so each pattern is gh alone in one spelling: pr after it was found just above.
  # It exits, so it runs in a shell of its own and the next step is added to what it said.
  ( ps_unparsed_refuse "$payload" review-before-pr-gate.sh - "an opening of a pull request" '*gh*' '*GH*' '*Gh*' '*gH*' ); unparsed_rc=$?
  [ "$unparsed_rc" -eq 2 ] || exit "$unparsed_rc"
  printf '%s\n' "What to do next: run the command again as it is. If this refusal comes back, report it to Dan with these words: the gate could not read the call it was handed, so it cannot say whether a review of the branch is still running, and the pull request stays unopened until it can." >&2
  exit 2
fi
# The command and the folder, either side of the first separator, from one match: taking them by
# removing a suffix and a prefix is done by bash 3.2 in the square of the text's size, seconds on a
# large command, where one match is not. A reading with no separator
# gives the whole text for both, as removing nothing did.
PARSED_SEP=$'\x1f'
PARSED_PARTS="^([^${PARSED_SEP}]*)${PARSED_SEP}(.*)\$"
cut_parsed() {   # sets command and cwd from parsed
  local LC_ALL=C
  if [[ "$parsed" =~ $PARSED_PARTS ]]; then
    command="${BASH_REMATCH[1]}"; cwd="${BASH_REMATCH[2]}"
  else
    command="$parsed"; cwd="$parsed"
  fi
}
cut_parsed
# The shared reading knows gh by that spelling alone, so a gh written in another letter case is
# written gh before it is asked: the shell would run the same program (see names_gh_pr).
case "$command" in
  *G[Hh]*|*gH*)
    command="$(po_gh_lowered "$command")" \
      || not_read "this command names gh in another letter case and it could not be written out as gh (sed failed), so whether it opens a pull request could not be read. Write gh in lower case, then run the command again." ;;
esac
ps_is_gh_pr_create "$command" || exit 0

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# THE GATE'S OWN TIME (claude-config#4715). Claude Code ends this hook at the limit its
# registration gives it and then refuses the call with nothing of the gate's said, so the gate
# ends its own run first and says what it was reading (lib/gate-budget.sh). Everything from here
# on, which is every step that reads a review, is the function judge_opening, run in a shell of
# its own against a stop this shell keeps. Time that runs out is a refusal like any other record
# the gate could not read, never a pass.
#
# The numbers, in seconds from this shell's start. The limit is the registration's, and the suite
# holds the two equal. The stop leaves 15 of it: a refusal's ledger line may take LEDGER_SECONDS
# after the refusal is printed, and the rest is for what runs before this shell's clock (Claude
# Code's starts first) and for the stop itself. The waits end 5 before the stop, so a step whose
# wait was cut has time to refuse in its own words and write its ledger line.
GB_NAME=review-before-pr-gate.sh
GB_LIMIT=60
GB_STOP=45
GB_BUDGET=40
if ! . "$HOOK_DIR/lib/gate-budget.sh" 2>/dev/null \
  || ! declare -F gb_supervise gb_test_settings gb_left gb_phase gb_run_printed gb_refused >/dev/null; then
  not_read "lib/gate-budget.sh is missing beside review-before-pr-gate.sh, or is not the version this gate reads with, so the gate could not keep its own time inside the ${GB_LIMIT}s Claude Code gives it, and the reviews of the branch were not asked. Reinstall the hooks with claude-sync pull, which this gate does not refuse, then run this gh pr create again."
fi
gb_test_settings REVIEW_BEFORE_PR
# What the run has resolved for the ledger, kept where the shell that stops it can read it: the
# run's own variables end with its shell.
led_known() {
  [ -n "$GB_DIR" ] && printf '%s\n%s\n%s\n' "$led_repo" "$led_branch" "$led_head" > "$GB_DIR/led" 2>/dev/null
  return 0
}
out_of_time() {
  if [ -f "$GB_DIR/led" ]; then { read -r led_repo; read -r led_branch; read -r led_head; } < "$GB_DIR/led"; fi
  # A run stopped while it was writing an answer of its own is not left unheard.
  gb_run_printed
  not_read "$GB_SAID Nothing here is a finding about the branch: the step named did not finish in time, because this Mac is busy or because the step hung. What to do next: run this gh pr create again as it is. If this refusal comes back, report it to Dan with these words: the gate ran out of time while it was $GB_PHASE, so it cannot say whether a review of the branch is still running, and the pull request stays unopened until it can."
}

# The rest of the gate, to the end of the file. Its lines stand at the margin, as a gate's do.
judge_opening() {
gb_phase "reading which pull request this command opens"
# The opening's own words: the repository, the branch and the base it names. One opening a
# command, so each is judged against its own branch's reviews. A gh pr create that only prints
# (--help, -h, --dry-run) opens nothing and is not counted, so a command made of those alone
# leaves here, before any review is asked or started.
po_opening_words "$command" \
  || not_read "lib/pr-opening.sh could not read the words of this gh pr create, so how many pull requests it opens, and on which branch, is not known. Reinstall the hooks with claude-sync pull, then run this gh pr create again."
creates="$PO_CREATES"; repo_flag="$PO_REPO"; head_flag="$PO_HEAD"; base_flag="$PO_BASE"
[ "$creates" -ge 1 ] || exit 0
[ "$creates" -le 1 ] \
  || not_read "this command opens $creates pull requests, and each is judged against its own branch's reviews. Open one pull request per command."
# Claude Code sends the folder a call runs in. With none, every lookup below would fall back to
# the folder this hook's own process stands in, and judge that folder's branch.
[ -n "$cwd" ] \
  || not_read "the hook payload names no folder for this call (its cwd is empty or missing), so the folder this pull request opens from, and with it the branch, could not be read. What to do next: run the command again as it is. If this refusal comes back, report it to Dan with these words: the gate was handed a call with no folder, so it cannot say which branch the pull request opens on, and the pull request stays unopened until it can."

command -v git >/dev/null 2>&1 \
  || not_read "git is not on PATH, so the branch this pull request opens on could not be read. Put git on PATH, then run this gh pr create again."
gb_phase "finding the folder and the branch this pull request opens on"

# The folder the command runs in, then a checkout of the repository it names.
dirs_out="$(ps_repo_dirs "$command" "$cwd" ps_is_gh_pr_create 2>&1)"; dirs_rc=$?
case "$dirs_rc" in
  0) run_dir="${dirs_out%%$'\n'*}" ;;
  1) run_dir="$cwd" ;;
  *) not_read "the folder this command opens the pull request from could not be told (${dirs_out%$'\n'}). Run this gh pr create by itself, from the branch's own checkout." ;;
esac
po_checkout_slug "$run_dir" "$repo_flag"
case $? in
  0) ;;
  1) not_read "no checkout of $repo_flag is known on this Mac, so the branch this pull request opens on could not be read. Run gh pr create from a checkout of $repo_flag." ;;
  *) not_read "$MT_REVIEW_DIR is not inside a git repository, so the branch this pull request opens on could not be read. Run gh pr create from the branch's own checkout, or name its repository with --repo." ;;
esac
top="$PO_TOP"
# The repository as GitHub names it, for the ledger.
led_repo="$PO_SLUG"
led_known

if [ -n "$head_flag" ]; then
  branch="$head_flag"
  # A word the shell expands is read here as written, so no fetch of it could help.
  case "$branch" in
    *'$'*|*'`'*) not_read "the command names its branch with a word the shell expands before gh sees it, and this gate reads the command as written, so the branch this pull request opens on could not be read. Write the branch's name out after --head, then run this gh pr create again." ;;
  esac
  head="$(git -C "$top" rev-parse --verify -q "refs/heads/$branch^{commit}" 2>/dev/null)" \
    || head="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$branch^{commit}" 2>/dev/null)" \
    || not_read "the branch $branch is not in the checkout at $top, as a local branch or as origin's, so the commit this pull request opens on could not be read. Fetch it there (git -C $top fetch origin $branch), then run this gh pr create again."
else
  branch="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)" \
    || not_read "the checkout at $top is on no branch and the command names none with --head, so the branch this pull request opens on could not be read. Name the branch with --head, or run this gh pr create from a folder standing on it."
  head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" \
    || not_read "the checkout at $top has no commit, so there is nothing a review could have read."
fi
led_branch="$branch"; led_head="$head"
led_known
short="${head:0:7}"
label="$(basename "$top")"

held=""        # one line a held review, each beginning with its case
detail=""      # what the lessons review found, when that is the case
next=""        # what to do, one sentence a kind of hold
said=""        # reviews that ended without reporting: said, never held
behind=""      # the record did not hold this call when it was read: said to the session, never held
stalled=""     # the record reads as stopped: said, and changes no answer
STALLED_NEXT="For a review agent named above: its report still reaches this session as a task notification, whatever the record holds, so read one that arrives and fix what it finds with new commits. Then run this gh pr create once more. If this refusal comes back saying the record still reads as stopped, nothing this session does is being read from it: report that to Dan, who can open the pull request from a new session, whose record is written from its start."
hold() { held+="${held:+$'\n'}$1"; }
todo() { case "$next" in *"$1"*) ;; *) next+="${next:+ }$1" ;; esac; }

# Where a push of the branch is one the push gate holds, and so reads findings at: a folder
# standing on the branch. The push gate judges a push by its folder's own head, so the same push
# from a folder on another branch reads nothing.
push_from() {
  local line dir="" found=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) dir="${line#worktree }" ;;
      "branch refs/heads/$branch") found="$dir" ;;
    esac
  done <<WORKTREES
$(git -C "$top" worktree list --porcelain 2>/dev/null)
WORKTREES
  if [ -n "$found" ]; then
    printf 'from the folder standing on it, git -C %s push origin HEAD:%s' "$found" "$branch"
  else
    printf 'from a folder standing on it (no folder on this Mac stands on %s now, and the push gate reads findings only for a push made from one, so check the branch out in a worktree first)' "$branch"
  fi
}

DUT_FILE=".claude/drafts-until-turn.json"
DUT_WHY="A pull request opened ready where a repository's drafts switch is on is tested on every push before its turn to merge, and the run it gets at its turn is its second or third. Opened as a draft it is tested once, by the run that starts when lib/merge-when-ready.sh marks it ready (claude-config#5018, #5605)."
DUT_TELL="tell Dan the SWITCH NOT READ line above: the merge helper and the old pull request sorter both stop on a draft there until the switch reads on or off"
dut_refuse() {
  local case_name="$1" in_short="$2" case_sentence="$3" next_step="$4"
  led_cases="$case_name"
  refuse "Refusing to open the pull request for $branch: $in_short
$case_name: $case_sentence
What to do next: $next_step
$DUT_WHY"
}
dut_not_read() {
  local what_was_not_read="$1" next_step="$2"
  dut_refuse "SWITCH NOT READ" "whether its repository opens its pull requests as drafts could not be read." \
    "$what_was_not_read $dut_opens Where that switch is on no pull request is opened ready." "$next_step"
}
if [ "${PO_DRAFT:-0}" != 1 ] || [ -n "${PO_DRAFT_UNREAD:-}" ]; then
  slug="$PO_SLUG"
  dut_as_draft="with --draft added"
  dut_opens="This gh pr create opens no draft as gh reads its words, so it would open the pull request ready for review."
  dut_word_why=""
  if [ -n "${PO_DRAFT_UNREAD:-}" ]; then
    dut_as_draft="with --draft and every other flag written out as words of their own"
    dut_word_why="the word ${PO_DRAFT_UNREAD:0:80} is expanded by the shell before gh sees it, and it stands where gh reads a flag, so it can take --draft as its value or switch it off again"
    dut_opens="Whether this gh pr create opens a draft cannot be read as gh will get it: $dut_word_why."
  fi
  [ "${PO_WEB:-0}" != 1 ] \
    || dut_as_draft="without --web and $dut_as_draft (gh refuses --draft together with --web), then show its page with gh pr view --web"
  if [ -z "$slug" ] && [ -n "$repo_flag" ]; then
    dut_not_read "the repository this pull request opens in could not be read as <owner>/<name> from the command's --repo (${repo_flag:0:120}), so its drafts switch ($DUT_FILE on its default branch) could not be asked for." "Write --repo as <owner>/<name> and run this gh pr create again, or run it again $dut_as_draft."
  fi
  [ -n "$slug" ] \
    || dut_not_read "the repository this pull request opens in could not be read as <owner>/<name> from origin's address in $top, so its drafts switch ($DUT_FILE on its default branch) could not be asked for." "Name the repository in the command with --repo <owner>/<name> and run this gh pr create again, or run it again $dut_as_draft."
  [ -f "$HOOK_DIR/lib/drafts_until_turn.py" ] \
    || dut_not_read "$HOOK_DIR/lib/drafts_until_turn.py is missing, and it is the one reader of $slug's drafts switch ($DUT_FILE on its default branch)." "Reinstall the hooks with claude-sync pull, then run this gh pr create again."
  command -v python3 >/dev/null 2>&1 \
    || dut_not_read "python3 is not on PATH, and lib/drafts_until_turn.py reads $slug's drafts switch ($DUT_FILE on its default branch) with it." "Install python3, then run this gh pr create again."
  gb_phase "reading whether $slug opens its pull requests as drafts ($DUT_FILE on its default branch, lib/drafts_until_turn.py)"
  gb_left
  dut_said="$(DRAFTS_UNTIL_TURN_GH="" python3 "$HOOK_DIR/lib/drafts_until_turn.py" read --repo "$slug" --any-account --within "$GB_LEFT" 2>&1 </dev/null)"; dut_rc=$?
  case "$dut_rc:$dut_said" in
    0:on)
      [ -z "$PO_DRAFT_UNREAD" ] \
        || dut_refuse "OPENS READY" "whether it opens as a draft cannot be read, and $slug opens its pull requests as drafts." \
          "whether this gh pr create opens a draft cannot be read as gh will get it: $dut_word_why. $slug's drafts switch ($DUT_FILE on its default branch) is on." \
          "Write --draft and every other flag of this gh pr create out as words of their own, then run it again. A word the shell expands is read where it is a flag's own value, as the title is in --title \"\$TITLE\". lib/merge-when-ready.sh marks the pull request ready for review at its turn to merge."
      dut_refuse "OPENS READY" "it would open ready for review, and $slug opens its pull requests as drafts." \
        "this gh pr create opens no draft as gh reads its words (it has no --draft, or one that is switched off again or taken as another flag's value), and $slug's drafts switch ($DUT_FILE on its default branch) is on." \
        "Run this gh pr create again $dut_as_draft. lib/merge-when-ready.sh marks the pull request ready for review at its turn to merge, so leave it a draft until then." ;;
    0:off|"0:off "*) ;;
    "2:broken "*)
      dut_not_read "$slug's drafts switch ($DUT_FILE on its default branch) says neither on nor off: ${dut_said#broken }." "Run this gh pr create again $dut_as_draft, and $DUT_TELL." ;;
    "2:unread "*)
      dut_not_read "whether $slug opens its pull requests as drafts ($DUT_FILE on its default branch) could not be read: ${dut_said#unread }." "Run this gh pr create again as it is. If this refusal comes back, run it $dut_as_draft, and $DUT_TELL." ;;
    *)
      dut_not_read "lib/drafts_until_turn.py answered about $slug's drafts switch ($DUT_FILE on its default branch) with exit $dut_rc and the words '${dut_said:0:300}', which is none of its answers." "Reinstall the hooks with claude-sync pull, so the gate and its reader are of one version, then run this gh pr create again." ;;
  esac
fi

# --- the opening check of the head (claude-config#5136) ---
# Asked before any review. A head the check has not passed is about to change, by the base merged
# in or by the commit that fixes what failed, so a review started on it here would read a commit
# the pull request never opens on.
[ -f "$HOOK_DIR/lib/pr-opening-check.sh" ] \
  || not_read "$HOOK_DIR/lib/pr-opening-check.sh is missing, so whether $branch at $short passed its opening check could not be read. Reinstall the hooks with claude-sync pull."
# The check reads the branch its folder stands on, so the command said is one to run as it is
# only where a folder on this Mac stands on the branch.
oc_folder() {
  local line dir="" found=""
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) dir="${line#worktree }" ;;
      "branch refs/heads/$branch") found="$dir" ;;
    esac
  done <<WORKTREES
$(git -C "$top" worktree list --porcelain 2>/dev/null)
WORKTREES
  printf '%s' "$found"
}
oc_dir="$(oc_folder)"
oc_none=""
[ -n "$oc_dir" ] || oc_none=" (no folder on this Mac stands on $branch now, so check the branch out in a worktree first and name that folder)"
# A pass is for the base the check was run against, so the base this command names is the one the
# verdict is asked for. With none named the verdict takes the base gh opens on, which is read from
# the settings of the branch this pull request opens from, so the verdict is told that branch.
oc_how="bash ~/.claude/hooks/lib/pr-opening-check.sh --dir ${oc_dir:-<a folder standing on $branch>}${base_flag:+ --base $base_flag}$oc_none"
oc_args=(verdict --dir "$top" --sha "$head" --branch "$branch")
[ -z "$oc_dir" ] || oc_args+=(--from "$oc_dir")
[ -z "$base_flag" ] || oc_args+=(--base "$base_flag")
OC_WHY="CI and the merge read the branch brought up to date with its base, and CI runs its checks on that, so the same is run before the pull request opens (the whole repository checks, or where the repository has none its own CI on the base plus this head, claude-config#5640) and what it finds is fixed before the opening, not by a push after it (claude-config#5136)."
gb_phase "reading the opening check's record of $branch at $short (lib/pr-opening-check.sh verdict)"
oc_said="$(bash "$HOOK_DIR/lib/pr-opening-check.sh" "${oc_args[@]}" 2>&1 </dev/null)"; oc_rc=$?
case "$oc_rc" in
  0)
    oc_pushed="$(git -C "$top" rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}" 2>/dev/null)"
    if [ "$oc_pushed" != "$head" ]; then
      if [ -z "$oc_pushed" ]; then
        oc_origin="origin has no branch $branch as this Mac last fetched it"
      else
        oc_origin="origin's $branch is at ${oc_pushed:0:7} as this Mac last fetched it"
      fi
      led_cases="CHECK NOT PASSED"
      refuse "Refusing to open the pull request for $branch: the commit that passed its opening check is not the one origin holds.
CHECK NOT PASSED: the opening check passed on $short, and $oc_origin. The pull request would open on origin's copy of the branch, which has no pass.
What to do next: Push $short, the commit that passed, $(push_from). Run this gh pr create again once that push has gone through.
$OC_WHY"
    fi
    # A pass that set a failure aside because the base fails the same way is said as it opens.
    oc_red="$(awk '/^(MAIN IS RED|NOT RUN BEFORE OPENING|NOT HELD): / { printf "%s%s", sep, $0; sep = " " }' <<< "$oc_said")"
    [ -z "$oc_red" ] || said+="${said:+ }$oc_red" ;;
  10)
    oc_unrun="$(awk '/^(NOT RUN BEFORE OPENING|NOT HELD): / { printf "%s%s", sep, $0; sep = " " }' <<< "$oc_said")"
    [ -z "$oc_unrun" ] || said+="${said:+ }$oc_unrun" ;;
  3)
    led_cases="STILL RUNNING"
    refuse "Refusing to open the pull request for $branch: its opening check is not done.
STILL RUNNING: $oc_said
What to do next: Wait for the opening check to print PASSED or FAILED, then run this gh pr create again.
$OC_WHY" ;;
  1)
    led_cases="CHECK NOT PASSED"
    refuse "Refusing to open the pull request for $branch: its opening check did not pass.
CHECK NOT PASSED: $oc_said
What to do next: Fix each check named above with a new commit, then run the opening check again, in the background: $oc_how. Run this gh pr create again once it prints PASSED.
$OC_WHY" ;;
  4|5|6|7)
    led_cases="CHECK NOT PASSED"
    refuse "Refusing to open the pull request for $branch: its opening check has not passed.
CHECK NOT PASSED: $oc_said
What to do next: Run the command named above, in the background${oc_dir:+, as it is}${oc_none}. It brings the branch up to date with its base, so the head it passes may be a new one. Run this gh pr create again once it prints PASSED.
$OC_WHY" ;;
  8)
    led_cases="CHECK NOT PASSED"
    refuse "Refusing to open the pull request for $branch: a pull request workflow of it cannot be run before the opening, and this repository holds an opening on that.
CHECK NOT PASSED: $oc_said
What to do next: Add the trigger each line above names to its workflow file with a new commit and push it, then run the opening check, in the background: $oc_how. Run this gh pr create again once it prints PASSED.
$OC_WHY" ;;
  *) not_read "the opening check's record of $label $branch at $short could not be read (lib/pr-opening-check.sh verdict exited $oc_rc): ${oc_said:0:600}" ;;
esac

# --- the lessons review of the head ---
[ -f "$HOOK_DIR/lib/pr-review.sh" ] \
  || not_read "$HOOK_DIR/lib/pr-review.sh is missing, so the lessons review of $branch could not be asked. Reinstall the hooks with claude-sync pull."
args=(--dir "$top" --sha "$head")
# A review the check finds missing is started in a process of its own and not waited for here
# (--within 0), so this step answers at once whatever the branch (claude-config#5410): a start
# done inside this gate would be stopped with it at the gate's limit on every try for a branch whose
# start takes longer. A start that would have answered at once (too large, carried) is read on the
# next try.
check_args=(check --gate push "${args[@]}" --branch "$branch" --within 0)
[ -n "$base_flag" ] && check_args+=(--base-ref "origin/$base_flag")
# Whether the push of this head skipped the review, read before the check starts one, for the words
# of the refusal only: the mark changes no answer (lib/pr-review.sh skipped).
gb_phase "reading whether the push of $branch at $short skipped its lessons review (lib/pr-review.sh outcome)"
facts="$(bash "$HOOK_DIR/lib/pr-review.sh" outcome "${args[@]}" 2>/dev/null </dev/null)" || facts=""
push_skipped=0; [ "${facts%%$'\t'*}" = skipped ] && push_skipped=1
gb_phase "asking the lessons review of $branch at $short (lib/pr-review.sh check)"
verdict="$(PR_REVIEW_READ="" bash "$HOOK_DIR/lib/pr-review.sh" "${check_args[@]}" 2>&1 </dev/null)"; vrc=$?
gb_phase "reading the lessons review's record of $branch at $short (lib/pr-review.sh outcome)"
facts="$(bash "$HOOK_DIR/lib/pr-review.sh" outcome "${args[@]}" 2>/dev/null </dev/null)"; frc=$?
IFS=$'\t' read -r r_state r_status r_seconds r_deadline r_startfail <<< "$facts" || true
span() { if [ "$1" -ge 60 ] 2>/dev/null; then printf '%dm %02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ss' "$1"; fi; }
case "$vrc" in
  0) ;;
  3)
    if [ "$frc" -eq 0 ] && [ "$r_state" = running ] && [ -n "${r_startfail:-}" ]; then
      hold "STILL RUNNING: START FAILED: the lessons review of $label $branch at $short did not start. $(head -n 1 "$r_startfail" 2>/dev/null) It has been started again in the background. What it last wrote and its error output are kept in $r_startfail."
    elif [ "$push_skipped" = 1 ]; then
      hold "STILL RUNNING: REVIEW SKIPPED AT PUSH: the push of $label $branch at $short skipped the lessons review (SKIP_PR_REVIEW=1), so no review of it existed, and one was started now in the background."
    elif [ "$frc" -eq 0 ] && [ "$r_state" = running ] && [ "${r_seconds:--}" != - ] && [ "${r_deadline:--}" != - ]; then
      hold "STILL RUNNING: the lessons review of $label $branch at $short is still running ($(span "$r_seconds") of its $(span "$r_deadline") deadline)."
    else
      hold "STILL RUNNING: the lessons review of $label $branch at $short has not finished."
    fi
    todo "Wait for the lessons review to finish, then run this gh pr create again." ;;
  1)
    if [ "$frc" -ne 0 ] || [ "$r_state" != finished ] || [ "${r_status:--}" = - ]; then
      not_read "the lessons review of $label $branch at $short refused and its record could not be read back (lib/pr-review.sh outcome answered '${facts:-nothing}'), so which refusal it was is not known. What it said: ${verdict:0:600}"
    fi
    if [ "$r_status" = ok ]; then
      hold "FINDINGS UNREAD: the lessons review of $label $branch at $short finished with findings no push or merge has read."
      detail="What the push gate says of this head, the findings and their read key included:"$'\n'"$verdict"
      todo "Fix each lessons review finding that is real and commit, then push the branch $(push_from): a push is where a new head's review is waited for and where findings are read, by the read key shown above in front of the push command. Run this gh pr create again once that push has gone through."
    else
      said+="${said:+ }The lessons review of $label $branch at $short did not finish as a review (it is recorded as $r_status), which is neither still running nor unread findings, so the pull request was not held for it. The merge gate will ask for it again."
    fi ;;
  *) not_read "lib/pr-review.sh answered the question about $label $branch at $short with exit $vrc, which is none of its answers, so this gate has no next step to name. What it said: ${verdict:0:600}" ;;
esac

# --- the review agents this session declared for the branch ---
[ -f "$HOOK_DIR/lib/review-agents.py" ] \
  || not_read "$HOOK_DIR/lib/review-agents.py is missing, so the review agents this session declared for $branch could not be read. Reinstall the hooks with claude-sync pull."
[ -f "$HOOK_DIR/lib/session_record.py" ] \
  || not_read "$HOOK_DIR/lib/session_record.py is missing, and lib/review-agents.py asks it which file is this session's record, so the review agents this session declared for $branch could not be read. Reinstall the hooks with claude-sync pull."
command -v python3 >/dev/null 2>&1 \
  || not_read "python3 is not on PATH, and lib/review-agents.py reads the session's transcript with it, so the review agents this session declared for $branch could not be read. Install python3."
gb_phase "reading the review agents this session declared for $branch from the session's record, which waits for this call to be written there"
# The reader's waits for the call get what is left of the time this gate gives its waits.
gb_left
agents="$(printf '%s' "$payload" | python3 "$HOOK_DIR/lib/review-agents.py" judge --branch "$branch" --within "$GB_LEFT" 2>&1)"; arc=$?
gb_phase "writing its answer"
case "$arc" in
  0|3) ;;
  4) not_read "${agents%$'\n'}." ;;
  *) not_read "lib/review-agents.py ended with exit $arc, which is none of its answers, so the review agents this session declared for $branch could not be read. What it said: ${agents:0:400}" ;;
esac
while IFS=$'\t' read -r a_state a_desc a_id a_when a_call a_way; do
  [ -n "$a_state" ] || continue
  [ "$a_id" = - ] && a_id=""
  [ "$a_when" = - ] && a_when=""
  # a_way is the reader's own sentence on what ends the wait. For an agent that will never report:
  # a TaskStop of its agent id, or, where the record holds no id for it, nothing a session calls.
  # For a report queued and not shown: the turn ending, and never a TaskStop. On a record that
  # reads as stopped: nothing this session calls, while none of it is written there.
  case "$a_state" in
    stalled)
      # The reader's first line where it has one, so the lines after it are read knowing it. Its
      # time field is the record's newest line of the conversation and its last how long ago.
      stalled="This session's record reads as stopped: Claude Code has written no line of the conversation to it for $a_way${a_when:+ (the newest is from $a_when)}, and this gh pr create is not in it either. A record that is only behind is behind by minutes at most." ;;
    running|resumed)
      if [ -n "$a_id" ]; then a_named=" (agent id $a_id)"; else a_named=" (the record holds no agent id for it)"; fi
      if [ "$a_state" = resumed ]; then
        # A reviewer that had finished and was then sent a message is running again.
        hold "STILL RUNNING: the review agent \"$a_desc\" was sent another message${a_when:+ at $a_when} after it had finished, which set it running again, and it has not reported since$a_named. $a_way."
      else
        hold "STILL RUNNING: the review agent \"$a_desc\"${a_when:+, started at $a_when,} has not reported$a_named. $a_way."
      fi
      if [ -n "$stalled" ]; then
        todo "$STALLED_NEXT"
      else
        todo "For a review agent still running: wait for its report, which arrives in this session as a task notification, fix what it finds with new commits, then run this gh pr create again. What ends the wait for an agent that will never report (the session was restarted under it) is on its own line above."
      fi ;;
    unread)
      hold "FINDINGS UNREAD: the review agent \"$a_desc\" finished${a_when:+ at $a_when} and its report has not been shown to this session yet${a_id:+ (agent id $a_id)}. $a_way."
      if [ -n "$stalled" ]; then
        todo "$STALLED_NEXT"
      else
        todo "For a review agent that has finished: its report is queued for this session and is shown when this turn ends. Read it when it is shown, fix what it found with new commits, then run this gh pr create again. What to do where it is never shown is on its own line above."
      fi ;;
    behind)
      # The record did not hold this call when the reader's waits ran out. Claude Code can write
      # a call after its hooks have ended, so that is said and never refused (claude-config#4585).
      behind="Claude Code had not written this call to the session's record when the review agents were read, so they were read from the record as it stood. A review agent started in the same message as this gh pr create is not in the record yet either, so the pull request was not held for one. If this message did start one for $branch, it is still running: read its report when it is shown and fix what it finds with new commits. To have the gate hold for a review, start its agent in a message before the one that opens the pull request." ;;
    stopped|gone)
      # The reader's last field is the word again where the run that ended was one a send started.
      a_again=""; [ "$a_way" = again ] && a_again=" again"
      if [ "$a_state" = stopped ]; then
        said+="${said:+ }The review agent \"$a_desc\"${a_id:+ ($a_id)} was stopped before it reported$a_again, so the pull request was not held for it."
      else
        said+="${said:+ }The review agent \"$a_desc\"${a_id:+ ($a_id)} had not reported$a_again, and TaskStop answered that no task by its id is running in this session, so the pull request was not held for it."
      fi ;;
    *) not_read "lib/review-agents.py answered about the review agent \"$a_desc\" with the word '$a_state', which is none of its answers, so whether that agent holds $branch could not be read. Reinstall the hooks with claude-sync pull, so the gate and its reader are of one version." ;;
  esac
done <<< "$agents"

if [ -n "$held" ]; then
  case "$held" in *"FINDINGS UNREAD: "*) led_cases="FINDINGS UNREAD" ;; esac
  case "$held" in *"STILL RUNNING: "*) led_cases="${led_cases:+$led_cases,}STILL RUNNING" ;; esac
  refuse "Refusing to open the pull request for $branch: its review is not done.
$held${stalled:+
$stalled}${detail:+
$detail}
What to do next: $next
$WHY"
fi
# Nothing held, on a record that reads as stopped: the opening passes as it would have, and what the
# record cannot show is said to Dan as well as the session, a new session being his to start.
[ -z "$stalled" ] || said+="${said:+ }$stalled The review agents for $branch were read from the record as it stood then, so one started since is not in it and the pull request was not held for one. If this session started a review agent for $branch since then, it may still be running: read its report when it is shown and fix what it finds with new commits. If a later call says the same, nothing this session does is being written to its record, and the remedy is a new session, whose record is written from its start."
# What a record that is behind leaves unread goes to the session alone: only the session knows
# whether its message started a review agent, and Dan has nothing to act on.
[ -n "$said" ] && hook_allow_notice "review-before-pr-gate: $said" PreToolUse "review-before-pr-gate: $said${behind:+ $behind}"
if [ -n "$behind" ]; then
  if declare -F hook_context_json >/dev/null; then
    hook_context_json PreToolUse "review-before-pr-gate: $behind"
  else
    hook_allow_notice "review-before-pr-gate: $behind"
  fi
fi
exit 0
}
gb_supervise judge_opening out_of_time
