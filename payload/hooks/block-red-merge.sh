#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# Block `gh pr merge`, or a merge through the GitHub API (claude-config#1181), unless that PR's checks
# are positively green.
#
# Why this exists: on 2026-07-28 a PR was merged while its test run was failing.
# The command printed "conclusion=failure" and then merged anyway, because the
# shell chain checked that the query SUCCEEDED rather than what it SAID. Reading
# the output correctly is exactly the kind of discipline that fails under
# momentum, so the check moves out of the model's judgment and into a gate.
#
# Fails CLOSED: anything other than a positive all-green reading blocks. Pending
# counts as not-green, because "merge as soon as it goes green" is the habit that
# produced the mistake. A repo with no checks at all is allowed, since there is
# nothing that could be red.
#
# And once it reads green, the merge must PIN that commit with
# --match-head-commit, because the rollup answers about the pull request rather
# than about a commit and is read a moment before the merge (#345). GitHub
# refuses the merge if the head has moved since.
#
# And the green has to have been earned against the base the merge lands on: the
# PR head must contain the base branch's current tip (#766). Two PRs that are each
# green can merge into a red main when the second was never tested with the first
# (L85, slate 2026-10-04), and on a free plan GitHub offers neither a
# required up to date branch nor a merge queue, so this gate is where it is held.
#
# And a pull request whose branch is under merge-line/ is never merged (claude-config#4770):
# those branches hold other pull requests' code combined, for the merge line to test ahead of
# its turn. That rule has no override, and holds under ALLOW_RED_MERGE=1 too (claude-config#4839):
# with that override the gate still reads the pull request, as it reads any other, and refuses a
# branch under merge-line/. So the three refusals that leave no one pull request to read hold under
# it as well: two merges in one command, a merge through the GitHub API that nothing can name, and
# a folder holding more than one checkout. A pull request the gate could name and still not read
# (a tool missing, GitHub not answering) passes under the override, which is the remedy offered for
# exactly that, with a notice naming each rule that could not be checked. So does a command the
# gate could not read at all (a library that will not load, neither jq nor python3, a payload that
# is no call), with the same notice. An answer from gh that names no branch is judged by every
# rule it can be asked, and a merge those let by carries a notice that the rule about merge-line/
# could not be checked. Under the override every
# call to gh is stopped at one shared deadline, so a GitHub that never answers ends in that notice
# and not in the harness stopping this hook, which blocks the merge.
#
# Deliberate overrides, one per rule and all visible in the command, so none can
# happen by accident or go unnoticed in the transcript: ALLOW_RED_MERGE=1 skips
# every rule about the checks and none of the four refusals above, SKIP_MERGE_TOOL=1 skips a repo's own merge script,
# SKIP_MERGE_LINE=1 skips the rule that a repository whose merge line is on merges through
# merge-when-ready.sh (claude-config#5099), ALLOW_BEHIND_MERGE=1 skips the up to date rule, and ALLOW_UNPINNED_MERGE=1
# skips the commit pin. Each answers only its own rule, because one token carrying
# two rules silently widens every use of it (L448). That holds for ALLOW_RED_MERGE=1 as for the
# others (claude-config#4867): under it the merge tool's rule, the merge line's rule, the up to date
# rule and the commit pin are still asked, and each refuses unless its own word is in the command
# too. The up to date rule and the pin read the pull request, so where that was not read they are
# named in the notice and not asked; the merge line's rule reads only this Mac's record of the line,
# and the merge tool's rule in a checkout reads only the folder, so each is asked before
# any such pass. Which word
# lifts which rule is written once, in lib/merge-overrides.tsv, and test-merge-override-scope.sh
# tries every word against every rule, alone and in pairs.

set -uo pipefail

# The four things every merge gate has to work out before it can say anything
# about a pull request (is this a merge, which directory, which pull request,
# whose answer to trust) live in lib/merge-target.sh, shared with
# require-changelog-tag.sh. They were learned here and each carries the incident
# that produced it; they moved out when the second gate needed them, because two
# copies would drift silently, each passing its own tests while disagreeing about
# which pull request it is looking at.
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload=$(cat)

# It runs before EVERY Bash command (claude-config#1181): it used to be registered behind an `if` of
# `Bash(gh pr merge*)`, so Claude Code never ran it for a merge through the GitHub API whatever the
# recogniser said. So the commonest case leaves here, before anything is loaded: a payload in which
# the first filter finds no route to a merge (lib/merge-first-words.sh, the one filter every merge
# gate asks, says which payloads it sends on, claude-config#3772).
# shellcheck source=lib/merge-first-words.sh
{ . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || {
  # Without the filter nothing says which commands the reader is worth loading for. A payload
  # naming a merge is refused, naming the file; every other payload goes on to the reader, and
  # leaves here only where the filter itself would have had it leave, with python3 or jq missing.
  case "$payload" in
    *ALLOW_RED_MERGE=1*) ;;
    *merge*|*Merge*|*enqueuePullRequest*)
      echo "Refusing to merge: block-red-merge.sh could not load $HOOK_DIR/lib/merge-first-words.sh, or lib/script-run-words.sh beneath it, which says whether a command could merge a pull request at all, so this gate is not whole and whether this pull request's checks are green was not checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." >&2
      exit 2 ;;
  esac
  mfw_may_merge() { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }
}
mfw_may_merge "$payload" || exit 0

# How this gate says something beside a merge it lets through (lib/hook-notice.sh).
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# LET THROUGH UNREAD, SAID OUT LOUD. The override lets a merge through when the gate could not read
# its pull request, and then no rule that reads the pull request was checked: the one about
# merge-line/, which no word lifts, and the up to date rule and the commit pin, which the override
# does not lift. A pass that said nothing would read as a pass that had checked them. A rule whose
# own word is in the command was not due, so it is left out. The merge tool's rule and the merge
# line's rule are each named only where it had not been asked yet (tool_rule_asked and
# line_rule_asked say once it has), and the merge line's is left out where SKIP_MERGE_LINE=1 is in
# the command.
#
# Defined before the first library that can fail to load, because the override lets a command
# through there too, and no pass of a command that would have been refused is a silent one. Where
# the command was never read, the words are looked for in the payload as it came.
tool_rule_asked=""
line_rule_asked=""
pass_unread() {  # $1 = why it was not read, $2 = what was let through, where that is not known to be a merge
  local said="${command:-${payload:-}}" unknown="whether its branch is under merge-line/, where a branch is never merged"
  case "$said" in
    *ALLOW_BEHIND_MERGE=1*) ;;
    *) unknown="$unknown; whether its head holds the current tip of its base branch (the up to date rule, which ALLOW_BEHIND_MERGE=1 lifts)" ;;
  esac
  case "$said" in
    *ALLOW_UNPINNED_MERGE=1*) ;;
    *) unknown="$unknown; whether the merge pins the commit at its head (the commit pin, which ALLOW_UNPINNED_MERGE=1 lifts)" ;;
  esac
  if [ -z "$tool_rule_asked" ]; then
    case "$said" in
      *SKIP_MERGE_TOOL=1*) ;;
      *) unknown="$unknown; whether its repository merges through a tool of its own (the merge tool's rule, which SKIP_MERGE_TOOL=1 lifts)" ;;
    esac
  fi
  if [ -z "$line_rule_asked" ]; then
    case "$said" in
      *SKIP_MERGE_LINE=1*) ;;
      *) unknown="$unknown; whether its repository's merge line is on, where a merge goes through merge-when-ready.sh (the merge line's rule, which SKIP_MERGE_LINE=1 lifts)" ;;
    esac
  fi
  hook_allow_notice "ALLOW_RED_MERGE=1 let ${2:-this merge} through, and rules it does not lift could not be checked: nothing here read the pull request, so these are not known: $unknown. Why it was not read: $1" PreToolUse
}

# shellcheck source=lib/merge-target.sh
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; } || {
  # A library this gate cannot load is not a merge with nothing to check (claude-config#1900,
  # L10). The first filter sent this payload on, so it may be a merge by any route (a merge's
  # words, a push, graphql, a script file it may run), and it is refused, naming the file.
  case "$payload" in
    *ALLOW_RED_MERGE=1*) pass_unread "block-red-merge.sh could not load $HOOK_DIR/lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether this command merges a pull request and which one. Reinstall the hooks with claude-sync pull." "this command" ;;
  esac
  echo "Refusing to merge: block-red-merge.sh could not load $HOOK_DIR/lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether this command merges a pull request and which one, so whether this pull request's checks are green could not be checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." >&2
  exit 2
}
# A lib/merge-read.sh older than this gate loads without the function the checks are judged by
# (claude-config#4604): the sync can write the gate before the lib, and without -e an undefined
# function reads as no checks at all.
declare -F mt_check_verdicts >/dev/null || {
  case "$payload" in
    *ALLOW_RED_MERGE=1*) pass_unread "block-red-merge.sh loaded $HOOK_DIR/lib/merge-read.sh, but it has no mt_check_verdicts, the function this gate judges each check by, so it is older than this gate. Reinstall the hooks with claude-sync pull." "this command" ;;
  esac
  echo "Refusing to merge: block-red-merge.sh loaded $HOOK_DIR/lib/merge-read.sh, but it has no mt_check_verdicts, the function this gate judges each check by, so it is older than this gate and whether this pull request's checks are green could not be checked. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." >&2
  exit 2
}

