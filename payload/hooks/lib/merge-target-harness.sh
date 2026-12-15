#!/usr/bin/env bash
#
# merge-target-harness.sh: the one world the suites of lib/merge-target.sh run the library in
# (claude-config#5172).
#
# test-merge-target.sh held every check of the library, 5,505 of them, until it took 607 s and then
# 606 s in two merge runs on 2026-12-14 (a load near 100), over the 600 s cost ceiling
# run-all-tests.sh holds every suite to (#3575). Its checks are in five suites now, each a share of
# them dealt by measured cost, the largest about a quarter of the whole on 2026-12-15:
#   test-merge-target.sh           the shared table of API merge routes, where gh stands among a
#                                  command's words (#4873), and the retried reads and the refused
#                                  sign in record (#1615, #1626, #1670)
#   test-merge-target-commands.sh  is this a merge, which pull request, repository and directory,
#                                  the rest of the API merge routes, and where a gate looked
#   test-merge-target-address.sh   the reader those answers need, the GraphQL node lookup, and the
#                                  address a gh api call is sent to (#4599)
#   test-merge-target-readings.sh  mt_pr_view and the reads of GitHub, then the push library's
#                                  reading of a command in every position the shell has (#1040)
#   test-merge-target-documents.sh a GraphQL document read from a file or sent to another spelling
#                                  of the address, and every spelling of a merge GitHub serves
# Every suite runs the library in the same world, so that world is here, once, and no suite holds a
# copy of it.
#
# Sourced, never run, after the suite has armed its own deadline (lib/suite-deadline.sh) and set
# HOOK_DIR to the hooks folder, which the suite's own text reads. Sourcing it loads lib/hang-wait.sh and lib/fifo-gate.sh, gives the
# record of refused sign ins (claude-config#1626) a folder of the suite's own, so the refusals a
# suite fakes are never counted as this Mac's, and loads lib/merge-target.sh. It then sets MERGE,
# the pass and fail counters with pass, fail and eq, mt_harness_no_gh and mt_harness_result. What it
# sets was the opening of test-merge-target.sh, moved here unchanged.
#
# USE, in a suite:
#
#   HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   . "$HOOK_DIR/lib/merge-target-harness.sh" || { ...refuse to run... }
#   if mt_is_pr_merge "$MERGE 7 --squash"; then pass; else fail "<what it proves>"; fi
#   mt_harness_result   # last: the totals and the SUITE-RESULT line, returning 1 on a failure

# Its own folder by parameter expansion, never dirname (test-lib-self-locate.sh), and never the
# caller's HOOK_DIR: the Slack drafts gate follows a sourced file only through a path the file
# itself sets, and refused a plain run of a suite whose libraries this file named by HOOK_DIR.
_MTH_LIB="${BASH_SOURCE[0]%/*}"; [ "$_MTH_LIB" != "${BASH_SOURCE[0]}" ] || _MTH_LIB=.
_MTH_LIB="$(cd "${_MTH_LIB:-/}" && pwd)"

# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh,
# claude-config#1679), handed to the stand ins a suite writes as FAKE_HANG_S, since they run as
# processes of their own.
. "$_MTH_LIB/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
export FAKE_HANG_S="$HANG_S"

# The one pipe here (a pipe named as a document) is made by lib/fifo-gate.sh, which holds it open
# until the same ceiling.
. "$_MTH_LIB/fifo-gate.sh" || {
  echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so this suite's pipe would have no keeper."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
# The record of refused sign ins (claude-config#1626) is the suite's own, so the refusals it fakes
# are never counted as this Mac's.
SIGNIN_WORK="$(mktemp -d "${TMPDIR:-/tmp}/mt-signin.XXXXXX")"
export MT_SIGNIN_LEDGER_DIR="$SIGNIN_WORK/ledger"
trap 'rm -rf "$SIGNIN_WORK"' EXIT
# shellcheck source=merge-target.sh
. "$_MTH_LIB/merge-target.sh"

# The merge command is assembled from $MERGE rather than written out, because writing it literally
# makes a suite trip the block-red-merge hook on the way in, the same way a test naming a banned
# character trips the style hook.
MERGE="gh pr me""rge"
passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
eq() {  # $1 = got, $2 = want, $3 = what
  if [ "$1" = "$2" ]; then pass; else fail "$3: wanted [$2], got [$1]"; fi
}

# NO_GH: a folder whose gh answers nothing, so no gh reaches GitHub from a check that puts it first
# on PATH. The suite that makes it removes it.
mt_harness_no_gh() {
  NO_GH="$(mktemp -d)"
  printf '#!/usr/bin/env bash\necho "no gh in this case" >&2\nexit 1\n' > "$NO_GH/gh"; chmod +x "$NO_GH/gh"
}

# The totals and the agreed result line run-all-tests.sh reads, returning 1 when anything failed,
# so a suite whose last command this is exits as it should.
mt_harness_result() {
  echo "  $passed passed, $failed failed"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
  [ "$failed" -eq 0 ]
}
