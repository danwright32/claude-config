#!/usr/bin/env bash
# Tests for review-before-pr-gate.sh and lib/review-agents.py, section 3 up to its cases of a
# reviewer sent a message after its report: a review agent the session declared for the branch,
# read from the session's transcript (the line that declares it and its near spellings, an agent
# still running, its report queued and not yet shown, shown, stopped, run in the foreground, never
# launched, for another branch), claude-config#4358. The rest of section 3 is
# test-review-before-pr-gate-agents-resumed.sh.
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

# ===========================================================================================
# 3. A review agent the session declared for the branch, read from the session's transcript.
# ===========================================================================================
reset_state; clean_review

new_tx; review_of toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 an opening in the same breath as the review's dispatch is refused" "2" "$rc"
check "R3 as still running" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "R3 saying when it started" "\"Review of the sync fix\", started at " "$err"
check_not "R3 and naming no agent id where the agent has none yet" "(agent id" "$err"

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 an opening while a declared review agent runs is refused" "2" "$rc"
check "R3 it names the case and the agent" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
check "R3 it says what to do next" "wait for its report" "$err"
check "R3 and how to end the wait for an agent that is gone" "TaskStop" "$err"
check "R3 naming the agent's id" "ag-toolu_R1" "$err"
check_not "R3 and it is not called unread" "FINDINGS UNREAD" "$err"
fire "$ELSEWHERE" "gh pr create --repo acme/widget --head feat/sync --base main --title T --body B"
check_eq "R3 the same from another folder, by --head" "2" "$rc"
# The command and its folder are cut apart byte by byte, so a command holding characters outside
# ASCII (written here as their bytes) still gives its folder, whose branch is the one judged.
fire "$REPO" $'gh pr create --title "caf\xc3\xa9 \xe2\x9c\x93 fix" --body-file body.md'
check_eq "the cut: an opening whose title holds characters outside ASCII is still refused for its folder's branch" "2" "$rc"
check "the cut: as still running, which needs the folder read right" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"

tx queued "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R4 an opening before the finished review's report was shown is refused" "2" "$rc"
check "R4 it names the case and the agent" "FINDINGS UNREAD: the review agent \"Review of the sync fix\"" "$err"
check "R4 it says what to do next" "Read it when it is shown, fix what it found with new commits, then run this gh pr create again" "$err"
check_not "R4 and it is not called still running" "STILL RUNNING" "$err"

tx shown "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 R4 an opening after the report was shown goes through" "0" "$rc"
check_eq "in silence" "" "$out$err"

for status in failed killed; do
  new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx queued "$TX" toolu_R1 "$status"; tx shown "$TX" toolu_R1 "$status"
  fire "$REPO" "$CREATE"
  check_eq "a review agent that ended as $status, and was shown, does not hold the opening" "0" "$rc"
done

new_tx; review_of toolu_R1; tx launched "$TX" toolu_R1; tx stopped "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review agent stopped by its id does not hold the opening" "0" "$rc"
check "and the gate says it never reported" "was stopped before it reported" "$out"

new_tx; review_of toolu_R1; tx foreground "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review that ran in the foreground, its result already returned, does not hold" "0" "$rc"

new_tx; review_of toolu_R1; tx error "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "a review dispatch that was refused never launched, and does not hold" "0" "$rc"

new_tx; review_of toolu_R1 fix/other; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "R3 a review of another branch does not hold this branch's opening" "0" "$rc"

# F2. The line is written by a model, so a near spelling of it is read as the line it is.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  new_tx; review_line toolu_R1 "$spelled"; tx launched "$TX" toolu_R1
  fire "$REPO" "$CREATE"
  check_eq "F2 a running reviewer whose brief spells the line as [$spelled] holds the opening" "2" "$rc"
  check "F2 as still running: [$spelled]" "STILL RUNNING: the review agent \"Review of the sync fix\"" "$err"
