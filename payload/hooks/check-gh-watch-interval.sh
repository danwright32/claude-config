#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# PreToolUse gate: refuse a gh watcher that would poll GitHub faster than once a minute
# (claude-config#1014).
#
# WHY. `gh pr checks --watch` asks GitHub again every 10 seconds unless told otherwise, and each ask
# costs a point of the GraphQL allowance: 5,000 points an hour per GitHub account, shared by every
# session, agent, hook and mod on the Mac, and when it runs out every `gh pr` command in every
# session stalls (it was down to 436 of 5,000 on 2026-10-09). One watcher at the default is 360
# points an hour. Measured that day with `rateLimit { cost }`: one refresh of a pull request's checks
# costs 1 point, so the cost is set entirely by how often it asks. A check run takes minutes, so a
# watcher that asks once a minute reports a finished run at most a minute late for a sixth of the
# cost. `gh run watch` is the same shape against the REST allowance, at a 3 second default.
#
# WHAT IT DOES. Refuses (exit 2) a `gh pr checks` carrying --watch, or a `gh run watch`, whose
# --interval (or -i) is missing or under MIN_INTERVAL, and says the command to run instead. The
# command is read in COMMAND POSITION by push-scope.sh's reader, so a watcher quoted in an argument
# or written in a heredoc body is not one (L673). An interval it cannot read as a number (a shell
# variable) is left to run: this guards a shared budget, not a person, and a value it cannot see is
# not evidence of a fast one.
#
# Nothing to override: an interval of a minute or more always passes.
#
# When it cannot judge (no python3, lib/push-scope.sh or lib/shell-words.py missing, a payload
# nothing can read) it lets the command run, since a watcher costs points and harms nothing, and says
# so in one line, so the guard being off is never silent (L98). The line is a JSON systemMessage on
# exit 0, which Claude Code shows (lib/hook-notice.sh, #1912). It was exit 1 (#1065), the
# non-blocking error whose first stderr line is shown, until "onFailure": "block" made exit 1 a
# refusal; stderr alone on exit 0 is thrown away.
MIN_INTERVAL=60

