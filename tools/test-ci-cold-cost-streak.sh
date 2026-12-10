#!/usr/bin/env bash
# tools/ci-cold-cost-streak.sh turns main red when the drafts gate's cold cost case was unmeasured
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
GATE_SUITE="$DIR/../payload/hooks/test-slack-drafts-only-gate.sh"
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
  "api repos/owner/repo/actions/runs/"*"/artifacts?"*) r="${2#repos/owner/repo/actions/runs/}"; serve "runart-${r%%/*}.json" ;;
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
#   U  the cold case was unmeasured      M  it was measured (no line for it)
#   W  only the cached twin's line       O  the cold case's words, under another suite
#   N  no live green record of the tree  I  one record of unmeasured parts for two parts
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
      U) printf 'test-slack-drafts-only-gate.sh%s%s\n' "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      W) printf 'test-slack-drafts-only-gate.sh%s%s\n' "$TAB" "$LINE_WARM" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      O) printf 'test-other.sh%s%s\n' "$TAB" "$LINE_COLD" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
      X) printf 'test-slack-drafts-only-gate.sh%s%s\n' "$TAB" "$LINE_UNTOUCHED" >> "$c/dl-$run/part-unmeasured-1/unmeasured.tsv" ;;
    esac
    if [ "$letter" = I ]; then
      printf 'test-slack-drafts-only-gate.sh%s%s\n' "$TAB" "$LINE_COLD" > "$c/dl-$run/part-unmeasured-1/unmeasured.tsv"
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
    "cold-streak=$2"$'\n'"cold-streak-why="$3$'\n'"cold-drift="*$'\n'"cold-drift-why="*$'\n'"exit 0") check "$1" ok ;;
    *) check "$1" "answered: $(tr '\n' '|' <<< "$got") stderr: $(tr '\n' '|' < "$TMPROOT/$4.err" | cut -c1-600)" ;;
  esac
}
drifted(){ # drifted <check name> <answer> <a pattern the why must match> <case>: the second check's two lines
  local got
  got="$(run_case "$4" | grep -E '^(cold-drift|exit )')"
  # shellcheck disable=SC2254
  case "$got" in
    "cold-drift=$2"$'\n'"cold-drift-why="$3$'\n'"exit 0") check "$1" ok ;;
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
answered "#4054 main's last $STREAK trees each past the limit on a change that touched nothing the judgement read is red, and says main's gate costs more than its limit" red "it was unmeasured on each of main's last $STREAK readable trees:*c000000001 (run 1001)*. On $STREAK of them the reading was past its limit on a change that touched nothing the judgement read, so the gate main already holds costs more than its limit allows*(#4054)." "red-untouched"
case "$(run_case red-untouched)" in
  *"ran out of the gate's seconds"*) check "#4054 that red never says the gate's seconds ran out, which no tree's line said" "answered: $(run_case red-untouched | tr '\n' '|')" ;;
  *) check "#4054 that red never says the gate's seconds ran out, which no tree's line said" ok ;;
esac
make_case red-mixed "$(rep U 2)$(rep X $((STREAK - 2)))"
answered "#4054 a streak of both kinds is red and counts each kind" red "*trees:*. On 2 of them every sample ran out of the gate's seconds*(#3406). On $((STREAK - 2)) of them the reading was past its limit on a change that touched nothing the judgement read*(#4054)." "red-mixed"

make_case one-measured "UU$(rep M 1)$(rep U "$STREAK")"
answered "#3406 one measured tree among them is green, naming it" green "main's commit c000000003, run 1003, measured it, with 2 unmeasured tree(s) newer than it*" "one-measured"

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

# THE SECOND CHECK (#3863): over main's newest nine trees that have a cold reading, the middle one
# of the runs' first readings, each as a share of the limit its own run printed, held to 0.930.
# Every limit below is 80.0 units, so 76.0 is 0.950 of it, 74.4 is 0.930 and 67.2 is 0.840.
DRIFT_RUNS="$(sed -n 's/^DRIFT_RUNS=\([0-9][0-9]*\)$/\1/p' "$TOOL")"
DRIFT_LIMIT="$(sed -n 's/^DRIFT_LIMIT=\([0-9.][0-9.]*\)$/\1/p' "$TOOL")"
[ "$DRIFT_RUNS/$DRIFT_LIMIT" = "9/0.930" ] \
  && check "#3863 the tool holds the second check's two settings, nine runs and 0.930 of the limit" ok \
  || check "#3863 the tool holds the second check's two settings, nine runs and 0.930 of the limit" "read '$DRIFT_RUNS' runs and a limit of '$DRIFT_LIMIT' from $TOOL"
