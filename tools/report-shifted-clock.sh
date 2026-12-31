#!/usr/bin/env bash
# report-shifted-clock.sh: tell Dan when the nightly run of every suite at a shifted clock
# (.github/workflows/shifted-clock.yml) failed, or did not run, and say nothing on a clean night.
#
#   report-shifted-clock.sh failed <reports folder>
#       Run by .github/workflows/shifted-clock-report.yml once each run of that workflow on main
#       ends. The folder holds the summary each part wrote (part-<n>.md, from tools/shifted-clock.sh's
#       SHIFTED_CLOCK_REPORT); any can be missing, when a part died before its suites, and such a part
#       is named from the run's own list of jobs. Reads CONCLUSION (the run's), RUN_ID, RUN_URL and
#       GH_REPO. A run that succeeded: nothing is asked or posted.
#   report-shifted-clock.sh absent
#       Run by the daily mods-on-newest-claude-code.yml, whose schedule does not depend on this one,
#       so a stopped schedule is noticed. The night judged is the latest instant shifted-clock.yml's
#       own schedule names that is at least START_GRACE_MINUTES old; when neither a scheduled run of
#       it nor a change to it on the default branch is that new, it posts that the night did not
#       run. With the two schedules as they are, one missed night is said at the watch's next run. A
#       workflow file not on the default branch has nothing to watch. Reads GH_REPO, and
#       SHIFTED_CLOCK_REPORT_NOW in place of the clock and SHIFTED_CLOCK_WORKFLOW_FILE in place of
#       the workflow file whose schedule it reads.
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
# How long a night is given to start after the instant its schedule names before it counts as
# missed: GitHub starts a scheduled run late, by minutes and sometimes more. A night due less than
# this long ago is not judged yet, and the one before it is.
START_GRACE_MINUTES=60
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

# outcome <conclusion>: how a run ended, in a word, GitHub's spelling of canceled not kept.
outcome(){
  case "$1" in
    failure) echo "failed" ;;
    cancelled) echo "canceled" ;;
    timed_out) echo "timed out" ;;
    *) echo "$1" ;;
  esac
}

# how_ended <conclusion>: how a run or a job ended, as the end of a sentence about it.
how_ended(){
  case "$1" in
    success) echo "passed" ;;
    failure|timed_out) outcome "$1" ;;
    cancelled) echo "was canceled" ;;
    *) echo "ended $(outcome "$1")" ;;
  esac
}

# summarized <file>: true when the part's summary says something under its heading. A part stopped
# mid run has written the heading alone, which is no summary.
summarized(){
  local said
  [ -f "$1" ] || return 1
  said="$(grep -v -e '^### ' -e '^[[:space:]]*$' "$1")"
  [ -n "$said" ]
}

# part_lines <reports folder>: what the issue says of each part. A part whose job ran and left no
# summary is named from the run's own jobs (read from GitHub, never from the parts' summaries, which
# are what it is missing); the parts whose suites all passed share one line; every other part's
# summary follows in full. Sets PART_LINES and PART_DETAIL.
part_lines(){
  local reports="$1" jobs sorted files part how f passed="" missing="" detail="" rest named=" "
  if jobs="$(gha_gh api "repos/$GH_REPO/actions/runs/$RUN_ID/jobs?per_page=100" --paginate \
      --jq '.jobs[] | select(.name | startswith("suites part ")) | "\(.name | capture("^suites part (?<n>[0-9]+)").n) \(.conclusion // .status)"')"; then
    sorted="$(printf '%s\n' "$jobs" | sort -n -u)"
    # Read whole before the loop, so no child is left running beside it; an empty list is one
    # empty line here, which the loop skips.
    while read -r part how; do
      [ -n "$part" ] || continue
      summarized "$reports/part-$part.md" && continue
      named="$named$part "
      if [ "$how" = success ]; then
        missing="$missing
part-$part's summary could not be read, though its job passed: keeping or fetching it failed, so its suites are not named here. The run's log has them."
      else
        missing="$missing
part-$part left no summary: its job $(how_ended "$how") before its suites were judged, so they were not all run. The run's log says where it stopped."
      fi
    done <<EOF
$sorted
EOF
    if [ -z "$jobs" ]; then
      missing="
No part ran, so no suite did: the deal or the run stopped first. The run's log says where."
    fi
  else
    gha_stopped && gha_stop_exit "report-shifted-clock, posting nothing,"
    missing="
Which parts ran could not be read from GitHub, so a part that left no summary is not named here."
  fi
  files="$(find "$reports" -maxdepth 1 -name 'part-*.md' -type f 2>/dev/null | awk -F'part-' '{ print $NF "\t" $0 }' | sort -n | cut -f2-)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if ! summarized "$f"; then
      part="$(basename "$f" .md)"; part="${part#part-}"
      [[ "$named" == *" $part "* ]] || missing="$missing
part-$part left only its heading: it stopped before its suites were judged, so they were not all run. The run's log says where."
      continue
    fi
    rest="$(grep -v -e '^### Suites with the clock ' -e '^$' "$f")"
    if [ "$(printf '%s\n' "$rest" | grep -c .)" -eq 1 ] && [[ "$rest" == "Every suite this part ran passed with the clock "* ]]; then
      passed="$passed, $(basename "$f" .md)"
    else
      detail="${detail:+$detail

}$(basename "$f" .md):
$(cat "$f")"
    fi
  done <<EOF
$files
EOF
  PART_LINES="${missing#$'\n'}"
  [ -z "$passed" ] || PART_LINES="${PART_LINES:+$PART_LINES
}Every suite passed in ${passed#, }."
  PART_DETAIL="$detail"
}

