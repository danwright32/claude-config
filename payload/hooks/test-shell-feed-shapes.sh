#!/usr/bin/env bash
# Tests that no way of handing a shell its commands runs a guarded command the shared reader does
# not read (claude-config#4507). Run: bash ~/.claude/hooks/test-shell-feed-shapes.sh
#
# lib/shell-feed-shapes.py builds every call its parts make (a feeder, a shell and what stands in
# front of its name), runs each under a real bash and zsh with stand ins that write what ran, and
# asks lib/shell-words.py for its reading. A call whose guarded command a shell ran, and that the
# reader neither gives as a command nor names as a line it could not read, fails here by name.
# The same calls asked of each gate's own hook are test-shell-feed-shapes-gates.sh and
# test-shell-feed-shapes-merge-gates.sh.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

missing=""
for f in lib/shell-feed-shapes.py lib/shell-feed-shapes-suite.sh lib/shell-words.py; do
  [ -f "$DIR/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-shell-feed-shapes: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/shell-feed-shapes-suite.sh"
sfs_setup

echo "the generator: the same calls every time, and as many as its parts make"
# Feeders, launches, calls with no shell named, and calls in all. A part added or removed changes
# this line on purpose, in the commit that does it.
EXPECTED_COUNTS="31 20 12 632"
got="$(python3 -B "$SFS_ENGINE" count 2>&1)"
if [ "$got" = "$EXPECTED_COUNTS" ]; then check "the parts make the calls expected" ok
else check "the parts make the calls expected" "count printed [$got], expected [$EXPECTED_COUNTS]"; fi
python3 -B "$SFS_ENGINE" list > "$WORK/list-1" 2>&1
python3 -B "$SFS_ENGINE" list > "$WORK/list-2" 2>&1
lines="$(grep -c . "$WORK/list-1")"
if [ "$lines" = "${EXPECTED_COUNTS##* }" ]; then check "the list holds every call" ok
else check "the list holds every call" "$lines lines, expected ${EXPECTED_COUNTS##* }"; fi
if cmp -s "$WORK/list-1" "$WORK/list-2"; then check "two listings are the same calls in the same order" ok
else check "two listings are the same calls in the same order" "they differ"; fi
repeated="$(cut -f1 "$WORK/list-1" | sort | uniq -d | head -3 | tr '\n' ' ')"
if [ -z "$repeated" ]; then check "no two calls share a name" ok
else check "no two calls share a name" "repeated: $repeated"; fi
# The shapes the issue names stand in the list as written there.
cut -f2 "$WORK/list-1" > "$WORK/list-calls"
for want in \
  "echo 'git worktree add /tmp/x -b y' | bash" \
  "printf '%s\\\\n' 'git worktree add /tmp/x -b y' | sh" \
  "bash <<< 'git worktree add /tmp/x -b y'" \
  "cat <<'EOF' | tee /dev/null | bash\\ngit worktree add /tmp/x -b y\\nEOF" \
  "sed -e 's/^#//' <<'EOF' | bash\\n#git worktree add /tmp/x -b y\\nEOF" \
  "{ cat <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\n} | bash" \
  "cat > ./made.sh <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\nbash ./made.sh" \
  "bash <(cat <<'EOF'\\ngit worktree add /tmp/x -b y\\nEOF\\n)" \
  "builtin command bash -c 'git worktree add /tmp/x -b y'" \
  "builtin eval 'git worktree add /tmp/x -b y'"; do
  if grep -qxF -- "\"$want\"" "$WORK/list-calls"; then check "the list holds a shape the issue names" ok
  else check "the list holds a shape the issue names" "not found: $want"; fi
done

echo "the reader: every call a real shell runs the guarded command of is read, or named as unreadable"
if sfs_run "the reader, every call" reader --hooks "$DIR" --work "$WORK/reader"; then
  calls="$(sfs_number calls)"; ran="$(sfs_number ran)"; unread="$(sfs_number unread)"
  quiet="$(sfs_number ran_in_no_shell)"; unmeasured="$(sfs_number unmeasured)"
  if [ "${calls:-0}" = "${EXPECTED_COUNTS##* }" ]; then check "the run took every call" ok
  else check "the run took every call" "it took ${calls:-none} of ${EXPECTED_COUNTS##* }"; fi
  # Every call is run and read, run by no shell, or named as unmeasured: none goes missing.
  if [ "$(( ${ran:-0} + ${quiet:-0} + ${unmeasured:-0} ))" = "${calls:-x}" ]; then check "every call is accounted for" ok
  else check "every call is accounted for" "ran ${ran:-0}, ran in no shell ${quiet:-0}, unmeasured ${unmeasured:-0}, of ${calls:-none}"; fi
  if [ "${unread:-x}" = 0 ]; then check "no call ran a guarded command the reader did not read" ok
  else check "no call ran a guarded command the reader did not read" "unread: ${unread:-not counted}"; fi
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
