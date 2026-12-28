#!/usr/bin/env bash
#
# review-after-pr-nudge.sh
# Claude Code PreToolUse(Agent) hook. Advisory: it never refuses, and every path exits 0.
#
# When a session starts a review agent on a branch whose pull request is already open, the session
# is told, as additional context, that the review should have come before the pull request opened:
# a fix pushed for what it finds starts every check on the pull request again (claude-config#4358).
# review-before-pr-gate.sh holds the opening while a review runs; this is the same rule met from
# the other side, after an opening the gate never saw (a pull request opened by hand, or before
# the gate was installed).
#
# A review agent is the one the gate reads: an Agent call whose brief carries the line
# `REVIEWS BRANCH: <branch>`, read by lib/review-agents.py exactly as the gate reads it. The
# repository is the one the session's folder is a checkout of, found by po_checkout_slug in
# lib/pr-opening.sh, the gate's own lookup. The open pull requests come from gh.
#
# It says nothing where it cannot tell: no such line, a folder that is no checkout of a GitHub
# repository, gh failing, slow or answering in another shape. Silence never claims the branch has
# no pull request, so nothing it says is false. A library that will not load is said once, to the
# person, as the advisory hooks here say it.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat)"

# Most Agent calls are no review: a payload without the label's two words leaves before anything
# loads. Either word may be in any letter case, as the reader takes them. It is one regular
# expression anchored by ^.* and read byte by byte, never a case pattern with a star before each
# word: bash tries the second star again from every review, so a payload naming review many times
# and branch never takes time in the square of its size (claude-config#4570), and an unanchored
# expression is tried again from every review by the Linux C library in the same way.
NAMES_REVIEW_BRANCH='^.*[Rr][Ee][Vv][Ii][Ee][Ww].*[Bb][Rr][Aa][Nn][Cc][Hh]'
names_review_branch() {   # $1 = the payload as it came
  local LC_ALL=C
  [[ "$1" =~ $NAMES_REVIEW_BRANCH ]]
}
names_review_branch "$payload" || exit 0

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }
not_run() { hook_allow_notice "review-after-pr-nudge did not run: $1 Reinstall the hooks with claude-sync pull."; }

# Every library function it calls is checked here, since the fallback above stands in for the
# notice alone and a library of another version can load without one of its functions.
declare -F hook_context_json >/dev/null \
  || not_run "lib/hook-notice.sh is missing beside it, or is not the version it reads with, so its advice could not be handed over."
{ . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null && declare -F mt_review_checkout ps_clean_payload >/dev/null; } \
  || not_run "lib/merge-target.sh or lib/push-scope.sh is missing beside it, or did not load, so the repository of this session's folder could not be found."
{ . "$HOOK_DIR/lib/pr-opening.sh" 2>/dev/null && declare -F po_checkout_slug po_missing >/dev/null && [ -z "$(po_missing)" ]; } \
  || not_run "lib/pr-opening.sh is missing beside it, or it and lib/merge-target.sh are not the version it reads with, so the repository of this session's folder could not be found."
[ -f "$HOOK_DIR/lib/review-agents.py" ] \
  || not_run "lib/review-agents.py is missing beside it, so the branch a review agent's brief names could not be read."
command -v python3 >/dev/null 2>&1 \
  || not_run "python3 is not on PATH, and lib/review-agents.py reads the brief with it."

payload="$(ps_clean_payload "$payload")"
cwd="$(printf '%s' "$payload" | python3 -c 'import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except ValueError:
    d = None
c = d.get("cwd") if isinstance(d, dict) else None
sys.stdout.write(c if isinstance(c, str) else "")' 2>/dev/null)" || exit 0
[ -n "$cwd" ] && [ -d "$cwd" ] || exit 0
po_checkout_slug "$cwd" "" || exit 0
[ -n "$PO_SLUG" ] || exit 0

said="$(printf '%s' "$payload" | python3 "$HOOK_DIR/lib/review-agents.py" nudge --repo "$PO_SLUG" 2>/dev/null)" || exit 0
[ -n "$said" ] || exit 0
hook_context_json PreToolUse "$said"
exit 0