payload="$(cat)"
# Every Bash call passes through here, and nearly none mention a watch: answer those at once,
# before the shared reader is even loaded. A word written across a backslash and line break is in
# the payload in two pieces, so a payload that holds that pair, by any way JSON spells it, is not
# answered here (claude-config#3739).
named_whole() { case "$payload" in *watch*) return 0 ;; esac; return 1; }
# A pair of braces the shells expand makes the word in a payload that holds it nowhere (`gh run
# {-R=o/x,wat}ch 5`, claude-config#5178), so a payload holding one is read. Which payload holds
# one is lib/brace-pair.sh's to say, loaded from this file's own folder.
case "${BASH_SOURCE[0]}" in */*) BP_DIR="${BASH_SOURCE[0]%/*}" ;; *) BP_DIR=. ;; esac
# shellcheck source=lib/brace-pair.sh
{ . "$BP_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
case "$payload" in
  *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*) ;;
  *) named_whole || bp_holds_pair "$payload" || exit 0 ;;
esac
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Allow the command, saying in one line why it was not judged. A payload here only for the pair it
# holds names a watch nowhere whole, and with nothing to join its pieces there is nothing to say.
not_judged() {   # $1 = what went wrong, as a clause
  named_whole || exit 0
  hook_allow_notice "GH WATCH INTERVAL CHECK DID NOT RUN: $1, so whether this runs a gh watcher at gh's own short default was not judged."
}
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null \
  || not_judged "$HOOK_DIR/lib/push-scope.sh, the reader of the command, could not be loaded (reinstall the hooks with claude-sync pull)"
command -v python3 >/dev/null 2>&1 \
  || not_judged "python3 is not on PATH, and the command's words are read with it"

# Taken raw above so the commonest call leaves before anything loads, and cleaned before anything
# parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 10
parsed="$(ps_parse_payload "$payload" segmented)" \
  || not_judged "it could not read the hook payload (neither jq nor python3 could parse it as JSON)"
cmd="${parsed%%$'\x1f'*}"
[ -n "$cmd" ] || exit 0

# The gh watcher in one segment, judged: prints the refusal and returns 0 when it is too fast.
# The subcommand is found as gh itself finds it, past flags written in front of it (`gh -R o/x pr
# checks 12 --watch`, `gh run -R o/x watch 7`), by lib/push-scope.sh's ps_runs_gh, the one reading of
# gh every gate asks (claude-config#1188); w is then the subcommand's own words, flags in front first.
too_fast() {   # $1 = one segment
  local kind default
  if ps_runs_gh "$1" pr checks; then kind="pr checks"; default=10
  elif ps_runs_gh "$1" run watch; then kind="run watch"; default=3
  else return 1
  fi
  local -a w=(${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"})
  local i n=${#w[@]} t watching=0 interval="" typed="" flag=""
  [ "$kind" = "run watch" ] && watching=1
  for ((i = 0; i < n; i++)); do
    t="${w[$i]}"
    case "$t" in
      --watch) watching=1 ;;
      --interval=*) interval="${t#--interval=}"; flag="" ;;
      --interval|-i) interval="${w[$((i+1))]:-}"; flag="$t"; i=$((i+1)) ;;
      -i*) interval="${t#-i}"; flag="" ;;
    esac
  done
  [ "$watching" = 1 ] || return 1
  # An interval written in a dollar quote reaches the words as a $ and its text (`$'30'` as
  # $30), which reads as a variable below. The reader says what that word was typed as, asked
  # only for a value that holds a $ in a segment that holds a dollar quote, and by the flag it
  # stands behind, since another word of the command can be cut the same (`-R $3`). A value
  # joined to its flag is written plain with it and is never asked. Where the reader cannot
  # say, the value stays one nobody can read.
  case "$flag:$interval" in
    ?*:*'$'*)
      case "$1" in
        *"\$'"*) typed="$(printf '%s' "$1" | python3 "$PS_SHELL_WORDS" dollar-word "$interval" "$flag" 2>/dev/null)" && [ -n "$typed" ] && interval="$typed" ;;
      esac ;;
  esac
  if [ -n "$interval" ]; then
    case "$interval" in *[!0-9]*) return 1 ;; esac
    [ "$interval" -ge "$MIN_INTERVAL" ] && return 1
  fi
  # The command as it should be: the same words, any interval of its own replaced.
  local -a fixed=("gh" "$kind")
  for ((i = 0; i < n; i++)); do
    t="${w[$i]}"
    case "$t" in
      --interval=*|-i?*) continue ;;
      --interval|-i) i=$((i+1)); continue ;;
      # A redirection is the shell's, not gh's: left out of the suggestion, with its target.
      '>'|'>>'|'<'|[0-9]'>'|[0-9]'>>') i=$((i+1)); continue ;;
      [0-9]'>'*|'>'*|'<'*|'&>'*) continue ;;
    esac
    fixed+=("$t")
  done
  local said="every ${interval:-$default} seconds"
  [ -z "$interval" ] && said="every $default seconds, its default"
  echo "BLOCKED: this gh $kind asks GitHub $said. Each ask spends from the GitHub API allowance (for a pull request's checks, the GraphQL allowance), 5,000 points an hour that every session, agent and hook on this Mac shares, and when it runs out every gh pr command stalls (claude-config#1014). A check run takes minutes, so ask once a minute. Run instead:" >&2
  echo "  ${fixed[*]} --interval $MIN_INTERVAL" >&2
  return 0
}

# Read once, here, so each command's words come from this reading rather than a python start apiece
# (claude-config#1040). Exit 3 is a reading from the crude cut, which still holds every command.
ps__read "$cmd"
case $? in
  0|3) ;;
  *)
    if [ -f "$PS_SHELL_WORDS" ]; then not_judged "$PS_SHELL_WORDS could not read the command"; fi
    not_judged "$PS_SHELL_WORDS, the reader of the command, is missing (reinstall the hooks with claude-sync pull)" ;;
esac
segs="$(ps__shell_segments "$cmd")"
while IFS= read -r -d $'\x1e' seg; do
  case "$seg" in *watch*) ;; *) continue ;; esac
  too_fast "$seg" && exit 2
done <<LOOP_INPUT
$segs
LOOP_INPUT
exit 0
