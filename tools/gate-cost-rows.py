#!/usr/bin/env python3
"""One row per drafts gate cost case per run, from saved log text (claude-config#3170).

    python3 tools/gate-cost-rows.py rows <log file>...
    python3 tools/gate-cost-rows.py check <cost log>
    python3 tools/gate-cost-rows.py verdicts <log file>...

Since 2026-11-21 (Dan's decision that day, "Measure more first") every run of
the drafts gate's cost suites, payload/hooks/test-slack-drafts-only-gate-cost-*.sh since #5659, prints, for each cost case, the gate's processor
seconds for each reading, the yardstick each reading was divided by, and every yardstick sample the
case took, so that whether the yardstick should be timed the way the gate is timed can be judged
from a few days of CI runs. Nothing is judged by those figures: each case is still judged by its
least reading against its limit, as before. The "yardstick per reading" column marks a median
yardstick "median" (#3406); a bare figure there is the least sample.

They are printed in three shapes, and rows reads all three, besides the budget and long lines
notes named further down:

- `cost measured (#2918): <case> <command>: <least> (<body>)`, one line per case, which the suite
  prints on every run but run-all-tests shows only from a failing suite or a kept flaky output.
- `drafts gate on <OS>, bash tests/test-claude-sync.sh[ as it stands at <commit>] from an empty cache:
  at <least> (<body>) (#3167)`, the suite-cold case, a note run-all-tests shows on a passing run too;
  the commit names the copy of the suite both gates judged (#4870).
- `drafts gate costs on <OS>, ...: <case> <least> (<body>) | <case> <least> (<body>) (#3170)`, every
  other case in one note, shown on a passing run too. Before 2026-11-21 its entries were
  `<case> <least> (<readings>)` separated by "; ", which is read as well.

Each file is one run, named by its file name. A cost line stands in for a note's
row of the same case, so a run printed in two shapes is not counted twice. A figure a line does not carry (an older
line) is "-". A file with no cost line is an error, never an empty table.

The last column, "cache never filled", is yes for a cached case (suite-warm, own-suite-warm) whose
record says the judgement that fills its cache ran out of the gate's seconds: the suite reports
that case as unmeasured there, never as a pass or a failure (Dan's decision of 2026-11-21, "Build
it"), and this column is how often that happened, counted from saved logs.

check reads a cost log the suite wrote (the lines without the "cost measured" prefix, or with it)
and fails unless every record's verdict figures follow from its printed ones: each reading is its
seconds over the yardstick it names, that yardstick is the least of the samples taken by then (5
before the first judgement and 2 after each, 2 more where the seconds ran out), or, where the record
says "median of", the median of EVERY sample the case took (the cold case off macOS since
2026-11-26, #3406, Dan's pick "3.71.1 Whole run median"), and the judged reading is the least
reading. So a verdict taken from any figure printed beside it fails here, and a record mixing the
two, naming one and dividing by the other, or holding a median of fewer samples than were taken
(a provisional figure), fails too. Which cases may name
the median is held by the drafts gate's three cost suites, from cost_unit in the harness they share
(hooks/lib/slack-drafts-gate-cost-harness.sh).

verdicts counts, over the runs named, each case that was held to a reference gate (#4054): a
record of one says "by the unit limit alone, <limit>, inside" or "past", what the limit in units the
case had before would have said of the same reading. One line per case: its runs, how many were past
the reference gate's limit (the least reading over the printed ceiling) and how many past the unit
limit alone. A case no reference gate held is left out, and runs holding none exit 1. A file named
that holds no cost record at all (a log cut short, or the wrong file) is named and exits 1, as its
run is in no count; a record of a case held to a reference gate that prints no ceiling is named,
left out of the counts and exits 1 too. The counts of the records it could judge still print.

Every drafts gate suite's cost rows are read (#4370), not the three cost suites' alone: the scripts suite's
`drafts gate budget on <OS>, judging bash <command>: <seconds> s of the <budget> second budget ...
(#4328)` is a row named budget-<the command's file name>, held to that budget; where the note goes
on with `; yardstick <n> wall samples <samples>, at <s> s a sample on the personal MacBook, ...`
(#4991) the row is the seconds over the median sample, held to the budget over <s>, and a note whose
samples cannot place that limit gives no share and says why. The runners
suite's `long lines (#4427): ...` note gives two rows, long-lines-outside and long-lines-binds,
each held to the limit it prints; what the note says after the second limit (since #4816, how many
readings each figure is the median of and what each part of sh_binds cost) is not read. A record
a control writes ("held past this ceiling, a control") is held to read past its limit.

    python3 tools/gate-cost-rows.py keep <log>
    python3 tools/gate-cost-rows.py shares <log>
    python3 tools/gate-cost-rows.py judge <shares file>
    python3 tools/gate-cost-rows.py room <shares file>
    python3 tools/gate-cost-rows.py margins <log, newest first>...
    python3 tools/gate-cost-rows.py runs
    python3 tools/gate-cost-rows.py window
    python3 tools/gate-cost-rows.py line <case> <within|past>

keep prints the lines of a part's log that hold cost records, as they stand, and exits 3 on a log
holding none, a code of its own so that a crash, which Python exits 1 on, is never read as that; CI hands them on so the walk over main's runs reads back what this reads. shares
prints, for one run, each row's first reading over the limit that run was held to, to three places,
and which way it is held, one row a line ("case<TAB>share<TAB>within|past"), with a fourth field,
"yardstick", on a budget row read against the yardstick timed beside it (#4991); a row whose cache was
never filled (its first reading is of another case) has "unfilled" for its share, and a row
printed twice in the run or one with no limit has no line. A budget note it cannot read, or whose
yardstick cannot place a limit, has no line either, is named on stderr, and makes it exit 4 once
the other rows are printed. The cost suites' cost lines, where a
log shows them, each stand in for their note's row of the same case, never for another suite's note. judge holds every row
to THE ONE RULE (#4370, #4619) over lines of "run<TAB>case<TAB>share<TAB>within|past", each with the
fourth field shares gives where it gives one, newest run
first, a run with no row at all being its name alone on a line: the middle share of the newest
RUNS runs with a reading of that row among the newest WINDOW runs, against its line. One line a
row, "verdict<TAB>case<TAB>words<TAB>brief", the verdict red, green, unmeasured, or unfilled where
the row was printed in enough runs but its cache was never filled in too many of them, and the
brief its middle share and line. A row on WARN_ONLY is warn where the rule says red and watched
where it says anything else, until RUNS of its runs carry what its line waits for, and then
ended, which fails like red (#4991). It exits 0 only when every row is green, warn or watched, so an unfilled row exits 1 like
an unmeasured one.
room reads the same lines and names each row judge gave a middle whose room against its line is
under ROOM_PERCENT of the line (#4970), a sentence a row: for a row held within its limit the room
is how far its middle is under its line, for a control how far over, printed cut down to one
decimal so it never reads as ROOM_PERCENT (#5075). A row past its line is named as past it; a row judge could not give a middle is left to judge. It is a report, so it prints
nothing when every row has room and exits 0 either way, and 2 on lines it cannot read.
margins is the same rule over saved logs, one per run, for a person reading CI's logs (#4619).
runs prints RUNS, window WINDOW, and line a row's line.

Reads only the files named; opens no connection.
"""
import os
import re
import statistics
import sys

