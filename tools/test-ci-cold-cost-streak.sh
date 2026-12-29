#!/usr/bin/env bash
# tools/ci-cold-cost-streak.sh turns the cost trend alarm red when the drafts gate's cold cost case was unmeasured
# on each of main's last STREAK trees, says green when one of them measured it, and says unmeasured,
# never green, when it cannot read enough of main's history (claude-config#3406).
#
# Driven against a fake gh that serves fixtures: one commit per letter of a case's spec, each with
# its tree's green record, its run's jobs, and that run's records of unmeasured parts.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$DIR/ci-cold-cost-streak.sh"
GATE_SUITE="$DIR/../payload/hooks/test-slack-drafts-only-gate-cost-sync-suite.sh"
GATE_HARNESS="$DIR/../payload/hooks/lib/slack-drafts-gate-cost-harness.sh"
RUNNER="$DIR/../payload/hooks/run-all-tests.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

command -v jq > /dev/null 2>&1 || {
  echo "SUITE-NOT-RUN jq is not installed, so the tool's API reading cannot be exercised"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 0
}

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.coldstreak.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-cold-cost-streak: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

STREAK="$(sed -n 's/^STREAK=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
LINE_COLD="#3406: bash tests/test-claude-sync.sh is judged within 17.8 percent of the line by the runner's speed, 2.25 s and 53.5 units of the yardstick's median sample, on Linux (#2918, #3167): every judgement of this case ran out of the gate's seconds on this machine"
LINE_WARM="#3170: judged a second time, bash tests/test-claude-sync.sh takes at most 6 units of the yardstick, from the cache (#2918): the cache this case was handed was never filled"
# The same case's other unmeasured line (#4054): a reading past its limit on a change that touched
# nothing the judgement read, in the words cost.py prints, the figures made up.
LINE_UNTOUCHED="#3406: bash tests/test-claude-sync.sh is judged within 11 percent of what the gate at e360e95f9 takes on this machine in the same run on Linux (#2918, #3167, #4054): this change touches nothing this judgement read (51 files read, 3 paths changed against 0123abc45), nor the gate's own code, so the reading is the cost that commit already had and is not held against this change: 70.1 units against the limit of 69.8, in each of 3 samples (70.1, 70.4, 70.9), the limit being 11 percent over the 5.300 s the reference gate took at its least of 4 readings (#4054)"
TAB="$(printf '\t')"

# The fake gh. Every response is a file in the case's directory, and a missing file is the API
# failing, as gh does: a message on stderr and a non zero exit.
mkdir -p "$TMPROOT/bin"
cat > "$TMPROOT/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/calls"
serve(){ if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi; }
case "$1 $2" in
  # GitHub lists at most per_page commits, so the fake does too: a tool asking for too few is starved.
  "api repos/owner/repo/commits?sha=main&per_page="*)
    pp="${2##*per_page=}"; pp="${pp%%&*}"
    if [ -f "$FAKE/commits.json" ] && [[ "$pp" =~ ^[0-9]+$ ]]; then
      jq --argjson n "$pp" '.[:$n]' "$FAKE/commits.json" 2> /dev/null || cat "$FAKE/commits.json"
    else serve commits.json; fi ;;
  "api repos/owner/repo/actions/artifacts?name=green-tree-"*) t="${2#*green-tree-}"; serve "art-${t%%&*}.json" ;;
  "api repos/owner/repo/actions/runs/"*"/jobs?"*) r="${2#repos/owner/repo/actions/runs/}"; serve "jobs-${r%%/*}.json" ;;
  # A run's list of records names every record its download holds, as GitHub's does.
  "api repos/owner/repo/actions/runs/"*"/artifacts?"*)
    r="${2#repos/owner/repo/actions/runs/}"; r="${r%%/*}"
    [ -f "$FAKE/runart-$r.json" ] || serve "runart-$r.json"
    names="$(find "$FAKE/dl-$r" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; 2> /dev/null | jq -R . | jq -s .)"
    jq --argjson n "${names:-[]}" '.artifacts += [$n[] | {name: ., expired: false}] | .artifacts |= unique_by(.name)' "$FAKE/runart-$r.json" ;;
  "run download")
    id="$3"; shift 3; dir=""
    while [ $# -gt 0 ]; do case "$1" in -D|--dir) dir="$2"; shift 2 ;; *) shift ;; esac; done
    [ -d "$FAKE/dl-$id" ] || { echo "no artifact" >&2; exit 1; }
    mkdir -p "$dir" && cp -R "$FAKE/dl-$id/." "$dir/" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
GH
chmod +x "$TMPROOT/bin/gh"

# make_case <name> <spec>: one commit per letter, newest first, two parts per run.
make_case(){
  local c="$TMPROOT/$1" spec="$2" i=0 letter sha tree run first=1
  mkdir -p "$c"
  printf '[' > "$c/commits.json"
  while [ -n "$spec" ]; do
    letter="${spec:0:1}"; spec="${spec:1}"; i=$((i + 1))
    sha="$(printf 'c%09d%030d' "$i" 0)"; tree="$(printf 't%039d' "$i")"; run=$((1000 + i))
    [ "$first" = 1 ] || printf ',' >> "$c/commits.json"; first=0
    printf '{"sha": "%s", "commit": {"tree": {"sha": "%s"}}}' "$sha" "$tree" >> "$c/commits.json"
    [ "$letter" = N ] && continue
    printf '{"artifacts": [{"name": "green-tree-%s", "expired": false, "created_at": "2026-11-26T10:00:00Z", "workflow_run": {"id": %s}}]}' "$tree" "$run" > "$c/art-$tree.json"
    printf '{"jobs": [{"name": "deal"}, {"name": "suites part 1"}, {"name": "suites part 2"}, {"name": "suite"}]}' > "$c/jobs-$run.json"
    mkdir -p "$c/dl-$run/part-unmeasured-1" "$c/dl-$run/part-unmeasured-2"
    : > "$c/dl-$run/part-unmeasured-1/unmeasured.tsv"
    printf 'test-pinned-compiler.sh%sno npm on PATH\n' "$TAB" > "$c/dl-$run/part-unmeasured-2/unmeasured.tsv"
    case "$letter" in
      U) printf 'test-slack-drafts-only-gate-cost-sync-suite.sh%s%s\n' "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      W) printf 'test-slack-drafts-only-gate-cost-sync-suite.sh%s%s\n' "$TAB" "$LINE_WARM" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      P) printf 'test-slack-drafts-only-gate.sh%s%s\n' "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      O) printf 'test-other.sh%s%s\n' "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      X) printf 'test-slack-drafts-only-gate-cost-sync-suite.sh%s%s\n' "$TAB" "$LINE_UNTOUCHED" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      B) printf 'test-slack-drafts-only-gate-cost-sync-suite.sh%s%s\n' "$TAB" "$LINE_UNTOUCHED" "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
    esac
    if [ "$letter" = I ]; then
      printf 'test-slack-drafts-only-gate-cost-sync-suite.sh%s%s\n' "$TAB" "$LINE_COLD" > "$c/dl-$run/part-unmeasured-1/unmeasured.tsv"
      rm -rf "$c/dl-$run/part-unmeasured-2"
      printf '{"artifacts": [{"name": "part-unmeasured-1", "expired": false}]}' > "$c/runart-$run.json"
    else
      printf '{"artifacts": [{"name": "part-unmeasured-1", "expired": false}, {"name": "part-unmeasured-2", "expired": false}, {"name": "part-timings-1", "expired": false}]}' > "$c/runart-$run.json"
    fi
  done
  printf ']' >> "$c/commits.json"
}
# run_case <name> [repo]: the tool's stdout, then "exit <code>".
run_case(){
  local out rc
  out="$(FAKE="$TMPROOT/$1" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO="${2-owner/repo}" RUNNER_TEMP="$TMPROOT" bash "$TOOL" 2> "$TMPROOT/$1.err")"; rc=$?
  printf '%s\nexit %s\n' "$out" "$rc"
}
answered(){ # answered <check name> <answer> <a pattern the why must match> <case> [repo]
  local got
  got="$(run_case "$4" "${5-owner/repo}")"
  # shellcheck disable=SC2254
  case "$got" in
    "cold-streak=$2"$'\n'"cold-streak-why="$3$'\n'"cost-drift="*$'\n'"cost-drift-why="*$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got") stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-600)" ;;
  esac
}
drifted(){ # drifted <check name> <answer> <a pattern the why must match> <case>: the second check's two lines
  local got
  got="$(run_case "$4" | grep -E '^(cost-drift|exit )')"
  # shellcheck disable=SC2254
  case "$got" in
    "cost-drift=$2"$'\n'"cost-drift-why="$3$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got") stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-900)" ;;
  esac
}
# reading <case> <commit number> <the limit the note prints> <its readings, the first one first> [<part>] [step]
# The cold note of that commit's run, as its part's log held it and the part handed it on: the line
# run 46129304113 printed, with the readings and the limit put in. The tool reads those two alone.
# With "step" it holds the words cost.py adds where the gate's seconds ran out and the readings were
# taken on the step clock, as the note of a run the suite called unmeasured does.
reading(){
  local d="$TMPROOT/$1/dl-$((1000 + $2))/part-cold-cost-${5:-1}" least out=""
  least="$(tr ',' '\n' <<< "$4" | tr -d ' ' | sort -n | sed -n 1p)"
  [ "${6:-}" = step ] && out="; the gate's 11 s ran out on this machine, after 11.2 s at 0.156 s a unit, so those were read on the step clock"
  mkdir -p "$d"
  printf '2026-11-28T09:34:29.4688035Z           note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at %s (10.66 s of processor time, unit 0.156 s, ceiling %s, samples %s%s; seconds per reading 10.664; yardstick per reading 0.1559 median of 7; yardstick 7 samples 0.1642, 0.1578, 0.1531, 0.1559, 0.1536, 0.1626, 0.1505; yardstick least 0.1505, median 0.1559, greatest 0.1642; ceiling by the runner'"'"'s speed, 1.178 times 53.5 units and 2.25 s over the unit, the unit read as no faster than 0.0768 s) (#3167)\n' \
    "$least" "$3" "$4" "$out" >> "$d/cold-cost.txt"
}
# readings <case> <limit> <reading of commit 1> <of commit 2> ...: one reading each, newest first.
readings(){
  local c="$1" lim="$2" n=0 r
  shift 2
  for r in "$@"; do n=$((n + 1)); reading "$c" "$n" "$lim" "$r"; done
}
rep(){ local s="" k=0; while [ "$k" -lt "$2" ]; do s="$s$1"; k=$((k + 1)); done; printf '%s' "$s"; }

[[ "$STREAK" =~ ^[0-9]+$ ]] && [ "$STREAK" -ge 2 ] \
  && check "#3406 the tool holds one numbered STREAK setting" ok \
  || check "#3406 the tool holds one numbered STREAK setting" "read '$STREAK' from $TOOL"
[ -n "$STREAK" ] || STREAK=5

make_case red "$(rep U "$STREAK")"
answered "#3406 main's last $STREAK readable trees all unmeasured is red, naming each" red "it was unmeasured on each of main's last $STREAK readable trees:*c000000001 (run 1001)*(run 100$STREAK)*" "red"

answered "#3406 and that red says every sample ran out of the gate's seconds on all $STREAK" red "*trees:*. On $STREAK of them every sample ran out of the gate's seconds, so whether the gate has grown past its limit is not known there*(#3406)." "red"
# The case has a second unmeasured line since #4054, and the red names the cause each tree's line
# gave: a gate past its limit on main is not seconds running out, and is not looked for in a
# step clock reading.
make_case red-untouched "$(rep X "$STREAK")"
answered "#4054 #4870 main's last $STREAK trees each past the limit on a change that touched nothing the judgement read is red, and says main's gate costs more than its share over the reference gate on the copy both judge" red "it was unmeasured on each of main's last $STREAK readable trees:*c000000001 (run 1001)*. On $STREAK of them the reading was past its limit on a change that touched nothing the judgement read, so the gate main already holds costs more than its share over the reference gate allows on the copy of the suite both judge, whichever change is judged; only the gate's own code moves that reading, so cut what the gate costs, or have a later reference commit named (#4054, #4870)." "red-untouched"
case "$(run_case red-untouched)" in
  *"ran out of the gate's seconds"*) check "#4054 that red never says the gate's seconds ran out, which no tree's line said" "answered: $(run_case red-untouched | tr '\n' '|')" ;;
  *) check "#4054 that red never says the gate's seconds ran out, which no tree's line said" ok ;;
