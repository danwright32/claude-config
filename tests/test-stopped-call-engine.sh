#!/usr/bin/env bash
# A call Claude Code stops when it replaces its hooks worker reaches the model in words that say so,
# never as a person declining it, on the REAL Claude Code (claude-config#4044).
#
# When the hooks worker does not answer a heartbeat, Claude Code replaces it and stops every call
# still waiting beneath a mod's tool.call hook. With no catch reading it, the call settles as "The
# user doesn't want to take this action right now", though no prompt was shown and nobody answered
# one: a session obeys that and stops. mod-kit's cutCall (hooks/hold.ts) reads the replay and
# refuses in its own words instead. No mod's own test can see either half, since the heartbeat and
# the stop belong to the engine, and `claude plugin test` has neither.
#
# A run: a headless `claude -p` in a scratch HOME (none of this Mac's hooks, settings or installed
# mods), its model the scripted stand in tests/sleep-real-engine-model.py on 127.0.0.1, which runs one
# Bash call that would write a marker file. The scratch project's own settings hold the call in a
# PreToolUse hook for WAIT_S, and tests/stopped-call-probe passes the call on and then holds the
# hooks worker past the heartbeat.
#   - bare (the control, L1): the probe's catch hands the replay on as it settled. The model is
#     handed Claude Code's own sentence, so this suite is seen to read it, and the sentence is seen
#     to be one hold.ts still knows. When Claude Code words it another way this is the check that
#     fails, and STOPPED_AS_DECLINED in hold.ts is what to bring up to date.
#   - kit: the probe's catch is cutCall. The model is handed cutCall's refusal and none of Claude
#     Code's sentence, and the command did not run, which the refusal says.
#
# It says SUITE-PART-UNMEASURED, never a pass, when it cannot measure: CI (no Claude Code there), no
# claude or python3, a session that does not finish within its deadline, or a control whose hooks
# worker was never lost and whose command simply ran, which is this Mac's state and not a
# measurement (L411). A control with no line saying the worker was lost in any other shape fails.
# STOPPED_CALL_CLAUDE names the claude to run (default the one on PATH); STOPPED_CALL_REAL_ENGINE=0 skips.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$ROOT/payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "ok: $1"; else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
finish() { printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit $?; }
unmeasured() { echo "SUITE-PART-UNMEASURED what the model is handed for a call stopped with the hooks worker on the real Claude Code: $1"; finish; }

[ "${STOPPED_CALL_REAL_ENGINE:-}" = 0 ] && unmeasured "switched off by STOPPED_CALL_REAL_ENGINE=0"
case "${CI:-}" in ''|false|0) ;; *) unmeasured "running under CI (CI=$CI), where there is no Claude Code to run" ;; esac
CLAUDE_BIN="${STOPPED_CALL_CLAUDE:-$(command -v claude || true)}"
[ -n "$CLAUDE_BIN" ] && [ -x "$CLAUDE_BIN" ] || unmeasured "there is no claude command to run the engine with"
command -v python3 >/dev/null 2>&1 || unmeasured "there is no python3 to run the stand in model with"
VERSION="$("$CLAUDE_BIN" --version 2>/dev/null)"
VERSION="${VERSION%% *}"
# How long the scratch project's settings hook holds the call: well past the heartbeat and the
# probe's hold, so a call nothing stopped is still waiting when the session would have answered.
WAIT_S=45

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-stopped-call-engine.XXXXXX")"
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "FAIL: refusing to run: the throwaway directory came back as '$WORK'."; fail=1; finish ;;
esac
MODEL_PID=""
cleanup() { if [ -n "$MODEL_PID" ]; then { kill "$MODEL_PID"; wait "$MODEL_PID"; } 2>/dev/null; fi; rm -rf "$WORK"; }
trap cleanup EXIT

# A copy, so the types the engine lays into a loaded mod's folder never land in the checkout, with
# mod-kit's catch beside the probe's hook as every mod keeps it.
cp -R "$DIR/stopped-call-probe" "$WORK/probe" || unmeasured "tests/stopped-call-probe could not be copied to $WORK"
mkdir -p "$WORK/probe/hooks/mod-kit" && cp "$ROOT/payload/mods/mod-kit/hooks/hold.ts" "$WORK/probe/hooks/mod-kit/hold.ts" || unmeasured "mod-kit's hold.ts could not be copied beside the probe"

python3 "$DIR/sleep-real-engine-model.py" "$WORK/model.port" "$WORK/model.log" &
MODEL_PID=$!
hang_wait '[ -s "$WORK/model.port" ]'
[ -s "$WORK/model.port" ] || unmeasured "the stand in model did not start within ${HANG_S}s"
PORT="$(cat "$WORK/model.port")"

