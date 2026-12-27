#!/usr/bin/env bash
# ci-cold-cost-streak.sh: say whether the drafts gate's cold cost case went unmeasured on main's
# last trees, every one of them (claude-config#3406).
#
#   STREAK_REPO=<owner/name> bash tools/ci-cold-cost-streak.sh
#
# The case is `bash tests/test-claude-sync.sh is judged within <its limit, in words>` in
# payload/hooks/test-slack-drafts-only-gate-cost-sync-suite.sh, and so is suite-live's, which judges the tree's own
# copy of that suite and starts the same way (#4870): a tree where either went unmeasured counts as
# the case unmeasured. The case reports unmeasured rather than failing in two
# cases: where every sample of it ran out of the gate's 11 seconds on the runner (Dan's decision of
# 2026-11-26, "3.60.1 Read it as unmeasured"), and where its reading was past its limit on a change
# that touched nothing the judgement read (#4054). An unmeasured part passes, so a real slowdown that
# made every judgement run out, or made main's own gate cost more than its limit, would read as
# green for ever (L557, L98). This reads, for each of main's newest
# commits, the run that proved its tree (the green-tree-<tree> record every full green run leaves,
# the same record tools/ci-reuse-green-tree.sh stands a reuse on, so a main push that reused a pull
# request run is read through that run), and that run's record of unmeasured parts (the
# part-unmeasured-<n> artifacts, one per part). It answers:
#
#   red         the newest STREAK readable trees all had the case unmeasured
#   green       at least one of them measured it (passed, as a red run leaves no green record)
#   unmeasured  fewer than STREAK trees in the newest LOOKBACK commits could be read
#
# A SECOND QUESTION, of the same trees (claude-config#3863, #4370): has any cost row of the drafts
# gate's suites run close to its limit across them. One run is held to each row's limit, with
# headroom for one run's scatter, so a steady rise smaller than that headroom passes run after run
# until one change crosses the limit and fails a pull request that did little to cause it. Each part
# hands back every cost line its log printed (the part-cost-rows-<n> artifact, the lines
# tools/gate-cost-rows.py keep picks out; the part-cold-cost-<n> artifact still carries the cold
# row alone, which is all a run from before #4370 has). Each line holds the run's readings and the
# limit that run was held to, so no copy of any row's rule lives here. tools/gate-cost-rows.py holds
# THE ONE RULE every row is judged by: each run's FIRST reading as a share of its limit, the middle
# share of the newest RUNS trees with a reading of that row, against the row's line (a margin of 20
# percent unless the row's own line was measured, #4619). A run the suite called unmeasured printed
# its step clock readings and is counted by them. It answers:
#
#   red         some row's middle share is past its line (under it, for a control held past)
#   green       every row's is within its line
#   unmeasured  some row had fewer than RUNS trees with a reading in main's newest WINDOW trees,
#               a row's cache went unfilled in too many of them, or none had any; a tree without
#               a row is passed over for it and named, never counted as a healthy run, and a tree
#               whose lines the reader failed on is
#               named apart, with what the reader said
#
# A row on warn only in tools/gate-cost-rows.py (#4991) decides none of these: it is named in the
# answer, a warning is printed in the step's log while its middle is past its line, and only a row
# whose warn only has ended (RUNS trees carrying what its line waits for) is red. Rows on warn only
# alone are unmeasured, never green.
#
# A THIRD QUESTION, of the same trees (claude-config#4523): have the runs waited too long for a
# runner. Each full run's fan in keeps its slowest job's wait, the job's started_at less its
# created_at in GitHub's jobs API (the runner-wait artifact, written by tools/ci-queue-wait.sh). This
# holds the middle one of main's newest WAIT_RUNS trees that kept one to WAIT_LIMIT seconds:
#
#   slow        the middle wait is over WAIT_LIMIT; the fan in warns, and never turns main red for it
#   green       it is at or under it
#   unmeasured  fewer than WAIT_RUNS trees in the newest WAIT_LOOKBACK commits kept a wait; a tree
#               with none, or with one that is not a whole number of seconds, is passed over and
#               named, never counted as a run that did not wait
#
# AND A COUNT OF THE SECOND QUESTION GOING UNANSWERED (claude-config#3863). After the
# walk, whatever became of it, the workflow runs
#
#   STREAK_RECORD=<file> bash tools/ci-cold-cost-streak.sh settle <the walk's stdout, in a file> <the walk's exit status>
#
# which prints the walk's six lines again with these changes. A green second answer becomes
# unmeasured when a row kept in STREAK_RECORD's rows-seen from an earlier push is in none of
# main's newest trees, and the rows this push judged are kept there for the next. Where the second
# answer is unmeasured it counts the pushes to main in a row that had no green or red second
# answer, from the count the push before left in STREAK_RECORD, and at DRIFT_UNANSWERED of them
# the second answer is red,
# saying the count, what this push found and what to read. A green or red answer puts the count
# back to nothing. A walk that exited non zero, was stopped by its clock or left no answer is
# unmeasured for all three questions, and only the second is counted toward red. The first question
# is never counted. An unmeasured runner wait, the third, says how many pushes in a row it has been
# unmeasured, kept in the same record, and never turns main red.
#
# Output: six lines on stdout for GITHUB_OUTPUT, cold-streak=<answer> and cold-streak-why=<one
# line naming the commits and runs it read>, then cost-drift=<answer> and cost-drift-why=<the
# same for the second question>, then runner-wait=<answer> and runner-wait-why=<the same for the
# third>, and a seventh, cost-rows-seen=<rows>, when the walk judged any row, which settle reads.
# Every step is explained on stderr, the job's log, where a row short of room against its line is
# named in a warning of its own (tools/gate-cost-rows.py room, #4970): a report no answer reads,
# and no line at all where every row has room. Exit
# 0 for every answer, in both modes; the workflow hands the walk's exit status to settle. It never
# judges a run by its conclusion alone: a tree is read only when its run handed back a record for
# every one of its parts.
#
# Input, from the environment:
#   STREAK_REPO    owner/name (github.repository)
#   STREAK_GH      the gh to call (default gh); the tests point it at a fake
#   STREAK_RECORD  settle only: the file holding the count the push before left, replaced with
#                  this push's; the workflow carries its folder from push to push in the cache
set -uo pipefail

