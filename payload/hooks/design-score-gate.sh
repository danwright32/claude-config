#!/bin/bash
. "${BASH_SOURCE[0]%/*}/lib/hook-time.sh" 2>/dev/null || true
# design-score-gate.sh: refuse to close a "Match the settled design" issue, or its milestone, below
# 100% on both halves of the design match score (claude-config#1364).
#
# Dan, 2026-10-19: a milestone built from a settled design is done when the build matches the design,
# not when its issues are closed, so its last issue, "Match the settled design", and the milestone
# itself cannot be closed while either half of the score is below 100%. The judging is
# design-score-gate.py's; this wrapper does what it cannot:
#
#   - leaves at once on a command that names no way of closing anything and that the first filter
#     every merge gate asks (lib/merge-first-words.sh) finds no route to a merge in, so the
#     commonest command loads no reader;
#   - reads the payload and any merge with the readers every gate shares (lib/push-scope.sh's
#     ps_parse_payload, lib/merge-target.sh), so a pull request whose closing keywords name the Match
#     issue is judged at its head, and merge-when-ready.sh, which merges inside a script no hook
#     sees, asks this gate as it asks the others (test-merge-when-ready-ci.sh holds that).
#
# Two closes it lets through below 100%, both decided in the judge: an issue that only QUOTES the
# mark in code to document it is not a Match issue (#1394), and a close as "not planned" means the
# design was abandoned (Dan, 2026-10-20, #1405), as does a milestone whose Match issue was so closed.
#
# FAILS CLOSED. When a reader is missing, the merge cannot be read, or the judge ends any way but
# cleanly, a command that may close something is refused with exit 2 and the reason on stderr
# (Claude Code reads that as a refusal, and so does merge-when-ready.sh): an unchecked close may be
# a close below 100%, and unmeasured is never 100%. There is no override; a difference Dan means to
# keep is settled by a new design round or an exception he approves, in his words.
#
# Seam, for the tests only: DESIGN_SCORE_GATE_PY, the judge to run.
set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload=$(cat)

refuse() {  # $1 = why
  echo "Refusing to close: $1 Nothing was run; an unchecked close is never a close at 100% of the design match score (claude-config#1364)." >&2
  exit 2
}

# The filter is loaded for every payload, though only one holding no closing word is asked of it,
# so that a gate missing a library says so on the first merge it meets. Without the filter a
# payload naming a merge is refused, naming the file; every other payload goes on to be read, and
# one holding no closing word leaves here only where the filter itself would have had it leave,
# with python3 or jq missing.
# shellcheck source=lib/merge-first-words.sh
{ . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; } || {
  case "$payload" in
    *merge*|*Merge*|*enqueuePullRequest*)
      refuse "the design score gate could not load lib/merge-first-words.sh, or lib/script-run-words.sh beneath it, which says whether a command could merge a pull request at all, so this gate is not whole and whether this merge closes a Match the settled design issue below 100% was not checked. Reinstall the hooks with claude-sync pull." ;;
  esac
  mfw_may_merge() { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }
}

