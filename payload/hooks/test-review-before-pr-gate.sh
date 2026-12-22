#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh (PreToolUse on `gh pr create`), sections 1 and 2: what is not
# an opening of a pull request, and the lessons review of the branch (still running, findings
# unread, read, nothing found, one that did not finish as a review, and a head with no review,
# whose start the gate hands to a process of its own), with the read only `outcome` verb of
# lib/pr-review.sh (claude-config#4358).
#
# Every answer the gate has is PRODUCED in the six suites: a lessons review still running, one
# with findings nobody has read, one read by a push, one with nothing found, one that did not
# finish as a review; a declared review agent still running, one whose report is queued and not
# yet shown, one shown, one stopped, one that ran in the foreground, one that never launched, one
# for another branch; and each record the gate cannot read, which refuses in its own words.
#
# A fake claude and a fake gh stand in for the real ones, the review state is the scratch folder's,
# the repository is a throwaway with a bare origin, and every transcript is one this suite writes
# in the shapes measured from real session records (the measurement is in the gate's header), so
# nothing here reaches the network, Dan's reviews or a real session's record.
#
# The gate's checks are spread over six suites, each a run of its sections in their order, so that
# none is a long pole held against run-all-tests.sh's cost ceiling (L315, claude-config#3575,
# #5630). Each section keeps its number, so "section N" in a comment names the section of that
# number in whichever suite holds it. The world they run the gate in (the fake claude and gh, the
# clock and sleep, the repository, the transcripts, the counters, fire and reset_state) is
# lib/review-before-pr-gate-harness.sh, the one place every one of them takes it from.
#
# A receive runs a suite when it names a file the receive changed, so each of the six names the
# gate and what it and that world read: hooks/review-before-pr-gate.sh,
# hooks/lib/ai-review-common.sh, hooks/lib/brace-pair.sh, hooks/lib/drafts_until_turn.py,
# hooks/lib/gate-budget.sh, hooks/lib/hook-notice.sh, hooks/lib/merge-target.sh,
# hooks/lib/merge-when-ready.sh, hooks/lib/pr-opening-check.sh, hooks/lib/pr-opening.sh,
# hooks/lib/pr-review.sh, hooks/lib/review-agents.py, hooks/lib/session_record.py,
# hooks/lib/shell-words.py, hooks/lib/hang-wait.sh, hooks/lib/fifo-gate.sh,
# hooks/lib/fake-claude-stream.py, hooks/lib/review-runners-done.sh, hooks/pr-review-push-gate.sh
# and .claude/drafts-until-turn.json. These names are what the suite picker reads, so they stay
# here as written.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || { echo "FAIL: lib/review-before-pr-gate-harness.sh could not be read, so this suite has no world to run the gate in"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

# ===========================================================================================
# 1. What is not an opening of a pull request passes, whatever state the records are in.
# ===========================================================================================
reset_state; new_tx
for c in 'echo hello' 'gh pr view 7' 'gh pr list' 'echo "gh pr create --fill"' 'git push origin feat/sync' \
         $'cat <<EOF > notes.md\ngh pr create --fill\nEOF'; do
  fire "$REPO" "$c" "$WORKDIR/no-such-transcript.jsonl"
  check_eq "not an opening passes, with no transcript to read: $c" "0" "$rc"
  check_eq "and says nothing: $c" "" "$out$err"
done
check_eq "and none of them starts a review" "0" "$(calls)"

# ===========================================================================================
# 2. The lessons review of the branch: still running, findings unread, read, nothing found.
# ===========================================================================================
reset_state; new_tx
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
fire "$REPO" "$CREATE"
check_eq "R1 an opening with no review of its head yet is refused" "2" "$rc"
check "R1 it says the opening is what was refused" "Refusing to open the pull request for feat/sync" "$err"
check "R1 it names the case" "STILL RUNNING: the lessons review" "$err"
check "R1 it names the head" "${HEAD_SHA:0:7}" "$err"
check "R1 it says what to do next, in the command's own words" "run this gh pr create again" "$err"
check_not "R1 and it is not called unread findings" "FINDINGS UNREAD" "$err"
hang_wait '[ "$(calls)" -ge 1 ]'   # the reviewer is started detached, so its first call is waited for
check_eq "R1 the review it found missing was started, once" "1" "$(calls)"
fire "$REPO" "$CREATE"
check_eq "R1 an opening while that review runs is refused again" "2" "$rc"
check "R1 as still running, with how long it has run" "is still running (" "$err"
check_eq "R1 and no second review was started" "1" "$(calls)"
# The word gh made by a pair of braces: both shells run env -u Xh gh pr create.
fire "$REPO" 'env -u {X,g}h pr create --title "Sync fix" --body-file body.md'
check_eq "#5178 an opening whose gh a pair of braces makes is refused as the plain one is" "2" "$rc"
check "#5178 and for the reason the plain one is" "is still running (" "$err"
fire "$REPO" 'ls src/{a,b}'
check_eq "#5178 control: a pair of braces that opens nothing passes" "0|" "$rc|$out$err"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_GATE="$GATE"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  GATE="$WORKDIR/bp-$bp_how/review-before-pr-gate.sh"
  fire "$REPO" 'env -u {X,g}h pr create --title "Sync fix" --body-file body.md'
  check_eq "#5178 an opening whose gh a pair of braces makes is refused, with lib/brace-pair.sh $bp_how" "2" "$rc"
  check "#5178 and for the reason the plain one is, with lib/brace-pair.sh $bp_how" "is still running (" "$err"
  fire "$REPO" 'ls src/{a,b}'
  check_eq "#5178 control: a pair of braces that opens nothing passes, with lib/brace-pair.sh $bp_how" "0|" "$rc|$out$err"