# THE ONE SETTING (#3406). How many of main's trees in a row must have the case unmeasured before
# the cost trend alarm goes red. Measured on 2026-11-26 from about 50 pull request runs: a first judgement ran out
# of the seconds on 11 of them (0.22), and every sample ran out on 2 of the 8 whose logs were read.
# Taking 0.22 as the chance for any one tree, and the trees as independent, five in a row by bad
# luck alone is 0.22^5 = 0.0005, about one main push in 1,900; four is 0.0023 and six 0.0001. Slow
# runners come in spells, so the trees are not truly independent, which is why it is five and not
# three. A real slowdown that makes every judgement run out turns the alarm red within five trees.
STREAK=5
# How far back it looks for STREAK readable trees: a red run leaves no green record, and an
# expired or incomplete one is skipped, never read as measured.
LOOKBACK=$((STREAK * 4))
# THE SECOND CHECK'S RULE, how many runs it reads (RUNS), the newest trees a row is read from
# (WINDOW) and each row's line, live in tools/gate-cost-rows.py, with the measurements behind them,
# so the margin report a person runs over saved logs and this walk judge alike (#4370, #4619). This
# reads RUNS and WINDOW from it below. The walk reads at most WINDOW trees for the second check, and
# stops sooner once every row it has seen has RUNS readings. A walk cut off by the step's 150
# seconds loses the streak's answer with it, so a tree read for the second check alone downloads
# only its cost records, and only where its run lists one; the streak's trees download all of
# theirs. Measured on 2026-12-10 against main's real runs from the personal MacBook (load average
# 14 to 20 from backup and file indexing; no other walk or suite running), interleaved, three each:
# reading all 12 trees, each download carrying three more records as every run's will once it hands
# on its cost rows, 45.3, 43.9 and 46.8 s; the walk as it was before, reading 9 trees with all their
# records, 79.3, 88.7 and 82.9 s, which CI ran in 64 to 83 s on six pushes of 2026-12-09.
# THE SECOND CHECK'S COUNT OF UNANSWERED PUSHES (#3863, Dan's decision of 2026-11-29). How many pushes to main
# in a row may pass with no green or red second answer before the alarm goes red. Two things bound it.
# It must be more than the fill: after the check arrives, each push is honestly unmeasured until
# nine trees have a reading. Measured on 2026-12-01 by replaying this tool over the 109 pushes to
# main whose records GitHub still held, the check arriving at each in turn: of the 101 starts far
# enough from the record's end to reach a first answer, it came after 8 unmeasured pushes from 92,
# after 9 from 7 and after 10 from 2. Eight is every push reusing a pull request's run; each more is
# a push that ran the suites itself, whose reading arrives some 23 minutes later (10 of the 109).
# And it should be no more than it must, since readings that stop are seen this many pushes later,
# plus the trees of the window a row may lack (WINDOW less RUNS). Twenty is twice the longest
# fill measured, the room being for what that record does not hold (a red push leaves no reading,
# and none of the 109 was red), and at the 13 to 42 pushes a day main had that week it is half a
# day to a day and a half. Measure it again if RUNS or WINDOW (in tools/gate-cost-rows.py) changes (L316).
DRIFT_UNANSWERED=20
# THE THIRD CHECK'S SETTINGS (#4523). WAIT_LIMIT is a setting, not a measurement: the 60 seconds a
# job may wait that #4355 set as its limit, the same figure tools/ci-queue-wait.sh warns at. It is
# held by the middle of WAIT_RUNS runs, nine for the reason the second check reads nine (RUNS in
# tools/gate-cost-rows.py): five runs that waited move it and four cannot, so one short spell of
# runs overlapping another is not slow on its own. WAIT_BARE_MAX bounds the trees without a wait it
# downloads, so the walk does not grow while few runs have kept one.
WAIT_RUNS=9
WAIT_LIMIT=60
WAIT_LOOKBACK=$((WAIT_RUNS * 4))
WAIT_BARE_MAX=3
# The two steps of the parts job that keep a run's reading and hand it on, named to whoever reads
# an answer about trees without one. This tool's suite holds each to a step of the workflow.
KEEP_STEP="Keep this part's cost rows"
HAND_STEP="Hand this part's cost rows to the check over main's last runs"
# The fan in's step that hands a run's slowest runner wait on, named to whoever reads an answer
# about trees without one, and held to the workflow by this tool's suite as the two above are.
WAIT_HAND_STEP="Hand this run's slowest runner wait to the check over main's last runs"
# The reader of the suites' cost lines, which also holds the rule every row is judged by. This
# tool's suite holds it to a real note, and to a note it cannot open.
ROWS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gate-cost-rows.py"
# How the suite's line for this case starts, after run-all-tests takes the SUITE-PART-UNMEASURED
# off it, and the suite it is recorded under. tools/test-ci-cold-cost-streak.sh holds both equal to
# what payload/hooks/test-slack-drafts-only-gate-cost-sync-suite.sh prints.
SUITE="test-slack-drafts-only-gate-cost-sync-suite.sh"
SUITE_BEFORE_SPLIT="test-slack-drafts-only-gate.sh"
MARKER="#3406: bash tests/test-claude-sync.sh is judged within"

gh="${STREAK_GH:-gh}"
repo="${STREAK_REPO:-}"
# What an unanswered second check tells its reader to open, whatever stopped it.
READ_LOG="Read this step's log in the deal job."

