#!/usr/bin/env bash
# Tests for claude-share.sh, the measure of how much of the disk Claude Code's own files take, which
# the low free space warning starts in the background and reads back (#3235).
#
# Measuring Claude's folders took 5 to 30 seconds on the personal MacBook on 2026-12-05, against a
# prompt hook that has 10 in all, so the warning never waits on it: it starts the measure detached
# and says what the last one that finished found. The rows here hold it to that: a figure with its
# share of used space and its age, a run in progress never waited on, two never at once, and a
# measure that failed or died said as such, never a blank or a zero. The lock, the mark and the
# detached start are lib/detached-start.sh's, so the rows on two at once and on a run that died are
# that library's too; test-derived-data-sweep.sh drives it through the Xcode sweep.
#
# Nothing here measures this Mac: the measure is a stub (CLAUDE_SHARE_MEASURE), used space is given
# (CLAUDE_SHARE_USED_KIB), the clock is set (CLAUDE_SHARE_NOW) and the record lives in a throwaway
# folder. A detached run is waited for by its record appearing, never by a fixed sleep (L290).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SHARE="$DIR/claude-share.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
eq() { [ "$1" = "$2" ] && echo ok || echo "expected '$2', got '$1'"; }
has() { grep -qF -- "$2" <<< "$1" && echo ok || echo "'$2' not in: $1"; }
hasnt() { grep -qF -- "$2" <<< "$1" && echo "'$2' should not be in: $1" || echo ok; }

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-share.XXXXXXXX")" || TMP_ROOT=""
case "${TMP_ROOT%/}" in
  ''|/|"${HOME%/}") echo "test-claude-share: refusing to run: throwaway directory came back as '$TMP_ROOT'." >&2; exit 2 ;;
esac
trap 'touch "$TMP_ROOT/go" 2>/dev/null; rm -rf "$TMP_ROOT"' EXIT

check "claude-share.sh is there to run" "$([ -f "$SHARE" ] && echo ok || echo "missing: $SHARE")"

S=$'\037'
T0=2000000000
# A measure stub prints the lines scan.sh --sizes prints, from a file of its case, after waiting for
# the go file when the case asks it to, so a run can be held in progress for as long as a row needs.
STUB="$TMP_ROOT/measure"
cat > "$STUB" <<'EOF'
#!/bin/bash
[ -e "$CASE/wait" ] && until [ -e "$CASE/go" ]; do sleep 0.05; done
cat "$CASE/lines" 2>/dev/null
exit "$(cat "$CASE/rc" 2>/dev/null || echo 0)"
EOF
chmod +x "$STUB"
lines() { printf '%s\n' "$@" > "$CASE/lines"; }
share() { # share <state dir> <now> <mode>
  CASE="$CASE" CLAUDE_SHARE_STATE_DIR="$1" CLAUDE_SHARE_NOW="$2" CLAUDE_SHARE_MEASURE="$STUB" \
    CLAUDE_SHARE_USED_KIB="${USED:-80000000}" bash "$SHARE" "$3" 2>&1
}
finished() { [ -f "$1/last-result" ] && [ ! -e "$1/in-progress" ]; }
newcase() { CASE="$TMP_ROOT/case-$1"; ST="$TMP_ROOT/state-$1"; mkdir -p "$CASE"; }

# ================================================================================================
# No measure yet: nothing is named, and the warning says it started one
# ================================================================================================
newcase first
out="$(share "$ST" "$T0" --last)"
check "with no measure yet, --last says nothing" "$(eq "$out" "")"
lines "transcripts${S}15000000${S}measured${S}every transcript" "claude-temp${S}5000000${S}measured${S}the temp folder"
out="$(share "$ST" "$T0" --warn)"; rc=$?
check "the first warning says the measure has started" "$(has "$out" "Started measuring how much of this disk Claude Code's own files take, in the background")"
check "and names no figure, since none has finished" "$(hasnt "$out" " GB")"
check "and exits 0" "$(eq "$rc" 0)"
hang_wait "finished '$ST'" 0.05
check "the detached measure records what it found" "$(finished "$ST" && echo ok || echo "no record in $ST")"

# ================================================================================================
# A finished figure: GB, the share of used space, and how old it is
# ================================================================================================
out="$(share "$ST" "$((T0 + 7200))" --last)"
check "the figure is the sum of the kinds, in GB" "$(has "$out" "Claude Code's own files took 20.5 GB")"
check "with its share of the space in use when it was measured" "$(has "$out" "25% of the 81.9 GB in use")"
check "and how old it is" "$(has "$out" "measured 2 hour(s) ago")"
out="$(share "$ST" "$((T0 + 7200))" --warn)"
check "a later warning shows that figure" "$(has "$out" "20.5 GB")"
check "and says a new measure has started" "$(has "$out" "A new measure has started in the background")"
hang_wait "finished '$ST'" 0.05

# ================================================================================================
# A kind that could not be measured makes the figure a lower bound, and is named
# ================================================================================================
newcase partial
lines "transcripts${S}15000000${S}measured${S}every transcript" "worktrees${S}${S}unmeasured: timed out after 600s${S}"
share "$ST" "$T0" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 60))" --last)"
check "a kind left unmeasured makes it 'at least'" "$(has "$out" "at least 15.4 GB")"
check "and names that kind" "$(has "$out" "worktrees")"
lines "transcripts${S}15000000${S}partial: 1 of 2 path(s) could not be read in full${S}every transcript"
share "$ST" "$((T0 + 60))" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 120))" --last)"
check "a kind sized only in part makes it 'at least' too" "$(has "$out" "at least 15.4 GB")"

