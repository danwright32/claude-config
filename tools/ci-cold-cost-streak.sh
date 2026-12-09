#!/usr/bin/env bash
# ci-cold-cost-streak.sh: say whether the drafts gate's cold cost case went unmeasured on main's
# last trees, every one of them (claude-config#3406).
#
#   STREAK_REPO=<owner/name> bash tools/ci-cold-cost-streak.sh
#
# The case is `bash tests/test-claude-sync.sh is judged within <its limit, in words>` in
# payload/hooks/test-slack-drafts-only-gate.sh. It reports unmeasured rather than failing in two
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
# A SECOND QUESTION, of the same trees (claude-config#3863): has the case run slow across them. One
# run is held to a limit that follows its runner's speed, with headroom for one run's scatter, so a
# steady rise smaller than that headroom passes run after run, and on a slow runner a larger one
# reads as unmeasured. Each run's part hands back the line its log printed for the case (the
# part-cold-cost-<n> artifact), which holds the run's readings and the limit that run was held to.
# This takes each run's FIRST reading as a share of that limit (the limit is the suite's own figure
# for that runner, so no copy of the rule lives here), over main's newest DRIFT_RUNS trees that
# have one, and holds the middle share to DRIFT_LIMIT. A run the suite called unmeasured printed
# its step clock readings and is counted by them. It answers:
#
#   red         the middle share of the newest DRIFT_RUNS trees with a reading is past DRIFT_LIMIT
#   green       it is at or under it
#   unmeasured  fewer than DRIFT_RUNS trees in the newest DRIFT_LOOKBACK commits had a reading; a
#               tree with none is passed over and named, never counted as a healthy run, and a
#               tree whose note the reader failed on is named apart, with what the reader said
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
# AND A COUNT OF THE SECOND QUESTION GOING UNANSWERED (claude-config#3863). Unmeasured leaves main
# green, so a second question that stopped being answered would look healthy for ever. After the
# walk, whatever became of it, the workflow runs
#
#   STREAK_RECORD=<file> bash tools/ci-cold-cost-streak.sh settle <the walk's stdout, in a file> <the walk's exit status>
#
# which prints the walk's six lines again with two changes: where the second answer is unmeasured
# it counts the pushes to main in a row that had no green or red second answer, from the count the
# push before left in STREAK_RECORD, and at DRIFT_UNANSWERED of them the second answer is red,
# saying the count, what this push found and what to read. A green or red answer puts the count
# back to nothing. A walk that exited non zero, was stopped by its clock or left no answer is
# unmeasured for all three questions, and only the second is counted toward red. The first question
# is never counted. An unmeasured runner wait, the third, says how many pushes in a row it has been
# unmeasured, kept in the same record, and never turns main red.
#
# Output: six lines on stdout for GITHUB_OUTPUT, cold-streak=<answer> and cold-streak-why=<one
# line naming the commits and runs it read>, then cold-drift=<answer> and cold-drift-why=<the
# same for the second question>, then runner-wait=<answer> and runner-wait-why=<the same for the
# third>. Every step is explained on stderr, the job's log. Exit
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
# main goes red. Measured on 2026-11-26 from about 50 pull request runs: a first judgement ran out
# of the seconds on 11 of them (0.22), and every sample ran out on 2 of the 8 whose logs were read.
# Taking 0.22 as the chance for any one tree, and the trees as independent, five in a row by bad
# luck alone is 0.22^5 = 0.0005, about one main push in 1,900; four is 0.0023 and six 0.0001. Slow
# runners come in spells, so the trees are not truly independent, which is why it is five and not
# three. A real slowdown that makes every judgement run out turns main red within five trees.
STREAK=5
# How far back it looks for STREAK readable trees: a red run leaves no green record, and an
# expired or incomplete one is skipped, never read as measured.
LOOKBACK=$((STREAK * 4))
# THE SECOND CHECK'S TWO SETTINGS (#3863). DRIFT_RUNS is how many runs are read together: nine, so
# five slow runs move the middle one and four cannot. DRIFT_LIMIT is the share of its own limit the
# middle run may take. Measured over the 173 pull request run attempts recorded from 2026-11-25 to
# 2026-11-27, in the order they ran: one run's first reading took 0.606 to 1.124 of its limit, and
# the middle one of nine in a row 0.762 to 0.903. The limit is the mean of the middles of the
# nineteen windows of nine that share no run (0.838) plus 3.29 of their standard deviations (0.028),
# the point a normal curve passes once in 2,000, which is the rate STREAK above was set at. On
# those runs it raises no alarm and sits 3 percent over the highest window; every window of nine
# passes it once the case is 22 percent dearer, and the middle window at 11 percent. It is set
# against the per run limit's line, so when that line is fitted again this is measured again (L316).
# THE LIMIT A RUN PRINTS IS NOW 11 PERCENT OVER A REFERENCE GATE'S LEAST READING IN THAT RUN (#4054),
# and this setting was not fitted to it: no hosted run has printed such a limit to fit it from.
# What is known. On a tree that costs what the reference commit does the share is (1 + f) / 1.11,
# f being what the case's first reading sits over the reference gate's least. The 11 was chosen for
# f = 0.7 percent, the middle of the hosted attempts' first reading over the least of two beside
# it, which puts the share at 0.907 against the 0.909 it stood at, so 2.5 percent of rise over the
# reference commit turns this red. On the personal MacBook f read a middle 2.4 percent over ten
# runs (share 0.9225, two of the ten at 0.930 or over) while the case's gate alone was timing its
# phases; the reference gate now times them too. So the room is 2.5 percent only where f is 0.7,
# and nothing here shows what f is on a hosted runner. Each run's cold note holds both figures,
# the first reading and the limit, and `python3 tools/gate-cost-rows.py rows <its log>` reads them.
DRIFT_RUNS=9
DRIFT_LIMIT=0.930
# Further back than the streak looks, by the same rule: four commits for each run it needs.
DRIFT_LOOKBACK=$((DRIFT_RUNS * 4))
# It stops looking once more than this many trees it downloaded had no reading. Each tree read is
# a download inside the deal job's seconds, and every tree older than the first run that kept a
# reading has none, so without this a history holding few readings would be walked to its end on
# every push, and a walk cut off by the job's clock loses the streak's answer with it.
DRIFT_BARE_MAX=3
# THE SECOND CHECK'S THIRD SETTING (#3863, Dan's decision of 2026-11-29). How many pushes to main
# in a row may pass with no green or red second answer before main goes red. Two things bound it.
# It must be more than the fill: after the check arrives, each push is honestly unmeasured until
# nine trees have a reading. Measured on 2026-12-01 by replaying this tool over the 109 pushes to
# main whose records GitHub still held, the check arriving at each in turn: of the 101 starts far
# enough from the record's end to reach a first answer, it came after 8 unmeasured pushes from 92,
# after 9 from 7 and after 10 from 2. Eight is every push reusing a pull request's run; each more is
# a push that ran the suites itself, whose reading arrives some 23 minutes later (10 of the 109).
# And it should be no more than it must, since readings that stop are seen this many pushes later,
# plus the three trees without one that DRIFT_BARE_MAX passes over. Twenty is twice the longest
# fill measured, the room being for what that record does not hold (a red push leaves no reading,
# and none of the 109 was red), and at the 13 to 42 pushes a day main had that week it is half a
# day to a day and a half. Measure it again if DRIFT_RUNS or DRIFT_BARE_MAX changes (L316).
DRIFT_UNANSWERED=20
# THE THIRD CHECK'S SETTINGS (#4523). WAIT_LIMIT is a setting, not a measurement: the 60 seconds a
# job may wait that #4355 set as its limit, the same figure tools/ci-queue-wait.sh warns at. It is
# held by the middle of WAIT_RUNS runs, nine for the reason DRIFT_RUNS is: five runs that waited
# move it and four cannot, so one short spell of runs overlapping another is not slow on its own.
# WAIT_BARE_MAX bounds the trees without a wait it downloads, as
# DRIFT_BARE_MAX does for the cold reading, so the walk does not grow while few runs have kept one.
WAIT_RUNS=9
WAIT_LIMIT=60
WAIT_LOOKBACK=$((WAIT_RUNS * 4))
WAIT_BARE_MAX=3
# The two steps of the parts job that keep a run's reading and hand it on, named to whoever reads
# an answer about trees without one. This tool's suite holds each to a step of the workflow.
KEEP_STEP="Keep this part's cold cost reading"
HAND_STEP="Hand this part's cold cost reading to the check over main's last runs"
# The fan in's step that hands a run's slowest runner wait on, named to whoever reads an answer
# about trees without one, and held to the workflow by this tool's suite as the two above are.
WAIT_HAND_STEP="Hand this run's slowest runner wait to the check over main's last runs"
# The reader of the suite's cold note. This tool's suite holds it to a real note, and to a note it
# cannot open.
ROWS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gate-cost-rows.py"
# How the suite's line for this case starts, after run-all-tests takes the SUITE-PART-UNMEASURED
# off it, and the suite it is recorded under. tools/test-ci-cold-cost-streak.sh holds both equal to
# what payload/hooks/test-slack-drafts-only-gate.sh prints.
SUITE="test-slack-drafts-only-gate.sh"
MARKER="#3406: bash tests/test-claude-sync.sh is judged within"