NUM = r"[0-9][0-9.]*"
LIST = r"[0-9][0-9., ]*[0-9]"
COST_LINE = re.compile(r"^([a-z][a-z-]*) .*: (" + NUM + r") \((.*)\)$")
COLD_NOTE = re.compile(r"drafts gate on \S+, bash tests/test-claude-sync\.sh(?: as it stands at [0-9a-f]+)? from an empty cache: at (" + NUM + r") \((.*)\) \(#3167\)$")
COSTS_NOTE = re.compile(r"drafts gate costs on \S+[^:]*: (.*) \(#3170\)$")
ENTRY = re.compile(r"^([a-z][a-z-]*) (" + NUM + r") \((.*)\)$")
MARK = "cost measured (#2918): "
BUDGET_NOTE = re.compile(r"drafts gate budget on \S+, judging bash (\S+): (" + NUM + r") s of the ([0-9]+) second budget \([0-9]+ percent\), " + NUM + r" s of processor time"
                         r"(?:; yardstick ([0-9]+) wall samples (" + LIST + r"|" + NUM + r"|none), at (" + NUM + r") s a sample on the personal MacBook, so (?:[0-9]+|no) percent of the budget there)? \(#4328\)$")
# Any budget note at all, so one BUDGET_NOTE cannot read is a fault named on that run, never a row
# that is silently missing from it.
BUDGET_ANY = re.compile(r"drafts gate budget on \S+, judging bash (\S+):|drafts gate budget on ")
LONG_NOTE = re.compile(r"long lines \(#4427\): sh_binds_outside (" + NUM + r") s against " + NUM + r" s cutting and asking(?:, limit (" + NUM + r") s)?; sh_binds (" + NUM + r") s against " + NUM + r" s searching(?:, limit (" + NUM + r") s)?(?:; .*)?$")

