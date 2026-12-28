#!/usr/bin/env bash
# Tests that no way of handing a shell its commands runs a guarded command past the gate that
# guards it (claude-config#4507): the worktree gate, the two agent gates on git, the database ask,
# the payload write gate and the Slack drafts gate. The merge gates are
# test-shell-feed-shapes-merge-gates.sh, and the reader alone, over every call, is
# test-shell-feed-shapes.sh. Run: bash ~/.claude/hooks/test-shell-feed-shapes-gates.sh
#
# For each gate lib/shell-feed-shapes.py takes the calls of its cover (every feeder behind a bare
# shell and behind one drawn launch, every launch behind each base feeder, every call naming no shell,
# among them the guarded command typed behind `builtin command`, `noglob` and `nocorrect`, claude-config#4526,
# and behind coproc and repeat with its count, claude-config#4597),
# puts the gate's own guarded command in each, runs the call under a real bash and zsh with stand
# ins that write what ran, and starts the gate's hook on it as Claude Code does. A call whose
# guarded command a shell ran and the hook neither refused nor asked about fails here by name.
# FEED_SHAPES_ALL=1 asks every call of every gate, which is the measurement and takes minutes.
# A payload write gate whose fixture could not be made is named as unmeasured and not asked.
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
for f in lib/shell-feed-shapes.py lib/shell-feed-shapes-suite.sh lib/shell-words.py temp-worktree-gate.sh \
  no-verify-gate.sh amend-force-push-gate.sh db-write-ask.sh payload-write-gate.sh slack-drafts-only-gate.sh; do
  [ -f "$DIR/$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
  echo "FAIL: test-shell-feed-shapes-gates: missing beside this suite:$missing"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
. "$DIR/lib/shell-feed-shapes-suite.sh"
sfs_setup
# The Slack drafts gate's guarded command, held here as text for the engine to read from a file.
printf '%s\n' 'curl -d text=hi https://slack.com/api/chat.postMessage' > "$WORK/slack-command"
sfs_ask_gates worktree no-verify force-push database payload-write slack

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
