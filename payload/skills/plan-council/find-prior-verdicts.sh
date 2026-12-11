#!/usr/bin/env bash
#
# find-prior-verdicts.sh: before a planning skill asks its first grilling question, find any
# earlier verdict on the approach being planned (claude-config#559).
#
# On 2026-09-24 a /plan-lite run grilled Dan and drafted a plan that DESIGN.md and #541 already
# recorded as planned and REJECTED the day before. Only the red team found it, after a full
# grilling round, and Dan's answers had been given on a false premise (L61). Both planning
# skills run this first and quote what it prints, with its date, before grilling.
#
# Searches, case insensitively and for each term separately:
#   - the repository's decision records: every TRACKED markdown file named DESIGN, README,
#     CLAUDE, AGENTS, DECISIONS or ADR*, or sitting under a docs, doc or adr directory. Source
#     code is not searched: a term matching a variable name is not a verdict.
#   - every issue in the GitHub repository, open AND closed, through `gh issue list --search`.
#
# Each document hit prints its file, line, the date that line was committed (from git blame)
# and the line itself. Each issue prints its number, state, date and title.
#
# Usage: find-prior-verdicts.sh [--dir <repo dir>] [--repo <owner/name>] <term> [<term> ...]
#   --dir defaults to the current directory; --repo defaults to what `gh repo view` names there.
#
# Exit: 0 the search ran (it prints NONE FOUND when nothing matched),
#       2 some part could not be searched (it prints COULD NOT SEARCH and what it could),
#       75 the issue searches stopped at the GitHub allowance floor kept for merges
#          (hooks/lib/gh-allowance.sh); what it printed is partial, and run it after the reset,
#       64 usage error.
# An unsearched source is never reported as an empty one (L98): a failed issue search says so
# and exits 2, so NONE FOUND always means everything named was really searched.

set -uo pipefail
# Every issue search keeps the allowance floor kept for merges (#4841).
# shellcheck source=../../hooks/lib/gh-allowance.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/gh-allowance.sh" || {
  echo "COULD NOT SEARCH: hooks/lib/gh-allowance.sh could not be loaded, so the allowance floor could not be kept. Nothing was searched."
  exit 2
}
stopped=0

MAX_DOC_HITS=20
MAX_ISSUES=15

dir="."
repo=""
terms=()
while [ $# -gt 0 ]; do
  case "$1" in
    # A flag given last has no value, and `shift 2` with one argument left fails WITHOUT shifting,
    # which looped this parser for ever (found by the first real PR lessons review, 2026-09-24).
    --dir|--repo)
      [ $# -ge 2 ] || { echo "find-prior-verdicts: $1 needs a value." >&2; exit 64; }
      if [ "$1" = "--dir" ]; then dir="$2"; else repo="$2"; fi
      shift 2 ;;
    -h|--help) sed -n '2,29p' "$0"; exit 0 ;;
    *) terms+=("$1"); shift ;;
  esac
done

if [ "${#terms[@]}" -eq 0 ]; then
  echo "find-prior-verdicts: no search terms given. Pass the approach's distinctive words, for example: find-prior-verdicts.sh \"path scoped\" \"rules paths\"" >&2
  exit 64
fi

could_not=0
if ! git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "COULD NOT SEARCH decision records: $dir is not inside a git repository, so there is no tracked decision record to read."
  exit 2
fi
top="$(git -C "$dir" rev-parse --show-toplevel)"

