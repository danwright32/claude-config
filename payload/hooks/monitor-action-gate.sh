#!/usr/bin/env bash
#
# monitor-action-gate.sh
# Claude Code PreToolUse(Monitor) hook: refuse a Monitor whose command merges a pull request, pushes,
# commits, or runs the merge helper (claude-config#1587).
#
# THE ROUTE IT CLOSES. Every merge and push gate in this config is registered for the Bash tool, and
# Claude Code runs a hook only for the tools its matcher names. A Monitor runs a shell command too,
# but no PreToolUse(Bash) hook is ever run for it, so `until gh pr merge 7 --squash; do sleep 60;
# done` in a Monitor meets no merge gate at all: not the lessons review's read step, not the red
# check, not the changelog record. On 2026-10-23 a Bidspoke builder agent merged #2679 after a
# Monitor retry loop got it past the lessons review's read step. A Monitor is for watching; the action
# belongs in a Bash call, where every gate judges it.
#
# WHAT IT REFUSES, each by the one reading the gates themselves use, so a command that only MENTIONS
# one (a pgrep waiting on a push's process, a tail of the merge helper's log) is not refused:
#   a merge        mt_runs_merge (lib/merge-target.sh), asked as every merge gate asks it, with the
#                  folder the Monitor was started in: gh pr merge, the API's merge endpoint, a
#                  GraphQL merge, a repo's own merge script, and a merge by a route the gates read
#                  only to refuse (a variable, curl or wget, a script file the command runs, a
#                  push that lands a branch on the default branch, and a command or a script the
#                  reader cannot read where one of those could hide)
#   a push         ps_is_git_push, and a commit, ps_is_git_commit (lib/push-scope.sh)
#   the helper     lib/merge-when-ready.sh, which merges inside itself and takes the review's read key
#                  from its environment, so a loop feeding it a key read from its own output would
#                  merge with nobody having read the findings (agent-overrides.py runs-script)
# The main session is refused as well as an agent: a Monitor's command is unseen by the gates
# whoever starts it.
#
# A MERGE IS REFUSED OUTRIGHT, never judged (claude-config#4327). The gates ask the reader which
# pull request a merge names and then judge that pull request. This guard asks the reader only
# whether the command merges, by any route, and refuses when it does, whatever the gates would say
# of the same command from Bash: a Monitor is for watching. There is no override word. The one
# script the reader lets merge from Bash, the helper, is no exception here: the reader is asked
# with no such script named, so a script file that runs the helper is a script that merges.
#
# WHICH PAYLOADS ARE READ is the merge gates' own first filter's answer (lib/merge-first-words.sh),
# so a command that runs a script file is read here wherever a gate would read it, with every
# payload naming a push or a commit beside it, which this guard refuses and the filter does not
# send on. A Monitor naming none of that leaves before the reader loads.
#
# A command this cannot read (a library or python3 missing, a payload that is no call, a command
# lib/shell-words.py could not cut into words) is refused when the payload names a merge, a push,
# a commit or graphql, or may run a script file, since letting one through unread is the route
# this closes (L42, L490).

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"

refuse() { printf '%s\n' "$1" >&2; exit 2; }
WHY="no merge or push gate is ever run for a Monitor's command (they are registered for Bash), so a merge, push or commit there is judged by nothing (claude-config#1587)"
DO="Run it as a Bash call instead, in the foreground, or with run_in_background and then wait on it, so every gate judges it; a Monitor may still watch it (tail its log, or wait on its process)."
WATCHING="a Monitor is for watching, and never merges a pull request or pushes to the default branch, whatever the merge gates would say of the same command typed into Bash (claude-config#4327)"
DO_MERGE="Run the merge from a Bash call, as bash ~/.claude/hooks/lib/merge-when-ready.sh <number> --repo <owner>/<name>, which asks every gate itself and merges once they pass; a Monitor may still watch it (tail its log, wait on its process, or poll gh pr view)."

# Most Monitors are a tail or a poll with no route to a merge, and leave before the reader loads.
# Without the filter nothing says which payloads those are, so every payload is read.
sent=1
# shellcheck source=lib/merge-first-words.sh
if { . "$HOOK_DIR/lib/merge-first-words.sh" 2>/dev/null && declare -F mfw_may_merge >/dev/null; }; then
  if ! mfw_may_merge "$payload"; then
    sent=0
    # With python3 or jq missing the filter answers no for graphql and for a script run without
    # asking, since a gate could not read them. Here an unread command is refused, so they are
    # asked about, with the filter's own question for a script run.
    if ! { command -v python3 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; }; then
      case "$payload" in *graphql*) sent=1 ;; *) ! srw_may_run_script "$payload" || sent=1 ;; esac
    fi
  fi