# THE ONE RULE (#4370, #4619). Every row is read the way #3863 first read the cold one: each run's
# FIRST reading as a share of the limit that run was held to, and the middle share of the newest
# RUNS runs that have a reading, held to the row's line. Nine, so five slow runs move the middle one
# and four cannot. A row held within its limit is red past its line; a control, held to read past
# its limit, is red under its line. A row with fewer readings than RUNS is unmeasured, never green.
RUNS = 9
# A row is read from main's newest WINDOW runs and no further, with or without a reading of it, so a
# row missing from the newest runs is never judged on older ones, and the walk over main's runs
# reads at most this many trees, each a download inside its step's 150 seconds. Twelve leaves three
# runs a row may lack: suite-warm's cache went unfilled in 15 of the 79 newest saved main logs, and
# with twelve it still has nine readings on about four pushes in five. The walk's time at twelve
# trees is measured in its own header (tools/ci-cold-cost-streak.sh).
WINDOW = 12
# The line, as #4619 asked: a margin of 20 percent, on either side of the limit.
LINE = {"within": 0.800, "past": 1.200}
# A row whose middle leaves less room than this many percent of its line is named by room, before
# it passes the line (#4970). Shares and lines are printed to three places, so
# the room is counted in thousandths and a row at this share exactly is not named.
ROOM_PERCENT = 5
# A row's own line, where its middle share on a healthy main passes 0.800 by chance more often than
# once in 2,000 windows of nine, the rate the cold row's line below was set at: there a margin of 20
# percent would cry wolf. Most of these rows are held to a fixed share over a reference gate run
# beside them (#4054), or over the call a shortcut stands in for, so their share sits near one over
# that headroom by construction. three-lessons, one-lesson and short-budget have the mean of the
# middles of the windows of nine that share no run plus 3.29 of their standard deviations, over
# the 93 runs that proved main's trees from
# 2026-12-06 to 2026-12-10, leaving out the 28 of 2026-12-09 between midnight and 17:30 UTC, when
# main's cold row was red over a rise in every reference row that was then cut. On those 93 the
# middles of nine reached three-lessons 0.906, one-lesson 0.808 and short-budget 0.806; in the
# rise, 0.940, 0.857 and 0.838. suite-cold's and suite-live's lines are explained below.
# THE BUDGET ROW'S LINE (#4991) is fitted from the nine runs of main whose notes carried a yardstick
# timed beside the judgement, 49374032100 to 49455094805, the row's share being the judgement's
# time in yardstick samples over the budget's. Their shares, newest first: 0.448, 0.484, 0.556, 0.474, 0.506, 0.497,
# 0.523, 0.475, 0.502; their middle 0.497 and one run's sd 0.0313. The line is that middle plus 3.29
# times 1.25 of that sd over three, 0.540, the cold row's form, since nine runs make one window and
# no spread between windows. Dan chose it on 2026-12-14. Refit it from main's runs when the budget,
# the case it judges or the yardstick changes (L316).
# REFIT ON 2026-12-17 (#5379): the case grew. The gate's own step count for this judgement, which
# runner speed does not move, rose from 74,082 to 77,731 (4.9 percent) over 2026-12-15 to 17, and
# the yardstick's median sample did not move (0.1058 s in the window fitted above, 0.1054 s after).
# Refitted from the nine readings main's walk held at 77,731 steps, trees f4bf52f59 back to
# f2eae0bd6, newest first: 0.509, 0.566, 0.508, 0.540, 0.593, 0.547, 0.547, 0.549, 0.542; their
# middle 0.547 and one run's sd 0.0261, so 0.547 plus 3.29 times 1.25 of 0.0261 over three, 0.583.
# The session chose this refit for Dan while he slept, as the issue's recommended answer. Main's
# walk held 77,833 steps by #5359, 0.13% more, too little to move a share of the yardstick.
# long-lines-binds' line rests on 18 runs that printed a limit (from #4370, the limit the runners
# suite holds it to) and the scatter a middle of nine has under a normal curve, 1.25 of one run's
# standard deviation over three: middles 0.906 to 0.923, one run's sd 0.021. Measure it again when
# its limit changes (L316).
# long-lines-outside's limit is 1.25 of the cut timed beside it and nothing added, so the limit
# scales with the cut and the same work reads the same share on every runner. A fixed margin in
# seconds would be a larger part of the limit on a fast runner: 0.01 s is 38 percent of a limit where
# the cut takes 0.013 s (Xeon 6975P-C) and 20 percent where it takes 0.035 s (EPYC 7763), so the
# share would read by processor model, 0.786 of the rolling median on the 6975P-C against 1.00 to
# 1.03 elsewhere. The line is fitted on this limit from the 140 of the 141 runs of main of
# 2026-12-11 to 18 that join main's run order, each run's printed readings put over 1.25 of its
# printed cut: one run's sd 0.0317, median 0.848, middles of nine 0.824 to 0.862, newest nine's
# middle 0.824 (1258e87feb), so 0.824 plus 3.29 times 1.25 of 0.0317 over three, 0.867. Its bound on
# the middle run is 1.084 of the cut on every runner. The readings printed to 1 ms, so the next fit
# takes nine runs printed to four places (L316).
# #4816 widened long-lines-binds' limit from 1.07 of the search to 1.22, each figure a median of
# seven readings. Under it a run's share falls, so the line fitted under the old limit stays until
# nine runs of main under the new one can fit its own: until then a rise trips it later, never
# sooner, and a window of nine holding both old and new shares is not turned red by the new limit.
ROW_LINES = {
    "suite-cold": 0.872,
    "suite-live": 0.896,
    "three-lessons": 0.928,
    "one-lesson": 0.826,
    "short-budget": 0.841,
    "budget-test-pr-review": 0.583,
    "long-lines-binds": 0.944,
    "long-lines-outside": 0.867,
    "own-suite-folder": 1.328,
}
# OWN-SUITE-FOLDER (#4991), the line that starts the drafts gate's suite and its cost suites, judged
# from the repository folder. Its line is fitted from the nine runs of main that ended its warn
# only, c9c5cc83f back to 0e9ea6835: one
# run 0.709 to 1.327, median 1.080, one run's sd 0.181. The line is that median plus 3.29 times 1.25
# of the sd over three, the cold row's fit, and sits 0.001 over the highest of the nine. It is over
# 1 because the folder reading follows the suite into what it names, which the limit was not set on.
# suite-cold's first line, 0.930 (#3863), set before every row was watched; refit below. Measured
# over the 173 pull request run attempts recorded from 2026-11-25 to 2026-11-27, in the order they ran: one run's
# first reading took 0.606 to 1.124 of its limit, and the middle one of nine in a row 0.762 to
# 0.903. The line is the mean of the middles of the nineteen windows of nine that share no run
# (0.838) plus 3.29 of their standard deviations (0.028), the point a normal curve passes once in
# 2,000, which is the rate tools/ci-cold-cost-streak.sh sets its STREAK at. On those runs it raises
# no alarm and sits 3 percent over the highest window; every window of nine passes it once the case
# is 22 percent dearer, and the middle window at 11 percent.
# THE LIMIT A RUN PRINTS IS NOW 11 PERCENT OVER A REFERENCE GATE'S LEAST READING IN THAT RUN (#4054),
# and the first line was not fitted to it. On a tree that costs what the reference commit does the share
# is (1 + f) / 1.11, f being what the case's first reading sits over the reference gate's least. The
# 11 was chosen for f = 0.7 percent, the middle of the hosted attempts' first reading over the least
# of two beside it, which puts the share at 0.907, so 2.5 percent of rise over the reference commit
# turned 0.930 red. Over the 93 runs above the cold row's middles of nine read 0.874 to 0.934.
# THE COLD ROW READS A FROZEN INPUT (#4870): both gates judge the reference commit's copy of the
# claude-sync suite, so its share moves only when the gate's code does, never with an edit to
# claude-sync, its libs, the suite or a program the suite names. Its line is fitted on that input,
# from the 53 trees main proved from #4939, the last change to code this row reads but one, to
# 2026-12-14: one run 0.733 to 0.939, median 0.795, one run's sd 0.047, middles of nine 0.752 to
# 0.861. The 20 from #4970, the last such change, read a median of 0.760. The line is the newest
# nine's middle, 0.808, plus 3.29 times 1.25 of that sd over three. The sd is the 53's, not the 20's,
# because their busiest night, 0.861 with no gate change, was runner load alone, and runs close
# together share it. At this line a cold row 10 percent over the median, 0.875, is red. Refit it
# from main's runs after the next change to the gate's code.
# SUITE-LIVE, THIS TREE'S OWN COPY OF THE SUITE (#4870), judged with no limit a run fails on, so a
# sustained rise is seen here alone. Measured on 2026-12-10 over main's 20 tests runs from 48465213790
# to 48681895601, whose cold row then read this same judgement: its reading over the line of 2.25 s
# and 53.5 units had a median of 1.099 and one run's sd of 0.0435, with no trend by runner speed.
# The limit's headroom of 1.293 in the drafts suite puts that median at 0.850 of the limit, one
# run's sd 0.034, and the line is 0.850 plus 3.29 times 1.25 of that sd over three. The twelve
# windows of nine in those runs had middles from 0.829 to 0.861.
# WARN ONLY UNTIL A LINE CAN BE FITTED (#4991, Dan's decision of 2026-12-14: "Keep it judged from /
# and watch the folder reading as a row no single run fails on"). A row here is judged by the rule
# as every row is, and its words printed, but it turns nothing red: past its line it is "warn",
# which the walk over main's runs prints as a warning, and otherwise "watched". Each waits for RUNS
# runs carrying what its line is to be fitted from, given beside it with the mark a share must carry
# to count, None where every reading counts. Once RUNS of the runs read carry it the row is "ended",
# which is red like a red row, until its line is fitted and it is taken out of here, so no
# row stays warn only for good. That verdict names the fit those RUNS runs can give, the cold row's:
# their middle plus 3.29 times 1.25 of one run's standard deviation over 3 (the scatter of a middle
# of nine). The mean of several windows' middles, as the older rows were fitted, needs runs that
# make more than one window, which RUNS runs do not. No row is on it now.
YARDSTICK = "yardstick"
WARN_ONLY = {}
COLUMNS = ("run", "case", "limit", "least", "readings in units", "readings in seconds", "yardstick used",
           "yardstick per reading", "yardstick samples", "yardstick least", "yardstick median",
           "yardstick greatest", "step clock", "cache never filled")