# Nine ordinary readings, in no order: their middle one is 67.2.
HEALTHY=(67.2 61.0 70.4 66.0 72.8 64.0 68.0 69.6 58.4)

make_case drift-slow "$(rep M 9)"
readings drift-slow 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
drifted "#3863 nine runs that each passed alone at 0.950 of their limit are red together" red "the middle one of main's last 9 trees with a cold reading took 0.950 of its limit, past 0.930*c000000001 (run 1001) 0.950*(run 1009) 0.950*" drift-slow
answered "#3863 and the streak, which reads only whether the case was measured, is green on those nine" green "main's commit c000000001, run 1001, measured it*" drift-slow

make_case drift-healthy "$(rep M 9)"
readings drift-healthy 80.0 "${HEALTHY[@]}"
drifted "#3863 nine healthy runs are green, the middle one at 0.840 of its limit" green "the middle one of main's last 9 trees with a cold reading took 0.840 of its limit, at or under 0.930*" drift-healthy

make_case drift-eight "$(rep M 8)"
readings drift-eight 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
drifted "#3863 eight trees with a reading, every one slow, is unmeasured: fewer than nine is no verdict, red or green" unmeasured "only 8 of main's newest * commits had a cold reading*fewer than the 9 it needs*" drift-eight

make_case drift-none "$(rep M 9)"
drifted "#3863 green trees whose runs handed back no cold reading are unmeasured, never green" unmeasured "only 0 of main's newest * commits had a cold reading (4 without one: c000000001, c000000002, c000000003, c000000004), where it stopped looking*" drift-none

# Every tree it reads is a download, inside the deal job's seconds, and the trees older than the
# first run that kept a reading have none. So it stops at the fourth tree without one.
make_case drift-warm-up "$(rep M 12)"
readings drift-warm-up 80.0 67.2 67.2
drifted "#3863 it stops looking at the fourth tree without a reading, and says so" unmeasured "only 2 of main's newest * commits had a cold reading (4 without one: c000000003, c000000004, c000000005, c000000006), where it stopped looking*" drift-warm-up
rm -f "$TMPROOT/drift-warm-up/calls"; run_case drift-warm-up > /dev/null
n="$(grep -c '^run download' "$TMPROOT/drift-warm-up/calls" || true)"
[ "$n" = 6 ] && check "#3863 so twelve trees of which two hold a reading cost six downloads, not twelve" ok \
  || check "#3863 so twelve trees of which two hold a reading cost six downloads, not twelve" "it downloaded the records of $n runs"

make_case drift-gap "$(rep M 10)"
readings drift-gap 80.0 76.0 76.0
for n in 4 5 6 7 8 9 10; do reading drift-gap "$n" 80.0 76.0; done
drifted "#3863 a tree with no reading is not counted as a pass: the next older tree is read in its place" red "*took 0.950 of its limit, past 0.930*(run 1002) 0.950, c000000004 (run 1004) 0.950*(run 1010) 0.950*" drift-gap

make_case drift-gap-short "$(rep M 9)"
readings drift-gap-short 80.0 76.0 76.0
for n in 4 5 6 7 8 9; do reading drift-gap-short "$n" 80.0 76.0; done
drifted "#3863 and with no older tree to read in its place, eight readings are unmeasured, naming the tree without one" unmeasured "only 8 of main's newest * commits had a cold reading (1 without one: c000000003)*" drift-gap-short

make_case drift-refused "$(rep M 9)"
readings drift-refused 80.0 76.0 76.0
for n in 4 5 6 7 8 9; do reading drift-refused "$n" 80.0 76.0; done
mkdir -p "$TMPROOT/drift-refused/dl-1003/part-cold-cost-1"
printf '          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: refused it: the line was refused (exit 2) after 0.1 s of processor time (#3167)\n' > "$TMPROOT/drift-refused/dl-1003/part-cold-cost-1/cold-cost.txt"
drifted "#3863 a note that holds no reading and no limit is a tree without a reading" unmeasured "only 8 of main's newest * commits had a cold reading (1 without one: c000000003)*" drift-refused