esac
# A tree can hold lines of two causes, the cold case past its limit untouched and this tree's copy
# (suite-live, #4870) run out of the gate's seconds, its line starting with the same words: the red
# then gives both pieces of advice, each counting every tree that held its line.
make_case red-both-causes "$(rep B "$STREAK")"
answered "#4870 trees holding a line of each cause are red with both pieces of advice, each counting every tree" red "it was unmeasured on each of main's last $STREAK readable trees:*. On $STREAK of them every sample ran out of the gate's seconds*(#3406). On $STREAK of them the reading was past its limit on a change that touched nothing the judgement read*(#4054, #4870)." "red-both-causes"
make_case red-mixed "$(rep U 2)$(rep X $((STREAK - 2)))"
answered "#4054 a streak of both kinds is red and counts each kind" red "*trees:*. On 2 of them every sample ran out of the gate's seconds*(#3406). On $((STREAK - 2)) of them the reading was past its limit on a change that touched nothing the judgement read*(#4054, #4870)." "red-mixed"

make_case one-measured "UU$(rep M 1)$(rep U "$STREAK")"
answered "#3406 one measured tree among them is green, naming it" green "main's commit c000000003, run 1003, measured it, with 2 unmeasured tree(s) newer than it*" "one-measured"

make_case before-split "U$(rep P $((STREAK - 1)))"
answered "#5659 a tree recorded before the cold case moved to a suite of its own still counts as unmeasured" red "it was unmeasured on each of main's last $STREAK readable trees:*" "before-split"

make_case newest-measured "M$(rep U "$STREAK")"
answered "#3406 the newest tree measured is green at once" green "main's commit c000000001, run 1001, measured it, with 0 unmeasured tree(s) newer than it." "newest-measured"

make_case skip-unrecorded "NN$(rep U "$STREAK")"
answered "#3406 a tree with no green record is skipped, never read as measured, and the streak still turns red" red "*(run 1003)*" "skip-unrecorded"

make_case too-few "$(rep U $((STREAK - 1)))N"
answered "#3406 fewer than $STREAK readable trees is unmeasured, not green" unmeasured "only $((STREAK - 1)) of main's newest * commits had a readable record (1 skipped)*" "too-few"

make_case incomplete "I$(rep U $((STREAK - 1)))"
answered "#3406 a run with fewer records than parts is skipped, so the streak is unmeasured" unmeasured "only $((STREAK - 1)) of main's newest * commits had a readable record (1 skipped)*" "incomplete"

make_case same-tree "$(rep U "$STREAK")"
sed -i.bak "s/$(printf 't%039d' 2)/$(printf 't%039d' 1)/" "$TMPROOT/same-tree/commits.json"
answered "#3406 two commits holding one tree are one tree, counted once" unmeasured "only $((STREAK - 1)) of main's newest * commits had a readable record (1 skipped)*" "same-tree"

make_case warm-only "$(rep W "$STREAK")"
answered "#3406 the cached twin's unmeasured line is not this case, so it is green" green "main's commit c000000001, run 1001, measured it*" "warm-only"

make_case other-suite "$(rep O "$STREAK")"
answered "#3406 the case's words under another suite are not this case, so it is green" green "main's commit c000000001, run 1001, measured it*" "other-suite"

mkdir -p "$TMPROOT/no-commits"
answered "#3406 main's commits that cannot be listed are unmeasured, not green" unmeasured "could not list main's commits*" "no-commits"

make_case no-repo "$(rep U "$STREAK")"
answered "#3406 no repository named is unmeasured" unmeasured "no repository was named*" "no-repo" ""

# THE SECOND CHECK (#3863, #4370): every drafts gate cost row, over main's newest nine trees that
# have a reading of it, the middle one of the runs' first readings, each as a share of the limit its
# own run printed, held to the row's line by the rule in tools/gate-cost-rows.py. The cold row's
# line is read from there, and every cold reading below that sits near it is made from it, so a refit
# of the line edits that one figure and nothing here (#4870). Every cold limit below is 80.0 units:
# SLOW is 0.017 of the limit past the line, HMID 0.118 under it, and the cases at the line itself take a limit of 100.0, where AT is the line and PAST one
# thousandth past it. Each share a check expects is the reading over its limit to three places, as
# the rule prints it (share). A reading of 84.0 (1.050), 96.0 (1.200), 48.0 (0.600) or 240.0 (three
# times the limit) is past or under any line a row can have, so those stay written.
DRIFT_RUNS="$(python3 -B "$DIR/gate-cost-rows.py" runs 2>&1)"
cold_line="$(python3 -B "$DIR/gate-cost-rows.py" line suite-cold within 2>&1)"
if [ "$DRIFT_RUNS" = 9 ] && [[ "$cold_line" =~ ^0\.[0-9]{3}$ ]] && [ "$cold_line" != 0.000 ]; then
  check "#3863 #4370 the rule the walk reads holds nine runs and a line for the cold row, a share of its limit under one" ok
else
  check "#3863 #4370 the rule the walk reads holds nine runs and a line for the cold row, a share of its limit under one" "the reader said '$DRIFT_RUNS' runs and a line of '$cold_line'"
fi
# cold_fig <offset in units of a limit of 80.0, or "at" or "past">: a reading made from the line.
cold_fig(){ python3 -c 'import sys; l = float(sys.argv[1]); a = sys.argv[2]; print("%.1f" % (100 * l if a == "at" else 100 * l + 0.1 if a == "past" else 80 * l + float(a)))' "$cold_line" "$1"; }
share(){ python3 -c 'import sys; print("%.3f" % (float(sys.argv[1]) / float(sys.argv[2])))' "$1" "$2"; }
SLOW="$(cold_fig 1.36)"; HMID="$(cold_fig -9.44)"; AT="$(cold_fig at)"; PAST="$(cold_fig past)"
SLOW_S="$(share "$SLOW" 80.0)"; HMID_S="$(share "$HMID" 80.0)"; PAST_S="$(share "$PAST" 100.0)"
grep -q '^DRIFT_RUNS=[1-9]\|^DRIFT_LIMIT=' "$TOOL" \
  && check "#4370 the walk holds no copy of the rule's settings" "it sets $(grep '^DRIFT_RUNS=\|^DRIFT_LIMIT=' "$TOOL" | tr '\n' ' ')" \
  || check "#4370 the walk holds no copy of the rule's settings" ok
# Nine ordinary readings, in no order, around HMID: their middle one is HMID, and the next one up,
# HUP, is 0.8 over it.
read -r -a HEALTHY <<< "$(for d in 0 -6.2 3.2 -1.2 5.6 -3.2 0.8 2.4 -8.8; do python3 -c 'import sys; print("%.1f" % (float(sys.argv[1]) + float(sys.argv[2])))' "$HMID" "$d"; done | tr '\n' ' ')"
HUP="${HEALTHY[6]}"; HUP_S="$(share "$HUP" 80.0)"
COLD_RED="1 of the drafts gate's cost rows ran close to their limit over main's last runs. suite-cold: the middle one of the last 9 runs with a reading took"

make_case drift-slow "$(rep M 9)"
readings drift-slow 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
drifted "#3863 nine runs that each passed alone at $SLOW_S of their limit are red together" red "$COLD_RED $SLOW_S of its limit, past its line of $cold_line (newest first: c000000001 (run 1001) $SLOW_S*(run 1009) $SLOW_S)*together they say the row has grown dearer*" drift-slow
answered "#3863 and the streak, which reads only whether the case was measured, is green on those nine" green "main's commit c000000001, run 1001, measured it*" drift-slow

make_case drift-healthy "$(rep M 9)"
readings drift-healthy 80.0 "${HEALTHY[@]}"
drifted "#3863 nine healthy runs are green, the middle one at $HMID_S of its limit" green "every one of the drafts gate's 1 cost rows was within its line over main's last 9 runs with a reading of it: suite-cold $HMID_S (line $cold_line)." drift-healthy

make_case drift-eight "$(rep M 8)"
readings drift-eight 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
drifted "#3863 eight trees with a reading, every one slow, is unmeasured: fewer than nine is no verdict, red or green" unmeasured "1 of the drafts gate's cost rows had fewer than the 9 runs with a reading it needs*suite-cold: only 8 runs had a reading*" drift-eight

make_case drift-none "$(rep M 9)"
drifted "#3863 green trees whose runs handed back no cost row are unmeasured, never green" unmeasured "none of main's newest * commits had a drafts gate cost row with a reading (9 without one: c000000001, *, c000000009)*" drift-none

# Every tree it reads is inside the deal job's seconds, so it reads main's newest WINDOW trees and
# no further (#4370 review), and downloads a tree's records only where its run lists a cost record:
# the trees older than the first run that kept a reading have none.
DRIFT_WINDOW="$(python3 -B "$DIR/gate-cost-rows.py" window 2>&1)"
[[ "$DRIFT_WINDOW" =~ ^[0-9]+$ ]] && check "#4370 the walk reads its window from the rule" ok || { check "#4370 the walk reads its window from the rule" "the reader said '$DRIFT_WINDOW'"; DRIFT_WINDOW=12; }
make_case drift-warm-up "$(rep M $((DRIFT_WINDOW + 4)))"
readings drift-warm-up 80.0 "$HMID" "$HMID"
drifted "#3863 #4370 it reads the window's trees, passes over each without a reading, and says so" unmeasured "*suite-cold: only 2 runs had a reading in the newest $DRIFT_WINDOW*Passed over, having no row: c000000003, *, $(printf 'c%09d' "$DRIFT_WINDOW").*" drift-warm-up
got="$(run_case drift-warm-up | sed -n 's/^cost-drift-why=//p')"
[[ "$got" != *"$(printf 'c%09d' $((DRIFT_WINDOW + 1)))"* ]] && check "#4370 and names no tree older than the window" ok || check "#4370 and names no tree older than the window" "$got"
rm -f "$TMPROOT/drift-warm-up/calls"; run_case drift-warm-up > /dev/null
n="$(grep -c '^run download' "$TMPROOT/drift-warm-up/calls" || true)"
[ "$n" = 2 ] && check "#3863 #4370 so $((DRIFT_WINDOW + 4)) trees of which two hold a reading cost two downloads" ok \
  || check "#3863 #4370 so $((DRIFT_WINDOW + 4)) trees of which two hold a reading cost two downloads" "it downloaded the records of $n runs"
grep -q "^run download 1001 .*-p part-cost-rows-\*" "$TMPROOT/drift-warm-up/calls" \
  && check "#4370 the streak's download takes the run's cost rows records with its other records" ok \
  || check "#4370 the streak's download takes the run's cost rows records with its other records" "it asked: $(grep '^run download 1001' "$TMPROOT/drift-warm-up/calls")"
got="$(grep '^run download 1002 ' "$TMPROOT/drift-warm-up/calls")"
[[ "$got" == *"-p part-cold-cost-*"* ]] && [[ "$got" == *"-p part-cost-rows-*"* ]] && [[ "$got" != *part-unmeasured* ]] \
  && check "#4370 a tree read for the cost rows alone downloads its cost records and none of the streak's" ok \
  || check "#4370 a tree read for the cost rows alone downloads its cost records and none of the streak's" "it asked: $got"

make_case drift-gap "$(rep M 10)"
readings drift-gap 80.0 "$SLOW" "$SLOW"
for n in 4 5 6 7 8 9 10; do reading drift-gap "$n" 80.0 "$SLOW"; done
drifted "#3863 a tree with no reading is not counted as a pass: the next older tree is read in its place" red "*took $SLOW_S of its limit, past its line of $cold_line*(run 1002) $SLOW_S, c000000004 (run 1004) $SLOW_S*(run 1010) $SLOW_S)*" drift-gap

make_case drift-gap-short "$(rep M 9)"
readings drift-gap-short 80.0 "$SLOW" "$SLOW"
for n in 4 5 6 7 8 9; do reading drift-gap-short "$n" 80.0 "$SLOW"; done
drifted "#3863 and with no older tree to read in its place, eight readings are unmeasured, naming the tree without one" unmeasured "*suite-cold: only 8 runs had a reading*Passed over, having no row: c000000003.*" drift-gap-short