def nums(text):
    return [t.strip() for t in text.split(",") if t.strip()]


def body_fields(case, least, body):
    """The figures a record's parenthesised body holds, by the words that label each one."""
    rec = {"case": case, "least": least, "body": body}
    def one(pattern):
        m = re.search(pattern, body)
        return m.group(1) if m else None
    rec["spent"] = one(r"^(" + NUM + r") s of processor time")
    rec["unit"] = one(r"unit (" + NUM + r") s,")
    rec["ceiling"] = one(r"ceiling (" + NUM + r")")
    readings = one(r", samples (" + LIST + r"|[0-9][0-9.]*)")
    if readings is None and re.fullmatch(r"(" + LIST + r"|" + NUM + r")(, on the step clock)?", body):
        readings = body.split(", on the step clock")[0]  # the older note's entry: its readings alone
    rec["readings"] = nums(readings) if readings else None
    rec["step"] = "step clock" in body
    # A cached case whose cache the earlier judgement never filled, which the suite reports as
    # unmeasured (#3170): the words cost.py writes into such a record.
    rec["unfilled"] = "the cache was never filled" in body
    # A control's record says it is held to read past its ceiling (#4370), in the words cost.py writes.
    rec["held"] = "past" if "held past this ceiling, a control" in body else "within"
    secs = one(r"; seconds per reading (" + LIST + r"|" + NUM + r")")
    rec["seconds"] = nums(secs) if secs else None
    # "<unit> from <n>": the least of the first n samples; "<unit> median of <n>": their median, the
    # cold case's unit off macOS since 2026-11-26 (#3406).
    per = one(r"; yardstick per reading ((?:" + NUM + r" (?:from|median of) [0-9]+(?:, )?)+)")
    rec["per"] = re.findall(r"(" + NUM + r") (from|median of) ([0-9]+)", per) if per else None
    m = re.search(r"; yardstick ([0-9]+) samples (" + LIST + r"|" + NUM + r")", body)
    rec["samples"] = (int(m.group(1)), nums(m.group(2))) if m else None
    m = re.search(r"; yardstick least (" + NUM + r"), median (" + NUM + r"), greatest (" + NUM + r")", body)
    rec["spread"] = m.groups() if m else None
    return rec


def figure(case, reading, limit):
    """A record printed with one reading and the limit it was held to, and no other figure."""
    rec = body_fields(case, reading, "")
    rec.update(ceiling=limit, readings=[reading])
    return rec


