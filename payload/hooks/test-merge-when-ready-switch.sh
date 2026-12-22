#!/usr/bin/env bash
# Tests for lib/merge-when-ready.sh, sections 34 to 37: a repository the merge line is not switched
# on for merging exactly as it did, the switch on with its breaker and what it records, a branch
# under merge-line/ never merged, and the ahead test at depth 2.
#
# The helper's checks are spread over the suites that source lib/merge-when-ready-harness.sh, each
# dealt to a part by its own measured cost, so that none is a long pole held against
# run-all-tests.sh's fixed wall limit or a receive of the helper waits on (L315, claude-config#3572,
# #4519). Each section keeps its number.
#
# A receive runs a suite when it names a file the receive changed. This suite also names
# ./README.md, hooks/bin/gh, hooks/lib/gh-poll.sh and hooks/lib/readme-rows-merge.py, which a run
# waiting in the merge line reads GitHub and merges README rows through, so a change to one of them
# runs the merge line's switch checks too.
#
# The world they run in (the fake gh, the injected clock and sleep, the stub gates and review
# checker, the checkout, the counters and the result line) is lib/merge-when-ready-harness.sh, the
# one place every one of them takes it from. Nothing reaches the network or a real pull request (L2).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build
# Section 34 waits on a hung run with hang_wait (lib/hang-wait.sh), as section 20 does.
. "$DIR/lib/hang-wait.sh"
# The pipes a stand in waits at so as never to answer are made by lib/fifo-gate.sh, which holds
# each open until the same ceiling: the stand in waits in its read, and never past that.
. "$DIR/lib/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# =================================================================================================
# 34. A repository the merge line is not switched on for merges exactly as it did (claude-config#4770,
#     the plan's rule R8). The line (testing a pull request ahead of its turn, lib/merge-ahead.sh) is
#     switched on per repository by a file on its default branch, and this is the recorded calls test
#     for every repository that has none: one whole merge (behind, updated, its checks and review
#     waited for, merged, its branch deleted) must ask GitHub exactly what it asked before the line
#     existed, apart from the one read of the switch.
#
#     merge-when-ready-fixtures/line-off-gh-calls.txt is that merge's gh call log in this same world
#     with no line, the read back after the merge naming mergeCommit and mergedAt as it does in every
#     repository. When a change means to alter what a merge asks GitHub, the failure below prints the
#     difference, and the fixture is edited to match it.
#
#     THE TEN WAYS THE SWITCH CALL CAN FAIL (claude-config#4839), each held against that recorded
#     merge and each named where its case is, by r8_way: GitHub has no switch file (a 404), GitHub
#     answers with a server error, GitHub never answers the read, the file is not a switch, the OFF
#     file is there, a breaker stands, and the line's script is missing, crashes, never answers or
#     answers what cannot be read. The section ends by checking that each of the ten was held and
#     merged as the recorded merge did, so a case that is dropped, or stops merging so, is named.
# =================================================================================================
R8_TODAY="$DIR/merge-when-ready-fixtures/line-off-gh-calls.txt"
SWITCH_READ='api repos/acme/widget/contents/.claude/merge-ahead.json -H Accept: application/vnd.github.raw'
SWEEP_READ='api repos/acme/widget/git/matching-refs/heads/merge-line/?per_page=100'
LINE_ON_SAID='The merge line (lib/merge-ahead.sh) is switched on for acme/widget.'
# The fixture is a whole merge, never an error state or an empty file kept as the baseline.
# 22 since #5018 phase 4: the drafts switch is read once at every run's turn, since it also says
# whether the turn to merge is shared by both Macs (lib/merge-shared-turn.sh).
check_eq "#4770 R8 control: the recorded log is one whole merge, 22 calls" "22" "$(grep -c . "$R8_TODAY" 2>/dev/null)"
check_eq "#4770 R8 control: it holds the update, the merge and the branch's deletion" "1 1 1" "$(grep -c '^pr update-branch 7' "$R8_TODAY") $(grep -c '^pr merge 7 .* --match-head-commit' "$R8_TODAY") $(grep -c '^api -X DELETE repos/acme/widget/git/refs/heads/feat/x$' "$R8_TODAY")"
check_eq "#4770 R8 control: and no read of the switch or of the line's branches" "0" "$(grep -c -e 'merge-ahead.json' -e 'merge-line/' "$R8_TODAY")"
r8_world(){
  fresh "$OLD" 4 "$GREEN"
  printf '%s\n' "$NEW" > "$ST/next-heads"
  printf '%s\n%s\n' ":" "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
  printf '3\n0\n' > "$ST/review-answers"
}
r8_run(){ out="$(run 7 --squash --delete-branch)"; rc=$?; }
# The difference between the recorded log and this run's, with every read of the switch taken out.
r8_diff(){ grep -v -x -F -- "$SWITCH_READ" "$ST/gh-calls" | diff "$R8_TODAY" - 2>&1; }
r8_reads(){ grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls"; }
r8_same(){   # r8_same <the case> <the reads of the switch it makes>
  check_eq "#4770 R8 $1: the merge lands and its branch is deleted" "0" "$rc"
  check "#4770 R8 $1: merged at the updated head" "Merged #7 in acme/widget at ${NEW:0:7}. Deleted its branch feat/x." "$out"
  check_eq "#4770 R8 $1: GitHub is asked exactly what the recorded merge asked" "" "$(r8_diff)"
  check_eq "#4770 R8 $1: with $2 read(s) of the switch" "$2" "$(r8_reads)"
  check_not "#4770 R8 $1: the line is never said to be on" "$LINE_ON_SAID" "$out"
  check_eq "#4770 R8 $1: nothing is written to the merged ledger" "no" "$([ -e "$MWR_LINE_DIR/acme/widget/merged.jsonl" ] && echo yes || echo no)"
}
R8_WAYS='switch-not-found server-error timeout malformed-file off-file open-breaker script-missing script-crashing script-hanging unparsable-answer'
r8_held=""
# r8_way <one of the ten ways> <the case> <the reads of the switch it makes>: r8_same for a case that
# is one of the ten, which is counted as held only when every check of it passed.
r8_way(){
  local failed_before="$fail"
  case " $R8_WAYS " in *" $1 "*) ;; *) bad "#4839 R8 $2: '$1' is not one of the ten ways" ;; esac
  r8_same "$2" "$3"
  [ "$fail" -ne "$failed_before" ] || r8_held="$r8_held $1"
}
# How the helper recorded the read of the switch a case made: clean, absent or failed.
r8_read_as(){ grep '^last-read ' "$MWR_LINE_DIR/acme/widget/switch" 2>/dev/null | cut -d ' ' -f 2; }
# Stand ins for the line's script, each logging the subcommand it was run for.
LS="$WORKDIR/line-scripts"; mkdir -p "$LS"
ls_make(){ printf '#!/usr/bin/env bash\nprintf "%%s\\n" "${1:-}" >> "$ST/line-script-runs"\n%s\n' "$2" > "$LS/$1.sh"; }
ls_make crash 'echo "boom: a simulated crash" >&2; exit 7'
ls_make garbage 'echo hello'
ls_make two-lines 'echo "enabled: on switched-on read=clean calls=1"; echo "enabled: on switched-on read=clean calls=1"'
ls_make odd-verdict 'echo "enabled: perhaps later read=clean calls=1"'
# Never answers: it reads a pipe nothing writes to, which the case that runs it makes, until the
# helper's bound stops it.
ls_make hang 'read -r _ < "$ST/never-written"'
ls_make answers-then-crashes "bash '$DIR/lib/merge-ahead.sh' \"\$@\"; exit 9"
ls_make sweep-crashes "[ \"\$1\" = sweep ] && exit 3; exec bash '$DIR/lib/merge-ahead.sh' \"\$@\""
ls_make record-crashes "[ \"\$1\" = record-merge ] && exit 3; exec bash '$DIR/lib/merge-ahead.sh' \"\$@\""
ls_runs(){ grep -c . "$ST/line-script-runs" 2>/dev/null || true; }
switch_on(){ printf '{"enabled": true}\n' > "$ST/switch"; }

