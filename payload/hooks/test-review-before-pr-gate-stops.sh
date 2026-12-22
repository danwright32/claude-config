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

reset_state; clean_review

# N2. A stop is read from TaskStop's ANSWER, never from the call alone. TaskStop takes a task's id
# and answers a call's own id with an error (measured 2026-12-04), so naming one ends nothing.
NO_TASK='<tool_use_error>No task found with ID: %s. Background agents running or waiting: ag-toolu_Z9 (Another agent)</tool_use_error>'
running_review; tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059  # the answer's text is the format, as Claude Code writes it
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the Agent call's own id does not end a review whose agent has its own id" "2" "$rc"
check "N2 it is still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
running_review; tx stop "$TX" toolu_R1
tx stopsaid "$TX" toolu_R1 error 'PreToolUse:TaskStop hook error: [command hook]: failed; blocking because onFailure is "block"'
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop of its agent id that was refused, and stopped nothing, ends nothing" "2" "$rc"
running_review; tx stop "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop of its agent id not yet answered ends nothing" "2" "$rc"
tx stopsaid "$TX" toolu_R1 ok "Successfully stopped task: ag-toolu_R1 (Review of the sync fix)"
fire "$REPO" "$CREATE"
check_eq "N2 and ends the wait once TaskStop has answered that it stopped the agent" "0" "$rc"
check "N2 said as stopped" "was stopped before it reported" "$out"
running_review; tx stop "$TX" toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" ag-toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 TaskStop answering that no task has the agent's id ends the wait: it is lost to this session" "0" "$rc"
check "N2 said as what TaskStop answered, never as stopped" "TaskStop answered that no task by its id is running in this session" "$out"
check_not "N2 never as stopped" "was stopped before it reported" "$out"
running_review; tx stop "$TX" toolu_R1
tx stopsaid "$TX" toolu_R1 error '<tool_use_error>Task ag-toolu_R1 is not running (status: completed)</tool_use_error>'
fire "$REPO" "$CREATE"
check_eq "N2 TaskStop answering that the agent is not running ends the wait" "0" "$rc"
check "N2 said as what TaskStop answered" "TaskStop answered that no task by its id is running in this session" "$out"
running_review; tx stop "$TX" toolu_R1 ag-toolu_Z9
tx stopsaid "$TX" toolu_R1 ok "Successfully stopped task: ag-toolu_Z9 (Another agent)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming another agent ends nothing" "2" "$rc"
new_tx; tx stopped "$TX" toolu_R1; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop written before the Agent call ends nothing" "2" "$rc"

# N2. The two records that hold no agent id for the call: no TaskStop can name them, so each
# refusal says what does end the wait, and names no TaskStop.
new_tx; review_of toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a declared Agent call with no result line holds the opening" "2" "$rc"
check_not "N2 and the refusal names no TaskStop of the call's own id" "TaskStop naming toolu_R1" "$err"
check "N2 it says why no TaskStop ends it" "TaskStop takes a task's id, never a call's" "$err"
check "N2 what ends it" "the call's result or the agent's report is written to this session's record" "$err"
check "N2 and the way out when neither ever will be" "from a new session" "$err"
tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the call's own id does not end a call with no result line" "2" "$rc"
new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a launch in a shape the gate does not know refuses" "2" "$rc"
check "N2 as a record not read" "RECORD NOT READ: the launch of the review agent" "$err"
check_not "N2 naming no TaskStop of the call's own id" "TaskStop naming toolu_R1" "$err"
check "N2 and the way out that exists" "from a new session" "$err"
tx stop "$TX" toolu_R1 toolu_R1
# shellcheck disable=SC2059
tx stopsaid "$TX" toolu_R1 error "$(printf "$NO_TASK" toolu_R1)"
fire "$REPO" "$CREATE"
check_eq "N2 a TaskStop naming the call's own id does not end a launch in an unknown shape" "2" "$rc"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 its report shown to the session does" "0" "$rc"
# So does the notice of a stop that carries the call's id: it says that launch's run is over, as
# it does for a launch read as running, and it is the one way on where the launch names no agent.
for status in killed stopped; do
  new_tx; review_of toolu_R1; tx odd "$TX" toolu_R1; tx queued "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "odd launch: a $status notice carrying the call's id, queued and not shown, ends nothing" "2" "$rc"
  check "odd launch: it is still a record not read ($status)" "RECORD NOT READ: the launch of the review agent" "$err"
  tx shown "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "odd launch: a $status notice carrying the call's id, shown, ends a launch in an unknown shape that names no agent" "0" "$rc"
  check "odd launch: said as stopped before it reported, never held ($status)" "was stopped before it reported" "$out"
