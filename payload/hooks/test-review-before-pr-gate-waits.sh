#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/review-before-pr-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/review-before-pr-gate-harness.sh is missing, so there are no fixtures to run the gate in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# ===========================================================================================
# 4a. Which record is the session's is told from the payload's transcript path and session id,
# never from the call being judged: Claude Code can write a call to the record after that call's
# hooks have ended, so a gate that needs the call there refuses every opening (claude-config#4585).
# ===========================================================================================
reset_state; clean_review; new_tx
# The wait for the call is a program that counts its runs and writes nothing, so the record gets
# the call only after every wait, as it does when Claude Code writes it once the hooks have ended.
late_fire(){ : > "$WORKDIR/waits-counted"; NO_CALL_LINE=1 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$@"; tx bash "$TX" "$CALL" "$2"; }
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call reaches the record only after the waits passes, with no review of the branch" "0" "$rc"
check "T1 saying the record did not hold the call yet" "had not written this call" "$out"
check "T1 and what that leaves unread" "A review agent started in the same message" "$out"
check_eq "T1 after the reader's own bounded waits for it" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "T1 and no line goes in the ledger of refusals" "0" "$(ledger_lines)"
# Only the session knows whether its message started a review agent, so what the record being
# behind leaves unread is handed to the session and is not a notice shown to Dan.
check "T1 handed to the session" '"additionalContext"' "$out"
check_not "T1 and not shown to Dan as a notice" '"systemMessage"' "$out"
check_eq "T1 with nothing on stderr" "" "$err"
# With something else said on the same pass, Dan is shown that alone and the session is handed both.
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx stopped "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T1 an opening behind its record, after a review agent was stopped, passes" "0" "$rc"
shown="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("systemMessage", ""))' 2>/dev/null)"
handed="$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("hookSpecificOutput", {}).get("additionalContext", ""))' 2>/dev/null)"
check "T1 Dan is shown the stopped agent" "was stopped before it reported" "$shown"
check_not "T1 and not the record being behind" "had not written this call" "$shown"
check "T1 the session is handed the stopped agent" "was stopped before it reported" "$handed"
check "T1 and the record being behind" "had not written this call" "$handed"
reset_state; clean_review; new_tx
# A call already in the record is passed in silence, with no wait.
: > "$WORKDIR/waits-counted"
REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
check_eq "T1 an opening whose call the record holds passes" "0" "$rc"
check_eq "T1 in silence" "" "$out$err"
check_eq "T1 with no wait" "" "$(cat "$WORKDIR/waits-counted")"

# The gate's refusals stand where the record does not hold the call: a review still running, and
# one whose report nobody has read.
running_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening while a review agent runs is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
unread_review
late_fire "$REPO" "$CREATE"
check_eq "T2 an opening with an unread report is refused, whether or not the record holds the call" "2" "$rc"
check "T2 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "T2 never as a record not read" "RECORD NOT READ" "$err"
check_not "T2 nor as a record that has stopped, its newest line being a moment old" "reads as stopped" "$err"
check "T2 with the turn's end as what shows the report" "is shown when this turn ends. Read it when it is shown" "$err"

# A record Claude Code has stopped writing calls to is told from one that is only behind by the
# age of its newest line of the conversation, against the shared reader's margin. Only the words
# change: what is held is still refused, and what is not still passes (claude-config#4653).
MARGIN="$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record; print(session_record.STALLED_AFTER)' "$DIR/lib" 2>/dev/null)"
case "$MARGIN" in ''|*[!0-9]*) bad "T6 lib/session_record.py names no margin past which a record has stopped"; MARGIN=1800 ;; esac
LAST_CALL="$(epoch_of 2026-12-03T19:20:00Z)"   # the moment tx bash stamps a call
LONG_AFTER=$((LAST_CALL + 7500))
[ "$MARGIN" -lt 7500 ] || bad "T6 the margin is past the two hours and five minutes these rows stand a record still for"
# Its last call is old and everything after it is what Claude Code writes that is no line of the
# conversation, two of those lines stamped hours later.
stopped_tx(){ new_tx; tx bash "$TX" toolu_old "ls"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"; }
said_to(){ printf '%s' "$out" | python3 -c 'import json, sys; d = json.load(sys.stdin); print(d.get("systemMessage", "") if sys.argv[1] == "dan" else d.get("hookSpecificOutput", {}).get("additionalContext", ""))' "$1" 2>/dev/null; }
stopped_tx; refused_before="$(ledger_lines)"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped passes as it did, with no review of the branch" "0" "$rc"
handed="$(said_to session)"; shown="$(said_to dan)"
check "T6 the session is told the record has stopped" "This session's record reads as stopped" "$handed"
check "T6 for how long" "for 2 hours 5 minutes" "$handed"
check "T6 since which line" "the newest is from 2:20 PM ET" "$handed"
check "T6 that this call is not in it" "this gh pr create is not in it either" "$handed"
check "T6 what was not read" "one started since is not in it" "$handed"
check "T6 claiming no more of a record that is behind than was measured" "A record that is only behind is behind by minutes at most." "$handed"
check "T6 and a new session as the remedy, where a later call says the same" "If a later call says the same, nothing this session does is being written to its record, and the remedy is a new session" "$handed"
check_not "T6 never as a call not written yet" "had not written this call" "$handed"
check "T6 Dan is shown it too, having a session to start" "This session's record reads as stopped" "$shown"
check "T6 with the remedy" "the remedy is a new session" "$shown"
check_eq "T6 and no line goes in the ledger of refusals" "$refused_before" "$(ledger_lines)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN + 1)) late_fire "$REPO" "$CREATE"
check "T6 a newest line a second past the margin is a record that has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW=$((LAST_CALL + MARGIN - 1)) late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record a second inside the margin passes" "0" "$rc"
check "T6 as a call not written yet" "had not written this call" "$(said_to session)"
check_not "T6 never as a record that has stopped" "reads as stopped" "$out$err"
check_eq "T6 with nothing shown to Dan" "" "$(said_to dan)"
# With no clock handed in the Mac's own is asked, and these records are stamped days before it.
stopped_tx
REVIEW_BEFORE_PR_NOW="" late_fire "$REPO" "$CREATE"
check "T6 with no clock handed in, the Mac's own says a record days old has stopped" "This session's record reads as stopped" "$(said_to session)"
stopped_tx
REVIEW_BEFORE_PR_NOW="soon" late_fire "$REPO" "$CREATE"
check "T6 and so it does where what is handed in is no number" "This session's record reads as stopped" "$(said_to session)"
# A number that is no moment (endless, or not a number at all) is no clock either: the opening
# passes as it would have, by the Mac's own.
for no_moment in inf -inf Infinity 1e400 nan; do
  stopped_tx
  REVIEW_BEFORE_PR_NOW="$no_moment" late_fire "$REPO" "$CREATE"
  check_eq "T6 a clock handed in as $no_moment still passes the opening" "0" "$rc"
  check "T6 and the Mac's own clock is asked in its place: $no_moment" "This session's record reads as stopped" "$(said_to session)"
  check_not "T6 never refused as a record not read: $no_moment" "RECORD NOT READ" "$err"
done
# A record that holds the call is up to date, however old its lines are.
stopped_tx
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" fire "$REPO" "$CREATE"
check_eq "T6 an opening whose call an old record holds passes" "0" "$rc"
check_eq "T6 in silence" "" "$out$err"
# A subagent's call is looked for in the agent's own record, so the age of the session's says
# nothing of it: the session's record stands still for as long as the agent works.
stopped_tx
PAYLOAD_AGENT=zz9 REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check "T6 a subagent's opening is told its call was not written yet" "had not written this call" "$out"
check_not "T6 never that the session's record has stopped" "reads as stopped" "$out$err"
# What is held stays refused under its own case, and the refusal says that nothing this session
# does will be read, where it named a wait or a stop that would have been.
running_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 an opening from a record that has stopped is refused while it holds a review agent as running" "2" "$rc"
check "T6 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 for how long" "for 2 hours 24 minutes" "$err"
check "T6 with the agent's report still to be read and acted on" "its report still reaches this session as a task notification, whatever the record holds, so read one that arrives and fix what it finds with new commits" "$err"
check "T6 then the opening once more" "Then run this gh pr create once more." "$err"
check "T6 and, where that is refused the same way, a new session, which is Dan's to open the pull request from" "If this refusal comes back saying the record still reads as stopped, nothing this session does is being read from it: report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never told to give the agent up" "do not wait" "$err"
check_not "T6 nor that the answer will be the same" "will be the same each time" "$err"
check_not "T6 nor a stop whose answer the record may never hold" "stop it with TaskStop naming" "$err"
check "T6 the agent's own line saying nothing this session calls ends the wait while the record reads so" "Nothing this session can call ends this wait while its record reads as stopped: its report and a TaskStop's answer are read from that record" "$err"
check_not "T6 never as a record not read" "RECORD NOT READ" "$err"
check_eq "T6 and the ledger holds it under its own case" "STILL RUNNING" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
unread_review; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and is refused while it holds a report as unread" "2" "$rc"
check "T6 as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "T6 saying the record has stopped" "This session's record reads as stopped" "$err"
check "T6 with the report still to be read and acted on" "read one that arrives and fix what it finds with new commits" "$err"
check "T6 and a new session where the opening is refused the same way again" "report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the turn's end as what shows a report this record may never hold" "is shown when this turn ends. Read it when it is shown" "$err"
check_not "T6 in the agent's own line either" "so end the turn" "$err"
check_eq "T6 under its own case in the ledger" "FINDINGS UNREAD" "$(tail -1 "$LEDGER" 2>/dev/null | cut -f2)"
# A refusal made of one agent's words alone (a launch in a shape the gate does not know, a brief
# naming no one branch) is still a record not read, and says the same of a record that reads as
# stopped, with nothing of the gate's after it to say it.
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
late_fire "$REPO" "$CREATE"
check_eq "T6 a launch in a shape the gate does not know refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "so whether it is still running cannot be told. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the launch of the review agent" "$err"
check "T6 saying the record reads as stopped" "Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 and for how long" "Claude Code has written no line of the conversation to it for 2 hours " "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"
vague_brief "REVIEWS BRANCH: <branch>"
late_fire "$REPO" "$CREATE"
check_eq "T6 a brief naming no one branch refuses, from a record that is only behind" "2" "$rc"
check "T6 naming the wait for its report" "it has not reported. Wait for its report, then run this gh pr create again." "$err"
check_not "T6 and no record that reads as stopped" "reads as stopped" "$err"
vague_brief "REVIEWS BRANCH: <branch>"; tx tail "$TX" - "2026-12-03T23:00:00.000Z"
REVIEW_BEFORE_PR_NOW="$LONG_AFTER" late_fire "$REPO" "$CREATE"
check_eq "T6 and refuses the same from a record that reads as stopped" "2" "$rc"
check "T6 as a record not read" "RECORD NOT READ: the brief of the agent" "$err"
check "T6 saying the record reads as stopped" "it has not reported. Nothing this session can call ends this wait while its record reads as stopped" "$err"
check "T6 with the report still to be read and the opening run once more" "read one that arrives and fix what it finds with new commits, then run this gh pr create once more" "$err"
check "T6 and Dan's new session where it is refused again" "If this refusal comes back, report that to Dan, who can open the pull request from a new session" "$err"
check_not "T6 never the plain wait for its report" "Wait for its report, then run this gh pr create again" "$err"

# A pull request in a second repository, opened from a session whose own project is another
# checkout: the session's record sits under its own project's folder, and is read the same.
ORIGIN2="$WORKDIR/origin2.git"
git init -q --bare "$ORIGIN2"
REPO2="$WORKDIR/gadget"
git init -q "$REPO2"
G2(){ git -C "$REPO2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G2 symbolic-ref HEAD refs/heads/main
printf 'x = 1\n' > "$REPO2/gadget.py"
G2 add gadget.py
G2 commit -q -m seed
G2 remote add origin https://github.com/acme/gadget.git
G2 config url."$ORIGIN2".insteadOf https://github.com/acme/gadget.git
G2 push -q -u origin main 2>/dev/null
git -C "$ORIGIN2" symbolic-ref HEAD refs/heads/main
G2 remote set-head origin main 2>/dev/null || true
G2 checkout -q -b feat/gadget
printf 'x = 2\n' > "$REPO2/gadget.py"
G2 commit -q -am "one"
HEAD2="$(G2 rev-parse HEAD)"
KEY2="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$REPO2'")"
FINAL2="$AI_REVIEW_STATE_DIR/$KEY2-pr-$HEAD2.txt"
FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" start --gate push --dir "$REPO2" --sha "$HEAD2" --branch feat/gadget >/dev/null 2>&1
hang_wait '[ -e "$FINAL2" ] || [ ! -e "$FINAL2.pending" ]'
[ -e "$FINAL2" ] || bad "T3 the second repository's clean review never finished"
case "$TX" in *"/projects/-Users-robin-knightley-Apps-widget/"*) ok ;; *) bad "T3 the record is not under the folder of the session's own project" ;; esac
new_tx
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository passes with no review of its branch" "0" "$rc"
new_tx
late_fire "$REPO" "cd $REPO2 && $CREATE"
check_eq "T3 and so does one that goes to the second repository from the session's own checkout" "0" "$rc"
new_tx; review_of toolu_R1 feat/gadget; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 an opening in a second repository is refused while a review of its branch runs" "2" "$rc"
check "T3 as still running" "STILL RUNNING: the review agent" "$err"
check "T3 naming the second repository's branch" "Refusing to open the pull request for feat/gadget" "$err"
new_tx; review_of toolu_R1 feat/sync; tx launched "$TX" toolu_R1
late_fire "$REPO2" "$CREATE"
check_eq "T3 and is not held for a review of another repository's branch" "0" "$rc"