# No switch file, as in every repository today: GitHub answers 404.
r8_world; r8_run
r8_way switch-not-found "no switch" 1
check_not "#4770 R8 no switch: the run says nothing of the line" "merge line" "$out"
check_eq "#4839 R8 no switch: the read is recorded as a file that is not there" "absent" "$(r8_read_as)"
# The switch says off.
r8_world; printf '{"enabled": false}\n' > "$ST/switch"; r8_run
r8_same "a switch that says off" 1
# The switch cannot be read, which is off and not a fault.
r8_world; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; r8_run
r8_way server-error "a switch GitHub will not give" 1
check_not "#4770 R8 a switch GitHub will not give: that is not a fault of the script" "faulted" "$out"
check_eq "#4839 R8 a switch GitHub will not give: the read is recorded as failed" "failed" "$(r8_read_as)"
# A file that is not a switch.
r8_world; printf 'enabled: yes\n' > "$ST/switch"; r8_run
r8_way malformed-file "a file that is not a switch" 1
check_eq "#4839 R8 a file that is not a switch: the read is recorded as failed" "failed" "$(r8_read_as)"
# GitHub never answers the read of the switch: the line's own script waits on it until the helper's
# bound stops both, which is a fault, and the run goes on. The bound is on the real clock, so the
# case is run again with a longer one until the read was in flight when the bound ran out: a bound
# that ran out before the script reached GitHub measures the script never answering, below, not this.
for r8_bound in 2 8 32; do
  r8_world; switch_on; fifo_gate_make "$ST/switch-hangs"
  out="$(MWR_LINE_TIMEOUT_SECONDS="$r8_bound" run 7 --squash --delete-branch)"; rc=$?
  [ ! -s "$ST/switch-hung-pid" ] || break
done
r8_hung="$(cat "$ST/switch-hung-pid" 2>/dev/null)"
check_eq "#4839 R8 a read of the switch GitHub never answers: the read was waiting on GitHub when the bound ran out" "yes" "$([ -n "$r8_hung" ] && echo yes || echo no)"
r8_way timeout "a read of the switch GitHub never answers" 1
check "#4839 R8 a read of the switch GitHub never answers: said as a fault, with the bound" "The merge line's script faulted (enabled did not answer within ${r8_bound}s and was stopped)" "$out"
# The read left waiting is the script's child, and is stopped with it.
if [ -n "$r8_hung" ] && hang_wait '! kill -0 "$r8_hung" 2>/dev/null'; then ok
else bad "#4839 R8 a read of the switch GitHub never answers: the read left waiting (process ${r8_hung:-not known}) was not stopped with the script"; fi
# Each case below is in a repository whose switch says on, so only the thing named turns it off.
r8_world; switch_on; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/OFF"; r8_run
r8_way off-file "the OFF file on this Mac" 0
check "#4770 R8 the OFF file on this Mac: every run it turns off says where the file is and how to end it" "The merge line (lib/merge-ahead.sh) is off on this Mac for every repository, because the file $MWR_LINE_DIR/OFF is there. Remove that file to have each repository's own switch asked again." "$out"
r8_world; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 999000\nwhy enabled exited 7\n' "$(( 1000000 + 3600 ))" > "$MWR_LINE_DIR/acme/widget/breaker"; r8_run
r8_way open-breaker "the breaker" 0
check "#4770 R8 the breaker: said at the start of the run, with when it ends in Eastern time and why" "The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-12 9:46 AM ET. Its breaker file records this reason: enabled exited 7." "$out"
check_eq "#4770 R8 the breaker: said before anything else the run says" "1" "$(printf '%s\n' "$out" | grep -n 'is off for acme/widget on this Mac until' | cut -d: -f1)"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$WORKDIR/no-such-script.sh" run 7 --squash --delete-branch)"; rc=$?
r8_way script-missing "the line's script missing" 0
check "#4770 R8 the line's script missing: said as a fault" "The merge line's script faulted ($WORKDIR/no-such-script.sh is missing), so this run merges as it would without the line (fault 1 of 3 running in acme/widget)." "$out"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash --delete-branch)"; rc=$?
r8_way script-crashing "the line's script crashing" 0
check "#4770 R8 the line's script crashing: said with its exit and what it printed for a person" "The merge line's script faulted (enabled exited 7: boom: a simulated crash)" "$out"
check_eq "#4770 R8 the line's script crashing: it is not run again in that run" "1" "$(ls_runs)"
r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/answers-then-crashes.sh" run 7 --squash --delete-branch)"; rc=$?
r8_same "the line's script crashing after it read the switch" 1
for bad_script in garbage two-lines odd-verdict; do
  r8_world; switch_on; out="$(MWR_LINE_SCRIPT="$LS/$bad_script.sh" run 7 --squash --delete-branch)"; rc=$?
  r8_way unparsable-answer "an answer that cannot be read ($bad_script)" 0
  check "#4770 R8 an answer that cannot be read ($bad_script): said as a fault" "The merge line's script faulted (enabled " "$out"
done
# A script that never answers is stopped at its bound, a second here, and the run goes on.
r8_world; switch_on; fifo_gate_make "$ST/never-written"
out="$(MWR_LINE_SCRIPT="$LS/hang.sh" MWR_LINE_TIMEOUT_SECONDS=1 run 7 --squash --delete-branch)"; rc=$?
r8_way script-hanging "the line's script never answering" 0
check "#4770 R8 the line's script never answering: said as a fault, with the bound" "The merge line's script faulted (enabled did not answer within 1s and was stopped)" "$out"
# THE CONTROL: with the switch on, the same comparison fails, on the one read the line then makes.
r8_world; switch_on; r8_run
check_eq "#4770 R8 control: with the switch on the merge still lands" "0" "$rc"
check "#4770 R8 control: with the switch on the run says so" "$LINE_ON_SAID" "$out"
check_eq "#4770 R8 control: with the switch on the comparison fails, on the read of the line's branches and nothing else" "> $SWEEP_READ" "$(r8_diff | grep '^[<>]')"
check_eq "#4770 R8 control: one read of the switch" "1" "$(r8_reads)"
# Each of the ten ways was held against the recorded merge, and merged as it did.
# shellcheck disable=SC2086 # each list is words
check_eq "#4839 R8 each of the ten ways the switch call can fail merged exactly as the recorded merge" \
  "$(printf '%s\n' $R8_WAYS | sort | paste -sd ' ' -)" "$(printf '%s\n' $r8_held | sort -u | paste -sd ' ' -)"

