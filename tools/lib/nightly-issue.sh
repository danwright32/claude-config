#!/usr/bin/env bash
# nightly-issue.sh: the one open issue a scheduled workflow reports into. Sourced by each report a
# nightly workflow runs (tools/report-mods-on-newest-claude-code.sh, tools/report-shifted-clock.sh).
#
# nightly_issue_post <marker> <label> <comment file> <title> <new issue file> [gh issue create flag]...
# finds the open issue carrying <marker> in its body among those labeled <label>, read from the list
# of open issues rather than from search, whose index lags. When one is open it comments the comment
# file on it; when none is, it opens one with the title, the new issue file as its body (which must
# carry the marker) and the flags given (--label, --milestone). So while that issue is open, every
# later report adds to it instead of opening a second.
#
# Returns 0 posted, saying where in NIGHTLY_ISSUE_AT (the issue number commented on, or the new
# issue's URL); 1 when gh failed, saying why in NIGHTLY_ISSUE_SAID, and nothing was posted after
# the failure; 75 when the run was already held at the GitHub allowance floor kept for merges, so
# the list was not read and nothing was posted. Needs payload/hooks/lib/gh-allowance.sh loaded
# first, and GH_REPO and GH_TOKEN set for gh.

nightly_issue_post(){
  local marker="$1" label="$2" comment="$3" title="$4" body="$5" open url
  shift 5
  NIGHTLY_ISSUE_AT=""; NIGHTLY_ISSUE_SAID=""
  open="$(gha_gh issue list --state open --label "$label" --limit 200 --json number,body \
    --jq "[.[] | select(.body | contains(\"$marker\"))][0].number // empty")" || {
    gha_stopped && return 75
    NIGHTLY_ISSUE_SAID="gh could not list the open issues, so whether one is already open is unknown and nothing was posted."
    return 1
  }
  if [ -n "$open" ]; then
    gh issue comment "$open" --body-file "$comment" >/dev/null || {
      NIGHTLY_ISSUE_SAID="gh could not comment on issue #$open."
      return 1
    }
    NIGHTLY_ISSUE_AT="#$open"
    return 0
  fi
  url="$(gh issue create --title "$title" "$@" --body-file "$body")" || {
    NIGHTLY_ISSUE_SAID="gh could not open the issue."
    return 1
  }
  NIGHTLY_ISSUE_AT="$url"
  return 0
}