done
GATE="$KEPT_GATE"
out_running="$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
check_eq "the outcome verb reads a review in flight as running" "running" "${out_running%%$'\t'*}"
# A start it cannot read is a dash, never a count of seconds from now.
pend="$(final_of "$HEAD_SHA").pending"
cp "$pend" "$WORKDIR/pending.kept"
grep -v '^started=' "$WORKDIR/pending.kept" > "$pend"
check_eq "the outcome verb says a running review's unreadable start as a dash" "running	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1-3)"
cp "$WORKDIR/pending.kept" "$pend"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review never finished"

fire "$REPO" "$CREATE"
check_eq "R2 an opening whose review has findings nobody read is refused" "2" "$rc"
check "R2 it names the case" "FINDINGS UNREAD: the lessons review" "$err"
check "R2 it names the finding itself" "delete_event still swallows" "$err"
check "R2 it says where findings are read" "push the branch" "$err"
check_not "R2 and it is not called still running" "STILL RUNNING" "$err"
check_eq "the outcome verb reads a finished review's status" "finished	ok" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1,2)"
check_eq "and the outcome verb started nothing" "1" "$(calls)"
# Either end of a finished review it cannot read is a dash, never a duration counted from zero.
fin="$(final_of "$HEAD_SHA")"
cp "$fin" "$WORKDIR/final.kept"
grep -v '^started=' "$WORKDIR/final.kept" > "$fin"
check_eq "the outcome verb says a finished review's unreadable start as a dash" "finished	ok	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
grep -v '^finished=' "$WORKDIR/final.kept" > "$fin"
check_eq "and its unreadable end as a dash" "finished	ok	-	-" "$(bash "$LIB" outcome --dir "$REPO" --sha "$HEAD_SHA")"
cp "$WORKDIR/final.kept" "$fin"

# R6. Nothing put in front of the command, or in the hook's environment, passes a held opening:
# not the push gate's override, and not the findings' own read key, which a push reads and an
# opening does not.
held_key="$(key_in "$err")"
[ -n "$held_key" ] && ok || bad "R6 the refusal showed no read key to try in front of the opening"
fire "$REPO" "SKIP_PR_REVIEW=1 $CREATE"
check_eq "R6 the push gate's override in front of an opening does not pass it" "2" "$rc"
fire "$REPO" "PR_REVIEW_READ=$held_key $CREATE"
check_eq "R6 the findings' read key in front of an opening does not pass it" "2" "$rc"
SKIP_PR_REVIEW=1 PR_REVIEW_READ="$held_key" SKIP_REVIEW_BEFORE_PR=1 fire "$REPO" "$CREATE"
check_eq "R6 nor do they from the hook's own environment" "2" "$rc"
check "R6 and the opening is still named as held for unread findings" "FINDINGS UNREAD: the lessons review" "$err"

# Read at the push, with the key the push gate showed: the opening then goes through.
pushed="$(python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"git push -u origin feat/sync"}}))' "$REPO" | bash "$PUSH_GATE" 2>&1)"
pk="$(key_in "$pushed")"
[ -n "$pk" ] && ok || bad "the fixture's push was not shown a read key: ${pushed:0:300}"
python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"PR_REVIEW_READ=%s git push -u origin feat/sync" % sys.argv[2]}}))' "$REPO" "$pk" | bash "$PUSH_GATE" >/dev/null 2>&1 \
  && ok || bad "the fixture's push with the read key was refused"
fire "$REPO" "$CREATE"
check_eq "R2 an opening after a push read the findings goes through" "0" "$rc"
check_eq "R2 with nothing refused" "" "$err"

reset_state; new_tx; clean_review
fire "$REPO" "$CREATE"
check_eq "R1 an opening whose review finished with nothing found goes through" "0" "$rc"
check_eq "R1 in silence" "" "$out$err"