# =================================================================================================
# 35. The switch on, the breaker and what is recorded (claude-config#4770). With the switch on the
#     run says so, lists the branches under merge-line/ once and records its merge in this Mac's
#     ledger. A fault of the line's script (a non zero exit, no answer inside its bound, or a line
#     that is not its answer) never changes what merges: the run goes on as it would without the
#     line. Three faults running of one subcommand in one repository write a breaker that keeps
#     the script from being run there for 24 hours (a setting, not measured), said at the start of every run and noted in
#     the issue spool once.
# =================================================================================================
LEDGER="$MWR_LINE_DIR/acme/widget/merged.jsonl"
BREAKER="$MWR_LINE_DIR/acme/widget/breaker"
spool(){ cat "$CLAUDE_ISSUE_SPOOL_DIR"/*.jsonl 2>/dev/null; }
# A fresh pull request in the same repository on this Mac: GitHub's state and the clock start again,
# and the line's state and the spool are kept, as they are between two runs.
again(){
  local keep="$WORKDIR/keep"
  rm -rf "$keep"; mkdir -p "$keep"
  [ ! -d "$MWR_LINE_DIR" ] || mv "$MWR_LINE_DIR" "$keep/line"
  [ ! -d "$CLAUDE_ISSUE_SPOOL_DIR" ] || mv "$CLAUDE_ISSUE_SPOOL_DIR" "$keep/spool"
  fresh "$OLD" 0 "$GREEN"
  [ ! -d "$keep/line" ] || mv "$keep/line" "$MWR_LINE_DIR"
  [ ! -d "$keep/spool" ] || mv "$keep/spool" "$CLAUDE_ISSUE_SPOOL_DIR"
}
# On: said, swept, and the merge recorded with the commit GitHub gave in the read back.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 with the switch on the merge lands" "0" "$rc"
check "#4770 with the switch on the run says so" "$LINE_ON_SAID" "$out"
check_eq "#4770 the merge is recorded in this Mac's ledger with its merge commit, from the read back" \
  "{\"v\":1,\"repo\":\"acme/widget\",\"pr\":7,\"head\":\"$OLD\",\"sha\":\"4444444444444444444444444444444444444444\",\"merged_at\":\"2026-12-09T03:15:20Z\",\"recorded\":$(cat "$ST/clock")}" "$(cat "$LEDGER" 2>/dev/null)"
check_eq "#4770 the ledger costs no read of its own: one read back after the merge" "1" "$(count gh-calls '^pr view 7 --repo acme/widget --json state,headRefOid')"
check_eq "#4770 the branches under merge-line/ are listed once" "1" "$(grep -c -x -F -- "$SWEEP_READ" "$ST/gh-calls")"
check_not "#4770 a clean sweep says nothing" "under merge-line/" "$out"
check_eq "#4770 nothing is noted in the issue spool by a run with no fault" "" "$(spool)"
# A merge commit GitHub had not given yet is recorded as none.
fresh "$OLD" 0 "$GREEN"; switch_on; printf none > "$ST/merge-commit"
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 a merge whose commit GitHub did not give is recorded without one" "0|null" "$rc|$(jq -r '.sha | tojson' "$LEDGER" 2>/dev/null)"
# A branch left under merge-line/ whose commit cannot be read is said as left in place, and nothing
# is deleted (claude-config#4772: the sweep deletes another Mac's branch only by its commit's age).
fresh "$OLD" 0 "$GREEN"; switch_on; printf '[{"ref":"refs/heads/merge-line/9-on-8"}]' > "$ST/line-refs"
out="$(run 7 --squash)"; rc=$?
check "#4772 a branch under merge-line/ the sweep could not read is said as left in place" "The merge line's sweep in acme/widget could not read 1 branch or run under merge-line/, so it was left in place." "$out"
check_eq "#4770 and nothing is deleted" "0|0" "$rc|$(count gh-calls '-X DELETE')"
fresh "$OLD" 0 "$GREEN"; switch_on; printf 'gh: Server Error (HTTP 502)' > "$ST/line-refs-down"
out="$(run 7 --squash)"; rc=$?
check "#4770 a list of those branches GitHub will not give is said as not known, never as none" "The merge line could not list the branches under merge-line/ in acme/widget, so whether one was left behind is not known." "$out"
check_eq "#4770 and is no fault: the merge is still recorded" "0|1" "$rc|$(grep -c . "$LEDGER" 2>/dev/null)"
# The switch is read as the account the run merges as.
fresh "$OLD" 0 "$GREEN"; switch_on; printf 'reader\nwriter\n' > "$ST/accounts"; printf READ > "$ST/perm-reader"
out="$(run 7 --repo acme/widget --squash)"; rc=$?
check_eq "#4770 the switch is read as the account that merges" "0|writer" "$rc|$(cat "$ST/switch-asked" 2>/dev/null)"
# A fault after the switch read on turns the line off for the rest of the run.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/sweep-crashes.sh" run 7 --squash)"; rc=$?
check "#4770 a fault in the sweep is said" "The merge line's script faulted (sweep exited 3)" "$out"
check_eq "#4770 and the run merges without the line: nothing recorded, the script not run again" "0|no|2" "$rc|$([ -e "$LEDGER" ] && echo yes || echo no)|$(ls_runs)"
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/record-crashes.sh" run 7 --squash)"; rc=$?
check "#4770 a fault recording the merge is said" "The merge line's script faulted (record-merge exited 3)" "$out"
check "#4770 and the merge it could not record still landed, with exit 0" "Merged #7 in acme/widget at ${OLD:0:7}|0" "$(printf '%s\n' "$out" | grep -o 'Merged #7 in acme/widget at [0-9a-f]*')|$rc"

# Three faults running of one subcommand write the breaker.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 the first fault is counted" "(fault 1 of 3 running in acme/widget)" "$out"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 the second fault is counted" "(fault 2 of 3 running in acme/widget)" "$out"
check_eq "#4770 two faults write no breaker" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"; rc=$?
BREAKER_SAID="The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: enabled exited 7: boom: a simulated crash."
check "#4770 the third fault running writes the breaker and says so" "$BREAKER_SAID" "$out"
check_eq "#4770 the breaker ends 24 hours after the third fault" "until $(( 1000000 + 86400 ))" "$(grep '^until ' "$BREAKER" 2>/dev/null)"
check_eq "#4770 the run that wrote it still merged" "0" "$rc"
check "#4770 the breaker is noted in the issue spool" "turned the merge line off for acme/widget on this Mac until 1970-01-13 8:46 AM ET" "$(spool)"
check_eq "#4770 once" "1" "$(spool | grep -c 'turned the merge line off')"
# Every run in that repository says the breaker at its start, and the script is not run.
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"; rc=$?
check "#4770 a run under the breaker says it" "$BREAKER_SAID" "$out"
check_eq "#4770 a run under the breaker never runs the line's script, and merges" "0||0" "$rc|$(ls_runs)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
check_eq "#4770 and notes nothing more in the issue spool" "1" "$(spool | grep -c 'turned the merge line off')"
# Once its 24 hours (a setting, not measured) are over the breaker is removed and the switch is asked again.
again; switch_on; printf '%s' "$(( 1000000 + 86400 ))" > "$ST/clock"
out="$(run 7 --squash)"; rc=$?
check "#4770 a breaker past its end is said as ended" "The merge line's breaker for acme/widget ended at 1970-01-13 8:46 AM ET, so its switch is asked again." "$out"
check "#4770 and the line is on again" "$LINE_ON_SAID" "$out"
check_eq "#4770 and the breaker is gone" "0|no" "$rc|$([ -e "$BREAKER" ] && echo yes || echo no)"
# A second before its end it still holds.
again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 1000000\nwhy x\n' "$(( 1000000 + 86400 ))" > "$BREAKER"; printf '%s' "$(( 1000000 + 86399 ))" > "$ST/clock"
out="$(run 7 --squash)"; rc=$?
check "#4770 a breaker a second from its end still holds: the run says it, with its end and its reason" "The merge line (lib/merge-ahead.sh) is off for acme/widget on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: x." "$out"
check_eq "#4770 a breaker a second from its end still holds: the merge lands, the breaker is left as it was and the switch is not read" "0|until $(( 1000000 + 86400 ))|since 1000000|why x|0" \
  "$rc|$(paste -sd '|' "$BREAKER" 2>/dev/null)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
check_not "#4770 a breaker a second from its end still holds: the line is not on" "$LINE_ON_SAID" "$out"
# A breaker written again from one that could not be read was written by no fault of the script, so
# a run under it says the reason its file records and nothing the file does not hold.
again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'until %s\nsince 1000000\nwhy the breaker found there could not be read\n' "$(( 1000000 + 86400 ))" > "$BREAKER"; printf '%s' "$(( 1000000 + 86399 ))" > "$ST/clock"
out="$(run 7 --squash)"
check "#4839 a run under a breaker written again from an unreadable one says the reason its file records" "on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records this reason: the breaker found there could not be read. Until then" "$out"
check_not "#4839 and does not say the script faulted" "faulted" "$out"
again; switch_on; printf 'until %s\nsince 1000000\n' "$(( 1000000 + 86400 ))" > "$BREAKER"
out="$(run 7 --squash)"
check "#4839 a run under a breaker whose file holds no reason says it records none" "on this Mac until 1970-01-13 8:46 AM ET. Its breaker file records no reason. Until then" "$out"
# A breaker that cannot be read is never read as none and never lasts for ever: it is written again.
for broken in 'garbage' 'until soon' "until $(( 1000000 + 86400 * 30 ))" ''; do
  again; switch_on; mkdir -p "$MWR_LINE_DIR/acme/widget"; printf '%s\n' "$broken" > "$BREAKER"
  out="$(run 7 --squash)"; rc=$?
  check "#4770 a breaker that cannot be believed ($broken) is written again, to end in 24 hours" "could not be read as a breaker ending within 24 hours, so it was written again and ends at 1970-01-13 8:46 AM ET" "$out"
  check_eq "#4770 a breaker that cannot be believed ($broken): the line stays off and the merge lands" "0|until $(( 1000000 + 86400 ))|0" "$rc|$(grep '^until ' "$BREAKER" 2>/dev/null)|$(grep -c -x -F -- "$SWITCH_READ" "$ST/gh-calls")"
done
# An answer between two faults ends the run of faults.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
again; switch_on
out="$(run 7 --squash)"
check "#4770 an answer after two faults: the line is on" "$LINE_ON_SAID" "$out"
again; switch_on
out="$(MWR_LINE_SCRIPT="$LS/crash.sh" run 7 --squash)"
check "#4770 and the next fault is the first of a new run of them" "(fault 1 of 3 running in acme/widget)" "$out"
check_eq "#4770 so no breaker is written" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
# A subcommand that faults on every run reaches the breaker, though the switch's own read answers in
# each of those runs. Ten runs each: the third writes the breaker, and the seven after it run nothing.
for part in sweep record; do
  case "$part" in sweep) each=2; sub=sweep ;; *) each=3; sub=record-merge ;; esac
  fresh "$OLD" 0 "$GREEN"; switch_on; trail=""; third=""
  for n in 1 2 3 4 5 6 7 8 9 10; do
    [ "$n" -eq 1 ] || { again; switch_on; }
    out="$(MWR_LINE_SCRIPT="$LS/$part-crashes.sh" run 7 --squash)"; rc=$?
    trail="$trail $rc:$(ls_runs)"
    [ "$n" -ne 3 ] || third="$out"
  done
  check_eq "#4770 a $sub that faults on every run: each of ten runs merges, and the script is not run after the third" " 0:$each 0:$each 0:$each 0: 0: 0: 0: 0: 0: 0:" "$trail"
  check "#4770 a $sub that faults on every run: the third fault is counted as the third" "The merge line's script faulted ($sub exited 3), so this run merges as it would without the line (fault 3 of 3 running in acme/widget)." "$third"
  check_eq "#4770 a $sub that faults on every run: the breaker is written, naming it" "why $sub exited 3" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
  check "#4770 a $sub that faults on every run: the tenth run says the breaker" "Its breaker file records this reason: $sub exited 3." "$out"
  check_eq "#4770 a $sub that faults on every run: noted in the issue spool, once" "1" "$(spool | grep -c 'turned the merge line off')"
done

# The switch's reads are recorded: three failed reads running, in a repository whose last clean
# answer was on, are noted in the issue spool, once. A failed read is not a 404 or a clean answer.
SWITCH_REC="$MWR_LINE_DIR/acme/widget/switch"
LOST='could not read the merge line'"'"'s switch (.claude/merge-ahead.json) in acme/widget 3 times running'
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(run 7 --squash)"
check_eq "#4770 a clean read of the switch is recorded with its answer" "last-clean on|failed 0" "$(grep '^last-clean ' "$SWITCH_REC" 2>/dev/null)|$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
for n in 1 2; do
  again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
  out="$(run 7 --squash)"
  check "#4770 failed read $n of a switch that was on is said in the run" "The merge line's switch in acme/widget (.claude/merge-ahead.json) could not be read (unreadable), and it was on when last read, so the line is off for this run." "$out"
done
check_eq "#4770 two failed reads are counted and note nothing" "failed 2|0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c "$LOST")"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
out="$(run 7 --squash)"; rc=$?
check_eq "#4770 the third failed read running of a switch that was on is noted in the issue spool, and the merge lands" "0|1" "$rc|$(spool | grep -c "$LOST")"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
out="$(run 7 --squash)"
check_eq "#4770 a fourth is not noted again" "failed 4|1" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c "$LOST")"
again; switch_on
out="$(run 7 --squash)"
check_eq "#4770 a clean read ends the run of failed reads" "failed 0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
# A 404 is an answer: it ends a run of failed reads and is never counted as one.
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; out="$(run 7 --squash)"
again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"; out="$(run 7 --squash)"
again; out="$(run 7 --squash)"
check_eq "#4770 a 404 ends a run of failed reads, and leaves the last clean answer as it was" "last-clean on|failed 0" "$(grep '^last-clean ' "$SWITCH_REC" 2>/dev/null)|$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)"
# A repository never switched on: failed reads are counted, and nothing is said or noted.
fresh "$OLD" 0 "$GREEN"
for n in 1 2 3 4; do
  again; printf 'gh: Server Error (HTTP 502)' > "$ST/switch-down"
  out="$(run 7 --squash)"
done
check_eq "#4770 failed reads in a repository never switched on are counted and note nothing" "failed 4|0" "$(grep '^failed ' "$SWITCH_REC" 2>/dev/null)|$(spool | grep -c .)"
check_not "#4770 and the run says nothing of the line" "merge line" "$out"

# =================================================================================================
# 36. A branch under merge-line/ is never merged (claude-config#4770). The line keeps the code it
#     tests ahead of its turn on branches of that name, which hold other pull requests' code
#     combined, so a pull request from one is refused at the first look, before any gate, update or
#     wait, whether or not the line is switched on.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"; printf 'merge-line/7-on-6' > "$ST/head-ref"
out="$(run 7 --squash --delete-branch)"; rc=$?
check_eq "#4770 a pull request whose branch is under merge-line/ is refused" "1" "$rc"
check "#4770 saying which branch and why" "Stopped: #7's branch merge-line/7-on-6 is under merge-line/, where the merge line keeps the code it tests ahead of its turn, and a branch there is never merged. Nothing was merged." "$out"
check_eq "#4770 nothing is merged, updated or deleted" "0 0 0" "$(count gh-calls 'pr merge') $(count gh-calls 'pr update-branch') $(count gh-calls '-X DELETE')"
check_eq "#4770 it is refused at the first look: one read of the pull request and nothing after it" "1" "$(grep -c . "$ST/gh-calls")"
check_eq "#4770 and before any gate is asked" "" "$(cat "$ST"/*-gate-payloads 2>/dev/null)"
# A name that only holds the words is not under the prefix: the run goes on past the first look, to
# the reads every run makes (this world answers for no branch of that name, so it stops there).
fresh "$OLD" 0 "$GREEN"; printf 'feat/merge-line/x' > "$ST/head-ref"
out="$(run 7 --squash)"; rc=$?
check_not "#4770 a branch that only holds merge-line/ further in is not refused for it" "is under merge-line/" "$out"
[ "$(grep -c . "$ST/gh-calls")" -gt 1 ] && ok || bad "#4770 a branch that only holds merge-line/ further in is read past the first look ($(grep -c . "$ST/gh-calls") call(s))"

# =================================================================================================
# 37. The ahead test at depth 2, wired in (claude-config#4772). The run next behind the one holding
#     the turn asks the line's script to test its pull request on top of the holder's, while it
#     waits: at its looks at GitHub, and at once when the holder says it has brought its head up to
#     date (its hint). Once it takes the turn it asks how that test stands; once its own head's
#     runs have finished it asks whether they stood on it. Every one of those is a child process
#     call of the line's script, made only with the switch on, so these cases answer each from a
#     stand in and check what the helper does with the answer. What the script itself does is
#     test-merge-ahead-line.sh's.
# =================================================================================================
# The stand in answers a subcommand from ls-<subcommand> in the world, one line a call and its last
# line again once they run out, and runs the real script for any subcommand with no answers. Every
# call's arguments go to line-args.
cat > "$LS/answers.sh" <<EOS
#!/usr/bin/env bash
sub="\${1:-}"
printf '%s\n' "\$*" >> "\$ST/line-args"
f="\$ST/ls-\$sub"
if [ -f "\$f" ]; then
  n=\$(( \$(cat "\$f.n" 2>/dev/null || echo 0) + 1 )); printf '%s' "\$n" > "\$f.n"
  l="\$(sed -n "\${n}p" "\$f")"; [ -n "\$l" ] || l="\$(tail -n 1 "\$f")"
  printf '%s: %s\n' "\$sub" "\$l"; exit 0
fi
exec bash '$DIR/lib/merge-ahead.sh' "\$@"
EOS
AL="$LS/answers.sh"
AURL="https://github.com/acme/widget/actions/runs/501"
TIMINGS="$MWR_TIMINGS_DIR/acme/widget.jsonl"
args_of(){ grep "^$1 " "$ST/line-args" 2>/dev/null; }
line_of(){ jq -r '.line // "none"' "$TIMINGS" 2>/dev/null | tail -n 1; }
# Every decline and cancel the run met, as line|why pairs joined by ;, or none without the field.
whys_of(){ jq -r 'if has("line_why") then [.line_why[] | "\(.line)|\(.why)"] | join(";") else "none" end' "$TIMINGS" 2>/dev/null | tail -n 1; }
# #9's run holds the turn and #7's waits next behind it. Each sleep runs this step: the first has #9
# say its head is up to date, the second has #9 merge and leave, and once #7 is updated its new
# head's checks go green.
ahead_world(){
  fresh "$OLD" 4 "$GREEN"; switch_on
  printf '%s\n' "$NEW" > "$ST/next-heads"
  printf '3\n0\n' > "$ST/review-answers"
  "$BIN/take-turn" acme/widget 9
  local step
  step="[ -e \"\$ST/s-hint\" ] || { $(hint 9 3333333333333333333333333333333333333333); touch \"\$ST/s-hint\"; exit 0; }; [ -e \"\$ST/s-left\" ] || { $(leave 9); touch \"\$ST/s-left\"; exit 0; }; [ \"\$(cat \"\$ST/head\")\" != $NEW ] || printf '%s' '$GREEN' > \"\$ST/rollup\""
  for _ in $(seq 1 40); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
}
ahead_run(){ out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?; }

# THE WHOLE PATH: built while #9 holds the turn, passed by the time #7 takes it, and #7's own run
# after its update stands on it.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "hit run=601 net=0 calls=4" > "$ST/ls-after-update"
# An earlier run here read that the repository's reuse was switched off, and left its mark (#5126).
REUSE_OFF_MARK="$MWR_LINE_DIR/acme/widget/reuse-off"
mkdir -p "$MWR_LINE_DIR/acme/widget"; printf 'since 999000\n' > "$REUSE_OFF_MARK"
ahead_run
check_eq "#5126 a run that stood on its ahead test removes the mark that reuse is off, since reuse is on" "no" "$([ -e "$REUSE_OFF_MARK" ] && echo yes || echo no)"
check_not "#5126 and says nothing of reuse being off" "Reuse is switched off" "$out"
check_eq "#4772 a run tested ahead of its turn merges" "0" "$rc"
check "#4772 the tree is said when it is built, naming the holder and the branch" "Testing #7 ahead of its turn, on top of #9 on top of main: built merge-line/0123456789abcdef on GitHub and started its checks there." "$out"
check_eq "#4772 the first tick is at the first look in line, the second at once when the holder says its head is up to date" "2" "$(args_of tick | grep -c .)"
check_eq "#4772 the tick names this run's pull request, the holder's, this run's own ticket and pid, and the time" \
  "tick --repo acme/widget --pr 7 --holder-pr 9 --ticket 2 --pid" "$(args_of tick | sed -n -E '1{s/ --pid .*/ --pid/;p;}')"
