#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh and lib/review-agents.py, the rest of section 3 from its
# cases of a reviewer sent a message after its report: a reviewer that reported and is then sent a
# message is running again until that report is shown, a report put back in the queue, the
# reviewer's own notice against another's, and two reviewers at once (claude-config#4358). The
# start of section 3 is test-review-before-pr-gate-agents.sh.
#
# A fake claude and a fake gh stand in for the real ones, and every transcript is one this suite
# writes in the shapes measured from real session records (the measurement is in the gate's
# header), so nothing here reaches the network, Dan's reviews or a real session's record.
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

# Every case of section 3 runs on a lessons review of the head that found nothing, made once where
# the section starts, in test-review-before-pr-gate-agents.sh; here it is made the same way.
reset_state; clean_review

# A reviewer that reported and is then sent a message is running again, until the report of that
# run is shown. The shapes are the ones measured on 2026-12-04 over 14 days of one Mac's session
# records: 280 answers to a send named the agent as resumed (resumedAgentId), and the report of a
# resumed run named the agent's id as its task id and never the first call's id (271 of 271).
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
# A message that names the reviewer by the name its Agent call gave, not by its id: the answer
# names the agent it resumed, and that is what is read, whatever the message's `to` held.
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
# The first report shown a second time is the first run's, and ends no run a message started.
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
# Two resumes in a row, each after the report before it.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed
fire "$REPO" "$CREATE"
check_eq "resumed: a second resume after the first run reported holds again" "2" "$rc"
check "resumed: as still running the second time" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and passes once the second run reported" "0" "$rc"
# Resumed a second time while the first resumed run's report was queued and not shown: that report
# being shown ends one run, and the other is still going.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx send "$TX" toolu_R1 2; tx sent "$TX" toolu_R1 2 resumed; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: one report shown for two resumed runs still holds" "2" "$rc"
check "resumed: as still running" "STILL RUNNING: the review agent" "$err"
tx requeued "$TX" toolu_R1 2; tx reshown "$TX" toolu_R1 2
fire "$REPO" "$CREATE"
check_eq "resumed: and the second report ends it" "0" "$rc"
# Sent while the first report was queued and not shown: the first report being shown does not end
# the run the send started.
running_review; tx queued "$TX" toolu_R1; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "resumed: a reviewer resumed before its first report was shown holds after that report is shown" "2" "$rc"
check "resumed: as still running after the first report" "was sent another message" "$err"
tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: until the resumed run's own report is shown" "0" "$rc"
# A stop is read as now: one answered after the resume ends that run, one before it ends nothing.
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
# A reviewer whose first run ended with no report of its own, then set running again by a message:
# the report of that run settles the call, since it is the agent's report and it was shown.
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
# The same where nothing in the record ended the first run: it is read as running when the send is
# answered as resumed, and the resumed run's report is the agent's report.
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
# A first report queued and never shown is still unread after a later run's report was shown.
unread_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1; tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "resumed: a first report queued and never shown still holds after a later report was shown" "2" "$rc"
check "resumed: as findings unread for the first report" "FINDINGS UNREAD: the review agent" "$err"
# A notice shown for the agent that is not the call's own report, while its first run is read as
# running and no message has set it running again, says that run is over: the session did not
# stop it with TaskStop, so no stop is in the record.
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
# A stop's notice that names the agent and not the call is for the run going when it was QUEUED.
# Shown after a message has set the agent running again, it ends nothing of the run the message
# started: that run is still going, and its report is still to be read.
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
# The same for the notice of a stop the session made, which carries the call's id.
running_review; tx stop "$TX" toolu_R1; tx queued "$TX" toolu_R1 killed; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx shown "$TX" toolu_R1 killed
fire "$REPO" "$CREATE"
check_eq "late notice: the notice of the session's own stop, shown after a message resumed the agent, does not end the resumed run" "2" "$rc"
check "late notice: which holds as sent another message" "was sent another message" "$err"
# Two notices queued for the first run before the message: neither is the resumed run's.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx requeued "$TX" toolu_R1 - stopped
tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx reshown "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: two stop notices queued before the message, both shown after it, do not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message after both" "was sent another message" "$err"
# One queued before the message and one while the resumed run was going: the first shown ends
# nothing of the resumed run, whichever of the two it is, and the second ends it.
running_review; tx requeued "$TX" toolu_R1 - stopped; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: with one stop notice queued before the message and one after, the first shown does not end the resumed run" "2" "$rc"
check "late notice: it holds as sent another message until the second is shown" "was sent another message" "$err"
tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "late notice: the second shown ends the resumed run" "0" "$rc"
check "late notice: said as stopped, never held" "was stopped before it reported" "$out"
# A notice queued while a resumed run was going is that run's: shown after a further message set
# the agent running once more, it ends that run and not the one going now.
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
# A stop notice shown that the record never held queued, with a resumed run open, could be the
# first run's or that run's, so it ends neither: the hold stays, and the stop it names ends it.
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
# A report queued for a reviewer whose call no longer holds, with no message of this session
# behind it: something the record does not hold set the agent running again, and its report is
# unread. It holds until it is shown, whatever was shown or answered before it.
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
# Under a first report still queued, it holds after that first report is shown.
unread_review; tx requeued "$TX" toolu_R1 -; tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued under a first report still unread holds after the first is shown" "2" "$rc"
check "unsent report: as findings unread for the one not shown" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and passes once it is shown too" "0" "$rc"
# A second report queued with no message behind it, while every counted run already has a report
# waiting, is another run's: the showing of one leaves the other unread.
reported_review; tx requeued "$TX" toolu_R1 -; tx requeued "$TX" toolu_R1 - failed; tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: with two queued and no message behind either, one shown leaves the opening held" "2" "$rc"
check "unsent report: the one not shown is findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 - failed
fire "$REPO" "$CREATE"
check_eq "unsent report: the second of the two shown ends the hold" "0" "$rc"
check_eq "unsent report: in silence after both were shown" "" "$out$err"
# One report queued on two queue lines, its notice the same text on both, is one report: one
# showing ends it. Two queued whose texts differ are two, and both must be shown.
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
# A stop's notice queued for the call's first run says that run is over, so a report queued after
# it with no message behind it is another run's: the showing of the stop's notice does not pass it.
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
# The same where the notice queued is the one the session's own stop leaves, which carries the
# call's id: the stop's answer does not pass a report queued after that notice.
running_review; tx queued "$TX" toolu_R1 killed; tx requeued "$TX" toolu_R1 -; tx stop "$TX" toolu_R1; tx stopsaid "$TX" toolu_R1 ok "$STOPPED_OK"
fire "$REPO" "$CREATE"
check_eq "unsent report: one queued after the notice of the session's own stop was queued is not passed by that stop's answer" "2" "$rc"
check "unsent report: it is findings unread after the stop was answered" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check_eq "unsent report: and that report shown ends the hold after the stop" "0" "$rc"
# With no stop's notice queued, a report queued while the first run is read as running is left
# as it was: the run holds as still running.
running_review; tx requeued "$TX" toolu_R1 -
fire "$REPO" "$CREATE"
check "unsent report: one queued while the first run is read as running, no stop notice queued, holds as still running" "STILL RUNNING: the review agent" "$err"
# The notice of a stop never ends a run whose report is queued and not shown.
reported_review; tx send "$TX" toolu_R1 1; tx sent "$TX" toolu_R1 1 resumed; tx requeued "$TX" toolu_R1 1
tx requeued "$TX" toolu_R1 - stopped; tx reshown "$TX" toolu_R1 - stopped
fire "$REPO" "$CREATE"
check_eq "unread: a stop notice shown while a resumed run's report is queued and not shown does not pass that report" "2" "$rc"
check "unread: it is still findings unread" "FINDINGS UNREAD: the review agent" "$err"
tx reshown "$TX" toolu_R1 1
fire "$REPO" "$CREATE"
check_eq "unread: and that report shown ends the hold" "0" "$rc"
# A notice is for an agent only where the agent's id is the notification block's OWN task id, the
# one that follows the block's opening tag. A line that only holds a reviewer's task id tag, in
# another task's notice or beside it, says nothing of that reviewer.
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
# On a queue line too: a report queued for another reviewer that mentions a settled one is not a
# report waiting for the settled one.
reported_review; review_of toolu_R2; tx launched "$TX" toolu_R2
tx line "$TX" - queued "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: another reviewer's report queued, its summary holding a settled reviewer's task id, holds for its own reviewer" "unread" "$(state_in ag-toolu_R2)"
check_eq "own notice: and is no report waiting for the reviewer it mentions" "" "$(state_in ag-toolu_R1)"
tx line "$TX" - shown "block=ag-toolu_R2,toolu_R2,completed,made up, see $R1_TAG"
reads feat/sync
check_eq "own notice: that report shown settles both" "0" "$jrc"
check_eq "own notice: with no line left" "" "$judged"
# A block whose task id stands behind another tag of its own (a task type, a status, a tool use
# id), not right behind the opening tag, is still that task's notice, with the status and tool
# use id it holds before its summary. A task id inside a summary that comes first is a mention.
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
# A line that holds two blocks: each is read for its own agent, with its own status.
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
# One notice can be for several tasks: it names each as a task id of its own, one after another
# behind its opening tag. A task id that follows anything else in the block is a mention.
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

# Both kinds at once: each is named with its own case.
reset_state; new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
bash "$LIB" start --gate push --dir "$REPO" --sha "$HEAD_SHA" --branch feat/sync >/dev/null 2>&1
wait_final "$HEAD_SHA" || bad "the review never finished"
fire "$REPO" "$CREATE"
check_eq "a running agent and unread lessons findings together are refused" "2" "$rc"
check "the agent as still running" "STILL RUNNING: the review agent" "$err"
check "and the lessons review as unread" "FINDINGS UNREAD: the lessons review" "$err"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