streak=""; streak_why=""; drift=""; drift_why=""; rwait=""; rwait_why=""
# The rows the walk judged, for settle to keep beside its count; empty where it judged none.
rows_seen=""
finish(){ # prints every answer, each already set, and ends
  echo "Cold cost case on main: $streak. $streak_why" >&2
  echo "Drafts gate cost rows over main's last runs: $drift. $drift_why" >&2
  echo "Runner wait over main's last runs: $rwait. $rwait_why" >&2
  printf 'cold-streak=%s\ncold-streak-why=%s\ncost-drift=%s\ncost-drift-why=%s\nrunner-wait=%s\nrunner-wait-why=%s\n' \
    "$streak" "$(printf '%s' "$streak_why" | tr '\n' ' ')" "$drift" "$(printf '%s' "$drift_why" | tr '\n' ' ')" \
    "$rwait" "$(printf '%s' "$rwait_why" | tr '\n' ' ')"
  [ -z "$rows_seen" ] || printf 'cost-rows-seen=%s\n' "$rows_seen"
  exit 0
}
neither(){ # neither <why>: main's history could not be read, so no question has an answer
  streak=unmeasured; streak_why="$1"; drift=unmeasured; drift_why="$1 $READ_LOG"
  rwait=unmeasured; rwait_why="$1 $READ_LOG"
  finish
}

# settle <the walk's answers> <the walk's exit status>: count the pushes on which the second check
# gave no green or red answer, and at DRIFT_UNANSWERED of them in a row answer red in its place.
# The walk's own answers pass through as they were given. A walk that exited non zero, was stopped
# by its clock, or left no answer is unmeasured for all three questions, in words of its own, and the
# second is counted like any other unanswered push. It asks GitHub nothing, so nothing it does can be stopped
# by the clock that stops the walk.
settle(){
  local walk="$1" rc="$2" record="${STREAK_RECORD:-}" gone="" kept="" before=0 now=0 n="" started=""
  local seen_before="" seen_now="" carried="" vanished="" n_vanished=0
  val(){ sed -n "s/^$1=//p" "$walk" 2> /dev/null | sed -n 1p; }
  streak="$(val cold-streak)"; streak_why="$(val cold-streak-why)"
  drift="$(val cost-drift)"; drift_why="$(val cost-drift-why)"
  if ! [[ "$rc" =~ ^[0-9]+$ ]]; then gone="the walk over main's recent runs ended in a way this tool was not told (its exit status was given as '$rc')"
  elif [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then gone="the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit $rc)"
  elif [ "$rc" -ne 0 ]; then gone="the walk over main's recent runs itself exited $rc"
  else
    case "$streak" in green|red|unmeasured) ;; *) gone="the walk over main's recent runs exited 0 and left no answer this tool can read" ;; esac
    case "$drift" in green|red|unmeasured) ;; *) gone="the walk over main's recent runs exited 0 and left no answer this tool can read" ;; esac
  fi
  rwait="$(val runner-wait)"; rwait_why="$(val runner-wait-why)"
  if [ -n "$gone" ]; then
    streak=unmeasured; streak_why="$gone, so they were not read."
    drift=unmeasured; drift_why="$gone, so they were not read. $READ_LOG"
    rwait=unmeasured; rwait_why="$gone, so they were not read. $READ_LOG"
  fi
  # A walk that left only the runner wait unanswered leaves the others as given. An unmeasured runner
  # wait turns nothing red, so a reader of its record that broke would only ever warn; the warning
  # therefore says how many pushes in a row it has gone unmeasured.
  case "$rwait" in green|slow|unmeasured) ;; *) rwait=unmeasured; rwait_why="the walk over main's recent runs exited 0 and left no runner wait answer this tool can read, so it was not read. $READ_LOG" ;; esac
  local wn="" wbefore=0 wnow=0
  if [ -n "$record" ] && [ -e "$record" ]; then
    [ ! -f "$record" ] || n="$(sed -n 's/^unanswered-in-a-row=//p' "$record" 2> /dev/null | sed -n 1p)"
    if [[ "$n" =~ ^[0-9]{1,6}$ ]]; then before=$((10#$n)); kept=yes; else kept=unreadable; fi
    [ ! -f "$record" ] || seen_before="$(sed -n 's/^rows-seen=//p' "$record" 2> /dev/null | sed -n 1p)"
    [ ! -f "$record" ] || wn="$(sed -n 's/^wait-unmeasured-in-a-row=//p' "$record" 2> /dev/null | sed -n 1p)"
    [[ "$wn" =~ ^[0-9]{1,6}$ ]] && wbefore=$((10#$wn))
  fi
  if [ "$rwait" = unmeasured ]; then
    wnow=$((wbefore + 1))
    rwait_why="$rwait_why That is $wnow push(es) to main in a row with no green or slow runner wait answer."
  fi
  # A ROW THAT STOPS BEING PRINTED. The walk reads a row from main's newest trees alone, so a row
  # missing from enough of them is in none, and the walk answers on the rows left. The rows each
  # push judged are kept beside the count, and a row kept from an earlier push that the walk judged
  # nothing of now is held unmeasured, never green, on every push until it is back or the kept
  # record is deleted. A walk that judged no row at all says nothing of which rows there are, so
  # the rows kept before are kept as they were.
  carried="$seen_before"
  if [ -z "$gone" ] && grep -q '^cost-rows-seen=' "$walk" 2> /dev/null; then
    seen_now="$(val cost-rows-seen)"
    vanished="$(tr ',' '\n' <<< "$seen_before" | grep . | grep -vxF -f <(tr ',' '\n' <<< "$seen_now" | grep .) | sort -u | paste -s -d, -)"
    carried="$(printf '%s\n%s\n' "$seen_now" "$vanished" | tr ',' '\n' | grep . | sort -u | paste -s -d, -)"
  fi
  if [ -n "$vanished" ]; then
    n_vanished="$(tr ',' '\n' <<< "$vanished" | grep -c .)"
    gone_rows="$n_vanished of the drafts gate's cost rows $([ "$n_vanished" -eq 1 ] && echo was || echo were) read on an earlier push to main and $([ "$n_vanished" -eq 1 ] && echo is || echo are) in none of main's newest trees now: ${vanished//,/, }. Whether $([ "$n_vanished" -eq 1 ] && echo it has || echo they have) run close to $([ "$n_vanished" -eq 1 ] && echo its || echo their) limit is not known, so this check gives no green answer until $([ "$n_vanished" -eq 1 ] && echo it is || echo they are) read again. If a row was taken out of the suites on purpose, delete the Actions caches named claude-config-cold-drift-main-* and it is let go (#4370)."
    case "$drift" in
      green) drift=unmeasured; drift_why="$gone_rows The rows read: $drift_why" ;;
      *) drift_why="$drift_why $gone_rows" ;;
    esac
  fi
  if [ "$drift" = unmeasured ]; then
    now=$((before + 1))
    case "$kept" in
      "") started=" Nothing was kept from an earlier push, so the count starts here." ;;
      unreadable) started=" What the push before kept could not be read as a count, so the count starts here." ;;
    esac
  fi
  # The count is kept before the answer is worded, so an answer can say when it was not kept.
  if [ -z "$record" ]; then
    [ "$now" -eq 0 ] || started="$started This count could not be kept for the next push (the workflow named no record to keep it in), so the next push starts it again."
  elif [ -d "$record" ] || ! { printf 'unanswered-in-a-row=%s\nanswer=%s\nrows-seen=%s\nwait-unmeasured-in-a-row=%s\n' "$now" "$drift" "$carried" "$wnow" > "$record.new" && mv -f "$record.new" "$record"; } 2> /dev/null; then
    echo "The count of unanswered pushes ($now) could not be written to $record." >&2
    [ "$now" -eq 0 ] || started="$started This count could not be kept for the next push ($record could not be written), so the next push starts it again."
  fi
  if [ "$now" -ge "$DRIFT_UNANSWERED" ]; then
    drift=red
    drift_why="this check has given no green or red answer on $now pushes to main in a row, and at $DRIFT_UNANSWERED the cost trend alarm turns red: while it gives none, a steady rise in a drafts gate cost row is seen by nothing (#3863, #4370).$started On this push: $drift_why"
  elif [ "$now" -gt 0 ]; then
    drift_why="$drift_why That is $now push(es) to main in a row with no green or red answer from this check; the cost trend alarm turns red at $DRIFT_UNANSWERED.$started"
  fi
  finish
}
case "${1:-}" in
  settle) settle "${2:-}" "${3:-}" ;;