# What this gate REFUSES with when a tool it reads through is not installed. On stderr with exit 2
# rather than through refuse() below, because refuse() builds its JSON with jq and jq is one of
# the tools that can be missing.
refuse_no_reader() {  # $1 = the absence clause, $2 = what it costs, $3 = what to install
  [ -z "${red_override:-}" ] || unread_pass "$1. $2"
  echo "Refusing to merge: $(ps_reader_absent_why "$1" "$2" "$3") Merging a pull request whose checks nothing has read is the mistake this gate exists to stop." >&2
  exit 2
}

# THE PAYLOAD'S OWN READER, asked before the payload is read (claude-config#480, L490).
#
# The command was parsed straight out of the JSON with a bare jq, one line above the `command -v
# gh` that names gh. With no jq the command came back EMPTY, mt_is_pr_merge answered no, and this
# gate exited 0 on every merge with nothing said: an absent reader is the one failure that looks
# exactly like a clean run (L42, L98).
#
# Read through ps_parse_payload, the shared reader, which takes jq OR python3. A machine holding
# either can still read a payload, so the commoner absence costs this gate nothing.
#
# With NEITHER installed nothing here can tell a merge from an `ls`, so what is refused is narrowed
# by the same cheap substring mt_is_pr_merge uses as its own first filter, already asked above: a
# payload naming no merge anywhere in it cannot be one. Refusing every Bash command instead would be a gate nobody
# keeps, and the override habit it teaches protects nothing at all (L36, L54).
if ps_reader_missing jq python3; then
  case "$payload" in
    *ALLOW_RED_MERGE=1*)
      pass_unread "neither jq nor python3 is on PATH, and block-red-merge.sh reads this command out of the hook payload, which is JSON, with one of them, so it cannot tell whether this command merges a pull request at all." "this command" ;;
    *)
      refuse_no_reader "neither jq nor python3 is on PATH" \
        "block-red-merge.sh reads this command out of the hook payload, which is JSON, with one of them, so with neither installed it cannot tell whether this command merges a pull request at all, let alone which one." \
        "jq or python3" ;;
  esac
  exit 0
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing, and this gate let the merge
# through (claude-config#1944). A payload still unreadable is judged by its words (#1922).
payload="$(ps_clean_payload "$payload")"
parsed=$(ps_parse_payload "$payload" raw) || {
  # The shared refusal leaves with nothing said when the payload's words hold the override. So
  # where they do, and the refusal would have been made without it, the notice is said here first,
  # asked of the same text by the same question as the refusal.
  unparsed_text="$(ps_payload_text "$payload")"
  case "$unparsed_text" in
    *ALLOW_RED_MERGE=1*)
      if mt_unparsed_named "$unparsed_text" '*merge*' '*Merge*' '*enqueuePullRequest*'; then
        payload="$unparsed_text"
        pass_unread "this hook's payload could not be read as a call, and $MT_UNPARSED_WHY, so whether this command merges a pull request is not known." "this command"
      fi ;;
  esac
  mt_unparsed_refuse "$payload" block-red-merge.sh ALLOW_RED_MERGE "a merge of a pull request" '*merge*' '*Merge*' '*enqueuePullRequest*'
}
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"

# Not a merge: stay out of the way.
mt_is_pr_merge "$command" "$cwd" "$payload" || exit 0

# THREE WAYS TO REFUSE, ONE FOR EACH THING ALLOW_RED_MERGE=1 DOES WITH A REFUSAL, AND A NEW RULE
# MUST TAKE THE ONE THAT IS ITS OWN (claude-config#4867). Which word lifts which rule is written
# once, in lib/merge-overrides.tsv, and test-merge-override-scope.sh fails a word that lets a merge
# past a rule that is not its own.
#
#   refuse        The override does nothing with it. For a rule no word lifts (a branch under
#                 merge-line/, and the three that leave no one pull request to read), and for a
#                 rule with a word of its own (the merge tool's rule, the merge line's rule, the
#                 up to date rule, the commit pin), which looks for that word itself before it
#                 refuses.
#   deny_unread   The pull request the command names could not be read. The override lets the
#                 merge through there, naming each rule that went unchecked (pass_unread).
#   check_deny    A rule about the checks. The override lifts it, and the gate goes on to the
#                 rules after the checks.
refuse() {
  # Built with jq. One rule is asked where jq may be missing (tool_rule_before_unread), and it
  # refuses there as a missing reader is refused, on stderr with exit 2.
  command -v jq >/dev/null 2>&1 || { printf '%s\n' "$1" >&2; exit 2; }
  jq -nc --arg reason "$1" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}
# $2, where given, is why the pull request was not read, in words that offer no override; without
# it $1 is said.
deny_unread() {
  [ -z "${red_override:-}" ] || unread_pass "${2:-$1}"
  refuse "$1"
}
# The pass itself, with the merge tool's rule and the merge line's rule asked first where the gate
# had not reached them.
unread_pass() {  # $1 = why the pull request was not read
  tool_rule_before_unread
  # Where the gate had already placed the merge before the read failed, the rule above returned at
  # once, so the merge line's rule is asked here of the repository it was placed in.
  [ -n "$line_rule_asked" ] || [ -z "${remote_slug:-}" ] || line_rule_unread "$remote_slug"
  pass_unread "$1"
}
# Returns only under the override, having recorded that a rule about the checks was lifted. The
# rules about the pull request's own checks are judged in judge_rollup, which each call there
# returns from at once, and no merge leaves this gate as one with nothing to judge once a rule
# was lifted (checks_lifted).
checks_lifted=""
check_deny() {
  [ -n "${red_override:-}" ] || refuse "$1"
  checks_lifted=1
}

# An explicit, visible override. It lifts the rules about the checks and no other: never the rule
# that a branch under merge-line/ is never merged, so the gate goes on to read the pull request,
# and never a rule that has a word of its own.
red_override=""
case "$command" in
  *ALLOW_RED_MERGE=1*) red_override=1 ;;
esac

# Who made a merge call (claude-config#4610), which the rule that a repository carrying its own
# merge tool merges through it asks below. Loaded for every merge, never only where a tool is
# carried, so a gate without it says so on the first merge it judges. On stderr with exit 2, as
# the other libraries are refused, because refuse() needs jq and jq is not yet known to be here.
# Under ALLOW_RED_MERGE=1 the gate goes on without it, and the tool's rule below, the one rule
# that asks it, refuses where a tool is carried.
# shellcheck source=lib/merge-caller.sh
{ . "$HOOK_DIR/lib/merge-caller.sh" 2>/dev/null && declare -F mc_tool_caller >/dev/null; } || [ -n "$red_override" ] || {
  echo "Refusing to merge: block-red-merge.sh could not load $HOOK_DIR/lib/merge-caller.sh, which reads whether a merge call was made by the repository's own merge tool, so this gate is not whole and whether this merge takes the route its repository requires could not be checked. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." >&2
  exit 2
}

# ONE OVERRIDE PER RULE. This rule reads SKIP_MERGE_TOOL, and the commit pin at the foot of the
# file reads ALLOW_UNPINNED_MERGE. They shared the second name until #347, which meant somebody
# bypassing this repo's script silently also lost the pin, landing on the weakest merge available
# and the one they were least likely to have asked for: a second rule put behind an existing
# override widens every use of that override, and nothing at the point of use says so (L448).
#
# THE TOOL'S OWN CALL IS NOT REFUSED BY THIS RULE (claude-config#4610). The tool merges by calling
# gh itself, and the guard on gh hands this gate that call in the words a typed one has
# (lib/merge-gates.sh), so refusing it would leave a repository carrying a tool with no way to
# merge at all. The two are told apart by who is calling, read from the processes the call came
# through and never from anything the caller says (mc_tool_caller in lib/merge-caller.sh, whose
# header says what counts as the tool and what it cannot see). Only this rule is lifted: the
# checks, the base and the commit pin below judge the tool's call as they judge any other. With
# the processes not readable the call is refused as before, saying so.
#
# ASKED UNDER ALLOW_RED_MERGE=1 TOO (claude-config#4867): skipped there, the override would lift
# this rule as well as its own. It refuses through refuse(), which the override does nothing
# with. A gate that could not load lib/merge-caller.sh goes on under the override, so here it
# cannot tell whose call this is, and refuses as it does when the processes cannot be read.
#
# A FUNCTION, ASKED OF THE FOLDER THE GATE STANDS IN, because it is asked from two places: where
# the gate has worked out which repository the merge is in, and, under ALLOW_RED_MERGE=1, before a
# pull request is let through unread (tool_rule_before_unread). It returns where the rule lets the
# merge by: its own word is in the command, the folder carries no tool, or the call is the tool's.
local_tool_rule() {  # $1 = why nothing read whether the merge names another repository, or empty
  local tool how tool_rule caller_rc
  case "$command" in *SKIP_MERGE_TOOL=1*) return 0 ;; esac
  tool="$(mt_pinned_tool "$PWD")" || return 0
  how="$(mt_pinned_how "$PWD" "${pr:-}")"
  tool_rule="This repo merges through its own commit pinned tool ($tool), not through ${merge_route:-this command}. Run: $how . It judges the checks against the commit at the head and hands GitHub that commit, so a push landing in the seconds between the two cannot be merged unjudged, and it confirms afterwards that the commit landed on the base its checks were run against. A plain merge skips all of that and looks identical afterwards. Deliberate override: SKIP_MERGE_TOOL=1 <the same command>, which skips this rule only: the merge must still pin its commit."
  [ -z "${1:-}" ] || tool_rule="$tool_rule The rule was asked of the folder this command runs in, because nothing read whether the merge names another repository: $1."
  if declare -F mc_tool_caller >/dev/null; then
    mc_tool_caller "$PWD" "$tool"; caller_rc=$?
  else
    caller_rc=2; MC_WHY="block-red-merge.sh could not load $HOOK_DIR/lib/merge-caller.sh, which reads who made a merge call (reinstall the hooks with claude-sync pull)"
  fi
  case "$caller_rc" in
    0) ;;
    2) refuse "$tool_rule If this call is that tool's own, that could not be told, because $MC_WHY." ;;
    3) refuse "$tool_rule This call was not taken as that tool's own, because $MC_WHY. Run the tool as written above, from the file as the commit at HEAD holds it." ;;
    *) refuse "$tool_rule" ;;
  esac
}

