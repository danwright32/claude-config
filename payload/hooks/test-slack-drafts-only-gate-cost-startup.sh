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
echo "slack drafts only: each command that starts test-slack-drafts-only-gate.sh or one of its cost suites is judged inside the gate's time (claude-config#3255)"
check "a copy of the gate that holds no reading is made for the checks of #3255 to be seen to fail on" \
  "$(if grep -q '^ONCE = False$' "$unheld_made/slack_drafts_only_gate.py" 2>/dev/null && ! grep -q '^ONCE = True$' "$unheld_made/slack_drafts_only_gate.py"; then echo ok; else echo "slack_drafts_only_gate.py has no line 'ONCE = True' to turn, so the copy at $unheld_made is not a gate that holds nothing"; fi)"
check "a suite with no case held to the reference gate unpacks none and prints nothing about it (#5659)" \
  "$(if [ -e "$T/reference" ] || [ -s "$T/reference.out" ]; then echo "it holds $T/reference or printed: $(cat "$T/reference.out" 2>/dev/null)"; else echo ok; fi)"
own_commands="$(own_suite_commands "$DIR")"
own_commands_whole() {
  local want missing=""
  for want in test-slack-drafts-only-gate.sh test-slack-drafts-only-gate-cost-lessons.sh \
    test-slack-drafts-only-gate-cost-startup.sh test-slack-drafts-only-gate-cost-sync-suite.sh; do
    grep -qxF "bash $DIR/$want" <<< "$own_commands" || missing="$missing $want"
  done
  if [ -z "$missing" ]; then echo ok; else echo "no command of its own starts$missing: '$own_commands'"; fi
}
own_replayed() {
  local dearer="$1" unit="$2" d
  shift 2
  d="$(mktemp -d "$T/own-replay.XXXXXX")" && mkdir "$d/cache" || { echo "no folder to replay in"; return; }
  python3 -B -c '
import json, sys
dearer, unit = float(sys.argv[1]), float(sys.argv[2])
print(json.dumps({"yard": [unit] * 11, "judgements": [{"seconds": float(s) * dearer, "said": ["miss: no signing key", "stored"]} for s in sys.argv[3:]]}))
' "$dearer" "$unit" "$@" > "$d/record.json"
  env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_COST_CHANGED SLACK_GATE_COST_SAMPLES=3 \
    SLACK_GATE_COST_LABEL=own-suite-replay SLACK_GATE_COST_LOG="$d/cost.log" SLACK_GATE_COST_REPLAY="$d/record.json" SLACK_GATE_CACHE_DIR="$d/cache" \
    python3 -B "$T/cost.py" "$HOOK" "$CS" "$(cost_limit own-suite Linux)" --line "bash $DIR/test-slack-drafts-only-gate.sh" 2>&1
}
own_replays() {
  local want="$1" runner dearer unit first second third said wrong=""
  while read -r runner dearer unit first second third; do
    [ "$want" = past ] || dearer=1
    said="$(own_replayed "$dearer" "$unit" "$first" "$second" "$third")"
    case "$want:$said" in
      within:ok|past:"judging it took"*) ;;
      *) wrong="$wrong${wrong:+; }$runner, $dearer times its seconds: $said" ;;
    esac
  done
  if [ -z "$wrong" ]; then echo ok; else echo "$wrong"; fi
}
own_runner_readings="EPYC-9V45 1.62 0.0769 0.699 0.682 0.668
EPYC-9V74 1.66 0.0968 0.829 0.817 0.968
Xeon-6975P-C 1.66 0.0864 0.733 0.736 0.735
Xeon-6973P-C 1.56 0.0941 0.850 0.861 0.857
EPYC-7763 1.89 0.1452 1.078 1.089 1.103"
check "every suite the drafts gate's cost cases were dealt from, this one among them, is judged as a command of its own, never joined to another (#5659, #5901)" "$(own_commands_whole)"
if [ -n "$CS" ] && [ -n "$REPO" ] && [ -f "$REPO/tests/test-claude-sync.sh" ]; then
  cost_folder_probe
  cost_times_probe
  cost_each_probe
  check "replayed, the dearest run GitHub's runners gave the gate unchanged, 1.021, 1.062 and 0.999 s at 0.0799 s a unit on an EPYC 9V45, is within the Linux limit (#5975)" \
    "$(own_replays within <<< "EPYC-9V45 1 0.0799 1.021 1.062 0.999")"
  check "replayed, the cheapest run each of GitHub's five runner types gave is within the Linux limit (#5975)" \
    "$(own_replays within <<< "$own_runner_readings")"
  check "replayed, those same runs made dearer by 56 to 89 percent, close to the least that takes each past it, fail on every runner type (#5975)" \
    "$(own_replays past <<< "$own_runner_readings")"
  own_ceiling="$(cost_limit own-suite)"
  several="$several own-suite"
  cost_each own-suite "$HOOK" "$own_ceiling" "$own_commands" -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING SLACK_GATE_COST_SAMPLES=3
  own_units="$each_units"
  own_dearest="$dearest"
  check "each command that starts test-slack-drafts-only-gate.sh or one of its cost suites is judged within $own_ceiling units of the yardstick on $(uname -s), the dearest recorded (#3255, #5901)" "$cost"
  cost="$(SLACK_GATE_COST_LABEL=own-suite-warm SLACK_GATE_CACHE_DIR="$dearest_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" 6 --line "$own_dearest" 2>&1)"
  cost_case "judged a second time, the dearest of them takes at most 6 units of the yardstick, from the cache (#3255, #5901)" "$cost"
  cost_folder_case
  check "judged from the repository folder, it is recorded with every other cost reading (#4991)" "$(grep -q '^own-suite-folder ' "$T/cost.log" && echo ok || echo "the cost log holds no own-suite-folder record")"
  if [ -f "$unheld_made/slack-drafts-only-gate.sh" ]; then
    cost_each own-suite-unheld "$unheld_made/slack-drafts-only-gate.sh" "$own_ceiling" "$own_dearest" SLACK_GATE_COST_HELD_PAST=1 SLACK_GATE_COST_ATTEMPTS=1 HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000
    case "$cost" in
      "judging it took"*) cost=ok ;;
      ok) cost="the gate that holds no reading read within $own_ceiling, so this limit passes the gate as it was before #3255: $(grep '^own-suite-unheld' "$T/cost.log")" ;;
    esac
    check "a gate that holds no reading is past the $own_ceiling unit limit for the dearest of those commands on $(uname -s) (#3255, #5901)" "$cost"
  else
    check "a gate that holds no reading is past the $own_ceiling unit limit for the dearest of those commands on $(uname -s) (#3255, #5901)" "the copy that holds no reading was not made at $unheld_made, so this limit was not seen to fail"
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
[ -z "${own_units:-}" ] || suite_note "test-slack-drafts-only-gate.sh and its cost suites judged one command at a time on $(uname -s), in units of the yardstick: from /, $own_units; from the repository folder, ${folder_units:-none read} (#5901)"

echo
sdg_harness_result
