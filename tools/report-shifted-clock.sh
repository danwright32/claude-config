#!/usr/bin/env bash
# report-shifted-clock.sh: tell Dan when the nightly run of every suite at a shifted clock
# (.github/workflows/shifted-clock.yml) failed, or did not run, and say nothing on a clean night.
#
#   report-shifted-clock.sh failed <reports folder>
#       Run by .github/workflows/shifted-clock-report.yml once each run of that workflow on main
#       ends. The folder holds the summary each part wrote (part-<n>.md, from tools/shifted-clock.sh's
#       SHIFTED_CLOCK_REPORT); any can be missing, when a part died before its suites. Reads
#       CONCLUSION (the run's), RUN_URL and GH_REPO. A run that succeeded: nothing is asked or posted.
#   report-shifted-clock.sh absent
#       Run by the daily mods-on-newest-claude-code.yml, whose schedule does not depend on this one,
#       so a stopped schedule is noticed. When neither a scheduled run of shifted-clock.yml nor a
#       change to it on the default branch is newer than ABSENT_HOURS, it posts that the night did
#       not run. A workflow file not on the default branch has nothing to watch. Reads GH_REPO, and
#       SHIFTED_CLOCK_REPORT_NOW in place of the clock.
#
# Either one posts into ONE open issue (tools/lib/nightly-issue.sh): opened the first time, commented
# on after that while it stays open. Whether it can be closed is Dan's call.
# Exit 0 when nothing needed saying or it was posted; 1 when reading or posting failed, which turns
# the run red; 2 bad arguments; 75 when the run was already held at the GitHub allowance floor kept
# for merges (payload/hooks/lib/gh-allowance.sh), so nothing was read or posted.
set -uo pipefail

say(){ echo "report-shifted-clock: $*" >&2; }
# shellcheck source=../payload/hooks/lib/gh-allowance.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/gh-allowance.sh" || {
  say "payload/hooks/lib/gh-allowance.sh could not be loaded, so nothing was read or posted."
  exit 1
}
# shellcheck source=lib/nightly-issue.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/nightly-issue.sh" || {
  say "tools/lib/nightly-issue.sh could not be loaded, so nothing was read or posted."
  exit 1
}

MARKER="<!-- shifted-clock-night -->"
LABEL=ci
WORKFLOW=".github/workflows/shifted-clock.yml"
# The night runs once a day; a day and six hours without a run is a night missed, allowing for
# GitHub starting a scheduled run late.
ABSENT_HOURS=30
# The most lines of the parts' summaries an issue carries; the run's own page has the rest.
MAX_LINES=80

et(){   # et <epoch second> -> that moment in US Eastern time, as Dan reads times
  TZ=America/New_York date -d "@$1" '+%Y-%m-%d %-I:%M %p ET' 2>/dev/null \
    || TZ=America/New_York date -r "$1" '+%Y-%m-%d %-I:%M %p ET'
}

# post <title> <comment file> <new issue file>: into the one issue, saying where, or failing loud.
post(){
  nightly_issue_post "$MARKER" "$LABEL" "$2" "$1" "$3" --label priority-p1 --label bug --label "$LABEL" --milestone Ungrouped
  case $? in
    0) say "said on $NIGHTLY_ISSUE_AT." ;;
    75) gha_stop_exit "report-shifted-clock, posting nothing," ;;
    *) say "$NIGHTLY_ISSUE_SAID"; exit 1 ;;
  esac
}

scratch(){
  COMMENT="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-comment.XXXXXX")" || { say "could not make a scratch file."; exit 1; }
  BODY="$(mktemp "${TMPDIR:-/tmp}/shifted-clock-body.XXXXXX")" || { rm -f "$COMMENT"; say "could not make a scratch file."; exit 1; }
  trap 'rm -f "$COMMENT" "$BODY"' EXIT
}