# WHERE THE MERGE LINE IS ON, A MERGE GOES THROUGH merge-when-ready.sh (claude-config#5099). The
# helper takes the pull request's turn in the line, tests the next one ahead of its turn, and records
# the merge. A merge made any other way moves main under the ahead test running for the next pull
# request, which the line then cancels as an outside move, and that pull request loses the run it
# would have reused. Nothing but prompt text steered a session to the helper, so the route is held
# here.
#
# Whether the line is on is this Mac's own record of the switch it last read cleanly, the first line
# "last-clean on" of <line folder>/<owner>/<repo>/switch, with no OFF file over every repository and
# no "last-read absent" line in it, since the helper runs with the line off after such a read.
# The ahead test a stray merge would cancel is this Mac's helper's, so this Mac's record answers the
# question, and asks GitHub nothing. A repository this Mac never merged in has no record and is not
# held.
#
# The helper's own call is told by the processes it came through (mc_helper_caller), never by a word
# or a variable: the helper asks this gate itself, and its gh pr merge reaches it again through the
# guard on gh. The line's folder and the helper's file are named by a variable only under
# HOOK_TESTS_RUNNING=1, so a variable alone cannot point either away; a program that also sets the
# marker in the environment of its gh call can, until the guard takes the marker out (#5108). What
# they are read from is still this user's own: a different HOME, or the line's OFF file, changes the
# answer, as either changes what the line itself does.
#
# Refused through refuse(), which ALLOW_RED_MERGE=1 does nothing with: the line's own word lifts it
# and no other word does (lib/merge-overrides.tsv).
brm_line_dir() {
  if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${MWR_LINE_DIR:-}" ]; then printf '%s' "$MWR_LINE_DIR"
  else printf '%s' "$HOME/.claude/state/merge-line"; fi
}
brm_helper_file() {
  if [ "${HOOK_TESTS_RUNNING:-}" = 1 ] && [ -n "${BRM_HELPER_FILE:-}" ]; then printf '%s' "$BRM_HELPER_FILE"
  else printf '%s' "$HOOK_DIR/lib/merge-when-ready.sh"; fi
}
# GitHub names a repository in any case, and the line keeps it as it was handed, so the match ignores
# case.
brm_line_on() {  # $1 = owner/repo
  local root d want first
  root="$(brm_line_dir)"
  [ -n "$1" ] && [ -d "$root" ] && [ ! -e "$root/OFF" ] || return 1
  want="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  for d in "$root"/*/*; do
    [ -f "$d/switch" ] || continue
    [ "$(printf '%s' "${d#"$root"/}" | tr '[:upper:]' '[:lower:]')" = "$want" ] || continue
    first="$(head -n 1 "$d/switch" 2>/dev/null)"
    [ "$first" = "last-clean on" ] || continue
    # A read that found the settings file gone keeps the last clean reading, and the helper runs with
    # the line off, so that is not on.
    grep -q '^last-read absent ' "$d/switch" 2>/dev/null && continue
    return 0
  done
  return 1
}
line_rule() {  # $1 = owner/repo, $2 = the pull request's number, $3 = the helper command to name
  local caller_rc why=""
  # With no repository placed, nothing was asked, and a pass unread goes on naming the rule.
  [ -n "$1" ] || return 0
  line_rule_asked=1
  case "$command" in *SKIP_MERGE_LINE=1*) return 0 ;; esac
  brm_line_on "$1" || return 0
  if declare -F mc_helper_caller >/dev/null; then
    mc_helper_caller "$(brm_helper_file)"; caller_rc=$?
  else
    caller_rc=2; MC_WHY="block-red-merge.sh could not load $HOOK_DIR/lib/merge-caller.sh, which reads who made a merge call (reinstall the hooks with claude-sync pull)"
  fi
  [ "$caller_rc" -ne 0 ] || return 0
  case "$caller_rc" in
    2) why=" If this call is the helper's own, that could not be told, because $MC_WHY." ;;
    3) why=" This call was not taken as the helper's own, because $MC_WHY." ;;
  esac
  refuse "Refusing to merge${2:+ PR #$2} in $1: the merge line is on for $1 on this Mac, so its pull requests merge through merge-when-ready.sh, which takes each one's turn in the line, tests the next one ahead of its turn and records the merge. A merge made any other way moves main under the ahead test of the next pull request in line, which is then canceled and loses the run it would have reused. Run it in the background, from a checkout of $1: $3 .$why Deliberate override: SKIP_MERGE_LINE=1 <the same command>, which skips this rule only."
}
# Before a pull request is let through unread, from what the command's own words say: the number it
# merges, and its repository, named by the merge or by this folder. A merge nothing can name is
# refused by its own rule, which no word lifts, and is not asked here.
line_rule_unread() {  # $1 = owner/repo
  local n
  mt_api_merge_untold "$command" && return 0
  n="$(mt_pr_number "$command")"
  line_rule "$1" "$n" "bash ~/.claude/hooks/lib/merge-when-ready.sh${n:+ $n} --repo $1, adding the merge method its repository uses"
}

# UNDER ALLOW_RED_MERGE=1, BEFORE A PULL REQUEST IS LET THROUGH UNREAD (claude-config#4867). The
# tools this gate reads a pull request with are looked for before it works out where the merge
# runs, and a missing one lets the merge through under the override. The rule above reads only the
# folder and who is calling, so it is asked first, or the override would lift it there.
#
# GitHub is not asked, so what the command's own words say decides the rest. A merge naming
# another repository is that repository's tool to judge, which is read from GitHub, so the notice
# goes on naming the rule as unknown. Where nothing could read whether it names one (python3
# missing, or a pull request named by a GraphQL node, which only GitHub can place), the rule is
# asked of this folder, says so, and the notice goes on naming it where the folder carries none.
located=""
tool_rule_before_unread() {
  local flag cannot=""
  [ -z "$located" ] || return 0
  located=1
  cd "$(mt_repo_dir "$command" "$cwd")" 2>/dev/null || return 0
  if mt_reader_missing; then
    cannot="python3, or a file beside this hook that it reads the command with, is missing"
  elif ! flag="$(mt_repo_flag_unasked "$command")"; then
    cannot="it names its pull request by a GraphQL node, which only GitHub can place in a repository"
  elif [ -n "$flag" ] && \
       [ "$(printf '%s' "$flag" | tr '[:upper:]' '[:lower:]')" != "$(mt_remote_slug | tr '[:upper:]' '[:lower:]')" ]; then
    line_rule_unread "$flag"
    return 0
  else
    # The number the tool's command is written with. A merge nothing can name has none, and no
    # number is read for one. No GraphQL merge reaches here, so GitHub is not asked.
    if ! mt_api_merge_untold "$command"; then
      pr="$(mt_pr_number "$command")"
    fi
  fi
  [ -n "$cannot" ] || line_rule_unread "$(mt_remote_slug)"
  local_tool_rule "$cannot"
  [ -n "$cannot" ] || tool_rule_asked=1
}

