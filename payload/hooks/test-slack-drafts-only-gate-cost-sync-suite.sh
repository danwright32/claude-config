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
echo "slack drafts only: bash tests/test-claude-sync.sh is judged inside the gate's time (claude-config#2918)"

# Since #2911 the gate reads every file the claude-sync suite sources, and judging
# `bash tests/test-claude-sync.sh` took 7.5 s of the 11 s budget at a load of 14, and ran out of it on
# a slow CI runner (PR #2917, 2026-11-13). Profiled, the time was work repeated per name, per local
# and per command over the same text, now done once (#2918). Held in units of the fixed yardstick, as
# above, so no load moves it: at 0.095 s a unit on the personal MacBook the 11 s budget is about 116
# units, and the limit of 67 is about 58 percent of it, which leaves a machine 1.7 times as slow per
# unit inside the budget. Measured on 2026-11-13 in readings of claude-sync: about 22 before #2918
# (21.5 to 24 under load), about 15 after; on 2026-11-15 in units: 44.8 to 45.7 at a load of 11.
#
# THE LIMIT IS 67 ON macOS, BY THE LEAST YARDSTICK SAMPLE, AND OFF IT A LINE BY THE RUNNER'S SPEED,
# BY THE MEDIAN (#3863; the line and its measurement are at cost_limit above). From 2026-11-26
# until then Linux was 83.2 by the median (#3406, Dan's choice of 2026-11-26, "3.65.1 Median, limit
# 83.2, Linux only (Recommended)"; the measurement is at cost_unit above), and before that 91 by
# the least sample, set as follows.
#
# 67 ON macOS AND 91 OFF IT, BOTH BY THE LEAST SAMPLE (#3406, Dan's choice of 2026-11-23: "Top reading plus 15%
# (Recommended)"). Each is the highest reading that platform gave with the gate as it has been
# since #3486, times 1.15, to the nearest unit. macOS: 58.3, on the work MacBook (57.3 and 58.3 at
# a load of 2 to 4, 2026-11-23; the personal MacBook read 54.5 to 56.7 that day), so 67. Linux:
# 78.9, the highest of CI's three readings that day: 74.2 (run 45288689074), then 78.9 and, for
# the same commit run again, 73.3 (run 45295975472, both attempts), so 91. One machine moves about
# 7 percent between runs of the same code (those two), so each limit sits about two such moves
# above its highest reading. Read once more before the limits went in, on main at f8ae7710f9 and
# the pull requests of that evening: the personal MacBook 55.1 and 55.3 (two whole runs of this
# suite at a load of 34 to 181); Linux 74.8 for main's own tree (run 45308408783) and 63.8, 64.0,
# 65.2, 67.4 and 67.9 on five pull request runs (45302832678, 45311844748, 45303036287,
# 45305899804, 45311774478). So Linux read from about 64 to 79 on the same gate code: the
# yardstick does not cancel the runner's speed there, and across those nine runs the slower the
# runner, the lower the reading, from 78.9 at 0.078 s a unit to 63.8 at 0.162 s. The highest
# readings come from the fastest runners.
# What fails it: the least of three cold judgements past the limit, which is a gate about 15
# percent slower than the highest reading above, and about a fifth slower than the middle ones (56
# on the personal MacBook, 74 on Linux); the slowed gate check below shows one failing it (114 on
# the personal MacBook and 128 to 144 on Linux that evening). On a runner whose unit is past about
# 0.12 s, 91 units is more than the gate's own 11 s budget, so there a gate inside the limit can
# run out of its seconds first; cost.py then reads the line again on the step clock and holds
# those units to the same limit (#3170). Five of the six runners read that evening were that slow,
# and the judgement took 9.5 to 10.4 s of the 11 on each.
#
# BEFORE THAT: 57 and 77 (#3167, Dan's choice of 2026-11-17), each 1.41 times that day's reading,
# 40.3 on macOS (the mean of 15) and 54.3 on Linux (the middle of five passing runs). Work added to
# the gate since took the readings to within 2 percent of both (#3406: 55 to 56 on the personal
# MacBook, 77.7 to 81.4 on Linux), #3486 took 3 to 6 units back out, and what was left still crossed
# them from run to run on unchanged code: 57.3 and 58.3 on the work MacBook, 78.9 on Linux.
#
# WHERE EVERY SAMPLE RAN OUT OF THE GATE'S SECONDS, THE CASE IS UNMEASURED (#3406, Dan's decision of
# 2026-11-26, "3.60.1 Read it as unmeasured"). Over about 50 pull request runs on 2026-11-26 every red
# here began with a judgement that ran out of the gate's 11 seconds on the runner and was then read
# on the step clock; first judgements that finished inside them read 66.8 to 88.5 and none failed,
# with the gate's work the same count on every run. So cost.py, asked with SLACK_GATE_COST_RAN_OUT_UNMEASURED=1,
# answers unmeasured where all its samples were read on the step clock and the least is past the
# limit, and this suite prints that as a SUITE-PART-UNMEASURED line, as the cached twin below does.
# A sample that finished inside the seconds still fails it past the limit, and
# tools/ci-cold-cost-streak.sh turns main red when its last trees were all unmeasured here.
cold_ceiling="$(cost_limit suite-cold)"
# And the yardstick sample that limit is in, the median off macOS since 2026-11-26 (cost_unit).
cold_unit="$(cost_unit suite-cold)"
# The limit in words, for the names of the checks held to it (#3863).
cold_within="$(limit_words "$cold_ceiling" "$cold_unit")"
if [ -n "$CS" ] && [ -n "$REPO" ] && [ -f "$REPO/tests/test-claude-sync.sh" ]; then
  warm="$(mktemp -d "$T/warm.XXXXXX")"
  # BOTH GATES JUDGE THE REFERENCE COMMIT'S COPY OF THE SUITE (#4870). This tree's copy reaches this
  # tree's claude-sync and hooks/lib, and a program the suite names by path is read in full, so
  # judged against the reference gate's reading of the commit's own copy, any edit to those would
  # move the share with no change to the gate. On one frozen input the share moves only when the
  # gate's code does. This tree's copy is judged after it (suite-live, below), watched over main's
  # runs. With no reference tree there is no frozen copy, and the case judges this tree's copy in
  # units.
  if [ -n "$ref_tree" ]; then
    cold_cache="$(mktemp -d "$T/frozen.XXXXXX")"; cold_cmd="bash $ref_tree/tests/test-claude-sync.sh"
    cold_copy=", both gates judging its copy at ${ref_commit:0:9}"; warm_phases="$T/phases-live.log"
    # The words the cold note and the phases notes give for which copy each one reports.
    cold_as=" as it stands at ${ref_commit:0:9}"
  else
    cold_cache="$warm"; cold_cmd="bash $REPO/tests/test-claude-sync.sh"; cold_copy=""; warm_phases="$T/phases.log"; cold_as=""
  fi
  ref_on suite-cold "$cold_cmd"
  cost="$(SLACK_GATE_COST_LABEL=suite-cold SLACK_GATE_COST_UNIT="$cold_unit" SLACK_GATE_COST_RAN_OUT_UNMEASURED=1 SLACK_GATE_PHASE_LOG="$T/phases.log" SLACK_GATE_CACHE_DIR="$cold_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" "$cold_ceiling" --line "$cold_cmd" 2>&1)"
  # tools/ci-cold-cost-streak.sh finds this case's unmeasured line by its start, "#3406: bash
  # tests/test-claude-sync.sh is judged within", and its suite holds the two equal. suite-live's
  # line starts the same way, so the streak reads either one running out.
  ref_off
  # The name says what held this run of the case; every later check named with $cold_within is held
  # to the limit in units, so those words are put back after it.
  cold_units_within="$cold_within"
  cold_within="$(within suite-cold "$cold_units_within")"
  cost_case "bash tests/test-claude-sync.sh is judged within $cold_within on $(uname -s)$cold_copy (#2918, #3167, #4054, #4870)" "$cost" "#3406"; cold_cost="$cost"
  cold_within="$cold_units_within"
  # What the cold judgement asked about, from the judgement its cache kept (#4870): with a reference
  # tree, the reference commit's copy of the suite and no path of this checkout, so an edit here
  # cannot move the share. A judgement that ran out of the gate's seconds is not kept, so there it
  # is not known, and the run says so (L411).
  if [ -n "$ref_tree" ]; then
    # control_cache is the control the lesson rows are read against, made where they are.
    cold_reads="$(reads_under "$cold_cache" "$REPO" count "$control_cache")/$(reads_under "$cold_cache" "$ref_tree")"
    case "$cold_reads" in
      0/[1-9]*) check "the cold judgement of bash tests/test-claude-sync.sh asks about the reference commit's copy and no path of this checkout, so an edit here cannot move its share (#4870)" ok ;;
      *"none kept"*) echo "SUITE-PART-UNMEASURED #4870: the cold judgement of bash tests/test-claude-sync.sh kept no judgement in its cache, having run out of the gate's seconds, so which copy of the suite it read is not known" ;;
      *) check "the cold judgement of bash tests/test-claude-sync.sh asks about the reference commit's copy and no path of this checkout, so an edit here cannot move its share (#4870)" "it asked about ${cold_reads%%/*} path(s) of this checkout ($(reads_under "$cold_cache" "$REPO" list "$control_cache")) and ${cold_reads#*/} of the reference commit's copy ($ref_tree)" ;;
    esac
    # THIS TREE'S OWN COPY (suite-live, #4870), read against a limit of its own and printed with the
    # other cases, failing no run alone: it moves with every edit to what it reads, so main's runs
    # watch its share instead (tools/gate-cost-rows.py), where a sustained rise turns main red. Its
    # name starts as the cold case's, so tools/ci-cold-cost-streak.sh reads it running out too.
    live_ceiling="$(cost_limit suite-live)"
    live_within="$(limit_words "$live_ceiling" "$(cost_unit suite-live)")"
    cost="$(SLACK_GATE_COST_LABEL=suite-live SLACK_GATE_COST_UNIT="$(cost_unit suite-live)" SLACK_GATE_COST_RAN_OUT_UNMEASURED=1 SLACK_GATE_PHASE_LOG="$warm_phases" SLACK_GATE_CACHE_DIR="$warm" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" "$live_ceiling" --line "bash $REPO/tests/test-claude-sync.sh" 2>&1)"
    live_case "bash tests/test-claude-sync.sh is judged within $live_within on $(uname -s), this tree's copy of it, watched over main's runs and failing no run alone (#2918, #3167, #4870)" "$cost"
    live_reads="$(reads_under "$warm" "$REPO")"
    case "$live_reads" in
      [1-9]*) check "this tree's copy of bash tests/test-claude-sync.sh is judged too, asking about this checkout's paths (#4870)" ok ;;
      "none kept") echo "SUITE-PART-UNMEASURED #4870: the cold judgement of this tree's bash tests/test-claude-sync.sh kept no judgement in its cache, having run out of the gate's seconds, so which copy of the suite it read is not known" ;;
      *) check "this tree's copy of bash tests/test-claude-sync.sh is judged too, asking about this checkout's paths (#4870)" "it asked about $live_reads path(s) of this checkout ($REPO)" ;;
    esac
    # Where its time went, as for the cold judgement below, printed in the same note (#3170).
    live_phases="$(grep -c '^phases: ' "$warm_phases" 2>/dev/null || true)"
    if [ "${live_phases:-0}" -ge 1 ] 2>/dev/null; then
      live_phase_notes="$(sed -n "s/^phases: /drafts gate phases on $(uname -s), bash tests\/test-claude-sync.sh as this tree has it cold (#3170): /p" "$warm_phases")"
      live_phases=ok
    else
      live_phases="the gate wrote no phases line to SLACK_GATE_PHASE_LOG: $(cat "$warm_phases" 2>&1)"
    fi
    check "the cold judgement of this tree's bash tests/test-claude-sync.sh says where its time went (#3170, #4870)" "$live_phases"
  fi
  # The reading, on a passing run too (#3167). run-all-tests prints a suite's output only when it
  # fails, so until 2026-11-17 CI's log held this measurement only for runs past the ceiling, and the
  # runner's own distribution, the premise of the ceiling (L316), could not be read from any log. A
  # SUITE-NOTE is the one line the runner prints under a passing suite (#505). Composed from the cost
  # log by matching, so a change to that log's shape that matches nothing is a failure here rather
  # than a note that silently stops (L100).
  case "$cold_cost" in
    "the line was refused"*) cold_note="refused it: ${cold_cost:0:160}" ;;
    *) cold_note="$(sed -n 's/^suite-cold .*: \([0-9][0-9.]* (.*)\)$/at \1/p' "$T/cost.log" | sed -n 1p)" ;;
  esac
  if [ -n "$cold_note" ]; then
    cold_note_text="$(printf 'drafts gate on %s, bash tests/test-claude-sync.sh%s from an empty cache: %s (#3167)' "$(uname -s)" "$cold_as" "$cold_note")"
    suite_note "$cold_note_text"
    cold_note=ok
  else
    cold_note="no suite-cold line in the cost log to print: $(cat "$T/cost.log" 2>&1)"
  fi
  check "the cold reading of bash tests/test-claude-sync.sh is printed for a passing run too (#3167)" "$cold_note"
  # Where that judgement's time went, phase by phase (#3170): the gate writes one line per judgement
  # to SLACK_GATE_PHASE_LOG, collected here for each cold judgement cost.py made and printed at the
  # end of this part, so a slow runner's log says which part of the gate grew. The warm judgement
  # below reads this judgement's cache back, the frozen copy's where there is a reference tree
  # (#4932), and names this same file, since the variable is part of the cache's key.
  cold_phases="$(grep -c '^phases: ' "$T/phases.log" 2>/dev/null || true)"
  if [ "${cold_phases:-0}" -ge 1 ] 2>/dev/null; then
    # Printed after the note with every cost reading, below, in one note with this tree's copy's:
    # one entry per cold judgement, so more than one when the first was past its limit, and the
    # note cap must never drop the readings for them (#3170).
    phase_notes="$(sed -n "s/^phases: /drafts gate phases on $(uname -s), bash tests\/test-claude-sync.sh$cold_as cold (#3170): /p" "$T/phases.log")"
    cold_phases=ok
  else
    cold_phases="the gate wrote no phases line to SLACK_GATE_PHASE_LOG: $(cat "$T/phases.log" 2>&1)"
  fi
  check "the cold judgement of bash tests/test-claude-sync.sh says where its time went (#3170)" "$cold_phases"
  # Timing its phases is work the gate does only when asked, so the reference gate is asked too, in
  # a file of its own: handed to the tree's side alone, the same code read dearer than itself.
  if [ -n "$ref_tree" ]; then
    ref_phases="$(grep -c '^phases: ' "$T/phases.log.reference" 2>/dev/null || true)"
    check "the reference gate's cold readings are timed phase by phase as the tree's are, so the two are the same work (#4054)" \
      "$(if [ "${ref_phases:-0}" -ge 2 ] 2>/dev/null; then echo ok; else echo "${ref_phases:-0} phases line(s) from the reference gate in $T/phases.log.reference, and it was read at least twice"; fi)"
  fi
  # The limit this platform got still fails on a real slowdown (#3167, L1): the copy of the gate whose
  # reader burns ten times its own time again, made above, judging the same line, once. It counts its
  # steps rather than seconds (SLACK_GATE_TICK_BUDGET under a test run), so the gate's own 11 s budget
  # cannot refuse it first and the units decide. Measured 2026-11-17: 95.6 units on the personal
  # MacBook against 41.0 for the gate itself.
  if [ -f "$T/slow-gate/slack-drafts-only-gate.sh" ]; then
    slowed_cache="$(row_cache)"
    cost="$(SLACK_GATE_COST_LABEL=suite-slowed SLACK_GATE_COST_HELD_PAST=1 SLACK_GATE_COST_UNIT="$cold_unit" SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$slowed_cache" HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 python3 -B "$T/cost.py" "$T/slow-gate/slack-drafts-only-gate.sh" "$CS" "$cold_ceiling" --line "$cold_cmd" 2>&1)"
    case "$cost" in
      "judging it took"*) cost=ok ;;
      ok) cost="the slowed gate read within $cold_within so this limit passes a gate that slow: $(grep '^suite-slowed' "$T/cost.log")" ;;
    esac
    check "a gate whose reader is eleven times as slow is past the limit of $cold_within for bash tests/test-claude-sync.sh on $(uname -s) (#3167)" "$cost"
    frozen_reads suite-slowed "$(dirname "$slowed_cache")" "$T/slow-gate"
  else
    # With a claude-sync to judge the copy is always made above, so its absence is a fault, not a skip.
    check "a gate whose reader is eleven times as slow is past the limit of $cold_within for bash tests/test-claude-sync.sh on $(uname -s) (#3167)" "the slowed copy of the gate was not made at $T/slow-gate, so this limit was not seen to fail"
  fi
  # A cached case's answer goes through cost_case above: where the cache it was handed was never
  # filled, it is unmeasured.
  # Judged again with nothing changed, it is answered from the judgement cache: every file it read
  # and every disk test it answered is checked again, and nothing is walked.
  warm_cache="$cold_cache"
  cost="$(SLACK_GATE_COST_LABEL=suite-warm SLACK_GATE_PHASE_LOG="$T/phases.log" SLACK_GATE_CACHE_DIR="$warm_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" 6 --line "$cold_cmd" 2>&1)"
  cost_case "judged a second time, bash tests/test-claude-sync.sh takes at most 6 units of the yardstick, from the cache (#2918)" "$cost"
  frozen_reads suite-warm "$warm_cache"
  # What a cached case answers, on doctored records in place of the gate (#3170, L1): cost.py's own
  # loop and verdict, replayed (SLACK_GATE_COST_REPLAY), so no gate runs and each takes a fraction of
  # a second. The first is run 44965167694's own record (2026-11-21, a Linux runner at 0.151 s a
  # unit): the cold judgement ran out after 10.4 s, and the cached case's samples read 52.0 units,
  # where the cache traced "miss: no entry | stored", and then 1.7 from the cache. It failed there,
  # and it is the state the case cannot set (L411), so it is unmeasured, with those figures. Every
  # other miss still fails, because a miss is what these cases exist to catch: the same samples with
  # no record that the filling judgement ran out (the entry should have been there), an entry that
  # was there and not used, a stale entry, and an entry stored by the first sample that the next did
  # not read back. The folder each is handed holds one kept parse and no judgement, which is what a
  # judgement that runs out late leaves (measured on the personal MacBook, 2026-11-21, with a copy
  # of the gate whose budget is 1 s); one that runs out early leaves the folder empty and the next
  # asking traces "miss: no signing key" (the same copy at 0.2 s), which is replayed too.
  replay_cached() {  # <ran-out|kept> <parse|empty> <the judgements, a JSON list>: cost.py's answer
    local d
    d="$(mktemp -d "$T/replay.XXXXXX")" && mkdir "$d/cache" || { echo "no folder to replay in"; return; }
    [ "$2" = empty ] || : > "$d/cache/parse-kept"
    [ "$1" = kept ] || printf 'cache\tsuite-cold\t10.4 s at 0.151 s a unit\n' > "$d/cost-cache-unfilled.log"
    printf '%s\n' "$3" > "$d/judgements.json"
    SLACK_GATE_COST_LABEL=replay SLACK_GATE_COST_LOG="$d/cost.log" SLACK_GATE_COST_REPLAY="$d/judgements.json" SLACK_GATE_CACHE_DIR="$d/cache" \
      env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$CS" 6 --line "bash tests/test-claude-sync.sh" 2>&1
    sed 's/^/logged: /' "$d/cost.log" 2>/dev/null
  }
  replayed() {  # <the check's name> <a pattern its answer must match> <the answer>
    # shellcheck disable=SC2254
    case "$3" in
      $2) check "$1" ok ;;
      *) check "$1" "cost.py answered: ${3:0:700}" ;;
    esac
  }
  rp_miss() { printf '{"units": 52.0, "said": ["qos: not raised: not macOS", "miss: %s", "stored"]}' "$1"; }
  rp_hit() { printf '{"units": %s, "said": ["qos: not raised: not macOS", "hit"]}' "$1"; }
  rp_fill="$(rp_miss "no entry")"
  rp_out='{"exit": 2, "stderr": "BLOCKED: slack-drafts-only-gate.sh ran out of time judging this call: it stopped after 11 seconds", "units": 70.2, "said": ["qos: not raised: not macOS", "miss: no entry"]}'
  replayed "replayed, a cached case answered from the cache at once is ok, so the replay can pass (#3170)" \
    "ok*" "$(replay_cached kept parse "[$(rp_hit 1.7)]")"
  replayed "a cached case whose cache was never filled, the judgement that fills it having run out of the gate's seconds, is unmeasured and says why with the figures (#3170)" \
    "unmeasured: the cache this case was handed was never filled*suite-cold*ran out of the gate's seconds*10.4 s at 0.151 s a unit*52.0 units*miss: no entry | stored*1.7 units*logged: replay *the cache was never filled*" \
    "$(replay_cached ran-out parse "[$rp_fill, $(rp_hit 1.7)]")"
  replayed "the same where the judgement that fills it ran out early and left the folder empty (#3170)" \
    "unmeasured: the cache this case was handed was never filled*miss: no signing key | stored*1.7 units*" \
    "$(replay_cached ran-out empty "[$(rp_miss "no signing key"), $(rp_hit 1.7)]")"
  replayed "and where this case's first judgement runs out of the gate's seconds as well, so nothing could be kept (#3170)" \
    "unmeasured: the cache this case was handed was never filled*10.4 s at 0.151 s a unit*This case's first judgement found nothing kept and ran out as well, after 70.2 s*miss: no entry*" \
    "$(replay_cached ran-out parse "[$rp_out]")"
  replayed "with no record that the filling judgement ran out, the same miss still fails: the entry should have been there (#3170)" \
    "1 of the 2 samples of this measurement from a filled cache were not answered from it*sample 1, 52.0 units*miss: no entry | stored*" \
    "$(replay_cached kept parse "[$rp_fill, $(rp_hit 1.7)]")"
  replayed "with no such record, a cached case refused for running out of time still fails (#3170)" \
    "the line was refused (exit 2)*" "$(replay_cached kept parse "[$rp_out]")"
  replayed "an entry that was there and not used still fails where the filling judgement ran out (#3170)" \
    "1 of the 2 samples of this measurement from a filled cache were not answered from it*the entry is not a whole allow for this key*" \
    "$(replay_cached ran-out parse "[$(rp_miss "the entry is not a whole allow for this key"), $(rp_hit 1.7)]")"
  replayed "a stale entry still fails where the filling judgement ran out (#3170)" \
    "1 of the 2 samples of this measurement from a filled cache were not answered from it*answers differently now*" \
    "$(replay_cached ran-out parse "[$(rp_miss "stat ['claude-sync'] answers differently now"), $(rp_hit 1.7)]")"
  replayed "an entry the first sample stored and the next did not read back still fails where the filling judgement ran out (#3170)" \
    "2 of the 3 samples of this measurement from a filled cache were not answered from it*sample 2, 52.0 units*sample 3, 52.0 units*" \
    "$(replay_cached ran-out parse "[$rp_fill, $rp_fill, $rp_fill]")"
  replayed "a cache the first sample filled that then answers past 6 units still fails where the filling judgement ran out (#3170)" \
    "judging it took*past 6*52.0, 8.1, 8.3*" \
    "$(replay_cached ran-out parse "[$rp_fill, $(rp_hit 8.1), $(rp_hit 8.3)]")"
  # The cold case's own verdict where the gate's seconds run out (#3406, L1), replayed the same way
  # at 91, the Linux limit these records were judged against then, with every yardstick sample one
  # second so the units are the readings whichever sample divides, and with
  # SLACK_GATE_COST_RAN_OUT_UNMEASURED as the cold case sets it. A
  # record that ran out carries the processor seconds it had run; the step clock judgement after it
  # carries its units. The first is run 45838830923's own record (2026-11-26, pull request 3531):
  # every sample ran out (after 7.3, 11.5 and 11.6 s) and read 106.2, 93.4 and 91.4 on the step
  # clock. The second is run 45850402488's (the same day): only its first sample ran out, after 7.6
  # s, and samples 2 and 3 FINISHED inside the seconds at 92.4 and 92.0, so it still fails: a sample
  # that finished in time past the limit is the reading the limit is for. Then each other mix of a
  # sample that ran out and one that did not, and the same records without the setting, as every
  # other cost case is run, failing as before.
  replay_cold() {  # <1 or 0, the setting> <the judgements, a JSON list>: cost.py's answer and its log line
    local d
    d="$(mktemp -d "$T/replay.XXXXXX")" && mkdir "$d/cache" || { echo "no folder to replay in"; return; }
    printf '%s\n' "$2" > "$d/judgements.json"
    env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_COST_SAMPLES -u SLACK_GATE_COST_ATTEMPTS \
      SLACK_GATE_COST_RAN_OUT_UNMEASURED="$1" SLACK_GATE_COST_LABEL=replay-cold SLACK_GATE_COST_LOG="$d/cost.log" \
      SLACK_GATE_COST_REPLAY="$d/judgements.json" SLACK_GATE_CACHE_DIR="$d/cache" \
      python3 -B "$T/cost.py" "$HOOK" "$CS" 91 --line "bash tests/test-claude-sync.sh" 2>&1
    sed 's/^/logged: /' "$d/cost.log" 2>/dev/null
  }
  rc_out() { printf '{"exit": 2, "stderr": "BLOCKED: slack-drafts-only-gate.sh ran out of time judging this call: it stopped after 11 seconds", "units": %s, "said": ["qos: not raised: not macOS", "miss: no signing key"]}' "$1"; }
  rc_in() { printf '{"units": %s, "said": ["qos: not raised: not macOS", "miss: no signing key", "stored"]}' "$1"; }
  replayed "run 45838830923's cold record, every sample run out of the gate's seconds and past 91 on the step clock, is unmeasured and says why with the figures (#3406)" \
    "unmeasured: every judgement of this case ran out of the gate's seconds on this machine, after 7.3 s at 1.000 s a unit and 11.5 s at 1.000 s a unit and 11.6 s at 1.000 s a unit, so each was read on the step clock instead, at 106.2, 93.4, 91.4 units against the limit of 91.0*(#3406)*logged: replay-cold *: 91.4 (*the gate's 11 s ran out on this machine*" \
    "$(replay_cold 1 "[$(rc_out 7.3), $(rc_in 106.2), $(rc_out 11.5), $(rc_in 93.4), $(rc_out 11.6), $(rc_in 91.4)]")"
  replayed "run 45850402488's cold record, its first sample run out and samples 2 and 3 finished inside the seconds past 91, still fails (#3406)" \
    "judging it took at least*past 91.0, in each of 3 samples (93.1, 92.4, 92.0)*" \
    "$(replay_cold 1 "[$(rc_out 7.6), $(rc_in 93.1), $(rc_in 92.4), $(rc_in 92.0)]")"
  replayed "a cold case whose first sample finished inside the seconds past 91 and whose others ran out still fails (#3406)" \
    "judging it took at least*past 91.0, in each of 3 samples (93.0, 92.4, 92.0)*" \
    "$(replay_cold 1 "[$(rc_in 93.0), $(rc_out 7.0), $(rc_in 92.4), $(rc_out 7.0), $(rc_in 92.0)]")"
  replayed "a cold case whose middle sample finished inside the seconds past 91 still fails (#3406)" \
    "judging it took at least*past 91.0, in each of 3 samples (93.0, 95.0, 92.0)*" \
    "$(replay_cold 1 "[$(rc_out 7.0), $(rc_in 93.0), $(rc_in 95.0), $(rc_out 7.0), $(rc_in 92.0)]")"
  replayed "a cold case none of whose samples ran out still fails past 91 (#3406)" \
    "judging it took at least*past 91.0, in each of 3 samples (93.0, 94.0, 95.0)*" \
    "$(replay_cold 1 "[$(rc_in 93.0), $(rc_in 94.0), $(rc_in 95.0)]")"
  replayed "a cold case whose samples ran out passes where one reads at or under 91 on the step clock, as before (#3406)" \
    "ok*logged: replay-cold *: 88.0 (*samples 95.0, 88.0;*ran out on this machine*" \
    "$(replay_cold 1 "[$(rc_out 7.0), $(rc_in 95.0), $(rc_out 7.0), $(rc_in 88.0)]")"
  replayed "without the setting, as every other cost case runs, every sample run out and past 91 still fails (#3406)" \
    "judging it took at least*past 91.0, in each of 3 samples (106.2, 93.4, 91.4)*" \
    "$(replay_cold 0 "[$(rc_out 7.3), $(rc_in 106.2), $(rc_out 11.5), $(rc_in 93.4), $(rc_out 11.6), $(rc_in 91.4)]")"
  # cost_case turns that answer into the suite's unmeasured line, under #3406 and with the start
  # tools/ci-cold-cost-streak.sh finds it by, and never into a pass or a failure.
  cold_line="$(pass=0; fail=0; cost_case "bash tests/test-claude-sync.sh is judged within $(limit_words "$(cost_limit suite-cold Linux)" "$(cost_unit suite-cold Linux)") on Linux (#2918, #3167)" "unmeasured: every judgement of this case ran out" "#3406"; echo "counted $pass $fail")"
  case "$cold_line" in
    "SUITE-PART-UNMEASURED #3406: bash tests/test-claude-sync.sh is judged within 17.8 percent of the line by the runner's speed, 2.25 s and 53.5 units of the yardstick's median sample, on Linux (#2918, #3167): every judgement of this case ran out"$'\n'"counted 0 0") cold_line=ok ;;
    *) cold_line="cost_case printed: $cold_line" ;;
  esac
  check "an unmeasured cold answer is printed as one SUITE-PART-UNMEASURED #3406 line and counted as neither a pass nor a failure (#3406)" "$cold_line"
  # THE LIMIT THAT FOLLOWS THE RUNNER'S SPEED (#3863, Dan's choice of 2026-11-27: "Limit follows
  # machine speed (Recommended)"), on planted records through cost.py's own loop, at Linux's unit
  # and limit as the cold case is run (L1). A planted record is a runner whose every yardstick
  # sample is one figure, so that figure is its unit, with judgements of made up seconds. The
  # seconds are written out here and never worked out from the limit under test, so a limit that
  # moves is seen to move. The line is 2.25 s and 53.5 units: 6.648 s on a fast runner (0.0822 s a
  # unit, the middle of the fast runs of 2026-11-27, 80.9 units), 9.280 s on an ordinary one
  # (0.1314 s, where the line reads the 70.6 units that 83.2 was set from, so the two limits meet
  # there) and 10.671 s on a slow one (0.1574 s, 67.8 units). The limit is 1.178 times the line:
  # 95.3, 83.2 and 79.9 units.
  speed_limit="$(cost_limit suite-cold Linux)"
  planted() {  # <the unit, s> <each judgement's seconds, out:<s> for one that ran out...>: a record on a runner that steady
    local u="$1" j="" s
    shift
    for s in "$@"; do
      case "$s" in
        out:*) j="$j${j:+, }{\"exit\": 2, \"stderr\": \"BLOCKED: slack-drafts-only-gate.sh ran out of time judging this call: it stopped after 11 seconds\", \"seconds\": ${s#out:}, \"said\": [\"qos: not raised: not macOS\", \"miss: no signing key\"]}" ;;
        *) j="$j${j:+, }{\"seconds\": $s, \"said\": [\"qos: not raised: not macOS\", \"miss: no signing key\", \"stored\"]}" ;;
      esac
    done
    printf '{"yard": [%s], "judgements": [%s]}' "$u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u, $u" "$j"
  }
  replay_at() {  # <the limit> <the unit: least or median> <a record>: cost.py's answer and its log line
    local d
    d="$(mktemp -d "$T/replay.XXXXXX")" && mkdir "$d/cache" || { echo "no folder to replay in"; return; }
    printf '%s\n' "$3" > "$d/record.json"
    env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING -u SLACK_GATE_COST_SAMPLES -u SLACK_GATE_COST_ATTEMPTS \
      SLACK_GATE_COST_UNIT="$2" SLACK_GATE_COST_RAN_OUT_UNMEASURED=1 SLACK_GATE_COST_LABEL=replay-speed SLACK_GATE_COST_LOG="$d/cost.log" \
      SLACK_GATE_COST_REPLAY="$d/record.json" SLACK_GATE_CACHE_DIR="$d/cache" \
      python3 -B "$T/cost.py" "$HOOK" "$CS" "$1" --line "bash tests/test-claude-sync.sh" 2>&1
    sed 's/^/logged: /' "$d/cost.log" 2>/dev/null
  }
  replayed "an ordinary reading on a fast runner, 6.648 s at 0.0822 s a unit, passes under that runner's limit of 95.3 units (#3863)" \
    "ok*logged: replay-speed *: 80.9 (*ceiling 95.3, samples 80.9;*" "$(replay_at "$speed_limit" median "$(planted 0.0822 6.648)")"
  replayed "an ordinary reading on an ordinary runner, 9.280 s at 0.1314 s a unit, passes under 83.2 units, the limit it had (#3863)" \
    "ok*logged: replay-speed *: 70.6 (*ceiling 83.2, samples 70.6;*" "$(replay_at "$speed_limit" median "$(planted 0.1314 9.280)")"
  replayed "an ordinary reading on a slow runner, 10.671 s at 0.1574 s a unit, passes under that runner's limit of 79.9 units (#3863)" \
    "ok*logged: replay-speed *: 67.8 (*ceiling 79.9, samples 67.8;*" "$(replay_at "$speed_limit" median "$(planted 0.1574 10.671)")"
  # A rise where each judgement finishes 20 percent over the line fails at every speed. On the slow
  # runner that is 81.4 units, which 83.2 let through. A judgement that long is planted here as
  # finished; where every one runs out of the gate's seconds the case is unmeasured (below).
  replayed "a gate 20 percent dearer fails on a fast runner, 97.0 units past 95.3 (#3863)" \
    "judging it took at least*past 95.3, in each of 3 samples (97.0, 97.0, 97.0)*" "$(replay_at "$speed_limit" median "$(planted 0.0822 7.977 7.977 7.977)")"
  replayed "a gate 20 percent dearer fails on an ordinary runner, 84.7 units past 83.2 (#3863)" \
    "judging it took at least*past 83.2, in each of 3 samples (84.7, 84.7, 84.7)*" "$(replay_at "$speed_limit" median "$(planted 0.1314 11.136 11.136 11.136)")"
  replayed "a gate 20 percent dearer fails on a slow runner, 81.4 units past 79.9 (#3863)" \
    "judging it took at least*past 79.9, in each of 3 samples (81.4, 81.4, 81.4)*" "$(replay_at "$speed_limit" median "$(planted 0.1574 12.805 12.805 12.805)")"
  replayed "that slow runner's 81.4 units passed the one limit of 83.2, so the slow runner is held tighter than it was (#3863)" \
    "ok*ceiling 83.2, samples 81.4;*" "$(replay_at 83.2 median "$(planted 0.1574 12.805 12.805 12.805)")"
  # The headroom is 17.8 percent at each speed: 17 percent over the line passes, 18.5 fails.
  replayed "17 percent over the line passes on a fast runner, 94.6 units under 95.3 (#3863)" \
    "ok*samples 94.6;*" "$(replay_at "$speed_limit" median "$(planted 0.0822 7.778)")"
  replayed "18.5 percent over the line fails on a fast runner, 95.8 units past 95.3 (#3863)" \
    "judging it took at least*past 95.3, in each of 3 samples (95.8, 95.8, 95.8)*" "$(replay_at "$speed_limit" median "$(planted 0.0822 7.878 7.878 7.878)")"
  replayed "17 percent over the line passes on a slow runner, 79.3 units under 79.9 (#3863)" \
    "ok*samples 79.3;*" "$(replay_at "$speed_limit" median "$(planted 0.1574 12.485)")"
  replayed "18.5 percent over the line fails on a slow runner, 80.3 units past 79.9 (#3863)" \
    "judging it took at least*past 79.9, in each of 3 samples (80.3, 80.3, 80.3)*" "$(replay_at "$speed_limit" median "$(planted 0.1574 12.645 12.645 12.645)")"
  # Never looser than 83.2 on a runner of ordinary speed or slower: a reading of 83.3 units, just
  # past the limit it replaces, still fails at 0.1314 s a unit and at every slower speed.
  replayed "83.3 units still fails on an ordinary runner, where the limit is the 83.2 it was (#3863)" \
    "judging it took at least*past 83.2, in each of 3 samples (83.3, 83.3, 83.3)*" "$(replay_at "$speed_limit" median "$(planted 0.1314 10.946 10.946 10.946)")"
  replayed "83.3 units still fails on a slow runner, where the limit is 79.9 (#3863)" \
    "judging it took at least*past 79.9, in each of 3 samples (83.3, 83.3, 83.3)*" "$(replay_at "$speed_limit" median "$(planted 0.1574 13.111 13.111 13.111)")"
  replayed "83.3 units still fails on a runner slower than any the line was fitted on, where the limit is 73.6 (#3863)" \
    "judging it took at least*past 73.6, in each of 3 samples (83.3, 83.3, 83.3)*" "$(replay_at "$speed_limit" median "$(planted 0.2500 20.825 20.825 20.825)")"
  # What the choice changes: on a fast runner a reading between 83.2 and that runner's own limit
  # now passes. 84.1 units at 0.0822 s is the first reading of run 46080507399 attempt 2.
  replayed "84.1 units on a fast runner, which 83.2 failed, passes under that runner's limit of 95.3 (#3863)" \
    "ok*ceiling 95.3, samples 84.1;*" "$(replay_at "$speed_limit" median "$(planted 0.0822 6.913 6.913 6.913)")"
  replayed "the same record fails by the one limit of 83.2, so the replay shows the change and not a record that always passed (#3863)" \
    "judging it took at least*past 83.2, in each of 3 samples (84.1, 84.1, 84.1)*" "$(replay_at 83.2 median "$(planted 0.0822 6.913 6.913 6.913)")"
  # The line is not followed past the fastest runner it was fitted on (0.0768 s a unit, 97.5
  # units): carried on, it would give a runner at 0.0500 s a unit 116 units.
  replayed "a runner faster than any the line was fitted on is held to the fastest fitted runner's 97.5 units, and 100.0 fails (#3863)" \
    "judging it took at least*past 97.5, in each of 3 samples (100.0, 100.0, 100.0)*" "$(replay_at "$speed_limit" median "$(planted 0.0500 5.000 5.000 5.000)")"
  replayed "on that runner 97.0 units passes under 97.5 (#3863)" \
    "ok*ceiling 97.5, samples 97.0;*" "$(replay_at "$speed_limit" median "$(planted 0.0500 4.850)")"
  # A runner whose speed cannot be measured fails in words. It is never a pass, and never the
  # unmeasured answer, which counts as neither a pass nor a failure.
  replayed "a yardstick that read no time at all fails the case, saying the runner's speed could not be measured (#3863)" \
    "the runner's speed could not be measured*" "$(replay_at "$speed_limit" median "$(planted 0 6.648)")"
  replayed "a yardstick that read no number fails the case the same way (#3863)" \
    "the runner's speed could not be measured*" "$(replay_at "$speed_limit" median "$(planted NaN 6.648)")"
  replayed "a case held to a number of units by the least sample fails the same way on a yardstick that read no time (#3863)" \
    "the runner's speed could not be measured*" "$(replay_at 91 least "$(planted 0 6.648)")"
  # A time below zero is no unit either: dividing by it gives a reading below zero, which is under
  # every limit.
  replayed "a yardstick that read a time below zero fails the case the same way, never passing on a reading below zero (#3863)" \
    "the runner's speed could not be measured*" "$(replay_at "$speed_limit" median "$(planted -0.0822 6.648)")"
  # cost_case is handed cost.py's answer alone, its first line. With the log line replay_at puts
  # after it, an answer of ok is no longer the one word check counts as a pass, so every answer but
  # unmeasured would count as a failure and the count would tell nothing apart.
  counted() {  # <a record>: the passes and failures cost_case counts for cost.py's answer to it
    local pass=0 fail=0
    cost_case "a planted cold case" "$(replay_at "$speed_limit" median "$1" | sed -n 1p)" "#3406" > /dev/null
    echo "$pass $fail"
  }
  check "that answer is counted as a failure by cost_case, never as a part this machine could not measure (#3863)" \
    "$(got="$(counted "$(planted 0 6.648)")"; [ "$got" = "0 1" ] && echo ok || echo "cost_case counted $got passes and failures")"
  check "an ordinary reading handed to cost_case the same way is counted as a pass, so that count reads the answer (#3863)" \
    "$(got="$(counted "$(planted 0.0822 6.648)")"; [ "$got" = "1 0" ] && echo ok || echo "cost_case counted $got passes and failures")"
  # This tree's own copy of the suite (suite-live, #4870) is watched over main's runs and fails no
  # run alone: a reading past its limit, which cost.py answers as past, counts as a pass, while an
  # answer that is no reading at all still fails. 95.0 units at 0.1314 s a unit is past both its
  # limit (91.3 there) and the cold case's (83.2), so the record is one the old hard limit failed.
  live_limit="$(cost_limit suite-live Linux)"
  live_counted() {  # <a record>: the passes and failures live_case counts for cost.py's answer to it
    local pass=0 fail=0
    live_case "a planted suite-live case" "$(replay_at "$live_limit" median "$1" | sed -n 1p)" > /dev/null
    echo "$pass $fail"
  }
  replayed "a planted suite-live record of 95.0 units is past its limit, the answer live_case is handed (#4870)" \
    "judging it took at least*past 91.3, in each of 3 samples (95.0, 95.0, 95.0)*" "$(replay_at "$live_limit" median "$(planted 0.1314 12.483 12.483 12.483)")"
  check "a suite-live reading past its limit is counted as a pass, never failing the run (#4870)" \
    "$(got="$(live_counted "$(planted 0.1314 12.483 12.483 12.483)")"; [ "$got" = "1 0" ] && echo ok || echo "live_case counted $got passes and failures")"
  check "a suite-live answer that is no reading, a runner whose speed could not be measured, still fails (#4870)" \
    "$(got="$(live_counted "$(planted 0 6.648)")"; [ "$got" = "0 1" ] && echo ok || echo "live_case counted $got passes and failures")"
  # A limit cost.py cannot read is refused, never read as a number or given a default.
  replayed "a line with a number missing is refused (#3863)" \
    "the limit line:1.178:2.25:53.5 is not one this check reads*" "$(replay_at line:1.178:2.25:53.5 median "$(planted 0.0822 6.648)")"
  replayed "a line whose headroom is under 1, which would hold a runner below its own ordinary reading, is refused (#3863)" \
    "the limit line:0.9:2.25:53.5:0.0768 is not one this check reads*" "$(replay_at line:0.9:2.25:53.5:0.0768 median "$(planted 0.0822 6.648)")"
  # Python reads inf and nan as numbers. A headroom of inf is above zero and over 1, and the limit
  # it gives is inf, which every reading is under.
  replayed "a line whose headroom is inf, which would place the limit above every reading, is refused (#3863)" \
    "the limit line:inf:2.25:53.5:0.0768 is not one this check reads*" "$(replay_at line:inf:2.25:53.5:0.0768 median "$(planted 0.0822 6.648)")"
  replayed "a line whose headroom is nan, which would give a limit no reading can be compared with, is refused (#3863)" \
    "the limit line:nan:2.25:53.5:0.0768 is not one this check reads*" "$(replay_at line:nan:2.25:53.5:0.0768 median "$(planted 0.0822 6.648)")"
  replayed "a limit that follows the runner's speed is refused with the least sample, since it is read at the whole run's median (#3863)" \
    "a limit that follows the runner's speed is read at the median yardstick sample*" "$(replay_at "$speed_limit" least "$(planted 0.0822 6.648)")"
  # Where every judgement ran out of the gate's seconds the case is unmeasured as before (#3406),
  # and says the limit this runner had; one judgement that finished past it still fails.
  replayed "on a slow runner, every judgement run out and 81.4 units on the step clock is unmeasured, against that runner's 79.9 (#3863)" \
    "unmeasured: every judgement of this case ran out of the gate's seconds on this machine, after 11.2 s at 0.157 s a unit and 11.2 s at 0.157 s a unit and 11.2 s at 0.157 s a unit, so each was read on the step clock instead, at 81.4, 81.4, 81.4 units against the limit of 79.9*" \
    "$(replay_at "$speed_limit" median "$(planted 0.1574 out:11.2 12.805 out:11.2 12.805 out:11.2 12.805)")"
  replayed "on a slow runner, one judgement that finished inside the seconds past 79.9 still fails (#3863)" \
    "judging it took at least*past 79.9, in each of 3 samples (81.4, 81.4, 81.4)*" \
    "$(replay_at "$speed_limit" median "$(planted 0.1574 out:11.2 12.805 12.805 out:11.2 12.805)")"
  # The Linux unit and limit on CI's own records (#3406, L48): slack-drafts-cost-fixtures holds
  # pull request runs of 2026-11-25 and 2026-11-26, each with its yardstick samples in the order
  # taken and its seconds as the log printed them, replayed through cost.py's own loop at Linux's
  # unit and limit as the cold case is run. Reds of that day under the least sample and 91 must
  # pass, run 45797239494 attempt 1 among them (it stayed red at 83.9 when each reading was divided
  # by the median of the samples taken by its own time; by the whole run's median its second reading
  # is 81.0), and greens must stay green, each with the readings the whole run's median gives, and
  # each record must pass tools/gate-cost-rows.py check. The last line is made up, and says so: the
  # samples of run 45805317401 with made up seconds, each 84.7 units (1.2 times 70.6, the median
  # green reading by the whole run's median) of the median of the samples taken by its own judgement,
  # so the gate costs 20 percent more at the runner's speed of that moment. By the whole run's
  # median it reads 89.4, 85.4 and 84.7, and must fail. Each record is replayed by the
  # least sample and 91 too, the rule CI judged it by, and must give CI's own verdict and readings,
  # so the replay is seen to be the run it stands for.
  # Since #3863 Linux's limit is the line by the runner's speed, so that first replay is by the
  # line: each record holds the readings the line stops on and the limit its runner gets
  # (line_readings, line_limit), and the made up record, on a runner of ordinary speed (0.13 s a
  # unit, a limit of 82.8), must still fail. Each record is replayed by the median and 83.2 as
  # well, with the verdict and readings it had under that limit (median_readings). The two records
  # added then are run 46080507399's two attempts of 2026-11-27, fast runners (0.089 and 0.082 s a
  # unit) that 83.2 failed on work no different from the runs beside them: they must fail by 83.2
  # with the readings CI printed (83.9 for the 83.8 it printed first, the samples here being the
  # four places its note holds), and pass by the line on their first reading.
  ci_records="$DIR/slack-drafts-cost-fixtures/ci-cold-records.jsonl"
  # shellcheck disable=SC2016
  ci_replayed="$(python3 -B - "$ci_records" "$T/cost.py" "$HOOK" "$CS" "$T" "$(cost_unit suite-cold Linux)" "$(cost_limit suite-cold Linux)" "${REPO:+$REPO/tools/gate-cost-rows.py}" 2>&1 <<'PY'