check_not "#4772 merging as gh's active account it names no account, so the script reads which that is" "--account" "$(args_of tick | sed -n 1p)"
check "#4772 the running test is said with its link" "#7's ahead test on top of #9 is running: $AURL." "$out"
check_eq "#4772 at-turn is asked once the turn is taken, and before the update" "at-turn --repo acme/widget --pr 7 --now" "$(args_of at-turn | sed -n -E '1{s/ [0-9]+$//;p;}')"
check "#4772 a passed test is said, and the run is updated at once" "#7's ahead test passed for the tree its update will make, and that tree's reuse record is stored, so it is updated now and its own run can stand on that one." "$out"
check_eq "#4772 after-update is asked for the head the update made" "after-update --repo acme/widget --pr 7 --head $NEW --now" "$(args_of after-update | sed -n -E '1{s/ [0-9]+$//;p;}')"
check "#4772 a hit is said" "#7's own run stood on its ahead test (run 601)" "$out"
check_eq "#5486 the timing record names what the line did, at version 3, with no decline or cancel met" "3|hit|" "$(jq -r '.v' "$TIMINGS" 2>/dev/null | tail -n 1)|$(line_of)|$(whys_of)"
# R3: the line changes nothing about how the merge is made. It goes through the same squash merge
# as any other, matched to the head, read back as merged, with the closing keywords judged first,
# so GitHub closes the issues it names; nothing is pushed from a branch under merge-line/.
check_eq "#4772 R3 the merge is today's squash merge of the updated head" "1" "$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
check "#4772 R3 and is read back merged" "Merged #7 in acme/widget at ${NEW:0:7}" "$out"
check "#4772 R3 its closing keywords were judged before the merge" "pr merge 7" "$(cat "$ST/closing-gate-payloads" 2>/dev/null)"
check_eq "#4772 R3 nothing reaches GitHub from the line but through its script, past the sweep's one read" "0" "$(grep -v -x -F -- "$SWEEP_READ" "$ST/gh-calls" | grep -c -e 'merge-line' -e 'git/refs' -e '/merges' -e '/dispatches')"
check_eq "#4772 R3 and nothing is said on the pull request" "0" "$(grep -c -e '^pr comment' -e '/comments' "$ST/gh-calls")"