failed(){
  local reports="${1:-}" today lines n details f clock
  if [ -z "$reports" ] || [ -z "${CONCLUSION:-}" ] || [ -z "${GH_REPO:-}" ]; then
    say "usage: CONCLUSION=<the run's conclusion> GH_REPO=<owner/name> RUN_URL=<url> report-shifted-clock.sh failed <reports folder>"
    exit 2
  fi
  if [ "$CONCLUSION" = success ]; then
    say "the night succeeded, so nothing was posted."
    exit 0
  fi
  today="$(TZ=America/New_York date +%Y-%m-%d)"
  lines=""
  for f in "$reports"/part-*.md; do
    [ -f "$f" ] || continue
    lines="$lines$(printf '\n%s:\n' "$(basename "$f" .md)")
$(cat "$f")"
  done
  if [ -z "$lines" ]; then
    lines="No part left a summary, so the night stopped before any suite ran: the deal or a part's setup failed, or the run was canceled. The run's log says where."
  fi
  n="$(printf '%s\n' "$lines" | grep -c .)"
  if [ "$n" -gt "$MAX_LINES" ]; then
    lines="$(printf '%s\n' "$lines" | awk -v m="$MAX_LINES" 'NR <= m')
...and $((n - MAX_LINES)) more lines, on the run's own page"
  fi
  # The shift each part names on its summary's first line; every part of a night runs the same one.
  clock="$(cat "$reports"/part-*.md 2>/dev/null | sed -n 's/^### Suites with the clock \(.*\) (FAKETIME=.*$/\1/p' | sed -n 1p)"
  details="- Clock: ${clock:-not known, because no part said}
- The run ended: $CONCLUSION
- Run: ${RUN_URL:-not given}

$lines"
  scratch
  printf 'The night of %s failed too.\n\n%s\n' "$today" "$details" > "$COMMENT"
  cat > "$BODY" <<EOF
$MARKER
The nightly run of every suite at a shifted clock failed on $today. A suite named as tied to the date passes today and will fail once the real date moves, with no commit to blame (#4985); one that fails at the real clock too is broken on any clock, and one stopped at its time limit timed out rather than failed.

$details

While this issue is open, each later night that fails, and each day the night did not run, adds a comment here instead of a new issue. A clean night posts nothing.
EOF
  post "Suites fail with the clock moved, $today" "$COMMENT" "$BODY"
}

absent(){
  local now="${SHIFTED_CLOCK_REPORT_NOW:-}" run changed since what
  [ -n "${GH_REPO:-}" ] || { say "usage: GH_REPO=<owner/name> report-shifted-clock.sh absent"; exit 2; }
  [ -n "$now" ] || now="$(date +%s)"
  [[ "$now" =~ ^[0-9]+$ ]] || { say "SHIFTED_CLOCK_REPORT_NOW is '$now', not an epoch second"; exit 2; }
  changed="$(gha_gh api "repos/$GH_REPO/commits?path=$WORKFLOW&per_page=1" \
    --jq '(.[0].commit.committer.date // "") | if . == "" then "" else fromdateiso8601 end')" || {
    gha_stopped && gha_stop_exit "report-shifted-clock, posting nothing,"
    say "gh could not read when $WORKFLOW last changed, so whether its night ran is unknown and nothing was posted."
    exit 1
  }
  if [ -z "$changed" ]; then
    say "$WORKFLOW is not on the default branch, so there is no night to watch."
    exit 0
  fi
  run="$(gha_gh api "repos/$GH_REPO/actions/workflows/${WORKFLOW##*/}/runs?event=schedule&per_page=1" \
    --jq '(.workflow_runs[0].created_at // "") | if . == "" then "" else fromdateiso8601 end')" || {
    gha_stopped && gha_stop_exit "report-shifted-clock, posting nothing,"
    say "gh could not list the scheduled runs of $WORKFLOW, so whether its night ran is unknown and nothing was posted."
    exit 1
  }
  since="$changed"; what="it last changed on the default branch, at $(et "$changed"), and has not run on its schedule since"
  if [ -n "$run" ] && [ "$run" -ge "$changed" ]; then
    since="$run"; what="its last scheduled run started at $(et "$run")"
  fi
  if [ $((now - since)) -le $((ABSENT_HOURS * 3600)) ]; then
    say "the night ran within $ABSENT_HOURS hours ($what), so nothing was posted."
    exit 0
  fi
  scratch
  printf 'Still no night at %s: %s.\n' "$(et "$now")" "$what" > "$COMMENT"
  cat > "$BODY" <<EOF
$MARKER
The nightly run of every suite at a shifted clock has not run for more than $ABSENT_HOURS hours: $what. Until it runs again, a test tied to the real date is not caught before the date moves (#4985). GitHub stops a scheduled workflow when the repository has been quiet for 60 days, or when the workflow is disabled in the Actions tab; either shows there.

While this issue is open, each later day the night did not run, and each night that fails, adds a comment here instead of a new issue.
EOF
  post "The nightly run at a shifted clock has not run since $(et "$since")" "$COMMENT" "$BODY"
}

case "${1:-}" in
  failed) shift; failed "$@" ;;
  absent) absent ;;
  *) say "usage: report-shifted-clock.sh failed <reports folder> | absent"; exit 2 ;;
esac