# From another folder of the same repository, naming the branch, as an orchestrating session does.
fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "an opening by --head from a folder on another branch reads that branch's review" "0" "$rc"
check_eq "and starts no review of the folder's own head" "1" "$(calls)"

# A review that did not finish as a review is neither still running nor unread: not held, and said.
reset_state; new_tx
PR_REVIEW_MAX_BYTES=10 bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the too large review was never recorded"
fire "$REPO" "$CREATE"
check_eq "a review that could not run does not hold the opening" "0" "$rc"
check "and the gate says the pull request was not held for it, and why" "did not finish as a review" "$out"

# #5410: a head with no review. The gate never does the start of one inside its own time limit:
# the check writes the pending marker and hands the start to a process of its own, and waits for it
# only as long as the gate allows. A head whose push skipped the review is refused by name at once.
# A stand in for git holds the start at the first data file it may leave out, for as long as a hold
# file is there: one of the per file diffs a branch of many data files makes one of per file, so a
# held start is a branch whose start outlasts the gate's own stop, with no clock involved.
REAL_GIT="$(command -v git)"; export REAL_GIT
HOLDBIN="$WORKDIR/holdbin"; mkdir -p "$HOLDBIN"
cat > "$HOLDBIN/git" <<'EOS'
#!/usr/bin/env bash
case " $* " in
  *" -U20 "*" :(literal)scripts/fixtures/"*)
    if [ -n "${PRR_TEST_HOLD:-}" ] && [ -e "$PRR_TEST_HOLD" ]; then
      printf 'held %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
      t0=$SECONDS
      while [ -e "$PRR_TEST_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
      printf 'ended %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
    fi ;;
esac
exec "$REAL_GIT" "$@"
EOS
chmod +x "$HOLDBIN/git"
export PRR_TEST_HOLD="$WORKDIR/git-hold" PRR_TEST_HOLD_LOG="$WORKDIR/git-hold.log"
DATA_WT="$WORKDIR/data-wt"
G worktree add -q -b feat/data "$DATA_WT" feat/sync
D(){ git -C "$DATA_WT" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
mkdir -p "$DATA_WT/scripts/fixtures"
for n in 01 02 03 04 05 06 07 08 09 10 11 12; do seq 1 300 | sed "s/^/md$n /" > "$DATA_WT/scripts/fixtures/f$n.json"; done
printf 'def more():\n    pass\n' >> "$DATA_WT/engine/sync.py"
D add scripts/fixtures engine/sync.py
D commit -q -m "data"
DATA_HEAD="$(D rev-parse HEAD)"
DATA_PENDING="$(final_of "$DATA_HEAD").pending"
export FAKE_CLAUDE_OUT='No issues found.'

reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 an opening whose head has no review, with a start that outlasts the gate, is refused" "2" "$rc"
check "#5410 as still running" "STILL RUNNING: the lessons review of" "$err"
check_not "#5410 never as a record the gate ran out of time to read" "RECORD NOT READ" "$err"
check "#5410 the start's pending marker is there for the next try to find" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start the gate handed off went on to a review, which finished"

reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
bash "$LIB" skipped --dir "$DATA_WT" --sha "$DATA_HEAD" >/dev/null 2>&1
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 an opening whose push skipped the review is refused" "2" "$rc"
check "#5410 by name" "REVIEW SKIPPED AT PUSH" "$err"
check "#5410 saying the review was started now in the background" "started now in the background" "$err"
check "#5410 and to open it again once that review finishes" "run this gh pr create again" "$err"
check_not "#5410 never as a record the gate ran out of time to read" "RECORD NOT READ" "$err"
check "#5410 its start's pending marker is there" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review the skipped head's opening started finished"
fire "$DATA_WT" "$CREATE"
check_eq "#5410 once that review finished with nothing found, the opening goes through" "0|" "$rc|$err"

# A start killed outright (a restart of the Mac) leaves its marker and no process. The next opening
# holds the pull request and starts the setup again, as it would a start that died and left
# nothing; it never opens on an abandoned record, which the gate does not hold.
dead_pid(){ local p; true & p=$!; wait "$p"; printf '%s' "$p"; }
dead_start(){ # <started> [pid] [its start time]: a marker of a start of DATA_HEAD, by default one whose process is gone
  mkdir -p "$AI_REVIEW_STATE_DIR"
  printf 'repo=data-wt\nbranch=feat/data\nsha=%s\nstarted=%s\ndeadline=%s\nkind=pr\nphase=starting\nstarter=%s\nstarter_start=%s\n' \
    "$DATA_HEAD" "$1" "$PR_REVIEW_DEADLINE_SECONDS" "${2:-$(dead_pid)}" "${3-Thu Jan  1 00:00:00 1970}" > "$DATA_PENDING"
}
DATA_FINAL="$(final_of "$DATA_HEAD")"
held_count(){ if [ -f "$PRR_TEST_HOLD_LOG" ]; then grep -c '^held ' "$PRR_TEST_HOLD_LOG"; else echo 0; fi; }
startc_of(){ LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" | sed -e 's/^ *//' -e 's/ *$//'; }   # the fixed form, read here on its own
alive(){ kill -0 "$1" 2>/dev/null && echo yes || echo no; }
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf 'pr-review.sh: line 1: boom: unbound variable\n' > "$DATA_FINAL.startlog"
printf 'It is still preparing.\n' > "$DATA_FINAL.startsaid.part"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start killed outright, past its deadline, never opens the pull request" "2" "$rc"
check "#5410 it is held as still running" "STILL RUNNING: " "$err"
check "#5410 saying the start before failed, not as a first start" "START FAILED" "$err"
check "#5410 and why: its process was gone" "its process was gone" "$err"
check "#5410 naming the file that keeps what it wrote" "$DATA_FINAL.startfail" "$err"
check "#5410 that file keeps the dead start's error output" "boom: unbound variable" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check "#5410 and what it last said" "It is still preparing." "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check_not "#5410 and is never recorded as abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
if [ "$rc" -eq 2 ]; then
  hang_wait '[ "$(calls)" -ge 1 ]'
  check_eq "#5410 the setup was started again, as far as a reviewer" "1" "$(calls)"
fi
wait_final "$DATA_HEAD" || bad "#5410 the start begun again finished its review"
check_eq "#5410 a start that ends as a start should takes the failed start's file down" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"

# A start begun under one time zone and checked from another is the same live start (#2828): its
# start time is recorded and read in one fixed form, so it is never taken for dead and begun twice.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
export TZ=UTC0
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
export TZ=Asia/Tokyo
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
unset TZ
check_eq "#5410 a start checked from another time zone holds the pull request" "2" "$rc"
check_not "#5410 and is never read as a start that failed" "START FAILED" "$err"
check "#5410 its marker still names the first start" "starter=$first"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start checked from another zone finished its review"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 one start ran, so one reviewer" "1" "$(calls)"
check "#5410 and the review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start still running past its deadline (a Mac that slept in the middle of it) is stopped before
# its marker is taken down, so the start begun again is the only one writing.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start past its deadline, still running, holds the pull request" "2" "$rc"
check "#5410 saying it ran past its deadline and was stopped" "deadline, so it was stopped and taken down" "$err"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 the start past its deadline was stopped" "no" "$(alive "$first")"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the stopped one finished its review"
check_eq "#5410 only the start begun again reached a reviewer" "1" "$(calls)"
check "#5410 and its review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# Orders forced with stand ins that only wait, then run the real program, each on the PATH of
# the one process whose order is forced. ORDER_ARMED names which one acts, once.
ORDERBIN="$WORKDIR/orderbin"; TOUCHBIN="$WORKDIR/touchbin"; mkdir -p "$ORDERBIN" "$TOUCHBIN"
export ORDER_ARMED="$WORKDIR/order-armed" ORDER_START="$WORKDIR/order-start" ORDER_TOUCH_HOLD="$WORKDIR/order-touch-hold" ORDER_TOUCH_LOG="$WORKDIR/order-touch.log"
export FAKE_CLAUDE_HOLD="$WORKDIR/claude-hold"
cat > "$TOUCHBIN/touch" <<'EOS'
#!/usr/bin/env bash
case "$*" in *.updated*)
  if [ -e "$ORDER_TOUCH_HOLD" ]; then
    printf 'held %s\n' "$$" >> "$ORDER_TOUCH_LOG"
    t0=$SECONDS
    while [ -e "$ORDER_TOUCH_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done
  fi ;;
esac
exec /usr/bin/touch "$@"
EOS
# The check's listing of the processes under a start it is about to stop: the start is let go first,
# and the listing waits until the start has written its next note or ended.
cat > "$ORDERBIN/ps" <<'EOS'
#!/usr/bin/env bash
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = ps ]; then
  case " $* " in *" -A "*)
    rm -f "$ORDER_ARMED"; : > "$ORDER_TOUCH_HOLD"; rm -f "$PRR_TEST_HOLD"
    p="$(cat "$ORDER_START")"; t0=$SECONDS
    while [ ! -s "$ORDER_TOUCH_LOG" ] && kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
# The check's read of a start's start time, after its look at the pid found it running: the start is
# let go first, and the read waits until the start has ended.
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = lstart ]; then
  p="$(cat "$ORDER_START")"
  case " $* " in *lstart*" -p $p "*)
    rm -f "$ORDER_ARMED" "$PRR_TEST_HOLD"; t0=$SECONDS
    while kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