make_case drift-two-notes "$(rep M 9)"
readings drift-two-notes 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
reading drift-two-notes 3 80.0 40.0 2
drifted "#3863 a tree whose parts handed back two cold readings is not read by either" unmeasured "only 8 of main's newest * commits had a cold reading (1 without one: c000000003)*" drift-two-notes

# A run the per run check called unmeasured still printed its readings, taken on the step clock, and
# is counted by the first of them: here 84.0 against 80.0, which is 1.050 of its limit.
make_case drift-one-unmeasured "MUMMMMMMM"
readings drift-one-unmeasured 80.0 "${HEALTHY[@]}"
rm -rf "$TMPROOT/drift-one-unmeasured/dl-1002/part-cold-cost-1"
reading drift-one-unmeasured 2 80.0 "84.0, 85.0, 84.5" 1 step
drifted "#3863 a run that went unmeasured alone is counted by its step clock reading, and one such among eight healthy is green" green "*took 0.850 of its limit, at or under 0.930*c000000002 (run 1002) 1.050*" drift-one-unmeasured

make_case drift-five-unmeasured "UMUMUMUMU"
for n in 1 3 5 7 9; do reading drift-five-unmeasured "$n" 80.0 "84.0, 85.0, 84.5" 1 step; done
for n in 2 4 6 8; do reading drift-five-unmeasured "$n" 80.0 67.2; done
drifted "#3863 five of nine runs that went unmeasured alone are red together, by their step clock readings" red "*took 1.050 of its limit, past 0.930*" drift-five-unmeasured
answered "#3863 where the streak, with a measured tree between each two, is green" green "main's commit c000000002, run 1002, measured it, with 1 unmeasured tree(s) newer than it*" drift-five-unmeasured

make_case drift-one-slow "$(rep M 9)"
readings drift-one-slow 80.0 67.2 61.0 70.4 240.0 72.8 64.0 68.0 69.6 66.0
drifted "#3863 one run three times its limit among eight healthy ones does not fail it: that run is the per run limit's to fail" green "*took 0.850 of its limit, at or under 0.930*(run 1004) 3.000*" drift-one-slow

make_case drift-four-slow "$(rep M 9)"
readings drift-four-slow 80.0 96.0 67.2 96.0 67.2 96.0 67.2 96.0 67.2 67.2
drifted "#3863 four of nine at 1.200 of their limit leave the middle one healthy, so it is green (their mean is 1.000)" green "*took 0.840 of its limit, at or under 0.930*" drift-four-slow

make_case drift-five-slow "$(rep M 9)"
readings drift-five-slow 80.0 76.0 48.0 76.0 48.0 76.0 48.0 76.0 48.0 76.0
drifted "#3863 five of nine at 0.950 are red however fast the other four were (their mean is 0.794)" red "*took 0.950 of its limit, past 0.930*" drift-five-slow

make_case drift-at-limit "$(rep M 9)"
readings drift-at-limit 80.0 74.4 74.4 74.4 74.4 74.4 74.4 74.4 74.4 74.4
drifted "#3863 the middle one at 0.930 exactly is inside the limit" green "*took 0.930 of its limit, at or under 0.930*" drift-at-limit

make_case drift-just-past "$(rep M 9)"
readings drift-just-past 80.0 74.5 74.5 74.5 74.5 74.5 74.5 74.5 74.5 74.5
drifted "#3863 and at 0.931 it is past it" red "*took 0.931 of its limit, past 0.930*" drift-just-past

# The first reading is the one read. A run takes a second only when its first was past the limit,
# and passes alone on the least of them: 84.0 then 70.0 against 80.0 passes at 70.0, and is 1.050 here.
make_case drift-first-reading "$(rep M 9)"
for n in 1 3 5 7 9; do reading drift-first-reading "$n" 80.0 "84.0, 70.0"; done
for n in 2 4 6 8; do reading drift-first-reading "$n" 80.0 67.2; done
drifted "#3863 each run is read by its first reading, never the least it passed on" red "*took 1.050 of its limit, past 0.930*" drift-first-reading