def budget_yardstick(case, wall, budget, count, listed, mac):
    """The budget row against the yardstick timed beside it (#4991): the judgement's wall seconds
    over the median sample, held to the budget over the sample's wall seconds on the personal
    MacBook. A runner twice as slow doubles both, so the share is what the same work would take of
    the budget on that Mac. A yardstick that cannot place a limit gives the row no limit, so no
    share, and says why in "fault"."""
    ys = [] if listed == "none" else [float(x) for x in nums(listed)]
    fault = ""
    if int(count) != len(ys):
        fault = "says %s yardstick samples and lists %d" % (count, len(ys))
    elif not (ys and statistics.median(ys) > 0 and float(mac) > 0):
        fault = "its median yardstick sample or the MacBook's took no time, so no limit can be placed"
    if fault:
        return faulted(case, wall, fault)
    rec = figure(case, "%.3f" % (float(wall) / statistics.median(ys)), "%.3f" % (float(budget) / float(mac)))
    rec["mark"] = YARDSTICK
    return rec


def faulted(case, reading, fault):
    """A record with no limit, so no share, carrying why: shares exits 4 on a run holding one."""
    rec = figure(case, reading, "-")
    rec["fault"] = "%s: %s" % (case, fault)
    return rec


def other_suites(raw):
    """The records of a note another drafts gate suite prints (#4370); none when it is not one."""
    m = BUDGET_NOTE.search(raw.rstrip())
    if m:
        name = os.path.basename(m.group(1))
        case = "budget-" + (name[:-3] if name.endswith(".sh") else name)
        if m.group(4) is None:
            # A note from before #4991: wall seconds of the budget, read as they always were.
            return [figure(case, m.group(2), m.group(3))]
        return [budget_yardstick(case, *m.group(2, 3, 4, 5, 6))]
    m = BUDGET_ANY.search(raw)
    if m:
        name = os.path.basename(m.group(1) or "")
        case = "budget-" + (name[:-3] if name.endswith(".sh") else name) if name else "budget"
        return [faulted(case, "-", "this budget note cannot be read: ..." + raw.rstrip()[-160:])]
    m = LONG_NOTE.search(raw.rstrip())
    if m:
        return [figure("long-lines-outside", m.group(1), m.group(2)), figure("long-lines-binds", m.group(3), m.group(4))]
    return []


def records(text):
    """(the cost suites' cost lines, their two kinds of note, the other suites' notes): the records of one
    run's text, each in the order printed."""
    lines, notes, others = [], [], []
    for raw, recs in kept(text):
        if MARK in raw:
            lines.extend(recs)
        elif other_suites(raw):
            others.extend(recs)
        else:
            notes.extend(recs)
    return lines, notes, others


def run_records(text):
    """A run's records: the cost suites' cost lines, a note's row for each case no cost line shows
    (they carry the same readings), and every other suite's note either way."""
    lines, notes, others = records(text)
    shown = {r["case"] for r in lines}
    return lines + [r for r in notes if r["case"] not in shown] + others


def kept(text):
    """(line, its records) for each line of a run's text that holds a cost record, in order."""
    out = []
    for raw in text.splitlines():
        if MARK in raw:
            m = COST_LINE.match(raw.split(MARK, 1)[1].strip())
            if m:
                out.append((raw, [body_fields(*m.groups())]))
            continue
        recs = note_records(raw) + other_suites(raw)
        if recs:
            out.append((raw, recs))
    return out


def note_records(raw):
    """The records of one of the cost suites' two kinds of note; none when the line is neither."""
    m = COLD_NOTE.search(raw.rstrip())
    if m:
        return [body_fields("suite-cold", m.group(1), m.group(2))]
    m = COSTS_NOTE.search(raw.rstrip())
    if not m:
        return []
    entries = m.group(1)
    # Entries are separated by " | " since 2026-11-21, and a note of one case has none; only a note
    # without the new figures is the older kind, whose entries were separated by "; ".
    if " | " in entries or "; seconds per reading " in entries:
        parts = entries.split(" | ")
    else:
        parts = re.split(r"; (?=[a-z][a-z-]* [0-9])", entries)
    return [body_fields(*e.groups()) for e in (ENTRY.match(p.strip()) for p in parts) if e]


def row(run, r):
    dash = lambda v: v if v else "-"
    per, samples, spread = r["per"], r["samples"], r["spread"]
    return "\t".join((
        run, r["case"], dash(r["ceiling"]), r["least"],
        ", ".join(r["readings"]) if r["readings"] else "-",
        ", ".join(r["seconds"]) if r["seconds"] else "-",
        dash(r["unit"]),
        ", ".join(u + (" median" if kind == "median of" else "") for u, kind, _ in per) if per else "-",
        str(samples[0]) if samples else "-",
        spread[0] if spread else "-", spread[1] if spread else "-", spread[2] if spread else "-",
        "yes" if r["step"] else "no", "yes" if r["unfilled"] else "no"))


def rows(paths):
    print("\t".join(COLUMNS))
    status = 0
    for path in paths:
        try:
            with open(path, errors="replace") as f:
                text = f.read()
        except OSError as e:
            print("%s could not be read: %s" % (path, e), file=sys.stderr)
            status = 1
            continue
        found = run_records(text)
        if not found:
            print("%s holds no drafts gate cost line" % os.path.basename(path), file=sys.stderr)
            status = 1
        for r in found:
            print(row(os.path.basename(path), r))
    return status