gh="${STREAK_GH:-gh}"
repo="${STREAK_REPO:-}"
# What an unanswered second check tells its reader to open, whatever stopped it.
READ_LOG="Read this step's log in the deal job."

streak=""; streak_why=""; drift=""; drift_why=""; rwait=""; rwait_why=""
finish(){ # prints every answer, each already set, and ends
  echo "Cold cost case on main: $streak. $streak_why" >&2
  echo "Cold cost case over main's last runs: $drift. $drift_why" >&2
  echo "Runner wait over main's last runs: $rwait. $rwait_why" >&2
  printf 'cold-streak=%s\ncold-streak-why=%s\ncold-drift=%s\ncold-drift-why=%s\nrunner-wait=%s\nrunner-wait-why=%s\n' \
    "$streak" "$(printf '%s' "$streak_why" | tr '\n' ' ')" "$drift" "$(printf '%s' "$drift_why" | tr '\n' ' ')" \
    "$rwait" "$(printf '%s' "$rwait_why" | tr '\n' ' ')"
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
  val(){ sed -n "s/^$1=//p" "$walk" 2> /dev/null | sed -n 1p; }
  streak="$(val cold-streak)"; streak_why="$(val cold-streak-why)"
  drift="$(val cold-drift)"; drift_why="$(val cold-drift-why)"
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
    [ ! -f "$record" ] || wn="$(sed -n 's/^wait-unmeasured-in-a-row=//p' "$record" 2> /dev/null | sed -n 1p)"
    [[ "$wn" =~ ^[0-9]{1,6}$ ]] && wbefore=$((10#$wn))
  fi
  if [ "$rwait" = unmeasured ]; then
    wnow=$((wbefore + 1))
    rwait_why="$rwait_why That is $wnow push(es) to main in a row with no green or slow runner wait answer."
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
  elif [ -d "$record" ] || ! { printf 'unanswered-in-a-row=%s\nanswer=%s\nwait-unmeasured-in-a-row=%s\n' "$now" "$drift" "$wnow" > "$record.new" && mv -f "$record.new" "$record"; } 2> /dev/null; then
    echo "The count of unanswered pushes ($now) could not be written to $record." >&2
    [ "$now" -eq 0 ] || started="$started This count could not be kept for the next push ($record could not be written), so the next push starts it again."
  fi
  if [ "$now" -ge "$DRIFT_UNANSWERED" ]; then
    drift=red
    drift_why="this check has given no green or red answer on $now pushes to main in a row, and at $DRIFT_UNANSWERED main turns red: while it gives none, a steady rise in the cold cost case is seen by nothing (#3863).$started On this push: $drift_why"
  elif [ "$now" -gt 0 ]; then
    drift_why="$drift_why That is $now push(es) to main in a row with no green or red answer from this check; main turns red at $DRIFT_UNANSWERED.$started"
  fi
  finish
}
case "${1:-}" in
  settle) settle "${2:-}" "${3:-}" ;;
esac
[ -n "$repo" ] || neither "no repository was named, so main's history was not read."
command -v jq > /dev/null 2>&1 || neither "jq is not installed, so GitHub's answers could not be read."

walk_lookback="$DRIFT_LOOKBACK"
[ "$WAIT_LOOKBACK" -le "$walk_lookback" ] || walk_lookback="$WAIT_LOOKBACK"
commits="$("$gh" api "repos/$repo/commits?sha=main&per_page=$walk_lookback" 2> /dev/null)" \
  || neither "could not list main's commits (the commits API call failed)."
pairs="$(jq -r '.[] | "\(.sha) \(.commit.tree.sha)"' <<< "$commits" 2> /dev/null)" \
  || neither "could not read the commits API's answer."
[ -n "$pairs" ] || neither "the commits API listed no commit on main."

dl_root="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cold-streak.XXXXXXXX")" || neither "could not make a folder to download records into."
trap 'rm -rf "$dl_root"' EXIT