# THIS GATE'S OWN READS ARE ASKED AGAIN when GitHub did not answer (claude-config#1081). Since #1061
# merge-when-ready.sh retries its reads, but it hands the final pinned merge to this gate, whose one
# shot reads turned a single TLS timeout or reset into a refusal that stopped the merge after the whole
# CI wait. So each read below is a reader returning 0 (answered), 1 (GitHub answered no, or failed in
# a way nobody recognised), 2 (mt_gh_transient), MT_SIGNIN_RC (GitHub refused the sign in, below) or
# MT_CONNECT_RC (the network to GitHub failed, below), run through mt_retry_read, the one retry loop the
# helper uses too. A refusal is believed the first time, and a read still failing after its tries
# refuses exactly as before: nothing merges on an unconfirmed read.
#
# The retries have a BUDGET, measured from the start of this hook in the shell's own SECONDS, because
# the harness gives this gate 30 seconds (a setting, not a measurement) and a gate killed for
# overrunning says nothing at all, which is no refusal. A retry whose wait would end past the budget
# is not made. Seams, for the tests and nothing else: BRM_READ_TRIES (3 in all), BRM_READ_RETRY_SECONDS
# (2), BRM_READ_BUDGET_SECONDS (12) and BRM_SLEEP (sleep), all chosen, not measured. None can let a
# merge through: the fewest tries is one, as before.
#
# A SIGN IN GITHUB REFUSED (a 401 "Requires authentication") is asked again by the same loop, and one that outlasts the tries
# refuses as GitHub refusing the sign in N times (lib/merge-target.sh's mt_signin_said), never as gh
# failing to read the pull request (claude-config#1615, L11). Asked by merge-when-ready.sh, which runs
# this under no harness timeout, the budget is the one it names (mt_gate_read_budget); BRM_READ_BUDGET_SECONDS,
# when set, still wins.
#
# THE NETWORK TO GITHUB FAILING (#1675, #1735) is asked again by the same loop, and one that outlasts
# the tries refuses as the connection failing N times (lib/merge-target.sh's mt_connect_said, through
# mt_unanswered_said, which says a refused sign in too), never as gh failing to read the pull request
# or GitHub not answering (claude-config#1728, L11).
brm_num(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
READ_TRIES="$(brm_num "${BRM_READ_TRIES:-}" 3)"
READ_WAIT="$(brm_num "${BRM_READ_RETRY_SECONDS:-}" 2)"
READ_DEADLINE="$(mt_gate_read_budget "${BRM_READ_BUDGET_SECONDS:-}" 12)"
READ_SLEEP="${BRM_SLEEP:-sleep}"
read_again(){ mt_retry_read "$READ_TRIES" "$READ_WAIT" "$READ_SLEEP" "$READ_DEADLINE" "" "$1"; }

command -v gh >/dev/null 2>&1 || deny_unread "Cannot verify CI: gh is not on PATH. Merging blind is what this gate exists to stop." "gh is not on PATH."

# UNDER THE OVERRIDE EVERY CALL TO gh IS STOPPED AT ONE DEADLINE (claude-config#4839). The override
# is the remedy this gate offers for a pull request GitHub will not answer about, and the harness
# stops a hook at its timeout and blocks the call, so a read that hangs has to end well before
# that or the remedy does not work when it is needed. The deadline is OVERRIDE_READ_SECONDS on the
# shell's own SECONDS, counted from this hook's start and shared by every call, however many a read
# makes: a call is given what is left of it, and one that would start past it is not made. 25 is a
# setting, not a measurement, inside the harness's 30, so a GitHub that is only slow is still
# read; BRM_OVERRIDE_READ_SECONDS is the seam for the tests. Stopped through lib/bounded-run.sh,
# which stops everything gh started with it. The retries keep to the same deadline, so a read is
# not asked again once it is spent.
#
# The library is loaded for every merge, never only under the override, so a gate without it says
# so on the first merge it judges and not on the day the override is needed. On stderr with exit 2,
# as the other libraries are refused. It reads its bound through lib/whole-number.sh, and without
# that function it runs nothing and hands back its own complaint where gh's answer would be, so
# the function is asked for here too.
# shellcheck source=lib/bounded-run.sh
{ . "$HOOK_DIR/lib/bounded-run.sh" 2>/dev/null && declare -F bounded_run >/dev/null && declare -F whole_above_zero >/dev/null; } || {
  [ -z "$red_override" ] || unread_pass "block-red-merge.sh could not load $HOOK_DIR/lib/bounded-run.sh, or lib/whole-number.sh beneath it, which stops a call to gh that GitHub never answers, so it made no call. Reinstall the hooks with claude-sync pull."
  echo "Refusing to merge: block-red-merge.sh could not load $HOOK_DIR/lib/bounded-run.sh, or lib/whole-number.sh beneath it, which stops a call to gh that GitHub never answers when a merge is made with ALLOW_RED_MERGE=1, so this gate is not whole. A library this gate cannot load is not a merge with nothing to check. Reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." >&2
  exit 2
}
if [ -n "$red_override" ]; then
  OVERRIDE_READ_SECONDS="$(brm_num "${BRM_OVERRIDE_READ_SECONDS:-}" 25)"
  [ "$OVERRIDE_READ_SECONDS" -ge 1 ] || OVERRIDE_READ_SECONDS=25
  [ "$READ_DEADLINE" -le "$OVERRIDE_READ_SECONDS" ] || READ_DEADLINE="$OVERRIDE_READ_SECONDS"
  # Defined after gh was looked for on PATH above, which a function of the same name would answer.
  gh() {
    local left=$(( OVERRIDE_READ_SECONDS - SECONDS )) errf
    if [ "$left" -lt 1 ]; then
      echo "gh was not asked: the $OVERRIDE_READ_SECONDS seconds block-red-merge.sh gives its reads under ALLOW_RED_MERGE=1 were spent" >&2
      return 124
    fi
    # Standard error goes by a file, since bounded_run hands back one text for both.
    errf=$(mktemp "${TMPDIR:-/tmp}/brm-gh-err.XXXXXX" 2>/dev/null) || errf=/dev/null
    BRM_GH_ERR="$errf" bounded_run "$left" bash -c 'exec gh "$@" 2>"$BRM_GH_ERR"' gh "$@"
    [ -z "$BOUNDED_OUT" ] || printf '%s\n' "$BOUNDED_OUT"
    [ "$errf" = /dev/null ] || { cat "$errf" >&2; rm -f "$errf"; }
    [ "$BOUNDED_RC" -ne 124 ] || echo "gh did not answer in $left seconds, so block-red-merge.sh stopped it" >&2
    return "$BOUNDED_RC"
  }
fi

# jq alone, with python3 present: the command above WAS readable, so this is known to be a merge,
# and everything left to do is jq's. gh's answer about the checks arrives as JSON and is read with
# jq all the way down, and refuse() builds its own refusal with jq too. A gate that cannot tell a
# green rollup from a red one has to say so rather than fall through the reading and find nothing
# to complain about (claude-config#480, L490).
ps_reader_missing jq && refuse_no_reader "jq is not on PATH" \
  "block-red-merge.sh reads gh's answer about this pull request's checks with it, every field of it, so with jq absent nothing here can tell a green rollup from a red one." \
  "jq"

# The other tool this gate cannot work without, named the same way (claude-config#475). The shared
# library reads which pull request and which repository the merge names with python3, and without
# it both come back empty: this gate then asked gh about whatever pull request the current branch
# resolves to, and a green answer there merged THIS one unjudged. The not found refusal further
# down would have described a pull request nobody could find, which is a true sentence about a
# different fault and sends somebody to name a repository that was never the problem (L11).
mt_reader_missing && deny_unread "Refusing to merge: $(mt_reader_absent_why) Verifying one pull request's checks and merging another is the mistake this gate exists to stop." "$(mt_reader_absent_why)"

# ONE pull request per command (claude-config#1062). Everything below reads the first merge's number,
# repository and directory, so a second merge in the same command, of another pull request or in
# another checkout, landed with nobody having read its checks. This gate asks GitHub about one pull
# request and pins the merge to its head, so it refuses rather than judging each in turn. No
# override lifts it: the second merge's branch would go unread, under merge-line/ or not.
if span_why="$(mt_merge_span_why "$command" "$cwd")"; then
  refuse "Refusing to merge: $span_why"
fi

# A merge through the GitHub API (claude-config#1181): its pull request is named by its endpoint, or
# by a GraphQL node GitHub resolves here, once, in this shell, so every read below takes that answer.
# One that cannot be named is refused: read as the current branch's pull request, another pull
# request's checks would answer for it. No override lifts it: a merge nothing can name has no
# branch to read. Also sets MT_API_ROUTE and MT_API_PIN, which the commit pin at the foot of the
# file reads.
if mt_api_merge_untold "$command"; then
  refuse "Refusing to merge: $MT_API_WHY"
fi
# How this merge is made, in the words a refusal names it by.
case "$MT_API_ROUTE" in
  rest|graphql) merge_route="the GitHub API" ;;
  *) merge_route="gh pr merge" ;;
esac

# The PR number if the command names one; otherwise gh resolves it from the
# current branch, which is also what the merge itself would do.
pr=$(mt_pr_number "$command")

# WHICH repository, resolved the way gh itself resolves it (claude-config#463): the merge's own
# --repo or -R first, then a cd in the command (anywhere the shared reader finds one, not only at
# its head), then the working directory. This gate used to ask gh about the session's folder
# whatever the merge named, so merging danwright32/backstage#26 with --repo from an Ovation session
# was refused as "gh returned nothing", on a pull request whose checks had both passed.
repo_flag="$(mt_repo_flag "$command")"
cd "$(mt_repo_dir "$command" "$cwd")" 2>/dev/null || true

# Landed somewhere that is not a checkout, with MORE THAN ONE below it. The resolver refuses to
# guess between them (claude-config#346), so say which they were: everything after this would
# answer about whichever repository gh happened to resolve, and the generic "gh returned nothing"
# further down is a true sentence about a different fault that sends somebody to check a pull
# request in the wrong project (L11, L521). A merge naming its repository with --repo has nothing
# left to guess, so it is not asked. No override lifts it: with the repository a guess, so is the
# branch.
if [ -z "$repo_flag" ] && [ ! -e ".git" ]; then
  ambiguous=$(mt_checkout_candidates "$PWD" | tr '\n' ' ')
  case "$ambiguous" in
    *" "*" "*)
      refuse "Refusing to merge: $PWD is not a checkout and holds more than one below it ($ambiguous), so nothing here can say which repository this merge is about. Run the merge from inside the one you mean, or put an explicit cd at the head of the command. Guessing is what this gate exists to stop, and picking one of them would look identical afterwards to having read the right one."
      ;;
  esac
fi