esac
[ -n "$repo" ] || neither "no repository was named, so main's history was not read."
command -v jq > /dev/null 2>&1 || neither "jq is not installed, so GitHub's answers could not be read."

# Without its reader no run's lines can be read, which is said once, in words, and not once per tree.
reader_missing=""
command -v python3 > /dev/null 2>&1 || reader_missing="python3 is not installed"
[ -f "$ROWS" ] || reader_missing="${reader_missing:+$reader_missing and }tools/gate-cost-rows.py is not beside this tool"
# How many runs the rule reads and the newest trees it reads them from, from the reader that holds
# it, and four commits for each run.
DRIFT_RUNS=0; DRIFT_WINDOW=0
if [ -z "$reader_missing" ]; then
  DRIFT_RUNS="$(python3 -B "$ROWS" runs 2> /dev/null)"
  DRIFT_WINDOW="$(python3 -B "$ROWS" window 2> /dev/null)"
  if ! [[ "$DRIFT_RUNS" =~ ^[1-9][0-9]?$ ]]; then
    reader_missing="tools/gate-cost-rows.py did not say how many runs its rule reads (it said '${DRIFT_RUNS:0:80}')"; DRIFT_RUNS=0
  elif ! [[ "$DRIFT_WINDOW" =~ ^[1-9][0-9]?$ ]] || [ "$DRIFT_WINDOW" -lt "$DRIFT_RUNS" ]; then
    reader_missing="tools/gate-cost-rows.py did not say how many trees its rule reads a row from, at least its $DRIFT_RUNS runs (it said '${DRIFT_WINDOW:0:80}')"; DRIFT_RUNS=0
  fi
fi
DRIFT_LOOKBACK=$((DRIFT_RUNS * 4))
[ "$DRIFT_LOOKBACK" -ge "$LOOKBACK" ] || DRIFT_LOOKBACK=$LOOKBACK

walk_lookback="$DRIFT_LOOKBACK"
[ "$WAIT_LOOKBACK" -le "$walk_lookback" ] || walk_lookback="$WAIT_LOOKBACK"
commits="$("$gh" api "repos/$repo/commits?sha=main&per_page=$walk_lookback" 2> /dev/null)" \
  || neither "could not list main's commits (the commits API call failed)."
pairs="$(jq -r '.[] | "\(.sha) \(.commit.tree.sha)"' <<< "$commits" 2> /dev/null)" \
  || neither "could not read the commits API's answer."
[ -n "$pairs" ] || neither "the commits API listed no commit on main."

dl_root="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cold-streak.XXXXXXXX")" || neither "could not make a folder to download records into."
trap 'rm -rf "$dl_root"' EXIT
# Every row of every tree read, newest tree first: "<tree> (run <id>)", case, share, which way held,
# and the mark "yardstick" on a budget row read against one (#4991); a tree read with no row is its name alone, one of the window's trees all the same.
SHARES="$dl_root/shares.tsv"
: > "$SHARES"

