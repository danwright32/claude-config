#!/usr/bin/env bash
# merge-gates.sh: the merge gates, listed and asked from outside a hook (claude-config#4485).
# Source it; it loads lib/merge-first-words.sh from its own folder and returns 1, defining
# nothing, when that file does not load.
#
# A merge gate is a hook the hooks block registers on Bash, before the call, whose file asks the
# reader whether a command merges (mt_runs_merge or mt_is_pr_merge). The gates read a merge out of
# a Bash command, so a gh that a program starts (make, python, npm, a Monitor's shell) is a merge
# none of them is handed. bin/gh, the guard first on a session's PATH, asks them here with the
# call written as the command a session would have typed, so each rule is judged by the gate that
# owns it and by nothing else.
#
#   mg_gate_files SETTINGS HOOKS   prints every merge gate's file name, sorted, one a line, listed
#                                  from the hooks block in SETTINGS and the files in HOOKS.
#   mg_gh_text ARG...              sets MG_TEXT to the gh call as a command: the words that say
#                                  what a typed merge is about and that this call's environment
#                                  holds (see mg_gh_text), then gh, then each argument as one
#                                  word. MG_SHOWN is that text for a message, with each of those
#                                  words named and what it holds left out. MG_IGNORED names the
#                                  override words the environment holds, which are in neither.
#   mg_ask_once GATE COMMAND DIR   hands the gate file GATE a hook payload for COMMAND run in DIR.
#                                  Returns 0 when it allows the call, with what it wanted read in
#                                  MG_CONTEXT, and 1 when it refuses or asks, with its message in
#                                  MG_REASON.
#   mg_ask GATE COMMAND DIR        the same, asking again a gate that ran out of its own time.
#   mg_gh_judge ARG...           the guard's question about one gh call. Returns 0 when the call
#                                  is no merge, or every merge gate allows it, and 1, with the
#                                  refusal on stderr, when a gate refuses it or when the gates
#                                  could not be asked. It reads nothing from standard input. The
#                                  gates asked are the ones in the hooks folder this file's own
#                                  folder sits in, listed from the settings file beside that.
#
# The reader is loaded only for a call that both filters send on: the first filter every merge gate
# asks (mfw_may_merge), and mg__gh_could_merge, which is about gh's own arguments. Every other gh
# call costs writing the call as text (mg_gh_text, which reads the names of the exported
# variables) and those two filters, which is what keeps it fast.

_MG_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MG_LIB" != "${BASH_SOURCE[0]}" ] || _MG_LIB=.
# shellcheck source=merge-first-words.sh
{ . "$_MG_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || return 1

mg_gate_files() {  # $1 = the settings file holding the hooks block, $2 = the hooks folder
  jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | .command' "$1" 2>/dev/null \
    | sed 's#.*/##' | sort -u | while IFS= read -r h; do
        [ -f "$2/$h" ] && grep -Eq 'mt_runs_merge|mt_is_pr_merge' "$2/$h" && printf '%s\n' "$h"
      done
  return 0
}

mg__word() {  # $1 = one word ; sets MG_WORD to it as a shell writes one word
  local sq="'" esc="'\\''"
  case "$1" in
    ''|*[!A-Za-z0-9_@%+=:,./-]*) MG_WORD="$sq${1//$sq/$esc}$sq" ;;
    *) MG_WORD="$1" ;;
  esac
}

# An override word: one a gate reads as leave to pass what it would refuse (ALLOW_RED_MERGE=1 and
# the like). In the environment of a gh call it is no override to the guard, because the
# environment is where a program puts it, and an override is given on a command a session types,
# where a hook reads it and the person sees it. The merge helper's own words (MWR_*) are not
# listed: the guard reads none and writes none into the command, and the ones a gate's libraries
# read from the environment say where state is kept, which a suite sets to stay out of the real
# folders, so taking them away would send a gate there.
mg__override_name() {  # $1 = a variable's name
  case "$1" in ALLOW_*|SKIP_*) return 0 ;; esac
  return 1
}