done
new_tx; review_of toolu_R1; tx oddid "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 a launch in an unknown shape that names its agent refuses" "2" "$rc"
check "N2 and names the TaskStop of that agent as the way out" "TaskStop naming ag-toolu_R1" "$err"
tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "N2 which ends it once answered" "0" "$rc"
new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check "F3 the refusal for an agent still running names the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"

# A finished agent whose report is queued and not shown is FINDINGS UNREAD whatever a TaskStop
# answered: the stop is the way out for an agent still running, never past a report nobody read.
unread_review
fire "$REPO" "$CREATE"
check_eq "unread: a report queued and not shown holds the opening" "2" "$rc"
check_not "unread: the refusal names no TaskStop, which would pass the opening with the report unread" "TaskStop" "$err"
check "unread: it says when the report is shown" "is shown when this turn ends" "$err"
check "unread: and to send the command again after that" "end the turn, read the report when it is shown, then run this gh pr create again" "$err"
check "unread: and the way on where the report was lost with a restart" "from a new session" "$err"
unread_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "unread: a TaskStop answered not running does not pass an opening with the report unread" "2" "$rc"
check "unread: it is still findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "unread: and nothing says the agent had not reported" "had not reported" "$out$err"
unread_review; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: nor does a TaskStop answered as having stopped it" "2" "$rc"
check "unread: still findings unread after that answer" "FINDINGS UNREAD: the review agent" "$err"
check_not "unread: and nothing says it was stopped before it reported" "was stopped before it reported" "$out$err"
# A queue line with no time on it is still a report queued: the time is only what the refusal says.
running_review
tx raw "$TX" toolu_R1 '{"type":"queue-operation","operation":"enqueue","sessionId":"s1","content":"<task-notification>\n<task-id>ag-toolu_R1</task-id>\n<tool-use-id>toolu_R1</tool-use-id>\n<output-file>/tmp/out</output-file>\n<status>completed</status>\n<summary>Agent done</summary>\n</task-notification>"}'
tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a report queued on a line with no time is still unread, past a TaskStop" "2" "$rc"
check "unread: and named as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: the report being shown ends it" "0" "$rc"
check_eq "unread: in silence" "" "$out$err"
# A stop the session made leaves a notice of its own beside it: queued, carrying the call's id,
# its status killed (measured on 2026-12-04 over 14 days of one Mac's session records: 9 of 9
# stops of an agent on its first run answered as stopped, 6 with the notice queued between the
# call and its answer and 3 before the call). That notice is no report, so the stop the STILL
# RUNNING refusal names passes the opening, as that refusal says.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: a stop not yet answered, its own notice queued, still holds" "2" "$rc"
check "stop: as still running" "STILL RUNNING: the review agent" "$err"
check_not "stop: the stop's own notice is never findings unread" "FINDINGS UNREAD" "$err"
tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a stop answered as stopped, its own notice queued and not shown, passes the opening" "0" "$rc"
check "stop: said as stopped before it reported" "was stopped before it reported" "$out"
check_not "stop: and nothing says findings are unread" "FINDINGS UNREAD" "$out$err"
tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: and still passes once that notice is shown" "0" "$rc"
check "stop: still said as stopped, since the notice of a stop is no report" "was stopped before it reported" "$out"
running_review; tx queued "$TX" toolu_R1 killed; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: the same where the stop's notice is written before the call" "0" "$rc"
check "stop: said as stopped there too" "was stopped before it reported" "$out"
running_review; tx queued "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: a killed notice queued with no stop answered holds, as an agent not reported" "2" "$rc"
check "stop: as still running, never as a report unread" "STILL RUNNING: the review agent" "$err"
tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "stop: and that notice shown ends the run as stopped" "0" "$rc"
check "stop: said, never held" "was stopped before it reported" "$out"
# A real report is still never passed by a stop, whatever the stop answered: the notice's status
# says which it is.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 completed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a report queued between a stop and its answer is not passed by that stop" "2" "$rc"
check "stop: it is findings unread" "FINDINGS UNREAD: the review agent" "$err"
running_review; tx queued "$TX" toolu_R1 failed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "stop: nor is the notice of a run that failed" "2" "$rc"
# A resumed reviewer stopped the same way: the stop's notice names the agent and not the call.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "stop: a resumed reviewer stopped, the stop's own notice queued, passes the opening" "0" "$rc"
check "stop: said as stopped before it reported again" "was stopped before it reported again" "$out"
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 - killed
fire "$REPO" "$CREATE"
check_eq "stop: set running again after that stop, it holds though the stop's notice is then shown" "2" "$rc"
check "stop: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "stop: until that run's own report is shown" "0" "$rc"
check_eq "stop: in silence" "" "$out$err"
# Stopped on its first run, asked again, stopped again: it never reported, and each notice shown
# was a stop's, so the gate still says so.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"; tx shown "$TX" toolu_R1 killed
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"; tx reshown "$TX" toolu_R1 - killed
fire "$REPO" "$CREATE"
check_eq "stop: a reviewer stopped, asked again and stopped again holds nothing" "0" "$rc"
check "stop: and is said as stopped before it reported, never passed in silence as reported" "was stopped before it reported" "$out"
# The same for the report of a run a send started.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a resumed run's report queued and not shown is not passed by a stop either" "2" "$rc"
check "unread: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
# Nor where the reviewer was set running a second time before that report was shown, and the
# second run was stopped: any report of a later run still queued is asked before the stop.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed
tx stop "$TX" toolu_R1; tx requeued "$TX" toolu_R1 - killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "unread: a later run's report still queued is not passed by a stop of the run after it" "2" "$rc"
check "unread: as findings unread for that report" "FINDINGS UNREAD: the review agent" "$err"
check_not "unread: and never said as stopped before it reported again" "was stopped before it reported again" "$out$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unread: once that report is shown, the stop of the run after it passes the opening" "0" "$rc"
check "unread: said as stopped before it reported again" "was stopped before it reported again" "$out"
# And for a first report still unread under a resumed run that was stopped.
unread_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unread: a first report still queued holds after the run a send started was stopped" "2" "$rc"
check "unread: as findings unread, not as stopped" "FINDINGS UNREAD: the review agent" "$err"
# A launch in a shape the reader does not know, whose report is queued: it finished, so it is unread.
new_tx; review_of toolu_R1; tx oddid "$TX" toolu_R1; tx queued "$TX" toolu_R1; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "unread: a launch in an unknown shape whose report is queued holds whatever the stop answered" "2" "$rc"
check "unread: as findings unread, since a queued report says it finished" "FINDINGS UNREAD: the review agent" "$err"
# A brief with an unreadable line, its report queued: the refusal says the report is not shown yet.
vague_brief "REVIEWS BRANCH: <branch>"; tx queued "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "unread: an agent with an unreadable line whose report is queued refuses" "2" "$rc"
check "unread: saying its report has not been shown" "its report is queued and has not been shown to this session yet" "$err"
check_not "unread: never that it has not reported" "it has not reported" "$err"
check_not "unread: and naming no TaskStop" "TaskStop" "$err"

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
review_of toolu_R2; tx launched "$TX" toolu_R2
fire "$REPO" "$CREATE"
check_eq "R3 a second review still running holds the opening after the first was shown" "2" "$rc"
check "naming the one still running" "ag-toolu_R2" "$err"
check_not "and not the one already shown" "ag-toolu_R1" "$err"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