# A repo carrying its own commit pinned merge tool must merge through it
# (#711 for PostRoll, agent-onboarding #673).
#
# The rollup read below answers about the pull request, not about a particular
# commit, and it is read a moment BEFORE the merge. Four things slip through
# that gap: an empty answer that reads as green, a superseded run answering for
# a commit nobody judged, a head that moves between the reading and the merge,
# and a green earned against a base that has since moved. A repo's own tool
# knows about those, and pins the merge to the commit it actually judged, so the
# merge either takes that commit or is refused. None of that is worth anything
# if the safe route is merely available, so where one exists it is the only one.
#
# A table rather than a branch per repo, and ONE table rather than one per question.
# It lives in lib/merge-target.sh as MT_MERGE_TOOLS, beside the matcher that decides
# which COMMANDS run these tools, because this gate asking which REPOS carry one is the
# same list read for a different reason. Keeping a second copy here is what produced
# claude-config#351: wait_for_checks.py was named in this file and missing from the
# matcher, so the changelog gate enforced nothing in PET (L41). test-block-red-merge.sh
# scans this file for a tool path of its own, since two copies agreeing is exactly what
# the tests looked like until the day they stopped.
#
# It still earns its place now that EVERY repo pins the merge (#345). The two
# mechanisms cover different halves of the list above: --match-head-commit
# refuses a head that moved, and that is all it does, while these tools also
# WAIT for the checks rather than reading whatever is there, and confirm
# afterwards that the commit landed on the base its checks were run against. So
# this is not the duplicate the paragraph above warns about: a repo carrying one
# of these tools gets the two halves the general pin cannot reach.
#
# Only where a tool exists, so every other project keeps the old gate rather
# than being blocked by a rule about a file it does not have.
#
# A merge whose --repo names a repository OTHER than this checkout's is judged against that
# repository's files, not this folder's, which say nothing about it (claude-config#463). That
# reading needs the account that can see the pull request, so it happens after the lookup below.
local_slug=$(mt_remote_slug)
foreign=""
if [ -n "$repo_flag" ] && \
   [ "$(printf '%s' "$repo_flag" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$local_slug" | tr '[:upper:]' '[:lower:]')" ]; then
  foreign=1
fi
# The rule itself is local_tool_rule, above. In a checkout it is asked here. For a repository named
# with --repo it is asked once the pull request is read, since the tool is looked for on GitHub as
# the account that could see it.
located=1
[ -n "$foreign" ] || { local_tool_rule ""; tool_rule_asked=1; }

# The account gh has ACTIVE cannot necessarily see this repo. Dan runs
# concurrent sessions under different GitHub accounts, and a repo owned by one
# 404s under the other: `gh pr view` then returns nothing, which is
# indistinguishable from a pull request that does not exist, and this gate
# correctly refused to merge blind. Measured 2026-08-30 on nursedexapp/nursedex,
# where it blocked every merge.
#
# So: try the active account, then each other logged-in account, scoping the
# token PER CALL. Never `gh auth switch`, which changes the shared keyring's
# active account and would break whatever other session is using it.
#
# And prove the answer is about THIS repo. The identity comes from the git
# remote, not from gh, because a check whose two sides come from one lookup can
# only confirm that lookup is self-consistent, never that it is correct (L70).
# The hook did not verify this before; an answer about a different repo would
# have been read as this pull request's verdict.
#
# Where the merge names its repository with --repo, THAT is the identity: it comes from the
# command, not from gh, so the answer is still checked against something gh did not supply.
remote_slug="${repo_flag:-$local_slug}"

# What the refusals below name as the place that was searched, and why it was that place, so a
# pull request looked for in the wrong repository is visible as such (claude-config#463). The
# sentences are the library's, shared with the changelog gate, which has the same thing to say
# and would otherwise say it differently (claude-config#470, L613).
searched="$(mt_searched_repo "$repo_flag" "$remote_slug" "$PWD")"
searched_why="$(mt_searched_why "$repo_flag" "$remote_slug" "$PWD")"
pr_label="$(mt_pr_label "$pr")"

# headRefOid comes from the SAME call as the verdict, deliberately: the commit the merge is
# pinned to has to be the commit these checks were read for, and a second lookup could answer
# about a head that had already moved (L70, #345). headRefName is read in it too, for the rule that
# a branch under merge-line/ is never merged (claude-config#4770), so that rule costs no read.
read_view(){
  envelope=$(mt_pr_view "$pr" "number,statusCheckRollup,mergeable,url,headRefOid,headRefName,baseRefName,mergeStateStatus" "$remote_slug" "$repo_flag")
  mt_view_class "$envelope"
}
read_again read_view; view_rc=$?
view_account=""
if [ "$(printf '%s' "$envelope" | jq -r '.found // false' 2>/dev/null)" = "true" ]; then
  rollup=$(printf '%s' "$envelope" | jq -c '.view')
  view_account=$(printf '%s' "$envelope" | jq -r '.account // ""' 2>/dev/null)
else
  rollup=""
  wrong_repo=$(printf '%s' "$envelope" | jq -r '.wrongRepo // ""' 2>/dev/null)
  if [ -n "$wrong_repo" ]; then
    deny_unread "Refusing to merge: the only answer gh gave was about $wrong_repo, not about $remote_slug. Verifying one pull request's checks and merging another is the exact mistake this gate exists to stop. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." \
      "the only answer gh gave was about $wrong_repo, not about $remote_slug."
  fi
  # NOT FOUND is not "could not confirm it is green" (L11). Every account answered that there is no
  # such pull request there, so the fault is where it was looked for, and the remedy is naming the
  # right repository, never the override: offering the override for a pull request that is green
  # somewhere else teaches reaching for it (L36).
  if [ "$(printf '%s' "$envelope" | jq -r '.notFound // false' 2>/dev/null)" = "true" ]; then
    deny_unread "Refusing to merge: no $pr_label was found in $searched under any logged-in account, so there is nothing here to judge. It was looked for there because $searched_why. If it lives in another repository, name that repository with --repo owner/name on the merge, or cd into its checkout before the merge." \
      "no $pr_label was found in $searched under any logged-in account. It was looked for there because $searched_why."
  fi
fi
if [ -z "$rollup" ]; then
  gh_error=$(printf '%s' "$envelope" | jq -r '.error // ""' 2>/dev/null)
  said="$(mt_unanswered_said "$view_rc" "the $pr_label in $searched" "$gh_error")" \
    && deny_unread "Cannot verify CI for this PR: $said. Merging blind is what this gate exists to stop. Deliberate override: ALLOW_RED_MERGE=1 <the same command>." "$said."
  deny_unread "Cannot verify CI for this PR: gh pr view failed for the $pr_label in $searched under every logged-in account${gh_error:+ ($gh_error)}. Check the PR manually, then re-run with ALLOW_RED_MERGE=1 if it is genuinely green." \
    "gh pr view gave no answer about the $pr_label in $searched${gh_error:+ ($gh_error)}."
fi

# The repository the merge names is not this checkout, so its merge tool is read from GitHub. Same
# rule, same override and same wording as above, with the one difference that the tool has to be
# run from a checkout of that repository. Asked under ALLOW_RED_MERGE=1 as it is above, and a
# tool GitHub would not answer about is this rule's to refuse, under its own word: the pull request
# was read, so it is no pull request let through unread.
if [ -n "$foreign" ]; then
  case "$command" in
    *SKIP_MERGE_TOOL=1*) ;;
    *)
      # Each probe asked again on a transient failure, by the same rule as this gate's other reads
      # (claude-config#1096), and read in this shell so what gh said reaches the refusal.
      mt_pinned_tool_remote "$repo_flag" "$view_account" read_again; remote_rc=$?
      remote_tool="$MT_REMOTE_TOOL"
      if [ "$remote_rc" = 0 ]; then
        refuse "$repo_flag merges through its own commit pinned tool ($remote_tool), not through $merge_route. From a checkout of $repo_flag, run: $(mt_pinned_how_for "$remote_tool" "${pr:-}") . It judges the checks against the commit at the head and hands GitHub that commit, and it confirms afterwards that the commit landed on the base its checks were run against. A plain merge skips all of that and looks identical afterwards. Deliberate override: SKIP_MERGE_TOOL=1 <the same command>, which skips this rule only: the merge must still pin its commit."
      elif [ "$remote_rc" != 1 ]; then
        # Anything but 0 (it carries one) and 1 (it carries none) is not knowing, whatever code a
        # later reader adds (#1615): a refused sign in is said as one, and every other refuses below.
        if [ "${MT_SIGNIN_REFUSALS:-0}" -gt 0 ] || [ "${MT_SIGNIN_NOTOKENS:-0}" -gt 0 ]; then
          refuse "Refusing to merge: could not tell whether $repo_flag carries its own commit pinned merge tool ($remote_tool): $(mt_signin_said "$remote_tool in $repo_flag" "$MT_REMOTE_ERR"). Run the merge from a checkout of $repo_flag, where the file can be read from disk. Deliberate override: SKIP_MERGE_TOOL=1 <the same command>."
        fi
        # The probe's own code is not the read's, so the network failing is read from the last read's
        # outcome, which mt_retry_read keeps (#1728).
        if [ "${MT_RETRY_RC:-}" = "$MT_CONNECT_RC" ]; then
          refuse "Refusing to merge: could not tell whether $repo_flag carries its own commit pinned merge tool ($remote_tool): $(mt_connect_said "$remote_tool in $repo_flag" "$MT_REMOTE_ERR"). Run the merge from a checkout of $repo_flag, where the file can be read from disk. Deliberate override: SKIP_MERGE_TOOL=1 <the same command>."
        fi
        refuse "Refusing to merge: could not tell whether $repo_flag carries its own commit pinned merge tool ($remote_tool), because GitHub did not answer that question${MT_REMOTE_ERR:+ (gh said: $MT_REMOTE_ERR)}. Where one exists it is the only way this gate lets that repository merge, so not knowing is not the same as it being absent. Run the merge from a checkout of $repo_flag, where the file can be read from disk. Deliberate override: SKIP_MERGE_TOOL=1 <the same command>."
      fi
      ;;
  esac
fi
tool_rule_asked=1

