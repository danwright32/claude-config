#!/bin/bash
# The bigger is better guard's weekly line, for the end of turn issue review (claude-config#4184).
#
#   bigger-is-better-weekly.sh line   prints the line this review should carry, or nothing
#   bigger-is-better-weekly.sh sent   records that the line went out, which starts its week
#
# `line` prints one line when something about the guard needs Dan (bigger-is-better-review.mjs
# --weekly decides what, from this Mac's records), or when that could not be worked out, and nothing
# on a week with nothing to look into. `sent` is run only once the review carrying the line was
# delivered, so a review that could not go out does not cost the week its line. Until `sent`, every
# review past its cooldown carries the line again. A line that could not be built is said once a
# week, judged by the age of the same stamp.
#
# A suite never reads the real records: under a test run, or with the issue spool pointed elsewhere,
# both commands do nothing unless CLAUDE_BIGGER_IS_BETTER_DIR names a folder. The clock is
# CLAUDE_BIGGER_IS_BETTER_NOW (ms) when set. Always exits 0: the review it rides on goes out whatever
# happens here. Proved by tests/test-bigger-is-better-review.sh and test-feature-issue-review.sh.
set -u
SELF_DIR="${BASH_SOURCE[0]%/*}"; [ "$SELF_DIR" != "${BASH_SOURCE[0]}" ] || SELF_DIR=.
SELF_DIR="$(cd "${SELF_DIR:-/}" && pwd)"

if [ -z "${CLAUDE_BIGGER_IS_BETTER_DIR:-}" ] && { [ -n "${CLAUDE_SUITE_RUN_ID:-}" ] || [ -n "${CLAUDE_ISSUE_SPOOL_DIR:-}" ]; }; then
  exit 0
fi

# The folder, by the rule the mod's own recordFolder holds: the variable when it is set, and the
# folder beside ~/.claude otherwise. One that is no absolute path is never read or written.
DIR="${CLAUDE_BIGGER_IS_BETTER_DIR:-}"
if [ -z "$DIR" ] && [ -n "${HOME:-}" ]; then DIR="$HOME/.claude-bigger-is-better"; fi
STAMP="${DIR%/}/weekly-line.stamp"
placed=yes
case "$DIR" in /*) ;; *) placed=no ;; esac

case "${1:-}" in
  line)
    why=""
    if [ "$placed" = no ]; then
      printf '%s\n' "The bigger is better guard's weekly line could not be built (its records folder is named ${DIR:-nowhere}, which is not an absolute path), so whether it needs you is not known."
      exit 0
    elif ! command -v node >/dev/null 2>&1; then
      why="node is not installed"
    else
      err="$(mktemp "${TMPDIR:-/tmp}/claude-bigger-is-better-weekly.XXXXXX" 2>/dev/null)" || err="/dev/null"
      rc=0
      out="$(node --experimental-strip-types --no-warnings "$SELF_DIR/bigger-is-better-review.mjs" --weekly 2>"$err")" || rc=$?
      if [ "$rc" -ne 0 ]; then
        why="its runner exited $rc: $(head -n 1 "$err" 2>/dev/null | cut -c1-160)"
      fi
      [ "$err" = "/dev/null" ] || rm -f "$err"
      if [ -z "$why" ]; then
        [ -z "$out" ] || printf '%s\n' "$out"
        exit 0
      fi
    fi
    # Said once a week, like the line it stands in for, never at every review.
    if [ ! -f "$STAMP" ] || [ -n "$(find "$STAMP" -mmin +10080 2>/dev/null)" ]; then
      printf '%s\n' "The bigger is better guard's weekly line could not be built ($why), so whether it needs you is not known; it is tried again next week."
    fi
    ;;
  sent)
    [ "$placed" = yes ] || exit 0
    case "${CLAUDE_BIGGER_IS_BETTER_NOW:-}" in ''|*[!0-9]*) at=$(( $(date +%s) * 1000 )) ;; *) at="$CLAUDE_BIGGER_IS_BETTER_NOW" ;; esac
    mkdir -p "$DIR" 2>/dev/null && printf '%s' "$at" > "$STAMP" 2>/dev/null || true
    ;;
  *)
    echo "bigger-is-better-weekly: takes line or sent" >&2
    ;;
esac
exit 0