# Without its reader no run's note can be read, which is said once, in words, and not once per tree.
reader_missing=""
command -v python3 > /dev/null 2>&1 || reader_missing="python3 is not installed"
[ -f "$ROWS" ] || reader_missing="${reader_missing:+$reader_missing and }tools/gate-cost-rows.py is not beside this tool"

# cold_share <a run's downloaded records>: its first cold reading as a share of the limit the run
# printed, to three places; nothing where the run handed back no one reading with a limit; or a
# line starting "reader failed" where the reader could not do its work, which is its own cause
# and never a tree without a reading.
cold_share(){
  local notes="$1/cold-notes.txt" err="$1/cold-reader.err" out rc rows n
  find "$1" -name cold-cost.txt -type f -exec cat {} + > "$notes" 2> /dev/null
  [ -s "$notes" ] || { echo "    no part of it handed back a cold reading." >&2; return 0; }
  out="$(python3 -B "$ROWS" rows "$notes" 2> "$err")"; rc=$?
  # A note holding no reading is the one thing the reader exits non zero on in words of its own.
  if [ "$rc" -ne 0 ] && ! grep -q 'holds no drafts gate cost line' "$err"; then
    echo "    its cold note could not be read: the reader exited $rc: $(tr '\n' ' ' < "$err" | cut -c1-300)" >&2
    printf 'reader failed: it exited %s, %s\n' "$rc" "$(grep . "$err" | tail -n 1 | cut -c1-300)"
    return 0
  fi
  rows="$(awk -F'\t' '$2 == "suite-cold"' <<< "$out")"
  n="$(grep -c . <<< "$rows" || true)"
  [ "${n:-0}" -eq 1 ] || { echo "    its parts handed back ${n:-0} cold readings where one is expected, so none was read." >&2; return 0; }
  awk -F'\t' '{ split($5, r, ", "); if ($3 ~ /^[0-9][0-9.]*$/ && $3 + 0 > 0 && r[1] ~ /^[0-9][0-9.]*$/) printf "%.3f\n", r[1] / $3 }' <<< "$rows"
}

