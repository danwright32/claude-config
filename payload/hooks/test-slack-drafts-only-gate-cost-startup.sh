#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans settings.hooks.json
# Tests for slack-drafts-only-gate.sh and its rule, slack_drafts_only_gate.py: the gate that leaves
# sessions only able to save Slack drafts (claude-config#2302).
#
# On 2026-11-05 two sessions on the work MacBook each posted a Slack reply after Dan picked a "Post"
# option in a picker, and he did not know either had gone out; one had reworded the text after he
# chose. Dan: "it should only ever save as draft in slack, never send directly." The written rule
# alone did not stop it, and a rule that lives only in a prompt is a hope (L27).
#
# The payloads are in the PreToolUse shape the Playwright gate's suite measured on Claude Code
# 2.1.274 (session_id, transcript_path, cwd, permission_mode, hook_event_name, tool_name,
# tool_input, tool_use_id). The Slack tool names are the ones the two integrations list today: the
# Slack plugin's mcp__plugin_slack_slack__* and the claude.ai connector's mcp__claude_ai_Slack__*.
#
# Probing the gate by hand (claude-config#2794): drive it the way this suite does, by piping a
# hook payload into the wrapper, never by importing slack_drafts_only_gate from a Python script.
# The rule's own source names Slack's posting endpoints, so the gate refuses any script that
# imports it as one that posts, and setting PYTHONPATH only changes which refusal comes back
# (measured 2026-11-11). For example:
#   jq -n --arg c 'node tools/x.mjs a.ts' '{hook_event_name:"PreToolUse",tool_name:"Bash",
#     tool_input:{command:$c},cwd:"."}' | bash payload/hooks/slack-drafts-only-gate.sh; echo $?
# Exit 0 is allowed and 2 is refused, with the reason on stderr.
#
# test-slack-drafts-only-gate.sh held every check of the gate, 2,633 of them, until on 2026-11-24 it
# ran past run-all-tests.sh's 1,200 second wall limit on GitHub's runners in three runs of four,
# each time stopping the config sync between the two Macs: one piece held against a fixed deadline
# had grown to most of it (L315). Its sections are now six suites, each a run of them in their
# order, dealt by their own measured cost (claude-config#3575): -scripts, -written-files,
# -file-arguments, test-slack-drafts-only-gate.sh itself (the gate as a whole: /nudge, a payload it
# cannot read, its time budget, a crash, its wiring and its cost), -runners and -tools-cache. Every
# check is as it was, and a comment saying "above" or "below" means in whichever of the six holds it.
#
# The world they all run in (the gate under test, the throwaway folder and its judgement cache, the
# result line, and the fixtures one section makes and a section in another suite reads) is
# lib/slack-drafts-gate-harness.sh, the one place each of them takes it from. The helper functions
# are the one thing each holds a copy of, below, because the gate reads functions only where they
# are called.
#
# This suite now holds the gate as a whole: /nudge, a payload it cannot read, a call it cannot judge
# in time, a crash inside its walk, its wiring, the merge helper's line, and its cost (the claude-sync
# line and the command that starts this suite). The cost checks judge the command that starts this
# suite, so it keeps this name and the sections whose text makes that command the costliest to judge.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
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
. "$DIR/lib/slack-drafts-gate-cost-folder.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-folder.sh is missing. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# The helpers every case is driven through, copied as they are into each of the six suites: the
# gate knows a shell function only where the text calling it defines it (lib/unknown-program.py,
# #3304), so with these in a sourced file it would read `run_bash "<a command that posts>"` as an
# unknown program running that command, and refuse a plain run of this suite.
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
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
run_raw() { # run_raw <stdin text>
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
own_line=""
for own_suite in "$DIR/test-slack-drafts-only-gate.sh" "$DIR"/test-slack-drafts-only-gate-cost-*.sh; do
  [ -f "$own_suite" ] && own_line="$own_line${own_line:+ ; }bash $own_suite"
done
own_line_whole() {
  case " $own_line ; " in
    *" bash $DIR/test-slack-drafts-only-gate.sh ; "*" bash $DIR/$(basename "$0") ; "*) echo ok ;;
    *) echo "it is '$own_line'" ;;
  esac
}
check "the line judged is every suite the drafts gate's cost cases were dealt from, this one among them (#5659)" "$(own_line_whole)"
if [ -n "$CS" ] && [ -n "$REPO" ] && [ -f "$REPO/tests/test-claude-sync.sh" ]; then
  cost_folder_probe
  # The command that starts this suite (#3255). On 2026-11-20 the installed gate ran out of its 11
  # seconds on it on the personal MacBook, so this suite could not be started from a session: the
  # suite runs the gate's own source as a program some sixty times, and each run read it afresh.
  # Measured that day, the two gates back to back with a unit at 0.095 s: 63.6 to 66.1 units before
  # and 18.7 to 19.0 after (5 samples each; earlier that afternoon, with a unit at 0.15 to 0.17 s, the
  # gate before read 58.9 to 68.6, which is 10.2 to 10.7 of its 11 seconds). The limit is 1.41 times
  # the middle reading after, 18.9, rounded up, as the limit for the claude-sync suite is set (this
  # suite with the checks of #3255 in it read 19.2 to 19.6, 3 samples), and the copy of
  # the gate that holds no reading (made in the harness, the gate as it was) must be past it, on the step
  # clock so its seconds cannot run out first. Off macOS the limit is wider by the 77 to 57 the
  # claude-sync suite's limits were then (#3167; they were 91 and 67 from #3406 to 2026-11-26, and 27 times 91
  # over 67 is 36.7, the same 37): no Linux reading of this line existed when it was set, so each
  # run prints its reading below, and the limit is set again from those. This suite's own text is
  # what is judged, so the reading grows as the suite does (L323): a limit crossed by growth alone
  # is raised with the readings that show it, never by guessing.
  # Set again on 2026-11-24, when #3575 cut this suite to a quarter of its 6,561 lines and so moved
  # both readings the 27 was set between (L220): measured on the work MacBook, one run after another
  # at 1 minute load averages of 1.9 to 22, the command that starts this suite read 8.1, 8.1, 8.2,
  # 8.5, 8.7, 8.8 and 9.4 units (each the least of 3 samples; the highest sample 9.6), and the gate
  # that holds no reading 28.7, 29.3, 29.5, 30.9, 31.0, 32.0 and 33.4. The macOS limit is now near
  # the geometric midpoint of the highest of the first and the lowest of the second, the square root
  # of 9.6 times 28.7, 16.6, rounded to 17, which leaves 1.77 times of room above the one and 1.69
  # below the other. Off macOS the limit is set from Linux readings too, no longer from the macOS
  # one by the 91 over 67 above, which would give 24 and leave the gate that holds no reading too
  # close: the first CI run of this suite as it now is (run 45543054872, 2026-11-24) read 7.9 for the
  # first (samples 8.0, 8.1, 7.9) and 30.4 for the second, close to macOS, and that run's check
  # failed at the old 37, as it should. Before the cut two Linux runs read 24.3 and 35.0 for the
  # first and 80.5 and 95.5 for the second (runs 45447561839 and 45468757442), a wider spread than
  # macOS shows; cut by what the split cut macOS (8.2 over 24.1), that spread is about 8 to 12 and
  # 27 to 33. The Linux limit is 18, the geometric midpoint of 12 and 27: 2.2 times of room above
  # the 8.1 read and 1.69 below the 30.4, and 1.5 each way against that estimated spread. One
  # Linux run is thin, so each run still prints its readings, and the limit is set again from them.
  own_ceiling="$(cost_limit own-suite)"
  several="$several own-suite"
  # Only the first of the three cold judgements is made in this folder, empty until then, and it is
  # the one the warm check below asks for again. cost.py gives each later sample an empty folder of
  # its own, and fails the measurement when the cache says it answered any sample, so none of the
  # three readings held to the limit is a reading of the cache. Measured 2026-11-21 on the personal
  # MacBook: 20.0, 20.4 and 20.0 units, and then 1.9 for the warm check.
  own_warm="$(mktemp -d "$T/warm.XXXXXX")"
  cost="$(SLACK_GATE_COST_LABEL=own-suite SLACK_GATE_COST_SAMPLES=3 SLACK_GATE_CACHE_DIR="$own_warm" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" "$own_ceiling" --line "$own_line" 2>&1)"
  check "the line that starts test-slack-drafts-only-gate.sh and its cost suites is judged within $own_ceiling units of the yardstick on $(uname -s) (#3255)" "$cost"
  # Judged a second time with nothing changed, it is answered from the judgement cache, as the
  # claude-sync suite's command is above and inside the same 6 units (#3255). Until 2026-11-21 it
  # never was: the first of the three cold judgements above, the one made in this cache, was not
  # kept (the judgement cache part, in test-slack-drafts-only-gate-tools-cache.sh, says why), so
  # every asking cost the whole judgement.
  # Measured that day on the personal MacBook with a unit at 0.097 s, one cache for every reading:
  # 19.4 to 20.1 units each time before (5 readings), and 20.2 then 1.8, 1.8, 1.8, 1.8 after.
  cost="$(SLACK_GATE_COST_LABEL=own-suite-warm SLACK_GATE_CACHE_DIR="$own_warm" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" 6 --line "$own_line" 2>&1)"
  cost_case "judged a second time, the line that starts test-slack-drafts-only-gate.sh and its cost suites takes at most 6 units of the yardstick, from the cache (#3255)" "$cost"
  cost_folder_case
  check "judged from the repository folder, it is recorded with every other cost reading (#4991)" "$(grep -q '^own-suite-folder ' "$T/cost.log" && echo ok || echo "the cost log holds no own-suite-folder record")"
  # Its readings are printed with every other cost case's, in the one note at the end of this part
  # (#3170), which took the place of a note of its own when the note cap was full.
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
  # L411: installed in ~/.claude there is no checkout, so no suite to judge.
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