make_case drift-refused "$(rep M 9)"
readings drift-refused 80.0 "$SLOW" "$SLOW"
for n in 4 5 6 7 8 9; do reading drift-refused "$n" 80.0 "$SLOW"; done
mkdir -p "$TMPROOT/drift-refused/dl-1003/part-cold-cost-1"
printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: refused it: the line was refused (exit 2) after 0.1 s of processor time (#3167)\n' > "$TMPROOT/drift-refused/dl-1003/part-cold-cost-1/cold-cost.txt"
drifted "#3863 a note that holds no reading and no limit is a tree without a reading" unmeasured "*suite-cold: only 8 runs had a reading*Passed over, having no row: c000000003.*" drift-refused

make_case drift-two-notes "$(rep M 9)"
readings drift-two-notes 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
reading drift-two-notes 3 80.0 40.0 2
drifted "#3863 a tree whose parts handed back two cold readings is not read by either" unmeasured "*suite-cold: only 8 runs had a reading*" drift-two-notes

# A run the per run check called unmeasured still printed its readings, taken on the step clock, and
# is counted by the first of them: here 84.0 against 80.0, which is 1.050 of its limit.
make_case drift-one-unmeasured "MUMMMMMMM"
readings drift-one-unmeasured 80.0 "${HEALTHY[@]}"
rm -rf "$TMPROOT/drift-one-unmeasured/dl-1002/part-cold-cost-1"
reading drift-one-unmeasured 2 80.0 "84.0, 85.0, 84.5" 1 step
drifted "#3863 a run that went unmeasured alone is counted by its step clock reading, and one such among eight healthy is green" green "*suite-cold $HUP_S (line $cold_line)." drift-one-unmeasured

make_case drift-five-unmeasured "UMUMUMUMU"
for n in 1 3 5 7 9; do reading drift-five-unmeasured "$n" 80.0 "84.0, 85.0, 84.5" 1 step; done
for n in 2 4 6 8; do reading drift-five-unmeasured "$n" 80.0 "$HMID"; done
drifted "#3863 five of nine runs that went unmeasured alone are red together, by their step clock readings" red "*took 1.050 of its limit, past its line of $cold_line*" drift-five-unmeasured
answered "#3863 where the streak, with a measured tree between each two, is green" green "main's commit c000000002, run 1002, measured it, with 1 unmeasured tree(s) newer than it*" drift-five-unmeasured

make_case drift-one-slow "$(rep M 9)"
readings drift-one-slow 80.0 "${HEALTHY[0]}" "${HEALTHY[1]}" "${HEALTHY[2]}" 240.0 "${HEALTHY[4]}" "${HEALTHY[5]}" "${HEALTHY[6]}" "${HEALTHY[7]}" "${HEALTHY[3]}"
drifted "#3863 one run three times its limit among eight healthy ones does not fail it: that run is the per run limit's to fail" green "*suite-cold $HUP_S (line $cold_line)." drift-one-slow

make_case drift-four-slow "$(rep M 9)"
readings drift-four-slow 80.0 96.0 "$HMID" 96.0 "$HMID" 96.0 "$HMID" 96.0 "$HMID" "$HMID"
drifted "#3863 four of nine at 1.200 of their limit leave the middle one healthy, so it is green" green "*suite-cold $HMID_S (line $cold_line)." drift-four-slow

make_case drift-five-slow "$(rep M 9)"
readings drift-five-slow 80.0 "$SLOW" 48.0 "$SLOW" 48.0 "$SLOW" 48.0 "$SLOW" 48.0 "$SLOW"
drifted "#3863 five of nine at $SLOW_S are red however fast the other four were, at 0.600" red "*took $SLOW_S of its limit, past its line of $cold_line*" drift-five-slow

make_case drift-at-limit "$(rep M 9)"
readings drift-at-limit 100.0 "$AT" "$AT" "$AT" "$AT" "$AT" "$AT" "$AT" "$AT" "$AT"
drifted "#3863 the middle one at the line of $cold_line exactly is inside it" green "*suite-cold $cold_line (line $cold_line)." drift-at-limit

make_case drift-just-past "$(rep M 9)"
readings drift-just-past 100.0 "$PAST" "$PAST" "$PAST" "$PAST" "$PAST" "$PAST" "$PAST" "$PAST" "$PAST"
drifted "#3863 and at $PAST_S it is past it" red "*took $PAST_S of its limit, past its line of $cold_line*" drift-just-past


# The first reading is the one read. A run takes a second only when its first was past the limit,
# and passes alone on the least of them: 84.0 then 70.0 against 80.0 passes at 70.0, and is 1.050 here.
make_case drift-first-reading "$(rep M 9)"
for n in 1 3 5 7 9; do reading drift-first-reading "$n" 80.0 "84.0, 70.0"; done
for n in 2 4 6 8; do reading drift-first-reading "$n" 80.0 "$HMID"; done
drifted "#3863 each run is read by its first reading, never the least it passed on" red "*took 1.050 of its limit, past its line of $cold_line*" drift-first-reading

# Each run's own limit: SLOW is past the line of a limit of 80.0, and well under it of the 96.0 a
# fast runner gets.
make_case drift-own-limit "$(rep M 9)"
readings drift-own-limit 96.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
drifted "#3863 a reading is held against the limit its own run printed: $SLOW of a fast runner's 96.0 is healthy" green "*suite-cold $(share "$SLOW" 96.0) (line $cold_line)." drift-own-limit

make_case drift-newest-nine "$(rep M 21)"
readings drift-newest-nine 80.0 "${HEALTHY[@]}"
for n in 10 11 12 13 14 15 16 17 18 19 20 21; do reading drift-newest-nine "$n" 80.0 "$SLOW"; done
drifted "#3863 only the newest nine are read: twelve slow trees older than nine healthy ones are not" green "*suite-cold $HMID_S (line $cold_line)." drift-newest-nine
grep -q 'c000000010' <<< "$(sed -n 's/^cost-drift-why=//p' <<< "$(run_case drift-newest-nine)")" \
  && check "#3863 and the tenth tree is named nowhere in its answer" "the answer names c000000010" \
  || check "#3863 and the tenth tree is named nowhere in its answer" ok

# A reader that fails is not a tree without a reading: each cause is said in its own words, and
# the streak, which needs no reader, still answers. The real reader is made to fail: each run's
# records hold a FOLDER where the tool gathers the lines, so the reader is handed a folder to open.
make_case drift-reader-broken "$(rep M 9)"
readings drift-reader-broken 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
for n in 1 2 3 4 5 6 7 8 9; do mkdir -p "$TMPROOT/drift-reader-broken/dl-$((1000 + n))/cost-notes.txt/held"; done
got="$(run_case drift-reader-broken)"
case "$got" in
  "cold-streak=green"*$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why=none of main's newest "*" commits had a drafts gate cost row with a reading (0 without one), and on 9 the reader failed on its lines (c000000001, "*", c000000009: it exited 2, "*"could not be read"*) check "#3863 a reader that fails on every tree is said as that, never as trees without a reading, and the streak still answers" ok ;;
  *) check "#3863 a reader that fails on every tree is said as that, never as trees without a reading, and the streak still answers" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac

make_case drift-reader-broken-one "$(rep M 10)"
readings drift-reader-broken-one 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
mkdir -p "$TMPROOT/drift-reader-broken-one/dl-1003/cost-notes.txt/held"
drifted "#3863 one tree the reader fails on is passed over for the next older one, and the verdict names it with what the reader said" red "*took $SLOW_S of its limit, past its line of $cold_line*(run 1002) $SLOW_S, c000000004 (run 1004) $SLOW_S*(run 1010) $SLOW_S). Passed over, the reader having failed on its lines (it exited 2, *could not be read*): c000000003. One run passes alone*" drift-reader-broken-one

make_case drift-newest-slow "$(rep M 21)"
readings drift-newest-slow 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
for n in 10 11 12 13 14 15 16 17 18 19 20 21; do reading drift-newest-slow "$n" 80.0 "$HMID"; done
drifted "#3863 and nine slow trees are red however many healthy ones lie behind them" red "*took $SLOW_S of its limit, past its line of $cold_line*" drift-newest-slow

# Each question asks GitHub for four commits per run it needs, and the fake serves no more than it
# is asked for, so a tool asking for too few never reaches runs it should have read.
make_case drift-lookback "$(rep M 12)"
for n in 4 5 6 7 8 9 10 11 12; do reading drift-lookback "$n" 80.0 "$SLOW"; done
drifted "#3863 nine readings behind three trees without one are reached, because it asks for four commits per run it needs" red "*took $SLOW_S of its limit, past its line of $cold_line*c000000004 (run 1004) $SLOW_S*(run 1012) $SLOW_S). Passed over, having no row: c000000001, c000000002, c000000003. One run passes alone*" drift-lookback
make_case streak-lookback "$(rep N 10)$(rep U "$STREAK")"
answered "#3406 $STREAK unmeasured trees behind ten with no green record still turn the streak red, because the walk asks for enough commits" red "it was unmeasured on each of main's last $STREAK readable trees:*(run 1011)*(run $((1010 + STREAK)))*" streak-lookback

# Without its reader no line can be read. That is said once, as its own cause, never as trees
# without a reading, and the streak, which needs no reader, still answers. The tool is run from a
# folder holding it alone, so tools/gate-cost-rows.py is not beside it.
make_case drift-no-reader "$(rep M 9)"
readings drift-no-reader 80.0 "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW" "$SLOW"
mkdir -p "$TMPROOT/lone"
cp "$TOOL" "$TMPROOT/lone/ci-cold-cost-streak.sh"
got="$(FAKE="$TMPROOT/drift-no-reader" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" bash "$TMPROOT/lone/ci-cold-cost-streak.sh" 2> "$TMPROOT/drift-no-reader.err")"
case "$got" in
  "cold-streak=green"*$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why=tools/gate-cost-rows.py is not beside this tool, so no run's cost rows could be read and whether any has run close to its limit across main's last runs is not known. The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."$'\n'"runner-wait="*) check "#3863 a reader that is not there is said as that, never as trees without a reading, and the streak still answers" ok ;;
  *) check "#3863 a reader that is not there is said as that, never as trees without a reading, and the streak still answers" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac

drifted "#3863 with the streak red on five unmeasured trees and no reading handed back, the second check is unmeasured beside it" unmeasured "none of main's newest * commits had a drafts gate cost row with a reading*" red
drifted "#3863 main's commits that cannot be listed leave the second check unmeasured too" unmeasured "could not list main's commits*" no-commits

# EVERY ROW (#4370). Each part hands back every cost line its log printed (part-cost-rows-<part>),
# and each row is judged by the one rule. row <case> <commit number> <line> [<part>]: a line of that
# run's record. budget_row <case> <commit number> <seconds>: the scripts suite's budget note, the
# seconds of the 11 second budget; so 6.6 s is 0.600 of it and 8.8 s is 0.800. These are not
# measured: the budget is the gate's setting and the seconds are the fixture's. The note judges a
# stand-in command, so its row is held by the rule as every row is, and these cases are about the
# rule.
row(){
  local d="$TMPROOT/$1/dl-$((1000 + $2))/part-cost-rows-${4:-2}"
  mkdir -p "$d"
  printf '%s\n' "$3" >> "$d/cost-rows.txt"
}
budget_row(){ row "$1" "$2" "$(printf '2026-12-09T09:34:29.4688035Z           note: drafts gate budget on Linux, judging bash payload/hooks/test-stand-in.sh: %s s of the 11 second budget (60 percent), 6.100 s of processor time (#4328)' "$3")"; }
# The budget row's line is read from the rule, as every other row's is, and the readings near it
# are made from it, so a line Dan moves in tools/gate-cost-rows.py moves these with it.
budget_line="$(python3 -B "$DIR/gate-cost-rows.py" line budget-test-stand-in within 2>&1)"
# over_line <thousandths>: the seconds of the 11 second budget that sit that far past the line
# (the budget is the gate's setting and the seconds are the fixture's, not measured).
over_line(){ python3 -c 'import sys; print("%.3f" % (11 * (float(sys.argv[1]) + float(sys.argv[2]) / 1000)))' "$budget_line" "$1"; }
# A planted slow rise in the budget row alone (not measured, the fixture plants every reading):
# from 6.6 s to 8.4 s over nine runs, every one of
# them well inside the 11 second budget (0.600 to 0.764), the middle at 7.5 s (0.682). Each later
# push adds a run a little slower (0.009 to 0.082 of the budget past the row's line), as a change
# that adds a little each time does, and once five runs have passed the line the middle one has
# too, while every run alone passes.
make_case rise "$(rep M 18)"
readings rise 80.0 "${HEALTHY[@]}" "${HEALTHY[@]}"
RISE=()
for d in 82 73 64 55 45 36 27 18 9; do RISE+=("$(over_line "$d")"); done
RISE+=(8.4 8.2 8.0 7.8 7.5 7.3 7.1 6.8 6.6)
RISE_TOP="$(share "${RISE[0]}" 11)"
RISE_MID="$(share "${RISE[4]}" 11)"
for n in $(seq 1 18); do budget_row rise "$n" "${RISE[$((n - 1))]}"; done
pushed=0; red_at=""; first=""
for keep in 9 8 7 6 5 4 3 2 1 0; do
  # The newest <keep> commits are taken off, as if each were not pushed yet.
  cp "$TMPROOT/rise/commits.json" "$TMPROOT/rise/commits.all"
  jq --argjson k "$keep" '.[$k:]' "$TMPROOT/rise/commits.all" > "$TMPROOT/rise/commits.json"
  got="$(run_case rise)"; mv "$TMPROOT/rise/commits.all" "$TMPROOT/rise/commits.json"
  [ -n "$first" ] || first="$got"
  case "$got" in *"cost-drift=red"*) red_at="${red_at:-$pushed}" ;; esac
  pushed=$((pushed + 1))