# A RED AHEAD TEST: said in the status line, with the failed job and that the fault may be in either
# pull request, and noted in the issue spool, never on the pull request. #7 keeps its place, its own
# run decides, and it merges on that.
ahead_world
printf '%s\n' "failed run=501 url=$AURL calls=4 job=tests (ubuntu-latest)" > "$ST/ls-tick"
printf '%s\n' "failed run=501 url=$AURL calls=3 job=tests (ubuntu-latest)" > "$ST/ls-at-turn"
printf '%s\n' "wasted-failed run=501 net=12 calls=4" > "$ST/ls-after-update"
ahead_run
check "#4772 a red ahead test is said with its job, and that the fault may be in either pull request" "#7's ahead test on top of #9 failed: tests (ubuntu-latest) (the fault may be in either pull request): $AURL. #7 keeps its place in line, and its own checks decide." "$out"
check_eq "#4772 and is said once, however often it is asked" "1" "$(printf '%s\n' "$out" | grep -c "ahead test on top of #9 failed")"
check "#4772 and noted in the issue spool" "ahead test of acme/widget#7 on top of #9 failed: tests (ubuntu-latest)" "$(spool)"
check_eq "#4772 once" "1" "$(spool | grep -c 'on top of #9 failed')"
check_eq "#4772 never on the pull request" "0" "$(grep -c -e '^pr comment' -e '/comments' "$ST/gh-calls")"
check_eq "#4772 and the run still merges on its own checks" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
check_eq "#4772 the timing record says what the line spent for nothing" "wasted-failed" "$(line_of)"
# An after-update held by the GitHub allowance floor (#4841) is no fault of the line: it is said
# once and asked again at the next look, and the run merges.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=3" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "unreadable allowance-floor calls=0" > "$ST/ls-after-update"
ahead_run
check "#4841 an after-update held by the allowance floor is said as that" "The merge line did not read whether #7's own run stood on its ahead test: the GitHub allowance is under the floor kept for merges." "$out"
check_eq "#4841 once" "1" "$(printf '%s\n' "$out" | grep -c "floor kept for merges")"
check_eq "#4841 and is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#4841 and the run merges" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash --match-head-commit $NEW")"
# Any read the after-update could not make is in its contract, never a fault: said once, asked again.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=3" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "unreadable api-error runs of the head calls=1" > "$ST/ls-after-update"
ahead_run
check "#4772 an after-update GitHub would not answer is said as unreadable" "The merge line could not read whether #7's own run stood on its ahead test (unreadable api-error runs of the head), so it asks again at the next look." "$out"
check_eq "#4772 and is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#4772 and the run merges, recorded" "0|1" "$rc|$(args_of record-merge | grep -c .)"

# AN OUTSIDE MOVE OF MAIN: the tree built before it was canceled and built again, which is said.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "started branch=merge-line/fedcba9876543210 run=pending prev=outside-move:4444444444444444444444444444444444444444 calls=9" > "$ST/ls-tick"
printf '%s\n' "canceled outside-move sha=5555555555555555555555555555555555555555 calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a tree canceled because main moved outside the line is said, naming main's new tip" "The ahead test before it was canceled: main moved to 4444444, a merge outside the line." "$out"
check "#4772 and a test canceled at the turn is said the same way" "#7's ahead test was canceled: main moved to 5555555, a merge outside the line." "$out"
check_eq "#4772 a canceled test is never asked whether the update stood on it" "" "$(args_of after-update)"
check_eq "#4772 the timing record names the outside move, as its own tally" "canceled:outside-move|0" "$(line_of)|$rc"
check_eq "#5486 and keeps each cancel whole: the tree before, canceled at a tick, and the one canceled at the turn" \
  "canceled:outside-move|prev=outside-move:4444444444444444444444444444444444444444;canceled:outside-move|outside-move sha=5555555555555555555555555555555555555555" "$(whys_of)"

# THE HOLDER STOPPED WITHOUT MERGING (claude-config#5018): main never moved, so the cancel at the turn
# says that, and is tallied by its own name, never as an outside move.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" > "$ST/ls-tick"
printf '%s\n' "canceled holder-not-merged sha=5555555555555555555555555555555555555555 calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5018 a test canceled because the pull request ahead stopped without merging is said as that" "#7's ahead test was canceled: the pull request it was built on stopped without merging, so main is still at 5555555." "$out"
check_not "#5018 and never as a merge outside the line" "a merge outside the line" "$out"
check_eq "#5018 the timing record names it, as its own tally" "canceled:holder-not-merged|0" "$(line_of)|$rc"
check_eq "#5486 with its whole reason" "canceled:holder-not-merged|holder-not-merged sha=5555555555555555555555555555555555555555" "$(whys_of)"

# TWO HELPERS STARTED AT ONCE (claude-config#5018): the orchestrate skill starts each ready pull
# request's helper as soon as it is ready and leaves the order to the turn. #9's helper is a real run,
# started first and held asleep at a pipe while its checks run, so it holds the turn; #7's, started
# beside it, waits behind #9 without touching its pull request, and asks the line to test it on top
# of #9. With the switch off the two queue the same way and the line is asked nothing.
hold_sleep(){ (
  set +e +u
  : > "$ST/asleep-$HOLD_ME"
  read -r -t "$HANG_S" _ <> "$ST/hold-$HOLD_ME" || exit 0
  [ ! -e "$ST/stop-$HOLD_ME" ] || kill -TERM "$$"
  exit 0
) }
export -f hold_sleep
export HANG_S
two_run(){   # two_run <on|off>: #9 holding the turn in a real run, then #7 started beside it
  fresh "$OLD" 0 "$PENDING"; [ "$1" != on ] || switch_on
  fifo_gate_make "$ST/hold-9" || bad "#5018 ($1) #9's pipe could not be made"
  printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" > "$ST/ls-tick"
  ( cd "$REPO" && HOLD_ME=9 MWR_SLEEP=hold_sleep MWR_LINE_SCRIPT="$AL" mwr_helper 9 --squash > "$ST/run-9.out" 2>&1 ) &
  two_pid=$!
  hang_wait "[ -e '$ST/asleep-9' ]" 0.01 || bad "#5018 ($1) #9's run never reached its wait on checks"
  out="$(MWR_LINE_SCRIPT="$AL" MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
  : > "$ST/stop-9"; fifo_gate_say "$ST/hold-9" "let #9 go" go || true
  fifo_gate_reap "$two_pid" "#9's run" >/dev/null
  out9="$(cat "$ST/run-9.out" 2>/dev/null)"
}
two_run on
check "#5018 the first helper takes the turn" "Took the turn to merge in acme/widget" "$out9"
check "#5018 the second, started beside it, waits behind it" "waiting for its turn to merge in acme/widget, which #9 holds (1 ahead of it in line)." "$out"
check_eq "#5018 and is still waiting when its looks run out" "3" "$rc"
check_eq "#5018 the line is asked to test it on top of the run holding the turn" \
  "tick --repo acme/widget --pr 7 --holder-pr 9 --ticket 2 --pid" "$(args_of tick | sed -n -E '1{s/ --pid .*/ --pid/;p;}')"
