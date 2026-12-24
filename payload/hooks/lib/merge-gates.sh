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
#   mg_merge_hook_files SETTINGS HOOKS   prints the file name of every hook the block registers,
#                                  on any event and any tool, whose file asks the reader the
#                                  same question: the merge gates, and the hooks that act on a
#                                  merge without gating it. Sorted, one a line.
#   mg_gh_text ARG...            sets MG_TEXT to the gh call as a command: the words that say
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
#                                  could not be asked. The gates asked are the ones in the hooks
#                                  folder this file's own folder sits in, listed from the settings
#                                  file beside that. Call it in the shell that goes on to run gh,
#                                  never in $( ): a call that sends GraphQL what is on standard
#                                  input has it read here, and this shell's standard input is
#                                  then the same bytes again from their start.
#
# A merge the call's own words do not name is read too (claude-config#4360). A first word that is
# not one of gh's own commands may be a gh alias, which is judged as the command it runs
# (mg__alias). A GraphQL document gh api reads from a file is read by the reader, as it is for a
# typed command. One it reads from standard input is kept in a file, and the gates are handed the
# call with that file in the place of standard input (mg__keep_stdin).
#
# The reader is loaded only for a call that both filters send on: the first filter every merge gate
# asks (mfw_may_merge), and mg__gh_could_merge, which is about gh's own arguments. Every other gh
# call costs writing the call as text (mg_gh_text, which reads the names of the exported
# variables) and those two filters, which is what keeps it fast. A first word that is not gh's
# own costs a start of the alias reader as well.

_MG_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MG_LIB" != "${BASH_SOURCE[0]}" ] || _MG_LIB=.
# Each filter is asked for by name: a copy of that file without mfw_names_graphql would leave a
# GraphQL body on standard input unread, one without mfw_names_merge_endpoint holds a first
# filter that sends on no merge endpoint in another spelling, and one without mfw_api_may_write
# holds a first filter that sends on a gh api call that can write only by the words of its
# address, so beside any of them this file does not load.
# shellcheck source=merge-first-words.sh
{ . "$_MG_LIB/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null \
  && declare -F mfw_names_graphql >/dev/null && declare -F mfw_names_merge_endpoint >/dev/null \
  && declare -F mfw_api_may_write >/dev/null; } || return 1

mg__reads_merge() {  # $1 = a hook's file ; 0 when it asks the reader whether a command merges
  [ -f "$1" ] && grep -Eq 'mt_runs_merge|mt_is_pr_merge' "$1"
}

mg_gate_files() {  # $1 = the settings file holding the hooks block, $2 = the hooks folder
  jq -r '.hooks.PreToolUse[]? | select((.matcher // "") | test("(^|[|])Bash($|[|])")) | .hooks[]? | .command' "$1" 2>/dev/null \
    | sed 's#.*/##' | sort -u | while IFS= read -r h; do
        mg__reads_merge "$2/$h" && printf '%s\n' "$h"
      done
  return 0
}

# Wider than the gates: a hook after the call (the quiz, the merge of main into dev) and one on
# another tool (Monitor) read a merge too, and can take an override word, though the guard on gh
# asks none of them. A command registered with words after its file is listed by its file.
mg_merge_hook_files() {  # $1 = the settings file holding the hooks block, $2 = the hooks folder
  jq -r '.hooks[]?[]? | .hooks[]? | .command // empty' "$1" 2>/dev/null \
    | sed 's#[[:space:]].*$##; s#.*/##' | sort -u | while IFS= read -r h; do
        mg__reads_merge "$2/$h" && printf '%s\n' "$h"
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
  local a
  mg__front_words
  MG_TEXT="${MG_FRONT}gh"; MG_SHOWN="${MG_FRONT_SHOWN}gh"
  for a in "$@"; do mg__word "$a"; MG_TEXT="$MG_TEXT $MG_WORD"; MG_SHOWN="$MG_SHOWN $MG_WORD"; done
}

# The words written in front of the command, into MG_FRONT, and as a message shows them, into
# MG_FRONT_SHOWN, with the override words found in MG_IGNORED.
mg__front_words() {
  local name
  MG_FRONT=""; MG_FRONT_SHOWN=""; MG_IGNORED=""
  for name in $(compgen -e); do
    if mg__override_name "$name"; then MG_IGNORED="${MG_IGNORED:+$MG_IGNORED }$name"; continue; fi
    case "$name" in
      PR_REVIEW_READ|GIT_DIR|GIT_WORK_TREE|GH_REPO|GH_HOST)
        mg__word "${!name}"; MG_FRONT="$MG_FRONT$name=$MG_WORD "; MG_FRONT_SHOWN="$MG_FRONT_SHOWN$name=<from the environment> " ;;
    esac
  done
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
# a command's text, so it holds wherever gh's flags stand. A gh alias is not asked this: it is
# judged as the command it runs (mg__alias), whose text is read whole.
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

# The refusal of a call nothing could read, which is not known to be a merge.
mg__refuse_unread() {  # $1 = the sentence
  printf '%s\n' "gh: this call was not sent to GitHub. $1" >&2
  return 1
}

# gh's own commands. A first word among these is no gh alias, since gh lets no alias take the
# name of one of its commands, so the alias reader is not started for it. The list only saves
# that start: a word missing from it is asked about, and test-gh-merge-gates-copy.sh holds every word
# here to the alias reader's own list (BUILTIN in work_names_publish_gate.py).
MG_GH_OWN=" accessibility actions agent-task alias api attestation auth browse cache codespace completion config copilot credits environment exit-codes extension formatting gist gpg-key help issue label licenses mintty org pr preview project reference release repo ruleset run search secret ssh-key status variable version workflow __complete __completeNoDesc "

# A gh alias runs whatever it expands to, so a call whose first word is one names no merge and
# may be one (claude-config#4360). Sets MG_ALIAS to the alias's name, or to nothing when the first
# word is no alias, with MG_ALIAS_TEXT the command it runs as a shell would be typed it and
# MG_ALIAS_STDIN `stdin` when a plain alias's own words read standard input. The aliases are read
# by work_names_publish_gate.py --alias, the one reader of them, which the work names judge reads
# them with too. Returns 1, refusing, when the first word may be an alias and nothing could say:
# an alias nothing read is not a call that merges nothing. An alias written behind a flag is not
# read here: the work names judge refuses one, whatever it runs.
mg__alias() {  # gh's arguments
  local out kind rest
  MG_ALIAS=""; MG_ALIAS_TEXT=""; MG_ALIAS_STDIN=""
  case "${1:-}" in ""|-*) return 0 ;; esac
  case "$MG_GH_OWN" in *" $1 "*) return 0 ;; esac
  # Nothing of the call's standard input is the reader's to take.
  out="$(python3 "$_MG_LIB/../work_names_publish_gate.py" --alias -- "$@" 2>/dev/null </dev/null)" || out=""
  kind="${out%%$'\n'*}"; rest="${out#*$'\n'}"
  case "$kind" in
    none) return 0 ;;
    plain|shell)
      MG_ALIAS="${rest%%$'\n'*}"; rest="${rest#*$'\n'}"
      MG_ALIAS_STDIN="${rest%%$'\n'*}"; MG_ALIAS_TEXT="${rest#*$'\n'}"
      if [ -n "$MG_ALIAS" ] && [ -n "$MG_ALIAS_TEXT" ]; then return 0; fi ;;
    cannot)
      rest="${rest%%$'\n'*}"
      mg__refuse_unread "gh $1 is not one of gh's own commands, so it may be a gh alias that merges a pull request, and ${rest:-the gh aliases could not be read}. What it runs cannot be told, so no merge gate could be asked about it."
      return 1 ;;
  esac
  MG_ALIAS=""
  mg__refuse_unread "gh $1 is not one of gh's own commands, so it may be a gh alias that merges a pull request, and the reader of gh aliases ($_MG_LIB/../work_names_publish_gate.py --alias) gave no answer. A reader that did not run is not one that found no alias. Reinstall the hooks with claude-sync pull."
  return 1
}

