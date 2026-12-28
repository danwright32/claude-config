#!/usr/bin/env bash
# Tests that a suite sourcing lib/merge-push-route-harness.sh fails, naming the line, when a row
# line of its own file never ran (claude-config#5120).
#
# Run: bash ~/.claude/hooks/test-merge-push-route-harness.sh
#
# A row whose line bash cannot run (a row name glued to a path prints "No such file or directory"
# and exits 127) moves neither counter, so the counts alone cannot show it; the harness checks
# that every row line of the suite's file ran a check.
# Each case below is a small suite file written here, sourcing the real harness and run as its own
# process with this shell, so the line numbers it names are the fixture's own.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS="$HOOK_DIR/lib/merge-push-route-harness.sh"
if [ ! -r "$HARNESS" ]; then
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there is nothing to test. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

passed=0
failed=0
pass() { passed=$((passed + 1)); }
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
holds() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

T="$(mktemp -d "${TMPDIR:-/tmp}/mpr-rows.XXXXXX")"
trap 'rm -rf "$T"' EXIT

# Writes a fixture suite: line 1 sources the harness, stdin is lines 2 onward.
fixture() {  # $1 = the file's name
  { printf '. "%s"\n' "$HARNESS"; cat; } > "$T/$1"
}
# Runs a fixture with this shell, from its own folder ; sets OUT and RC.
run() {  # $1 = the file's name
  OUT="$(cd "$T" && "$BASH" "./$1" 2>&1)"; RC=$?
}
# Reports what a fixture printed, for a row that failed.
shown() { printf '%s\n' "$OUT" | sed 's/^/      | /'; }

echo "merge-push-route-harness: a row line that never ran fails its suite (#5120)"

# The #5120 row: a row name glued to a path is run as a path, prints "No such file or
# directory", and counts nothing.
fixture glued.sh <<'EOF'
pass
F=/var/feat
lands"$F" x
mpr_harness_result
EOF
run glued.sh
if [ "$RC" -ne 0 ]; then pass; else fail "a row name glued to a path left its suite green (exit $RC)"; shown; fi
if holds "$OUT" "row line 4 never ran"; then pass; else fail "the glued row's line 4 was not named as never run"; shown; fi
if holds "$OUT" "SUITE-RESULT passed=1 failed=1"; then pass; else fail "the glued row's suite did not count its unrun line as one failure beside the one pass"; shown; fi

# Rows in a loop over a list that came up empty: one calls pass itself, one calls a row helper the
# suite defines, which is a row line once the helper has run a check anywhere.
fixture emptyloop.sh <<'EOF'
pass
EMPTY=""
for c in $EMPTY; do
  pass
done
check() { pass; }
check
for c in $EMPTY; do check; done
for c in $EMPTY; do X="a b" check; done
mpr_harness_result
EOF
run emptyloop.sh
if [ "$RC" -ne 0 ]; then pass; else fail "a row in a loop over an empty list left its suite green (exit $RC)"; shown; fi
if holds "$OUT" "row line 5 never ran"; then pass; else fail "pass inside the empty loop, line 5, was not named as never run"; shown; fi
if holds "$OUT" "row line 9 never ran"; then pass; else fail "the suite's own row helper called in the empty loop, line 9, was not named as never run"; shown; fi
if holds "$OUT" "row line 10 never ran"; then pass; else fail "the row helper with a name set in front of it, line 10, was not named as never run"; shown; fi
if holds "$OUT" "row line 8 never ran" || holds "$OUT" "row line 7 never ran" || holds "$OUT" "row line 2 never ran"; then
  fail "a row line that ran was named as never run"; shown
else pass; fi

cat > "$T/moved-helpers.sh" <<'EOF'
moved_row() { pass; }
moved_world() { [ -n "$T_BROKEN" ] && fail "the world could not be made"; return 0; }
EOF
fixture movedhelper.sh <<'EOF'
. ./moved-helpers.sh
T_BROKEN=""
moved_world
EMPTY=""
moved_row
for c in $EMPTY; do moved_row; done
if [ -n "$EMPTY" ]; then moved_world; fi
mpr_harness_result
EOF
run movedhelper.sh
if [ "$RC" -ne 0 ] && holds "$OUT" "row line 7 never ran"; then pass; else fail "a row helper kept in a harness, called in the empty loop on line 7, was not named as never run (exit $RC)"; shown; fi
if holds "$OUT" "SUITE-RESULT passed=1 failed=1"; then pass; else fail "a function of a harness that reaches no check was taken for a row helper, or a row that ran was named"; shown; fi