# The streak reads the newest LOOKBACK commits and stops at its answer; the walk goes on, as far as
# the larger of DRIFT_LOOKBACK and WAIT_LOOKBACK, until the second and third questions have their runs (wait_open says the third
# still needs more). read_n and skipped are the streak's own.
read_n=0; skipped=0; seen=""; trees=" "; idx=0
n_ran_out=0; n_untouched=0; n_other=0
shares=""; share_n=0; share_names=""; bare=0; bare_names=""; unread=0
# Trees whose note the reader failed on: downloaded like a tree without a reading, and counted
# toward the same bound, but named apart with what the reader said.
broken=0; broken_names=""; broken_why=""
# The third question's own: the waits read, the trees that kept none, and those whose kept wait was
# not a whole number of seconds, which are passed over like a tree without one and named apart.
waits=""; wait_n=0; wait_names=""; wbare=0; wbare_names=""; wbad=0; wbad_names=""
streak_open(){ [ -z "$streak" ] && [ "$idx" -le "$LOOKBACK" ]; }
drift_open(){ [ -z "$reader_missing" ] && [ "$share_n" -lt "$DRIFT_RUNS" ] && [ "$((bare + broken))" -le "$DRIFT_BARE_MAX" ]; }
wait_open(){ [ "$idx" -le "$WAIT_LOOKBACK" ] && [ "$wait_n" -lt "$WAIT_RUNS" ] && [ "$((wbare + wbad))" -le "$WAIT_BARE_MAX" ]; }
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
  parts="$("$gh" api "repos/$repo/actions/runs/$run_id/jobs?per_page=100" 2> /dev/null | jq -r '[.jobs[] | select(.name | startswith("suites part"))] | length' 2> /dev/null)"
  recs="$("$gh" api "repos/$repo/actions/runs/$run_id/artifacts?per_page=100" 2> /dev/null | jq -r '[.artifacts[] | select(.expired == false) | select(.name | startswith("part-unmeasured-")) | .name] | unique | length' 2> /dev/null)"
  if ! [[ "$parts" =~ ^[0-9]+$ ]] || ! [[ "$recs" =~ ^[0-9]+$ ]] || [ "$parts" -eq 0 ] || [ "$recs" -ne "$parts" ]; then
    skip "run $run_id handed back ${recs:-no} record(s) of unmeasured parts for ${parts:-an unknown number of} part(s)."
    continue
  fi
  d="$dl_root/$run_id"
  mkdir -p "$d"
  "$gh" run download "$run_id" -R "$repo" -p 'part-unmeasured-*' -p 'part-cold-cost-*' -p 'runner-wait' -D "$d" > /dev/null 2>&1 \
    || { skip "run $run_id's records could not be downloaded."; continue; }
  got="$(find "$d" -name unmeasured.tsv -type f | grep -c . || true)"
  [ "${got:-0}" -eq "$parts" ] \
    || { skip "run $run_id's download held ${got:-0} record(s) for $parts part(s)."; continue; }
  if streak_open; then
    read_n=$((read_n + 1))
    # The case has two unmeasured lines, and the red names the cause each tree's line gave: every
    # sample ran out of the gate's seconds (#3406), or the reading was past its limit on a change
    # that touched nothing the judgement read (#4054), which says main's own gate is past it.
    kind="$(find "$d" -name unmeasured.tsv -type f -exec cat {} + | awk -F'\t' -v s="$SUITE" -v m="$MARKER" '
      $1 == s && index(substr($0, length($1) + 2), m) == 1 && k == "" {
        k = index($0, "this change touches nothing this judgement read") ? "untouched" : (index($0, "every judgement of this case ran out of the gate") ? "ran-out" : "other")
      }
      END { if (k != "") print k }')"
    if [ -n "$kind" ]; then
      echo "  $short: unmeasured in run $run_id." >&2
      seen="$seen $short (run $run_id)"
      case "$kind" in
        ran-out) n_ran_out=$((n_ran_out + 1)) ;;
        untouched) n_untouched=$((n_untouched + 1)) ;;
        *) n_other=$((n_other + 1)) ;;
      esac
      if [ "$read_n" -ge "$STREAK" ]; then
        streak=red
        streak_why="it was unmeasured on each of main's last $STREAK readable trees:$seen."
        [ "$n_ran_out" -eq 0 ] || streak_why="$streak_why On $n_ran_out of them every sample ran out of the gate's seconds, so whether the gate has grown past its limit is not known there; read its step clock readings in those runs' logs (#3406)."
        [ "$n_untouched" -eq 0 ] || streak_why="$streak_why On $n_untouched of them the reading was past its limit on a change that touched nothing the judgement read, so the gate main already holds costs more than its limit allows, whichever change is judged; cut what judging the command costs, or have a later reference commit named (#4054)."
        [ "$n_other" -eq 0 ] || streak_why="$streak_why On $n_other of them the line gave a reason this tool does not know; read it in those runs' records of unmeasured parts."
      fi
    else
      streak=green
      streak_why="main's commit $short, run $run_id, measured it, with $((read_n - 1)) unmeasured tree(s) newer than it${seen:+:$seen}."
    fi
  fi
  if drift_open; then
    share="$(cold_share "$d")"
    case "$share" in
      "reader failed: "*) broken=$((broken + 1)); broken_names="$broken_names, $short"; broken_why="${share#reader failed: }" ;;
      "") bare=$((bare + 1)); bare_names="$bare_names, $short" ;;
      *)
        echo "  $short: its first cold reading took $share of its limit in run $run_id." >&2
        share_n=$((share_n + 1)); shares="$shares$share"$'\n'; share_names="$share_names, $short (run $run_id) $share" ;;
    esac
  fi
  if wait_open; then
    wfile="$(find "$d" -name runner-wait.txt -type f | sed -n 1p)"
    w=""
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
  fi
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
  broken_passed=" Passed over, the note's reader having failed ($broken_why): ${broken_names#, }."
  broken_few=", and on $broken the note's reader failed (${broken_names#, }: $broken_why)"
