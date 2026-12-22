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
# counter that has stopped counting. A ceiling is the count measured on bash 3.2, the bash the Macs
# run the helper with, and about a tenth more, so a change that adds a few dozen starts to a path
# fails here; one that needs them raises the ceiling here, in the open, with the count it measured.
#
# The count depends on the bash that runs the helper: 3.2 gives a pipeline's elements no subshell
# level, so count-starts.sh does not count them, and later bashes are read to give them one. No ceiling has been
# measured on any bash but 3.2, so on another the counts are printed and each ceiling reported as
# unmeasured, never judged against a 3.2 number. The control's exact count of shells is held on 3.2,
# and elsewhere held to at least what every bash forks for it. STARTS_BASH_MAJOR, which defaults to
# the major version of the bash on the PATH, runs the other branch on purpose.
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

# The major version of the bash mwr_starts runs the helper with: the first bash on the PATH.
STARTS_BASH_MAJOR="${STARTS_BASH_MAJOR:-$(bash -c 'printf %s "${BASH_VERSINFO[0]}"')}"
STARTS_BASH="$(bash -c 'printf %s "$BASH_VERSION"')"

# under <what it proves> <ceiling> <"shells programs">: the two summed, at most the ceiling, on the
# bash the ceilings were measured on.
under(){
  local n=$(( ${3% *} + ${3#* } ))
  if [ "$STARTS_BASH_MAJOR" != 3 ]; then
    echo "SUITE-PART-UNMEASURED the ceiling for $1 on bash $STARTS_BASH (major $STARTS_BASH_MAJOR): the ceilings are bash 3.2 counts, and this bash was never measured; it counted $n starts ($3 shells and programs)"
  elif [ "$n" -le "$2" ]; then ok; echo "  $1: $n starts ($3), ceiling $2"
  else bad "$1: $n starts ($3 shells and programs), past the ceiling of $2"; fi
}

# =================================================================================================
# 1. The counter counts what it says. The script forks five shells it runs a command in (four
#    command substitutions and a subshell) and runs three programs (cat, tr, date). It holds no
#    pipeline, whose elements are counted on some bashes and not on 3.2, so five is the count on
#    3.2 and the least any bash forks for it.
# =================================================================================================
fresh "$OLD" 0 "$GREEN"
CTL="$WORKDIR/control.sh"
cat > "$CTL" <<'EOF'
x=$(printf a)
y=$(cat /dev/null)
f(){ printf '%s' "$1"; }
z=$(f q)
w=$(tr b c <<< b)
date > /dev/null
( : )
printf '%s %s %s\n' "$x" "$z" "$w"
EOF
got="$(mwr_starts_of "$CTL")"
if [ "$STARTS_BASH_MAJOR" = 3 ]; then
  check_eq "the counter finds the five shells and three programs a known script starts" "5 3" "$got"
else
  check_eq "the counter finds the three programs a known script starts" "3" "${got#* }"
  if [ "${got% *}" -ge 5 ] 2>/dev/null; then ok
  else bad "the counter finds at least the five shells a known script forks, on bash $STARTS_BASH (it found '${got% *}')"; fi
  echo "SUITE-PART-UNMEASURED the exact count of shells for the known script on bash $STARTS_BASH (major $STARTS_BASH_MAJOR), measured only on bash 3.2: this bash counted ${got% *}"
fi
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
# Each ceiling is about a tenth over the count measured for its path when the ceiling was set.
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
# Raised from 217 by #5018 phase 4, which reads the drafts switch at every run's turn, a read this
# path did not make before: measured 208 before it and 219 after (110 shells, 109 programs) on bash
# 3.2, the same 11 starts every path here gained, with the 9 of headroom it had kept.
under "a merge a gate refuses" 228 "$got"

echo
mwr_harness_result
