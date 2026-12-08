#!/usr/bin/env bash
# Tests for what lib/merge-when-ready.sh sources (claude-config#3772).
#
# The Slack drafts gate walks every file a script sources before the script may run, inside a
# budget, and test-slack-drafts-only-gate.sh holds the walk of the merge helper to a number of
# steps. The helper reads a pull request and never a command, so it sources lib/merge-read.sh, the
# half of the merge reading that asks GitHub, and not lib/merge-target.sh, which reads commands and
# grows with every route to a merge it learns. Sourcing the reader again would put the helper's walk
# back over that budget, and the one script allowed to merge would be refused at its own merge.
#
# Run: bash ~/.claude/hooks/test-merge-helper-sources.sh

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mwr-sources.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }

echo "merge-helper-sources: the files the merge helper sources (#3772)"

# Everything the helper sources, and what those source in turn, as the installer follows them.
if python3 "$HOOK_DIR/lib/install-hook-libs.py" "$HOOK_DIR/lib" "$WORK/lib" merge-when-ready.sh > "$WORK/install.out" 2>&1; then pass
else fail "the merge helper and what it sources could not be installed into a scratch folder: $(head -c 400 "$WORK/install.out")"; fi

if [ -f "$WORK/lib/merge-read.sh" ]; then pass
else fail "the merge helper does not source lib/merge-read.sh, the half of the merge reading that asks GitHub"; fi
for reads_commands in merge-target.sh push-scope.sh; do
  if [ -f "$WORK/lib/$reads_commands" ]; then
    fail "the merge helper sources lib/$reads_commands, by itself or through a file it sources. That file reads commands, which the helper never does, and the Slack drafts gate walks all of it before every merge the helper makes"
  else pass; fi
done

echo "merge-helper-sources: every reading the helper asks for is in what it sources (#3772)"

# Each mt_ name on a line of code in the helper and the files it sources, but for the file that
# defines them.
asked_names() {
  local f
  for f in "$WORK"/lib/*.sh; do
    [ "${f##*/}" != merge-read.sh ] || continue
    grep -v -E '^[[:space:]]*#' "$f" | grep -o -E '\bmt_[a-z_]+\b'
  done | sort -u
}
names="$(asked_names)"
count="$(printf '%s\n' "$names" | grep -c .)"
if [ "$count" -ge 5 ]; then pass
else fail "control: only $count names of the merge reading were found in the helper's files, so the row below asks about almost nothing: [$names]"; fi
missing="$( . "$HOOK_DIR/lib/merge-read.sh" || { echo "lib/merge-read.sh did not load"; exit 0; }
  for n in $names; do declare -F "$n" >/dev/null || printf '%s ' "$n"; done )"
if [ -z "$missing" ]; then pass
else fail "the helper or a file it sources calls what lib/merge-read.sh does not define: $missing"; fi
# The control: the reading of commands is not in that file, so the row above would see a name of it.
if ( . "$HOOK_DIR/lib/merge-read.sh" && ! declare -F mt_runs_merge >/dev/null ); then pass
else fail "control: lib/merge-read.sh did not load, or defines mt_runs_merge, the reading of commands"; fi
# And every caller of lib/merge-target.sh still has the half that moved.
if ( . "$HOOK_DIR/lib/merge-target.sh" && declare -F mt_pr_view >/dev/null && declare -F mt_runs_merge >/dev/null \
     && declare -F mt_review_allowed >/dev/null && [ "$MT_SIGNIN_RC" = 6 ] && [ "$MT_CONNECT_RC" = 7 ] ); then pass
else fail "lib/merge-target.sh no longer hands its callers the reading of GitHub (mt_pr_view, mt_review_allowed, MT_SIGNIN_RC, MT_CONNECT_RC) beside the reading of commands"; fi

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