fi
if [ -n "$reader_missing" ]; then
  drift=unmeasured
  drift_why="$reader_missing, so no run's cold reading could be read and whether the case has run slow across main's last runs is not known. The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."
elif [ "$share_n" -ge "$DRIFT_RUNS" ]; then
  # The middle one, as printed: the verdict reads the figure the words give.
  mid="$(sort -n <<< "$shares" | awk -v want="$(( (DRIFT_RUNS + 1) / 2 ))" 'NF { n++; if (n == want) print }')"
  passed_over="${bare_names:+ Passed over, having no reading: ${bare_names#, }.}$broken_passed"
  if awk -v m="$mid" -v l="$DRIFT_LIMIT" 'BEGIN { exit !(m + 0 > l + 0) }'; then
    drift=red
    drift_why="the middle one of main's last $DRIFT_RUNS trees with a cold reading took $mid of its limit, past $DRIFT_LIMIT. Each run's first reading over the limit that run was held to, newest first: ${share_names#, }.$passed_over One run passes alone up to 1.000 of its limit, or reads as unmeasured on a slow runner, so every one of these can be green; together they say judging the command has grown dearer and stayed so (#3863)."
  else
    drift=green
    drift_why="the middle one of main's last $DRIFT_RUNS trees with a cold reading took $mid of its limit, at or under $DRIFT_LIMIT. Each run's first reading over the limit that run was held to, newest first: ${share_names#, }.$passed_over"
  fi
else
  drift=unmeasured
  # What to open for each kind of tree it named, each a line of its own for the reason given above.
  drift_read=""
  [ "$bare" -eq 0 ] || drift_read=" For a tree without one, read the steps \"$KEEP_STEP\" and \"$HAND_STEP\" in the parts of the run that proved it."
  [ "$broken" -eq 0 ] || drift_read="$drift_read For a tree the reader failed on, read its run's part-cold-cost record against tools/gate-cost-rows.py."
  drift_read="$drift_read This step's log in the deal job names every commit it read or passed over, and why."
  drift_why="only $share_n of main's newest $DRIFT_LOOKBACK commits had a cold reading ($bare without one${bare_names:+: ${bare_names#, }})$broken_few$([ "$((bare + broken))" -le "$DRIFT_BARE_MAX" ] || printf ', where it stopped looking')$([ "$unread" -eq 0 ] || printf ', and %s more could not be read at all' "$unread"), fewer than the $DRIFT_RUNS it needs, so whether the case has run slow across them is not known.$drift_read"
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