check "#5018 and the ahead test is started and said" "Testing #7 ahead of its turn, on top of #9 on top of main: built merge-line/0123456789abcdef on GitHub and started its checks there." "$out"
check_eq "#5018 nothing was updated or merged under the run holding the turn" "0 0" "$(count gh-calls 'pr update-branch') $(count gh-calls 'pr merge')"
check_eq "#5018 each run gave its place up as it stopped" "" "$(ls "$MWR_TURN_DIR/acme/widget" 2>/dev/null | grep -E '^[0-9]+$')"
two_run off
check "#5018 with the switch off the second still waits behind the first" "which #9 holds (1 ahead of it in line)." "$out"
check_eq "#5018 and still touches nothing" "3 0 0" "$rc $(count gh-calls 'pr update-branch') $(count gh-calls 'pr merge')"
check_eq "#5018 but the line is asked to test nothing ahead" "" "$(args_of tick)"

# A passed test lets the update skip the settle wait only for the main it was measured on: main
# moving again later in the same run is waited out as usual.
ahead_world
printf '%s\n%s\n' "$NEW" "$NEWER" > "$ST/next-heads"
step="[ -e \"\$ST/s-hint\" ] || { $(hint 9 3333333333333333333333333333333333333333); touch \"\$ST/s-hint\"; exit 0; }; [ -e \"\$ST/s-left\" ] || { $(leave 9); printf m1 > \"\$ST/main-tip\"; touch \"\$ST/s-left\"; exit 0; }; if [ \"\$(cat \"\$ST/head\")\" = $NEW ] && [ ! -e \"\$ST/s-moved\" ]; then printf 2 > \"\$ST/behind\"; printf m2 > \"\$ST/main-tip\"; touch \"\$ST/s-moved\"; exit 0; fi; [ \"\$(cat \"\$ST/head\")\" != $NEWER ] || printf '%s' '$GREEN' > \"\$ST/rollup\""
: > "$ST/on-sleep"; for _ in $(seq 1 60); do printf '%s\n' "$step" >> "$ST/on-sleep"; done
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" \
  "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "hit run=601 net=0 calls=4" > "$ST/ls-after-update"
out="$(MWR_LINE_SCRIPT="$AL" MWR_SETTLE_SECONDS=90 run 7 --squash)"; rc=$?
check "#4772 the passed test lets the first update go at once" "#7's ahead test passed for the tree its update will make" "$out"
check_eq "#4772 the first update is made at once though main had just moved" "1000060" "$(head -n 1 "$ST/update-times")"
check "#4772 a later move of main in the same run is waited out" "still moving" "$out"
check_eq "#4772 and the run updates twice and merges" "2|0" "$(count gh-calls 'pr update-branch 7')|$rc"

# A DECLINE: said once, the line asked nothing more in this run, and recorded as a decline.
ahead_world
printf '%s\n' "off not-own calls=3" > "$ST/ls-tick"
ahead_run
check "#4772 a decline is said with its reason" "#7 is not tested ahead of its turn on top of #9 (the merge line's reason: not-own)." "$out"
check_eq "#4772 a reason that holds for the run is asked once, and nothing after it" "1|" "$(args_of tick | grep -c .)|$(args_of at-turn)$(args_of after-update)"
check_eq "#4772 the timing record names the decline" "declined:not-own|0" "$(line_of)|$rc"
check_eq "#5486 with its whole reason beside it" "declined:not-own|not-own" "$(whys_of)"
# A reason that can pass (the owner's queue busy) is asked again at the holder's hint. The answers
# are in the tick's own form (merge-ahead.sh): the first failing clause and whose it is, then all.
ahead_world
printf '%s\n' "off ineligible queue:both all=queue:both stale-queued=3 calls=4" "off ineligible queue:both all=queue:both stale-queued=4 calls=4" > "$ST/ls-tick"
ahead_run
check_eq "#4772 a reason that can pass is asked again" "2" "$(args_of tick | grep -c .)"
check_eq "#4772 and the same clause is said once, however many of the owner's runs are stale" "1" "$(printf '%s\n' "$out" | grep -c "is not tested ahead of its turn")"
check "#5486 said with its clause" "(the merge line's reason: ineligible queue:both all=queue:both stale-queued=3)." "$out"
check_eq "#5486 the timing record names the clause that declined" "declined:ineligible:queue|0" "$(line_of)|$rc"
check_eq "#5486 and keeps the whole reason once, as first met" "declined:ineligible:queue|ineligible queue:both all=queue:both stale-queued=3" "$(whys_of)"
# A run that meets one clause and then another keeps each, and says each.
ahead_world
printf '%s\n' "off ineligible queue:both all=queue:both calls=4" "off ineligible approval:2 all=approval:2,queue:both calls=4" > "$ST/ls-tick"
ahead_run
check_eq "#5486 a second clause met later in the run is said too" "2" "$(printf '%s\n' "$out" | grep -c "is not tested ahead of its turn")"
check "#5486 naming it" "(the merge line's reason: ineligible approval:2 all=approval:2,queue:both)." "$out"
check_eq "#5486 the record's line is the last clause met" "declined:ineligible:approval" "$(line_of)"
check_eq "#5486 and it keeps every clause the run met, in order" \
  "declined:ineligible:queue|ineligible queue:both all=queue:both;declined:ineligible:approval|ineligible approval:2 all=approval:2,queue:both" "$(whys_of)"
# A fact the eligibility check lacked is the clause, named whole.
ahead_world
printf '%s\n' "off ineligible missing:queue.applied all=missing:queue.applied calls=4" > "$ST/ls-tick"
ahead_run
check_eq "#5486 a missing fact is recorded as the clause" "declined:ineligible:missing:queue.applied" "$(line_of)"
# A decline and then a test started: the line says attempted, and the decline is still kept.
ahead_world
printf '%s\n' "off ineligible queue:both all=queue:both calls=4" "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" > "$ST/ls-tick"
printf '%s\n' "none calls=1" > "$ST/ls-at-turn"
ahead_run
check_eq "#5486 a decline before a test started is kept beside attempted" "attempted|declined:ineligible:queue|ineligible queue:both all=queue:both|0" "$(line_of)|$(whys_of)|$rc"
# The decisions are the record's to describe, never to change: each reason asks the tick as often as
# before the whole reason was kept (lasting ones once), the run merges, and its detail is recorded.
for dec in "restarts-spent prev=new-holder:12|1|declined:restarts-spent" "undeclared tests.yml|1|declined:undeclared" \
  "brake-tripped until=2000000 net=12 merges=3 tolerance=0.1|1|declined:brake-tripped" \
  "branch-taken merge-line/0123456789abcdef|2|declined:branch-taken" "files-incomplete 7 read=3 of=5|2|declined:files-incomplete"; do
  IFS='|' read -r dwhy dticks dline <<<"$dec"
  ahead_world
  printf '%s\n' "off $dwhy calls=3" > "$ST/ls-tick"
  ahead_run
  check_eq "#5486 $dline asks the tick $dticks time(s) and the run merges, as before" "$dticks|1|0" "$(args_of tick | grep -c .)|$(count gh-calls '^pr merge 7')|$rc"
  check_eq "#5486 $dline is recorded with its whole reason" "$dline|$dline|$dwhy" "$(line_of)|$(whys_of)"
done
ahead_world
printf '%s\n' "conflict calls=3" > "$ST/ls-tick"
ahead_run
check_eq "#5486 a pair that cannot merge is asked again, said once, and kept once" "2|1|declined:conflict|declined:conflict|conflict" \
  "$(args_of tick | grep -c .)|$(printf '%s\n' "$out" | grep -c "cannot be merged together")|$(line_of)|$(whys_of)"
# A dispatch the tick read as never started and sent again is said.
ahead_world
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none resent=tests.yml calls=8" > "$ST/ls-tick"
ahead_run
check "#4772 a start recorded and never sent is said as sent again" "The merge line's start of tests.yml for #7's ahead test was recorded but never started a run, so it was sent again." "$out"
# A brake that cannot count what the line spent is said and noted in the issue spool, once.
ahead_world
printf '%s\n' "off brake-unpriced entries=2 calls=3" > "$ST/ls-tick"
ahead_run
check "#4772 a brake that cannot price the line's runs is said" "(the merge line's reason: brake-unpriced entries=2)." "$out"
check "#4772 and noted in the issue spool" "its spending brake could not count what the line has spent (brake-unpriced entries=2)" "$(spool)"
check_eq "#4772 once" "1" "$(spool | grep -c 'spending brake could not count')"

