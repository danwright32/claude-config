#!/usr/bin/env bash
# What one run of lib/merge-when-ready.sh starts (claude-config#4519): the shells it forks and the
# programs it runs, counted on fixed paths and held under a ceiling each.
#
# Starting short lived processes was most of what a helper run cost: sampled on 2026-12-14, about 70
# percent of a run was forking subshells and starting cat, tr, cut, mv and jq, and every merge suite
# runs the helper dozens of times, so a receive that picked them all took about ten minutes. A count
# of starts is the same on a busy Mac as on a quiet one, where seconds are not, so the ceilings here
# hold the cut without timing anything: a change that puts the starts back fails here by name.
#
# The counter is lib/merge-when-ready-harness.sh's mwr_starts (shells through
# merge-when-ready-fixtures/count-starts.sh, programs through a shim for each program on the PATH).
# Section 1 checks it against a script whose starts are known, so a ceiling below is never met by a
# counter that has stopped counting. A ceiling is the count measured on 2026-12-15 and about a tenth
# more, so a change that adds a few dozen starts to a path fails here; one that needs them raises the
# ceiling here, in the open, with the count it measured.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build

# under <what it proves> <ceiling> <"shells programs">: the two summed, at most the ceiling.
under(){
  local n=$(( ${3% *} + ${3#* } ))
  if [ "$n" -le "$2" ]; then ok; echo "  $1: $n starts ($3), ceiling $2"
  else bad "$1: $n starts ($3 shells and programs), past the ceiling of $2"; fi
}

# =================================================================================================
# 1. The counter counts what it says. The script forks five shells it runs a command in (four
#    command substitutions and a subshell) and runs three programs (cat, tr, date); the first
#    element of a pipeline gets no subshell level of its own in bash 3.2, so its fork is not counted,
#    which count-starts.sh says.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"
CTL="$WORKDIR/control.sh"
cat > "$CTL" <<'EOF'
x=$(printf a)
y=$(cat /dev/null)
f(){ printf '%s' "$1"; }
z=$(f q)
w=$(printf b | tr b c)
date > /dev/null
( : )
printf '%s %s %s\n' "$x" "$z" "$w"
EOF
got="$(mwr_starts_of "$CTL")"
check_eq "the counter finds the five shells and three programs a known script starts" "5 3" "$got"
check_eq "and the script ran as it does uncounted" "a q c" "$(cat "$ST/starts-out")"
check_eq "and every program it counted is one the script ran" "cat date tr" "$(sed -n 's/^P //p' "$WORKDIR/starts.log" | sort | tr '\n' ' ' | sed 's/ $//')"

# =================================================================================================
# 2. Counting changes nothing the helper does: a counted run says and decides what an uncounted one
#    does, on the plain merge.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"; plain="$(run 7 --squash)"; prc=$?
fresh "$OLD" 0 "$GREEN"; got="$(mwr_starts 7 --squash)"
check_eq "a counted run exits as an uncounted one" "$prc" "$(cat "$ST/starts-rc")"
check_eq "and says what it says" "$plain" "$(cat "$ST/starts-out")"
check_eq "and merges, once" "1" "$(count gh-calls '^pr merge 7 --repo acme/widget --squash')"

# =================================================================================================
# 3. The ceilings. Each path is one every merge suite takes many times over.
# =================================================================================================
# Each path's count on main before #4519, then after it, as measured on 2026-12-14:
#   a plain merge 594, 239; after an update 777, 351; one read asked again 633, 279; refused 421, 197.
# Up to date, green and reviewed: merged at once (section 2 of test-merge-when-ready.sh).
under "a plain merge" 263 "$got"

# Behind: updated, then the new head waited for and merged (section 3 of test-merge-when-ready.sh).
fresh "$OLD" 4 "$GREEN"
printf '%s\n' "$NEW" > "$ST/next-heads"
printf '%s\n%s\n' ":" "printf '%s' '$GREEN' > \"\$ST/rollup\"" > "$ST/on-sleep"
printf '3\n0\n' > "$ST/review-answers"
got="$(mwr_starts 7 --squash)"
check_eq "the merge after an update merges" "0" "$(cat "$ST/starts-rc")"
check "pinned to the updated head" "--match-head-commit $NEW" "$(grep 'pr merge' "$ST/gh-calls")"
under "a merge after an update" 386 "$got"

# A read GitHub fails to answer once, asked again, then merged (section 8 of
# test-merge-when-ready.sh).
fresh "$OLD" 0 "$GREEN"
printf '%s\n' 'HTTP 502: Bad Gateway (https://api.github.com/graphql)' > "$ST/view-fails"
got="$(mwr_starts 7 --squash)"
check_eq "a read asked again merges" "0" "$(cat "$ST/starts-rc")"
check_eq "after one retry wait" "1" "$(count sleeps '^7$')"
under "a merge with one read asked again" 307 "$got"

# A gate that refuses: stopped, nothing merged (section 5 of test-merge-when-ready.sh).
fresh "$OLD" 0 "$GREEN"
printf '%s' 'the checks are red' > "$ST/red-gate-deny"
got="$(mwr_starts 7 --squash)"
check_eq "a refused merge stops" "1" "$(cat "$ST/starts-rc")"
check "in the gate's words" "the checks are red" "$(cat "$ST/starts-out")"
check_eq "with nothing merged" "0" "$(count gh-calls 'pr merge')"
under "a merge a gate refuses" 217 "$got"

echo
mwr_harness_result