# Each run's own limit: 76.0 is 0.950 of 80.0 and 0.792 of the 96.0 a fast runner gets.
make_case drift-own-limit "$(rep M 9)"
readings drift-own-limit 96.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
drifted "#3863 a reading is held against the limit its own run printed: 76.0 of a fast runner's 96.0 is healthy" green "*took 0.792 of its limit, at or under 0.930*" drift-own-limit

make_case drift-newest-nine "$(rep M 21)"
readings drift-newest-nine 80.0 "${HEALTHY[@]}"
for n in 10 11 12 13 14 15 16 17 18 19 20 21; do reading drift-newest-nine "$n" 80.0 76.0; done
drifted "#3863 only the newest nine are read: twelve slow trees older than nine healthy ones are not" green "*took 0.840 of its limit, at or under 0.930*" drift-newest-nine
grep -q 'c000000010' <<< "$(sed -n 's/^cold-drift-why=//p' <<< "$(run_case drift-newest-nine)")" \
  && check "#3863 and the tenth tree is named nowhere in its answer" "the answer names c000000010" \
  || check "#3863 and the tenth tree is named nowhere in its answer" ok

# A reader that fails is not a tree without a reading: each cause is said in its own words, and
# the streak, which needs no reader, still answers. The real reader is made to fail: each run's
# records hold a FOLDER where the tool gathers the notes, so the reader is handed a folder to open.
make_case drift-reader-broken "$(rep M 9)"
readings drift-reader-broken 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
for n in 1 2 3 4 5 6 7 8 9; do mkdir -p "$TMPROOT/drift-reader-broken/dl-$((1000 + n))/cold-notes.txt/held"; done
got="$(run_case drift-reader-broken)"
case "$got" in
  "cold-streak=green"*$'\n'"cold-drift=unmeasured"$'\n'"cold-drift-why=only 0 of main's newest "*" commits had a cold reading (0 without one), and on 4 the note's reader failed (c000000001, c000000002, c000000003, c000000004: it exited 1, "*"could not be read"*"), where it stopped looking"*) check "#3863 a reader that fails on every note is said as that, never as trees without a reading, and the streak still answers" ok ;;
  *) check "#3863 a reader that fails on every note is said as that, never as trees without a reading, and the streak still answers" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac

make_case drift-reader-broken-one "$(rep M 10)"
readings drift-reader-broken-one 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
mkdir -p "$TMPROOT/drift-reader-broken-one/dl-1003/cold-notes.txt/held"
drifted "#3863 one tree the reader fails on is passed over for the next older one, and the verdict names it with what the reader said" red "*took 0.950 of its limit, past 0.930*(run 1002) 0.950, c000000004 (run 1004) 0.950*(run 1010) 0.950. Passed over, the note's reader having failed (it exited 1, *could not be read*): c000000003. One run passes alone*" drift-reader-broken-one

make_case drift-newest-slow "$(rep M 21)"
readings drift-newest-slow 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
for n in 10 11 12 13 14 15 16 17 18 19 20 21; do reading drift-newest-slow "$n" 80.0 67.2; done
drifted "#3863 and nine slow trees are red however many healthy ones lie behind them" red "*took 0.950 of its limit, past 0.930*" drift-newest-slow

# Each question asks GitHub for four commits per run it needs, and the fake serves no more than it
# is asked for, so a tool asking for too few never reaches runs it should have read.
make_case drift-lookback "$(rep M 12)"
for n in 4 5 6 7 8 9 10 11 12; do reading drift-lookback "$n" 80.0 76.0; done
drifted "#3863 nine readings behind three trees without one are reached, because it asks for four commits per run it needs" red "*took 0.950 of its limit, past 0.930*c000000004 (run 1004) 0.950*(run 1012) 0.950. Passed over, having no reading: c000000001, c000000002, c000000003. One run passes alone*" drift-lookback
make_case streak-lookback "$(rep N 10)$(rep U "$STREAK")"
answered "#3406 $STREAK unmeasured trees behind ten with no green record still turn the streak red, because the walk asks for enough commits" red "it was unmeasured on each of main's last $STREAK readable trees:*(run 1011)*(run $((1010 + STREAK)))*" streak-lookback