# run_session LABEL: one headless session whose one Bash call would write $WORK/LABEL-proj/marker,
# the probe's catch the one LABEL names. Its debug log is $WORK/LABEL.log, its output
# $WORK/LABEL.jsonl. Returns 3 when it could not measure.
run_session() {
  local label="$1" summary
  mkdir -p "$WORK/$label-home" "$WORK/$label-proj/.claude"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"sleep %s","timeout":120}]}]}}\n' "$WAIT_S" > "$WORK/$label-proj/.claude/settings.json"
  summary="$(cd "$WORK/$label-proj" && env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SSE_PORT -u CLAUDE_CODE_OAUTH_TOKEN -u CLAUDE_CODE_SESSION_ID \
    STOPPED_CALL_PROBE="$label" HOME="$WORK/$label-home" CLAUDE_CODE_PLUGIN_DIRS="$WORK/probe" ANTHROPIC_BASE_URL="http://127.0.0.1:$PORT" ANTHROPIC_API_KEY=test-key-not-real \
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 SHELL=/bin/bash \
    python3 "$DIR/sleep-real-engine-session.py" "$WORK/$label.jsonl" "$HANG_S" 1 "PROBE-RUN: echo ran > $WORK/$label-proj/marker" -- \
      "$CLAUDE_BIN" -p --model haiku --setting-sources project --allowedTools Bash \
      --input-format stream-json --output-format stream-json --verbose --debug-file "$WORK/$label.log" 2>&1)"
  case "$summary" in *'"timed_out": true'*) echo "SUITE-PART-UNMEASURED the $label session did not finish within ${HANG_S}s on Claude Code $VERSION"; return 3 ;; esac
  [ -s "$WORK/$label.log" ] || { echo "SUITE-PART-UNMEASURED the $label session wrote no debug log on Claude Code $VERSION: $(printf '%s' "$summary" | tr '\n' ' ' | cut -c1-300)"; return 3; }
  return 0
}

# What the model was handed for the call: the text of every tool result in the session's output.
handed() {
  python3 -I - "$WORK/$1.jsonl" <<'PY'
import json, sys
for line in open(sys.argv[1], errors='replace'):
    try:
        d = json.loads(line)
    except ValueError:
        continue
    m = d.get('message')
    c = m.get('content') if isinstance(m, dict) else None
    for b in c if isinstance(c, list) else []:
        if isinstance(b, dict) and b.get('type') == 'tool_result':
            t = b.get('content')
            print(t if isinstance(t, str) else json.dumps(t))
PY
}
# lost LABEL: ok when the session's debug log says the worker was lost, otherwise why not. A log
# grep cannot read gives no count, which is a fault and never a pass.
lost() {
  local n
  n="$(grep -c "the hooks worker was lost with stopped-call-probe's tool.call hook in flight" "$WORK/$1.log" 2>/dev/null)"
  case "$n" in
    ''|*[!0-9]*) echo "its debug log $WORK/$1.log could not be read, so whether the worker was lost is unknown" ;;
    0) echo "the engine's log has no such line, so nothing here stopped a call" ;;
    *) echo ok ;;
  esac
}
# The sentence Claude Code settles a stopped call with while it waits in a settings hook, as the
# session records of 2026-12-01 to 03 hold it and as hold.ts matches it.
PERSONS="The user doesn't want to take this action right now."
OURS="Claude Code replaced its hooks worker while this call was still waiting (the stopped call probe was on it"

echo "Measuring Claude Code $VERSION: two headless sessions whose one Bash call is stopped with the hooks worker, a stand in model and a ${HANG_S}s deadline each."

if run_session bare; then
  got="$(handed bare)"
  verdict="$(lost bare)"
  # A worker the engine never lost is this Mac's state, not a fault in what the suite checks, so
  # neither session measures anything and the kit session is not run (L411). That state is known
  # only by its whole shape: no line, the command ran and its result came back with none of the
  # words a stopped call settles as. A missing line with the call stopped, no result, or those words
  # is a loss worded another way or a broken session (L540).
  case "$verdict:$got" in
    *"$PERSONS"*|*"Permission for this tool use was denied"*|*"$OURS"*) ;;
    "the engine's log has no such line"*)
      if [ -e "$WORK/bare-proj/marker" ] && [ -n "$got" ]; then
        unmeasured "on Claude Code $VERSION the control never lost the hooks worker (its debug log has no such line), so nothing stopped the call: the command ran and the model was handed: $(printf '%s' "$got" | tr '\n' ' ' | cut -c1-300)"
      fi ;;
  esac
  check "bare (control): the hooks worker is lost with the probe's tool.call hook in flight" "$verdict"
  case "$got" in
    *"$PERSONS"*) check "bare (control): with no catch reading it, the model is handed Claude Code's own sentence, a person's choice in its words" ok ;;
    *) check "bare (control): with no catch reading it, the model is handed Claude Code's own sentence, a person's choice in its words" "Claude Code $VERSION handed the model: $(printf '%s' "$got" | tr '\n' ' ' | cut -c1-300). If that is a stopped call in new words, bring STOPPED_AS_DECLINED in payload/mods/mod-kit/hooks/hold.ts up to date" ;;
  esac
  if [ ! -e "$WORK/bare-proj/marker" ]; then check "bare (control): the stopped command did not run" ok
  else check "bare (control): the stopped command did not run" "its marker file was written"; fi
fi

if run_session kit; then
  check "kit: the hooks worker is lost with the probe's tool.call hook in flight" "$(lost kit)"
  got="$(handed kit)"
  case "$got" in
    *"$OURS"*) check "kit: the model is handed cutCall's refusal, which says the worker was replaced" ok ;;
    *) check "kit: the model is handed cutCall's refusal, which says the worker was replaced" "it was handed: $(printf '%s' "$got" | tr '\n' ' ' | cut -c1-300)" ;;
  esac
  case "$got" in
    *"The user doesn't want"*|*"Permission for this tool use was denied"*) check "kit: the model is handed none of Claude Code's words for a person declining" "it was handed: $(printf '%s' "$got" | tr '\n' ' ' | cut -c1-300)" ;;
    '') check "kit: the model is handed none of Claude Code's words for a person declining" "no tool result in the session's output, so nothing was read" ;;
    *) check "kit: the model is handed none of Claude Code's words for a person declining" ok ;;
  esac
  if [ ! -e "$WORK/kit-proj/marker" ]; then check "kit: the command did not run, as the refusal says" ok
  else check "kit: the command did not run, as the refusal says" "its marker file was written"; fi
fi
finish
