#!/usr/bin/env bash
#
# builder-handback-check.sh
# Claude Code PreToolUse(SubagentHandback) hook: run a repository's own fast check when a builder
# agent hands back, and send the builder back with the failing lines when it is red
# (claude-config#5338).
#
# WHO IT ACTS ON. An agent of type builder, and nobody else: the session's own calls leave at the
# first line, and another agent type after one parse. The type is the payload's agent_type, and
# where the payload carries none, the agentType in agent-<id>.meta.json beside the agent's own
# transcript, which is how builder-project-rules-gate.sh reads it. An agent whose type cannot be
# told is let through, saying the check did not run.
#
# WHICH TREE IT JUDGES. Never the working directory: a builder's shell stands in the session's
# checkout, or in another agent's worktree, more often than in its own. The tree is the one the
# agent's own commit commands ran in (lib/agent-commit-folders.py, read from the agent's own
# transcript), each folder taken to its git top level. It judges only when exactly one tree comes
# of that. The transcript is agent_transcript_path when the payload carries it, else <the session's
# transcript without .jsonl>/subagents/agent-<id>.jsonl, never the session's own.
#
# WHAT IT RUNS. scripts/check.sh in that tree, from the tree's root, when the file is there. A tree
# without one is not touched and nothing is said, so a repository opts in by having the script.
# What the script's exit code means:
#   0      green: the hand back goes through in silence.
#   2      red: the hand back is refused with the end of what the script wrote to standard error,
#          at most HANDBACK_CHECK_MAX_REFUSALS times for one agent (default 2). A refusal is given
#          only once it is counted. After that the hand back goes through, the script still run
#          each time, and a red one is said to Dan and spooled for the orchestrating session.
#   3      the script could not run. Not measured.
#   other  not measured, whatever it is.
# The script runs under lib/run-with-limit.sh for DEFAULT_LIMIT seconds, a little above the 4
# minutes a script holds itself to. Reaching that limit, leaving a process running, or the runner
# running nothing are each not measured. The script's environment is this hook's with every GIT_
# variable removed, so its git reads are of its own folder.
#
# NOT MEASURED IS NEVER RED. Each of these lets the hand back through and says why in one line
# (lib/hook-notice.sh), and none is counted: the script did not end as green or red; the Mac is
# held (lib/mac-hold.sh says anything but FREE, so the script is not run); the agent ran no commit,
# committed in more than one tree, or in a folder that cannot be told; its transcript could not be
# read. Where no tree was judged, that is said only when a tree in question has the script (one of
# the trees it committed in, or the one its working directory is in), so a repository with no
# script hears nothing.
#
# A PAYLOAD IT CANNOT READ is let through, saying the check did not run: a refusal there would
# strand a report over a fault the agent cannot change.
#
# WHAT IT DOES NOT SEE. Changes the agent left uncommitted in a tree it never committed in, and an
# agent that ends without the hand back tool. Claude Code ending this hook at its registered
# timeout refuses the hand back uncounted, which is why that timeout sits well above DEFAULT_LIMIT.
#
# Settings: HANDBACK_CHECK_STATE_DIR and HANDBACK_CHECK_MAX_REFUSALS, as handback-claims-gate.sh
# reads them (the counts are files named builder-check.<agent id>); BUILDER_HANDBACK_CHECK_LIMIT,
# the limit in seconds, and BUILDER_HANDBACK_CHECK_HOLD, the hold reader to ask, for the tests.

set -uo pipefail
DEFAULT_LIMIT=270
TAIL_LINES=40
TAIL_BYTES=4000
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat 2>/dev/null || true)"
case "$payload" in *'"agent_id"'*) ;; *) exit 0 ;; esac
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
# Cleaned by the shared reader before python3 parses it (claude-config#1944). Without the library
# the payload is read as it came.
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"

# -I and -B: the folder this hook is started in can be a project, whose files must not be loaded
# in place of the standard modules, and nothing is written beside them.
parsed="$(printf '%s' "$payload" | python3 -I -B -c '
import json, os, sys
sys.stdout.reconfigure(errors="replace")
BUILDER_TYPE = "builder"  # the agent type skills/orchestrate/render-builder-type.py renders
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    sys.exit(3)
if not isinstance(d, dict):
    sys.exit(3)
if d.get("tool_name") != "SubagentHandback" or "agent_id" not in d:
    sys.exit(4)
agent = d.get("agent_id")
if not isinstance(agent, str) or not agent:
    sys.exit(3)
# The agent own transcript, never the session one.
own = d.get("agent_transcript_path")
if not (isinstance(own, str) and own and os.path.isfile(own)):
    parent = d.get("transcript_path")
    own = ""
    if isinstance(parent, str) and parent.endswith(".jsonl"):
        own = os.path.join(parent[:-len(".jsonl")], "subagents", "agent-" + agent + ".jsonl")