# A record that cannot be told to be the session's is refused, whatever it holds.
OTHER_SID="7b3e9a10-2c4d-4e5f-8a6b-9c0d1e2f3a4b"
new_tx
PAYLOAD_SESSION="$OTHER_SID" fire "$REPO" "$CREATE"
check_eq "T4 a payload whose session id is not the one its record is named for is refused, though the record holds the call" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
check "T4 naming the session the payload gives" "$OTHER_SID" "$err"
check_not "T4 never as a review still running" "STILL RUNNING" "$err"
new_tx
PAYLOAD_SESSION=- fire "$REPO" "$CREATE"
check_eq "T4 a payload carrying no session id is refused" "2" "$rc"
check "T4 saying so" "RECORD NOT READ: the hook payload carries no session_id" "$err"
# A file under the session's name, none of whose lines carries its id, is another session's record.
: > "$TX"; TX_SID="$OTHER_SID" tx bash "$TX" toolu_theirs "ls"
NO_CALL_LINE=1 fire "$REPO" "$CREATE"
check_eq "T4 a record none of whose lines carries the session's id is refused" "2" "$rc"
check "T4 saying no line carries it" "holds no line of the session $SID" "$err"
# A record named for another session that holds this session's lines is still not the one named.
WRONG="${TX%/*}/$OTHER_SID.jsonl"
cp "$TX" "$WRONG"; new_tx
fire "$REPO" "$CREATE" "$WRONG"
check_eq "T4 a transcript path named for another session is refused" "2" "$rc"
check "T4 as a record not read" "RECORD NOT READ: the hook payload names the transcript" "$err"
rm -f "$WRONG"