import collections, json, os, re, subprocess, sys, tempfile
records, cost, hook, cs, tmp, unit, limit, rows_tool = sys.argv[1:9]
def run(rec, unit, limit):
    d = tempfile.mkdtemp(dir=tmp)
    os.mkdir(os.path.join(d, "cache"))
    with open(os.path.join(d, "r.json"), "w") as f:
        json.dump({"yard": rec["yard"], "judgements": rec["judgements"]}, f)
    env = {k: v for k, v in os.environ.items() if k not in ("SLACK_GATE_TICK_BUDGET", "HOOK_TESTS_RUNNING", "SLACK_GATE_COST_SAMPLES", "SLACK_GATE_COST_ATTEMPTS")}
    env.update(SLACK_GATE_COST_UNIT=unit, SLACK_GATE_COST_RAN_OUT_UNMEASURED="1", SLACK_GATE_COST_LABEL="replay-ci",
               SLACK_GATE_COST_LOG=os.path.join(d, "cost.log"), SLACK_GATE_COST_REPLAY=os.path.join(d, "r.json"),
               SLACK_GATE_CACHE_DIR=os.path.join(d, "cache"))
    p = subprocess.run(["python3", "-B", cost, hook, cs, limit, "--line", "bash tests/test-claude-sync.sh"], capture_output=True, text=True, env=env)
    logged = open(os.path.join(d, "cost.log")).read() if os.path.exists(os.path.join(d, "cost.log")) else ""
    held = "no tools/gate-cost-rows.py beside this suite"
    if rows_tool and os.path.isfile(rows_tool) and logged:
        q = subprocess.run(["python3", "-B", rows_tool, "check", os.path.join(d, "cost.log")], capture_output=True, text=True)
        held = (q.stdout + q.stderr).strip()
    return (p.stdout + p.stderr).strip(), logged + "\nrows check: " + held