kind = d.get("agent_type")
if not (isinstance(kind, str) and kind):
    kind = ""
    if own.endswith(".jsonl"):
        try:
            with open(own[:-len(".jsonl")] + ".meta.json", encoding="utf-8", errors="replace") as f:
                meta = json.load(f)
            if isinstance(meta, dict) and isinstance(meta.get("agentType"), str):
                kind = meta["agentType"]
        except (OSError, ValueError):
            pass
if kind and kind != BUILDER_TYPE:
    sys.exit(4)
clean = lambda s: str(s or "").replace("\x1f", " ").replace("\n", " ")
sys.stdout.write("\x1f".join(clean(x) for x in (agent, kind, own, d.get("cwd"), d.get("transcript_path"))) + "\x1f")
' 2>/dev/null)"; prc=$?
# JSON that parses but is not shaped like a call is unreadable by the shared rule (#2057).
case "$prc" in
  0|4) declare -F ps_payload_unread >/dev/null && ps_payload_unread "$payload" message && prc=3 ;;
esac
[ "$prc" -eq 4 ] && exit 0
if [ "$prc" -ne 0 ]; then
  hook_allow_notice "BUILDER HAND BACK CHECK DID NOT RUN: builder-handback-check.sh could not read the hand back's hook payload (python3 missing or the payload unreadable), so whether a builder handed back on a red tree was not checked (claude-config#5338)."
fi
IFS=$'\x1f' read -r agent kind transcript cwd parent _ <<< "$parsed"
if [ -z "$kind" ]; then
  hook_allow_notice "BUILDER HAND BACK CHECK DID NOT RUN: builder-handback-check.sh could not tell which agent type agent ${agent:-?} is (the hook payload carries no agent_type, and the record beside its transcript gave none), so whether a builder handed back on a red tree was not checked (claude-config#5338)."
fi

# An inherited GIT_DIR, GIT_WORK_TREE or GIT_INDEX_FILE aims every git read at one repository,
# whatever folder it is made in. This hook's reads and the script's are of the folder named, so
# every GIT_ variable is dropped for both.
git_vars="$(compgen -v GIT_)"
while IFS= read -r v; do [ -n "$v" ] && unset "$v" 2>/dev/null; done <<< "$git_vars"

top_of() { git -C "$1" rev-parse --show-toplevel 2>/dev/null; }
has_script() { [ -n "$1" ] && [ -f "$1/scripts/check.sh" ]; }

# The trees the agent's commit commands ran in, one to a line, each once.
trees=""; count=0; why=""; nl=$'\n'
if [ -z "$transcript" ] || [ ! -r "$transcript" ]; then
  why="its own transcript could not be read (${transcript:-none named})"
else
  found="$(python3 -I -B "$HOOK_DIR/lib/agent-commit-folders.py" "$transcript" "$agent" 2>/dev/null)"; frc=$?
  status="${found%%$'\n'*}"
  case "$frc:$status" in
    0:folders)
      named=0
      while IFS= read -r folder; do
        [ -n "$folder" ] || continue
        named=$((named + 1))
        t="$(top_of "$folder")"
        [ -n "$t" ] || continue
        case "$nl$trees$nl" in *"$nl$t$nl"*) continue ;; esac
        trees="${trees:+$trees$nl}$t"; count=$((count + 1))
      done <<< "${found#*$'\n'}"
      [ "$status" = "$found" ] && named=0
      if [ "$named" -eq 0 ]; then why="its commands ran no commit, so there is no tree of its own to check"
      elif [ "$count" -eq 0 ]; then why="none of the $named folders its commit commands ran in is a git tree now"
      elif [ "$count" -gt 1 ]; then why="its commit commands ran in $count trees, and the check judges only an agent that committed in one"
      fi ;;
    0:untold$'\t'*) why="the tree it committed in could not be told: ${status#*$'\t'}" ;;
    0:unread$'\t'*) why="its own transcript was not read: ${status#*$'\t'}" ;;
    *) why="lib/agent-commit-folders.py, which reads where the agent committed, failed (exit $frc)" ;;
  esac
fi

if [ -n "$why" ]; then
  # Said only where a script would otherwise have run, so a repository without one hears nothing.
  concerned=0
  while IFS= read -r t; do has_script "$t" && concerned=1; done <<< "$trees"
  has_script "$(top_of "${cwd:-/nonexistent}")" && concerned=1
  [ "$concerned" -eq 1 ] || exit 0
  hook_allow_notice "BUILDER HAND BACK CHECK NOT MEASURED: scripts/check.sh was not run for builder agent $agent, because $why (claude-config#5338)." PreToolUse
fi
tree="$trees"
has_script "$tree" || exit 0

hold_reader="${BUILDER_HANDBACK_CHECK_HOLD:-$HOOK_DIR/lib/mac-hold.sh}"
held="$(bash "$hold_reader" 2>&1)"; hrc=$?
if [ "$hrc" -ne 0 ]; then
  held="${held%%$'\n'*}"
  hook_allow_notice "BUILDER HAND BACK CHECK NOT MEASURED: scripts/check.sh was not run in $tree for builder agent $agent, because this Mac is held for a long run: ${held:-the hold reader $hold_reader said nothing and exited $hrc} (claude-config#5338)." PreToolUse
