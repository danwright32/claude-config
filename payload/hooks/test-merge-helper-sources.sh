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

# The rule for a red the pull request did not cause lives in its own file so the helper stays
# under SCRIPT_MAX_BYTES (#4777). The helper stops early without it, so it has to be installed
# with the helper and define what the helper calls of it.
if [ -f "$WORK/lib/merge-untouched-red.sh" ]; then pass
else fail "lib/merge-untouched-red.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; . "$HOOK_DIR/lib/merge-untouched-red.sh" >/dev/null 2>&1 \
  && declare -F untouched_red >/dev/null && declare -F untouched_rerun >/dev/null \
  && declare -F uc_claim >/dev/null && declare -F uc_count >/dev/null && declare -F uc_spent >/dev/null ); then pass
else fail "lib/merge-untouched-red.sh did not load, or lacks one of untouched_red, untouched_rerun, uc_claim, uc_count and uc_spent, which the merge helper calls"; fi
# The stop on an approval the helper's own update dropped lives in its own file for the same reason
# (#4868), and the helper stops early without it too.
if [ -f "$WORK/lib/merge-approval-dropped.sh" ]; then pass
else fail "lib/merge-approval-dropped.sh is not installed with the merge helper, so every merge stops early saying it is missing"; fi
if ( MWR_LIB="$HOOK_DIR/lib"; . "$HOOK_DIR/lib/merge-approval-dropped.sh" >/dev/null 2>&1 \
  && declare -F approval_arm >/dev/null && declare -F approval_check >/dev/null ); then pass
else fail "lib/merge-approval-dropped.sh did not load, or lacks one of approval_arm and approval_check, which the merge helper calls"; fi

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

echo "merge-helper-sources: the helper's load check names every merge-read.sh function it calls (#4604)"

# The helper stops at once when lib/merge-read.sh lacks a function it calls, from a hand written
# list on its `for mr_fn in ... ; do` line. Each name called above that lib/merge-read.sh defines
# must be in that list, so a call added without it fails here.
listed="$(awk '/^for mr_fn in /{on=1} on{print} on && /; do/{exit}' "$WORK/lib/merge-when-ready.sh" \
  | sed -e 's/^for mr_fn in //' -e 's/; do.*//' -e 's/\\$//' | tr -s ' \n' '\n' | grep -E '^mt_' | sort -u)"
if [ "$(printf '%s\n' "$listed" | grep -c .)" -ge 5 ]; then pass
else fail "control: the helper's load check list of merge-read.sh functions was not found or names almost nothing: [$listed]"; fi
unlisted="$( . "$HOOK_DIR/lib/merge-read.sh" || { echo "lib/merge-read.sh did not load"; exit 0; }
  for n in $names; do
    declare -F "$n" >/dev/null || continue
    printf '%s\n' "$listed" | grep -qx -- "$n" || printf '%s ' "$n"
  done )"
if [ -z "$unlisted" ]; then pass
else fail "the helper calls lib/merge-read.sh functions its load check (for mr_fn in ...) does not name, so a stale lib reaches the call before anything says so: $unlisted"; fi
# The control: the reading of commands is not in that file, so the row above would see a name of it.
if ( . "$HOOK_DIR/lib/merge-read.sh" && ! declare -F mt_runs_merge >/dev/null ); then pass
else fail "control: lib/merge-read.sh did not load, or defines mt_runs_merge, the reading of commands"; fi
# And every caller of lib/merge-target.sh still has the half that moved.
if ( . "$HOOK_DIR/lib/merge-target.sh" && declare -F mt_pr_view >/dev/null && declare -F mt_runs_merge >/dev/null \
     && declare -F mt_review_allowed >/dev/null && [ "$MT_SIGNIN_RC" = 6 ] && [ "$MT_CONNECT_RC" = 7 ] ); then pass
else fail "lib/merge-target.sh no longer hands its callers the reading of GitHub (mt_pr_view, mt_review_allowed, MT_SIGNIN_RC, MT_CONNECT_RC) beside the reading of commands"; fi

echo "merge-helper-sources: the helper fits in what the command reader reads of a script (#4777)"

# The reader leaves a script over SCRIPT_MAX_BYTES unread, so a script that runs a helper grown past
# it no longer reads as one that merges, and the gates stop refusing it. What the helper grows by
# goes in a file it sources instead.
kib="$(sed -n -E 's/^SCRIPT_MAX_BYTES = ([0-9]+) \* 1024$/\1/p' "$HOOK_DIR/lib/shell-words.py")"
case "$kib" in
  ''|*[!0-9]*) fail "control: SCRIPT_MAX_BYTES was not found in lib/shell-words.py as <n> * 1024, so the helper's size is judged against nothing" ;;
  *)
    pass
    size="$(wc -c < "$HOOK_DIR/lib/merge-when-ready.sh" | tr -d ' ')"
    if [ "$size" -le $((kib * 1024)) ]; then pass
    else fail "lib/merge-when-ready.sh is $size bytes, over the $((kib * 1024)) the command reader reads of a script (SCRIPT_MAX_BYTES in lib/shell-words.py), so a script that runs it is not read as one that merges"; fi ;;
esac

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