done
case "$first" in
  *"cost-drift=green"$'\n'"cost-drift-why=every one of the drafts gate's 2 cost rows was within its line"*"budget-test-stand-in 0.682 (line $budget_line), suite-cold $HMID_S (line $cold_line)"*) check "#4370 a planted rise in one row, nine runs each well inside its limit, is green while the middle is under its line" ok ;;
  *) check "#4370 a planted rise in one row, nine runs each well inside its limit, is green while the middle is under its line" "answered: $(tr '\n' '|' <<< "$first" | cut -c1-600)" ;;
esac
[ "$red_at" = 5 ] \
  && check "#4370 as the rise goes on, each run at most $RISE_TOP of the 11 seconds, the alarm is red within nine pushes: at the fifth, when the middle passes its line of $budget_line" ok \
  || check "#4370 as the rise goes on, each run at most $RISE_TOP of the 11 seconds, the alarm is red within nine pushes: at the fifth, when the middle passes its line of $budget_line" "red at push '${red_at:-never}': $(tr '\n' '|' <<< "$got" | cut -c1-600)"
drifted "#4370 and that red names the row and its runs, and only that row as past its line" red "1 of the drafts gate's cost rows ran close to their limit over main's last runs. budget-test-stand-in: the middle one of the last 9 runs with a reading took $RISE_MID of its limit, past its line of $budget_line (newest first: c000000001 (run 1001) $RISE_TOP*Within their line: suite-cold $HMID_S (line $cold_line)." rise

# A row in the middle of its limit stays green beside a cold row that is green too.
make_case middle "$(rep M 9)"
readings middle 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do budget_row middle "$n" 5.5; done
drifted "#4370 a row in the middle of its limit is green" green "every one of the drafts gate's 2 cost rows was within its line*budget-test-stand-in 0.500 (line $budget_line)*" middle

# A YARDSTICK CANCELS RUNNER SPEED (#4991). Nine runs of the same work, five on runners three times
# as slow as the other four: 5.5 s against 16.5 s, each with its yardstick slowed alike, so every
# run is 0.500 of the budget at the MacBook's speed. Read as raw seconds the five slow ones are 1.500
# of the budget and the middle of nine is past any line under 1.5; read with the yardstick it is
# 0.500. The figures are the fixture's, not measured.
yard_row(){ row "$1" "$2" "$(printf '2026-12-13T04:31:51.1413696Z           note: drafts gate budget on Linux, judging bash payload/hooks/test-stand-in.sh: %s s of the 11 second budget (50 percent), 5.100 s of processor time; yardstick 8 wall samples %s, at 0.1000 s a sample on the personal MacBook, so 50 percent of the budget there (#4328)' "$3" "$4")"; }
make_case speeds "$(rep M 9)"
readings speeds 80.0 "${HEALTHY[@]}"
for n in 1 3 5 7 9; do yard_row speeds "$n" 16.500 "0.3000, 0.3000, 0.3000, 0.3000, 0.3000, 0.3000, 0.3000, 0.3000"; done
for n in 2 4 6 8; do yard_row speeds "$n" 5.500 "0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000"; done
drifted "#4991 nine runs of the same judgement, five on runners three times as slow, are green at 0.500 once each is read against its yardstick" green "every one of the drafts gate's 2 cost rows was within its line*budget-test-stand-in 0.500 (line $budget_line)*" speeds
# A budget note whose yardstick timed nothing, as the scripts suite prints it, in the newest tree:
# the reader fails on that tree and the walk says so, never green with one row fewer.
make_case nothing-timed "$(rep M 9)"
readings nothing-timed 80.0 "${HEALTHY[@]}"
row nothing-timed 1 '2026-12-13T04:31:51.1413696Z           note: drafts gate budget on Linux, judging bash payload/hooks/test-stand-in.sh: 5.500 s of the 11 second budget (50 percent), 5.100 s of processor time; yardstick 0 wall samples none, at 0.0950 s a sample on the personal MacBook, so no percent of the budget there (#4328)'
for n in 2 3 4 5 6 7 8 9; do yard_row nothing-timed "$n" 5.500 "0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000"; done
drifted "#4991 a tree whose budget note timed no yardstick is one the reader failed on, so the second check is not green" unmeasured "*the reader failed on its lines*budget-test-stand-in*" nothing-timed

# SHORT OF ROOM (#4970): a row whose middle leaves under 5 percent of room against its line is
# named in a warning of its own in the step's log, by tools/gate-cost-rows.py room. It is a report:
# the two answers and the exit are what they were, and a walk where every row has room prints no
# such line. The budget row's line is read from the rule and its seconds made from it, 0.020 of the
# budget under the line (the fixture's seconds, not measured).
ROOM_MARK="::warning title=Drafts gate cost rows short of room::"
room_lines(){ grep -c "^$ROOM_MARK" "$TMPROOT/$1.err" || true; }
TIGHT="$(python3 -c 'import sys; print("%.1f" % (11 * (float(sys.argv[1]) - 0.020)))' "$budget_line" 2>&1)"
TIGHT_S="$(share "$TIGHT" 11)"
check "#4970 the walk's steps log said nothing of room where the budget row sat in the middle of its limit" "$([ "$(room_lines middle)" = 0 ] && ! grep -q "short of room" "$TMPROOT/middle.err" && echo ok || echo "it said: $(grep "short of room" "$TMPROOT/middle.err" | cut -c1-400)")"
make_case tight "$(rep M 9)"
readings tight 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do budget_row tight "$n" "$TIGHT"; done
drifted "#4970 a row short of room is still within its line, so the second check is green as before" green "every one of the drafts gate's 2 cost rows was within its line*budget-test-stand-in $TIGHT_S (line $budget_line)*" tight
tight_said="$(grep "^$ROOM_MARK" "$TMPROOT/tight.err")"
# shellcheck disable=SC2254
case "$tight_said" in
  "$ROOM_MARK"*"budget-test-stand-in has "*" percent of room under its line of $budget_line: the middle one of the last 9 runs with a reading took $TIGHT_S of its limit"*) check "#4970 and the step's log names it in one warning: its room, its line and its middle" "$([ "$(room_lines tight)" = 1 ] && echo ok || echo "it printed $(room_lines tight) such lines")" ;;
  *) check "#4970 and the step's log names it in one warning: its room, its line and its middle" "it said: '${tight_said:0:500}' stderr: $(tr '\n' '|' < "$TMPROOT/tight.err" | cut -c1-500)" ;;
esac
check "#4970 that warning names no row that has room" "$([[ "$tight_said" != *suite-cold* ]] && echo ok || echo "it said: ${tight_said:0:500}")"
check "#4970 and says what to do about it, for a control as for any other row, and that a line is not moved to make room" "$([[ "$tight_said" == *"away from its line"*"a control's up"*"only Dan"* && "$tight_said" != *"Cut what the row costs"* ]] && echo ok || echo "it said: ${tight_said:0:700}")"
got="$(run_case rise)"
check "#4970 a row past its line is named there as past it, beside the red that already names it" "$([[ "$got" == *"cost-drift=red"*"exit 0" ]] && grep -q "^${ROOM_MARK}.*budget-test-stand-in is .* percent past its line of $budget_line" "$TMPROOT/rise.err" && echo ok || echo "answered: $(tr '\n' '|' <<< "$got" | cut -c1-300) stderr: $(grep "short of room" "$TMPROOT/rise.err" | cut -c1-400)")"
# A room reader that fails is said as that, in a warning of its own, never left as a silence that
# reads as every row having room; the answers still stand. The tool is run from a folder where the
# reader beside it is the real one for every mode but room, which is made to fail.
mkdir -p "$TMPROOT/no-room"
cp "$TOOL" "$TMPROOT/no-room/ci-cold-cost-streak.sh"
cat > "$TMPROOT/no-room/gate-cost-rows.py" <<PY
import subprocess, sys
if sys.argv[1:2] == ["room"]:
    print("made to fail by the suite", file=sys.stderr)
    sys.exit(3)
sys.exit(subprocess.call([sys.executable, "-B", "$DIR/gate-cost-rows.py"] + sys.argv[1:]))
PY
got="$(FAKE="$TMPROOT/tight" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" bash "$TMPROOT/no-room/ci-cold-cost-streak.sh" 2> "$TMPROOT/no-room.err"; echo "exit $?")"
check "#4970 a room reader that fails is said in a warning of its own, and both answers still stand" "$([[ "$got" == *"cost-drift=green"*"exit 0" ]] && grep -q "^::warning title=Drafts gate cost rows short of room not read::tools/gate-cost-rows.py room exited 3, saying: made to fail by the suite" "$TMPROOT/no-room.err" && [ "$(room_lines no-room)" = 0 ] && echo ok || echo "answered: $(tr '\n' '|' <<< "$got" | cut -c1-300) stderr: $(grep -i "room" "$TMPROOT/no-room.err" | cut -c1-400)")"

# suite-live (#4870), this tree's own copy of the suite, fails no run alone, so a sustained rise
# past its line is red here with its own advice, and never says a pull request will fail on it.
# Its line is read from the rule, as the cold row's is, and its readings are made from it.
live_line="$(python3 -B "$DIR/gate-cost-rows.py" line suite-live within 2>&1)"
[[ "$live_line" =~ ^0\.[0-9]{3}$ ]] && [ "$live_line" != 0.000 ] \
  && check "#4870 the rule the walk reads holds a line for the live suite's row, a share of its limit under one" ok \
  || check "#4870 the rule the walk reads holds a line for the live suite's row, a share of its limit under one" "it said '$live_line'"
LIVE_ROW(){ printf '2026-12-10T09:34:29.4688035Z           note: drafts gate costs on Linux, every case but suite-cold: suite-live %s (11.54 s of processor time, unit 0.170 s, ceiling 80.0, samples %s; seconds per reading 11.538; yardstick per reading 0.1718 median of 7; yardstick 7 samples 0.1718, 0.1912, 0.1706, 0.1795, 0.1899, 0.1714, 0.1699; yardstick least 0.1699, median 0.1718, greatest 0.1912) (#3170)' "$1" "$1"; }
LSLOW="$(python3 -c 'import sys; print("%.1f" % (80 * float(sys.argv[1]) + 1.36))' "$live_line")"; LSLOW_S="$(share "$LSLOW" 80.0)"
LMID="$(python3 -c 'import sys; print("%.1f" % (80 * float(sys.argv[1]) - 9.44))' "$live_line")"; LMID_S="$(share "$LMID" 80.0)"
make_case drift-live "$(rep M 9)"
readings drift-live 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do row drift-live "$n" "$(LIVE_ROW "$LSLOW")"; done
drifted "#4870 nine runs of this tree's own suite past the live line are red with that row's advice" red "1 of the drafts gate's cost rows ran close to their limit over main's last runs. suite-live: the middle one of the last 9 runs with a reading took $LSLOW_S of its limit, past its line of $live_line*suite-live judges this tree's own copy of the claude-sync suite, and no single run fails on it, so this is where its cost growing is seen: cut what judging the suite costs, in the suite or in the gate (#4870).*Within their line: suite-cold $HMID_S (line $cold_line)." drift-live
case "$(run_case drift-live)" in
  *"fails a pull request"*) check "#4870 that red never says a pull request will fail on the live suite's row" "answered: $(run_case drift-live | tr '\n' '|' | cut -c1-600)" ;;
  *) check "#4870 that red never says a pull request will fail on the live suite's row" ok ;;
esac
make_case drift-live-ok "$(rep M 9)"
readings drift-live-ok 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do row drift-live-ok "$n" "$(LIVE_ROW "$LMID")"; done
drifted "#4870 and nine under it are green beside the cold row" green "every one of the drafts gate's 2 cost rows was within its line*suite-live $LMID_S (line $live_line)*" drift-live-ok