fi
case "$payload" in *push*|*commit*) sent=1 ;; esac
[ "$sent" -eq 1 ] || exit 0

# shellcheck source=lib/merge-target.sh
if ! { . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_runs_merge >/dev/null; }; then
  refuse "REFUSED (monitor-action-gate.sh): lib/merge-target.sh did not load${MT_UNLOADED:+ (it stopped at lib/$MT_UNLOADED, which it loads)}, so this gate cannot tell whether the Monitor's command merges, pushes or commits, and $WHY. $DO"
fi
# Every reading below is python3's: without it a merge cannot be told from a mention (L490).
if ps_reader_missing python3; then
  refuse "REFUSED (monitor-action-gate.sh): python3 is not on PATH, so this gate cannot read whether the Monitor's command merges, pushes or commits, or runs a script file that does, and $WHY. Install python3. $DO"
fi
# A payload the filter sent on that cannot be read is refused like any other command this cannot
# read (lessons review at 310f5f0): passing it is the route this gate closes. A Monitor with no command
# at all (a WebSocket) reads as empty and is allowed. Cleaned first, since a lone surrogate escape
# made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
parsed="$(ps_parse_payload "$payload" raw 2>/dev/null)" \
  || refuse "REFUSED (monitor-action-gate.sh): the Monitor's hook payload names a merge, a push or a commit, or may run a script file that holds one, and could not be read, and $WHY. $DO"
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0

# What the reader answers below holds only for a command it could cut into words. Without that
# it finds a script run only where the command begins with one, so a script run inside a loop
# would pass unread. 3 is a reading from the crude cut of a command whose quote never closed,
# which still holds every command.
ps__read "$cmd"
case $? in
  0|3) ;;
  *)
    if [ -f "$PS_SHELL_WORDS" ]; then
      refuse "REFUSED (monitor-action-gate.sh): $PS_SHELL_WORDS could not read the Monitor's command, so whether it merges, pushes or commits, or runs a script file that does, was not read, and $WHY. $DO"
    fi
    refuse "REFUSED (monitor-action-gate.sh): $PS_SHELL_WORDS, the reader of the command, is missing, so this gate could not read the Monitor's command: whether it merges, pushes or commits, or runs a script file that does. Install the hooks again with claude-sync pull, which restores the file. Until then, $WHY. $DO" ;;
esac

# The helper typed into the command is asked about first and by its name, so it is refused in one
# sentence whichever copy of it the command names and whatever the reader below makes of that file.
what=""
printf '%s' "$cmd" | python3 "$HOOK_DIR/lib/agent-overrides.py" runs-script merge-when-ready.sh >/dev/null 2>&1; rc=$?
# 10 is the reader's "does not run it"; 1 is what Python exits on a crash, so it is unread like
# every other code (claude-config#1869, L1033).
case "$rc" in
  0) what="runs the merge helper, which merges inside itself" ;;
  10) ;;
  *) case "$cmd" in *merge-when-ready*) what="may run the merge helper (lib/agent-overrides.py could not read it, exit $rc)" ;; esac ;;
esac
[ -z "$what" ] || refuse "REFUSED (monitor-action-gate.sh): this Monitor's command $what, and $WHY. $DO"

# The reader lets one script merge, the helper beside it, because from Bash the helper asks every
# gate itself. No script merges from a Monitor, so here the reader is told of no such script, and
# a script file that runs the helper is read as the script that merges it is.
MT_MERGE_HELPER=""
# The folder is handed as the merge gates hand it, which is what has the reader read the script
# files the command runs and the pushes it makes; a payload naming none is answered from the
# folder this hook runs in. No payload is handed: it is what the gates of one Bash call share a
# reading by, and one guard reads a Monitor's command.
if mt_runs_merge "$cmd" "$cwd" </dev/null; then
  if [ -n "$MT_ROUTE_WHY" ]; then
    # The reader's sentence ends in what to type from Bash, so what follows it says where.
    refuse "REFUSED (monitor-action-gate.sh): $WATCHING. What the merge gates' own reader found in this Monitor's command: $MT_ROUTE_WHY That is written for a Bash call, and what it says to type is never typed into a Monitor, because $WHY. $DO_MERGE"
  fi
  refuse "REFUSED (monitor-action-gate.sh): $WATCHING. This Monitor's command merges a pull request, and $WHY. $DO_MERGE"
fi

if ps_is_git_push "$cmd"; then what="pushes"
elif ps_is_git_commit "$cmd"; then what="commits"
fi
[ -n "$what" ] || exit 0

refuse "REFUSED (monitor-action-gate.sh): this Monitor's command $what, and $WHY. $DO"