done <<'SPELLED'
REVIEWS BRANCH: feat/sync.
`REVIEWS BRANCH: feat/sync`
REVIEWS BRANCH:feat/sync
**REVIEWS BRANCH:** feat/sync
**REVIEWS BRANCH**: `feat/sync`
__REVIEWS BRANCH:__ feat/sync
- REVIEWS BRANCH: feat/sync
* REVIEWS BRANCH: feat/sync
> REVIEWS BRANCH: feat/sync
  3. REVIEWS BRANCH: feat/sync
REVIEWS BRANCH: origin/feat/sync
REVIEWS BRANCH: refs/heads/feat/sync
REVIEWS BRANCH: "feat/sync"
REVIEWS BRANCH: 'feat/sync'
reviews branch: feat/sync
Reviews Branch: Feat/Sync
REVIEWS  BRANCH : feat/sync
## REVIEWS BRANCH: feat/sync
### **Reviews branch:** `feat/sync`
- **REVIEWS BRANCH:** `feat/sync`.
REVIEW BRANCH: feat/sync
REVIEWING BRANCH: feat/sync
REVIEWS_BRANCH: feat/sync
- **Review branch:** feat/sync
REVIEWS BRANCH: feat/sync,
REVIEWS BRANCH: feat/sync;
REVIEWS BRANCH: feat/sync:
REVIEWS BRANCH: feat/sync!
REVIEWS BRANCH: feat/sync)
REVIEWS BRANCH: feat/sync]
REVIEWS BRANCH: (feat/sync)
REVIEWS BRANCH: 'feat/sync',
REVIEWS BRANCH: "feat/sync";
REVIEWS BRANCH: (`feat/sync`).
REVIEWS BRANCH: [feat/sync]
REVIEWS BRANCH: [`feat/sync`].
SPELLED
new_tx; review_line toolu_R1 '**REVIEWS BRANCH:** `origin/fix/other`.'; tx launched "$TX" toolu_R1
fire "$REPO" "$CREATE"
check_eq "F2 a near spelling that names another branch does not hold this one" "0" "$rc"


# A name on the label's line that carries a mark is read as written and with the mark taken off,
# since one name too many only holds: neither reading holds any other branch.
vague_brief "REVIEWS BRANCH: feat/sync)"
reads "feat/sync)"
check_eq "a name with a mark after it is still read as written" "3" "$jrc"
reads feat/sync
check_eq "and with the mark taken off" "3" "$jrc"
reads other/x
check_eq "and holds no other branch" "0" "$jrc"
# A name inside square brackets is read as one inside round ones is.
vague_brief "REVIEWS BRANCH: [feat/sync]"
reads feat/sync
check_eq "a name inside square brackets on the label's line is read with the brackets taken off" "3" "$jrc"
reads other/x
check_eq "and makes the brief unclear for no other branch" "0" "$jrc"
vague_brief "This agent REVIEWS BRANCH: [feat/sync]."
reads feat/sync
check_eq "the same inside a sentence" "3" "$jrc"
for spelled in "REVIEWS BRANCH: [[feat/sync]]" "REVIEWS BRANCH: [origin/feat/sync]"; do
  vague_brief "$spelled"
  reads feat/sync
  check_eq "a bracketed name that is one branch is still read: [$spelled]" "3" "$jrc"
  reads other/x
  check_eq "and holds no other branch: [$spelled]" "0" "$jrc"
done
# A name with a bracket in front that, with the marks around it taken off, still holds a bracket
# or a comma is a link or a list, and the line's own placeholder word inside brackets is the line
# left unfilled. Neither names one branch, so the line is an attempt that cannot be read, whatever
# branch is asked about.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  reads feat/sync
  check_eq "a line whose name, marks off, is no one branch is unreadable for the branch it may mean: [$spelled]" "4" "$jrc"
  reads other/x
  check_eq "and for any other branch: [$spelled]" "4" "$jrc"