exec /bin/ps "$@"
EOS
# The check's read of a start's start time, between its read of the pid and its look at the pid: the
# start is let go first, and the read waits until the start has ended.
cat > "$ORDERBIN/awk" <<'EOS'
#!/usr/bin/env bash
if [ -e "$ORDER_ARMED" ] && [ "$(cat "$ORDER_ARMED")" = awk ]; then
  case " $* " in *"k=starter_start="*)
    rm -f "$ORDER_ARMED" "$PRR_TEST_HOLD"
    p="$(cat "$ORDER_START")"; t0=$SECONDS
    while kill -0 "$p" 2>/dev/null && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done ;;
  esac
fi
exec /usr/bin/awk "$@"
EOS
chmod +x "$TOUCHBIN/touch" "$ORDERBIN/ps" "$ORDERBIN/awk"

# A stop decided while the start was about to hand over to its reviewer: the start is never stopped
# between writing the reviewer's marker and launching the reviewer, which would leave a marker no
# reviewer owns, to be recorded abandoned, a record this gate does not hold.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_TOUCH_LOG" "$ORDER_TOUCH_HOLD"; : > "$PRR_TEST_HOLD"
PATH="$TOUCHBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'ps' > "$ORDER_ARMED"
PATH="$ORDERBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
rm -f "$ORDER_TOUCH_HOLD"
check_eq "#5410 a stop decided as the start hands over holds the pull request" "2" "$rc"
check_eq "#5410 the order was forced: the check listed the start's processes" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
hang_wait '[ "$(calls)" -ge 1 ]'
wait_final "$DATA_HEAD" || bad "#5410 the review after a stop at the hand over finished"
check_eq "#5410 a reviewer ran, once" "1" "$(calls)"
check "#5410 and the head's review finished as a review, never abandoned" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start that hands over to its reviewer and ends between the nudge's read of its marker and its
# look at the pid reads as gone. Looked at again with the hand over held, the marker is the
# reviewer's: it is left, and no second start or reviewer begins. (A check decides from one read of
# the marker and looks at the pid with no program run in between, so this order is forced here on
# the nudge, which reads the start time with a program.)
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'awk' > "$ORDER_ARMED"
printf '{"session_id":"n5410race","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | PATH="$ORDERBIN:$PATH" bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the order was forced: the nudge read the start time" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
check_eq "#5410 a marker handed over as the nudge judged its start is left standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 as the reviewer's, never the start's" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the start that handed over is never said to have failed" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening is held while that reviewer runs" "2" "$rc"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review handed over as it was judged finished"
runners_done || bad "#5410 a runner was still going after the review handed over as it was judged"
check_eq "#5410 one reviewer, never a second start's" "1" "$(calls)"