fi

limit="${BUILDER_HANDBACK_CHECK_LIMIT:-$DEFAULT_LIMIT}"
errf="$(mktemp "${TMPDIR:-/tmp}/builder-handback-check.XXXXXXXX" 2>/dev/null)" || errf=""
outf="$(mktemp "${TMPDIR:-/tmp}/builder-handback-check.XXXXXXXX" 2>/dev/null)" || outf=""
trap '[ -n "$errf" ] && rm -f "$errf"; [ -n "$outf" ] && rm -f "$outf"' EXIT
if [ -z "$errf" ] || [ -z "$outf" ]; then
  hook_allow_notice "BUILDER HAND BACK CHECK NOT MEASURED: scripts/check.sh was not run in $tree for builder agent $agent, because no temporary file could be made to keep what it prints (claude-config#5338)." PreToolUse
fi
# The script's standard output is kept away from this hook's, which may hold one JSON object only.
( cd "$tree" && exec bash "$HOOK_DIR/lib/run-with-limit.sh" "$limit" bash scripts/check.sh ) < /dev/null > "$outf" 2> "$errf"
rc=$?

# The end of what the script printed, bounded in lines and in bytes.
tail_of() { tail -n "$TAIL_LINES" "$1" 2>/dev/null | tail -c "$TAIL_BYTES"; }
last_line() { local l; l="$(tail -n 1 "$1" 2>/dev/null)"; printf '%s' "${l:0:300}"; }
unmeasured() {
  hook_allow_notice "BUILDER HAND BACK CHECK NOT MEASURED: scripts/check.sh in $tree did not say green or red for builder agent $agent: $1. It is not counted as red, and the hand back went through (claude-config#5338)." PreToolUse
}
case "$rc" in
  0) exit 0 ;;
  2) ;;
  3) unmeasured "it said it could not run (exit 3): $(last_line "$errf")" ;;
  123) unmeasured "it left a process running, which was stopped: $(last_line "$errf")" ;;
  124) unmeasured "it was still running at this hook's limit of $limit seconds and was stopped" ;;
  125) unmeasured "the time limit it runs under ran nothing: $(last_line "$errf")" ;;
  *) unmeasured "it exited $rc, which is neither green (0) nor red (2): $(last_line "$errf")" ;;
esac

if [ -s "$errf" ]; then
  shown="$(tail_of "$errf")"
else
  shown="(it wrote nothing to standard error; the end of its standard output:)
$(tail_of "$outf")"
fi

state="${HANDBACK_CHECK_STATE_DIR:-$HOME/.claude-handback-check}"
max="${HANDBACK_CHECK_MAX_REFUSALS:-2}"
case "$max" in ''|*[!0-9]*) max=2 ;; esac
refusals=0
key="$(printf '%s' "$agent" | tr -c 'A-Za-z0-9_-' '_')"
how="after $max refusals"
if [[ -n "$key" ]] && mkdir -p "$state" 2>/dev/null; then
  refusals="$(cat "$state/builder-check.$key" 2>/dev/null || echo 0)"
  case "$refusals" in ''|*[!0-9]*) refusals=0 ;; esac
  # A refusal is given only once it is counted: one that could not be recorded would read as the
  # first every time, and the report could never be handed back.
  if [ "$refusals" -lt "$max" ] && printf '%s\n' "$((refusals + 1))" > "$state/builder-check.$key" 2>/dev/null; then
    printf '%s\n' "REFUSED (builder-handback-check.sh): scripts/check.sh is red in $tree, the tree your commits are in (refusal $((refusals + 1)) of $max). The end of what it printed:
$shown
Fix what it names and hand back again. If a failure is not yours to fix, say so in your report and name it there: after $max refusals the hand back goes through whether or not the check is green, and the orchestrating session is told it was still red. To see it yourself, run scripts/check.sh from the root of that tree (claude-config#5338)." >&2
    exit 2
  fi
  [ "$refusals" -lt "$max" ] && how="unrefused, because the check could not keep count of its refusals in $state"
else
  how="unrefused, because the check could not keep count of its refusals in $state"
fi

# Let through so the report is never stranded, but never unremarked.
note="Builder agent $agent handed back while scripts/check.sh was still red in $tree, $how. The end of what it printed: $(printf '%s' "$shown" | tail -n 5 | tr '\n' ' ')"
bash "$HOOK_DIR/lib/issue-spool.sh" note "${cwd:-.}" "$note" "builder-handback-check.sh" "$parent" >/dev/null 2>&1 \
  || note="$note (and it could not be spooled for the end of turn review)"
hook_allow_notice "builder-handback-check.sh: $note" PreToolUse