# tree_rows <a run's downloaded records>: each row's share of its limit, as the reader gives it
# ("case<TAB>share<TAB>within|past", with a fourth field "yardstick" on a budget row read against
# one, #4991); nothing where the run handed back no row with a reading and a
# limit; or a line starting "reader failed" where the reader could not do its work, which is its
# own cause and never a tree without a reading. A run from before #4370 handed back its cold line
# alone, and a later one hands it back twice, once in each record, so the same line is read once.
tree_rows(){
  local notes="$1/cost-notes.txt" err="$1/cost-reader.err" out rc
  find "$1" \( -name cost-rows.txt -o -name cold-cost.txt \) -type f -exec cat {} + 2> /dev/null | awk '!seen[$0]++' > "$notes" 2> /dev/null
  [ -s "$notes" ] || { echo "    no part of it handed back a cost row." >&2; return 0; }
  out="$(python3 -B "$ROWS" shares "$notes" 2> "$err")"; rc=$?
  # Lines holding no row are the one thing the reader exits non zero on in words of its own.
  if [ "$rc" -ne 0 ] && ! grep -q 'holds no drafts gate cost line' "$err"; then
    echo "    its cost lines could not be read: the reader exited $rc: $(tr '\n' ' ' < "$err" | cut -c1-300)" >&2
    printf 'reader failed: it exited %s, %s\n' "$rc" "$(grep . "$err" | tail -n 1 | cut -c1-300)"
    return 0
  fi
  [ ! -s "$err" ] || echo "    $(tr '\n' ' ' < "$err" | cut -c1-300)" >&2
  [ -n "$out" ] || { echo "    no row of it had a reading and a limit." >&2; return 0; }
  printf '%s\n' "$out"
}