# A start that hands over to its reviewer and ends while a check judges it past its deadline (between
# the check's look at its pid and its read of its start time) is looked at again with the hand over
# held: the marker is the reviewer's, so it is left, never taken down as the start's.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
printf 'lstart' > "$ORDER_ARMED"
PATH="$ORDERBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the order was forced: the check read the start's start time" "no" "$([ -e "$ORDER_ARMED" ] && echo yes || echo no)"
check_eq "#5410 a check judging a start past its deadline as it hands over holds the pull request" "2" "$rc"
check_eq "#5410 the marker handed over as the check judged its start is left standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 as the reviewer's, never taken down as the start's" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the start that handed over is never said to have failed, by the check" "no" "$([ -e "$DATA_FINAL.startfail" ] && echo yes || echo no)"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review handed over as a check judged it finished"
runners_done || bad "#5410 a runner was still going after the review handed over as a check judged it"
check_eq "#5410 one reviewer, never a second start's, after the check's look" "1" "$(calls)"

# A start past its deadline whose process cannot be proved to be that start (its start time was not
# recorded) is taken down but never signaled, and the words say it was not stopped.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
/bin/sleep 300 & other=$!
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))" "$other" ""
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start that cannot be proved holds the pull request" "2" "$rc"
check "#5410 saying it was not signaled" "so it was not signaled" "$err"
check_not "#5410 and never that it was stopped" "so it was stopped" "$err"
check_eq "#5410 the process it names is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the unprovable one finished its review"