# The decision records: tracked markdown, chosen by name or by directory. Read into a variable first,
# never through process substitution, whose child bash 3.2 never waits for and whose exit can cut
# short what this prints next (L1035, claude-config#1989). A variable cannot hold the NULs of -z, so
# each name ends in the record separator \036 instead, which no file name here holds.
records=()
ls_records="$(git -C "$top" ls-files -z -- '*.md' '*.MD' | tr '\0' '\036')" || true
while IFS= read -r -d $'\036' f; do
  base="$(basename "$f")"
  upper="$(printf '%s' "$base" | tr '[:lower:]' '[:upper:]')"
  case "$upper" in
    DESIGN*.MD|README*.MD|CLAUDE.MD|AGENTS.MD|DECISIONS*.MD|ADR*.MD) records+=("$f"); continue ;;
  esac
  case "/$f" in
    */docs/*.md|*/doc/*.md|*/adr/*.md|*/docs/*.MD|*/doc/*.MD|*/adr/*.MD) records+=("$f") ;;
  esac
done <<LS_RECORDS
$ls_records
LS_RECORDS

gh_said="$(mktemp)" || { echo "COULD NOT SEARCH: no temporary file could be made for what gh says."; exit 2; }
trap 'rm -f "$gh_said"' EXIT

line_date() { # line_date <file> <line>: the date the line was committed, or "uncommitted"
  local sha
  # Read whole, then cut: a `| head -1` would close the pipe under pipefail (L183).
  sha="$(git -C "$top" blame -L "$2,$2" --porcelain -- "$1" 2>/dev/null)"
  sha="${sha%%$'\n'*}"; sha="${sha%% *}"
  case "$sha" in
    ''|0000000*) echo "uncommitted" ;;
    *) git -C "$top" show -s --format=%as "$sha" 2>/dev/null || echo "undated" ;;
  esac
}

if [ -z "$repo" ]; then
  repo="$(cd "$top" && gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)" || repo=""
fi

found=0
for term in "${terms[@]}"; do
  echo "== \"$term\""
  hits=0
  if [ "${#records[@]}" -gt 0 ]; then
    doc_hits="$(cd "$top" && grep -n -i -F -H -- "$term" "${records[@]}" 2>/dev/null)" || true
    while IFS= read -r hit; do
      [ -n "$hit" ] || continue
      hits=$((hits + 1))
      if [ "$hits" -le "$MAX_DOC_HITS" ]; then
        file="${hit%%:*}"; rest="${hit#*:}"; line="${rest%%:*}"; text="${rest#*:}"
        printf '  %s:%s (%s) %s\n' "$file" "$line" "$(line_date "$file" "$line")" "$(printf '%s' "$text" | cut -c1-240)"
      fi
    done <<DOC_HITS
$doc_hits
DOC_HITS
  fi
  [ "$hits" -gt "$MAX_DOC_HITS" ] && echo "  ... and $((hits - MAX_DOC_HITS)) more document lines"
  found=$((found + hits))

  if [ -z "$repo" ]; then
    echo "  COULD NOT SEARCH issues: no GitHub repository could be named for $top (pass --repo owner/name)."
    could_not=1
    continue
  fi
  # Standard error is kept apart from the rows: what gh or the allowance helper says beside an
  # answer that worked is no issue, and read as a row it would stand for a hit.
  if issues="$(gha_gh issue list --repo "$repo" --state all --search "$term" --limit "$MAX_ISSUES" \
      --json number,state,closedAt,updatedAt,title \
      --jq '.[] | "\(.number)\t\(.state)\t\((.closedAt // .updatedAt)[0:10])\t\(.title)"' 2>"$gh_said")"; then
    while IFS=$'\t' read -r num state date title; do
      [ -n "$num" ] || continue
      printf '  #%s %s %s %s\n' "$num" "$state" "$date" "$title"
      found=$((found + 1))
    done <<<"$issues"
  else
    gha_stopped && stopped=1
    IFS= read -r why < "$gh_said" || why="${why:-${issues%%$'\n'*}}"
    echo "  COULD NOT SEARCH issues in $repo: ${why:-gh failed and gave no reason}"
    could_not=1
  fi
done

echo
[ "$stopped" -eq 0 ] || gha_stop_exit "find-prior-verdicts"
if [ "$could_not" -eq 1 ]; then
  echo "COULD NOT SEARCH everything: the lines above say which source failed. Say so to Dan; an unsearched source is not an empty one."
  exit 2
fi
if [ "$found" -eq 0 ]; then
  echo "NONE FOUND: no earlier verdict matched in ${#records[@]} decision records (${records[*]:-none tracked}) or in the issues of $repo."
fi
exit 0
