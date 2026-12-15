#!/usr/bin/env bash
# report-mods-on-newest-claude-code.sh <logs folder>: tell Dan when the daily run of the mods' tests on
# the newest Claude Code failed, and say nothing when it passed (claude-config#3297). It also tells
# him when a guard proof failed on the pinned version, or that version's install did not finish
# (#5079), since pull requests use it.
#
# Run by the report job of .github/workflows/mods-on-newest-claude-code.yml, after the job that
# installs the newest release and runs tests/test-mods.sh, tests/test-mods-load-engine.sh and the
# bigger is better guard's proofs, tests/test-bigger-is-better-proofs.sh (#4185). That job leaves in
# the logs folder: version (the release it installed), test-mods.log, load-engine.log and proofs.log,
# and, since the proofs also run on the version the pull request checks pin (#5079), pinned-version
# and proofs-pinned.log, whose lines are shown apart so a reader sees which of the two failed.
# Any of them can be missing, when the install itself failed, and that is reported too.
#
# A failure opens ONE issue, labelled priority-p1, bug and mods, in the Ungrouped milestone, naming the
# version and the failing mods. While that issue is open, a later failing day comments on it instead
# of opening a second. It is found by a marker in its body, read from the list of open issues rather
# than from search, whose index lags. A passing day posts nothing, even with the issue open: whether
# it can be closed is Dan's call.
#
# Input, from the environment:
#   RESULT   the tests job's result (success, failure, cancelled, skipped)
#   RUN_URL  the workflow run, linked from what is posted
#   GH_REPO  owner/name to post in; gh reads it, with GH_TOKEN
# Exit 0 when nothing needed saying or it was posted; 1 when posting failed, which turns the run red,
# and GitHub then emails whoever last changed the workflow's schedule; 75 when the run was already held
# at the GitHub allowance floor kept for merges (payload/hooks/lib/gh-allowance.sh, #4841), so the
# list was not read and nothing was posted, which turns the run red too. Its own list answering under
# the floor still lets the report post: that one write is what Dan needs.
set -uo pipefail

LOGS="${1:-}"
# shellcheck source=../payload/hooks/lib/gh-allowance.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/gh-allowance.sh" || {
  echo "report-mods-on-newest-claude-code: payload/hooks/lib/gh-allowance.sh could not be loaded, so nothing was read or posted." >&2
  exit 1
}
# shellcheck source=lib/nightly-issue.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/nightly-issue.sh" || {
  echo "report-mods-on-newest-claude-code: tools/lib/nightly-issue.sh could not be loaded, so nothing was read or posted." >&2
  exit 1
}
MARKER="<!-- mods-on-newest-claude-code -->"
say(){ echo "report-mods-on-newest-claude-code: $*" >&2; }

if [ -z "$LOGS" ] || [ -z "${RESULT:-}" ] || [ -z "${GH_REPO:-}" ]; then
  say "usage: RESULT=<result> GH_REPO=<owner/name> RUN_URL=<url> report-mods-on-newest-claude-code.sh <logs folder>"
  exit 2
fi
if [ "$RESULT" = success ]; then
  say "the mods passed on the newest Claude Code ($(cat "$LOGS/version" 2>/dev/null || echo 'version not recorded')), so nothing was posted."
  exit 0
fi

version="$(tr -d '[:space:]' < "$LOGS/version" 2>/dev/null)"
[ -n "$version" ] || version="unknown, because the install did not finish"
today="$(date -u +%Y-%m-%d)"

# The mods named failing by check-mods, inside test-mods.sh's real tree case, the load test's
# mods never seen loading, and the guard whose proofs failed. Sorted and said once each. The line
# the tests job writes when the pinned install did not finish is no proof of the guard failing:
# none ran, and the headline names the install instead.
NOT_INSTALLED='its install did not finish, so they did not run on it'
pinned_proof_fails="$(grep -s '^FAIL: ' "$LOGS/proofs-pinned.log" | grep -vF "$NOT_INSTALLED")"
mods="$( { sed -nE 's/^(FAIL: .* out=)?check-mods: ([A-Za-z0-9._-]+) (refused by claude plugin validate|failed claude plugin test|draws side panes).*/\2/p' "$LOGS/test-mods.log" 2>/dev/null
  sed -nE 's/.*never seen loading:(.*)\).*/\1/p' "$LOGS/load-engine.log" 2>/dev/null | tr ' ' '\n'
  if grep -qs '^FAIL: ' "$LOGS/proofs.log" || [ -n "$pinned_proof_fails" ]; then echo bigger-is-better; fi; } | grep . | LC_ALL=C sort -u | paste -sd, - | sed 's/,/, /g')"