# A row with no reading in some trees is unmeasured, named, and never counted within its limit,
# however green the other rows are: here the budget row is missing from four of nine trees.
make_case one-row-short "$(rep M 9)"
readings one-row-short 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5; do budget_row one-row-short "$n" 5.5; done
drifted "#4370 a row with readings in only five trees is unmeasured beside a green row, naming the trees without it" unmeasured "1 of the drafts gate's cost rows had fewer than the 9 runs with a reading it needs*budget-test-stand-in: only 5 runs had a reading*passed over, having no reading of it: c000000006 (run 1006), c000000007 (run 1007), c000000008 (run 1008), c000000009 (run 1009)*Within their line: suite-cold $HMID_S (line $cold_line).*" one-row-short

# Trees from before #4370 handed back the cold line alone. The cold row is read from them, and a
# newer row is passed over in them, never counted, as far as the window and no further.
make_case transition "$(rep M 18)"
readings transition 80.0 "${HEALTHY[@]}" "${HEALTHY[@]}"
for n in 1 2 3; do budget_row transition "$n" 5.5; done
drifted "#4370 the trees from before every row was handed on judge the cold row and leave a newer row unmeasured" unmeasured "*budget-test-stand-in: only 3 runs had a reading*Within their line: suite-cold $HMID_S (line $cold_line).*" transition
rm -f "$TMPROOT/transition/calls"; run_case transition > /dev/null
n="$(grep -c '^run download' "$TMPROOT/transition/calls" || true)"
[ "$n" = "$DRIFT_WINDOW" ] && check "#4370 and it reads no further than the window's $DRIFT_WINDOW trees, looking for the newer row's readings" ok \
  || check "#4370 and it reads no further than the window's $DRIFT_WINDOW trees, looking for the newer row's readings" "it downloaded the records of $n runs"

# WARN ONLY (#4991, Dan's decisions of 2026-12-14). The rows above use a budget note for a stand-in
# command, a row the rule judges as every row is judged, so they show the other rows still turn
# the cost trend alarm red. A row on warn only is watched until nine runs of main carry a reading of it,
# and the second check stays green on the other rows; with nine it is red, so it cannot stay warn
# only for good. No row is on warn only now, so the tool is run from a folder whose reader puts
# own-suite-folder back on it with no line of its own. The figures are the fixture's, not measured.
pr_row(){ row "$1" "$2" "$(printf '2026-12-09T09:34:29.4688035Z           note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-opening-check.sh: %s s of the 11 second budget (60 percent), 6.100 s of processor time (#4328)' "$3")"; }
pr_yard_row(){ row "$1" "$2" "$(printf '2026-12-13T04:31:51.1413696Z           note: drafts gate budget on Linux, judging bash payload/hooks/test-pr-opening-check.sh: %s s of the 11 second budget (50 percent), 5.100 s of processor time; yardstick 8 wall samples 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, 0.1000, at 0.1000 s a sample on the personal MacBook, so 50 percent of the budget there (#4328)' "$3")"; }
# folder_row <case> <commit number> <reading>: own-suite-folder's reading of a limit of 36.0, so 25.2
# is 0.700 of it and 39.6 is 1.100.
folder_row(){ row "$1" "$2" "$(printf '2026-12-14T09:34:29.4688035Z           note: drafts gate costs on Linux, every case but suite-cold: own-suite-folder %s (2.10 s of processor time, unit 0.083 s, ceiling 36.0, samples %s; seconds per reading 2.100; yardstick per reading 0.0832 from 7; yardstick 7 samples 0.0832, 0.0840, 0.0851, 0.0839, 0.0845, 0.0836, 0.0848; yardstick least 0.0832, median 0.0840, greatest 0.0851) (#3170)' "$3" "$3")"; }
WARN_MARK="::warning title=Drafts gate cost row on warn only past its line::"
mkdir -p "$TMPROOT/warn-only"
cp "$TOOL" "$TMPROOT/warn-only/ci-cold-cost-streak.sh"
cat > "$TMPROOT/warn-only/gate-cost-rows.py" <<PY
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate_cost_rows", "$DIR/gate-cost-rows.py")
rows = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rows)
rows.ROW_LINES.pop("own-suite-folder", None)
rows.WARN_ONLY["own-suite-folder"] = (None, "a reading of it")
sys.exit(rows.main(sys.argv[1:]))
PY
REAL_TOOL="$TOOL"; TOOL="$TMPROOT/warn-only/ci-cold-cost-streak.sh"
make_case warn-eight "$(rep M 9)"
readings warn-eight 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8; do folder_row warn-eight "$n" 39.6; done
drifted "#4991 the folder row past its line in eight of nine runs is watched, and the second check is green, saying it is on warn only" green "every one of the drafts gate's 1 cost rows was within its line*: suite-cold $HMID_S (line $cold_line). On warn only, turning nothing red until their line is fitted (#4991): own-suite-folder 8 of 9 runs, warn only." warn-eight
check "#4991 and a watched row raises no warning" "$(! grep -q "^${WARN_MARK}" "$TMPROOT/warn-eight.err" && echo ok || echo "stderr: $(grep "warn only" "$TMPROOT/warn-eight.err" | cut -c1-400)")"
make_case warn-ended "$(rep M 9)"
readings warn-ended 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do folder_row warn-ended "$n" 25.2; done
drifted "#4991 once nine runs of main carry a reading of the folder row and it is still on warn only, the second check is red, saying apart from any row run close to its limit that its line is to be fitted" red "1 of the drafts gate's cost rows has ended its warn only, so its line is to be fitted before the cost trend alarm clears. own-suite-folder: its warn only has ended*fit its line*WARN_ONLY*Within their line: suite-cold $HMID_S (line $cold_line)." warn-ended
case "$(run_case warn-ended)" in
  *"ran close to their limit"*) check "#4991 and never counts that row among rows that ran close to their limit" "answered: $(run_case warn-ended | tr '\n' '|' | cut -c1-600)" ;;
  *) check "#4991 and never counts that row among rows that ran close to their limit" ok ;;
esac
# A row run close to its limit beside a row whose warn only ended: each is counted and worded apart.
make_case warn-and-rise "$(rep M 9)"
readings warn-and-rise 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do folder_row warn-and-rise "$n" 25.2; budget_row warn-and-rise "$n" "$(over_line 50)"; done
drifted "#4991 a row past its line beside a row whose warn only ended is red, each counted in its own sentence" red "1 of the drafts gate's cost rows ran close to their limit over main's last runs. budget-test-stand-in: *1 of the drafts gate's cost rows has ended its warn only, so its line is to be fitted before the cost trend alarm clears. own-suite-folder: its warn only has ended*" warn-and-rise
case "$(run_case warn-ended)" in
  *"fails a pull request"*|*"One run passes alone"*) check "#4991 that red gives the row's own instruction, not the advice for a row that ran close to its limit" "answered: $(run_case warn-ended | tr '\n' '|' | cut -c1-600)" ;;
  *) check "#4991 that red gives the row's own instruction, not the advice for a row that ran close to its limit" ok ;;
esac
make_case warn-only-rows "$(rep M 9)"
for n in 1 2 3 4 5 6 7 8; do folder_row warn-only-rows "$n" 25.2; done
drifted "#4991 a walk whose only row is on warn only is not green, since no row was judged" unmeasured "*no row but those on warn only*" warn-only-rows
TOOL="$REAL_TOOL"
folder_line="$(python3 -B "$DIR/gate-cost-rows.py" line own-suite-folder within 2>&1)"
make_case folder-fitted "$(rep M 9)"
readings folder-fitted 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do folder_row folder-fitted "$n" 39.6; done
drifted "#4991 the real folder row at 1.100 of its limit on nine runs is green under its fitted line of $folder_line, judged beside the other rows and not on warn only" green "every one of the drafts gate's 2 cost rows was within its line*own-suite-folder 1.100 (line $folder_line)*suite-cold $HMID_S (line $cold_line)." folder-fitted
pr_line="$(python3 -B "$DIR/gate-cost-rows.py" line budget-test-pr-opening-check within 2>&1)"
make_case pr-under "$(rep M 9)"
readings pr-under 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do pr_yard_row pr-under "$n" 5.500; done
drifted "#4991 the real budget row under its line of $pr_line on nine runs is green, judged beside the other rows and not on warn only" green "every one of the drafts gate's 2 cost rows was within its line*: budget-test-pr-opening-check 0.500 (line $pr_line), suite-cold $HMID_S (line $cold_line)." pr-under
make_case pr-past "$(rep M 9)"
readings pr-past 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do pr_row pr-past "$n" 13.200; done
drifted "#4991 the real budget row past its line on nine runs read without a yardstick is red, as any row past its line" red "1 of the drafts gate's cost rows ran close to their limit over main's last runs. budget-test-pr-opening-check: the middle one of the last 9 runs with a reading took 1.200 of its limit, past its line of $pr_line*" pr-past
check "#4991 and the step's log raises no warn only warning for it" "$(! grep -q "^${WARN_MARK}" "$TMPROOT/pr-past.err" && echo ok || echo "stderr: $(grep "warn only" "$TMPROOT/pr-past.err" | cut -c1-400)")"

# A newer run hands the cold line on in both records: it is one reading, not two.
make_case both-records "$(rep M 9)"
readings both-records 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do mkdir -p "$TMPROOT/both-records/dl-$((1000 + n))/part-cost-rows-1"; cp "$TMPROOT/both-records/dl-$((1000 + n))/part-cold-cost-1/cold-cost.txt" "$TMPROOT/both-records/dl-$((1000 + n))/part-cost-rows-1/cost-rows.txt"; done
drifted "#4370 the cold line handed on in both records is read once" green "*suite-cold $HMID_S (line $cold_line)." both-records

# suite-warm's cache goes unfilled now and then (15 of 79 saved main logs), and the row then prints
# a reading of another case. Short of its runs for that alone, it is named and not judged, and the
# answer is unmeasured, so settle counts the push: nothing else watches a cache that stays unfilled.
WARM_LINE(){ printf '2026-12-09T09:34:29.4688035Z           note: drafts gate costs on Linux, every case but suite-cold: suite-warm %s (0.34 s of processor time, unit 0.160 s, ceiling 6.0, samples %s%s; seconds per reading 0.336; yardstick per reading 0.1600 from 7; yardstick 7 samples 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600, 0.1600; yardstick least 0.1600, median 0.1600, greatest 0.1600) (#3170)' "$1" "$1" "$2"; }
make_case warm-unfilled "$(rep M "$DRIFT_WINDOW")"
readings warm-unfilled 80.0 "${HEALTHY[@]}" "$HMID" "$HMID" "$HMID"
for n in $(seq 1 "$DRIFT_WINDOW"); do
  if [ $((n % 3)) = 0 ]; then row warm-unfilled "$n" "$(WARM_LINE 2.1 "; the cache was never filled, the judgement that fills it having run out of the gate's seconds after 11.2 s, so the first reading here filled it")"
  else row warm-unfilled "$n" "$(WARM_LINE 2.1 "")"; fi
done
drifted "#4370 a row whose cache went unfilled in a third of the window is named and not judged, and the answer is unmeasured so the push is counted" unmeasured "1 of the drafts gate's cost rows had its cache go unfilled in too many of main's newest*suite-warm: only 8 runs*Within their line: suite-cold $HMID_S (line $cold_line).*" warm-unfilled

# A control is held past its limit: red when its middle falls under its line, a margin of 20
# percent past the limit, as it nears passing a gate it must fail.
CTRL_LINE(){ printf '2026-12-09T09:34:29.4688035Z           note: drafts gate costs on Linux, every case but suite-cold: slow-reader %s (11.54 s of processor time, unit 0.170 s, ceiling 40.0, samples %s; seconds per reading 11.538; yardstick per reading 0.1699 from 7; yardstick 7 samples 0.1718, 0.1912, 0.1706, 0.1795, 0.1899, 0.1714, 0.1699; yardstick least 0.1699, median 0.1718, greatest 0.1912; held past this ceiling, a control) (#3170)' "$1" "$1"; }
make_case control "$(rep M 9)"
readings control 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do row control "$n" "$(CTRL_LINE 44.0)"; done
drifted "#4370 a control reading only 1.100 of its limit over nine runs is red, each run having passed alone" red "*slow-reader: the middle one of the last 9 runs with a reading took 1.100 of its limit, under its line of 1.200, a control held to read past its limit*" control
make_case control-far "$(rep M 9)"
readings control-far 80.0 "${HEALTHY[@]}"
for n in 1 2 3 4 5 6 7 8 9; do row control-far "$n" "$(CTRL_LINE 76.0)"; done
drifted "#4370 a control well past its limit is green" green "*slow-reader 1.900 (line 1.200)*" control-far