kinds = collections.Counter()
for line in open(records):
    rec = json.loads(line)
    kinds[rec["kind"]] += 1
    name = "run %s %s" % (rec["run"], rec["attempt"]) if rec["run"] != "constructed" else "the made up record"
    def judged(said, logged, want_fail, readings, past):
        readings = ", ".join(readings)
        if want_fail:
            good = said.startswith("judging it took") and ("past %s, in each of 3 samples (%s)" % (past, readings)) in said
        else:
            good = said == "ok" and " median of " in logged and " from " not in logged.split("yardstick per reading", 1)[-1].split(";", 1)[0]
        # The record holds the final figures, each reading over the median of every sample taken, and
        # tools/gate-cost-rows.py reproduces each from the printed seconds and unit.
        good = good and ", ceiling %s, samples %s;" % (past, readings) in logged and logged.endswith("\nrows check: ok")
        # A judgement that ran out is noted with the unit it was read at, and by the median of the whole
        # run that is the final unit, the one the record names, never the median of the samples so far
        # (#3406). No apostrophe anywhere in this program: macOS bash 3.2 pairs quotes inside a heredoc
        # held in a command substitution, so one apostrophe breaks the suite.
        final = re.search(r"unit ([0-9.]+) s,", logged)
        good = good and bool(final) and all(u == final.group(1) for u in re.findall(r" s at ([0-9.]+) s a unit", logged))
        return "ok" if good else "cost.py answered %r, logged %r" % (said[:300], logged[-300:])
    # By the limit the cold case is held to now, the line by the speed of the runner (#3863): the
    # record holds the readings that rule stops on (line_readings) and the limit that runner gets
    # (line_limit), both worked out apart from cost.py, from the rule as the issue words it.
    said, logged = run(rec, unit, limit)
    print("%s\t%s\t%s" % (rec["kind"], name, judged(said, logged, rec["kind"] == "constructed-20-percent-dearer", rec["line_readings"], rec["line_limit"])))
    # And by the one limit of 83.2, which the cold case was held to from 2026-11-26 until #3863, with
    # the verdict and the readings it gave then: the two fast runners it failed on unchanged work
    # fail here, so each is seen to be the run it stands for.
    said, logged = run(rec, unit, "83.2")
    print("at-83.2\t%s\t%s" % (name, judged(said, logged, rec["kind"] in ("constructed-20-percent-dearer", "fast-red-at-83.2-now-green"), rec["median_readings"], "83.2")))
    if "least_readings" in rec:
        said, logged = run(rec, "least", "91")
        least = ", ".join(rec["least_readings"])
        # A run where every sample ran out answers unmeasured since #3763, with the same readings.
        good = ((said.startswith("judging it took") and "(%s)" % least in said)
                or (said.startswith("unmeasured: every judgement") and "at %s units" % least in said)) if rec["kind"].startswith("red") else said == "ok"
        print("control\trun %s %s\t%s" % (rec["run"], rec["attempt"], "ok" if good else "by the least sample and 91, cost.py answered %r" % said[:300]))
    if rec["run"] == "45784485146":
        # The message naming a sample the cache did not show judged afresh prints its figure at the
        # end, by the median of the whole run: constructed from this real record by making the trace
        # of its first reading say "hit", that sample reads 98.0 by the median so far and 90.4 at the end.
        bent = dict(rec, judgements=[dict(j) for j in rec["judgements"]])
        bent["judgements"][1]["said"] = ["qos: not raised: not macOS", "hit"]
        said, _ = run(bent, unit, limit)
        good = said.startswith("1 of the 2 samples") and "sample 1, 90.4 units" in said
        print("side-unfit\tthe record of run %s %s with the trace of its first reading made a hit\t%s" % (rec["run"], rec["attempt"], "ok" if good else "cost.py answered %r" % said[:400]))
    if rec["run"] == "45838830923":
        # What the cold case writes down for the cached case the moment its first judgement runs
        # out, when only the samples so far are known: by the median of the whole run it says that unit
        # is provisional, since the final one is not yet known.
        d = tempfile.mkdtemp(dir=tmp)
        os.mkdir(os.path.join(d, "cache"))
        with open(os.path.join(d, "r.json"), "w") as f:
            json.dump({"yard": rec["yard"], "judgements": rec["judgements"]}, f)
        env = {k: v for k, v in os.environ.items() if k not in ("SLACK_GATE_TICK_BUDGET", "HOOK_TESTS_RUNNING", "SLACK_GATE_COST_SAMPLES", "SLACK_GATE_COST_ATTEMPTS", "SLACK_GATE_COST_LOG")}
        env.update(SLACK_GATE_COST_UNIT=unit, SLACK_GATE_COST_RAN_OUT_UNMEASURED="1", SLACK_GATE_COST_LABEL="replay-ci",
                   SLACK_GATE_COST_REPLAY=os.path.join(d, "r.json"), SLACK_GATE_CACHE_DIR=os.path.join(d, "cache"))
        subprocess.run(["python3", "-B", cost, hook, cs, limit, "--line", "bash tests/test-claude-sync.sh"], capture_output=True, text=True, env=env)
        p = os.path.join(d, "cost-cache-unfilled.log")
        wrote = open(p).read().strip() if os.path.exists(p) else ""
        good = wrote.endswith("7.3 s at 0.158 s a unit, provisional: the median of the 7 yardstick samples taken by then")
        print("side-unfilled\tthe ran out note run %s %s leaves for the cached case\t%s" % (rec["run"], rec["attempt"], "ok" if good else "it wrote %r" % wrote[:300]))