# Without its reader no note can be read. That is said once, as its own cause, never as trees
# without a reading, and the streak, which needs no reader, still answers. The tool is run from a
# folder holding it alone, so tools/gate-cost-rows.py is not beside it.
make_case drift-no-reader "$(rep M 9)"
readings drift-no-reader 80.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0 76.0
mkdir -p "$TMPROOT/lone"
cp "$TOOL" "$TMPROOT/lone/ci-cold-cost-streak.sh"
got="$(FAKE="$TMPROOT/drift-no-reader" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" bash "$TMPROOT/lone/ci-cold-cost-streak.sh" 2> "$TMPROOT/drift-no-reader.err")"
case "$got" in
  "cold-streak=green"*$'\n'"cold-drift=unmeasured"$'\n'"cold-drift-why=tools/gate-cost-rows.py is not beside this tool, so no run's cold reading could be read and whether the case has run slow across main's last runs is not known. The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."$'\n'"runner-wait="*) check "#3863 a reader that is not there is said as that, never as trees without a reading, and the streak still answers" ok ;;
  *) check "#3863 a reader that is not there is said as that, never as trees without a reading, and the streak still answers" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac

drifted "#3863 with the streak red on five unmeasured trees and no reading handed back, the second check is unmeasured beside it" unmeasured "only 0 of main's newest * commits had a cold reading*" red
drifted "#3863 main's commits that cannot be listed leave the second check unmeasured too" unmeasured "could not list main's commits*" no-commits

# The note the tool reads is the note the suite prints, the part's log holds and the workflow keeps
# (L100): the words the parts job greps for are the start of the suite's own note, and the reader
# of that note, tools/gate-cost-rows.py, gives the limit and the readings of a real one. The line is
# run 46129304113's, read from GitHub's log on 2026-11-28: 68.4 units against a limit of 80.0.
KEPT="bash tests/test-claude-sync.sh from an empty cache: at "
miss=""
# shellcheck disable=SC2016
grep -qF "printf 'drafts gate on %s, bash tests/test-claude-sync.sh from an empty cache: %s (#3167)'" "$GATE_SUITE" \
  || miss="$miss the drafts suite no longer prints the cold note in these words;"
grep -qF "$KEPT" "$DIR/../.github/workflows/tests.yml" \
  || miss="$miss the workflow keeps no line holding '$KEPT';"
real="$TMPROOT/real-note.txt"
printf '%s\n' "2026-11-28T09:34:29.4688035Z           note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 68.4 (10.66 s of processor time, unit 0.156 s, ceiling 80.0, samples 68.4; seconds per reading 10.664; yardstick per reading 0.1559 median of 7; yardstick 7 samples 0.1642, 0.1578, 0.1531, 0.1559, 0.1536, 0.1626, 0.1505; yardstick least 0.1505, median 0.1559, greatest 0.1642; ceiling by the runner's speed, 1.178 times 53.5 units and 2.25 s over the unit, the unit read as no faster than 0.0768 s) (#3167)" > "$real"
got="$(python3 -B "$DIR/gate-cost-rows.py" rows "$real" 2>&1 | awk -F'\t' '$2 == "suite-cold" { print $3 "|" $5 }')"
[ "$got" = "80.0|68.4" ] || miss="$miss tools/gate-cost-rows.py read '$got' from a real note, not its limit 80.0 and its reading 68.4;"
make_case drift-real "$(rep M 9)"
for n in 1 2 3 4 5 6 7 8 9; do mkdir -p "$TMPROOT/drift-real/dl-$((1000 + n))/part-cold-cost-4"; cp "$real" "$TMPROOT/drift-real/dl-$((1000 + n))/part-cold-cost-4/cold-cost.txt"; done
case "$(run_case drift-real)" in *"cold-drift=green"*"took 0.855 of its limit"*) ;; *) miss="$miss nine trees holding that real note were not read as 0.855 of the limit each;" ;; esac
[ -z "$miss" ] && check "#3863 the second check reads the note the drafts suite prints and the workflow keeps, a real one included" ok \
  || check "#3863 the second check reads the note the drafts suite prints and the workflow keeps, a real one included" "${miss# }"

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
  || miss="$miss the drafts suite's cold case is not reported through cost_case under #3406;"