# The note the tool reads is the note the suite prints, the part's log holds and the workflow keeps
# (L100): the parts job keeps what tools/gate-cost-rows.py keep picks out of its log, and the
# reader gives the limit and the readings of a real one. The line is run 46129304113's, read from
# GitHub's log on 2026-11-28: 68.4 units against a limit of 80.0.
miss=""
# shellcheck disable=SC2016
grep -qF "printf 'drafts gate on %s, bash tests/test-claude-sync.sh%s from an empty cache: %s (#3167)'" "$GATE_SUITE" \
  || miss="$miss the drafts gate's cost sync suite no longer prints the cold note in these words;"
grep -qF 'python3 -B tools/gate-cost-rows.py keep "$RUNNER_TEMP/run-all-tests.log"' "$DIR/../.github/workflows/tests.yml" \
  || miss="$miss the workflow does not keep what tools/gate-cost-rows.py keep picks out of the part's log;"
real="$TMPROOT/real-note.txt"
printf '%s\n' "2026-11-28T09:34:29.4688035Z           note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 68.4 (10.66 s of processor time, unit 0.156 s, ceiling 80.0, samples 68.4; seconds per reading 10.664; yardstick per reading 0.1559 median of 7; yardstick 7 samples 0.1642, 0.1578, 0.1531, 0.1559, 0.1536, 0.1626, 0.1505; yardstick least 0.1505, median 0.1559, greatest 0.1642; ceiling by the runner's speed, 1.178 times 53.5 units and 2.25 s over the unit, the unit read as no faster than 0.0768 s) (#3167)" > "$real"
printf '2026-11-28T09:34:29.4Z ok  payload/hooks/test-other.sh\n' >> "$real.log"; cat "$real" >> "$real.log"
kept_line="$(python3 -B "$DIR/gate-cost-rows.py" keep "$real.log" 2>&1)"
[ "$kept_line" = "$(cat "$real")" ] || miss="$miss keep picked '$kept_line' out of a log holding the real note;"
make_case drift-real "$(rep M 9)"
for n in 1 2 3 4 5 6 7 8 9; do mkdir -p "$TMPROOT/drift-real/dl-$((1000 + n))/part-cost-rows-4"; cp "$real" "$TMPROOT/drift-real/dl-$((1000 + n))/part-cost-rows-4/cost-rows.txt"; done
# The real note is read as 0.855 whatever the line: green under a line of 0.855 or more, red past it.
case "$(run_case drift-real)" in *"cost-drift=green"*"suite-cold 0.855 (line $cold_line)"*|*"cost-drift=red"*"took 0.855 of its limit, past its line of $cold_line"*) ;; *) miss="$miss nine trees holding that real note were not read as 0.855 of the limit each;" ;; esac
[ -z "$miss" ] && check "#3863 #4370 the second check reads the lines the drafts gate's cost sync suite prints and the workflow keeps, a real one included" ok \
  || check "#3863 #4370 the second check reads the lines the drafts gate's cost sync suite prints and the workflow keeps, a real one included" "${miss# }"

# The words it finds the case by are the words the suite prints and run-all-tests records (L100):
# cost_case prints "SUITE-PART-UNMEASURED <issue>: <check name>: ...", the cold case passes #3406 and
# a name starting "bash tests/test-claude-sync.sh is judged within", and run-all-tests records the
# line after "SUITE-PART-UNMEASURED " under the suite's own file name.
marker="$(sed -n 's/^MARKER="\(.*\)"$/\1/p' "$TOOL")"
suite_name="$(sed -n 's/^SUITE="\(.*\)"$/\1/p' "$TOOL")"
miss=""
[ "$marker" = "#3406: bash tests/test-claude-sync.sh is judged within" ] || miss="$miss the tool's MARKER is '$marker';"
[ "$suite_name" = "$(basename "$GATE_SUITE")" ] || miss="$miss the tool's SUITE is '$suite_name';"
cold_call="$(grep -F 'cost_case "bash tests/test-claude-sync.sh is judged within $cold_within on' "$GATE_SUITE" || true)"
grep -qF '"$cost" "#3406"' <<< "$cold_call" \
  || miss="$miss the drafts gate's cost sync suite's cold case is not reported through cost_case under #3406;"
# shellcheck disable=SC2016
grep -qF '"unmeasured: "*) echo "SUITE-PART-UNMEASURED ${3:-#3170}: $1: ${2#unmeasured: }"' "$GATE_HARNESS" \
  || miss="$miss cost_case does not print SUITE-PART-UNMEASURED <issue>: <name>: <why>;"
grep -qF "sed -n 's/^SUITE-PART-UNMEASURED //p'" "$RUNNER" \
  || miss="$miss run-all-tests no longer records the line after SUITE-PART-UNMEASURED;"
[ -z "$miss" ] && check "#3406 the tool finds the case by the words the drafts gate's cost sync suite prints and run-all-tests records" ok \
  || check "#3406 the tool finds the case by the words the drafts gate's cost sync suite prints and run-all-tests records" "${miss# }"

# THE RUNNER WAIT (#4523). Each full run keeps its slowest job's wait for a runner (the runner-wait
# artifact, from the fan in), and over main's newest nine trees that kept one the middle wait is
# held to 60 seconds, a setting, not measured. Every figure below is made up for the case it serves.
WAIT_RUNS="$(sed -n 's/^WAIT_RUNS=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
WAIT_LIMIT="$(sed -n 's/^WAIT_LIMIT=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
[ "$WAIT_RUNS/$WAIT_LIMIT" = "9/60" ] \
  && check "#4523 the tool holds the runner wait check's two settings, nine runs and 60 seconds" ok \
  || check "#4523 the tool holds the runner wait check's two settings, nine runs and 60 seconds" "read '$WAIT_RUNS' runs and a limit of '$WAIT_LIMIT' from $TOOL"
# waited <case> <commit number> <what its record holds as the wait>: that commit's run kept it.
waited(){
  local d="$TMPROOT/$1/dl-$((1000 + $2))/runner-wait"
  mkdir -p "$d"
  printf 'slowest-wait=%s\nslowest-job=suites part 3\n' "$3" > "$d/runner-wait.txt"
}
# waits <case> <wait of commit 1> <of commit 2> ...: one each, newest first.
waits(){ local c="$1" n=0 w; shift; for w in "$@"; do n=$((n + 1)); waited "$c" "$n" "$w"; done; }
waited_answer(){ # waited_answer <check name> <answer> <a pattern the why must match> <case>
  local got
  got="$(run_case "$4" | grep -E '^(runner-wait|exit )')"
  # shellcheck disable=SC2254
  case "$got" in
    "runner-wait=$2"$'\n'"runner-wait-why="$3$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-900) stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-600)" ;;
  esac
}

make_case wait-slow "$(rep M 9)"
waits wait-slow 75 140 62 61 377 10 4 3 2
waited_answer "#4523 nine runs whose middle slowest wait is 61 seconds are slow" slow "the middle one of main's last 9 trees with a runner wait waited 61s, over 60s*c000000001 (run 1001) 75s*c000000009 (run 1009) 2s*" wait-slow

make_case wait-spell "$(rep M 9)"
waits wait-spell 377 95 88 70 5 4 3 2 2
waited_answer "#4523 four runs that waited long among nine are green: one spell of overlapping runs does not move the middle" green "the middle one of main's last 9 trees with a runner wait waited 5s, at or under 60s*" wait-spell

make_case wait-at-limit "$(rep M 9)"
waits wait-at-limit 60 60 60 60 60 60 60 60 60
waited_answer "#4523 a middle wait of exactly 60 seconds is green: slow is over the limit, not at it" green "*waited 60s, at or under 60s*" wait-at-limit
make_case wait-just-over "$(rep M 9)"
waits wait-just-over 61 61 61 61 61 61 61 61 61
waited_answer "#4523 and 61 is slow" slow "*waited 61s, over 60s*" wait-just-over

make_case wait-eight "$(rep M 9)"
waits wait-eight 300 300 300 300 300 300 300 300
waited_answer "#4523 eight trees with a wait, every one long, is unmeasured: fewer than nine is no verdict" unmeasured "only 8 of main's newest * commits had a runner wait (1 without one: c000000009), fewer than the 9 it needs*" wait-eight

# The state on the day this ships: no run has kept a wait yet. It stops looking at the fourth tree
# without one, so the walk is not made longer by it.
make_case wait-none "$(rep M 9)"
waited_answer "#4523 trees whose runs kept no wait are unmeasured, never green, and it stops looking at the fourth" unmeasured "only 0 of main's newest * commits had a runner wait (4 without one: c000000001, c000000002, c000000003, c000000004), where it stopped looking*" wait-none

# Only main's newest trees are read (L171): long waits behind nine short ones say nothing now.
make_case wait-newest-short "$(rep M 12)"
waits wait-newest-short 5 5 5 5 5 5 5 5 5 300 300 300
waited_answer "#4523 nine short waits are green however many long ones lie behind them" green "*waited 5s, at or under 60s*" wait-newest-short
make_case wait-newest-long "$(rep M 12)"
waits wait-newest-long 300 300 300 300 300 300 300 300 300 5 5 5
waited_answer "#4523 and nine long waits are slow however many short ones lie behind them" slow "*waited 300s, over 60s*" wait-newest-long

# A record that does not hold a whole number of seconds is no reading: passed over and named.
make_case wait-unreadable "$(rep M 10)"
waits wait-unreadable 5 soon 5 5 5 5 5 5 5 5
waited_answer "#4523 a kept wait that is not a whole number of seconds is passed over, named, and the next older tree read in its place" green "*waited 5s, at or under 60s*Passed over, having no wait that could be read: c000000002.*" wait-unreadable

# The wait needs no reader of the cold note: with that reader gone it still answers.
make_case wait-no-reader "$(rep M 9)"
waits wait-no-reader 5 5 5 5 5 5 5 5 5
got="$(FAKE="$TMPROOT/wait-no-reader" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" bash "$TMPROOT/lone/ci-cold-cost-streak.sh" 2> "$TMPROOT/wait-no-reader.err")"
case "$got" in
  *$'\n'"cost-drift=unmeasured"$'\n'*$'\n'"runner-wait=green"$'\n'"runner-wait-why=the middle one of main's last 9 trees with a runner wait waited 5s"*) check "#4523 the runner wait is answered where the cold note's reader is missing" ok ;;
  *) check "#4523 the runner wait is answered where the cold note's reader is missing" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac
waited_answer "#4523 main's commits that cannot be listed leave the runner wait unmeasured too" unmeasured "could not list main's commits*" no-commits

# THE SECOND CHECK, UNANSWERED TOO LONG (#3863). `settle` is run after every walk: it counts
# the pushes to main in a row on which the second check gave no green or red answer, from the count
# the push before kept (STREAK_RECORD, which the workflow carries from run to run), and at
# DRIFT_UNANSWERED of them the answer is red.
UNANSWERED="$(sed -n 's/^DRIFT_UNANSWERED=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
[ "$UNANSWERED" = "20" ] \
  && check "#3863 the tool holds the setting for how many pushes in a row the second check may go unanswered, twenty" ok \
  || check "#3863 the tool holds the setting for how many pushes in a row the second check may go unanswered, twenty" "read '$UNANSWERED' from $TOOL"
[[ "$UNANSWERED" =~ ^[0-9]+$ ]] || UNANSWERED=20
# walk_kept <case> <file>: the walk's answers for a case, kept in a file as the workflow keeps them.
# Prints the walk's exit status.
walk_kept(){ FAKE="$TMPROOT/$1" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" bash "$TOOL" > "$2" 2> "$TMPROOT/$1.err"; echo $?; }
# settled <walk file> <the walk's exit status> <record>: one push, settled against what the push
# before kept in <record>, which it then replaces. The six lines, then "exit <code>".
settled(){
  local out rc
  out="$(STREAK_RECORD="$3" bash "$TOOL" settle "$1" "$2" 2> "$TMPROOT/settle.err")"; rc=$?
  printf '%s\nexit %s\n' "$out" "$rc"
}
# in_a_row <walk file> <exit status> <record> <n>: n pushes in a row with that walk; the last answer.
in_a_row(){ local k=0 got=""; while [ "$k" -lt "$4" ]; do got="$(settled "$1" "$2" "$3")"; k=$((k + 1)); done; printf '%s\n' "$got"; }
drift_of(){ grep -E '^(cost-drift|exit )'; }

W8="$TMPROOT/walk-eight.out"; W8_RC="$(walk_kept drift-eight "$W8")"
WGREEN="$TMPROOT/walk-healthy.out"; WGREEN_RC="$(walk_kept drift-healthy "$WGREEN")"
WSLOW="$TMPROOT/walk-slow.out"; WSLOW_RC="$(walk_kept drift-slow "$WSLOW")"

# THE FILL. After the check arrives, nine trees must come to have a reading before it can answer,
# and every push until then is honestly unmeasured: none of those may be red.
rec="$TMPROOT/kept-fill.txt"; rm -f "$rec"
first="$(settled "$W8" "$W8_RC" "$rec")"
# shellcheck disable=SC2254
case "$first" in
  "cold-streak=green"$'\n'"cold-streak-why=main's commit c000000001"*$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why=1 of the drafts gate's cost rows had fewer than the 9 runs"*" That is 1 push(es) to main in a row with no green or red answer from this check; the cost trend alarm turns red at $UNANSWERED. Nothing was kept from an earlier push, so the count starts here."$'\n'"runner-wait="*$'\n'"exit 0")
    check "#3863 the first push after the check arrives, with nothing kept, is unmeasured and counted as one" ok ;;
  *) check "#3863 the first push after the check arrives, with nothing kept, is unmeasured and counted as one" "answered: $(tr '\n' '|' <<< "$first" | cut -c1-900) stderr: $(tr '\n' '|' < "$TMPROOT/settle.err" | cut -c1-300)" ;;