short = [k for k, n in (("red-now-green", 7), ("green-stays-green", 5), ("constructed-20-percent-dearer", 1), ("fast-red-at-83.2-now-green", 2)) if kinds[k] < n]
print("count\tthe records\t%s" % ("ok" if not short else "too few records of %s in %s: %s" % (", ".join(short), records, dict(kinds))))
PY
)"
  ci_seen=0
  while IFS=$'\t' read -r kind name verdict; do
    [ -n "$kind" ] || continue
    ci_seen=$((ci_seen + 1))
    case "$kind" in
      red-now-green) check "$name, red by the least sample and 91, passes by the whole run's median sample and the limit by the runner's speed (#3406, #3863)" "$verdict" ;;
      green-stays-green) check "$name, green by the least sample and 91, stays green by the whole run's median sample and the limit by the runner's speed (#3406, #3863)" "$verdict" ;;
      constructed-20-percent-dearer) check "$name, a gate 20 percent dearer than the median green reading on a runner of ordinary speed, fails by the whole run's median sample and the limit by the runner's speed (#3406, #3863)" "$verdict" ;;
      fast-red-at-83.2-now-green) check "$name, a fast runner red at 83.2 on unchanged work, passes by the limit by the runner's speed (#3863)" "$verdict" ;;
      at-83.2) check "$name replayed by the whole run's median sample and 83.2, the limit until #3863, gives the verdict and readings it gave then (#3406)" "$verdict" ;;
      control) check "$name replayed by the least sample and 91 gives CI's own verdict and readings (#3406)" "$verdict" ;;
      count) check "the CI records replayed for the Linux unit hold enough of each kind (#3406)" "$verdict" ;;
      side-unfit) check "$name names that sample by its final figure, by the whole run's median (#3406)" "$verdict" ;;
      side-unfilled) check "$name says its unit is provisional, by the whole run's median (#3406)" "$verdict" ;;
      *) check "a CI record replayed for the Linux unit says what it is (#3406)" "$kind $name $verdict" ;;
    esac
  done <<< "$ci_replayed"
  [ "$ci_seen" -ge 45 ] && ci_seen=ok || ci_seen="only $ci_seen answers came back from replaying $ci_records: $ci_replayed"
  check "every CI record for the Linux unit was replayed (#3406)" "$ci_seen"
  # A machine too slow for the gate's budget, stood in for by a copy of the gate whose budget is a
  # fifth of a second, judging the one lesson line (#3170, L411): the seconds run out, cost.py reads
  # the same line on the step clock and holds those units to the ceiling it was given. So such a
  # machine neither fails a gate inside its ceiling nor passes one past it: with the one lesson
  # ceiling (cost_limit, 36 on macOS and 46 off it) it is inside, and with a ceiling of 1 unit,
  # which no gate meets, it must fail.
  short="$T/short-gate"
  mkdir -p "$short" && cp "$HOOK" "$short/" && cp -RL "$DIR/lib" "$short/lib" \
    && sed 's/^BUDGET_SECONDS = 11$/BUDGET_SECONDS = 0.2/' "$DIR/slack_drafts_only_gate.py" > "$short/slack_drafts_only_gate.py"
  if grep -q '^BUDGET_SECONDS = 0\.2$' "$short/slack_drafts_only_gate.py" 2>/dev/null; then
    short_cold="$(row_cache)"
    ref_on short-budget "$ref_tree/claude-sync lesson L174"
    # The gate judged here is the copy in $short, where no changed path can be.
    check "the short budget case, handed the list of what a change touches, names the gate's folder in the checkout (#4054)" \
      "$(if [ -z "${SLACK_GATE_COST_CHANGED:-}" ] || [ "${SLACK_GATE_COST_GATE_DIR:-}" = "$DIR" ]; then echo ok; else echo "it is handed the list and names '${SLACK_GATE_COST_GATE_DIR:-}' as the gate's folder, not $DIR, so a change to the gate's code is looked for beside the copy"; fi)"
    cost="$(SLACK_GATE_COST_LABEL=short-budget SLACK_GATE_COST_SAMPLES=3 SLACK_GATE_CACHE_DIR="$short_cold" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$short/slack-drafts-only-gate.sh" "$lesson_cs" "$(cost_limit short-budget)" L174 2>&1)"
    if [ "$cost" = ok ] && ! grep -q '^short-budget .*ran out on this machine' "$T/cost.log"; then
      cost="the copy with a budget of 0.2 s did not run out of it, so the step clock reading was never taken: $(grep '^short-budget' "$T/cost.log")"
    fi
    ref_off
    cost_case "where the gate's seconds run out, its work is read on the step clock and held to the same $(within short-budget "$(cost_limit short-budget) units") on $(uname -s) (#3170, #4054)" "$cost" "#4054"
    # Judged from several readings, never one (L656, L395): on 2026-11-20 this check turned a pull
    # request's run red from a single reading, 42.6 units against 36 (run 44850974680, part 2), and
    # one reading of a duration cannot be told from noise. Every one of them is a reading where the
    # seconds ran out, taken on the step clock, or the samples are of some other work.
    sb_line="$(grep '^short-budget ' "$T/cost.log" | sed -n 1p)"
    sb_n="$(printf '%s\n' "$sb_line" | sed -n 's/.*, samples \([0-9][0-9., ]*\)[;)].*/\1/p' | tr ',' '\n' | grep -c . || true)"
    sb_out="$(printf '%s\n' "$sb_line" | grep -o ' s a unit' | grep -c . || true)"
    if [ "${sb_n:-0}" -ge 3 ] 2>/dev/null && [ "$sb_out" = "$sb_n" ]; then
      sb_n=ok
    else
      sb_n="judged from ${sb_n:-0} reading(s), ${sb_out:-0} of them where the seconds ran out: ${sb_line:-no short-budget line in the cost log}"
    fi
    check "where the gate's seconds run out, it is judged from at least 3 readings, each on the step clock (#3170)" "$sb_n"
    frozen_reads short-budget "$(dirname "$short_cold")" "$short"
    over_cache="$(row_cache)"
    cost="$(SLACK_GATE_COST_LABEL=short-budget-over SLACK_GATE_COST_HELD_PAST=1 SLACK_GATE_COST_ATTEMPTS=1 SLACK_GATE_CACHE_DIR="$over_cache" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$short/slack-drafts-only-gate.sh" "$lesson_cs" 1 L174 2>&1)"
    case "$cost" in
      "judging it took"*) cost=ok ;;
      ok) cost="a ceiling of 1 unit passed, so a gate whose seconds run out is held to nothing: $(grep '^short-budget-over' "$T/cost.log")" ;;
    esac
    check "where the gate's seconds run out, a gate past its ceiling still fails (#3170)" "$cost"
    frozen_reads short-budget-over "$(dirname "$over_cache")" "$short"
    # The never filled cache, made by this machine and not doctored (L48, L3): the first judgement
    # of the short-budget measurement above was made in $short_cold and ran out, so nothing is kept
    # there. Asked for the one lesson line in that folder as a cached case is, the gate itself must
    # be reported unmeasured: cost.py wrote down that the judgement ran out, read that back here, and
    # the cache's own trace for the first sample says it found nothing. Its record is kept out of the
    # cost log, in a log of its own, so the notes and the counts above hold the measurements only.
    cost="$(SLACK_GATE_COST_LABEL=unfilled-warm SLACK_GATE_COST_LOG="$T/cost-unfilled.log" SLACK_GATE_CACHE_DIR="$short_cold" env -u SLACK_GATE_TICK_BUDGET -u HOOK_TESTS_RUNNING python3 -B "$T/cost.py" "$HOOK" "$lesson_cs" 6 L174 2>&1)"
    case "$cost" in
      "unmeasured: the cache this case was handed was never filled"*"short-budget"*"ran out of the gate's seconds"*) cost=ok ;;
      *) cost="cost.py answered: ${cost:0:700}; the record of judgements that ran out: $(head -c 300 "$T/cost-cache-unfilled.log" 2>&1)" ;;
    esac
    check "a cached case in the folder where a real judgement ran out of the gate's seconds is unmeasured, from the record that judgement left (#3170)" "$cost"
  else
    check "a copy of the gate with a budget of 0.2 s is made, for a machine too slow for the budget (#3170)" "slack_drafts_only_gate.py has no line 'BUDGET_SECONDS = 11' to change, so $short holds the gate's own budget"
  fi
else
  # L411: installed in ~/.claude there is no checkout, so no suite to judge.
  echo "SUITE-PART-UNMEASURED #2918: no claude-config checkout with tests/test-claude-sync.sh beside this suite, so the time to judge it was not measured"
fi
. "$DIR/lib/slack-drafts-gate-cost-notes.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-notes.sh is missing, so this suite's cost readings cannot be printed or checked. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo
sdg_harness_result
