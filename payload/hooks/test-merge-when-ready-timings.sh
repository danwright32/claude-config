#!/usr/bin/env bash
# Tests for the timing record lib/merge-when-ready.sh appends at its end (claude-config#4769): one
# JSON line per run in $MWR_TIMINGS_DIR/<owner>/<repo>.jsonl, holding when it joined the line, took
# the turn, updated from its base, waited for the base to settle, saw the checks green, had the
# lessons review done and sent the merge, and how the run ended. tools/merge-gap-report.sh reads it
# to split each gap between merges into its parts.
#
# The writer is best effort and can never change the exit (L95): a record it cannot write is said on
# stderr and the run ends exactly as it would have. The cases are a merge, a stop, and a writer that
# fails, each run in lib/merge-when-ready-harness.sh's world on its injected clock, so every time in
# a record is known in advance.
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

REC="$MWR_TIMINGS_DIR/acme/widget.jsonl"
field(){ jq -c "$1" "$REC" 2>/dev/null | tail -1; }

# =================================================================================================
# 1. A merge after two updates, with a settle wait between them: every part of the run is in the
#    record, at the times the injected clock gave. The fixture is section 11's first (#1271): main
#    moves three times while the first updated head is checked, so the second update waits 90s. Every
#    time here is the injected clock's, set by the fixture, not measured.
# =================================================================================================
fresh "$OLD" 2 "$GREEN"
printf '%s' "$GREEN" > "$ST/rollup-after-update"
printf '%s\n%s\n' "$NEW" "$NEWER" > "$ST/next-heads"
printf '%s\n%s\n%s\n' \
  "printf 3 > \"\$ST/behind\"; printf m1 > \"\$ST/main-tip\"" \
  "printf 4 > \"\$ST/behind\"; printf m2 > \"\$ST/main-tip\"" \
  "printf 5 > \"\$ST/behind\"; printf m3 > \"\$ST/main-tip\"" > "$ST/on-sleep"
out="$(MWR_SETTLE_SECONDS=90 run 7 --squash)"; rc=$?
check_eq "#4769 the merge fixture merges" "0" "$rc"
check_eq "#4769 one record is appended for the run" "1" "$(grep -c . "$REC" 2>/dev/null || echo 0)"
check_eq "#4769 the record is one JSON object" '"object"' "$(field 'type')"
check_eq "#5486 it names its version, repository and pull request" '[3,"acme/widget",7]' "$(field '[.v, .repo, .pr]')"
check_eq "#4772 and what the merge line did for it, off in a repository never switched on" '"off"' "$(field '.line')"
check_eq "#5486 and every decline and cancel it met, none here" '[]' "$(field '.line_why')"
check_eq "#4769 the run merged, exit 0" '["merged",0]' "$(field '[.outcome, .exit]')"
check_eq "#4769 it started at the injected clock's first reading" "1000000" "$(field '.started')"
check_eq "#4769 it took the turn once, at its start" "[1000000]" "$(field '.turn_taken')"
check_eq "#4769 and joined the line then" "[1000000]" "$(field '.turn_joined')"
check_eq "#4769 each update from main is recorded at the time GitHub was asked" "$(jq -sc . "$ST/update-times")" "$(field '.updates')"
# Main first moves during the first 30s sleep, so the look at 1000030 is the first to find it moving and
# behind; it last moves at 1000090, and 90s of quiet later, at 1000180, the update is made. Injected
# clock times, not measured.
check_eq "#4769 the settle wait is one span, from the look that found main moving to the update it waited for" "[[1000030,1000180,\"update\"]]" "$(field '[.settle_waits[] | [.from, .to, .until]]')"
check_eq "#4769 the checks were seen green for the merged head" "[\"$NEWER\"]" "$(field '[.checks_green[] | .head]')"
check_eq "#4769 the lessons review was done for the merged head" "[\"$NEWER\"]" "$(field '[.review_done[] | .head]')"
check_eq "#4769 the merge was sent once, at the time GitHub was asked" "$(jq -sc . "$ST/merge-times")" "$(field '.merge_sent')"
check_eq "#4769 the merged head is the one named" "\"$NEWER\"" "$(field '.head')"
check_eq "#4769 the run ended after it sent the merge" "true" "$(field '.ended >= .merge_sent[-1]')"
check_eq "#4769 the checks green and review done times sit between the last update and the merge" "true" \
  "$(field '(.checks_green[-1].at >= .updates[-1]) and (.review_done[-1].at >= .checks_green[-1].at) and (.merge_sent[-1] >= .review_done[-1].at)')"
check_not "#4769 a written record is not said to have failed" "timing record" "$out"

# A settle wait the run did not end with an update: the branch was brought up to date by hand while
# it waited, so the next look finds the head current, and the wait ends there, not at the run's end.
# Main moves during the first 30s sleep; the look at 1000030 finds it moving and the head behind; a
# push during the next sleep makes the head current, which the look at 1000060 finds. The lessons
# review is still running then, so the run goes on to 1000090 and a wait left open would run to there.
# Injected clock times, not measured.
fresh "$OLD" 0 "$PENDING"
printf '3\n3\n0\n' > "$ST/review-answers"
printf '%s\n%s\n' \
  "printf 1 > \"\$ST/behind\"; printf m1 > \"\$ST/main-tip\"" \
  "printf '%s' '$NEW' > \"\$ST/head\"; printf 0 > \"\$ST/behind\"; printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