# Every word a closing route can be spelled with, `--input` and PATCH included: a state set from a
# file names no "closed" in the command at all.
#
# A payload holding none of them is still read when the first filter sends it on, as it does one
# that may run a script file, whose merge is in the file (lib/merge-first-words.sh, the one filter
# every merge gate asks, says which payloads it sends on, claude-config#3772). It is asked only
# whether it merges, never handed to the judge of closes.
#
# A closing word cut by quoting, or made by a pair of braces, stands in the payload in pieces
# (`gh issue c\lose 7`), so a payload that holds either is the judge's too, which reads the
# command's words. Which payload holds one is lib/brace-pair.sh's to say.
# shellcheck source=lib/brace-pair.sh
{ . "$HOOK_DIR/lib/brace-pair.sh" 2>/dev/null && declare -F bp_holds_pair >/dev/null; } || bp_holds_pair() { local d=.; case "${BASH_SOURCE[0]}" in */*) d="${BASH_SOURCE[0]%/*}" ;; esac; case "$1" in *'{'[!\"]*) return 0 ;; esac; [ -e "$d/lib/shell-words.py" ] || [ -e "$d/shell-words.py" ] || return 1; case "$1" in *[\'\\]*) ;; '{"'*) return 1 ;; *\"*) ;; *) return 1 ;; esac; }
script_only=0
case "$payload" in
  *close*|*Close*|*delete*|*DELETE*|*transfer*|*merge*|*Merge*|*enqueuePullRequest*|*PATCH*|*patch*|*--input*|*milestones*) ;;
  *)
    # Asked before the filter, which sends nothing on with python3 or jq missing: a payload
    # that holds one is then refused below for the missing reader, as a plain close is. The
    # library's stand in says yes to most commands, so its yes is still the filter's to send on.
    if bp_holds_pair "$payload"; then
      declare -F bp_holds_split >/dev/null || mfw_may_merge "$payload" || exit 0
    else
      mfw_may_merge "$payload" || exit 0
      script_only=1
    fi ;;
esac

# shellcheck source=lib/merge-target.sh
. "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null \
  || refuse "the design score gate could not load lib/merge-target.sh${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, so whether this command closes a Match the settled design issue below 100% could not be checked."

# The judge is python, so python3 is the one reader this gate cannot stand down without: every command
# reaching here may close something.
if ps_reader_missing python3; then
  refuse "$(ps_reader_absent_why 'python3 is not on PATH' 'design-score-gate.py, which reads this command and the score posted on GitHub, runs on it, so with python3 absent nothing here can tell whether this closes a Match the settled design issue below 100%.' 'python3')"
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing, and this gate let the merge
# through (claude-config#1944). A payload still unreadable is judged by its words (#1922).
payload="$(ps_clean_payload "$payload")"
parsed=$(ps_parse_payload "$payload" raw) \
  || mt_unparsed_refuse "$payload" design-score-gate.sh - "a close of a Match the settled design issue, or a merge that closes one" \
    '*close*' '*Close*' '*delete*' '*DELETE*' '*transfer*' '*merge*' '*Merge*' '*enqueuePullRequest*' '*PATCH*' '*patch*' '*--input*' '*milestones*'
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cwd" ] || cwd="$PWD"

args=()
if ! mt_is_pr_merge "$command" "$cwd" "$payload"; then
  [ "$script_only" = 0 ] || exit 0
else
  mt_reader_missing && refuse "$(mt_reader_absent_why) Which pull request this merge closes issues with could not be read."
  # Asked in this shell, so a GraphQL merge's node is resolved once and the readings below take it.
  if mt_api_merge_untold "$command"; then
    refuse "$MT_API_WHY"
  fi
  args=(--merge "$(mt_pr_number "$command")" "$(mt_repo_flag "$command")" "$(mt_repo_dir "$command" "$cwd")")
fi

JUDGE="${DESIGN_SCORE_GATE_PY:-$HOOK_DIR/design-score-gate.py}"
err="$(mktemp "${TMPDIR:-/tmp}/design-score-gate.XXXXXX")" || err=/dev/null
# Spelled so an empty list is no word at all under set -u on macOS bash 3.2 (L486).
out="$(printf '%s' "$payload" | python3 "$JUDGE" ${args[@]+"${args[@]}"} 2>"$err")"
rc=$?
said="$(tail -n 3 "$err" 2>/dev/null | tr '\n' ' ')"
[ "$err" = /dev/null ] || rm -f "$err"
if [ "$rc" -ne 0 ]; then
  refuse "the design score gate could not check whether this closes a Match the settled design issue or its milestone below 100% (its judge ended with exit $rc: ${said:-nothing said})."
fi
printf '%s' "$out"
exit 0