# A subagent's opening is judged from the session's record too, whether or not the agent's own
# record holds the call yet.
new_tx
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 a subagent's opening whose call its own record does not hold yet passes, with no review of the branch" "0" "$rc"
check "T5 saying the record did not hold the call yet" "had not written this call" "$out"
running_review
PAYLOAD_AGENT=zz9 late_fire "$REPO" "$CREATE"
check_eq "T5 and is refused while a review agent runs" "2" "$rc"
check "T5 as still running" "STILL RUNNING: the review agent" "$err"

# ===========================================================================================
# 4b. F4. A gh pr create that opens nothing leaves before the reviews are asked.
# ===========================================================================================
reset_state; new_tx
: > "$WORKDIR/hold"
export FAKE_CLAUDE_HOLD="$WORKDIR/hold"
# One review, held on the file, answers every opening down to N6, so it must stay running for as
# long as those rows take. Its deadline is twice the hang ceiling: the fake claude lets go at the
# ceiling first, so the review ends when the file goes and never on the clock (#4625).
suite_deadline="$PR_REVIEW_DEADLINE_SECONDS"
export PR_REVIEW_DEADLINE_SECONDS=$((HANG_S * 2))
for c in 'gh pr create --help' 'gh pr create -h' 'gh pr create --dry-run --fill' 'gh pr new --title T --body B --dry-run' \
         'gh pr create --title=T --help' 'gh pr create --draft --dry-run' 'gh pr create --help && echo done'; do
  fire "$REPO" "$c"
  check_eq "F4 a gh pr create that opens nothing passes: $c" "0" "$rc"
  check_eq "F4 in silence: $c" "" "$out$err"