# A gate reads the lessons review's read key and the folders git is pointed at from the words of
# the command, where a typed merge carries them as assignments in front. A gh a program starts has
# them only in its environment, so each one this call's environment holds is written in front of
# gh, as typing it would have. GH_REPO and GH_HOST are written the same way because they change
# which pull request gh acts on. An override word is never written: the gates judge the merge with
# none, and MG_IGNORED names the ones found so a refusal can say they were left out. MG_SHOWN is
# MG_TEXT for a message: it names each word written and leaves out what it holds, because a
# refusal is printed on the stderr of whatever program ran gh, and that may be kept in a log.
mg_gh_text() {  # gh's arguments ; sets MG_TEXT, MG_SHOWN and MG_IGNORED
  local name a
  MG_TEXT=""; MG_SHOWN=""; MG_IGNORED=""
  for name in $(compgen -e); do
    if mg__override_name "$name"; then MG_IGNORED="${MG_IGNORED:+$MG_IGNORED }$name"; continue; fi
    case "$name" in
      PR_REVIEW_READ|GIT_DIR|GIT_WORK_TREE|GH_REPO|GH_HOST)
        mg__word "${!name}"; MG_TEXT="$MG_TEXT$name=$MG_WORD "; MG_SHOWN="$MG_SHOWN$name=<from the environment> " ;;
    esac
  done
  MG_TEXT="${MG_TEXT}gh"; MG_SHOWN="${MG_SHOWN}gh"
  for a in "$@"; do mg__word "$a"; MG_TEXT="$MG_TEXT $MG_WORD"; MG_SHOWN="$MG_SHOWN $MG_WORD"; done
}

mg__json() {  # $1 = a text ; prints it as a JSON string
  if command -v jq >/dev/null 2>&1; then jq -n --arg s "$1" '$s'
  else printf '%s' "$1" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.buffer.read().decode("utf-8", "replace")))'
  fi
}

# Asked here a gate runs under no hook timeout, so it is handed the longer read budget a gate
# keeps for that case (mt_gate_read_budget in lib/merge-read.sh). 90 is a setting, not a
# measurement, and a caller's own MT_GATE_READ_BUDGET_SECONDS wins.
MG_READ_BUDGET_SECONDS=90

mg_ask_once() {  # $1 = the gate's file, $2 = command text, $3 = the directory it runs in
  local c d out rc decision name drop=()
  MG_REASON=""; MG_CONTEXT=""
  c="$(mg__json "$2")" && d="$(mg__json "$3")" && [ -n "$c" ] && [ -n "$d" ] || {
    MG_REASON="neither jq nor python3 could write the hook payload ${1##*/} reads, so it was not asked."
    return 1
  }
  # The gate runs with no override word in its environment either, so one that came to read such
  # a word from there would still be handed none.
  for name in $(compgen -e); do
    if mg__override_name "$name"; then drop+=(-u "$name"); fi
  done
  out="$(printf '{"session_id":"gh-on-path","cwd":%s,"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":%s}}' "$d" "$c" \
    | env ${drop[@]+"${drop[@]}"} MG_ASKING=1 MT_GATE_READ_BUDGET_SECONDS="${MT_GATE_READ_BUDGET_SECONDS:-$MG_READ_BUDGET_SECONDS}" bash "$1" 2>&1)"; rc=$?
  # A decision is read off the gate's words as well as through jq: what a gate wrote to stderr
  # stands beside its JSON here, and jq reads none of a text that is not all JSON.
  decision='"permissionDecision"[[:space:]]*:[[:space:]]*"(deny|ask)"'
  if [ "$rc" -ne 0 ] || [[ "$out" =~ $decision ]]; then
    MG_REASON="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)"
    [ -n "$MG_REASON" ] || MG_REASON="$out"
    [ -n "$MG_REASON" ] || MG_REASON="${1##*/} exited $rc and said nothing."
    return 1
  fi
  MG_CONTEXT="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
  return 0
}

