#!/usr/bin/env bash
# Claude Code PreToolUse(SubagentHandback) hook
# Claude Code SubagentStop hook

set -uo pipefail
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
SECONDS=0
payload="$(cat 2>/dev/null || true)"
# Only an agent's call carries an agent id; this conversation's own calls are not this hook's.
case "$payload" in *'"agent_id"'*) ;; *) exit 0 ;; esac
# Cleaned by the shared reader before python3 parses it (claude-config#1944): a lone surrogate
# escape survives the parse and raises when the text is written back out. Without the library the
# payload is read as it came, so its absence takes nothing away from this hook.
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && payload="$(ps_clean_payload "$payload")"
# Matched through payload_match, as every hook reading its raw payload is (#1885): a byte that is not
# UTF-8 earlier in the payload hides every word after it from =~ under a UTF-8 locale, so the C
# locale is tried as well.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

cwd=""; parent=""
if payload_match "$payload" '"cwd"[[:space:]]*:[[:space:]]*"([^"\]*)"'; then cwd="${BASH_REMATCH[1]}"; fi
if payload_match "$payload" '"transcript_path"[[:space:]]*:[[:space:]]*"([^"\]*)"'; then parent="${BASH_REMATCH[1]}"; fi
# say <notice> [<what to spool>]: awake, <notice> is shown through hook_allow_notice, which builds
# the JSON (so a line break, tab or quote in it cannot break the object), and <what to spool> is
# also spooled when given. Asleep, <notice> is spooled instead and nothing is shown, unless the spool
# fails, when it is shown with a line saying so. Either way the hook then exits 0.
say() {
  local text="$1" keep="${2-}" asleep=0
  # Asked only here, when there is something to say, so the common silent stop costs nothing more.
  . "$HOOK_DIR/lib/sleep.sh" 2>/dev/null && sleep_active --payload "$payload" && asleep=1
  [ "$asleep" -eq 1 ] && keep="$text"
  if [ -n "$keep" ]; then
    if bash "$HOOK_DIR/lib/issue-spool.sh" note "${cwd:-.}" "$keep" "agent-leftovers-gate.sh" "$parent" >/dev/null 2>&1; then
      [ "$asleep" -eq 1 ] && exit 0
    else
      text="$text (This could not be spooled for the orchestrating session's review, so this notice is its only copy.)"
    fi
  fi
  hook_allow_notice "$text"
}

command -v python3 >/dev/null 2>&1 \
  || say "LEFTOVER PROCESS CHECK DID NOT RUN: python3 is not on PATH, so agent-leftovers-gate.sh could not tell what this agent left running or left in the scratchpad (claude-config#3561, #4056)."

run_reader() {
  local out rc
  out="$(printf '%s' "$payload" | AGENT_GATE_SPENT="$SECONDS" python3 "$HOOK_DIR/lib/$1" gate 2>/dev/null)"; rc=$?
  r_action=""; r_text=""; r_note=""
  if [ "$rc" -eq 3 ]; then
    r_action=notice; r_text="$2 DID NOT RUN: lib/$1 could not read this hook payload, so what this agent left could not be told ($3)."
    return
  elif [ "$rc" -ne 0 ]; then
    r_action=notice; r_text="$2 DID NOT RUN: lib/$1 exited $rc, so what this agent left could not be told; run python3 $HOOK_DIR/lib/$1 gate on a hook payload to see why ($3)."
    return
  fi
  IFS=$'\x1f' read -r -d '' r_action r_text r_note <<< "$out" || true
  r_note="${r_note%$'\n'}"
  case "$r_action" in
    none|refuse|notice) ;;
    *) r_action=notice; r_text="$2 DID NOT RUN: lib/$1 answered in a shape agent-leftovers-gate.sh does not read, so what this agent left could not be told ($3)."; r_note="" ;;
  esac
}

run_reader agent-leftovers.py "LEFTOVER PROCESS CHECK" "claude-config#3561"
if [ "$r_action" = refuse ]; then
  printf '%s\n' "$r_text" >&2
  exit 2
fi
p_text="$r_text"; p_note="$r_note"

run_reader agent-scratch.py "SCRATCHPAD CHECK" "claude-config#4056"
if [ "$r_action" = refuse ]; then
  printf '%s\n' "$r_text" >&2
  if [ -n "$p_text" ] && ! bash "$HOOK_DIR/lib/issue-spool.sh" note "${cwd:-.}" "$p_text" "agent-leftovers-gate.sh" "$parent" >/dev/null 2>&1; then
    printf '%s (This could not be spooled for the orchestrating session, so put it in your report.)\n' "$p_text" >&2
  fi
  exit 2
fi
text="${p_text:+$p_text }$r_text"; text="${text% }"
note="${p_note:+$p_note }$r_note"; note="${note% }"
[ -z "$text" ] && exit 0
say "$text" "$note"