done
check_eq "F4 and none of them starts a review" "0" "$(calls)"
check_eq "F4 nor writes a line to the ledger" "0" "$(ledger_lines)"
# The same words standing where gh reads them as another flag's value, or switched off, open one.
for c in 'gh pr create --title --help --body B' 'gh pr create --body --dry-run --title T' 'gh pr create --fill --dry-run=false' \
         'gh pr create --dry-run --dry-run=false --fill' 'gh pr create -t -h -b B' 'gh pr create --fill -- --help' \
         'gh pr create --help && gh pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "F4 an opening is still judged: $c" "2" "$rc"
  check "F4 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N3. A word the shell expands before gh sees it can be a flag that takes the next word, or the
# switch written off again, so a call holding one is never read as only printing.
# shellcheck disable=SC2016  # the commands are text here, expanded by nothing
for c in 'X=--title; gh pr create --fill $X --dry-run' 'gh pr create --fill "$EXTRA" --help' \
         'gh pr create --fill `echo --title` --dry-run' 'gh pr create --dry-run --fill ${OFF:-}' 'gh pr create $(cat flags) -h'; do
  fire "$REPO" "$c"
  check_eq "N3 a call with a word the shell expands is judged as an opening: $c" "2" "$rc"
  check "N3 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
# N6. On the file system a Mac ships with, GH in any letter case runs gh, so it is read as gh.
for c in 'GH pr create --fill' 'Gh pr new --title T --body B' 'true; gH pr create --fill'; do
  fire "$REPO" "$c"
  check_eq "N6 gh written in another letter case is judged as the opening it is: $c" "2" "$rc"
  check "N6 as held for its review: $c" "STILL RUNNING: the lessons review" "$err"
