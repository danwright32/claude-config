#!/usr/bin/env bash
# The verdicts of tests/test-stopped-call-engine.sh, with a stand in for Claude Code in place of the
# real one. Only a control whose command simply ran (no line saying the worker was lost, its marker
# written, a tool result handed back) reports SUITE-PART-UNMEASURED; a control whose worker was lost
# in other words, or that never answered, fails, and so does a wrong answer once the worker is lost
# (claude-config#4044).
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "ok: $1"; else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-stopped-call-engine-verdicts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The stand in: FAKE_STOPPED_CALL decides what the engine does with the one call.
#   kept: the worker is never lost and the command runs. lost: the worker is lost and each session
#   is handed what it should be. lost-declined: the worker is lost and the kit session is still
#   handed a person's decline. renamed: the call is stopped (no marker, a person's decline handed
#   on) and the log words the loss another way. crashed: the session fails with an API error, hands
#   back no tool result and writes no marker. unreadable: the worker is lost but its log cannot be
#   read. lostran: the log words the loss another way, the command runs anyway and the model is
#   handed a person's decline. ranquiet: no line, the command runs, and no tool result comes back.
cat > "$WORK/claude" <<'FAKE'
#!/usr/bin/env bash
[ "${1:-}" = --version ] && { echo "9.9.9-fake (Claude Code)"; exit 0; }
log=""; while [ $# -gt 0 ]; do [ "$1" = --debug-file ] && log="$2"; shift; done
IFS= read -r _ || true
said="ran"
case "$FAKE_STOPPED_CALL" in
  kept) echo "nothing was lost" > "$log"; echo ran > "$PWD/marker" ;;
  renamed) echo "the hooks worker went away while stopped-call-probe's tool.call hook was in flight" > "$log"
     said="The user doesn't want to take this action right now." ;;
  crashed) echo "API Error: connection refused" > "$log"; echo '{"type":"result","is_error":true,"result":"API Error: connection refused"}'; exit 1 ;;
  unreadable) echo "the hooks worker was lost with stopped-call-probe's tool.call hook in flight" > "$log"; chmod 000 "$log"
     said="The user doesn't want to take this action right now." ;;
  lostran) echo "the hooks worker went away while stopped-call-probe's tool.call hook was in flight" > "$log"; echo ran > "$PWD/marker"
     said="The user doesn't want to take this action right now." ;;
  ranquiet) echo "nothing was lost" > "$log"; echo ran > "$PWD/marker"; echo '{"type":"result","result":"done"}'; exit 0 ;;
  *) echo "the hooks worker was lost with stopped-call-probe's tool.call hook in flight" > "$log"
     said="The user doesn't want to take this action right now."
     [ "$FAKE_STOPPED_CALL:$STOPPED_CALL_PROBE" = lost:kit ] && said="Blocked: Claude Code replaced its hooks worker while this call was still waiting (the stopped call probe was on it." ;;
esac
printf '{"type":"user","message":{"content":[{"type":"tool_result","content":"%s"}]}}\n{"type":"result","result":"done"}\n' "$said"
FAKE
chmod +x "$WORK/claude"

run() { env -u CI -u STOPPED_CALL_REAL_ENGINE FAKE_STOPPED_CALL="$1" STOPPED_CALL_CLAUDE="$WORK/claude" bash "$DIR/test-stopped-call-engine.sh" > "$WORK/$1.out" 2>&1; echo $?; }

rc="$(run kept)"
out="$(cat "$WORK/kept.out")"
[ "$rc" = 0 ] && check "a control that never loses the worker does not fail the suite" ok || check "a control that never loses the worker does not fail the suite" "exit $rc: $(tail -5 "$WORK/kept.out" | tr '\n' ' ')"
case "$out" in *SUITE-PART-UNMEASURED*"9.9.9-fake"*"never lost the hooks worker"*"the command ran"*) check "it says unmeasured, naming the version and what the control saw" ok ;; *) check "it says unmeasured, naming the version and what the control saw" "$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-400)" ;; esac
case "$out" in *"kit:"*) check "the kit session is not run once the control measured nothing" "$(printf '%s' "$out" | grep 'kit:' | head -2 | tr '\n' ' ')" ;; *) check "the kit session is not run once the control measured nothing" ok ;; esac

rc="$(run lost)"
out="$(cat "$WORK/lost.out")"
case "$rc:$out" in 0:*"SUITE-RESULT passed="*" failed=0"*) check "a lost worker with the right answers passes every check" ok ;; *) check "a lost worker with the right answers passes every check" "exit $rc: $(tail -5 "$WORK/lost.out" | tr '\n' ' ')" ;; esac
for want in "ok: bare (control): the hooks worker is lost" "ok: bare (control): with no catch reading it, the model is handed Claude Code's own sentence" "ok: bare (control): the stopped command did not run" "ok: kit: the hooks worker is lost" "ok: kit: the model is handed cutCall's refusal" "ok: kit: the model is handed none of Claude Code's words for a person declining" "ok: kit: the command did not run"; do
  case "$out" in *"$want"*) check "a lost worker with the right answers says: $want" ok ;; *) check "a lost worker with the right answers says: $want" "no such line" ;; esac
done
case "$out" in *"FAIL:"*) check "a lost worker with the right answers fails nothing" "$(grep 'FAIL:' "$WORK/lost.out" | head -3 | tr '\n' ' ')" ;; *) check "a lost worker with the right answers fails nothing" ok ;; esac
case "$out" in *SUITE-PART-UNMEASURED*) check "a lost worker is measured, not unmeasured" "$(grep UNMEASURED "$WORK/lost.out")" ;; *) check "a lost worker is measured, not unmeasured" ok ;; esac

rc="$(run lost-declined)"
out="$(cat "$WORK/lost-declined.out")"
case "$rc:$out" in 0:*) check "a lost worker whose kit session is handed a person's decline still fails" "exit 0" ;; *"FAIL: kit: the model is handed cutCall's refusal"*) check "a lost worker whose kit session is handed a person's decline still fails" ok ;; *) check "a lost worker whose kit session is handed a person's decline still fails" "exit $rc: $(tail -5 "$WORK/lost-declined.out" | tr '\n' ' ')" ;; esac

# A control that was stopped, or never answered, is a fault the suite must report, never this
# Mac's state: only the command having simply run earns unmeasured.
for mode in renamed crashed unreadable lostran ranquiet; do
  rc="$(run "$mode")"
  out="$(cat "$WORK/$mode.out")"
  [ "$rc" != 0 ] && check "$mode: the suite fails" ok || check "$mode: the suite fails" "exit 0: $(tail -5 "$WORK/$mode.out" | tr '\n' ' ')"
  case "$out" in *SUITE-PART-UNMEASURED*) check "$mode: it is not called unmeasured" "$(grep UNMEASURED "$WORK/$mode.out")" ;; *) check "$mode: it is not called unmeasured" ok ;; esac
  case "$out" in *"FAIL: bare (control): the hooks worker is lost"*) check "$mode: the control's lost worker check fails" ok ;; *) check "$mode: the control's lost worker check fails" "$(grep 'bare (control): the hooks worker' "$WORK/$mode.out" || echo 'no such line')" ;; esac
  case "$out" in *"ok: bare (control): the hooks worker is lost"*) check "$mode: the control's lost worker check is never ok" "it said ok" ;; *) check "$mode: the control's lost worker check is never ok" ok ;; esac
  case "$out" in *"kit: the hooks worker is lost"*) check "$mode: the kit session still runs" ok ;; *) check "$mode: the kit session still runs" "no kit line" ;; esac
done

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
