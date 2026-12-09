#!/usr/bin/env bash
# The verdicts of tests/test-stopped-call-engine.sh, with a stand in for Claude Code in place of the
# real one: a control that never loses the hooks worker reports SUITE-PART-UNMEASURED and does not
# fail, and once the control does lose it a wrong answer still fails (claude-config#4044).
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "ok: $1"; else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-stopped-call-engine-verdicts.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The stand in: FAKE_STOPPED_CALL decides what the engine does with the one call.
#   kept: the worker is never lost and the command runs. lost: the worker is lost and each session
#   is handed what it should be. lost-declined: the worker is lost and the kit session is still
#   handed a person's decline.
cat > "$WORK/claude" <<'FAKE'
#!/usr/bin/env bash
[ "${1:-}" = --version ] && { echo "9.9.9-fake (Claude Code)"; exit 0; }
log=""; while [ $# -gt 0 ]; do [ "$1" = --debug-file ] && log="$2"; shift; done
IFS= read -r _ || true
said="ran"
case "$FAKE_STOPPED_CALL" in
  kept) echo "nothing was lost" > "$log"; echo ran > "$PWD/marker" ;;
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
case "$rc:$out" in 0:*"SUITE-RESULT passed=7 failed=0"*) check "a lost worker with the right answers passes every check" ok ;; *) check "a lost worker with the right answers passes every check" "exit $rc: $(tail -5 "$WORK/lost.out" | tr '\n' ' ')" ;; esac
case "$out" in *SUITE-PART-UNMEASURED*) check "a lost worker is measured, not unmeasured" "$(grep UNMEASURED "$WORK/lost.out")" ;; *) check "a lost worker is measured, not unmeasured" ok ;; esac

rc="$(run lost-declined)"
out="$(cat "$WORK/lost-declined.out")"
case "$rc:$out" in 0:*) check "a lost worker whose kit session is handed a person's decline still fails" "exit 0" ;; *"FAIL: kit: the model is handed cutCall's refusal"*) check "a lost worker whose kit session is handed a person's decline still fails" ok ;; *) check "a lost worker whose kit session is handed a person's decline still fails" "exit $rc: $(tail -5 "$WORK/lost-declined.out" | tr '\n' ' ')" ;; esac

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