# shellcheck disable=SC2016
grep -qF '"unmeasured: "*) echo "SUITE-PART-UNMEASURED ${3:-#3170}: $1: ${2#unmeasured: }"' "$GATE_SUITE" \
  || miss="$miss cost_case does not print SUITE-PART-UNMEASURED <issue>: <name>: <why>;"
grep -qF "sed -n 's/^SUITE-PART-UNMEASURED //p'" "$RUNNER" \
  || miss="$miss run-all-tests no longer records the line after SUITE-PART-UNMEASURED;"
[ -z "$miss" ] && check "#3406 the tool finds the case by the words the drafts suite prints and run-all-tests records" ok \
  || check "#3406 the tool finds the case by the words the drafts suite prints and run-all-tests records" "${miss# }"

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
# without one, as the cold reading's check does, so the walk is not made longer by it.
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
  *$'\n'"cold-drift=unmeasured"$'\n'*$'\n'"runner-wait=green"$'\n'"runner-wait-why=the middle one of main's last 9 trees with a runner wait waited 5s"*) check "#4523 the runner wait is answered where the cold note's reader is missing" ok ;;
  *) check "#4523 the runner wait is answered where the cold note's reader is missing" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
esac
waited_answer "#4523 main's commits that cannot be listed leave the runner wait unmeasured too" unmeasured "could not list main's commits*" no-commits

# THE SECOND CHECK, UNANSWERED TOO LONG (#3863). An unmeasured answer leaves main green, so a check
# that stopped answering would look healthy for ever. `settle` is run after every walk: it counts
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
drift_of(){ grep -E '^(cold-drift|exit )'; }

W8="$TMPROOT/walk-eight.out"; W8_RC="$(walk_kept drift-eight "$W8")"
WGREEN="$TMPROOT/walk-healthy.out"; WGREEN_RC="$(walk_kept drift-healthy "$WGREEN")"
WSLOW="$TMPROOT/walk-slow.out"; WSLOW_RC="$(walk_kept drift-slow "$WSLOW")"

# THE FILL. After the check arrives, nine trees must come to have a reading before it can answer,
# and every push until then is honestly unmeasured: none of those may be red.
rec="$TMPROOT/kept-fill.txt"; rm -f "$rec"
first="$(settled "$W8" "$W8_RC" "$rec")"
# shellcheck disable=SC2254
case "$first" in
  "cold-streak=green"$'\n'"cold-streak-why=main's commit c000000001"*$'\n'"cold-drift=unmeasured"$'\n'"cold-drift-why=only 8 of main's newest "*" That is 1 push(es) to main in a row with no green or red answer from this check; main turns red at $UNANSWERED. Nothing was kept from an earlier push, so the count starts here."$'\n'"runner-wait="*$'\n'"exit 0")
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
    "cold-drift=unmeasured"$'\n'"cold-drift-why=only 8 of main's newest "*" That is $k push(es) to main in a row with no green or red answer from this check; main turns red at $UNANSWERED."$'\n'"exit 0") ;;
    *) bad="$bad push $k answered $(tr '\n' '|' <<< "$got" | cut -c1-300);" ;;
  esac
done
[ -z "$bad" ] && [ "$k" -eq $((UNANSWERED - 1)) ] \
  && check "#3863 every push of the fill up to one short of the setting is unmeasured, naming its count, and none is red" ok \
  || check "#3863 every push of the fill up to one short of the setting is unmeasured, naming its count, and none is red" "${bad:-counted to $k}"
at="$(settled "$W8" "$W8_RC" "$rec")"
# shellcheck disable=SC2254
case "$at" in
  "cold-streak=green"$'\n'"cold-streak-why=main's commit c000000001"*$'\n'"cold-drift=red"$'\n'"cold-drift-why=this check has given no green or red answer on $UNANSWERED pushes to main in a row, and at $UNANSWERED main turns red"*"On this push: only 8 of main's newest "*" commits had a cold reading"*$'\n'"exit 0")
    check "#3863 at the setting it is red, naming the count and what this push found, and the first check's answer is as the walk gave it" ok ;;
  *) check "#3863 at the setting it is red, naming the count and what this push found, and the first check's answer is as the walk gave it" "answered: $(tr '\n' '|' <<< "$at" | cut -c1-900)" ;;