# The streak reads the newest LOOKBACK commits and stops at its answer; the walk goes on, as far as
# the larger of DRIFT_LOOKBACK and WAIT_LOOKBACK, until the second and third questions have their runs (wait_open says the third
# still needs more). read_n and skipped are the streak's own.
read_n=0; skipped=0; seen=""; trees=" "; idx=0
n_ran_out=0; n_untouched=0; n_other=0
with_rows=0; bare=0; bare_names=""; unread=0
# Trees whose lines the reader failed on: downloaded like a tree without a reading, and counted
# toward the same bound, but named apart with what the reader said.
broken=0; broken_names=""; broken_why=""
# The third question's own: the waits read, the trees that kept none, and those whose kept wait was
# not a whole number of seconds, which are passed over like a tree without one and named apart.
waits=""; wait_n=0; wait_names=""; wbare=0; wbare_names=""; wbad=0; wbad_names=""
streak_open(){ [ -z "$streak" ] && [ "$idx" -le "$LOOKBACK" ]; }
# The walk goes on while fewer than DRIFT_WINDOW trees were read and some row seen has fewer than
# DRIFT_RUNS readings, or no row has been seen yet. An unfilled row is no reading.
drift_open(){
  [ -z "$reader_missing" ] || return 1
  awk -F'\t' -v runs="$DRIFT_RUNS" -v window="$DRIFT_WINDOW" '
    !($1 in tree) { tree[$1] = 1; t++ }
    NF >= 4 { if (!($2 in n)) { n[$2] = 0; rows++ } if ($3 != "unfilled") n[$2]++ }
    END {
      if (t >= window) exit 1
      if (rows == 0) exit 0
      for (c in n) if (n[c] < runs) exit 0
      exit 1
    }' "$SHARES"
}
# drift_tree: read the rows of the tree just downloaded into $d, for the second check.
drift_tree(){
  local got
  got="$(tree_rows "$d")"
  case "$got" in
    "reader failed: "*) broken=$((broken + 1)); broken_names="$broken_names, $short"; broken_why="${got#reader failed: }"; printf '%s\n' "$short (run $run_id)" >> "$SHARES" ;;
    "") bare=$((bare + 1)); bare_names="$bare_names, $short"; printf '%s\n' "$short (run $run_id)" >> "$SHARES" ;;
    *)
      echo "  $short: in run $run_id its rows' first readings took, of their limits: $(awk -F'\t' '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }' <<< "$got")." >&2
      with_rows=$((with_rows + 1))
      awk -F'\t' -v t="$short (run $run_id)" '{ print t "\t" $0 }' <<< "$got" >> "$SHARES" ;;
  esac
}
wait_open(){ [ "$idx" -le "$WAIT_LOOKBACK" ] && [ "$wait_n" -lt "$WAIT_RUNS" ] && [ "$((wbare + wbad))" -le "$WAIT_BARE_MAX" ]; }
# wait_tree: read the slowest runner wait of the tree just downloaded into $d, for the third check.
wait_tree(){
  local wfile w=""
  wfile="$(find "$d" -name runner-wait.txt -type f | sed -n 1p)"
  [ -z "$wfile" ] || w="$(sed -n 's/^slowest-wait=//p' "$wfile" 2> /dev/null | sed -n 1p)"
  if [[ "$w" =~ ^[0-9]{1,7}$ ]]; then
    w=$((10#$w))
    echo "  $short: its slowest job waited ${w}s for a runner in run $run_id." >&2
    wait_n=$((wait_n + 1)); waits="$waits$w"$'\n'; wait_names="$wait_names, $short (run $run_id) ${w}s"
  elif [ -n "$wfile" ]; then
    echo "  $short: run $run_id kept a wait that is not a whole number of seconds: ${w:0:40}" >&2
    wbad=$((wbad + 1)); wbad_names="$wbad_names, $short"
  else
    echo "  $short: run $run_id kept no runner wait." >&2
    wbare=$((wbare + 1)); wbare_names="$wbare_names, $short"
  fi
}
skip(){ # skip <why>: this commit's tree could not be read, for either question
  echo "  $short: skipped, $1" >&2
  unread=$((unread + 1))
  if streak_open; then skipped=$((skipped + 1)); fi
}
while read -r sha tree; do
  [ -n "$sha" ] || continue
  idx=$((idx + 1))
  if ! streak_open && ! drift_open && ! wait_open; then break; fi
  short="${sha:0:10}"
  # Two commits holding one tree (a revert and its reapply, an empty commit) were proved by one run,
  # so the tree is read once: counted twice it would stand for two trees of the streak.
  case "$trees" in *" $tree "*) skip "its tree was read already for a newer commit."; continue ;; esac
  trees="$trees$tree "
  arts="$("$gh" api "repos/$repo/actions/artifacts?name=green-tree-$tree&per_page=20" 2> /dev/null)" \
    || { skip "the search for its tree's green record failed."; continue; }
  run_id="$(jq -r '[.artifacts[] | select(.expired == false)] | sort_by(.created_at) | reverse | .[0].workflow_run.id // empty' <<< "$arts" 2> /dev/null)"
  [[ "$run_id" =~ ^[0-9]+$ ]] \
    || { skip "no live green record of its tree (its run failed, is still running, or the record expired)."; continue; }
  d="$dl_root/$run_id"
  mkdir -p "$d"
  if ! streak_open; then
    # Read for the second and third checks alone: the records each still open check needs, where
    # its run lists any, and nothing else.
    want_drift=""; want_wait=""
    ! drift_open || want_drift=yes
    ! wait_open || want_wait=yes
    listed="$("$gh" api "repos/$repo/actions/runs/$run_id/artifacts?per_page=100" 2> /dev/null | jq -r '[.artifacts[] | select(.expired == false) | .name] | "\(map(select(startswith("part-cost-rows-") or startswith("part-cold-cost-"))) | length) \(map(select(. == "runner-wait")) | length)"' 2> /dev/null)"
    costs="${listed%% *}"; kept_wait="${listed##* }"
    [[ "$listed" =~ ^[0-9]+\ [0-9]+$ ]] || { skip "run $run_id's list of records could not be read."; continue; }
    pats=()
    [ -z "$want_drift" ] || [ "$costs" -eq 0 ] || pats+=(-p 'part-cold-cost-*' -p 'part-cost-rows-*')
    [ -z "$want_wait" ] || [ "$kept_wait" -eq 0 ] || pats+=(-p 'runner-wait')
    if [ "${#pats[@]}" -gt 0 ]; then
      "$gh" run download "$run_id" -R "$repo" "${pats[@]}" -D "$d" > /dev/null 2>&1 \
        || { skip "run $run_id's records could not be downloaded."; continue; }
    fi
    [ -z "$want_drift" ] || drift_tree
    [ -z "$want_wait" ] || wait_tree
    continue
  fi
  parts="$("$gh" api "repos/$repo/actions/runs/$run_id/jobs?per_page=100" 2> /dev/null | jq -r '[.jobs[] | select(.name | startswith("suites part"))] | length' 2> /dev/null)"
  recs="$("$gh" api "repos/$repo/actions/runs/$run_id/artifacts?per_page=100" 2> /dev/null | jq -r '[.artifacts[] | select(.expired == false) | select(.name | startswith("part-unmeasured-")) | .name] | unique | length' 2> /dev/null)"
  if ! [[ "$parts" =~ ^[0-9]+$ ]] || ! [[ "$recs" =~ ^[0-9]+$ ]] || [ "$parts" -eq 0 ] || [ "$recs" -ne "$parts" ]; then
    skip "run $run_id handed back ${recs:-no} record(s) of unmeasured parts for ${parts:-an unknown number of} part(s)."
    continue
  fi
  "$gh" run download "$run_id" -R "$repo" -p 'part-unmeasured-*' -p 'part-cold-cost-*' -p 'part-cost-rows-*' -p 'runner-wait' -D "$d" > /dev/null 2>&1 \
    || { skip "run $run_id's records could not be downloaded."; continue; }
  got="$(find "$d" -name unmeasured.tsv -type f | grep -c . || true)"
  [ "${got:-0}" -eq "$parts" ] \
    || { skip "run $run_id's download held ${got:-0} record(s) for $parts part(s)."; continue; }
  if streak_open; then
    read_n=$((read_n + 1))
    # Each line starting with the MARKER names its cause, and the red names every cause a tree's
    # lines gave: every sample ran out of the gate's seconds (#3406), or the reading was past its
    # share over the reference gate on a change that touched nothing the judgement read (#4054).
    # The cold case and this tree's own copy of the suite (suite-live, #4870) both start with the
    # MARKER, so a tree can hold lines of both causes, and it is counted under each it gave, once.
    kind="$(find "$d" -name unmeasured.tsv -type f -exec cat {} + | awk -F'\t' -v s="$SUITE" -v b="$SUITE_BEFORE_SPLIT" -v m="$MARKER" '
      ($1 == s || $1 == b) && index(substr($0, length($1) + 2), m) == 1 {
        k = index($0, "this change touches nothing this judgement read") ? "untouched" : (index($0, "every judgement of this case ran out of the gate") ? "ran-out" : "other")
        if (!(k in seen)) { seen[k] = 1; out = out (out == "" ? "" : " ") k }
      }
      END { if (out != "") print out }')"
    if [ -n "$kind" ]; then
      echo "  $short: unmeasured in run $run_id." >&2
      seen="$seen $short (run $run_id)"
      for cause in $kind; do
        case "$cause" in
          ran-out) n_ran_out=$((n_ran_out + 1)) ;;
          untouched) n_untouched=$((n_untouched + 1)) ;;
          *) n_other=$((n_other + 1)) ;;
        esac
      done
      if [ "$read_n" -ge "$STREAK" ]; then
        streak=red
        streak_why="it was unmeasured on each of main's last $STREAK readable trees:$seen."
        [ "$n_ran_out" -eq 0 ] || streak_why="$streak_why On $n_ran_out of them every sample ran out of the gate's seconds, so whether the gate has grown past its limit is not known there; read its step clock readings in those runs' logs (#3406)."
        [ "$n_untouched" -eq 0 ] || streak_why="$streak_why On $n_untouched of them the reading was past its limit on a change that touched nothing the judgement read, so the gate main already holds costs more than its share over the reference gate allows on the copy of the suite both judge, whichever change is judged; only the gate's own code moves that reading, so cut what the gate costs, or have a later reference commit named (#4054, #4870)."
        [ "$n_other" -eq 0 ] || streak_why="$streak_why On $n_other of them the line gave a reason this tool does not know; read it in those runs' records of unmeasured parts."
      fi
    else
      streak=green
      streak_why="main's commit $short, run $run_id, measured it, with $((read_n - 1)) unmeasured tree(s) newer than it${seen:+:$seen}."
    fi
  fi
  ! drift_open || drift_tree
  ! wait_open || wait_tree