done
fire "$REPO" 'GH pr create --help'
check_eq "N6 and one that only prints still passes" "0" "$rc"
rm -f "$WORKDIR/hold"; unset FAKE_CLAUDE_HOLD
wait_final "$HEAD_SHA" || bad "the review the F4 cases started never finished"
export PR_REVIEW_DEADLINE_SECONDS="$suite_deadline"

# ===========================================================================================
# 4d. B. The gate's own time (claude-config#4715). It ends its own run before the limit its
# registration gives it and says what it was reading, where Claude Code's limit says nothing of
# why. A step that does not come back is stood in for by the wait for the call, held until this
# suite lets it go, and the stop is asked for the moment that wait is holding
# (REVIEW_BEFORE_PR_STOP_WHEN), so no case here rests on how fast this Mac is (L290).
# ===========================================================================================
reset_state; clean_review; new_tx
cat > "$FAKEBIN/held-wait" <<EOS
#!/usr/bin/env bash
# Holds once, while the suite's file is there, up to twice the hang ceiling, so one that outlived
# the gate's stop is still there when the suite stops looking; says so if it gave up. Its process
# id is in the file that says it is holding, whole from the moment the file is there.
[ -e "$WORKDIR/wait-holding" ] && exit 0
echo \$\$ > "$WORKDIR/wait-holding.new"; mv "$WORKDIR/wait-holding.new" "$WORKDIR/wait-holding"
t0=\$SECONDS
while [ -e "$WORKDIR/wait-hold" ] && [ \$((SECONDS - t0)) -lt "\$((\${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
[ -e "$WORKDIR/wait-hold" ] && : > "$WORKDIR/wait-gave-up"
exit 0
EOS
chmod +x "$FAKEBIN/held-wait"
: > "$WORKDIR/wait-hold"; rm -f "$WORKDIR/wait-holding" "$WORKDIR/wait-gave-up"
led_before="$(ledger_lines)"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/wait-holding" REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/held-wait" fire "$REPO" "$CREATE"
gave_up=no; [ -e "$WORKDIR/wait-gave-up" ] && gave_up=yes
# Looked for while its file still holds it: the step the stopped run was waiting on is ended with
# the run, never left behind, one more for each attempt.
held_step="$(cat "$WORKDIR/wait-holding" 2>/dev/null)"
if [ -n "$held_step" ] && hang_wait '! kill -0 "$held_step" 2>/dev/null'; then ok
else bad "B1 the step the stopped run was waiting on is ended with it (pid '${held_step:-none}' is still running)"; fi
rm -f "$WORKDIR/wait-hold"
check_eq "B1 a gate whose step does not come back answers by itself, and refuses" "2" "$rc"
check_eq "B1 while the step was still held, not once it had given up at the hang ceiling" "no" "$gave_up"
check "B1 as a record it could not read, in its own words" "RECORD NOT READ: review-before-pr-gate.sh stopped itself" "$err"
check "B1 naming what it was reading" "while it was reading the review agents this session declared for feat/sync" "$err"
[[ "$err" =~ stopped\ itself\ [0-9]+s\ after\ it\ started ]] && ok || bad "B1 and how long it had waited: ${err:0:600}"
check "B1 and the limit it stays inside" "the 60s Claude Code gives it" "$err"
check "B1 with the next step" "What to do next: run this gh pr create again as it is" "$err"
check_not "B1 never as a pull request held for a review" "its review is not done" "$err"
check_eq "B1 with nothing on standard output" "" "$out"
check_eq "B1 and one line more in the ledger of refusals" "$((led_before + 1))" "$(ledger_lines)"
l_when=""; l_case=""; l_repo=""; l_branch=""; l_head=""; l_more=""
[ -f "$LEDGER" ] && { IFS=$'\t' read -r l_when l_case l_repo l_branch l_head l_more <<< "$(tail -n 1 "$LEDGER")" || true; }
check_eq "B1 under the case of a record not read" "RECORD NOT READ" "$l_case"
check_eq "B1 with the repository the run had resolved" "acme/widget" "$l_repo"
check_eq "B1 and the branch" "feat/sync" "$l_branch"
check_eq "B1 and the head" "$HEAD_SHA" "$l_head"

# The reader's wait for the call gets only what is left of the time the gate gives its waits. With
# none left it is not waited for at all, and an opening the record does not hold is refused, saying
# what was not read and how long was waited. The time is ended by a setting read only under the
# hooks' test marker, so the case does not wait a real budget out.
reset_state; clean_review; new_tx
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
check_eq "B2 with its time for waits gone, an opening whose call the record does not hold is refused" "2" "$rc"
check "B2 naming what it could not read" "RECORD NOT READ: Claude Code had not written this call to the session's record" "$err"
check "B2 and how long it waited for it" "after 0.0s of the 1.5s" "$err"
check "B2 with the next step" "Run this gh pr create again as it is" "$err"
check_eq "B2 after no wait" "" "$(cat "$WORKDIR/waits-counted")"
: > "$WORKDIR/waits-counted"
HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
check_eq "B2 an opening whose call the record holds passes all the same: only a wait is cut" "0" "$rc"
check_eq "B2 in silence" "" "$out$err"
# Outside the hooks' tests the setting is not read, so nothing in a session's environment ends the
# gate's time early.
: > "$WORKDIR/waits-counted"
NO_CALL_LINE=1 HOOK_TESTS_RUNNING="" REVIEW_BEFORE_PR_BUDGET_SECONDS=0 REVIEW_BEFORE_PR_RECORD_SLEEP="$FAKEBIN/count-waits" fire "$REPO" "$CREATE"
tx bash "$TX" "$CALL" "$CREATE"
check_eq "B2 without the test marker the setting is not read, and the call is waited for in full" "wwww" "$(cat "$WORKDIR/waits-counted")"
check_eq "B2 and the opening passes as one behind its record" "0" "$rc"

# The numbers: what the gate gives its waits, its stop and the limit it says, held against the
# limit its registration gives it, so none can drift past the one Claude Code enforces.
gate_number(){ sed -n "s/^$1=\([0-9][0-9]*\)\$/\1/p" "$GATE"; }
B_LIMIT="$(gate_number GB_LIMIT)"; B_STOP="$(gate_number GB_STOP)"; B_BUDGET="$(gate_number GB_BUDGET)"
B_REG=""
# shellcheck source=/dev/null
. "$DIR/lib/settings-file.sh" 2>/dev/null && B_REG="$(hook_settings_file "$DIR/..")"
if command -v jq >/dev/null 2>&1 && [ -n "$B_REG" ]; then
  b_declared="$(jq -r '[.hooks[][].hooks[]? | select((.command // "") | endswith("/review-before-pr-gate.sh")) | (.timeout // "none") | tostring] | unique | join(" ")' "$B_REG" 2>/dev/null)"
  check_eq "B3 the limit the gate says is the one its registration gives it" "$b_declared" "$B_LIMIT"
else
  echo "SUITE-PART-UNMEASURED the gate's limit against its registration: jq is not on PATH, or no settings.hooks.json or settings.json is in $DIR/.. to read"
fi
case "$B_LIMIT:$B_STOP:$B_BUDGET" in
  *[!0-9:]*|:*|*::*|*:) bad "B3 the gate states its limit, its stop and the time it gives its waits as whole seconds (got '$B_LIMIT', '$B_STOP', '$B_BUDGET')" ;;
  *) [ "$B_BUDGET" -lt "$B_STOP" ] && [ "$B_STOP" -lt "$B_LIMIT" ] && ok \
       || bad "B3 the time for waits ($B_BUDGET) ends before the stop ($B_STOP), and the stop before the registered limit ($B_LIMIT)" ;;