# The words that tell gh to read standard input, from lib/gh-stdin-words.txt, the one list of
# them, which the work names judge reads too (stdin_words_among in work_names_publish_gate.py).
# Sets MG_STDIN_WORDS, and returns 1 when the list cannot be read, holds no spelling, or holds one
# that does not end in the dash a kept file's name is written over.
MG_STDIN_WORDS=()
mg__stdin_words() {
  local line
  [ "${#MG_STDIN_WORDS[@]}" -eq 0 ] || return 0
  [ -r "$_MG_LIB/gh-stdin-words.txt" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      ""|\#*) ;;
      *-) MG_STDIN_WORDS+=("$line") ;;
      *) MG_STDIN_WORDS=(); return 1 ;;
    esac
  done < "$_MG_LIB/gh-stdin-words.txt"
  [ "${#MG_STDIN_WORDS[@]}" -gt 0 ]
}

# Is this word one that tells gh to read standard input? A spelling that starts with * is any
# word ending in the rest of it, and any other is that word alone. Asked once mg__stdin_words has
# read the list: with none read, no word is one.
mg__stdin_word() {  # one word of gh's arguments
  local form
  for form in ${MG_STDIN_WORDS[@]+"${MG_STDIN_WORDS[@]}"}; do
    case "$form" in
      \**) case "$1" in *"${form#\*}") return 0 ;; esac ;;
      *) [ "$1" != "$form" ] || return 0 ;;
    esac
  done
  return 1
}