# The hand over held by another process (a second check in its takedown, the nudge, or the start
# handing over) when a check meets a start past its deadline: the check answers still starting and
# leaves it for the next try, never records it abandoned, a record this gate does not hold.
hand_over_by(){ # <pid> <taken>: a hand over file of DATA_HEAD's marker naming that process
  printf 'pid=%s\nstart=%s\ntaken=%s\n' "$1" "$(startc_of "$1")" "$2" > "$DATA_PENDING.handover"
}
reset_state; new_tx
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(date +%s)"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a dead start past its deadline, its hand over held by a live process, holds the pull request" "2" "$rc"
check_not "#5410 and is never recorded abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
check "#5410 its marker is left for the next try" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
# Once that holder is gone, its file is taken back and the start begun again.
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 with the holder gone, the next try holds and starts it again" "2" "$rc"
check "#5410 saying the start before failed" "START FAILED" "$err"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a dead holder's hand over finished its review"
check_eq "#5410 one reviewer" "1" "$(calls)"
check "#5410 and a review, never abandoned" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
check_eq "#5410 the dead holder's file is gone" "no" "$([ -e "$DATA_PENDING.handover" ] && echo yes || echo no)"

# A hand over held past its bound by a process that is alive (its start time unread, its pid reused)
# is taken back: no holder keeps a head waiting.
reset_state; new_tx
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(( $(date +%s) - 1000 ))"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a hand over held past its bound holds the pull request" "2" "$rc"
check "#5410 and is taken back, the start begun again" "START FAILED" "$err"
check_eq "#5410 its holder is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a hand over past its bound finished its review"
check "#5410 and its review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A live start past its deadline that is handing over to its reviewer when a check comes: held as
# still starting for that moment, then its reviewer's review, never abandoned while it runs.
DATEBIN="$WORKDIR/datebin"; mkdir -p "$DATEBIN"
export ORDER_DATE_HOLD="$WORKDIR/order-date-hold" ORDER_DATE_LOG="$WORKDIR/order-date.log"
cat > "$DATEBIN/date" <<'EOS'
#!/usr/bin/env bash
# Holds the start's first clock read made while it holds the hand over.
if [ -e "$ORDER_DATE_HOLD" ] && [ "$*" = "+%s" ]; then
  for h in "$AI_REVIEW_STATE_DIR"/*.pending.handover; do
    if [ -f "$h" ] && [ "$(sed -n 's/^pid=//p' "$h")" = "$(cat "$ORDER_START" 2>/dev/null)" ]; then
      printf 'held\n' >> "$ORDER_DATE_LOG"
      t0=$SECONDS
      while [ -e "$ORDER_DATE_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.05; done
    fi
  done
fi
exec /bin/date "$@"
EOS
chmod +x "$DATEBIN/date"
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_DATE_LOG"; : > "$PRR_TEST_HOLD"; : > "$ORDER_DATE_HOLD"
PATH="$DATEBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
sed -n 's/^starter=//p' "$DATA_PENDING" > "$ORDER_START"
rm -f "$PRR_TEST_HOLD"
hang_wait '[ -s "$ORDER_DATE_LOG" ]'
sed "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start handing over past its deadline holds the pull request" "2" "$rc"
check_eq "#5410 the order was forced: the start held the hand over" "1" "$(grep -c held "$ORDER_DATE_LOG" 2>/dev/null)"
check_not "#5410 and is never recorded abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
rm -f "$ORDER_DATE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start that was handing over finished its review"
check_eq "#5410 its one reviewer ran" "1" "$(calls)"
check "#5410 and the head's review finished as a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A start held up inside its hand over past the bound, which cannot be proved and so is not signaled,
# has its hand over taken back by a check, which starts it again. Let go, its rename of the
# reviewer's marker is refused: it launches no second reviewer, leaves the new start's marker as it
# is, and leaves the review's input that the new start's reviewer reads.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG" "$ORDER_DATE_LOG"; : > "$PRR_TEST_HOLD"; : > "$ORDER_DATE_HOLD"; : > "$FAKE_CLAUDE_HOLD"
PATH="$DATEBIN:$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
hang_wait '[ "$(held_count)" -ge 1 ] && grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING")"; printf '%s' "$first" > "$ORDER_START"
rm -f "$PRR_TEST_HOLD"
hang_wait '[ -s "$ORDER_DATE_LOG" ]'
sed -e "s/^started=.*/started=$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))/" -e 's/^starter_start=.*/starter_start=/' "$DATA_PENDING" > "$DATA_PENDING.t" && mv -f "$DATA_PENDING.t" "$DATA_PENDING"
/bin/sleep 1.2
AR_HANDOVER_HOLD_SECONDS=0 PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a hand over taken back from a start held up inside it holds the pull request" "2" "$rc"
check "#5410 and the start is begun again" "START FAILED" "$err"
hang_wait '[ "$(calls)" -ge 1 ] && [ -e "$DATA_PENDING" ] && ! grep -q "^phase=starting" "$DATA_PENDING" 2>/dev/null'
second_marker="$(cat "$DATA_PENDING" 2>/dev/null)"
rm -f "$ORDER_DATE_HOLD"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 the order was forced: the first start was let go and ended" "no" "$(alive "$first")"
check_eq "#5410 the start whose hand over was taken back launches no second reviewer" "1" "$(calls)"
check_eq "#5410 and leaves the new start's reviewer's marker as it was" "$second_marker" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 and the review's input that reviewer reads" "yes" "$([ -e "${DATA_FINAL%.txt}.diff" ] && echo yes || echo no)"
rm -f "$FAKE_CLAUDE_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the review begun again after a hand over was taken back finished"
runners_done || bad "#5410 a runner was still going after the hand over was taken back"
check_eq "#5410 one reviewer in all" "1" "$(calls)"
check "#5410 and the head's review finished as a review, after the take back" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# The guard's perl failing at the start's write of the reviewer's marker never ends in a record the
# pull request gate lets through: a gate must never loosen on its own, so a failure of the guard
# holds the pull request. The stand in answers only
# the guard's own perl and runs the real one for every other.
PERLBIN="$WORKDIR/perlbin"; mkdir -p "$PERLBIN"
export ORDER_PERL_FAIL="$WORKDIR/order-perl-fail"
cat > "$PERLBIN/perl" <<'EOS'
#!/usr/bin/env bash
case "$*" in *handover.guard*)
  if [ -e "$ORDER_PERL_FAIL" ]; then
    case "$(cat "$ORDER_PERL_FAIL")" in
      all) exit 127 ;;
      put) [ "${3:-}" = put ] && exit 2 ;;
    esac
  fi ;;
