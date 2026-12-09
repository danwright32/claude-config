#!/usr/bin/env bash
# Tests for lib/merge-when-ready.sh's timings line, section 35 (claude-config#4769): one JSONL line
# per run, saying where that run's time went, written to MWR_TIMINGS_DIR when the run ends. Phase 0
# of the merge line measures the gap between merges from these lines, so a line has to add up to the
# run it describes, and writing it must never stop or slow a merge.
#
# A suite of its own rather than a section in another helper suite, since those are among the
# slowest in the repository: its few runs pay the harness's build once.
#
# The world it runs in is lib/merge-when-ready-harness.sh, the one every helper suite takes it from.
# Nothing reaches the network or a real pull request.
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

# =================================================================================================
# 35. One timings line per run (claude-config#4769).
# =================================================================================================
TL="$MWR_TIMINGS_DIR/acme/widget.jsonl"
lines(){ if [ -f "$TL" ]; then grep -c . "$TL"; else echo 0; fi; }
tj(){ tail -1 "$TL" 2>/dev/null | jq -r "$1" 2>/dev/null; }
# The parts of a run tile it: every second of the run is in exactly one part.
parts_sum(){ tj '[.parts[]] | add'; }

# The harness keeps the folder in its own work folder, never this Mac's state.
check "#4769 the harness points the timings folder into its work folder" "$WORKDIR" "$MWR_TIMINGS_DIR"

# A plain merge: one line, naming the run and saying it merged.
fresh "$OLD" 0 "$GREEN"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 a plain merge merges" "0" "$rc"
check_eq "#4769 and writes one timings line" "1" "$(lines)"
check_eq "#4769 naming the repository" "acme/widget" "$(tj .repo)"
check_eq "#4769 and the pull request" "7" "$(tj .pr)"
check_eq "#4769 with the run's exit" "0" "$(tj .exit)"
check_eq "#4769 saying it merged" "true" "$(tj .merged)"
check_eq "#4769 at the head it merged" "$OLD" "$(tj .head)"
check_eq "#4769 the line is version 1" "1" "$(tj .v)"
check_eq "#4769 its parts add up to the run" "$(tj .seconds)" "$(parts_sum)"
plain_sleeps="$(count sleeps .)"; plain_el="$(el)"

# Updated twice, with main settling between: each update and each settle wait is in the line, at
# the time the fake GitHub saw it, and the parts still add up.
fresh "$OLD" 2 "$GREEN"
printf '%s' "$GREEN" > "$ST/rollup-after-update"
printf '%s\n%s\n' "$NEW" "$NEWER" > "$ST/next-heads"
printf '%s\n%s\n%s\n' \
  "printf 3 > \"\$ST/behind\"; printf m1 > \"\$ST/main-tip\"" \
  "printf 4 > \"\$ST/behind\"; printf m2 > \"\$ST/main-tip\"" \
  "printf 5 > \"\$ST/behind\"; printf m3 > \"\$ST/main-tip\"" > "$ST/on-sleep"
out="$(MWR_SETTLE_SECONDS=90 run 7 --squash)"; rc=$?
check_eq "#4769 a run that settled merges" "0" "$rc"
upd_at="$(awk '{ printf "%s%s", s, $1 - 1000000; s = " " }' "$ST/update-times")"
check_eq "#4769 each update is in the line, at the time it was made" "$upd_at" "$(tj '[.updates[].at] | join(" ")')"
check_eq "#4769 with how far behind the head was" "2 5" "$(tj '[.updates[].behind] | join(" ")')"
check_eq "#4769 one settle wait, the stretch main was moving" "1" "$(tj '.settles | length')"
check_eq "#4769 the settle part is the settle waits" "$(tj '[.settles[].seconds] | add')" "$(tj .parts.settle)"
[ "$(tj .parts.settle)" -ge 90 ] 2>/dev/null && ok || bad "#4769 the settle wait lasted at least the settle window ($(tj .parts.settle))"
check_eq "#4769 and the parts add up to the run" "$(tj .seconds)" "$(parts_sum)"
check_eq "#4769 the run's seconds are the clock's" "$(el)" "$(tj .seconds)"

# In line behind another run: the wait for the turn is its own part, and the taking is in the line.
fresh "$OLD" 0 "$GREEN"
"$BIN/take-turn" acme/widget 9
printf '%s\n%s\n' ":" "rm -f \"\$MWR_TURN_DIR/acme/widget/1\" \"\$MWR_TURN_DIR/acme/widget/1.head\"" > "$ST/on-sleep"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 a run that waited in line merges" "0" "$rc"
[ "$(tj .parts.turn)" -gt 0 ] 2>/dev/null && ok || bad "#4769 its wait in line is the turn part ($(tj .parts.turn))"
check_eq "#4769 the turn was taken once" "1" "$(tj '.turns | length')"
check_eq "#4769 when its wait in line ended" "$(tj .parts.turn)" "$(tj '.turns[0].taken')"
check_eq "#4769 and nothing was lost" "0" "$(tj '.lost | length')"
check_eq "#4769 the parts add up to the run" "$(tj .seconds)" "$(parts_sum)"

# A run that stops still writes its line, saying it did not merge.
fresh "$OLD" 2 "$GREEN"
"$BIN/take-turn" acme/widget 9
out="$(MWR_MAX_POLLS=3 run 7 --squash)"; rc=$?
check_eq "#4769 a run out of looks exits 3" "3" "$rc"
check_eq "#4769 and writes its line" "1" "$(lines)"
check_eq "#4769 with that exit" "3" "$(tj .exit)"
check_eq "#4769 saying it did not merge" "false" "$(tj .merged)"
check_eq "#4769 its parts add up to the run" "$(tj .seconds)" "$(parts_sum)"