esac
after="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$after" in
  "cold-drift=red"$'\n'"cold-drift-why=this check has given no green or red answer on $((UNANSWERED + 1)) pushes to main in a row"*$'\n'"exit 0")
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
  "cold-drift=green"$'\n'"cold-drift-why=the middle one of main's last 9 trees with a cold reading took 0.840 of its limit, at or under 0.930"*$'\n'"exit 0/0/cold-drift=unmeasured"$'\n'"cold-drift-why="*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0")
    check "#3863 a green answer in between starts the count again, so one short of the setting on each side of it is never red" ok ;;
  *) check "#3863 a green answer in between starts the count again, so one short of the setting on each side of it is never red" "green: $(tr '\n' '|' <<< "$green" | cut -c1-200) kept: '$kept_green' then: $(tr '\n' '|' <<< "$then" | cut -c1-300)" ;;
esac
slow="$(settled "$WSLOW" "$WSLOW_RC" "$rec" | drift_of)"
kept_slow="$(sed -n 's/^unanswered-in-a-row=//p' "$rec" 2> /dev/null)"
then="$(in_a_row "$W8" "$W8_RC" "$rec" $((UNANSWERED - 1)) | drift_of)"
# shellcheck disable=SC2254
case "$slow/$kept_slow/$then" in
  "cold-drift=red"$'\n'"cold-drift-why=the middle one of main's last 9 trees with a cold reading took 0.950 of its limit, past 0.930"*$'\n'"exit 0/0/cold-drift=unmeasured"$'\n'"cold-drift-why="*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0")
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
  "cold-drift=unmeasured"$'\n'"cold-drift-why="*" That is 1 push(es) to main in a row"*" Nothing was kept from an earlier push, so the count starts here."$'\n'"exit 0")
    check "#3863 a kept count that expired, so nothing is handed back, starts the count again at one and says nothing was kept" ok ;;
  *) check "#3863 a kept count that expired, so nothing is handed back, starts the count again at one and says nothing was kept" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
printf 'unanswered-in-a-row=many\n' > "$rec"
got="$(settled "$W8" "$W8_RC" "$rec" | drift_of)"
# shellcheck disable=SC2254
case "$got" in
  "cold-drift=unmeasured"$'\n'"cold-drift-why="*" That is 1 push(es) to main in a row"*" What the push before kept could not be read as a count, so the count starts here."$'\n'"exit 0")
    check "#3863 a kept count that cannot be read is said as that, and the count starts again at one" ok ;;
  *) check "#3863 a kept count that cannot be read is said as that, and the count starts again at one" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
mkdir -p "$TMPROOT/kept-is-a-folder.txt/held"
got="$(settled "$W8" "$W8_RC" "$TMPROOT/kept-is-a-folder.txt" | drift_of)"
# shellcheck disable=SC2254
case "$got" in
  "cold-drift=unmeasured"$'\n'"cold-drift-why="*" That is 1 push(es) to main in a row"*" This count could not be kept for the next push"*$'\n'"exit 0")
    check "#3863 a count that cannot be kept for the next push is said in the answer" ok ;;
  *) check "#3863 a count that cannot be kept for the next push is said in the answer" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac

# EACH WAY THE READINGS CAN STOP turns main red at the setting and not one push before, and the red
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
    "cold-drift=unmeasured"$'\n'"cold-drift-why="$4*$5*" That is $((UNANSWERED - 1)) push(es) to main in a row"*$'\n'"exit 0") ;;
    *) check "$1" "one push short of the setting it answered: $(tr '\n' '|' <<< "$before" | cut -c1-700)"; return ;;
  esac
  # shellcheck disable=SC2254
  case "$at" in
    "cold-drift=red"$'\n'"cold-drift-why=this check has given no green or red answer on $UNANSWERED pushes to main in a row"*"On this push: "$4*$5*$'\n'"exit 0") check "$1" ok ;;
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
stops "#3863 trees that stopped handing back a reading (the keep step found no line, or its upload failed) turn main red at the setting, naming the two steps to read" \
  "$WNONE" "$WNONE_RC" "only 0 of main's newest * commits had a cold reading (4 without one: c000000001, c000000002, c000000003, c000000004), where it stopped looking" \
  "For a tree without one, read the steps \"$KEEP_STEP\" and \"$HAND_STEP\" in the parts of the run that proved it."