# A gate that ran out of its own read budget decided nothing, and under load one does, so it is
# asked again: MG_GATE_TIMEOUT_TRIES (4) asks in all, MG_GATE_TIMEOUT_RETRY_SECONDS (30) apart,
# the policy the merge helper keeps for the same gates. Both are settings, not measurements. Any
# other refusal is a decision and is not asked again. The sentence is the one the gates build as
# BUDGET_SPENT.
mg__whole() {  # $1 = a value, $2 = what to use when it is not a whole number
  case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac
}
mg_ask() {  # as mg_ask_once ; each ask again is said on stderr
  local tries gap ask=1
  tries="$(mg__whole "${MG_GATE_TIMEOUT_TRIES:-}" 4)"; [ "$tries" -ge 1 ] || tries=1
  gap="$(mg__whole "${MG_GATE_TIMEOUT_RETRY_SECONDS:-}" 30)"
  while :; do
    mg_ask_once "$@" && return 0
    case "$MG_REASON" in *"read budget of "*" seconds was spent"*) ;; *) return 1 ;; esac
    if [ "$ask" -ge "$tries" ]; then
      [ "$ask" -le 1 ] || MG_REASON="$MG_REASON (it ran out of its own time on each of $ask asks, $gap seconds apart)"
      return 1
    fi
    printf '%s\n' "gh: ${1##*/} ran out of its own time and decided nothing about this merge (ask $ask of $tries); asking it again in $gap seconds." >&2
    [ "$gap" -eq 0 ] || sleep "$gap"
    ask=$((ask + 1))
  done
}

# gh runs a command only when the command's name is a whole argument of its own, and one gh call
# merges a pull request only as `gh pr merge` or through `gh api`. So a call with neither word
# among its arguments merges nothing, whatever else they name (a field called mergeable, a search
# for the word), and the reader is not loaded for it. This reads the arguments gh is handed, never
# a command's text, so it holds wherever gh's flags stand. A name gh does not know (an alias, an
# extension) is not read here, as the reader does not read one either.
mg__gh_could_merge() {  # gh's arguments
  local a
  for a in "$@"; do
    case "$a" in merge|api) return 0 ;; esac
  done
  return 1
}

mg__refuse() {  # $1 = the sentence
  printf '%s\n' "gh: this merge was not sent to GitHub. $1" >&2
  return 1
}

mg_gh_judge() {  # gh's arguments
  local hooks settings gates gate why left=""
  mg_gh_text "$@"
  mfw_may_merge "$MG_TEXT" || return 0
  mg__gh_could_merge "$@" || return 0

  # shellcheck source=merge-target.sh
  { . "$_MG_LIB/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; } || {
    mg__refuse "The guard on gh could not load $_MG_LIB/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, which reads whether a command merges a pull request, so whether this call merges one was not read and no merge gate was asked. A library that cannot load is not a call with nothing to check. Reinstall the hooks with claude-sync pull."
    return 1
  }
  mt_runs_merge "$MG_TEXT" "$PWD" || return 0

  # A gate's own gh calls come back through the guard. One that merges would ask the gates again
  # from inside a gate, without end.
  if [ -n "${MG_ASKING:-}" ]; then
    mg__refuse "A merge gate ran this merge itself while it was being asked about another, and a gate only reads."
    return 1
  fi

  hooks="$(cd "$_MG_LIB/.." 2>/dev/null && pwd)" || hooks=""
  # shellcheck source=settings-file.sh
  [ -n "$hooks" ] && . "$_MG_LIB/settings-file.sh" 2>/dev/null && settings="$(hook_settings_file "${hooks%/*}")" || settings=""
  gates=""
  [ -z "$settings" ] || gates="$(mg_gate_files "$settings" "$hooks")"
  if [ -z "$gates" ]; then
    why="there is no settings file beside $hooks"
    [ -z "$settings" ] || why="the hooks block in $settings lists none whose file is in $hooks, or jq could not read it"
    mg__refuse "The guard on gh found no merge gate to ask: $why. A merge nothing judged is not a merge every gate allowed. Reinstall the hooks with claude-sync pull."
    return 1
  fi
  while IFS= read -r gate; do
    [ -n "$gate" ] || continue
    if ! mg_ask "$hooks/$gate" "$MG_TEXT" "$PWD"; then
      [ -z "$MG_IGNORED" ] || left="
The guard found these override words in the environment and left out each one: $MG_IGNORED. A gate asked by the guard is handed no override, because a word in the environment may be one a program set, and the guard cannot tell that from one a session typed."
      mg__refuse "$gate, one of the merge gates the guard on gh asks before a merge a program runs, refused it (claude-config#4485). It read the call as: $MG_SHOWN
$MG_REASON$left"
      return 1
    fi
    [ -z "$MG_CONTEXT" ] || printf '%s\n' "gh: $gate allows the merge and says: $MG_CONTEXT" >&2
  done <<MG_GATES
$gates
MG_GATES
  return 0
}