done <<< "$pairs"

if [ -z "$streak" ]; then
  streak=unmeasured
  streak_why="only $read_n of main's newest $LOOKBACK commits had a readable record ($skipped skipped), fewer than the $STREAK it needs, so whether it has gone unmeasured $STREAK times in a row is not known."
fi
# What each answer says of the trees the reader failed on. Each is a line of its own because an
# apostrophe inside a ${ } opens a quote to payload/hooks/lib/shell-words.py, which reads this
# file's commands for the gates, and nothing after it is then read as written.
broken_passed=""; broken_few=""
if [ "$broken" -gt 0 ]; then
  broken_passed=" Passed over, the reader having failed on its lines ($broken_why): ${broken_names#, }."
  broken_few=", and on $broken the reader failed on its lines (${broken_names#, }: $broken_why)"
fi
passed_over="${bare_names:+ Passed over, having no row: ${bare_names#, }.}$broken_passed"
stopped=""
[ "$unread" -eq 0 ] || stopped=", and $unread more could not be read at all"
# What to open for each kind of tree it named, each a line of its own for the reason given above.
drift_read=""
[ "$bare" -eq 0 ] || drift_read=" For a tree without one, read the steps \"$KEEP_STEP\" and \"$HAND_STEP\" in the parts of the run that proved it."
[ "$broken" -eq 0 ] || drift_read="$drift_read For a tree the reader failed on, read its run's part-cost-rows record against tools/gate-cost-rows.py."
drift_read="$drift_read This step's log in the deal job names every commit it read or passed over, and why."
verdicts=""; judged=0
if [ -z "$reader_missing" ] && [ "$with_rows" -gt 0 ]; then
  verdicts="$(python3 -B "$ROWS" judge "$SHARES" 2> "$dl_root/judge.err")"; judged=$?
  [ "$judged" -gt 1 ] || rows_seen="$(awk -F'\t' 'NF >= 2 { print $2 }' <<< "$verdicts" | sort -u | paste -s -d, -)"
  echo "Each row of the drafts gate's cost, by the rule in tools/gate-cost-rows.py:" >&2
  awk -F'\t' '{ print "  " $1 ": " $3 }' <<< "$verdicts" >&2
  # A row short of room against its line is named before it passes the line, in a warning of its
  # own in this step's log (#4970). It is a report: neither answer and no exit code reads it, and
  # where every row has room nothing is printed. A reader that fails is said, so that silence
  # only ever means room.
  if [ "$judged" -le 1 ]; then
    tight="$(python3 -B "$ROWS" room "$SHARES" 2> "$dl_root/room.err")"; roomed=$?
    if [ "$roomed" -ne 0 ]; then
      echo "::warning title=Drafts gate cost rows short of room not read::tools/gate-cost-rows.py room exited $roomed, saying: $(tr '\n' ' ' < "$dl_root/room.err" | cut -c1-300), so whether a row is short of room over main's last runs is not known." >&2
    elif [ -n "$tight" ]; then
      echo "::warning title=Drafts gate cost rows short of room::Over main's last runs: $(awk '{ printf "%s%s", (n++ ? "; " : ""), $0 }' <<< "$tight"). Move what the row costs away from its line (a control's up, any other row's down) before its middle crosses it and the cost trend alarm turns red; its line, in tools/gate-cost-rows.py, is one only Dan moves." >&2
    fi
  fi
  # A row on warn only past its line (#4991) is said here, a warning a line, and turns nothing red.
  awk -F'\t' '$1 == "warn" { print "::warning title=Drafts gate cost row on warn only past its line::" $3 }' <<< "$verdicts" >&2
fi
# words <verdict>: what the reader said of each row given that verdict; brief <verdict>: one figure each.
words(){ awk -F'\t' -v v="$1" '$1 == v { printf "%s%s", (n++ ? "; " : ""), $3 }' <<< "$verdicts"; }
brief(){ awk -F'\t' -v v="$1" '$1 == v { printf "%s%s", (n++ ? ", " : ""), $4 }' <<< "$verdicts"; }
rows_of(){ awk -F'\t' -v v="$1" '$1 == v { n++ } END { print n + 0 }' <<< "$verdicts"; }
if [ -n "$reader_missing" ]; then
  drift=unmeasured
  drift_why="$reader_missing, so no run's cost rows could be read and whether any has run close to its limit across main's last runs is not known. The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."
elif [ "$with_rows" -eq 0 ]; then
  drift=unmeasured
  drift_why="none of main's newest $DRIFT_LOOKBACK commits had a drafts gate cost row with a reading ($bare without one${bare_names:+: ${bare_names#, }})$broken_few$stopped, so whether any row has run close to its limit across them is not known.$drift_read"
elif [ "$judged" -gt 1 ] || [ -z "$verdicts" ]; then
  drift=unmeasured
  drift_why="the rule could not be applied to the rows read: tools/gate-cost-rows.py judge exited $judged, saying: $(tr '\n' ' ' < "$dl_root/judge.err" | cut -c1-300). $READ_LOG"