done <<'NO_ONE_BRANCH'
REVIEWS BRANCH: [feat/sync](../tree/feat/sync)
REVIEWS BRANCH: [feat/sync]()
REVIEWS BRANCH: [feat/sync,feat/other]
REVIEWS BRANCH: (feat/sync,feat/other)
REVIEWS BRANCH: [branch]
REVIEWS BRANCH: [BRANCH]
REVIEWS BRANCH: [branch-name]
REVIEWS BRANCH: (branch)
REVIEWS BRANCH: [`branch_name`].
NO_ONE_BRANCH
# A bare name, with no bracket in front, that holds a comma or a bracket inside may be one branch
# (git takes feat/a,b, fix/x(y) and rel]1 as names) or names run together. It is read as a review
# of every name that stands whole in it, and it makes the brief unclear for no other branch.
while IFS='|' read -r spelled held; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  for name in $held; do
    reads "$name"
    check_eq "a bare name with a comma or a bracket inside holds the opening of a name that stands whole in it: [$spelled] for $name" "3" "$jrc"
    check "as a review still running, not a record not read: [$spelled] for $name" "running" "$judged"
  done
  reads other/x
  check_eq "and holds no other branch: [$spelled]" "0" "$jrc"
done <<'BARE_NAMES'
REVIEWS BRANCH: feat/a,b|feat/a,b feat/a b
REVIEWS BRANCH: fix/x(y)|fix/x(y) fix/x
REVIEWS BRANCH: rel]1|rel]1 rel
REVIEWS BRANCH: feat/sync,feat/other|feat/sync feat/other feat/sync,feat/other
REVIEWS BRANCH: feat/a,b,feat/sync.|feat/a,b feat/sync
REVIEWS BRANCH: feat/sync(0123abc)|feat/sync
This agent REVIEWS BRANCH: feat/sync,feat/other.|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other;|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other!|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other:|feat/sync feat/other
REVIEWS BRANCH: feat/sync,feat/other;.|feat/sync feat/other
REVIEWS BRANCH: `feat/sync`,`feat/other`;|feat/sync feat/other
REVIEWS BRANCH: feat/sync!,feat/other|feat/sync feat/other
This agent REVIEWS BRANCH: feat/sync!,feat/other;.|feat/sync feat/other
REVIEWS BRANCH: fix/x(y);|fix/x(y) fix/x
REVIEWS BRANCH: fix/x(y);,z|fix/x(y) fix/x z
This agent REVIEWS BRANCH: fix/x(y);.|fix/x(y) fix/x
BARE_NAMES
# A colon is a mark git refuses inside a branch's name, so a bare value with a colon before an
# inside comma or bracket names no one branch: the line is unclear and holds every branch, the
# ones its pieces spell included, rather than naming its pieces and passing every other branch.
while IFS='|' read -r spelled asked; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  reads "$asked"
  check_eq "a colon before an inside comma or bracket leaves the line unclear for every branch: [$spelled] for $asked" "4" "$jrc"
  reads other/x
  check_eq "and for a branch it does not spell: [$spelled]" "4" "$jrc"