def faults(r):
    """Why a record's verdict does not follow from its printed figures; empty when it does."""
    name = r["case"]
    missing = [w for w, k in (("seconds per reading", "seconds"), ("yardstick per reading", "per"),
                              ("yardstick samples", "samples"), ("yardstick spread", "spread"),
                              ("readings", "readings"), ("unit", "unit"), ("seconds", "spent"))
               if not r[k]]
    if missing:
        return ["%s: no %s" % (name, ", no ".join(missing))]
    out = []
    readings = [float(x) for x in r["readings"]]
    secs = [float(x) for x in r["seconds"]]
    per = [(float(u), int(n)) for u, _, n in r["per"]]
    kinds = {kind for _, kind, _ in r["per"]}
    count, ys = r["samples"]
    ys_f = [float(y) for y in ys]
    if not (len(readings) == len(secs) == len(per)):
        return ["%s: %d readings, %d seconds and %d yardsticks per reading" % (name, len(readings), len(secs), len(per))]
    if len(kinds) > 1:
        return ["%s: its readings are divided by the least sample and by the median both" % name]
    median = kinds == {"median of"}
    if count != len(ys):
        out.append("%s: says %d yardstick samples and lists %d" % (name, count, len(ys)))
    # The schedule cost.py keeps: 5 samples, then 2 after each judgement, and 2 more where the
    # seconds ran out and the line was judged again on the step clock.
    if median:
        # The whole run's median (#3406, picker 3.71): every reading over the median of every sample
        # the case took, so a figure divided by fewer is a provisional one the record must not hold.
        for i, (_, n) in enumerate(per):
            if n != len(ys):
                out.append("%s: reading %d was divided by the median of %d samples, and a median unit is of all %d the case took" % (name, i + 1, n, len(ys)))
    else:
        if per[0][1] not in (7, 9):
            out.append("%s: the first reading was divided by the least of %d samples, not of 7 (or 9 where the seconds ran out)" % (name, per[0][1]))
        for i in range(1, len(per)):
            if per[i][1] - per[i - 1][1] not in (2, 4):
                out.append("%s: reading %d was divided by the least of %d samples, %d after reading %d, not 2 (or 4)" % (name, i + 1, per[i][1], per[i][1] - per[i - 1][1], i))
        if per[-1][1] != len(ys):
            out.append("%s: the last reading used %d samples, and %d were taken" % (name, per[-1][1], len(ys)))
    for i, ((u, n), s, got) in enumerate(zip(per, secs, readings)):
        if median:
            want, of = "%.4f" % statistics.median(ys_f), "the median of the %d yardstick samples the case took" % len(ys_f)
        else:
            want, of = ("%.4f" % min(ys_f[:n]) if 0 < n <= len(ys_f) else "none"), "the least of the first %d yardstick samples" % n
        if "%.4f" % u != want:
            out.append("%s: reading %d was divided by %.4f, but %s is %s" % (name, i + 1, u, of, want))
        if u > 0 and abs(got - s / u) > 0.06 + 0.002 * got:
            out.append("%s: reading %d is %.1f units, but %.3f s over %.4f s is %.1f" % (name, i + 1, got, s, u, s / u))
    judged = float(r["least"])
    if abs(judged - min(readings)) > 0.05:
        out.append("%s: judged at %s, but the least reading is %.1f" % (name, r["least"], min(readings)))
    else:
        # Readings print to one decimal, so two can print alike; the judged figures are either one's.
        tied = [j for j in range(len(readings)) if readings[j] == min(readings)]
        if not any(abs(float(r["unit"]) - per[j][0]) <= 0.0006 and abs(float(r["spent"]) - secs[j]) <= 0.006 for j in tied):
            k = tied[0]
            out.append("%s: judged with %s s over a unit of %s s, which is not its least reading's %.3f s over %.4f s" % (name, r["spent"], r["unit"], secs[k], per[k][0]))
    want = ("%.4f" % min(ys_f), "%.4f" % statistics.median(ys_f), "%.4f" % max(ys_f))
    if tuple(r["spread"]) != want:
        out.append("%s: says the yardstick's least, median and greatest are %s, and its samples give %s" % (name, ", ".join(r["spread"]), ", ".join(want)))
    return out


def check(path):
    try:
        with open(path, errors="replace") as f:
            text = f.read()
    except OSError as e:
        print("%s could not be read: %s" % (path, e))
        return 1
    found, unread = [], []
    for n, raw in enumerate(text.splitlines(), 1):
        m = COST_LINE.match(raw.split(MARK, 1)[-1].strip())
        if m:
            found.append(body_fields(*m.groups()))
        elif raw.strip():
            # A cost log holds records only, so this is one whose shape is no longer read, and its
            # case would go unchecked if it were skipped.
            unread.append("line %d is not a cost record this check reads: %s" % (n, raw.strip()[:120]))
    if not found:
        print("%s holds no cost record, so nothing was checked" % path)
        return 1
    wrong = unread + [f for r in found for f in faults(r)]
    print("\n".join(wrong) if wrong else "ok")
    return 1 if wrong else 0


def verdicts(paths):
    """For each case held to a reference gate: its runs, those past that limit, those past the unit limit alone."""
    counts, status = {}, 0
    for path in paths:
        try:
            with open(path, errors="replace") as f:
                found = run_records(f.read())
        except OSError as e:
            print("%s could not be read: %s" % (path, e), file=sys.stderr)
            status = 1
            continue
        name = os.path.basename(path)
        if not found:
            print("%s holds no cost record, so its run is in no count" % name, file=sys.stderr)
            status = 1
            continue
        for r in found:
            m = re.search(r"; by the unit limit alone, " + NUM + r", (inside|past)", r["body"])
            if not m:
                continue
            if r["ceiling"] is None:
                print("%s: the %s record prints no ceiling, so it was skipped and is in no count" % (name, r["case"]), file=sys.stderr)
                status = 1
                continue
            c = counts.setdefault(r["case"], [0, 0, 0])
            c[0] += 1
            c[1] += float(r["least"]) > float(r["ceiling"])
            c[2] += m.group(1) == "past"
    if not counts:
        print("no run named holds a case held to a reference gate, so there is nothing to count", file=sys.stderr)
        return 1
    print("case\truns\tpast the reference gate's limit\tpast the unit limit alone")
    for case in sorted(counts):
        print("%s\t%d\t%d\t%d" % ((case,) + tuple(counts[case])))
    return status