esac
exec /usr/bin/perl "$@"
EOS
chmod +x "$PERLBIN/perl"
# The lock not taken within the guard's own wait (ar__handover_guarded): the start leaves its head
# starting, and the next check begins it again.
reset_state; new_tx; printf 'put' > "$ORDER_PERL_FAIL"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start whose guard is not taken holds the pull request" "2" "$rc"
hang_wait 'grep -q "^starter=" "$DATA_PENDING" 2>/dev/null'
first="$(sed -n 's/^starter=//p' "$DATA_PENDING" 2>/dev/null)"
hang_wait '[ "$(alive "$first")" = no ]'
check_eq "#5410 and writes no record" "no" "$([ -e "$DATA_FINAL" ] && echo yes || echo no)"
check "#5410 leaving its head starting" "phase=starting" "$(cat "$DATA_PENDING" 2>/dev/null)"
check_eq "#5410 with no reviewer" "0" "$(calls)"
rm -f "$ORDER_PERL_FAIL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening still holds it" "2" "$rc"
check "#5410 and begins it again" "START FAILED" "$err"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after a guard not taken finished its review"
check_eq "#5410 one reviewer, after the guard not taken" "1" "$(calls)"
check "#5410 and a review, after the guard not taken" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
# No perl: a start failure the gate holds, naming perl, and the same on every try until perl is found.
reset_state; new_tx; printf 'all' > "$ORDER_PERL_FAIL"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start with no perl holds the pull request" "2" "$rc"
hang_wait '[ -s "$DATA_FINAL.startfail" ] && [ ! -e "$DATA_PENDING" ] && [ ! -e "$DATA_PENDING.handover" ]'
check "#5410 and fails naming perl" "perl, which guards that hand over, was not found" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
check_eq "#5410 writing no record" "no" "$([ -e "$DATA_FINAL" ] && echo yes || echo no)"
check_eq "#5410 and leaving no hand over file" "no" "$([ -e "$DATA_PENDING.handover" ] && echo yes || echo no)"
PATH="$PERLBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 the next opening with no perl still holds it" "2" "$rc"
check "#5410 saying START FAILED with perl as the reason" "START FAILED: the lessons review of" "$err"
check "#5410 naming perl" "perl, which guards that hand over" "$err"
hang_wait '[ ! -e "$DATA_PENDING" ]'
check_eq "#5410 with no reviewer, with no perl" "0" "$(calls)"
rm -f "$ORDER_PERL_FAIL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
wait_final "$DATA_HEAD" || bad "#5410 the start begun once perl was there again finished its review"
check "#5410 once perl is found, a review" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"