esac
[ "$(sed -n 's/^unanswered-in-a-row=//p' "$rec" 2> /dev/null)" = "1" ] \
  && check "#3863 and it keeps that count for the next push" ok \
  || check "#3863 and it keeps that count for the next push" "the record holds: $(tr '\n' '|' < "$rec" 2> /dev/null | cut -c1-300)"
bad=""; k=1
while [ "$k" -lt $((UNANSWERED - 1)) ]; do
  k=$((k + 1))
  got="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
  # shellcheck disable=SC2254
  case "$got" in
    "cost-drift=unmeasured"$'\n'"cost-drift-why=1 of the drafts gate's cost rows had fewer than the 9 runs"*" That is $k push(es) to main in a row with no green or red answer from this check; the cost trend alarm turns red at $UNANSWERED."$'\n'"exit 0") ;;
    *) bad="$bad push $k answered $(tr '\n' '|' <<< "$got" | cut -c1-300);" ;;
  esac
done
[ -z "$bad" ] && [ "$k" -eq $((UNANSWERED - 1)) ] \
  && check "#3863 every push of the fill up to one short of the setting is unmeasured, naming its count, and none is red" ok \
  || check "#3863 every push of the fill up to one short of the setting is unmeasured, naming its count, and none is red" "${bad:-counted to $k}"
at="$(settled "$W8" "$W8_RC" "$rec")"
# shellcheck disable=SC2254
case "$at" in
  "cold-streak=green"$'\n'"cold-streak-why=main's commit c000000001"*$'\n'"cost-drift=red"$'\n'"cost-drift-why=this check has given no green or red answer on $UNANSWERED pushes to main in a row, and at $UNANSWERED the cost trend alarm turns red"*"On this push: 1 of the drafts gate's cost rows had fewer than the 9 runs"*"suite-cold: only 8 runs had a reading"*$'\n'"exit 0")
    check "#3863 at the setting it is red, naming the count and what this push found, and the first check's answer is as the walk gave it" ok ;;
  *) check "#3863 at the setting it is red, naming the count and what this push found, and the first check's answer is as the walk gave it" "answered: $(tr '\n' '|' <<< "$at" | cut -c1-900)" ;;
esac
after="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$after" in
  "cost-drift=red"$'\n'"cost-drift-why=this check has given no green or red answer on $((UNANSWERED + 1)) pushes to main in a row"*$'\n'"exit 0")
    check "#3863 and it stays red on the next unanswered push, the count going on" ok ;;
  *) check "#3863 and it stays red on the next unanswered push, the count going on" "answered: $(tr '\n' '|' <<< "$after" | cut -c1-400)" ;;
esac

# A GREEN OR RED ANSWER IN BETWEEN starts the count again: the check answered, which is all the
# count asks. Each walk's own answer passes through as the walk gave it.
rec="$TMPROOT/kept-reset.txt"; rm -f "$rec"
in_a_row "$W8" "$W8_RC" "$rec" $((UNANSWERED - 1)) > /dev/null
green="$(settled "$WGREEN" "$WGREEN_RC" "$rec" | drift_of)"
kept_green="$(sed -n 's/^unanswered-in-a-row=//p' "$rec" 2> /dev/null)"
then="$(in_a_row "$W8" "$W8_RC" "$rec" $((UNANSWERED - 1)) | drift_of)"
# shellcheck disable=SC2254
case "$green/$kept_green/$then" in
  "cost-drift=green"$'\n'"cost-drift-why=every one of the drafts gate's 1 cost rows was within its line"*"suite-cold $HMID_S (line $cold_line)"*$'\n'"exit 0/0/cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0")
    check "#3863 a green answer in between starts the count again, so one short of the setting on each side of it is never red" ok ;;
  *) check "#3863 a green answer in between starts the count again, so one short of the setting on each side of it is never red" "green: $(tr '\n' '|' <<< "$green" | cut -c1-200) kept: '$kept_green' then: $(tr '\n' '|' <<< "$then" | cut -c1-300)" ;;
esac
slow="$(settled "$WSLOW" "$WSLOW_RC" "$rec" | drift_of)"
kept_slow="$(sed -n 's/^unanswered-in-a-row=//p' "$rec" 2> /dev/null)"
then="$(in_a_row "$W8" "$W8_RC" "$rec" $((UNANSWERED - 1)) | drift_of)"
# shellcheck disable=SC2254
case "$slow/$kept_slow/$then" in
  "cost-drift=red"$'\n'"cost-drift-why=1 of the drafts gate's cost rows ran close to their limit"*"took $SLOW_S of its limit, past its line of $cold_line"*$'\n'"exit 0/0/cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0")
    check "#3863 a red answer for running slow is an answer too: it stays that red, in its own words, and starts the count again" ok ;;
  *) check "#3863 a red answer for running slow is an answer too: it stays that red, in its own words, and starts the count again" "slow: $(tr '\n' '|' <<< "$slow" | cut -c1-200) kept: '$kept_slow' then: $(tr '\n' '|' <<< "$then" | cut -c1-300)" ;;
esac

# A KEPT COUNT THAT IS GONE. The workflow hands back nothing where the count it kept has expired,
# and a count that cannot be read is no count: each starts again at one, and says which it was.
rec="$TMPROOT/kept-expired.txt"; rm -f "$rec"
in_a_row "$W8" "$W8_RC" "$rec" $((UNANSWERED - 1)) > /dev/null
rm -f "$rec"
got="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$got" in
  "cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is 1 push(es) to main in a row"*" Nothing was kept from an earlier push, so the count starts here."$'\n'"exit 0")
    check "#3863 a kept count that expired, so nothing is handed back, starts the count again at one and says nothing was kept" ok ;;
  *) check "#3863 a kept count that expired, so nothing is handed back, starts the count again at one and says nothing was kept" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
printf 'unanswered-in-a-row=many\n' > "$rec"
got="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$got" in
  "cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is 1 push(es) to main in a row"*" What the push before kept could not be read as a count, so the count starts here."$'\n'"exit 0")
    check "#3863 a kept count that cannot be read is said as that, and the count starts again at one" ok ;;
  *) check "#3863 a kept count that cannot be read is said as that, and the count starts again at one" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
mkdir -p "$TMPROOT/kept-is-a-folder.txt/held"
got="$(settled "$W8" "$W8_RC" "$TMPROOT/kept-is-a-folder.txt" | drift_of)"
# shellcheck disable=SC2254
case "$got" in
  "cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is 1 push(es) to main in a row"*" This count could not be kept for the next push"*$'\n'"exit 0")
    check "#3863 a count that cannot be kept for the next push is said in the answer" ok ;;
  *) check "#3863 a count that cannot be kept for the next push is said in the answer" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac

WBOTH="$TMPROOT/walk-both.out"; WBOTH_RC="$(walk_kept middle "$WBOTH")"
rec="$TMPROOT/kept-vanished.txt"; rm -f "$rec"
both="$(settled "$WBOTH" "$WBOTH_RC" "$rec" | drift_of)"
[[ "$both" == "cost-drift=green"* ]] && grep -q '^rows-seen=.*budget-test-stand-in' "$rec" && grep -q '^rows-seen=.*suite-cold' "$rec" \
  && check "#4370 the rows a push read are kept beside the count" ok \
  || check "#4370 the rows a push read are kept beside the count" "answered: $(tr '\n' '|' <<< "$both" | cut -c1-200) record: $(tr '\n' '|' < "$rec" 2> /dev/null)"
gone1="$(settled "$WGREEN" "$WGREEN_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$gone1" in
  "cost-drift=unmeasured"$'\n'"cost-drift-why=1 of the drafts gate's cost rows was read on an earlier push to main and is in none of main's newest trees now: budget-test-stand-in."*"add it to RETIRED in tools/gate-cost-rows.py"*"every one of the drafts gate's 1 cost rows was within its line"*" That is 1 push(es) to main in a row"*$'\n'"exit 0")
    check "#4370 a row read on an earlier push and in none of main's trees now holds a green walk unmeasured, naming it and how to let it go" ok ;;
  *) check "#4370 a row read on an earlier push and in none of main's trees now holds a green walk unmeasured, naming it and how to let it go" "answered: $(tr '\n' '|' <<< "$gone1" | cut -c1-700)" ;;
esac
gone_at="$(in_a_row "$WGREEN" "$WGREEN_RC" "$rec" $((UNANSWERED - 1)) | drift_of)"
# shellcheck disable=SC2254
case "$gone_at" in
  "cost-drift=red"$'\n'"cost-drift-why=this check has given no green or red answer on $UNANSWERED pushes to main in a row"*"budget-test-stand-in"*$'\n'"exit 0")
    check "#4370 and it is still held on every push after, so the cost trend alarm turns red at the setting" ok ;;
  *) check "#4370 and it is still held on every push after, so the cost trend alarm turns red at the setting" "answered: $(tr '\n' '|' <<< "$gone_at" | cut -c1-500)" ;;
esac
printf 'garbage\n' > "$TMPROOT/walk-garbage.out"
settled "$TMPROOT/walk-garbage.out" 124 "$rec" > /dev/null
grep -q '^rows-seen=.*budget-test-stand-in' "$rec" \
  && check "#4370 a walk that read no rows (stopped by its clock) keeps the rows kept before" ok \
  || check "#4370 a walk that read no rows (stopped by its clock) keeps the rows kept before" "record: $(tr '\n' '|' < "$rec" 2> /dev/null)"
back="$(settled "$WBOTH" "$WBOTH_RC" "$rec" | drift_of)"
[[ "$back" == "cost-drift=green"* ]] && [ "$(sed -n 's/^unanswered-in-a-row=//p' "$rec")" = 0 ] \
  && check "#4370 the row read again is green again, and the count starts over" ok \
  || check "#4370 the row read again is green again, and the count starts over" "answered: $(tr '\n' '|' <<< "$back" | cut -c1-300)"
rm -f "$rec"
forgot="$(settled "$WGREEN" "$WGREEN_RC" "$rec" | drift_of)"
[[ "$forgot" == "cost-drift=green"* ]] \
  && check "#4370 with the kept record gone, the row is let go" ok \
  || check "#4370 with the kept record gone, the row is let go" "answered: $(tr '\n' '|' <<< "$forgot" | cut -c1-300)"

printf 'unanswered-in-a-row=3\nanswer=unmeasured\nrows-seen=budget-test-pr-review,suite-cold\nwait-unmeasured-in-a-row=0\n' > "$rec"
let_go="$(settled "$WGREEN" "$WGREEN_RC" "$rec" | drift_of)"
[[ "$let_go" == "cost-drift=green"* ]] && [[ "$let_go" != *budget-test-pr-review* ]] && grep -qx 'rows-seen=suite-cold' "$rec" && grep -qx 'unanswered-in-a-row=0' "$rec" \
  && check "#5663 a row on the retired list is let go, and the count of unanswered pushes starts over" ok \
  || check "#5663 a row on the retired list is let go, and the count of unanswered pushes starts over" "answered: $(tr '\n' '|' <<< "$let_go" | cut -c1-300) record: $(tr '\n' '|' < "$rec")"