out="$(MWR_SETTLE_SECONDS=600 run 7 --squash)"; rc=$?
check_eq "#4769 the hand updated fixture merges" "0" "$rc"
check_eq "#4769 and was never updated by the run" "0" "$(count gh-calls 'pr update-branch')"
check_eq "#4769 its settle wait ends at the look that found the head current" "[[1000030,1000060,\"current\"]]" "$(field '[.settle_waits[] | [.from, .to, .until]]')"

# An update GitHub refused for its rate limit updated nothing, so only the update made once the
# limit lifted is recorded, at the time it was sent.
fresh "$OLD" 2 "$GREEN"
printf '%s' "$GREEN" > "$ST/rollup-after-update"
printf '%s\n' "$NEW" > "$ST/next-heads"
: > "$ST/update-limited"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 the rate limited fixture merges" "0" "$rc"
check_eq "#4769 GitHub was asked to update twice" "2" "$(count gh-calls 'pr update-branch')"
check_eq "#4769 only the update that happened is recorded, at the time it was sent" "$(jq -sc . "$ST/update-times")" "$(field '.updates')"
# An update GitHub refused outright is not one either.
fresh "$OLD" 2 "$GREEN"
: > "$ST/update-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 a refused update stops the run" "1" "$rc"
check_eq "#4769 and records no update" "[]" "$(field '.updates')"

# A second run in the same repository appends a second line, never replacing the first.
fresh "$OLD" 0 "$GREEN"
mkdir -p "$MWR_TIMINGS_DIR/acme"; printf '{"v":1,"pr":6}\n' > "$REC"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 an up to date pull request merges" "0" "$rc"
check_eq "#4769 its record is appended after the one already there" '[6,7]' "$(jq -sc '[.[].pr]' "$REC" 2>/dev/null)"
check_eq "#4769 a run that never updated records no update and no settle wait" '[[],[]]' "$(field '[.updates, .settle_waits]')"

# =================================================================================================
# 2. A stop: the record says it stopped, with its exit, and that no merge was sent.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"
printf 'PR #7 is not green: tests=FAILURE.' > "$ST/red-gate-deny"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 the stop fixture stops" "1" "$rc"
check_eq "#4769 its record says stopped, exit 1" '["stopped",1]' "$(field '[.outcome, .exit]')"
check_eq "#4769 and no merge was sent" "[]" "$(field '.merge_sent')"
check_eq "#4769 the checks it saw green before the gate refused are still recorded" "[\"$OLD\"]" "$(field '[.checks_green[] | .head]')"

# Out of time is its own outcome, never a stop.
fresh "$OLD" 0 "$PENDING"
out="$(MWR_DEADLINE_SECONDS=60 run 7 --squash)"; rc=$?
check_eq "#4769 the out of time fixture runs out of time" "3" "$rc"
check_eq "#4769 its record says out of time, exit 3, with no checks seen green" '["out-of-time",3,[]]' "$(field '[.outcome, .exit, .checks_green]')"

# A pull request merged before this run started was not merged by it.
fresh "$OLD" 0 "$GREEN"
: > "$ST/merged"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 an already merged pull request exits 0" "0" "$rc"
check_eq "#4769 and its record says already merged, not merged" '"already-merged"' "$(field '.outcome')"

# =================================================================================================
# 3. The writer fails, as it does on a full disk: the exit is the one the run would have had, the
#    failure is said, and nothing else changes (L95).
# =================================================================================================
for c in merged stopped; do
  fresh "$OLD" 0 "$GREEN"
  [ "$c" = stopped ] && printf 'PR #7 is not green: tests=FAILURE.' > "$ST/red-gate-deny"
  # A file where the record's folder should be: every write under it fails, as on a full disk.
  : > "$WORKDIR/not-a-folder"
  out="$(MWR_TIMINGS_DIR="$WORKDIR/not-a-folder/timings" run 7 --squash)"; rc=$?
  want=0; [ "$c" = stopped ] && want=1
  check_eq "#4769 $c, with the writer failing: the exit is unchanged" "$want" "$rc"
  check "#4769 $c, with the writer failing: the failure is said, naming the record" "could not append this run's timing record to $WORKDIR/not-a-folder/timings/acme/widget.jsonl" "$out"
  check_eq "#4769 $c, with the writer failing: the merge count is as without it" "$([ "$c" = merged ] && echo 1 || echo 0)" "$(count gh-calls 'pr merge')"
  rm -f "$WORKDIR/not-a-folder"
done

# The record's folder exists but refuses the write.
fresh "$OLD" 0 "$GREEN"
mkdir -p "$MWR_TIMINGS_DIR/acme"; chmod 555 "$MWR_TIMINGS_DIR/acme"
out="$(run 7 --squash)"; rc=$?
chmod 755 "$MWR_TIMINGS_DIR/acme"
check_eq "#4769 a folder that refuses the write leaves the merge's exit 0" "0" "$rc"
check "#4769 and says so" "could not append this run's timing record" "$out"

# With no setting, the record is kept under the home's state folder.
fresh "$OLD" 0 "$GREEN"
TH="$WORKDIR/home"; mkdir -p "$TH"
out="$(HOME="$TH" MWR_TIMINGS_DIR='' run 7 --squash)"; rc=$?
check_eq "#4769 with no MWR_TIMINGS_DIR the merge still exits 0" "0" "$rc"
check_eq "#4769 and the record is in ~/.claude/state/merge-timings/<owner>/<repo>.jsonl" "7" "$(jq -r '.pr' "$TH/.claude/state/merge-timings/acme/widget.jsonl" 2>/dev/null)"

echo
mwr_harness_result