# WAITING ON A TEST STILL RUNNING when the turn comes, for no longer than a run here takes.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=100 url=$AURL calls=3" "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a test still running at the turn is waited on, bounded" "Head ${OLD:0:7}: waiting up to " "$out"
check "#4772 saying why" "for its ahead test ($AURL) to finish and its reuse record to be stored (" "$out"
check "#4772 saying why" "), since its own run after the update can then stand on it." "$out"
check_eq "#4772 at-turn is asked again after the wait, and the run then updates and merges" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=99999 took=none url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#4772 a test that has run past the bound is not waited on, the default when nothing is measured (#5083)" "#7's ahead test has run for 1666m 39s, past the 30m 00s it is waited on for (no ahead run has passed in acme/widget yet, and its check runs were not measured either, so 30m 00s), so it is updated without waiting on it." "$out"
check_eq "#4772 and the run updates at once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"

# THE WAIT IS BOUNDED BY HOW LONG AHEAD RUNS TAKE HERE, AND COVERS THE REUSE RECORD (claude-config#5083).
# An ahead run is a whole workflow run that also waits for a runner, so it can outlast every check run;
# bounded by the check runs, the update would come before its test passes and its own run would test
# every job again. RECENT_493 is a fixture of one check run, set shorter than the ahead run here.
ATREE=6666666666666666666666666666666666666666
RECENT_493='{"total_count":1,"workflow_runs":[{"head_sha":"r1","event":"pull_request","status":"completed","conclusion":"success","run_attempt":1,"created_at":"2025-10-23T06:13:20Z","updated_at":"2025-10-23T06:21:33Z"}]}'
ahead_world; printf '%s' "$RECENT_493" > "$ST/recent-runs"
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=600 took=600 url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 the check runs here took 8m 13s, the bound the wait used to have" "took 8m 13s" "$out"
check_not "#5083 a test running past the slowest check run is not given up on while within how long ahead runs take" "past the" "$out"
check "#5083 the wait says what it waits for and what its bound rests on" "for its ahead test ($AURL) to finish and its reuse record to be stored (the longest of acme/widget's recent ahead runs took 10m 00s, and 5m 00s more for its reuse record)" "$out"
check "#5083 and how much of it is left" "5m 00s of that is left." "$out"
check_eq "#5083 at-turn is asked again, and the run then updates once and merges" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# Past that bound it gives up, saying the bound and what it rests on.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=1000 took=600 url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a test past how long ahead runs take here and the record's margin is given up on" "#7's ahead test has run for 16m 40s, past the 15m 00s it is waited on for (the longest of acme/widget's recent ahead runs took 10m 00s, and 5m 00s more for its reuse record), so it is updated without waiting on it." "$out"
check_eq "#5083 and the run updates at once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# The bound never passes its ceiling, however long ahead runs have taken.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=3700 took=5000 url=$AURL calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 the bound is held to its ceiling" "past the 60m 00s it is waited on for (the longest of acme/widget's recent ahead runs took 83m 20s, and 5m 00s more for its reuse record, held to the ceiling of 60m 00s), so it is updated without waiting on it." "$out"
# Ahead runs it could not read, or none passed yet, fall back to the check runs and the margin.
ahead_world; printf '%s' "$RECENT_493" > "$ST/recent-runs"
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=600 took=unread url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 ahead runs it could not read fall back to the check runs and the record's margin" "(acme/widget's recent ahead runs could not be read, so the longest of its recent check runs, 8m 13s, and 5m 00s more for its reuse record)" "$out"
check_eq "#5083 and that bound is waited on" "2|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# A PASSED TEST WHOSE TREE HAS NO REUSE RECORD YET is waited on until the record is stored, here
# after a test still running passes: each wait in turn.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "running run=501 elapsed=100 took=600 url=$AURL calls=3" "passed run=501 url=$AURL sha=m1 record=no tree=$ATREE calls=3" "passed run=501 url=$AURL sha=m1 record=yes tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a passed test with no record yet is waited on, saying for what and how long is left" "Head ${OLD:0:7}: its ahead test passed ($AURL); waiting up to 5m 00s for the reuse record of the tree its update will make (green-tree-6666666), since its own run can stand on the test only once that record is stored. 5m 00s of that is left." "$out"
check "#5083 then the record is said stored and the run updated" "#7's ahead test passed for the tree its update will make, and that tree's reuse record is stored, so it is updated now and its own run can stand on that one." "$out"
check_eq "#5083 at-turn is asked at each wait, and the run then updates once and merges" "3|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"
# A record that never comes: given up on after the margin, said, and updated as before. Looks two
# minutes apart keep the run short.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=no tree=$ATREE calls=3" > "$ST/ls-at-turn"
out="$(MWR_POLL_SECONDS=120 MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#5083 a record never stored is given up on after the margin" "#7's ahead test passed, but the reuse record of the tree its update will make (green-tree-6666666) was still not stored after " "$out"
check "#5083 saying what that costs" ", so it is updated now, and its own run may run every job again." "$out"
check_eq "#5083 and the run updates once and merges" "1|0" "$(count gh-calls '^pr update-branch 7')|$rc"
check_eq "#5083 having asked at each look in the margin" "1" "$([ "$(args_of at-turn | grep -c .)" -ge 3 ] && echo 1)"
# A record it could not read is no reason to wait: said, and updated as before.
ahead_world
printf '%s\n' "running run=501 since=1000000 url=$AURL prev=none calls=6" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL sha=m1 record=unread tree=$ATREE calls=3" > "$ST/ls-at-turn"
ahead_run
check "#5083 a record it could not read is said, and the run updated without waiting" "#7's ahead test passed for the tree its update will make, but whether that tree's reuse record is stored could not be read, so it is updated now without waiting for it." "$out"
check_eq "#5083 asking once" "1|1|0" "$(args_of at-turn | grep -c .)|$(count gh-calls '^pr update-branch 7')|$rc"

# A PREDICTED HIT THAT RAN IN FULL turns the line off here, at once, with the breaker, and is noted.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "full-despite-match run=601 net=24 calls=4" > "$ST/ls-after-update"
ahead_run
check "#4772 a predicted hit that ran in full is said, with the breaker" "#7's own run ran in full though its ahead test had passed the same tree, so the merge line is off for acme/widget on this Mac until 1970-01-13 " "$out"
check_eq "#4772 the breaker is written, naming why" "why full-despite-match on #7 (run 601)" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
check "#4772 and noted in the issue spool" "ran in full though its ahead test had passed the same tree" "$(spool)"
check_eq "#4772 and the merge still lands" "0|full-despite-match" "$rc|$(line_of)"
check_eq "#4772 and is still recorded in the line's ledger, though no new ahead work starts" "1" "$(args_of record-merge | grep -c .)"
REUSE_OFF_SAID="Reuse is switched off in acme/widget's CI, so the merge line's ahead tests cannot save CI time there until reuse is switched on. This is said once for acme/widget on this Mac."
check_not "#5126 with nothing said of reuse being off, that is not said" "Reuse is switched off" "$out"

# AN OBSERVED MATCH (claude-config#5126): the repository's reuse is switched off, so #7's own run ran
# every check, and named the ahead test's run as the one it would have stood on. That is said in one
# line and recorded as the run's line value, and it never writes the breaker.
# ahead_observed <after-update's answer> [again]: with again, the line's folder is kept from the run
# before, as it is between two runs on this Mac.
ahead_observed(){
  local keep="$WORKDIR/keep"
  rm -rf "$keep"; mkdir -p "$keep"
  [ "${2:-}" != again ] || [ ! -d "$MWR_LINE_DIR" ] || mv "$MWR_LINE_DIR" "$keep/line"
  ahead_world
  [ ! -d "$keep/line" ] || { rm -rf "$MWR_LINE_DIR"; mv "$keep/line" "$MWR_LINE_DIR"; }
  printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
  printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
  printf '%s\n' "$1" > "$ST/ls-after-update"
  ahead_run
}
ahead_observed "observed-match run=501 net=24 reuse=off calls=4"
check "#5126 an observed match is said in one plain line" "#7's ahead test passed the same tree, and its own run would have stood on it with reuse on; reuse is off in acme/widget, so every check ran." "$out"
check_eq "#5126 it writes no breaker" "no" "$([ -e "$BREAKER" ] && echo yes || echo no)"
check_not "#5126 and the line is not said to be off" "the merge line is off for acme/widget" "$out"
check_eq "#5126 the merge lands, and its timing record says observed-match" "0|observed-match" "$rc|$(line_of)"
check_eq "#5126 it is no fault of the line" "0" "$(find "$MWR_LINE_DIR" -name 'faults.after-update' 2>/dev/null | grep -c .)"
check_eq "#5126 and nothing is noted in the issue spool for it" "" "$(spool)"
check "#5126 the first run to read that reuse is off in a repository says so" "$REUSE_OFF_SAID" "$out"
check_eq "#5126 and marks it in the line's folder for that repository" "yes" "$([ -e "$REUSE_OFF_MARK" ] && echo yes || echo no)"
# The next run in that repository on this Mac: the match is said again, the notice is not.
ahead_observed "observed-match run=501 net=24 reuse=off calls=4" again
check "#5126 a later observed match there is still said" "its own run would have stood on it with reuse on; reuse is off in acme/widget, so every check ran." "$out"
check_not "#5126 and that reuse is off there is said once only" "$REUSE_OFF_SAID" "$out"
check_eq "#5126 still with no breaker" "no|0|observed-match" "$([ -e "$BREAKER" ] && echo yes || echo no)|$rc|$(line_of)"
# A run in full whose log names another run, or none, as the one it would have stood on keeps the
# breaker, and still says that reuse is off there.
ahead_observed "full-despite-match run=501 net=24 reuse=off calls=4"
check "#5126 a run in full despite the match with reuse off still trips the breaker" "#7's own run ran in full though its ahead test had passed the same tree, so the merge line is off for acme/widget on this Mac until 1970-01-13 " "$out"
check_eq "#5126 the breaker is written, naming why" "why full-despite-match on #7 (run 501)" "$(grep '^why ' "$BREAKER" 2>/dev/null)"
check "#5126 and the run says that reuse is off there" "$REUSE_OFF_SAID" "$out"
# A fault later in the run stops new ahead work, never the record of the merge it makes.
ahead_world
printf '%s\n' "passed run=501 url=$AURL calls=4" > "$ST/ls-tick"
printf '%s\n' "passed run=501 url=$AURL record=yes tree=6666666666666666666666666666666666666666 calls=3" > "$ST/ls-at-turn"
printf '%s\n' "no-such-answer calls=1" > "$ST/ls-after-update"
ahead_run
check "#4772 an after-update outside the contract is a fault" "The merge line's script faulted (after-update answered 'no-such-answer calls=1'" "$out"
check_eq "#4772 and the merge it makes is still recorded" "0|1" "$rc|$(args_of record-merge | grep -c .)"