[ -n "$mods" ] || mods="none named by a check; the lines below say what failed"

# What failed, in the suites' own words: each FAIL line's first line, each mod check-mods refused or
# failed with its reason, and each UNMEASURED part, cut to a length a reader can scan. Capped, saying
# so, because a flood would hide the first cause.
lines="$( { for f in test-mods load-engine proofs proofs-pinned; do
    [ -f "$LOGS/$f.log" ] || { echo "$f.log: not written, so that suite did not run"; continue; }
    grep -E '^(FAIL: |SUITE-PART-UNMEASURED |SUITE-RESULT |check-mods: [^ ]+ (refused by|failed claude plugin test|draws side panes)|check-mods: FAILED)' "$LOGS/$f.log" | sed "s|^|$f: |"
  done; } | cut -c1-500)"
n="$(printf '%s\n' "$lines" | grep -c .)"
if [ "$n" -gt 40 ]; then
  lines="$(printf '%s\n' "$lines" | awk 'NR <= 40')
...and $((n - 40)) more lines, in the run's own log"
fi

pinned="$(tr -d '[:space:]' < "$LOGS/pinned-version" 2>/dev/null)"
details="- Claude Code: $version
- Claude Code pinned for pull requests, which the guard's proofs also ran on: ${pinned:-not recorded, so that install did not finish}
- Mods failing: $mods
- Run: ${RUN_URL:-not given}

\`\`\`
$lines
\`\`\`"

body_file="$(mktemp "${TMPDIR:-/tmp}/mods-newest-report.XXXXXX")" || { say "could not make a scratch file."; exit 1; }
comment_file="$(mktemp "${TMPDIR:-/tmp}/mods-newest-comment.XXXXXX")" || { rm -f "$body_file"; say "could not make a scratch file."; exit 1; }
trap 'rm -f "$body_file" "$comment_file"' EXIT

# Worded from which logs failed (#5079). Pull requests use the pinned version, so a proof failing on
# it, or its install not finishing, reaches them; a failure on the newest alone does not. The title
# changes with it, and the one marker keeps a later night commenting on the same open issue.
if grep -qsF "$NOT_INSTALLED" "$LOGS/proofs-pinned.log"; then
  title="The daily mods run could not install the pinned Claude Code"
  headline="The daily run of the mods' own tests failed on $today: the pinned Claude Code, the version written in \`.github/claude-code-version\` that pull requests use, did not finish installing, so the guard's proofs did not run on it. Pull requests install that same version, so their checks may fail to install it too. The lines below say whether anything else failed."
elif grep -qs '^FAIL: ' "$LOGS/proofs-pinned.log"; then
  title="The guard's proofs fail on the pinned Claude Code, ${pinned:-not recorded}, which pull requests use"
  headline="The daily run of the mods' own tests failed on $today, and the bigger is better guard's proofs failed on the pinned version, ${pinned:-not recorded}, as well. That is the version written in \`.github/claude-code-version\`, which pull requests use, so pull requests that touch the guard are affected. The lines below say which of the two runs failed."
else
  title="Mods fail their tests on the newest Claude Code, $version"
  headline="The daily run of the mods' own tests on the newest Claude Code failed on $today. Pull requests are not affected: their checks test the mods on the version written in \`.github/claude-code-version\`, and raising that file to this version is the pull request that would turn red the same way."
fi

printf 'Still failing on %s.\n\n%s\n\n%s\n' "$today" "$headline" "$details" > "$comment_file"
cat > "$body_file" <<EOF
$MARKER
$headline

$details

While this issue is open, each later failing day adds a comment here instead of a new issue. A passing day posts nothing.

## Open questions

- Is this a change in Claude Code that the mods must follow, or a fault in Claude Code to report?
- Which mod changes make the tests pass on this version without breaking them on the one in \`.github/claude-code-version\`?
EOF
nightly_issue_post "$MARKER" mods "$comment_file" "$title" "$body_file" \
  --label priority-p1 --label bug --label mods --milestone Ungrouped
case $? in
  0) say "$title; said on $NIGHTLY_ISSUE_AT." ;;
  75) gha_stop_exit "report-mods-on-newest-claude-code, posting nothing," ;;
  *) say "$NIGHTLY_ISSUE_SAID"; exit 1 ;;
esac
