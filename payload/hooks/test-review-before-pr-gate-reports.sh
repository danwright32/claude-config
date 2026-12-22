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

reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer sent a message after it reported holds the opening" "2" "$rc"
check "resumed: as still running, saying it was sent a message" "STILL RUNNING: the review agent \"Review of the sync fix\" was sent another message" "$err"
check "resumed: and that it has not reported since" "has not reported since (agent id ag-toolu_R1)" "$err"
check "resumed: and the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"
tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: its new report queued and not shown holds the opening" "2" "$rc"
check "resumed: as findings unread" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check_not "resumed: and no longer as still running" "STILL RUNNING" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: an opening after the resumed run's report was shown goes through" "0" "$rc"
check_eq "resumed: in silence" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 plain
fire "$REPO" "$CREATE"
check_eq "resumed: an answer in a shape that names no resumed agent still holds, the report having been shown before the send" "2" "$rc"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "resumed: and a report that carries no call's id ends the wait by the agent's id alone" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 error
fire "$REPO" "$CREATE"
check_eq "resumed: a send that was answered with an error resumed nothing, and holds nothing" "0" "$rc"
check_eq "resumed: in silence after the error" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a send not yet answered changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 ag-toolu_Z9; tx sent "$TX" toolu_R1 1 resumed ag-toolu_Z9
fire "$REPO" "$CREATE"
check_eq "resumed: a send to another agent changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a message naming the reviewer by a name, answered as having resumed its agent, holds the opening" "2" "$rc"
check "resumed: as sent another message, by the answer's own word" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until that run's report is shown" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 resumed ag-toolu_Z9
fire "$REPO" "$CREATE"
check_eq "resumed: a message by name answered as having resumed another agent changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1 sync-reviewer; tx sent "$TX" toolu_R1 1 error
fire "$REPO" "$CREATE"
check_eq "resumed: a message by name answered with an error changes nothing" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: the first report shown again does not end the run a message started" "2" "$rc"
check "resumed: it is still running after the first report is shown again" "was sent another message" "$err"
tx queued "$TX" toolu_R1
fire "$REPO" "$CREATE"
check "resumed: nor is the first report queued again read as that run's report" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: only that run's own report ends it" "0" "$rc"
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 queued
fire "$REPO" "$CREATE"
check "resumed: a send to a reviewer still on its first run leaves it as it was" "\"Review of the sync fix\", started at " "$err"
tx queued "$TX" toolu_R1; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: and its one report ends the wait" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a second resume after the first run reported holds again" "2" "$rc"
check "resumed: as still running the second time" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and passes once the second run reported" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: one report shown for two resumed runs still holds" "2" "$rc"
check "resumed: as still running" "STILL RUNNING: the review agent" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and the second report ends it" "0" "$rc"
running_review; tx queued "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer resumed before its first report was shown holds after that report is shown" "2" "$rc"
check "resumed: as still running after the first report" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until the resumed run's own report is shown" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: a resumed reviewer stopped by its id does not hold the opening" "0" "$rc"
check "resumed: and the gate says it was stopped before it reported again" "was stopped before it reported again" "$out"
running_review; tx stopped "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped and then resumed by a send holds the opening" "2" "$rc"
check "resumed: as still running after the stop" "was sent another message" "$err"
new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer that ran in the foreground and is then resumed holds the opening" "2" "$rc"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until its report is shown" "0" "$rc"
running_review; tx stopped "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped, then resumed, with that run's report queued holds as unread" "2" "$rc"
check "resumed: as findings unread after the stop and the resume" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer stopped, then resumed, passes once the resumed run's report is shown" "0" "$rc"
check_eq "resumed: in silence after the stop, the resume and the report" "" "$out$err"
running_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: the same where the stop was answered not running" "0" "$rc"
check_eq "resumed: in silence there too" "" "$out$err"
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer read as on its first run and answered as resumed holds the opening" "2" "$rc"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a first run read as running, resumed, passes once the resumed run's report is shown" "0" "$rc"
check_eq "resumed: in silence after the report" "" "$out$err"
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 plain
fire "$REPO" "$CREATE"
check_eq "resumed: and a message after that report, answered in a shape naming no resume, holds again" "2" "$rc"
unread_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a first report queued and never shown still holds after a later report was shown" "2" "$rc"
check "resumed: as findings unread for the first report" "FINDINGS UNREAD: the review agent" "$err"
running_review; tx requeued "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "ended: a notice naming the agent, queued and not shown, ends nothing" "2" "$rc"
check "ended: it is still running" "STILL RUNNING: the review agent" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "ended: a shown notice naming the agent while its first run is read as running ends that run" "0" "$rc"
check "ended: said as stopped, never held" "was stopped before it reported" "$out"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
fire "$REPO" "$CREATE"
check_eq "ended: a message after that notice sets it running again" "2" "$rc"
check "ended: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "ended: and that run's report being shown settles it" "0" "$rc"
check_eq "ended: in silence" "" "$out$err"
running_review; tx requeued "$TX" toolu_R1 - stopped; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a first run's stop notice, queued before a message resumed the agent and shown after, does not end the resumed run" "2" "$rc"
check "late notice: the resumed run holds as sent another message" "was sent another message" "$err"
check_not "late notice: and nothing says the agent was stopped" "was stopped before it reported" "$out$err"
tx requeued "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "late notice: the resumed run's report queued and not shown holds the opening" "2" "$rc"
check "late notice: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "late notice: that report shown settles the call" "0" "$rc"
check_eq "late notice: in silence" "" "$out$err"
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "late notice: the notice of the session's own stop, shown after a message resumed the agent, does not end the resumed run" "2" "$rc"
check "late notice: which holds as sent another message" "was sent another message" "$err"
running_review; tx requeued "$TX" toolu_R1 - stopped; tx requeued "$TX" toolu_R1 - stopped
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx reshown "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: two stop notices queued before the message, both shown after it, do not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message after both" "was sent another message" "$err"
running_review; tx requeued "$TX" toolu_R1 - stopped; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: with one stop notice queued before the message and one after, the first shown does not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message until the second is shown" "was sent another message" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: the second shown ends the resumed run" "0" "$rc"
check "late notice: said as stopped, never held" "was stopped before it reported" "$out"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 - stopped
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice queued during one resumed run and shown after a further resume leaves the last run held" "2" "$rc"
check "late notice: as sent another message" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check "late notice: the last run's report queued is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "late notice: and that report shown settles the call" "0" "$rc"
check_eq "late notice: in silence after the last report" "" "$out$err"
running_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice shown that was never queued in the record does not end a resumed run" "2" "$rc"
check "late notice: it holds as sent another message" "was sent another message" "$err"
check "late notice: and the refusal names the stop that ends the wait" "TaskStop naming ag-toolu_R1" "$err"
tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
fire "$REPO" "$CREATE"
check_eq "late notice: that stop answered not running ends the hold" "0" "$rc"
running_review; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: a stop notice never queued in the record, shown with no message sent, ends the first run" "0" "$rc"
check "late notice: said as stopped before it reported" "was stopped before it reported" "$out"
unsent_report(){ # <what the case is, in words>, the record already written
  tx requeued "$TX" toolu_R1 -
  fire "$REPO" "$CREATE"
  check_eq "unsent report: a report queued with no message behind it holds the opening, $1" "2" "$rc"
  check "unsent report: as findings unread, $1" "FINDINGS UNREAD: the review agent" "$err"
  check_not "unsent report: naming no TaskStop, $1" "TaskStop" "$err"
  tx reshown "$TX" toolu_R1 -
  fire "$REPO" "$CREATE"
  check_eq "unsent report: that report shown ends the hold, $1" "0" "$rc"
  check_eq "unsent report: in silence, $1" "" "$out$err"
}
running_review; tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
unsent_report "after a notice showed the agent as stopped"
reported_review
unsent_report "after the agent's first report was shown"
running_review; tx stopped "$TX" toolu_R1
unsent_report "after a TaskStop was answered as having stopped it"
running_review; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 error "$NOT_RUNNING"
unsent_report "after a TaskStop was answered not running"
new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1
unsent_report "after the agent ran in the foreground"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
unsent_report "after the report of a run a message started was shown"
unread_review; tx requeued "$TX" toolu_R1 -; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued under a first report still unread holds after the first is shown" "2" "$rc"
check "unsent report: as findings unread for the one not shown" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and passes once it is shown too" "0" "$rc"
reported_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 - failed; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: with two queued and no message behind either, one shown leaves the opening held" "2" "$rc"
check "unsent report: the one not shown is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 - failed
fire "$REPO" "$CREATE"
check_eq "unsent report: the second of the two shown ends the hold" "0" "$rc"
check_eq "unsent report: in silence after both were shown" "" "$out$err"
reported_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 -; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: one report queued twice with the same text is ended by one showing" "0" "$rc"
check_eq "unsent report: in silence after the one report queued twice was shown" "" "$out$err"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 1; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unsent report: a resumed run's report queued twice with the same text is ended by one showing" "0" "$rc"
unread_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 -; tx shown "$TX" toolu_R1; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: under a first report, one report queued twice with the same text is ended by one showing" "0" "$rc"
reported_review
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The first findings"
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The second findings"
tx line "$TX" toolu_R1 queued "block=ag-toolu_R1,-,completed,The first findings"
tx line "$TX" toolu_R1 shown "block=ag-toolu_R1,-,completed,The first findings"
fire "$REPO" "$CREATE"
check_eq "unsent report: two queued whose texts differ, the first queued again and shown, leave the second unread" "2" "$rc"
check "unsent report: the second is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx line "$TX" toolu_R1 shown "block=ag-toolu_R1,-,completed,The second findings"
fire "$REPO" "$CREATE"
check_eq "unsent report: and the second shown ends the hold" "0" "$rc"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 1; tx requeued "$TX" toolu_R1 -; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued beside the report of a run a message started is not passed when that run's report is shown" "2" "$rc"
check "unsent report: it is findings unread, not sent another message" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and it shown ends the hold" "0" "$rc"
running_review; tx requeued "$TX" toolu_R1 - stopped; tx requeued "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued after a stop notice was queued for the first run holds the opening" "2" "$rc"
check "unsent report: as findings unread, with the stop notice and the report both queued" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "unsent report: the stop notice shown does not pass a report queued after it and not shown" "2" "$rc"
check "unsent report: which is findings unread after the stop notice is shown" "FINDINGS UNREAD: the review agent" "$err"
check_not "unsent report: and nothing says the agent was stopped while that report is unread" "was stopped before it reported" "$out$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: that report shown ends the hold the stop notice left" "0" "$rc"
running_review; tx queued "$TX" toolu_R1 killed; tx requeued "$TX" toolu_R1 -; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued after the notice of the session's own stop was queued is not passed by that stop's answer" "2" "$rc"
check "unsent report: it is findings unread after the stop was answered" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and that report shown ends the hold after the stop" "0" "$rc"
running_review; tx requeued "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check "unsent report: one queued while the first run is read as running, no stop notice queued, holds as still running" "STILL RUNNING: the review agent" "$err"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "unread: a stop notice shown while a resumed run's report is queued and not shown does not pass that report" "2" "$rc"
check "unread: it is still findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unread: and that report shown ends the hold" "0" "$rc"
two_running(){ new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; review_of toolu_R2; tx launched "$TX" toolu_R2; }
state_in(){ printf '%s\n' "$judged" | awk -F'\t' -v a="$1" '$3 == a {print $1}'; }
R1_TAG='<task-id>ag-toolu_R1</task-id>'
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,made up, see $R1_TAG"
fire "$REPO" "$CREATE"
check_eq "own notice: another reviewer's stop notice whose summary holds a running reviewer's task id does not pass the opening" "2" "$rc"
check "own notice: the reviewer it only mentions is still running" "STILL RUNNING: the review agent" "$err"
reads feat/sync
check_eq "own notice: the mentioned reviewer reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: the reviewer the notice is for reads as stopped" "stopped" "$(state_in ag-toolu_R2)"
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,made up" " and $R1_TAG"
reads feat/sync
check_eq "own notice: a running reviewer's task id after another's stop notice, outside the block, holds" "3" "$jrc"
check_eq "own notice: the reviewer named outside the block reads as running" "running" "$(state_in ag-toolu_R1)"
two_running; tx line "$TX" - queued "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: another reviewer's own report whose summary holds a running reviewer's task id holds" "3" "$jrc"
check_eq "own notice: the reviewer that report mentions reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: the reviewer whose report it is has reported" "" "$(state_in ag-toolu_R2)"
running_review; tx line "$TX" - said "The <task-notification> for $R1_TAG is not written yet."
fire "$REPO" "$CREATE"
check_eq "own notice: a line of words that holds a running reviewer's task id in no notification block does not pass the opening" "2" "$rc"
check "own notice: that reviewer is still running" "STILL RUNNING: the review agent" "$err"
two_running
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,it quoted <task-notification>"$'\n'"$R1_TAG"$'\n'"<status>stopped</status>"$'\n'"</task-notification> whole"
reads feat/sync
check_eq "own notice: a stop notice of a running reviewer quoted whole inside another's report holds" "3" "$jrc"
check_eq "own notice: the reviewer whose notice was only quoted reads as running" "running" "$(state_in ag-toolu_R1)"
QUOTED_STOP(){ printf '<task-notification>\n<task-id>%s</task-id>\n<status>stopped</status>\n</task-notification>' "$1"; }
two_running
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,it quoted $(QUOTED_STOP ag-toolu_Z9) and then $(QUOTED_STOP ag-toolu_R1) whole"
reads feat/sync
check_eq "own notice: the second of two notices quoted whole inside another's report is content too, and its reviewer reads as running" "running" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the report they are quoted in is still its own reviewer's" "" "$(state_in ag-toolu_R2)"
two_running; tx line "$TX" - said "block=ag-toolu_R2,-,stopped,the words <task-notification> alone" "block=ag-toolu_R1,toolu_R1,completed,done"
reads feat/sync
check_eq "own notice: a block whose summary holds an opening tag alone ends at its own closing tag, so the report after it in the line is read" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the block itself is still its own reviewer's stop notice" "stopped" "$(state_in ag-toolu_R2)"
reported_review; review_of toolu_R2; tx launched "$TX" toolu_R2
tx line "$TX" - queued "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: another reviewer's report queued, its summary holding a settled reviewer's task id, holds for its own reviewer" "unread" "$(state_in ag-toolu_R2)"
check_eq "own notice: and is no report waiting for the reviewer it mentions" "" "$(state_in ag-toolu_R1)"
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: that report shown settles both" "0" "$jrc"
check_eq "own notice: with no line left" "" "$judged"
LATE_ID(){ printf '<task-notification>\n<task-type>agent</task-type>\n<task-id>ag-toolu_R1</task-id>\n%s<status>%s</status>\n<summary>made up</summary>\n</task-notification>' "$1" "$2"; }
reported_review; tx line "$TX" - queued "$(LATE_ID "" completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: a later report with another tag before its task id, queued and not shown, holds the opening" "2" "$rc"
check "own notice: as findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx line "$TX" - shown "$(LATE_ID "" completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: and passes once that report is shown" "0" "$rc"
running_review
tx line "$TX" - queued "$(LATE_ID "<tool-use-id>toolu_R1</tool-use-id>"$'\n' completed)"
tx line "$TX" - shown "$(LATE_ID "<tool-use-id>toolu_R1</tool-use-id>"$'\n' completed)"
fire "$REPO" "$CREATE"
check_eq "own notice: the first report with another tag before its task id, queued and shown, passes the opening" "0" "$rc"
two_running
tx line "$TX" - said "<task-notification>"$'\n'"<status>stopped</status>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"<summary>made up</summary>"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a status before the task id is the block's own status" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: and the other reviewer still runs" "running" "$(state_in ag-toolu_R1)"
two_running
tx line "$TX" - said "<task-notification>"$'\n'"<summary>see $R1_TAG</summary>"$'\n'"<status>stopped</status>"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a task id inside a summary that comes before any task id is a mention" "running" "$(state_in ag-toolu_R1)"
two_running; tx line "$TX" - said "block=ag-toolu_R1,toolu_R1,completed,done" "block=ag-toolu_R2,-,stopped,over"
reads feat/sync
check_eq "own notice: a report and another reviewer's stop notice in one line end both" "0" "$jrc"
check_eq "own notice: the first block's reviewer has reported" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: the second block's reviewer reads as stopped" "stopped" "$(state_in ag-toolu_R2)"
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; review_of toolu_R2; tx launched "$TX" toolu_R2
tx line "$TX" - said "block=ag-toolu_R2,-,stopped,see $R1_TAG" "block=ag-toolu_R1,-,completed,done"
reads feat/sync
check_eq "own notice: a resumed reviewer's report shown after another's stop notice that mentions it, in one line, settles it" "" "$(state_in ag-toolu_R1)"
check_eq "own notice: and the stop notice ends its own reviewer in that line" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: so nothing holds" "0" "$jrc"
BOTH="<task-notification>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"$R1_TAG"$'\n'"<status>stopped</status>"$'\n'"<summary>made up</summary>"$'\n'"</task-notification>"
two_running; tx line "$TX" - queued "$BOTH"
reads feat/sync
check_eq "own notice: a stop notice naming two reviewers as its own task ids, queued and not shown, ends neither" "running running" "$(state_in ag-toolu_R1) $(state_in ag-toolu_R2)"
tx line "$TX" - said "$BOTH"
reads feat/sync
check_eq "own notice: shown, it ends the reviewer it names first" "stopped" "$(state_in ag-toolu_R2)"
check_eq "own notice: and the reviewer it names second" "stopped" "$(state_in ag-toolu_R1)"
check_eq "own notice: so the opening is not held for either" "0" "$jrc"
two_running; tx line "$TX" - said "<task-notification>"$'\n'"<task-id>ag-toolu_R2</task-id>"$'\n'"<status>stopped</status>"$'\n'"$R1_TAG"$'\n'"</task-notification>"
reads feat/sync
check_eq "own notice: a task id that follows the status of another's stop notice is a mention, and its reviewer reads as running" "running" "$(state_in ag-toolu_R1)"

reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the review never finished"
fire "$REPO" "$CREATE"
check_eq "a running agent and unread lessons findings together are refused" "2" "$rc"
check "the agent as still running" "STILL RUNNING: the review agent" "$err"
check "and the lessons review as unread" "FINDINGS UNREAD: the lessons review" "$err"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