# THE HOLDER'S HINT: a run holding the turn with the line on says the head it has brought up to
# date, so the run behind it can build at once. With the line off it says nothing.
fresh "$OLD" 0 "$PENDING"; switch_on
printf '%s\n' "cp \"\$MWR_TURN_DIR\"/acme/widget/1.updated \"\$ST/hint-seen\" 2>/dev/null; printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '0\n' > "$ST/review-answers"
out="$(run 7 --squash)"; rc=$?
check_eq "#4772 the holder says its up to date head" "0|$OLD" "$rc|$(cat "$ST/hint-seen" 2>/dev/null)"
check_eq "#4772 and the hint goes with its ticket" "no" "$(ls "$MWR_TURN_DIR"/acme/widget/*.updated >/dev/null 2>&1 && echo yes || echo no)"
fresh "$OLD" 0 "$PENDING"
printf '%s\n' "cp \"\$MWR_TURN_DIR\"/acme/widget/1.updated \"\$ST/hint-seen\" 2>/dev/null; printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '0\n' > "$ST/review-answers"
out="$(run 7 --squash)"; rc=$?
check_eq "#4772 control: with the line off the holder says nothing" "0|" "$rc|$(cat "$ST/hint-seen" 2>/dev/null)"

# THE SWITCH OFF while waiting behind a holder: the line's script is run once, for the switch, and
# never for the ahead test, so GitHub is asked nothing more than it was.
ahead_world; rm -f "$ST/switch"
printf '%s\n' "started branch=merge-line/0123456789abcdef run=pending prev=none calls=7" > "$ST/ls-tick"
ahead_run
check_eq "#4772 R8 with no switch the line's script is asked only whether it is on" "enabled" "$(cut -d ' ' -f 1 "$ST/line-args" 2>/dev/null | sort -u | paste -sd ' ' -)"
check_eq "#4772 R8 and the timing record says the line was off" "off|0" "$(line_of)|$rc"
# Switched on but the test ahead not built for this run (it was never next behind a holder).
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check_eq "#4772 a run never next behind a holder asks no ahead test" "|not-next" "$(args_of tick)$(args_of at-turn)$(args_of after-update)|$(line_of)"

# THE SWEEP is given the time, the folder of turns, and how long a branch it has no record of may
# still be in use: a run's time in line, its deadline and the longest a turn is held, with an hour
# more, so another Mac's branch is never deleted while a run could still be using it.
fresh "$OLD" 0 "$GREEN"; switch_on
out="$(MWR_LINE_SCRIPT="$AL" MWR_LINE_SECONDS=100 MWR_DEADLINE_SECONDS=200 MWR_TURN_HOLD_SECONDS=300 run 7 --squash)"; rc=$?
check_eq "#4772 the sweep is given the now, the folder of turns, the age past which a branch it has no record of is gone, and how long a consumed tree is kept" \
  "sweep --repo acme/widget --now 1000000 --turn-dir $MWR_TURN_DIR/acme/widget --orphan-age 4200 --retention 86400" "$(args_of sweep)"
printf '%s\n' "done deleted=2 canceled=1 kept=1 orphans=1 unread=0 calls=9" > "$ST/ls-sweep"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=2 canceled=1 kept=1 orphans=1 unread=0 calls=9" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4772 what the sweep deleted and canceled is said" "The merge line's sweep in acme/widget deleted 3 branches under merge-line/ and canceled 1 run left behind; 1 kept for a run that may still read it." "$out"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=0 canceled=0 kept=2 orphans=0 unread=0 calls=3" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check_not "#4772 a sweep that only kept what is in use says nothing" "sweep in acme/widget" "$out"
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "done deleted=0 canceled=0 kept=0 orphans=0 unread=0 uncanceled=2 calls=5" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4772 runs the sweep could not cancel are said, with their branches left for the next sweep" "The merge line's sweep in acme/widget could not cancel 2 runs under merge-line/, so they may still be running and their branches were left for the next sweep." "$out"
check "#4772 and noted in the issue spool" "could not cancel 2 runs under merge-line/" "$(spool)"
# A sweep stopped at the GitHub allowance floor (#4841) says so, never that it could not list the
# branches, and the merge goes on.
fresh "$OLD" 0 "$GREEN"; switch_on
printf '%s\n' "unreadable allowance-floor calls=1" > "$ST/ls-sweep"
out="$(MWR_LINE_SCRIPT="$AL" run 7 --squash)"; rc=$?
check "#4841 a sweep held by the allowance floor is said as that" "The merge line's sweep in acme/widget stopped at the GitHub allowance floor kept for merges, so what it would clean up is left for a later sweep." "$out"
check_not "#4841 never as a list it could not read" "could not list the branches" "$out"
check_eq "#4841 and the run still merges" "0|1" "$rc|$(count gh-calls "^pr merge 7 --repo acme/widget --squash")"

# THE MISSED RUN DETECTOR, after the sweep: this Mac's merges the line should have tested ahead and
# did not, three running, are said and noted once, with every merge's tally.
fresh "$OLD" 0 "$GREEN"; switch_on
mkdir -p "$MWR_LINE_DIR/acme/widget" "$MWR_TIMINGS_DIR/acme"
for p in 3 4 5 6; do
  printf '{"v":1,"repo":"acme/widget","pr":%s,"head":"%s","sha":null,"merged_at":null,"recorded":999000}\n' "$p" "$OLD" >> "$MWR_LINE_DIR/acme/widget/merged.jsonl"
done
printf '{"v":2,"pr":3,"head":"%s","line":"hit"}\n' "$OLD" > "$TIMINGS"
for p in 4 5 6; do printf '{"v":2,"pr":%s,"head":"%s","line":"unhandled"}\n' "$p" "$OLD" >> "$TIMINGS"; done
out="$(run 7 --squash)"; rc=$?
check "#4772 three misses running are said, with the tally" "The merge line did not test ahead the last 3 merges this Mac made in acme/widget that it should have (hit=1,unhandled=3)." "$out"
check "#4772 and noted in the issue spool" "did not test ahead the last 3 merges this Mac made in acme/widget" "$(spool)"
check_eq "#4772 and the run merges" "0" "$rc"
# A ledger it cannot read is said and noted as not known, never as no misses.
fresh "$OLD" 0 "$GREEN"; switch_on
mkdir -p "$MWR_LINE_DIR/acme/widget"; printf '{"v":1,"pr":3}\n' > "$MWR_LINE_DIR/acme/widget/merged.jsonl"; chmod 000 "$MWR_LINE_DIR/acme/widget/merged.jsonl"
out="$(run 7 --squash)"; rc=$?; chmod 644 "$MWR_LINE_DIR/acme/widget/merged.jsonl"
check "#4772 a merge ledger the detector cannot read is said as not known" "The merge line's missed run detector could not read this Mac's merge ledger for acme/widget, so whether the line missed merges it should have tested ahead is not known." "$out"
check "#4772 and noted in the issue spool" "missed run detector could not read this Mac's merge ledger" "$(spool)"
check_eq "#4772 and the run still merges" "0" "$rc"

echo
mwr_harness_result