# A row after the suite exited early, with success, before its result line.
fixture earlyexit.sh <<'EOF'
pass
if true; then exit 0; fi
pass
mpr_harness_result
EOF
run earlyexit.sh
if [ "$RC" -ne 0 ]; then pass; else fail "a suite that exited before a row and its result line read green (exit $RC)"; shown; fi
if holds "$OUT" "row line 4 never ran"; then pass; else fail "the row after the early exit, line 4, was not named as never run"; shown; fi
if holds "$OUT" "SUITE-RESULT passed=1 failed=1"; then pass; else fail "the early exit's suite did not print a result counting its unrun line"; shown; fi

# What was red stays red: a suite that exits early with a failure keeps its own exit code.
fixture redexit.sh <<'EOF'
pass
exit 3
pass
mpr_harness_result
EOF
run redexit.sh
if [ "$RC" -eq 3 ]; then pass; else fail "a suite exiting 3 early ended with $RC"; shown; fi
fixture redrow.sh <<'EOF'
pass
fail "a real failure"
mpr_harness_result
EOF
run redrow.sh
if [ "$RC" -ne 0 ] && holds "$OUT" "SUITE-RESULT passed=1 failed=1"; then pass; else fail "a suite with a failed row did not stay red with one failure (exit $RC)"; shown; fi

# A marker excuses a row line only with a reason after it.
fixture nomark.sh <<'EOF'
pass
[ -n "${MPR_NOT_SET:-}" ] && pass  # row-may-skip:
mpr_harness_result
EOF
run nomark.sh
if [ "$RC" -ne 0 ] && holds "$OUT" "row line 3 never ran"; then pass; else fail "a marker with no reason excused a row line that never ran (exit $RC)"; shown; fi
# A row in the branch a machine does not take, as test-merge-tool-caller.sh's row of a file git
# cannot read is under root: unmarked it fails; the clean file below carries it marked.
fixture unmarked.sh <<'EOF'
check_row() { pass; }
check_row "a file this user can read"
if [ -r /dev/null ]; then
  echo "SUITE-PART-UNMEASURED the row below, as a machine that reads the file does"
else
  check_row "a file this user cannot read"
fi
mpr_harness_result
EOF
run unmarked.sh
if [ "$RC" -ne 0 ] && holds "$OUT" "row line 7 never ran"; then pass; else fail "an unmarked row in the branch not taken did not fail its suite (exit $RC)"; shown; fi

# A clean file passes: every row line ran, and the lines that are no rows are not asked about.
fixture clean.sh <<'EOF'
pass
for c in a b; do
  if [ -n "$c" ]; then
    pass
  else
    fail "an else branch, which runs only on a failure"
  fi
done
# pass, in a comment
cat > /dev/null <<'BODY'
pass
lands x
BODY
cat > /dev/null <<-BODY
	pass
	BODY
[ -n "${MPR_NOT_SET:-}" ] && pass  # row-may-skip: runs only where MPR_NOT_SET is set, which this suite never sets
check_row() { pass; }
check_row "a file this user can read"
if [ -r /dev/null ]; then
  echo "SUITE-PART-UNMEASURED the row below, as a machine that reads the file does"
else
  check_row "a file this user cannot read"  # row-may-skip: a user who reads the file runs the branch above
fi
pass \
  && true
x="$(echo a <<< b)"; [ -n "$x" ] && pass
y='cat <<NOPE, in quotes, opens no heredoc'; [ -n "$y" ] && pass
mpr_harness_result
EOF
run clean.sh
if [ "$RC" -eq 0 ]; then pass; else fail "a suite whose every row line ran did not pass (exit $RC)"; shown; fi
if holds "$OUT" "SUITE-RESULT passed=7 failed=0"; then pass; else fail "the clean suite's count is not its seven checks"; shown; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