printf 'unanswered-in-a-row=3\nanswer=unmeasured\nrows-seen=budget-test-pr-review,budget-test-stand-in,suite-cold\nwait-unmeasured-in-a-row=0\n' > "$rec"
one_held="$(settled "$WGREEN" "$WGREEN_RC" "$rec" | drift_of)"
[[ "$one_held" == "cost-drift=unmeasured"* ]] && [[ "$one_held" == *"trees now: budget-test-stand-in."* ]] && grep -qx 'rows-seen=budget-test-stand-in,suite-cold' "$rec" \
  && check "#5663 and a row that vanished beside it without being retired is still held" ok \
  || check "#5663 and a row that vanished beside it without being retired is still held" "answered: $(tr '\n' '|' <<< "$one_held" | cut -c1-300) record: $(tr '\n' '|' < "$rec")"
mkdir -p "$TMPROOT/no-reader"; cp "$TOOL" "$TMPROOT/no-reader/ci-cold-cost-streak.sh"
printf 'unanswered-in-a-row=3\nanswer=unmeasured\nrows-seen=budget-test-pr-review,suite-cold\nwait-unmeasured-in-a-row=0\n' > "$rec"
unread="$(TOOL="$TMPROOT/no-reader/ci-cold-cost-streak.sh"; settled "$WGREEN" "$WGREEN_RC" "$rec" 2>&1 | drift_of)"
[[ "$unread" == "cost-drift=unmeasured"* ]] && [[ "$unread" == *"trees now: budget-test-pr-review."* ]] \
  && check "#5663 and where the retired list cannot be read no row is let go" ok \
  || check "#5663 and where the retired list cannot be read no row is let go" "answered: $(tr '\n' '|' <<< "$unread" | cut -c1-300)"

# EACH WAY THE READINGS CAN STOP turns the cost trend alarm red at the setting and not one push before, and the red
# says what that push found and what to read.
# stops <check name> <walk file> <the walk's exit status> <the cause, as the answer words it> <what it says to read>
stop_n=0
stops(){
  local rec before at
  stop_n=$((stop_n + 1)); rec="$TMPROOT/kept-stop-$stop_n.txt"; rm -f "$rec"
  before="$(in_a_row "$2" "$3" "$rec" $((UNANSWERED - 1)) | drift_of)"
  at="$(settled "$2" "$3" "$rec" | drift_of)"
  # shellcheck disable=SC2254
  case "$before" in
    "cost-drift=unmeasured"$'\n'"cost-drift-why="$4*$5*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0") ;;
    *) check "$1" "one push short of the setting it answered: $(tr '\n' '|' <<< "$before" | cut -c1-700)"; return ;;
  esac
  # shellcheck disable=SC2254
  case "$at" in
    "cost-drift=red"$'\n'"cost-drift-why=this check has given no green or red answer on $UNANSWERED pushes to main in a row"*"On this push: "$4*$5*$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "at the setting it answered: $(tr '\n' '|' <<< "$at" | cut -c1-700)" ;;
  esac
}
KEEP_STEP="$(sed -n 's/^KEEP_STEP="\(.*\)"$/\1/p' "$TOOL")"
HAND_STEP="$(sed -n 's/^HAND_STEP="\(.*\)"$/\1/p' "$TOOL")"
WORKFLOW="$DIR/../.github/workflows/tests.yml"
miss=""
for step in "$KEEP_STEP" "$HAND_STEP"; do
  [ -n "$step" ] && grep -qxF "      - name: $step" "$WORKFLOW" || miss="$miss no step named '$step' in the workflow;"
done
[ -z "$miss" ] && check "#3863 the two steps the tool tells a reader to open are steps of the workflow, by name" ok \
  || check "#3863 the two steps the tool tells a reader to open are steps of the workflow, by name" "${miss# }"
WAIT_HAND_STEP="$(sed -n 's/^WAIT_HAND_STEP="\(.*\)"$/\1/p' "$TOOL")"
[ -n "$WAIT_HAND_STEP" ] && grep -qxF "      - name: $WAIT_HAND_STEP" "$WORKFLOW" \
  && check "#4523 the step the runner wait answer tells a reader to open is a step of the workflow, by name" ok \
  || check "#4523 the step the runner wait answer tells a reader to open is a step of the workflow, by name" "no step named '$WAIT_HAND_STEP' in the workflow"
# The walk downloads the artifact by the name the fan in uploads it under.
grep -qE "^[[:space:]]+name:[[:space:]]*runner-wait[[:space:]]*$" "$WORKFLOW" && grep -qF -- "-p 'runner-wait'" "$TOOL" \
  && check "#4523 the walk downloads the runner wait under the name the workflow uploads it" ok \
  || check "#4523 the walk downloads the runner wait under the name the workflow uploads it" "no upload named runner-wait in the workflow, or the tool does not download it"

# The keep step found no line, or the upload failed: each new tree has no reading.
WNONE="$TMPROOT/walk-none.out"; WNONE_RC="$(walk_kept drift-none "$WNONE")"
stops "#3863 trees that stopped handing back a reading (the keep step found no line, or its upload failed) turn the cost trend alarm red at the setting, naming the two steps to read" \
  "$WNONE" "$WNONE_RC" "none of main's newest * commits had a drafts gate cost row with a reading (9 without one: c000000001, *, c000000009)" \
  "For a tree without one, read the steps \"$KEEP_STEP\" and \"$HAND_STEP\" in the parts of the run that proved it."
# The reader fails on every note.
WBROKEN="$TMPROOT/walk-broken.out"; WBROKEN_RC="$(walk_kept drift-reader-broken "$WBROKEN")"
stops "#3863 a reader that fails on every note turns the cost trend alarm red at the setting, naming what the reader said and the record to read" \
  "$WBROKEN" "$WBROKEN_RC" "none of main's newest * commits had a drafts gate cost row with a reading (0 without one), and on 9 the reader failed on its lines (c000000001, *, c000000009: it exited 2, " \
  "For a tree the reader failed on, read its run's part-cost-rows record against tools/gate-cost-rows.py."
# python3 is not on the runner. The walk is run with a PATH holding every program it and the fake gh
# call, and no python3.
mkdir -p "$TMPROOT/nopy"
for prog in bash jq awk sed grep find mktemp tr cut sort cat rm mkdir dirname tail cp; do
  ln -s "$(command -v "$prog")" "$TMPROOT/nopy/$prog"
done
WNOPY="$TMPROOT/walk-nopy.out"
FAKE="$TMPROOT/drift-healthy" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" PATH="$TMPROOT/nopy" "$TMPROOT/nopy/bash" "$TOOL" > "$WNOPY" 2> "$TMPROOT/walk-nopy.err"; WNOPY_RC=$?
stops "#3863 a runner with no python3 turns the cost trend alarm red at the setting, naming python3 and the reader" \
  "$WNOPY" "$WNOPY_RC" "python3 is not installed, so no run's cost rows could be read" \
  "The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."
grep -q '^cold-streak=green$' "$WNOPY" \
  && check "#3863 and with no python3 the first check, which needs no reader, still answers" ok \
  || check "#3863 and with no python3 the first check, which needs no reader, still answers" "the walk said: $(tr '\n' '|' < "$WNOPY" | cut -c1-300) stderr: $(tr '\n' '|' < "$TMPROOT/walk-nopy.err" | cut -c1-300)"
# The walk ran past the seconds the workflow gives it: timeout stops it with 124, and it left nothing.
: > "$TMPROOT/walk-cut.out"
stops "#3863 a walk stopped for running past its seconds turns the cost trend alarm red at the setting, in those words" \
  "$TMPROOT/walk-cut.out" 124 "the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124), so they were not read." \
  "Read this step's log in the deal job."
got="$(settled "$TMPROOT/walk-cut.out" 124 "$TMPROOT/kept-cut-streak.txt")"
# shellcheck disable=SC2254
case "$got" in
  "cold-streak=unmeasured"$'\n'"cold-streak-why=the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124), so they were not read."$'\n'"cost-drift=unmeasured"$'\n'*) check "#3863 and the first check is unmeasured in the same words, as it was before" ok ;;
  *) check "#3863 and the first check is unmeasured in the same words, as it was before" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
# The walk exited non zero for any other reason, with half an answer printed.
printf 'cold-streak=green\ncold-streak-why=half an answer\n' > "$TMPROOT/walk-died.out"
stops "#3863 a walk that exited non zero turns the cost trend alarm red at the setting, naming its exit status, whatever it had printed" \
  "$TMPROOT/walk-died.out" 2 "the walk over main's recent runs itself exited 2, so they were not read." \
  "Read this step's log in the deal job."
# The walk exited 0 and its answer is not one of the three.
printf 'cold-streak=green\ncold-streak-why=fine\ncost-drift=\ncost-drift-why=\n' > "$TMPROOT/walk-blank.out"
stops "#3863 a walk that exited 0 with no answer for the second check turns the cost trend alarm red at the setting" \
  "$TMPROOT/walk-blank.out" 0 "the walk over main's recent runs exited 0 and left no answer this tool can read, so they were not read." \
  "Read this step's log in the deal job."
# Main's history could not be read at all.
WNOC="$TMPROOT/walk-no-commits.out"; WNOC_RC="$(walk_kept no-commits "$WNOC")"
stops "#3863 main's commits that cannot be listed, push after push, turn the cost trend alarm red at the setting" \
  "$WNOC" "$WNOC_RC" "could not list main's commits (the commits API call failed)." \
  "Read this step's log in the deal job."

# SETTLE AND THE RUNNER WAIT (#4523). A walk's runner wait answer passes through settle as it was
# given; a walk that is gone, or left no answer for it, is unmeasured in words of its own.
wait_of(){ grep -E '^(runner-wait|exit )'; }
WWAIT="$TMPROOT/walk-wait-slow.out"; WWAIT_RC="$(walk_kept wait-slow "$WWAIT")"
got="$(settled "$WWAIT" "$WWAIT_RC" "$TMPROOT/kept-wait.txt" | wait_of)"
# shellcheck disable=SC2254
case "$got" in
  "runner-wait=slow"$'\n'"runner-wait-why=the middle one of main's last 9 trees with a runner wait waited 61s, over 60s"*$'\n'"exit 0") check "#4523 settle passes the walk's runner wait answer through as it was given" ok ;;
  *) check "#4523 settle passes the walk's runner wait answer through as it was given" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
got="$(settled "$TMPROOT/walk-cut.out" 124 "$TMPROOT/kept-wait-cut.txt" | wait_of)"
# shellcheck disable=SC2254
case "$got" in
  "runner-wait=unmeasured"$'\n'"runner-wait-why=the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124), so they were not read."*$'\n'"exit 0") check "#4523 a walk stopped by its clock leaves the runner wait unmeasured, saying so" ok ;;
  *) check "#4523 a walk stopped by its clock leaves the runner wait unmeasured, saying so" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
printf 'cold-streak=green\ncold-streak-why=fine\ncost-drift=green\ncost-drift-why=fine\n' > "$TMPROOT/walk-no-wait.out"
got="$(settled "$TMPROOT/walk-no-wait.out" 0 "$TMPROOT/kept-wait-blank.txt" | wait_of)"
# shellcheck disable=SC2254
case "$got" in
  "runner-wait=unmeasured"$'\n'"runner-wait-why=the walk over main's recent runs exited 0 and left no runner wait answer this tool can read"*$'\n'"exit 0") check "#4523 a walk that left no runner wait answer is unmeasured for it, saying so" ok ;;
  *) check "#4523 a walk that left no runner wait answer is unmeasured for it, saying so" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
# An unmeasured runner wait turns nothing red, so its warning says how many pushes in a row it has
# been unmeasured, and an answer puts the count back to nothing.
rm -f "$TMPROOT/kept-wait-run.txt"
settled "$TMPROOT/walk-no-wait.out" 0 "$TMPROOT/kept-wait-run.txt" > /dev/null
got="$(settled "$TMPROOT/walk-no-wait.out" 0 "$TMPROOT/kept-wait-run.txt" | wait_of)"
bad=""
case "$got" in *"runner-wait-why="*"That is 2 push(es) to main in a row with no green or slow runner wait answer"*) ;; *) bad="$bad the second unmeasured push said: $(tr '\n' '|' <<< "$got" | cut -c1-400);" ;; esac
settled "$WWAIT" "$WWAIT_RC" "$TMPROOT/kept-wait-run.txt" > /dev/null
[ "$(sed -n 's/^wait-unmeasured-in-a-row=//p' "$TMPROOT/kept-wait-run.txt" 2> /dev/null)" = 0 ] \
  || bad="$bad an answered runner wait left the record holding: $(tr '\n' '|' < "$TMPROOT/kept-wait-run.txt" 2>&1);"
[ -z "$bad" ] \
  && check "#4523 an unmeasured runner wait says how many pushes in a row it has been unmeasured, and an answer resets the count" ok \
  || check "#4523 an unmeasured runner wait says how many pushes in a row it has been unmeasured, and an answer resets the count" "${bad# }"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