def read_text(path):
    """A file's text, or None after saying on stderr why it could not be read."""
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except OSError as e:
        print("%s could not be read: %s" % (path, e), file=sys.stderr)
        return None


def keep(path):
    text = read_text(path)
    if text is None:
        return 2
    lines = [raw for raw, _ in kept(text)]
    if not lines:
        print("%s holds no drafts gate cost line" % os.path.basename(path), file=sys.stderr)
        return 3
    print("\n".join(lines))
    return 0


def run_shares(text, name):
    """{case: (share, held, mark)} for one run: its first reading over the limit that run was held
    to, and the mark of a budget row read against a yardstick (YARDSTICK), "" for any other row."""
    found = run_records(text)
    if not found:
        print("%s holds no drafts gate cost line" % name, file=sys.stderr)
        return None
    count = {}
    for r in found:
        count[r["case"]] = count.get(r["case"], 0) + 1
    out = {}
    for r in found:
        case = r["case"]
        if count[case] > 1:
            continue
        if r["unfilled"]:
            out[case] = ("unfilled", r["held"])
            continue
        if r.get("fault"):
            print("%s: %s, so it has no share" % (name, r["fault"]), file=sys.stderr)
            continue
        try:
            limit, first = float(r["ceiling"] or "x"), float((r["readings"] or ["x"])[0])
        except ValueError:
            continue
        if limit <= 0:
            continue
        out[case] = ("%.3f" % (first / limit), r["held"], r.get("mark", ""))
    for case in sorted(c for c in count if count[c] > 1):
        print("%s: %s: %d readings of it in one run where one is expected, so none was read" % (name, case, count[case]), file=sys.stderr)
    return out


def shares(path):
    text = read_text(path)
    if text is None:
        return 2
    got = run_shares(text, os.path.basename(path))
    if got is None:
        return 1
    for case in sorted(got):
        print("\t".join([case] + [f for f in got[case] if f]))
    # A record the reader could not place a limit for (#4991) fails the run's reading, so the walk
    # over main's runs names it rather than reading the run as one with a row fewer.
    return 4 if any(r.get("fault") for r in run_records(text)) else 0


def line(case, held):
    return ROW_LINES.get(case, LINE[held]) if held == "within" else LINE[held]