# A run whose job waited for a runner: the run's queue and span come from the jobs the helper read
# anyway (section 31's answers, recorded from GitHub on 2026-11-10), and the poll is the time from the run's last job ending to
# the look that found the head ready. The clock starts 50 seconds after that last job ended.
PW_FIX="$DIR/merge-when-ready-fixtures/pool-wait-2026-11-10"
PW_RUN=42877567710
pw_rollup(){
  jq -nc --arg id "$1" --arg s "$2" --arg c "$3" \
    '[{__typename:"CheckRun",name:"deal",workflowName:"tests",status:$s,conclusion:$c,startedAt:null,detailsUrl:("https://github.com/acme/widget/actions/runs/" + $id + "/job/130044844243")}]'
}
fresh "$OLD" 0 "$(pw_rollup "$PW_RUN" QUEUED "")"
cp "$PW_FIX/jobs-$PW_RUN.json" "$ST/jobsjson-$PW_RUN"
printf '%s\n' "printf '%s' '$(pw_rollup "$PW_RUN" COMPLETED SUCCESS)' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '1794337200' > "$ST/clock"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 a run that waited for a runner merges" "0" "$rc"
check_eq "#4769 the run it waited on is in the line" "$PW_RUN" "$(tj '.runs[0].run')"
check_eq "#4769 its longest wait for a runner, deal's 6m 34s" "394" "$(tj '.runs[0].queue')"
check_eq "#4769 from its first job created to its last job done, 18:40:26 to 18:59:10" "1124" "$(tj '.runs[0].span')"
check_eq "#4769 ending when its last job did" "1794337150" "$(tj '.runs[0].done')"
ready="$(tj .ready)"
check_eq "#4769 the poll is the ready look less the last job's end" "$(( ${ready:-0} - 1794337150 ))" "$(tj .poll)"
check_eq "#4769 the parts add up to the run" "$(tj .seconds)" "$(parts_sum)"
pw_poll="$(tj .poll)"

# The poll ends at the first look that found the head ready. A merge GitHub answers Something went
# wrong goes round again after a 2 minute wait (a setting, not measured) and finds the same head ready again; that second look
# is gate and retry time, never the poll.
fresh "$OLD" 0 "$(pw_rollup "$PW_RUN" QUEUED "")"
cp "$PW_FIX/jobs-$PW_RUN.json" "$ST/jobsjson-$PW_RUN"
printf '%s\n' "printf '%s' '$(pw_rollup "$PW_RUN" COMPLETED SUCCESS)' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '1794337200' > "$ST/clock"
printf '%s\n' "$WRONG" > "$ST/merge-fails"
out="$(run 7 --squash)"; rc=$?
check_eq "#4769 a run whose first merge call GitHub fails merges on the next" "0" "$rc"
check_eq "#4769 after going round once" "2" "$(count gh-calls 'pr merge')"
check_eq "#4769 its poll is the first ready look's, as without the retry" "${pw_poll:-unset}" "$(tj .poll)"
check_eq "#4769 the parts still add up to the run" "$(tj .seconds)" "$(parts_sum)"

# A timings write that fails never stops or slows a merge: it is said, and the merge stands.
: > "$WORKDIR/not-a-folder"
fresh "$OLD" 0 "$GREEN"
out="$(MWR_TIMINGS_DIR="$WORKDIR/not-a-folder/timings" run 7 --squash)"; rc=$?
check_eq "#4769 with the timings folder unwritable the merge still exits 0" "0" "$rc"
check_eq "#4769 and it merged once" "1" "$(count gh-calls 'pr merge')"
check "#4769 the failed write is said" "Could not write its timings line" "$out"
check "#4769 naming where" "$WORKDIR/not-a-folder/timings" "$out"
check_eq "#4769 it slept no more than a plain merge" "$plain_sleeps" "$(count sleeps .)"
check_eq "#4769 and took no longer on the clock" "$plain_el" "$(el)"
check_eq "#4769 nothing was written in the harness's own folder" "0" "$(lines)"

# A line that cannot be made is said the same way, and the exit is still the run's.
fresh "$OLD" 0 "$GREEN"
out="$(MWR_TIMINGS_JQ=/nonexistent/jq run 7 --squash)"; rc=$?
check_eq "#4769 with the line unmakeable the merge still exits 0" "0" "$rc"
check "#4769 and that is said" "Could not write its timings line" "$out"

# With no folder to name at all (no MWR_TIMINGS_DIR and no HOME) it says so, and the rest of the exit
# trap still runs: the log ends with the run's exit. (The helper stops for want of HOME elsewhere; this
# case is about the trap, so it asks only that the run's own end is still recorded.)
fresh "$OLD" 0 "$GREEN"
out="$(cd "$REPO" && env -u MWR_TIMINGS_DIR -u HOME bash "$HELPER" 7 --squash --log="$WORKDIR/nohome.log" 2>&1)"
check "#4769 with no HOME the missing folder is said" "neither MWR_TIMINGS_DIR nor HOME is set" "$out"
check "#4769 and the log still ends with the run's exit" "merge-when-ready: exit " "$(tail -1 "$WORKDIR/nohome.log" 2>/dev/null)"

echo
mwr_harness_result
