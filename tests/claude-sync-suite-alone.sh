# shellcheck shell=bash
_alone_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

suite_alone_refuse(){
  echo "FAIL: $(basename "$0"): $1. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$_alone_root/payload/hooks/lib/hang-wait.sh" || suite_alone_refuse "lib/hang-wait.sh is missing, so this suite's waits have no ceiling"
. "$_alone_root/payload/hooks/lib/wall-yardstick.sh" || suite_alone_refuse "lib/wall-yardstick.sh is missing, so this suite's timed rows have no yardstick"
_alone_kill_tree="$_alone_root/payload/hooks/lib/kill-tree.sh"
[ -f "$_alone_kill_tree" ] || suite_alone_refuse "lib/kill-tree.sh is missing, so nothing would stop what this suite starts"

export SYNC_WATCH_LOOP_MAX=1000000
SUITE_SCRATCH_HOME="${SUITE_SCRATCH_HOME:-${TMPDIR:-/tmp}/claude-sync}"
mkdir -p "$SUITE_SCRATCH_HOME" 2>/dev/null || SUITE_SCRATCH_HOME="${TMPDIR:-/tmp}"
bash "$_alone_root/claude-sync" reap-scratch 2>&1 | sed 's/^claude-sync: /test suite: /'
WORK="$(mktemp -d "$SUITE_SCRATCH_HOME/claude-sync-suite-work.XXXXXXXX")" || WORK=""
[ -n "$WORK" ] && [ -d "$WORK" ] || suite_alone_refuse "no throwaway folder could be made in $SUITE_SCRATCH_HOME"

suite_alone_cleanup(){
  bash "$_alone_kill_tree" "$$" 2>/dev/null || true
  [ -n "${WORK:-}" ] && rm -rf "$WORK"
  return 0
}
trap suite_alone_cleanup EXIT
trap 'suite_alone_cleanup; exit 130' INT
trap 'suite_alone_cleanup; exit 143' TERM
trap 'suite_alone_cleanup; exit 129' HUP

. "$_alone_root/tests/claude-sync-suite-helpers.sh" || suite_alone_refuse "tests/claude-sync-suite-helpers.sh is missing"
suite_guard_seams

export CLAUDE_HOME="$WORK/dot-claude" SYNC_REPO="$WORK/repo"
mkdir -p "$CLAUDE_HOME/hooks" "$SYNC_REPO/payload"
printf '{"hooks":{}}\n' > "$CLAUDE_HOME/settings.json"

section(){ echo ""; echo "$1"; }

suite_alone_result(){
  echo ""
  echo "PASS=$PASS FAIL=$FAIL"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$PASS" "$FAIL"
  [ "$FAIL" -eq 0 ]
}