def judge_runs(runs, middles=None):
    """One (verdict, case, words, one figure) for each row of the runs, judged by THE ONE RULE above,
    and a row on WARN_ONLY then by what that says, so it never has a middle given to middles.

    runs: [(run name, {case: (share, held[, mark])})], newest first, the mark YARDSTICK where the
    share was read against one, a run with no row an empty dict. Only
    the newest WINDOW of them are read. middles, a list, is given (case, which way it is held, its
    middle share as printed, its line) for each row judged red or green."""
    runs = runs[:WINDOW]
    out, carried = [], {}
    for case in sorted({c for _, got in runs for c in got}):
        read, unfilled, passed, helds, marked = [], [], [], set(), 0
        for name, got in runs:
            if len(read) == RUNS:
                break
            if case not in got:
                # A run with no row at all is named once by whoever read it, not under each row.
                if got:
                    passed.append(name)
                continue
            helds.add(got[case][1])
            if got[case][0] == "unfilled":
                unfilled.append(name)
            else:
                read.append((name, got[case][0]))
                marked += len(got[case]) > 2 and got[case][2] == YARDSTICK
        over = "; passed over, having no reading of it: %s" % ", ".join(passed) if passed else ""
        over += "; its cache never filled, so what it printed was a reading of another case: %s" % ", ".join(unfilled) if unfilled else ""
        listed = ", ".join("%s %s" % r for r in read)
        carried[case] = (len(read) if case in WARN_ONLY and WARN_ONLY[case][0] is None else marked, len(read), listed, over)
        if len(helds) > 1:
            out.append(("unmeasured", case, "%s is held within its limit in some runs and past it in others, so it is not judged either way (%s)" % (case, listed), "%s held both ways" % case))
            continue
        held = helds.pop()
        if len(read) < RUNS:
            # Printed in enough runs, and short only where its cache was never filled: named as such,
            # not taken for a row the runs stopped printing, and never green.
            short = "unfilled" if len(read) + len(unfilled) >= RUNS else "unmeasured"
            out.append((short, case, "%s: only %d runs had a reading in the newest %d, fewer than the %d it needs (%s%s)" % (case, len(read), len(runs), RUNS, listed, over), "%s %d of %d runs" % (case, len(read), RUNS)))
            continue
        # The middle one, as printed: the verdict reads the figure the words give.
        mid = sorted(read, key=lambda r: float(r[1]))[(RUNS + 1) // 2 - 1][1]
        lim = line(case, held)
        if middles is not None and case not in WARN_ONLY:
            middles.append((case, held, mid, lim))
        if held == "within":
            bad, side = float(mid) > lim, "past its line of %.3f" % lim if float(mid) > lim else "at or under its line of %.3f" % lim
        else:
            bad, side = float(mid) < lim, "under its line of %.3f, a control held to read past its limit" % lim if float(mid) < lim else "at or over its line of %.3f, a control held to read past its limit" % lim
        out.append(("red" if bad else "green", case, "%s: the middle one of the last %d runs with a reading took %s of its limit, %s (newest first: %s%s)" % (case, RUNS, mid, side, listed, over), "%s %s (line %.3f)" % (case, mid, lim)))
    return [warned(v, carried[v[1]]) if v[1] in WARN_ONLY else v for v in out]


def warned(verdict, carried):
    """A WARN_ONLY row's verdict: ended once RUNS of the runs read carry what its line waits for, a
    verdict judge fails on as it does on red, and otherwise warn where the rule says red and watched
    where it says anything else."""
    kind, case, words, brief = verdict
    have, read, listed, over = carried
    what = WARN_ONLY[case][1]
    if have >= RUNS:
        return ("ended", case, "%s: its warn only has ended, since %d of the last %d runs with a reading of it carry %s, so its line can now be fitted from them: fit its line from those %d runs: the middle one of them plus 3.29 times 1.25 of one run's standard deviation over 3, the cold row's form, since %d runs make one window of %d and no spread between windows, put it in ROW_LINES and take the row out of WARN_ONLY in tools/gate-cost-rows.py, the line being Dan's to set (#4991). Newest first: %s%s"
                % (case, have, read, what, RUNS, RUNS, RUNS, listed, over), "%s warn only ended, %d runs carry %s" % (case, have, what))
    return ("warn" if kind == "red" else "watched", case, "%s is on warn only until %d runs of main carry %s, and %d of the last %d with a reading do, so it turns nothing red (#4991). %s"
            % (case, RUNS, what, have, read, words), "%s, warn only" % brief)


def shares_runs(path):
    """The runs a shares file holds, as judge_runs takes them, or None, said on stderr, where it
    cannot be read or holds a line that is not one of its own."""
    text = read_text(path)
    if text is None:
        return None
    runs, index = [], {}
    for raw in text.splitlines():
        f = raw.split("\t")
        if len(f) == 1 and raw.strip():
            if raw not in index:
                index[raw] = len(runs)
                runs.append((raw, {}))
            continue
        if (len(f) not in (4, 5) or f[3] not in LINE or not (re.fullmatch(NUM, f[2]) or f[2] == "unfilled")
                or (len(f) == 5 and f[4] != YARDSTICK)):
            if raw.strip():
                print("%s: a line that is not run, case, share and which way it is held: %s" % (path, raw[:200]), file=sys.stderr)
                return None
            continue
        if f[0] not in index:
            index[f[0]] = len(runs)
            runs.append((f[0], {}))
        runs[index[f[0]]][1][f[1]] = (f[2], f[3], f[4] if len(f) == 5 else "")
    return runs


def judge(path):
    runs = shares_runs(path)
    return 2 if runs is None else say(judge_runs(runs))


def room(path):
    runs = shares_runs(path)
    if runs is None:
        return 2
    middles = []
    judge_runs(runs, middles)
    for case, held, mid, lim in middles:
        mid_k, lim_k = round(float(mid) * 1000), round(lim * 1000)
        left = lim_k - mid_k if held == "within" else mid_k - lim_k
        if left * 100 >= ROOM_PERCENT * lim_k:
            continue
        who = case if held == "within" else "%s, a control held to read past its limit," % case
        side = ("under" if left >= 0 else "past") if held == "within" else ("over" if left >= 0 else "under")
        # The room is cut down to tenths of a percent in whole numbers, never rounded up, so a row
        # named for having under ROOM_PERCENT of room never prints ROOM_PERCENT itself.
        how = "has %.1f percent of room %s" % (1000 * left // lim_k / 10, side) if left >= 0 else "is %.1f percent %s" % (-100 * left / lim_k, side)
        print("%s %s its line of %.3f: the middle one of the last %d runs with a reading took %s of its limit" % (who, how, lim, RUNS, mid))
    return 0


def say(verdicts):
    for v in verdicts:
        print("\t".join(v))
    kinds = {v[0] for v in verdicts}
    return 0 if kinds and kinds <= {"green", "warn", "watched"} else 1


def margins(paths):
    runs, status = [], 0
    for path in paths:
        text = read_text(path)
        got = None if text is None else run_shares(text, os.path.basename(path))
        if got is None:
            status = 1
        runs.append((os.path.basename(path), got or {}))
    return say(judge_runs(runs)) or status


def main(argv):
    if len(argv) >= 2 and argv[0] == "rows":
        return rows(argv[1:])
    if len(argv) == 2 and argv[0] == "keep":
        return keep(argv[1])
    if len(argv) == 2 and argv[0] == "shares":
        return shares(argv[1])
    if len(argv) == 2 and argv[0] == "judge":
        return judge(argv[1])
    if len(argv) == 2 and argv[0] == "room":
        return room(argv[1])
    if len(argv) >= 2 and argv[0] == "margins":
        return margins(argv[1:])
    if argv == ["runs"]:
        print(RUNS)
        return 0
    if argv == ["window"]:
        print(WINDOW)
        return 0
    if len(argv) == 3 and argv[0] == "line" and argv[2] in LINE:
        print("%.3f" % line(argv[1], argv[2]))
        return 0
    if len(argv) >= 2 and argv[0] == "verdicts":
        return verdicts(argv[1:])
    if len(argv) == 2 and argv[0] == "check":
        return check(argv[1])
    print("usage: gate-cost-rows.py rows|check|verdicts|keep|shares|judge|room|margins|runs|window|line ...; see the docstring", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