# The reader fails on every note.
WBROKEN="$TMPROOT/walk-broken.out"; WBROKEN_RC="$(walk_kept drift-reader-broken "$WBROKEN")"
stops "#3863 a reader that fails on every note turns main red at the setting, naming what the reader said and the record to read" \
  "$WBROKEN" "$WBROKEN_RC" "only 0 of main's newest * commits had a cold reading (0 without one), and on 4 the note's reader failed (c000000001, c000000002, c000000003, c000000004: it exited 1, " \
  "For a tree the reader failed on, read its run's part-cold-cost record against tools/gate-cost-rows.py."
# python3 is not on the runner. The walk is run with a PATH holding every program it and the fake gh
# call, and no python3.
mkdir -p "$TMPROOT/nopy"
for prog in bash jq awk sed grep find mktemp tr cut sort cat rm mkdir dirname tail cp; do
  ln -s "$(command -v "$prog")" "$TMPROOT/nopy/$prog"
done
WNOPY="$TMPROOT/walk-nopy.out"
FAKE="$TMPROOT/drift-healthy" STREAK_GH="$TMPROOT/bin/gh" STREAK_REPO=owner/repo RUNNER_TEMP="$TMPROOT" PATH="$TMPROOT/nopy" "$TMPROOT/nopy/bash" "$TOOL" > "$WNOPY" 2> "$TMPROOT/walk-nopy.err"; WNOPY_RC=$?
stops "#3863 a runner with no python3 turns main red at the setting, naming python3 and the reader" \
  "$WNOPY" "$WNOPY_RC" "python3 is not installed, so no run's cold reading could be read" \
  "The reader is tools/gate-cost-rows.py, run with python3; read this step's log in the deal job."
grep -q '^cold-streak=green$' "$WNOPY" \
  && check "#3863 and with no python3 the first check, which needs no reader, still answers" ok \
  || check "#3863 and with no python3 the first check, which needs no reader, still answers" "the walk said: $(tr '\n' '|' < "$WNOPY" | cut -c1-300) stderr: $(tr '\n' '|' < "$TMPROOT/walk-nopy.err" | cut -c1-300)"
# The walk ran past the seconds the workflow gives it: timeout stops it with 124, and it left nothing.
: > "$TMPROOT/walk-cut.out"
stops "#3863 a walk stopped for running past its seconds turns main red at the setting, in those words" \
  "$TMPROOT/walk-cut.out" 124 "the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124), so they were not read." \
  "Read this step's log in the deal job."
got="$(settled "$TMPROOT/walk-cut.out" 124 "$TMPROOT/kept-cut-streak.txt")"
# shellcheck disable=SC2254
case "$got" in
  "cold-streak=unmeasured"$'\n'"cold-streak-why=the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124), so they were not read."$'\n'"cold-drift=unmeasured"$'\n'*) check "#3863 and the first check is unmeasured in the same words, as it was before" ok ;;
  *) check "#3863 and the first check is unmeasured in the same words, as it was before" "answered: $(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
esac
# The walk exited non zero for any other reason, with half an answer printed.
printf 'cold-streak=green\ncold-streak-why=half an answer\n' > "$TMPROOT/walk-died.out"
stops "#3863 a walk that exited non zero turns main red at the setting, naming its exit status, whatever it had printed" \
  "$TMPROOT/walk-died.out" 2 "the walk over main's recent runs itself exited 2, so they were not read." \
  "Read this step's log in the deal job."
# The walk exited 0 and its answer is not one of the three.
printf 'cold-streak=green\ncold-streak-why=fine\ncold-drift=\ncold-drift-why=\n' > "$TMPROOT/walk-blank.out"
stops "#3863 a walk that exited 0 with no answer for the second check turns main red at the setting" \
  "$TMPROOT/walk-blank.out" 0 "the walk over main's recent runs exited 0 and left no answer this tool can read, so they were not read." \
  "Read this step's log in the deal job."
# Main's history could not be read at all.
WNOC="$TMPROOT/walk-no-commits.out"; WNOC_RC="$(walk_kept no-commits "$WNOC")"
stops "#3863 main's commits that cannot be listed, push after push, turn main red at the setting" \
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
printf 'cold-streak=green\ncold-streak-why=fine\ncold-drift=green\ncold-drift-why=fine\n' > "$TMPROOT/walk-no-wait.out"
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
