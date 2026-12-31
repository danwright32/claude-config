#!/usr/bin/env bash
# ensure-priority-labels.sh: make sure a repo has the five priority labels, so an
# issue can always be filed with one.
#
# Every issue carries a priority (see NAMING.md for the scale and for who picks the
# level). A repo that has never been labelled would make that rule impossible to
# follow, and `gh issue create --label priority-p2` fails outright when the label
# does not exist, so this runs first.
#
# Each label carries its meaning in its description, which puts the scale on GitHub
# itself rather than only in this config: Dan reads the backlog in the browser.
#
# Usage:
#   ensure-priority-labels.sh <owner/name>
#
# Env:
#   DRY_RUN=1   report what is missing, write nothing
#
# Output (first token is the verdict, so callers can branch on it):
#   PRIORITY-LABEL-EXISTS  <name>            already there and current
#   PRIORITY-LABEL-CREATED <name>            created
#   PRIORITY-LABEL-REFRESHED <name>          its description was empty or in former words, and is now current
#   PRIORITY-LABEL-OWN-WORDS <name>          somebody wrote its description, so it was left as it is
#   LABEL-NOT-REFRESHED    <name>: <why>     the description could not be changed; filing still works
#   WOULD-CREATE-LABEL     <name>            dry run
#   WOULD-REFRESH-LABEL    <name>            dry run
#   SEVERITY-LABELS-FOUND  <names>           rival scales that priority replaces
#   PRIORITY-LABELS-READY  <repo>            all five present (only ever printed then)
#
# Exit codes:
#   0  all five levels are present
#   2  usage error
#   6  the label list or priority-levels.tsv could not be read (fails loud, never creates blind)
#   7  a label could not be created

set -uo pipefail

# The label list reader and the create live in one place, shared with create-milestone.sh.
# shellcheck source=labels-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/labels-lib.sh" || {
  echo "Cannot ensure the priority labels: labels-lib.sh is missing beside this script." >&2
  exit 6
}

repo="${1:-}"
if [[ -z "$repo" || "$repo" != */* || "$repo" == --* ]]; then
  echo "Usage: ensure-priority-labels.sh <owner/name>" >&2
  exit 2
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "Cannot ensure the priority labels: gh is not on PATH." >&2
  exit 6
fi

if ! levels="$(pl_rows)"; then
  echo "Cannot ensure the priority labels: priority-levels.tsv is missing beside this script, or does not hold the five levels." >&2
  exit 6
fi

# --- read the existing labels ---------------------------------------------
# Reading this list is what decides which labels are missing. If the read fails,
# creating anyway would fire five doomed calls and then report success, so this
# fails loud instead.
gh_err="$(mktemp)"
trap 'rm -f "$gh_err"' EXIT
if ! described="$(lb_read_described "$repo" "$gh_err")"; then
  echo "Could not read the label list for $repo: $(tr '\n' ' ' <"$gh_err")" >&2
  exit 6
fi
existing="$(printf '%s' "$described" | cut -f1)"

# --- create whatever is missing, and refresh a description nobody wrote ----
refresh_description() {
  local name="$1" desc="$2" former="$3" has
  has="$(printf '%s\n' "$described" | awk -F'\t' -v n="$name" '$1 == n { print $2; exit }')"
  if [[ "$has" == "$desc" ]]; then
    echo "PRIORITY-LABEL-EXISTS $name"
  elif [[ -n "$has" && "|$former|" != *"|$has|"* ]]; then
    echo "PRIORITY-LABEL-OWN-WORDS $name"
  elif [[ -n "${DRY_RUN:-}" ]]; then
    echo "WOULD-REFRESH-LABEL $name"
  elif gh label edit "$name" --repo "$repo" --description "$desc" >/dev/null 2>"$gh_err"; then
    echo "PRIORITY-LABEL-REFRESHED $name"
  else
    echo "LABEL-NOT-REFRESHED $name: $(tr '\n' ' ' <"$gh_err")"
  fi
}

failed=0
while IFS=$'\t' read -r -u 3 name color desc _ former; do
  if lb_has "$existing" "$name"; then
    refresh_description "$name" "$desc" "$former"
    continue
  fi

  if [[ -n "${DRY_RUN:-}" ]]; then
    echo "WOULD-CREATE-LABEL $name"
    continue
  fi

  # A label that already exists by the time of the create (status 3) is the idempotent outcome,
  # not a failure, so it must not fail the run.
  lb_create "$repo" "$name" "$color" "$desc" "$gh_err"
  case $? in
    0) echo "PRIORITY-LABEL-CREATED $name"; continue ;;
    3) echo "PRIORITY-LABEL-EXISTS $name"; continue ;;
  esac

  echo "LABEL-FAILED $name: $(tr '\n' ' ' <"$gh_err")" >&2
  failed=$((failed + 1))
done 3<<<"$levels"

# --- report the rival scales, never delete them ---------------------------
# Priority is the only urgency scale now, but deleting a label strips it from every
# issue carrying it. That is Dan's decision, so this only ever names them.
rivals="$(printf '%s\n' "$existing" | grep -E '^(sev-|severity:)' | tr '\n' ' ' | sed 's/ *$//')"
if [[ -n "$rivals" ]]; then
  echo "SEVERITY-LABELS-FOUND $rivals"
  echo "These are the old urgency scales that priority replaces. Nothing was deleted: removing a label strips it from every issue that carries it, so ask Dan before cleaning them up. Stop applying them to new issues."
fi

if [[ "$failed" -gt 0 ]]; then
  echo "$failed of 5 priority labels could not be created in $repo. Re-running is safe: the ones that exist are left alone." >&2
  exit 7
fi

if [[ -n "${DRY_RUN:-}" ]]; then
  exit 0
fi

echo "PRIORITY-LABELS-READY $repo"
exit 0
