#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/slack-drafts-gate-cost-reads.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-reads.sh is missing, so what the cost cases judged cannot be read. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so no wait here would have a ceiling. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/slack-drafts-gate-cost-folder.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-folder.sh is missing. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() {
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

. "$DIR/lib/slack-drafts-gate-cost-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-harness.sh is missing, so the cost cases have no limits, no cost.py and no reference gate. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
echo "slack drafts only: the line that starts test-slack-drafts-only-gate.sh and its cost suites is judged inside the gate's time (claude-config#3255)"
check "a copy of the gate that holds no reading is made for the checks of #3255 to be seen to fail on" \
  "$(if grep -q '^ONCE = False$' "$unheld_made/slack_drafts_only_gate.py" 2>/dev/null && ! grep -q '^ONCE = True$' "$unheld_made/slack_drafts_only_gate.py"; then echo ok; else echo "slack_drafts_only_gate.py has no line 'ONCE = True' to turn, so the copy at $unheld_made is not a gate that holds nothing"; fi)"
check "a suite with no case held to the reference gate unpacks none and prints nothing about it (#5659)" \
  "$(if [ -e "$T/reference" ] || [ -s "$T/reference.out" ]; then echo "it holds $T/reference or printed: $(cat "$T/reference.out" 2>/dev/null)"; else echo ok; fi)"
own_line=""
for own_suite in "$DIR/test-slack-drafts-only-gate.sh" "$DIR"/test-slack-drafts-only-gate-cost-*.sh; do
  [ -f "$own_suite" ] && own_line="$own_line${own_line:+ ; }bash $own_suite"
done
own_line_whole() {
  local want missing=""
  for want in test-slack-drafts-only-gate.sh test-slack-drafts-only-gate-cost-lessons.sh \
    test-slack-drafts-only-gate-cost-startup.sh test-slack-drafts-only-gate-cost-sync-suite.sh; do
    case " $own_line ; " in *" bash $DIR/$want ; "*) ;; *) missing="$missing $want" ;; esac
  done
  if [ -z "$missing" ]; then echo ok; else echo "it leaves out$missing: '$own_line'"; fi
}
check "the line judged is every suite the drafts gate's cost cases were dealt from, this one among them (#5659)" "$(own_line_whole)"
if [ -n "$CS" ] && [ -n "$REPO" ] && [ -f "$REPO/tests/test-claude-sync.sh" ]; then
  cost_folder_probe
  cost_times_probe
  own_ceiling="$(cost_limit own-suite)"
  several="$several own-suite"
  own_warm="$(mktemp -d "$T/warm.XXXXXX")"
  cost="$(SLACK_GATE_COST_LABEL=own-suite SLACK_GATE_COST_SAMPLES=3 SLACK_GATE_CACHE_DIR="$own_warm" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" "$own_ceiling" --line "$own_line" 2>&1)"
  check "the line that starts test-slack-drafts-only-gate.sh and its cost suites is judged within $own_ceiling units of the yardstick on $(uname -s) (#3255)" "$cost"
  cost="$(SLACK_GATE_COST_LABEL=own-suite-warm SLACK_GATE_CACHE_DIR="$own_warm" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" 6 --line "$own_line" 2>&1)"
  cost_case "judged a second time, the line that starts test-slack-drafts-only-gate.sh and its cost suites takes at most 6 units of the yardstick, from the cache (#3255)" "$cost"
  cost_folder_case
  check "judged from the repository folder, it is recorded with every other cost reading (#4991)" "$(grep -q '^own-suite-folder ' "$T/cost.log" && echo ok || echo "the cost log holds no own-suite-folder record")"
  if [ -f "$unheld_made/slack-drafts-only-gate.sh" ]; then
    cost="$(SLACK_GATE_COST_LABEL=own-suite-unheld SLACK_GATE_COST_HELD_PAST=1 SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$(mktemp -d "$T/cold.XXXXXX")" HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 python3 -B "$T/cost.py" "$unheld_made/slack-drafts-only-gate.sh" "$CS" "$own_ceiling" --line "$own_line" 2>&1)"
    case "$cost" in
      "judging it took"*) cost=ok ;;
      ok) cost="the gate that holds no reading read within $own_ceiling, so this limit passes the gate as it was before #3255: $(grep '^own-suite-unheld' "$T/cost.log")" ;;
    esac
    check "a gate that holds no reading is past the $own_ceiling unit limit for the line that starts test-slack-drafts-only-gate.sh and its cost suites on $(uname -s) (#3255)" "$cost"
  else
    check "a gate that holds no reading is past the $own_ceiling unit limit for the line that starts test-slack-drafts-only-gate.sh and its cost suites on $(uname -s) (#3255)" "the copy that holds no reading was not made at $unheld_made, so this limit was not seen to fail"
  fi
else
  echo "SUITE-PART-UNMEASURED #2918: no claude-config checkout with tests/test-claude-sync.sh beside this suite, so the time to judge it was not measured"
fi
cost_doctors=""
. "$DIR/lib/slack-drafts-gate-cost-notes.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-notes.sh is missing, so this suite's cost readings cannot be printed or checked. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo
sdg_harness_result