# A dead start's marker left beside the head's record (the start wrote the record, then could not
# take its marker down) is removed, by a check and by the nudge, never left for ever.
reset_state; new_tx
dead_start "$(( $(date +%s) - 5 ))"
printf 'repo=data-wt\nbranch=feat/data\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nbase=\nfindings=\n\nNo issues found.\n' "$DATA_HEAD" > "$DATA_FINAL"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a check removes a dead start's marker left beside a record" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 and the record stands" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf '{"session_id":"n5410beside","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 so does the nudge" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 leaving the record" "status=ok" "$(cat "$DATA_FINAL" 2>/dev/null)"
# The nudge leaves a dead start's marker whose hand over is held by a live process.
rm -f "$DATA_FINAL"
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
/bin/sleep 300 & other=$!
hand_over_by "$other" "$(date +%s)"
printf '{"session_id":"n5410busy","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the nudge leaves a marker whose hand over another process holds" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_not "#5410 never recording it abandoned" "status=abandoned" "$(cat "$DATA_FINAL" 2>/dev/null)"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$DATA_PENDING" "$DATA_PENDING.handover"
unset FAKE_CLAUDE_HOLD

# A marker naming a pid that now belongs to another process (the pid was reused) is a dead start:
# taken down and begun again, and that other process is never signaled.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
/bin/sleep 300 & other=$!
dead_start "$(date +%s)" "$other"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a marker naming a reused pid holds the pull request" "2" "$rc"
check_not "#5410 and is taken down and begun again" "starter=$other"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
check_eq "#5410 the process that has the pid now is never signaled" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start begun after the reused pid finished its review"

# Two checks at once begin one start between them: the marker is claimed whole, by one of them.
reset_state; new_tx; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
for w in a b; do
  ( PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=6000 bash "$LIB" check --gate push --within 0 --dir "$DATA_WT" --sha "$DATA_HEAD" </dev/null >/dev/null 2>&1
    echo "$?" > "$WORKDIR/two-$w" ) &
done
wait
check_eq "#5410 two checks at once both hold" "3 3" "$(cat "$WORKDIR/two-a" 2>/dev/null) $(cat "$WORKDIR/two-b" 2>/dev/null)"
hang_wait '[ "$(held_count)" -ge 1 ]'
check_eq "#5410 and the marker names one start" "1" "$(grep -c '^starter=' "$DATA_PENDING" 2>/dev/null)"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_HEAD" || bad "#5410 the start two checks began finished its review"
check_eq "#5410 one start, so one reviewer" "1" "$(calls)"
reset_state; new_tx
dead_start "$(date +%s)"
dead="$(sed -n 's/^starter=//p' "$DATA_PENDING")"
PR_REVIEW_MAX_BYTES=6000 fire "$DATA_WT" "$CREATE"
check_eq "#5410 a start killed outright inside its deadline holds the pull request" "2" "$rc"
check_not "#5410 and its marker is taken down and the setup started again" "starter=$dead"$'\n' "$(cat "$DATA_PENDING" 2>/dev/null)"$'\n'
wait_final "$DATA_HEAD" || bad "#5410 the start begun again inside the deadline finished its review"
# The nudge, which sweeps markers past their deadline on every prompt, takes such a marker down too.
reset_state
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))"
printf '{"session_id":"n5410","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_not "#5410 the nudge never records a dead start as abandoned" "status=abandoned" "$(cat "$(final_of "$DATA_HEAD")" 2>/dev/null)"
check_eq "#5410 it takes the dead start's marker down" "no" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check "#5410 keeping why, for the next check to say" "its process was gone" "$(cat "$DATA_FINAL.startfail" 2>/dev/null)"
# A start still running, however old, is the next check's to stop: the nudge leaves it be.
reset_state
/bin/sleep 300 & other=$!
dead_start "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))" "$other" "$(startc_of "$other")"
printf '{"session_id":"n5410","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 the nudge leaves a live start's marker standing" "yes" "$([ -e "$DATA_PENDING" ] && echo yes || echo no)"
check_eq "#5410 and never signals it" "yes" "$(alive "$other")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
rm -f "$DATA_PENDING"
# The files a start and a skipped push leave are swept with the rest, at the nudge's sweep age.
reset_state; mkdir -p "$AI_REVIEW_STATE_DIR"
for s in startsaid startsaid.part startlog startfail startfail.tmp skipped skipped.tmp pending.claim.1 pending.handover pending.handover.1 pending.handover.break pending.handover.guard pending.w.1; do : > "$DATA_FINAL.$s"; touch -t 202001010000 "$DATA_FINAL.$s"; done
# A record of another repository, so the nudge takes its full path, where the sweep is.
printf 'repo=other\nsha=0\nstatus=ok\n\nNo issues found.\n' > "$AI_REVIEW_STATE_DIR/1-pr-0.txt"; touch "$AI_REVIEW_STATE_DIR/.updated"
printf '{"session_id":"n5410sweep","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$DATA_WT" | bash "$DIR/ai-review-nudge.sh" >/dev/null 2>&1
check_eq "#5410 a start's and a skip mark's files past 14 days are swept" "" "$(ls "$AI_REVIEW_STATE_DIR" | grep -E '\.txt\.(startsaid|startsaid\.part|startlog|startfail|startfail\.tmp|skipped|skipped\.tmp|pending\.claim\..*|pending\.handover.*|pending\.w\..*)$')"
unset FAKE_CLAUDE_OUT
G worktree remove --force "$DATA_WT" 2>/dev/null

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