# ================================================================================================
# A failed measure says so, and the last figure that did finish still stands beside it
# ================================================================================================
newcase failed
lines "transcripts${S}15000000${S}measured${S}every transcript"
share "$ST" "$T0" --start > /dev/null; hang_wait "finished '$ST'" 0.05
lines; echo 2 > "$CASE/rc"
share "$ST" "$((T0 + 600))" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 660))" --last)"
check "a measure that failed says it failed" "$(has "$out" "failed")"
check "saying how" "$(has "$out" "exited 2")"
check "and the last figure that finished is still given, with its own age" "$(has "$out" "15.4 GB")"
check "aged from when it was measured" "$(has "$out" "measured 11 minute(s) ago")"
newcase failed-only
lines "transcripts${S}${S}unmeasured: du could not size any of the 3 path(s) it covers${S}" "claude-temp${S}${S}unmeasured: timed out after 600s${S}"
share "$ST" "$T0" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 60))" --last)"
check "a measure where no kind could be sized is a failure, never 0 GB" "$(has "$out" "failed")"
check "and gives no figure" "$(hasnt "$out" " GB")"
check "and says why" "$(has "$out" "no kind could be measured")"

# A copy of the last good figure that runs out of space partway (the measure runs when the disk is
# low) must leave the figure before it whole: a cp that empties what it writes to and fails stands in.
newcase full-copy
mkdir -p "$TMP_ROOT/full-cp"
printf '#!/bin/bash\n: > "${@: -1}"\nexit 1\n' > "$TMP_ROOT/full-cp/cp"; chmod +x "$TMP_ROOT/full-cp/cp"
lines "transcripts${S}15000000${S}measured${S}every transcript"
share "$ST" "$T0" --start > /dev/null; hang_wait "finished '$ST'" 0.05
lines "transcripts${S}21000000${S}measured${S}every transcript"
PATH="$TMP_ROOT/full-cp:$PATH" share "$ST" "$((T0 + 60))" --start > /dev/null; hang_wait "finished '$ST'" 0.05
lines; echo 2 > "$CASE/rc"
share "$ST" "$((T0 + 120))" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 180))" --last)"
check "a copy of the last good figure that fails partway leaves the one before it whole" "$(has "$out" "15.4 GB")"

# ================================================================================================
# Two never at once, and the warning never waits on the one running
# ================================================================================================
newcase twice
lines "transcripts${S}15000000${S}measured${S}every transcript"; : > "$CASE/wait"
out1="$(share "$ST" "$T0" --start)"; rc1=$?
check "the first --start starts it" "$(eq "$rc1" 0)"
out2="$(share "$ST" "$T0" --start)"; rc2=$?
check "a second --start while it runs starts nothing (75)" "$(eq "$rc2" 75)"
out="$(share "$ST" "$T0" --warn)"
check "the warning returned while the measure still runs, and says it is running" "$(has "$out" "already running")"
check "the run is still in progress, so the warning did not wait on it" "$([ -e "$ST/in-progress" ] && echo ok || echo "no in-progress mark")"
: > "$CASE/go"
hang_wait "finished '$ST'" 0.05
check "and once it ends its figure is recorded" "$(has "$(share "$ST" "$((T0 + 60))" --last)" "15.4 GB")"

# ================================================================================================
# A run that died, a record nobody can read, used space nobody could read, --auto by hand
# ================================================================================================
newcase died
mkdir -p "$ST"; printf 'started=%s\nlog=%s\n' "$T0" "$ST/run.log" > "$ST/in-progress"
out="$(share "$ST" "$((T0 + 300))" --last)"
check "a run marked in progress that holds no lock stopped before it finished" "$(has "$out" "stopped before it finished")"
check "and gives no figure" "$(hasnt "$out" " GB")"
newcase garbled
mkdir -p "$ST"; printf 'nonsense\n' > "$ST/last-result"
out="$(share "$ST" "$T0" --last)"
check "a record that cannot be read says so, never nothing" "$(has "$out" "could not be read")"
newcase noused
lines "transcripts${S}15000000${S}measured${S}every transcript"
USED=unreadable share "$ST" "$T0" --start > /dev/null; hang_wait "finished '$ST'" 0.05
out="$(share "$ST" "$((T0 + 60))" --last)"
check "used space that could not be read still gives the figure" "$(has "$out" "15.4 GB")"
check "and says its share is not known, never 0%" "$(has "$out" "share of it is not known")"
newcase byhand
out="$(CLAUDE_SHARE_STATE_DIR="$ST" bash "$SHARE" --auto 2>&1)"; rc=$?
check "--auto run by hand refuses, since it runs only under the lock --start takes" "$(eq "$rc" 2)"
out="$(CLAUDE_SHARE_STATE_DIR="$ST" bash "$SHARE" --bogus 2>&1)"; rc=$?
check "an unknown argument is refused, never read as --last" "$(eq "$rc:$(has "$out" "does not know")" "2:ok")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