number=$(printf '%s' "$rollup" | jq -r '.number // "?"')

# A BRANCH UNDER merge-line/ IS NEVER MERGED (claude-config#4770). The merge line keeps the code it
# tests ahead of its turn on branches of that name, each holding other pull requests' code combined,
# so a pull request from one would land code no review or check judged as one change. It has no
# override, ALLOW_RED_MERGE=1 included. merge-when-ready.sh refuses the same at its first look.
head_ref=$(printf '%s' "$rollup" | jq -r '.headRefName // ""' 2>/dev/null)
case "$head_ref" in
  merge-line/*) refuse "Refusing to merge PR #$number: its branch $head_ref is under merge-line/, where the merge line keeps the code it tests ahead of its turn, and a branch there is never merged. Merge the pull requests it was built from instead." ;;
esac
# A view naming no branch left the rule above unchecked. gh did answer, so under the override
# the gate goes on to every rule that answer can be asked, and wherever it then lets the merge by
# it says that this one rule was not checked (let_by). Without the override nothing is said, as
# nothing is said of any other rule that had nothing to refuse.
branch_unread=""
[ -z "$red_override" ] || [ -n "$head_ref" ] || branch_unread=1
let_by() {
  [ -z "$branch_unread" ] || hook_allow_notice "ALLOW_RED_MERGE=1 let this merge through, and one rule it does not lift could not be checked: gh answered about PR #$number and named no branch for it, so whether its branch is under merge-line/, where a branch is never merged, is not known. The rest of gh's answer was judged as any other is." PreToolUse
  exit 0
}

# The repository the pull request is in, read from its own url, which is the one gh just answered
# about, then from what the merge or the folder named. Never from gh's {owner}/{repo} placeholder,
# which is filled in from whatever checkout the call happens to run in (#418). The merge line's rule
# reads it here, and the rules after the checks ask GitHub about it, as the account that could see
# the pull request.
slug=$(printf '%s' "$rollup" | jq -r '.url // ""' 2>/dev/null \
  | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/[0-9]+.*$#\1#p')
[ -n "$slug" ] || slug="$remote_slug"
# The one step remedy both rules hand over, carrying this merge's own method so it merges the same
# way. Only the flags the helper carries are read; anything else is not its to pass on.
#
# Read from the gh pr merge's OWN words, as the shell reads them, in whichever spelling gh takes
# (claude-config#1351): --squash or -s, --merge or -m, --rebase or -r, --delete-branch or -d, short
# ones clustered (-sd), and --flag=true. Searching the whole command text for the long spellings
# dropped every short one, and took a flag out of a --body or out of another command on the line.
# The value after a flag that takes one is skipped, so a body reading "-m" asks for nothing.
# The words are the merge's own as gh finds them (PS__R_TOOL, shell-words.py tool_field): pr's flags
# written in front of merge (gh pr -R o/x merge 7 -s) and every word after merge. Without a reading
# (python3 is refused above; this is a reader that crashed) no flag is read, so the hint names only
# what the helper said, rather than guessing from text that may hold a --body or another command.
want_squash=""; want_merge=""; want_rebase=""; want_delete=""
brm_merge_words(){   # fills brm_words with the words of the gh pr merge this command runs
  local i end w
  brm_words=()
  if ps__read "$command" || [ "$?" -eq 3 ]; then
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      if ps_runs_at gh "$i" pr merge; then
        # tool 0x1d sub 0x1d action 0x1d the words, 0x1f between
        w="${PS__R_TOOL[$i]#*$'\x1d'*$'\x1d'*$'\x1d'}"
        while [ -n "$w" ]; do
          brm_words+=("${w%%$'\x1f'*}")
          case "$w" in *$'\x1f'*) w="${w#*$'\x1f'}" ;; *) w="" ;; esac
        done
        return 0
      fi
      i=$((i + 1))
    done
    return 0
  fi
}
brm_merge_words
brm_skip=""
for w in ${brm_words[@]+"${brm_words[@]}"}; do
  if [ -n "$brm_skip" ]; then brm_skip=""; continue; fi
  case "$w" in
    --) break ;;
    --squash|--squash=true) want_squash=1 ;;
    --merge|--merge=true) want_merge=1 ;;
    --rebase|--rebase=true) want_rebase=1 ;;
    --delete-branch|--delete-branch=true) want_delete=1 ;;
    --body|--body-file|--subject|--repo|--author-email|--match-head-commit) brm_skip=1 ;;
    --*) ;;
    -?*)
      c="${w#-}"
      while [ -n "$c" ]; do
        case "${c:0:1}" in
          s) want_squash=1 ;;
          m) want_merge=1 ;;
          r) want_rebase=1 ;;
          d) want_delete=1 ;;
          # A flag taking a value takes the rest of the cluster, or the next word when it ends it.
          b|F|t|R|A) [ "${#c}" -eq 1 ] && brm_skip=1; break ;;
          *) break ;;
        esac
        c="${c:1}"
      done ;;
  esac
done
# The helper never hands gh --delete-branch (it deletes the branch itself, after moving the pull
# requests stacked on it, claude-config#1337), so the merge it asks about here cannot show that it
# was asked to delete. It says so in MWR_DELETE_BRANCH=1 when it runs this gate, and the hint carries
# the flag, or following it exactly merges and leaves the branch on GitHub (claude-config#1351).
[ "${MWR_DELETE_BRANCH:-}" = 1 ] && want_delete=1
helper_flags="${want_squash:+ --squash}${want_merge:+ --merge}${want_rebase:+ --rebase}${want_delete:+ --delete-branch}"
helper_cmd="bash ~/.claude/hooks/lib/merge-when-ready.sh $number${slug:+ --repo $slug}$helper_flags"
line_rule "$slug" "$number" "$helper_cmd"

# THE RULES ABOUT THE PULL REQUEST'S OWN CHECKS, which ALLOW_RED_MERGE=1 lifts and no other word
# does. They are a function so that the first one the override lifts ends them all: each refusal
# is check_deny and then a return, and the gate goes on to the rules after the checks, as it does
# for a green pull request. Under the override one thing is still read here, whether the
# repository has anything that could have judged the pull request, because where it has nothing
# there is no verdict and the merge leaves as it does without the override (nothing_to_judge).
nothing_to_judge() {  # leaves the gate, unless a rule about the checks was lifted on the way here
  [ -n "$checks_lifted" ] || let_by
}
judge_rollup() {
  # CheckRun entries report .conclusion; older StatusContext entries report .state.
  #
  # ONE VERDICT PER CHECK, taken from its NEWEST run (#382, L179), by lib/merge-read.sh's
  # mt_check_verdicts, which holds the reasoning and every way the ordering fails closed. The merge
  # helper judges a head by the same function before updating it (claude-config#4604).
  verdicts=$(printf '%s' "$rollup" | mt_check_verdicts)

  total=$(printf '%s' "$verdicts" | jq 'length')
  # A verdict read that failed leaves no count, and this gate runs without -e, so anything but a whole
  # number is not knowing the checks, never a pull request with none (claude-config#4604).
  case "$total" in
    ''|*[!0-9]*) check_deny "Refusing to merge PR #$number: could not read its checks into one verdict each (the read gave '${total:0:80}'), so whether they are green is unknown. Ask again in a moment; if it repeats, reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."; return 0 ;;
  esac

  # NO checks at all has two very different causes and they must not share an answer
  # (claude-config#131, L11).
  #
  # The benign one is a repo with no CI: nothing can be red, and blocking would make every such
  # repo unmergeable. That is what this used to assume for every empty answer.
  #
  # The dangerous one is a pull request whose checks were never SCHEDULED. A branch that conflicts
  # with its base has no merge commit for GitHub to build, so the workflow never starts and the
  # rollup comes back empty, identical to the benign case. This gate would then merge a pull request
  # whose tests never ran, which is the one thing it exists to prevent. Measured on 2026-08-21:
  # PR #130 sat with no checks for twenty minutes and `gh pr checks` said only "no checks reported",
  # which reads exactly like a queue that has not started.
  if [ "$total" = "0" ]; then
    mergeable=$(printf '%s' "$rollup" | jq -r '.mergeable // ""')
    if [ "$mergeable" = "CONFLICTING" ]; then
      check_deny "PR #$number has NO checks because it conflicts with its base branch. GitHub cannot build a merge commit for a conflicting branch, so it never scheduled the tests, and an empty check list looks exactly like a queue that has not started yet. Rebase onto the base branch (or merge the base into it) and the tests will run. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
      return 0
    fi

    # Not a conflict. Does this repo have anything that WOULD have checked a pull request? If it
    # does, the absence of checks is unexplained, and merging on an unexplained absence is merging
    # blind. If it does not, an empty answer is the honest one and the merge goes through.
    #
    # UNKNOWN is deliberately not treated as either: GitHub answers that while it is still working
    # the mergeability out, so it is evidence of nothing and this question decides instead.
    #
    # A repository named with --repo that is not this checkout has its workflows on GitHub, not in
    # this folder, whose workflows say nothing about it (claude-config#463). With none at all there is
    # nothing that could be red. With some, whether they run on pull requests cannot be read from
    # here, so the unexplained absence refuses, as it does below; and not knowing refuses too.
    if [ -n "$foreign" ]; then
      read_workflows(){ mt_remote_path "$repo_flag" ".github/workflows" "$view_account"; }
      read_again read_workflows; workflows_rc=$?
      case "$MT_REMOTE_STATE" in
        absent) nothing_to_judge ;;
        present)
          check_deny "PR #$number has NO checks at all, but $repo_flag has workflows (.github/workflows), and from here the gate cannot read whether they run on pull requests, so something may have stopped them being scheduled: a workflow that will not parse, Actions disabled, or a run that never started. Run the merge from a checkout of $repo_flag, where its workflows can be read, or find out which before merging, because an empty check list is indistinguishable from a green one. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
          return 0 ;;
        *)
          said="$(mt_unanswered_said "$workflows_rc" "whether $repo_flag has any workflows" "$MT_REMOTE_ERR")" \
            && { check_deny "PR #$number has NO checks at all, and whether $repo_flag has any workflows is unknown, so an empty check list cannot be told from one that was never scheduled: $said. Run the merge from a checkout of $repo_flag, where its workflows can be read. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."; return 0; }
          check_deny "PR #$number has NO checks at all, and GitHub did not answer whether $repo_flag has any workflows${MT_REMOTE_ERR:+ (gh said: $MT_REMOTE_ERR)}, so an empty check list cannot be told from one that was never scheduled. Run the merge from a checkout of $repo_flag, where its workflows can be read. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
          return 0 ;;
      esac
    fi
    pr_ci=""
    for wf in .github/workflows/*.yml .github/workflows/*.yaml; do
      [ -f "$wf" ] || continue
      grep -qE '^[[:space:]]*pull_request(_target)?:' "$wf" && { pr_ci="$wf"; break; }
    done
    if [ -n "$pr_ci" ]; then
      check_deny "PR #$number has NO checks at all, but this repo runs $pr_ci on pull requests, so something stopped them being scheduled: a workflow that will not parse, Actions disabled, or a run that never started. Find out which before merging, because an empty check list is indistinguishable from a green one here. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
      return 0
    fi
    nothing_to_judge   # no CI that runs on pull requests: nothing can be red
  fi

  bad=$(printf '%s' "$verdicts" | jq -r '[.[] | select(.result | IN("SUCCESS","NEUTRAL","SKIPPED") | not)] | map("\(.name)=\(if .result == "" then "PENDING" else .result end)") | join(", ")')

  if [ -n "$bad" ]; then
    check_deny "PR #$number is not green: $bad. Wait for it, or fix it. This gate exists because a red run was merged on 2026-07-28 by misreading the output. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
    return 0
  fi

  # A WORKFLOW THAT SKIPPED EVERY JOB (claude-config#5018). SKIPPED passes above because a skipped
  # job beside jobs of its workflow that ran is that workflow working as written. A workflow that
  # ran none of its jobs tested nothing, and GitHub counts each of them as passing, so it is
  # refused here (lib/merge-read.sh's mt_skipped_said holds the reasoning). A skipped job the rule
  # cannot place in a workflow, or a read of it that fails, is not knowing, and refuses.
  ran_nothing=$(printf '%s' "$verdicts" | mt_skipped_said 2>/dev/null) && skipped_rc=0 || skipped_rc=$?
  if [ "$skipped_rc" -eq 3 ]; then
    case "$ran_nothing" in *", "*) unplaced="checks $ran_nothing, so which workflow skipped them" ;; *) unplaced="check $ran_nothing, so which workflow skipped it" ;; esac
    check_deny "Refusing to merge PR #$number: GitHub's answer names no workflow for the skipped $unplaced, and whether it ran any job on this head, could not be read. A head nothing is known to have tested is not green. Ask again in a moment; if it repeats, read the pull request's checks on GitHub. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
    return 0
  fi
  if [ "$skipped_rc" -ne 0 ]; then
    check_deny "Refusing to merge PR #$number: could not read from its checks whether a workflow skipped every job on its head, so whether anything tested it is unknown. Ask again in a moment; if it repeats, reinstall the hooks with claude-sync pull. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
    return 0
  fi
  [ -n "$ran_nothing" ] && check_deny "PR #$number is not green: $ran_nothing, and a workflow that ran none of its jobs tested nothing on this head. GitHub counts a skipped job as passing, which is right only beside jobs of the same workflow that ran. It needs a run of that workflow that runs them, and merge-when-ready.sh waits for one: a workflow that skips a draft's jobs runs them once the pull request is marked ready, where it is written to start on that. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
  return 0
}
judge_rollup

# GREEN. Now pin the merge to the commit that reading was ABOUT (#345).
#
# Everything above answers about the pull request rather than about a commit, and it is read a
# moment BEFORE the merge runs. A push landing in that gap is merged unjudged, and afterwards it
# is indistinguishable from a merge that was judged (L179). Until now the only repos protected
# were the two carrying their own pinned merge tool, which is a script per repo for a rule that
# applies to all of them.
#
# gh pr merge takes --match-head-commit, and GitHub refuses the merge when the head has moved, so
# every repo gets that protection from one flag. A merge through the GitHub API carries the same pin
# in its own words (claude-config#1181): the REST merge endpoint's `sha` parameter, and the GraphQL
# mutation's `expectedHeadOid`, each refused by GitHub when the head has moved.
#
# Reached on a POSITIVE green reading, deliberately: the empty-rollup paths above exit before
# this, because the pin protects a VERDICT and there is no verdict in a repo with no CI. Requiring
# it there would block those repos for a reason that does not apply to them (L615, L324).
#
# And reached under ALLOW_RED_MERGE=1, whether or not a rule about the checks needed lifting
# (claude-config#4867): that word lets the merge past its checks, and a merge let past them still
# lands the commit somebody looked at, on the base it was looked at against. Under it the checks
# were not judged to the end (the workflow runs are not read), so what the two rules below say
# about the checks is one of two things, and never that a pull request nothing found green is
# green.
head_sha=$(printf '%s' "$rollup" | jq -r '.headRefOid // ""' 2>/dev/null)
if [ -n "$red_override" ]; then
  said_green="ALLOW_RED_MERGE=1 let PR #$number past the rules about its checks, and it lifts no other rule:"
  said_reads_green="$said_green"
  said_green_at="$said_green its head is $head_sha, and"
  still_due="the merge must still pin its commit"
  see_head="Check which commit is at the head"
else
  said_green="PR #$number is green, but"
  said_reads_green="PR #$number reads green, but"
  said_green_at="PR #$number is green at $head_sha, but"
  still_due="the checks must still be green and the merge must still pin its commit"
  see_head="Check which commit is at the head and that its checks are the green ones"
fi

gh_as_viewer(){   # gh, as the account that could see the pull request when that was not the active one
  local tok=""
  [ -n "$view_account" ] && tok=$(gh auth token -u "$view_account" 2>/dev/null)
  if [ -n "$tok" ]; then GH_TOKEN="$tok" gh "$@"; else gh "$@"; fi
}

# GREEN SO FAR IS NOT GREEN (claude-config#1087). The rollup lists the checks that have REGISTERED on
# the head, and a workflow run can exist for minutes before any of its jobs does. On 2026-10-12 Slate
# #3645 was merged on one check, a green one from a separate fast workflow, while its CI run had been
# waiting on a concurrency group for a minute with no jobs yet: every check that had reported was
# green, and this gate agreed (L98). So the runs GitHub has created for the head are read too, and any
# that has not finished refuses, by whatever name its checks will carry: nothing here knows any
# repository's check names.
#
# Fails CLOSED: a runs read that never answers, or answers with something that is not the list,
# refuses in its own words, because not knowing whether CI is still to come is not knowing it is not
# (L42). A repository with no Actions answers with an empty list, which is nothing to wait for.
#
# A rollup that named no head commit has no runs to ask about, and is not asked: the up to date rule
# and the pin below each refuse a head they cannot name, unless both their overrides are given.
#
# A rule about the checks, so ALLOW_RED_MERGE=1 lifts it, and under that word the runs are not
# read at all: no answer about them could change what this gate does, and the read would spend
# the time the override's reads share, which the comparison below needs.
if [ -n "$head_sha" ] && [ -z "$red_override" ]; then
  [ -z "$slug" ] && check_deny "Refusing to merge: nothing here could name the repository PR #$number is in (gh reported no url for it, the merge names none with --repo, and this folder has no GitHub remote), so nothing could read whether CI is still to report on its head ${head_sha:0:7}. Name the repository with --repo owner/name on the merge. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
  read_runs(){ mt_unfinished_runs "$slug" "$head_sha" "$view_account"; }
  read_again read_runs; runs_rc=$?
  if said="$(mt_unanswered_said "$runs_rc" "which workflow runs GitHub has for PR #$number's head ${head_sha:0:7} in $slug" "$MT_RUNS_ERR")"; then
    check_deny "Refusing to merge: $said, so nothing here can tell whether CI is still to report on it. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
  fi
  if [ "$runs_rc" -ne 0 ]; then
    check_deny "Refusing to merge: could not read which workflow runs GitHub has for PR #$number's head ${head_sha:0:7} in $slug (${MT_RUNS_ERR:-no answer}), so nothing here can tell whether CI is still to report on it. Not knowing is not the same as nothing being left to run: the checks reported so far may be a fast few, with the rest not registered yet. Re-run once GitHub answers. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
  fi
  if [ -n "$MT_RUNS_PENDING" ]; then
    check_deny "PR #$number is not green yet: every check that has reported on its head ${head_sha:0:7} is green, but GitHub has workflow runs for that head that have not finished: $MT_RUNS_PENDING. Their checks have not all registered, so the green so far is about part of the head's CI, which is how Slate #3645 was merged before its CI ran (claude-config#1087). Wait for them, or have it done in the background from a checkout of the repository: $helper_cmd . It waits for those runs and the lessons review, then merges only that head. Deliberate override: ALLOW_RED_MERGE=1 <the same command>."
  fi
fi

# UP TO DATE WITH THE BASE (#766). Green is a verdict on the head commit as it was built, which is
# on top of whatever base the branch was cut from. If the base has moved since, the combination main
# will hold after this merge was never tested: on 2026-10-04 slate #3237 was green, was
# branched before #3231 landed, merged after it, and turned main red (L85). So the head must CONTAIN
# the base branch's current tip, and with the green rollup above and the commit pin below, a merge
# then always lands a combination that was tested.
#
# Asked of GitHub's compare endpoint, BASE...HEAD, rather than of a local fetch, because this gate
# runs from worktrees, from /private/tmp and for repositories named with --repo that are not checked
# out here at all, and the answer has to be about the repository the pull request is in. behind_by is
# the number of commits on the base that the head does not have, so zero is up to date, whatever the
# base branch is called: it is the pull request's own base by name, never an assumed main.
#
# The repository is read from the pull request's own url, which is the one gh just answered about,
# then from what the merge or the folder named. Never from gh's {owner}/{repo} placeholder, which is
# filled in from whatever checkout the call happens to run in (#418): with no repository to name,
# this rule refuses rather than asking about one it cannot. Asked as the account that could see the
# pull request, for the same reason the view was.
#
# GitHub's mergeStateStatus is a second signal and only ever adds a refusal: BEHIND refuses even
# where the comparison read clean, while UNKNOWN, which GitHub answers while it is still working
# mergeability out, is evidence of nothing and leaves the comparison to decide.
#
# Fails CLOSED: a comparison gh could not make, or one that came back without a readable status and
# distance, refuses in its own words rather than reading as up to date (L42, L11).
#
# Reached on a positive green reading, like the pin, so a repository with no checks is not even
# asked: there is no verdict there to have been earned against an old base (L615). And reached
# under ALLOW_RED_MERGE=1, which does not lift this rule: its own word is the one read here.
case "$command" in
  *ALLOW_BEHIND_MERGE=1*) ;;
  *)
    base_ref=$(printf '%s' "$rollup" | jq -r '.baseRefName // ""' 2>/dev/null)
    merge_state=$(printf '%s' "$rollup" | jq -r '.mergeStateStatus // ""' 2>/dev/null)
    update_cmd="gh pr update-branch $number${slug:+ --repo $slug}"
    behind_override="Deliberate override: ALLOW_BEHIND_MERGE=1 <the same command>, which skips this rule only: $still_due."

    [ -z "$base_ref" ] && refuse "Refusing to merge: gh did not report which base branch PR #$number merges into, so nothing here could read that branch's current tip or tell whether the head contains it. A green verdict earned against an older base says nothing about what main will hold after the merge. Check the pull request's base, then re-run. $behind_override"
    [ -z "$head_sha" ] && refuse "Refusing to merge: $said_reads_green gh did not report its head commit, so nothing here could tell whether that head contains the current tip of $base_ref. Check which commit is at the head, then re-run. $behind_override"

    [ -z "$slug" ] && refuse "Refusing to merge: nothing here could name the repository PR #$number is in (gh reported no url for it, the merge names none with --repo, and this folder has no GitHub remote), so nothing could read the current tip of its base branch $base_ref or tell whether the head contains it. Name the repository with --repo owner/name on the merge. $behind_override"
    # A comparison gh could not make is asked again only when what it printed names the transport or
    # GitHub's server (#1081); its readable answer is judged below whatever came back.
    read_compare(){
      local errf errs
      errf=$(mktemp "${TMPDIR:-/tmp}/brm-compare.XXXXXX" 2>/dev/null) || errf=/dev/null
      compare=$(gh_as_viewer api "repos/$slug/compare/$base_ref...$head_sha?per_page=1" 2>"$errf"); compare_rc=$?
      errs=$(cat "$errf" 2>/dev/null)
      compare_why=$(awk 'NF { print; exit }' "$errf" 2>/dev/null)
      [ "$errf" != /dev/null ] && rm -f "$errf"
      [ "$compare_rc" -eq 0 ] && return 0
      mt_gh_read_class "$errs" "$view_account"
    }
    read_again read_compare; compare_read_rc=$?
    if [ "$compare_rc" != 0 ] && said="$(mt_unanswered_said "$compare_read_rc" "whether PR #$number contains the current tip of its base branch $base_ref${slug:+ in $slug}" "$compare_why")"; then
      refuse "Refusing to merge: $said. Not knowing is not the same as being up to date. $behind_override"
    fi

    compare_status=$(printf '%s' "$compare" | jq -r '.status // ""' 2>/dev/null)
    behind_by=$(printf '%s' "$compare" | jq -r '.behind_by // ""' 2>/dev/null)
    case "$behind_by" in ''|*[!0-9]*) behind_by="" ;; esac
    case "$compare_status" in ahead|identical|behind|diverged) ;; *) behind_by="" ;; esac
    if [ "$compare_rc" != 0 ] || [ -z "$behind_by" ]; then
      refuse "Refusing to merge: could not read whether PR #$number contains the current tip of its base branch $base_ref${slug:+ in $slug}, because GitHub's comparison of the two did not answer with a status and a distance this could read${compare_why:+ ($compare_why)}. Not knowing is not the same as being up to date: a green verdict earned against an older base says nothing about what $base_ref will hold after the merge. Re-run once GitHub answers. $behind_override"
    fi

    if [ "$behind_by" != 0 ] || [ "$merge_state" = "BEHIND" ]; then
      if [ "$behind_by" = 0 ]; then
        distance="GitHub reports it BEHIND $base_ref"
      elif [ "$behind_by" = 1 ]; then
        distance="it is 1 commit behind $base_ref"
      else
        distance="it is $behind_by commits behind $base_ref"
      fi
      refuse "$said_green its head does not contain the current tip of its base branch: $distance. Its checks were earned against an older base, so the combination $base_ref would hold after this merge has never been tested, which is how two green pull requests turn main red (L85). Run: $update_cmd , then wait for the new checks on the updated head to go green, and merge that head. Or do all of that in one step, in the background, from a checkout of the repository: $helper_cmd . It updates the branch, waits for the new head's checks and lessons review, asks this gate and the review gate about the exact pinned merge, and merges only that head (claude-config#851). $behind_override"
    fi
    ;;
esac

case "$command" in
  *ALLOW_UNPINNED_MERGE=1*) let_by ;;
esac

# THE COMMIT PIN. Its own word is the one read above, and ALLOW_RED_MERGE=1 does not lift it.
#
# Green, but gh did not say which commit it was green FOR. Fails closed, in its own words: telling
# somebody to add a flag whose value nothing here can supply is a refusal that cannot be cleared
# by the remedy it names (L11, L109).
[ -z "$head_sha" ] && refuse "$said_reads_green gh did not report its head commit, so this merge cannot be pinned to the commit those checks were actually run for. A rollup is about the pull request, not about a commit, and it is read a moment before the merge: without the pin, a push landing in between is merged unjudged and looks identical afterwards. $see_head, then merge with ALLOW_UNPINNED_MERGE=1 <the same command>."

# The commit this merge pins, read by lib/merge-target.sh's mt_merge_pin, which holds the reasoning
# (#382, claude-config#1181): only the gh pr merge invocation's own words count, or the API call's.
# The verification merge check reads the same answer (claude-config#1529), so a flag after a pipe
# pins nothing for either gate (L613).
mt_merge_pin "$command"
bounds="$MT_PIN_BOUNDS"
inv_end="$MT_PIN_INV_END"
pinned_sha="$MT_PIN_SHA"

if [ -z "$pinned_sha" ]; then
  # The flag goes on the gh invocation itself, before any pipe, redirection or later command, so the
  # command handed back is the one that actually pins. Where the invocation could not be found, say
  # where the flag belongs rather than guess at a line that could hand it to something else.
  if [ "$MT_API_ROUTE" = rest ]; then
    suggestion="Add -f sha=$head_sha to the API call itself, which GitHub's merge endpoint takes as the head the pull request must still have."
  elif [ "$MT_API_ROUTE" = graphql ]; then
    suggestion="Add expectedHeadOid: \"$head_sha\" to the mutation's input, which GitHub takes as the head the pull request must still have."
  elif [ -n "$bounds" ]; then
    suggestion="Run: ${command:0:$inv_end} --match-head-commit $head_sha${command:$inv_end} ."
  else
    suggestion="Add --match-head-commit $head_sha to the gh pr merge invocation itself, before any pipe, redirection or following command."
  fi
  refuse "$said_green_at the merge does not pin that commit. The rollup just read is about the pull request, not about a commit, so a push landing between this reading and the merge would be merged unjudged and would look identical afterwards. $suggestion GitHub refuses the merge if the head has moved. A flag after a pipe or in a later command pins nothing, so it does not count. Deliberate override: ALLOW_UNPINNED_MERGE=1 <the same command>."
fi

# Pinned to something else is worse than unpinned, not better: it hands GitHub a commit nothing
# here judged while reading as the careful route.
if [ "$(printf '%s' "$pinned_sha" | tr 'A-F' 'a-f')" != "$(printf '%s' "$head_sha" | tr 'A-F' 'a-f')" ]; then
  refuse "$said_green_at this merge pins $pinned_sha, which is a different commit and not the one these checks were read for. Merging it would land a commit nothing judged, by the route that is supposed to prevent exactly that. Pin $head_sha instead, or re-read the checks if the head has genuinely moved. Deliberate override: ALLOW_UNPINNED_MERGE=1 <the same command>."
fi

let_by