esac

# The library that keeps the time, gone: an opening is refused naming it, never run unbounded.
NO_BUDGET="$WORKDIR/hooks-no-budget"; mkdir -p "$NO_BUDGET"
cp "$GATE" "$NO_BUDGET/"; cp -RL "$DIR/lib" "$NO_BUDGET/lib"; rm -f "$NO_BUDGET/lib/gate-budget.sh"
reset_state; new_tx
GATE_WHOLE="$GATE"; GATE="$NO_BUDGET/review-before-pr-gate.sh"
fire "$REPO" "$CREATE"
GATE="$GATE_WHOLE"
check_eq "B4 the gate with lib/gate-budget.sh gone refuses an opening" "2" "$rc"
check "B4 naming the library" "RECORD NOT READ: lib/gate-budget.sh is missing" "$err"
check_eq "B4 and starts no review it could not judge in time" "0" "$(calls)"

# B5. A run stopped while it writes the ledger line of a refusal it has already made: that refusal
# is the one answer, and the stop adds neither a second refusal nor a second ledger line. The
# ledger is a pipe nobody reads, so the write holds, and the stop is asked for the moment the
# bound on that write starts (the sleep it is timed by, stood in for on this one call's PATH).
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
rm -f "$LEDGER" "$LEDGER.1"; mkdir -p "$AI_REVIEW_STATE_DIR"; fifo_gate_make --unheld "$LEDGER"
calln=$((calln + 1)); CALL="toolu_call$calln"; tx bash "$TX" "$CALL" "$CREATE"
payload_of "$REPO" "$CREATE" > "$WORKDIR/p.json"
B5_BIN="$WORKDIR/b5-bin"; mkdir -p "$B5_BIN"; rm -f "$WORKDIR/b5-napping"
cat > "$B5_BIN/sleep" <<EOS
#!/usr/bin/env bash
: > "$WORKDIR/b5-napping"
exec /bin/sleep "\$@"
EOS
chmod +x "$B5_BIN/sleep"
# Its pid is kept and waited for below, and nothing is printed between its start and that wait.
PATH="$B5_BIN:$PATH" HOOK_TESTS_RUNNING=1 REVIEW_BEFORE_PR_STOP_WHEN="$WORKDIR/b5-napping" bash "$GATE" < "$WORKDIR/p.json" > "$OUT" 2> "$ERR" &
b5pid=$!
hang_wait '! kill -0 "$b5pid" 2>/dev/null'; b5_ended=$?
[ "$b5_ended" -eq 0 ] || kill -9 "$b5pid" 2>/dev/null
wait "$b5pid" 2>/dev/null; rc=$?
# What is still held at the pipe is read out and counted: a reader opens it, and one empty line
# said from here once that reader is there closes it again when every writer left has written. The
# line goes in through an open that never waits (lib/fifo-gate.sh), tried until the reader is at the
# pipe or has already ended on what the writers left, and the reader is waited for with a limit.
cat "$LEDGER" > "$WORKDIR/b5-ledger" 2>/dev/null &
b5cat=$!
hang_wait '! kill -0 "$b5cat" 2>/dev/null || fifo_gate_say "$LEDGER" "B5 closing the ledger pipe" "" 2>/dev/null'
fifo_gate_reap "$b5cat" "B5 reading out what was left at the ledger pipe" || bad "B5 what was left at the ledger pipe was read out, and its reader ended"
rm -f "$LEDGER"
check_eq "B5 a gate stopped in the ledger write of its own refusal ends at the stop" "0" "$b5_ended"
check_eq "B5 as the refusal it was" "2" "$rc"
check_eq "B5 in the run's own words" "Refusing to open the pull request for feat/sync: its review is not done." "$(head -n 1 "$ERR")"
check_eq "B5 which is the only refusal said" "1" "$(grep -c "Refusing" "$ERR")"
check_not "B5 with no word of a record not read" "RECORD NOT READ" "$(cat "$ERR")"
check_not "B5 nor of a stop" "stopped itself" "$(cat "$ERR")"
check_eq "B5 and nothing after the refusal's last line" "$WHY_LINE" "$(tail -n 1 "$ERR")"
b5_lines="$(grep -c . "$WORKDIR/b5-ledger")"
[ "${b5_lines:-0}" -le 1 ] && ok || bad "B5 at most one ledger line for the one opening (the pipe held $b5_lines)"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