done <<'COLON_INSIDE'
REVIEWS BRANCH: see:(above)|feat/sync
REVIEWS BRANCH: PR:(#4358)|feat/sync
REVIEWS BRANCH: branch:(tbd)|feat/sync
REVIEWS BRANCH: TBD:,later|feat/sync
REVIEWS BRANCH: ref:(n/a)|feat/sync
REVIEWS BRANCH: x::,y|feat/sync
REVIEWS BRANCH: feat/sync:,feat/other|feat/third
REVIEWS BRANCH: feat/sync:,feat/other|feat/sync
REVIEWS BRANCH: feat/a(b):,c|feat/a(b)
COLON_INSIDE
# Every name of a bare list is read as a single name is, with the marks a sentence puts after a
# name taken off, wherever in the list the mark stands. The sweep makes every list of two and of
# three names with every mark of one or two characters the single name rule takes off, after the
# first, a middle, the last or every name, bare or in quotes, on the label's line and inside a
# sentence, and asks it of each name and of a branch it does not name. A colon after a name that
# is not the last is the one mark that stays inside, and on the label's line that list is unclear
# for every branch.
python3 -B - "$AGENTS" > "$WORKDIR/sweep.txt" 2>&1 <<'PY'
import importlib.util, itertools, sys
spec = importlib.util.spec_from_file_location("review_agents", sys.argv[1])
ra = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ra)
marks = list(".,;:!)]")
tails = marks + ["".join(p) for p in itertools.product(marks, repeat=2)]
asked = wrong = unclear = 0
shown = []
for names in (["feat/a", "fix/b"], ["feat/a", "fix/b", "rel/c"]):
    spots = [{i} for i in range(len(names))] + [set(range(len(names)))]
    for tail, quote, front, spot in itertools.product(tails, ("", "`", '"'), ("REVIEWS BRANCH: ", "This agent REVIEWS BRANCH: "), spots):
        brief = front + ",".join(quote + n + quote + (tail if i in spot else "") for i, n in enumerate(names))
        # On the label's line, a colon after any name but the last stands inside the value, where
        # git refuses it, so that list names no one branch and is unclear for every branch. Inside
        # a sentence the label never makes a brief unclear, and each name is held as it is.
        inside = front == "REVIEWS BRANCH: " and ":" in tail and bool(spot - {len(names) - 1})
        unclear += inside
        for branch in names + ["other/x"]:
            asked += 1
            want = "unclear" if inside else "declared" if branch in names else None
            got = ra.follows(brief, branch)
            if got != want:
                wrong += 1
                if len(shown) < 5:
                    shown.append("%s for %s: %s" % (brief, branch, got))
print("asked %d unclear lists %d wrong %d" % (asked, unclear, wrong))
for line in shown:
    print(line)
PY
sweep="$(cat "$WORKDIR/sweep.txt")"
check "every name of a bare list with a mark after any of its names holds as running, no other branch is held, and a colon inside leaves the list unclear" "asked 8400 unclear lists 210 wrong 0" "$sweep"
vague_brief "REVIEWS BRANCH: a,b,c,d,e,f,g,h,i,j"
reads other/x
check_eq "a bare value with more commas than the reader makes names from names no one branch, and is unreadable for any" "4" "$jrc"
vague_brief "REVIEWS BRANCH: feat/sync,feat/other"
fire "$REPO" "$CREATE"
check_eq "two names joined by a comma with no bracket in front hold the opening of the first" "2" "$rc"
check "as a review still running" "STILL RUNNING: the review agent" "$err"
vague_brief "Your brief carries REVIEWS BRANCH: [branch] on a line of its own."
reads feat/sync
check_eq "the placeholder in brackets inside a sentence makes no brief unreadable" "0" "$jrc"

# N1. A line that BEGINS with the label and names no one branch is an attempt at the line that
# cannot be read: the brief may be a review of this branch, so it is never read as no review. It
# refuses in its own words while that agent has not reported, whatever branch is opened.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 a running agent whose brief has the line [$spelled] refuses the opening" "2" "$rc"
  check "N1 as a record not read, naming the agent: [$spelled]" "RECORD NOT READ: the brief of the agent \"Look over the sync fix\"" "$err"
  check_not "N1 and not as a review still running: [$spelled]" "STILL RUNNING" "$err"
  check "N1 saying how the line is written: [$spelled]" "REVIEWS BRANCH: <branch>" "$err"
  check "N1 and the way out for an agent that will never report: [$spelled]" "TaskStop naming ag-toolu_U1" "$err"
  reads other/x
  check_eq "N1 and it refuses the opening of any other branch too: [$spelled]" "4" "$jrc"