else
  n_red="$(rows_of red)"; n_ended="$(rows_of ended)"; n_few="$(rows_of unmeasured)"; n_green="$(rows_of green)"; others=""
  n_unfilled="$(rows_of unfilled)"; unfilled=""
  # Rows on warn only (#4991) are named in every answer and decide none of them.
  n_warned=$(( $(rows_of warn) + $(rows_of watched) )); warned=""
  [ "$n_warned" -eq 0 ] || warned=" On warn only, turning nothing red until their line is fitted (#4991): $(awk -F'\t' '$1 == "warn" || $1 == "watched" { printf "%s%s", (n++ ? ", " : ""), $4 }' <<< "$verdicts")."
  [ "$n_unfilled" -eq 0 ] || unfilled=" Not judged, its cache never filled in too many of those runs: $(brief unfilled)."
  if [ "$n_red" -gt 0 ] || [ "$n_ended" -gt 0 ]; then
    drift=red
    [ "$n_few" -eq 0 ] || others=" Too few runs to judge: $(brief unmeasured)."
    others="$others$unfilled"
    [ "$n_green" -eq 0 ] || others="$others Within their line: $(brief green)."
    # suite-live fails no run alone (#4870), so of it the red says only where to cut, and the
    # sentence about a pull request failing is said of the other rows red beside it.
    held_red="$(awk -F'\t' '$1 == "red" && $2 != "suite-live" { n++ } END { print n + 0 }' <<< "$verdicts")"
    advice=""
    [ "$held_red" -eq 0 ] || advice=" One run passes alone up to its limit, so every one of these runs can be green; together they say the row has grown dearer and stayed so, and the next change to add to it fails a pull request that did little to cause it (#3863, #4370)."
    live_red="$(awk -F'\t' '$1 == "red" && $2 == "suite-live" { n++ } END { print n + 0 }' <<< "$verdicts")"
    [ "$live_red" -eq 0 ] || advice="$advice suite-live judges this tree's own copy of the claude-sync suite, and no single run fails on it, so this is where its cost growing is seen: cut what judging the suite costs, in the suite or in the gate (#4870)."
    # A row on warn only whose warn only ended (#4991) is red for its unfitted line, never for running
    # close to its limit, so it is counted and worded apart.
    ended=""
    [ "$n_ended" -eq 0 ] || ended="$n_ended of the drafts gate's cost rows has ended its warn only, so its line is to be fitted before the cost trend alarm clears. $(words ended)."
    if [ "$n_red" -gt 0 ]; then
      drift_why="$n_red of the drafts gate's cost rows ran close to their limit over main's last runs. $(words red).$passed_over$advice${ended:+ $ended}"
    else
      drift_why="$ended$passed_over"
    fi
    drift_why="$drift_why$others$warned"
  elif [ "$n_few" -gt 0 ]; then
    drift=unmeasured
    [ "$n_green" -eq 0 ] || others=" Within their line: $(brief green)."
    drift_why="$n_few of the drafts gate's cost rows had fewer than the $DRIFT_RUNS runs with a reading it needs in main's newest $DRIFT_WINDOW trees it could read$broken_few$stopped, so whether they have run close to their limit is not known. $(words unmeasured).$passed_over$others$unfilled$warned$drift_read"
  elif [ "$n_unfilled" -gt 0 ]; then
    # Unmeasured, never green: settle counts the push, and nothing else watches a cache that stays
    # unfilled (the streak reads the cold row, which was measured on those runs).
    drift=unmeasured
    [ "$n_green" -eq 0 ] || others=" Within their line: $(brief green)."
    drift_why="$n_unfilled of the drafts gate's cost rows had its cache go unfilled in too many of main's newest $DRIFT_WINDOW trees it could read, so what it printed there was a reading of another case and whether it has run close to its limit is not known. $(words unfilled).$passed_over$others$warned$drift_read"
  elif [ "$n_green" -eq 0 ]; then
    # Rows on warn only alone answer nothing: a green here would be a green from no row judged.
    drift=unmeasured
    drift_why="no row but those on warn only had a reading in main's newest $DRIFT_WINDOW trees it could read, so whether any row has run close to its limit is not known.$warned$passed_over$drift_read"
  else
    drift=green
    drift_why="every one of the drafts gate's $n_green cost rows was within its line over main's last $DRIFT_RUNS runs with a reading of it: $(brief green).$warned$passed_over"
  fi
fi
# The third answer. Each phrase naming passed over trees is built on a line of its own, for the
# reason given above.
wbad_passed=""; wbad_few=""
if [ "$wbad" -gt 0 ]; then
  wbad_passed=" Passed over, having no wait that could be read: ${wbad_names#, }."
  wbad_few=", and on $wbad the kept wait was not a whole number of seconds (${wbad_names#, })"
fi
if [ "$wait_n" -ge "$WAIT_RUNS" ]; then
  wmid="$(sort -n <<< "$waits" | awk -v want="$(( (WAIT_RUNS + 1) / 2 ))" 'NF { n++; if (n == want) print }')"
  wpassed="${wbare_names:+ Passed over, having kept no wait: ${wbare_names#, }.}$wbad_passed"
  if [ "$wmid" -gt "$WAIT_LIMIT" ]; then
    rwait=slow
    rwait_why="the middle one of main's last $WAIT_RUNS trees with a runner wait waited ${wmid}s, over ${WAIT_LIMIT}s. Each run's slowest job's wait for a runner, newest first: ${wait_names#, }.$wpassed Runs that overlap another run ask for more runners than the account runs at once, and their parts queue; read each run's summary for which jobs waited (#4523)."
  else
    rwait=green
    rwait_why="the middle one of main's last $WAIT_RUNS trees with a runner wait waited ${wmid}s, at or under ${WAIT_LIMIT}s. Each run's slowest job's wait for a runner, newest first: ${wait_names#, }.$wpassed"
  fi
else
  rwait=unmeasured
  rwait_why="only $wait_n of main's newest $WAIT_LOOKBACK commits had a runner wait ($wbare without one${wbare_names:+: ${wbare_names#, }})$wbad_few$([ "$((wbare + wbad))" -le "$WAIT_BARE_MAX" ] || printf ', where it stopped looking')$([ "$unread" -eq 0 ] || printf ', and %s more could not be read at all' "$unread"), fewer than the $WAIT_RUNS it needs, so whether runs have waited too long for a runner is not known. For a tree without one, read the step \"$WAIT_HAND_STEP\" in the fan in of the run that proved it; this step's log in the deal job names every commit it read or passed over, and why."
fi
finish