# May this call send GitHub's GraphQL address what it reads on standard input (--input -, or a
# field of =@-)? Only such a call has its standard input read here: a document on it names no
# merge in the call's words and may hold one. Any other call's standard input is left alone.
# The address is any spelling that may name a GraphQL one (mfw_names_graphql, claude-config#4599),
# which a placeholder inside a path that goes on is not: a body for repos/{owner}/{repo}/issues
# is left on standard input, however large it is.
# Returns 0 when it may, 1 when it does not, and 2 when the list of spellings could not be read
# for a call it is needed for. Every spelling ends in a dash, so it is needed only for a call
# with a word that does.
mg__sends_stdin() {  # gh's arguments
  local a api=0 dash=0
  mfw_names_graphql " $* " || return 1
  for a in "$@"; do
    case "$a" in
      api) api=1 ;;
      *-) dash=1 ;;
    esac
  done
  [ "$api$dash" = 11 ] || return 1
  mg__stdin_words || return 2
  for a in "$@"; do
    ! mg__stdin_word "$a" || return 0
  done
  return 1
}

# Keeps standard input in a file only this user reads, named in MG_STDIN, so the reader and the
# gates can read what gh is about to send. mg_gh_judge hands the same bytes on and removes the
# file. Refuses when it cannot be kept.
MG_STDIN=""
mg__keep_stdin() {
  MG_STDIN="$(mktemp "${TMPDIR:-/tmp}/gh-guard-stdin.XXXXXX" 2>/dev/null)" || MG_STDIN=""
  if [ -n "$MG_STDIN" ]; then
    trap 'rm -f "$MG_STDIN"' EXIT
    cat > "$MG_STDIN" && return 0
    rm -f "$MG_STDIN"; MG_STDIN=""; trap - EXIT
  fi
  mg__refuse_unread "This call may send GitHub's GraphQL address what it reads on standard input, and the guard on gh could not keep standard input in a file under ${TMPDIR:-/tmp} to read it, so whether it merges a pull request was not read. Standard input nothing read is not a call with nothing on it."
  return 1
}

mg_gh_judge() {  # gh's arguments
  local rc=0
  MG_STDIN=""
  mg__judge "$@" || rc=1
  if [ -n "$MG_STDIN" ]; then
    # gh reads what the guard read: this shell's standard input becomes the kept file, from its
    # start, and the file stays open for gh once its name is gone.
    if [ "$rc" -eq 0 ] && ! exec 0<"$MG_STDIN"; then
      mg__refuse_unread "The guard on gh read this call's standard input and could not hand it on from $MG_STDIN, so gh would have been sent nothing."
      rc=1
    fi
    rm -f "$MG_STDIN"; MG_STDIN=""; trap - EXIT
  fi
  return "$rc"
}

mg__judge() {  # gh's arguments
  local hooks settings gates gate why left="" a shown sends
  local -a judged=()
  mg__alias "$@" || return 1
  if [ -n "$MG_ALIAS" ]; then
    # The alias is judged as the command it runs. gh is still handed the call as it was made.
    mg_gh_text "$@"
    MG_TEXT="$MG_FRONT$MG_ALIAS_TEXT"
    MG_SHOWN="$MG_SHOWN, which is the gh alias $MG_ALIAS and runs: $MG_ALIAS_TEXT"
    mfw_may_merge "$MG_TEXT" || return 0
    if [ "$MG_ALIAS_STDIN" = stdin ] && mfw_names_graphql "$MG_ALIAS_TEXT"; then
      mg__refuse_unread "gh $1 is the gh alias $MG_ALIAS, which may send GitHub's GraphQL address what it reads on standard input ($MG_ALIAS_TEXT). The guard on gh does not read standard input through an alias, so whether this call merges a pull request cannot be told. Run the call the alias stands for itself."
      return 1
    fi
  else
    mg_gh_text "$@"
    mfw_may_merge "$MG_TEXT" || return 0
    mg__gh_could_merge "$@" || return 0
    mg__sends_stdin "$@" && sends=0 || sends=$?
    if [ "$sends" -eq 0 ]; then
      mg__keep_stdin || return 1
      # The gates read a command, so they are handed this one with the kept file where standard
      # input stood. A message shows the call as it was made.
      shown="$MG_SHOWN"
      for a in "$@"; do
        if mg__stdin_word "$a"; then judged+=("${a%-}$MG_STDIN"); else judged+=("$a"); fi
      done
      mg_gh_text "${judged[@]}"
      MG_SHOWN="$shown"
    elif [ "$sends" -ne 1 ]; then
      mg__refuse_unread "This call may send GitHub's GraphQL address what it reads on standard input, and the guard on gh could not read the list of the ways a gh call is told to read standard input ($_MG_LIB/gh-stdin-words.txt), so whether this call reads standard input, and whether a document on it merges a pull request, was not read. A list nothing read is not a call that reads nothing. Reinstall the hooks with claude-sync pull."
      return 1
    fi
  fi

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
      # The kept file is gone before anybody reads the refusal, so it is named as what it held.
      [ -z "$MG_STDIN" ] || MG_REASON="${MG_REASON//"$MG_STDIN"/standard input}"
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