done <<'UNCLEAR'
REVIEWS BRANCH: feat/sync (the sync fix)
REVIEWS BRANCH: feat/sync and feat/y
REVIEWS BRANCH: <branch>
REVIEWS BRANCH feat/sync
REVIEWS BRANCH:
## REVIEWS BRANCH
- **REVIEW BRANCH:** <branch>
REVIEW BRANCH feat/sync
REVIEWING BRANCH feat/sync against main.
reviews branch:
Review branch: feat/sync and feat/y
- **Reviewing branch:**
UNCLEAR
vague_brief "REVIEWS BRANCH: <branch>"
tx queued "$TX" toolu_U1; tx shown "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "N1 an agent with such a line that has reported holds nothing" "0" "$rc"
vague_brief "REVIEWS BRANCH: <branch>"
tx stopped "$TX" toolu_U1
fire "$REPO" "$CREATE"
check_eq "N1 nor does one that was stopped" "0" "$rc"

# N1. The words anywhere else in a line are prose about the line, or ordinary English, and are not
# read: a brief that only talks about the line holds no opening, of this branch or another. Nor
# are they read at a line's start where no colon follows the label and it is not in capitals:
# that is a sentence that happens to begin with them.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 a running agent whose brief holds the words in a sentence [$spelled] holds no opening" "0" "$rc"
  check_eq "N1 in silence: [$spelled]" "" "$out$err"
  reads other/x
  check_eq "N1 nor the opening of another branch: [$spelled]" "0" "$jrc"
done <<'PROSE'
Never quote the words REVIEWS BRANCH in a brief that is not a reviewer's.
Its line was REVIEWS BRANCH: <branch> before.
She reviews branch protection rules before every merge.
The reviewer reviews branches one at a time.
Then it reviews branch: feat/sync
A finding said the REVIEW BRANCH: feat/sync spelling passed in silence.
Reviews branches one at a time.
Reviewing branch feat/sync against main.
Review branch feat/sync against main and report.
Reviewing branch protection rules is out of scope.
Review branch names for typos before you finish.
- Review branch coverage in the report.
Reviews Branch feat/sync
Review branch feat/sync against main: report what you find.
PROSE

# N1. The one exception: the label in capitals, a colon and a name inside a sentence is read as a
# review of THAT name, so the spelling never passes in silence, and it holds no other branch.
while IFS= read -r spelled; do
  [ -n "$spelled" ] || continue
  vague_brief "$spelled"
  fire "$REPO" "$CREATE"
  check_eq "N1 the label, a colon and this branch inside a sentence [$spelled] holds its opening" "2" "$rc"
  check "N1 as a review still running: [$spelled]" "STILL RUNNING: the review agent \"Look over the sync fix\"" "$err"
  check_not "N1 never as a record not read: [$spelled]" "RECORD NOT READ" "$err"
  reads other/x
  check_eq "N1 and holds the opening of no other branch: [$spelled]" "0" "$jrc"
done <<'INSIDE'
This agent REVIEWS BRANCH: feat/sync
The line REVIEWS BRANCH: feat/sync is what a reviewer's brief carries.
The reviewer's brief carried "REVIEWS BRANCH: `feat/sync`" on a line of its own.
Its brief said **REVIEWS BRANCH:** origin/feat/sync, and nothing more.
INSIDE

# N1. A good line of its own beside prose about the line: a review of the one branch it names.
vague_brief "REVIEWS BRANCH: feat/sync" "Its line was REVIEWS BRANCH: <branch> before." "Never write the words REVIEWS BRANCH in a builder's brief."
reads feat/sync
check_eq "N1 a good line beside prose about the line holds its own branch" "3" "$jrc"
reads other/x
check_eq "N1 and no other" "0" "$jrc"
# A line that begins with the label and cannot be read is not excused by a good line beside it.
vague_brief "REVIEWS BRANCH: feat/sync" "REVIEWS BRANCH: <the second branch>"
reads other/x
check_eq "N1 an unreadable line of its own beside a good one still refuses every opening" "4" "$jrc"
new_tx; tx agent "$TX" toolu_B1 "Build the sync fix" "Build on branch feat/sync." "Report when the build is done."; tx launched "$TX" toolu_B1
fire "$REPO" "$CREATE"
check_eq "a running agent whose brief does not hold the words declares no review" "0" "$rc"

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