# capped <text>: the text, cut to MAX_LINES lines with the number of lines left out said; every line
# is counted, a blank one too, by the same count that cuts.
capped(){
  local n
  n="$(printf '%s\n' "$1" | awk 'END { print NR }')"
  if [ "$n" -le "$MAX_LINES" ]; then
    printf '%s\n' "$1"
  else
    printf '%s\n' "$1" | awk -v m="$MAX_LINES" 'NR <= m'
    printf '...and %s more lines, on the run'"'"'s own page\n' "$((n - MAX_LINES))"
  fi
}

failed(){
  local reports="${1:-}" today details clock word how title
  if [ -z "$reports" ] || [ -z "${CONCLUSION:-}" ] || [ -z "${GH_REPO:-}" ] || [ -z "${RUN_ID:-}" ]; then
    say "usage: CONCLUSION=<the run's conclusion> GH_REPO=<owner/name> RUN_ID=<the run's id> RUN_URL=<url> report-shifted-clock.sh failed <reports folder>"
    exit 2
  fi
  if [ "$CONCLUSION" = success ]; then
    say "the night succeeded, so nothing was posted."
    exit 0
  fi
  today="$(TZ=America/New_York date +%Y-%m-%d)"
  word="$(outcome "$CONCLUSION")"
  how="$(how_ended "$CONCLUSION")"
  part_lines "$reports"
  # The shift each part names on its summary's first line; every part of a night runs the same one.
  clock="$(cat "$reports"/part-*.md 2>/dev/null | sed -n 's/^### Suites with the clock \(.*\) (FAKETIME=.*$/\1/p' | sed -n 1p)"
  details="- Clock: ${clock:-not known, because no part said}
- The run ended: $word
- Run: ${RUN_URL:-not given}

$PART_LINES${PART_DETAIL:+

$(capped "$PART_DETAIL")}"
  scratch
  printf 'The night of %s %s too.\n\n%s\n' "$today" "$how" "$details" > "$COMMENT"
  cat > "$BODY" <<EOF2
$MARKER
The nightly run of every suite at a shifted clock $how on $today. A suite named as tied to the date passes today and will fail once the real date moves, with no commit to blame (#4985); one that fails at the real clock too is broken on any clock, and one stopped at its time limit timed out rather than failed.

$details

## Open questions

- Which suites named as tied to the date read the real clock where they should pin it, and which fail at the real clock too and are broken on any date?
- Did a part that left no summary stop in a suite, or in the night's own setup (the build of libfaketime, an install, the job's time limit)?

While this issue is open, each later night that fails, and each day the night did not run, adds a comment here instead of a new issue. A clean night posts nothing.
EOF2
  case "$CONCLUSION" in
    cancelled) title="The night of suites at a shifted clock was canceled, $today" ;;
    *) title="Suites fail with the clock moved, $today" ;;
  esac
  post "$title" "$COMMENT" "$BODY"
}

# due_night <now> <workflow file>: the epoch second of the latest night the file's schedule names that
# is at least START_GRACE_MINUTES before now, or says why it cannot tell and returns 1. Only a
# schedule of one run a day at a fixed UTC minute is read.
due_night(){
  local now="$1" file="$2" crons day due
  crons="$(sed -n "s/^ *- cron: *['\"]\(.*\)['\"] *\$/\1/p" "$file" 2>/dev/null)"
  if [ "$(printf '%s' "$crons" | grep -c .)" -ne 1 ] || [[ ! "$crons" =~ ^([0-9]{1,2})\ ([0-9]{1,2})\ \*\ \*\ \*$ ]]; then
    say "the schedule of $file is '${crons:-none}', which is not once a day at a fixed time, so which night is due cannot be judged and nothing was posted."
    return 1
  fi
  day=$((now - now % 86400))
  due=$((day + 10#${BASH_REMATCH[2]} * 3600 + 10#${BASH_REMATCH[1]} * 60))
  [ "$due" -le $((now - START_GRACE_MINUTES * 60)) ] || due=$((due - 86400))
  echo "$due"
}

absent(){
  local now="${SHIFTED_CLOCK_REPORT_NOW:-}" run changed since what due
  local file="${SHIFTED_CLOCK_WORKFLOW_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/$WORKFLOW}"
  [ -n "${GH_REPO:-}" ] || { say "usage: GH_REPO=<owner/name> report-shifted-clock.sh absent"; exit 2; }
  [ -n "$now" ] || now="$(date +%s)"
  [[ "$now" =~ ^[0-9]+$ ]] || { say "SHIFTED_CLOCK_REPORT_NOW is '$now', not an epoch second"; exit 2; }
  due="$(due_night "$now" "$file")" || exit 1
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
  if [ "$since" -ge "$due" ]; then
    say "the night due at $(et "$due") ran or was not yet due ($what), so nothing was posted."
    exit 0
  fi
  scratch
  printf 'Still no night at %s: the one due at %s did not run, and %s.\n' "$(et "$now")" "$(et "$due")" "$what" > "$COMMENT"
  cat > "$BODY" <<EOF
$MARKER
The nightly run of every suite at a shifted clock did not run at its scheduled time, $(et "$due"): $what. Until it runs again, a test tied to the real date is not caught before the date moves (#4985).

## Open questions

- Is the workflow disabled in the Actions tab, or did GitHub stop its schedule after 60 days with no activity in the repository? Either shows on the workflow's page there.
- Once it runs again, should a run by hand cover the nights missed?

While this issue is open, each later day the night did not run, and each night that fails, adds a comment here instead of a new issue.
EOF
  post "The nightly run at a shifted clock has not run since $(et "$since")" "$COMMENT" "$BODY"
}

case "${1:-}" in
  failed) shift; failed "$@" ;;
  absent) absent ;;
  *) say "usage: report-shifted-clock.sh failed <reports folder> | absent"; exit 2 ;;
esac
