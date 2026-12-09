#!/usr/bin/env bash
#
# merge-ahead.sh: the merge line's own script (claude-config#4769 and the phases after it). It is run
# as a child process, never sourced, and each subcommand exits 0 when it answered, with its verdict
# in one line that starts with a word saying what the line is. Any other exit is a fault, said in one
# line starting "unread" (GitHub could not be read, or its answer was not the shape expected) or
# "usage" (exit 2), never a verdict.
#
#   price-jobs                  prices the jobs answers on standard input (GitHub's
#                               actions/runs/<id>/jobs answers, one or more in a row, or bare arrays of
#                               jobs): priced minutes=<m> jobs=<n> unpriced=<u> unsure=<s>
#   price <owner/name> <pr> [--keep <folder>]
#                               prices one pull request: every run of a workflow on its branch whose
#                               head is one of its commits, every attempt, and main's push runs on its
#                               merge commit. priced pr=<n> merged=<true|false> minutes=<all>
#                               pr_minutes=<its own> main_minutes=<main's> runs=<k> main_runs=<j>
#                               jobs=<n> unpriced=<u> unsure=<s>. With --keep, what it read is left in
#                               the folder: runs.json (each run, with part pr or main) and
#                               jobs-<run id>.json, so a report reads GitHub once.
#
# THE PRICE is GitHub's billing rule for hosted runners: each job is billed by the minute, rounded
# up on its own with at least one minute for a job that ran, times its runner's multiplier (Linux
# 1, Windows 2, macOS 10). A self hosted runner is free. A skipped job, or one that never started,
# costs nothing. A job still running has no price
# yet and is counted as unpriced. A runner whose labels are not one of GitHub's standard images
# (a larger runner is named by its owner) is priced at its system's multiplier, Linux when the name
# says none, and counted as unsure, since a larger runner's per minute rate is not a multiplier.
# The phase 0 baseline prices through this one rule, and the spending brake (#4772), not yet
# built, is to use it too once it lands (L107).
#
# WHICH RUNS ARE A PULL REQUEST'S. A branch name can be used again by a later pull request (the sync
# branches are), so a run on the branch counts only when its head is one of this pull request's
# commits, read from GitHub. Commits force pushed away are no longer listed, so their runs are not
# counted: the price is a floor. Runs are read from seven days before the pull request was opened,
# when its first commits may have been pushed, to its merge (or now).
set -uo pipefail

PRICE_JQ='
def secs(a; b): (b | fromdateiso8601) - (a | fromdateiso8601);
def rate:
  (.labels // []) as $l
  | if any($l[]; . == "self-hosted") then {r: 0, sure: true}
    elif any($l[]; test("^macos-(latest|[0-9.]+)$")) then {r: 10, sure: true}
    elif any($l[]; startswith("macos")) then {r: 10, sure: false}
    elif any($l[]; test("^windows-(latest|[0-9.]+)$")) then {r: 2, sure: true}
    elif any($l[]; startswith("windows")) then {r: 2, sure: false}
    elif any($l[]; test("^ubuntu-(latest|[0-9.]+)(-arm)?$")) then {r: 1, sure: true}
    else {r: 1, sure: false} end;
[inputs | if type == "object" and (.jobs | type) == "array" then .jobs[]
          elif type == "array" then .[]
          else error("not a jobs answer") end]
| map(if .status != "completed" then {m: 0, unpriced: 1, unsure: 0}
      elif (.started_at | type) != "string" or (.completed_at | type) != "string" or .conclusion == "skipped" then {m: 0, unpriced: 0, unsure: 0}
      else rate as $r | secs(.started_at; .completed_at) as $s
        | {m: ((if $s <= 0 then 1 else (($s + 59) / 60 | floor) end) * $r.r), unpriced: 0, unsure: (if $r.sure then 0 else 1 end)} end)
| "priced minutes=\(map(.m) | add // 0) jobs=\(length) unpriced=\(map(.unpriced) | add // 0) unsure=\(map(.unsure) | add // 0)"'

usage(){ printf 'usage: %s\n' "$1"; exit 2; }
unread(){ printf 'unread %s\n' "$(printf '%s' "$1" | tr '\n' ' ' | cut -c1-300)"; exit 1; }

price_jobs(){
  local out
  out="$(jq -nr "$PRICE_JQ" 2>&1)" || unread "the jobs answer could not be priced: $out"
  printf '%s\n' "$out"
}

field(){ printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }

price(){
  local repo="${1:-}" pr="${2:-}" keep="" pull ref created merged sha commits lo hi bref runs main id part
  local pr_jobs="" main_jobs="" jobs n_pr=0 n_main=0 a b
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage "merge-ahead.sh price <owner/name> <pr> [--keep <folder>]"
  case "$pr" in ''|*[!0-9]*) usage "merge-ahead.sh price <owner/name> <pr> [--keep <folder>]" ;; esac
  if [ "${3:-}" = --keep ]; then
    keep="${4:-}"; [ -n "$keep" ] || usage "merge-ahead.sh price <owner/name> <pr> --keep <folder>"
    mkdir -p "$keep" || unread "the folder $keep could not be made"
  fi
  pull="$(gh api "repos/$repo/pulls/$pr" 2>&1 </dev/null)" || unread "pull request $repo#$pr: $pull"
  { IFS= read -r ref; IFS= read -r created; IFS= read -r merged; IFS= read -r sha; } <<EOF
$(printf '%s' "$pull" | jq -r '(.head.ref // ""), (.created_at // ""), (.merged_at // ""), (if .merged_at then (.merge_commit_sha // "") else "" end)' 2>/dev/null)
EOF
  [ -n "$ref" ] && [ -n "$created" ] || unread "pull request $repo#$pr: GitHub's answer named no branch or no opening time"
  commits="$(gh api --paginate "repos/$repo/pulls/$pr/commits?per_page=100" --jq '.[].sha' 2>&1 </dev/null)" || unread "the commits of $repo#$pr: $commits"
  lo="$(jq -rn --arg c "$created" '$c | fromdateiso8601 - 604800 | todate')"
  if [ -n "$merged" ]; then hi="$merged"; else hi="$(jq -rn 'now | floor | todate')"; fi
  bref="$(jq -rn --arg b "$ref" '$b | @uri')"
  runs="$(gh api --paginate "repos/$repo/actions/runs?branch=$bref&created=$lo..$hi&per_page=100" --jq '.workflow_runs[]' 2>&1 </dev/null)" \
    || unread "the runs on $ref in $repo: $runs"
  runs="$(printf '%s\n' "$runs" | jq -c --arg c "$commits" '($c | split("\n")) as $shas | select(.head_sha as $h | $shas | index($h)) | . + {part: "pr"}' 2>&1)" \
    || unread "the runs on $ref in $repo were not GitHub's shape: $runs"
  main=""
  if [ -n "$sha" ]; then
    main="$(gh api --paginate "repos/$repo/actions/runs?head_sha=$sha&event=push&per_page=100" --jq '.workflow_runs[]' 2>&1 </dev/null)" \
      || unread "main's runs on $sha in $repo: $main"
    main="$(printf '%s\n' "$main" | jq -c '. + {part: "main"}' 2>&1)" || unread "main's runs on $sha were not GitHub's shape: $main"
  fi
  while IFS=$'\t' read -r id part; do
    [ -n "$id" ] || continue
    jobs="$(gh api --paginate "repos/$repo/actions/runs/$id/jobs?filter=all&per_page=100" 2>&1 </dev/null)" || unread "the jobs of run $id in $repo: $jobs"
    jobs="$(printf '%s\n' "$jobs" | jq -cs '{jobs: [.[].jobs[]?]}' 2>&1)" || unread "the jobs of run $id were not GitHub's shape: $jobs"
    [ -z "$keep" ] || printf '%s\n' "$jobs" > "$keep/jobs-$id.json" || unread "could not keep the jobs of run $id in $keep"
    if [ "$part" = main ]; then main_jobs="$main_jobs$jobs"$'\n'; n_main=$((n_main + 1))
    else pr_jobs="$pr_jobs$jobs"$'\n'; n_pr=$((n_pr + 1)); fi
  done <<EOF
$(printf '%s\n%s\n' "$runs" "$main" | jq -r 'select(.id) | [(.id | tostring), .part] | @tsv' 2>/dev/null)
EOF
  if [ -n "$keep" ]; then
    printf '%s\n%s\n' "$runs" "$main" | jq -cs '[.[] | select(.id)]' > "$keep/runs.json" || unread "could not keep the runs in $keep"
  fi
  a="$(printf '%s' "$pr_jobs" | price_jobs)" || { printf '%s\n' "$a"; exit 1; }
  b="$(printf '%s' "$main_jobs" | price_jobs)" || { printf '%s\n' "$b"; exit 1; }
  printf 'priced pr=%s merged=%s minutes=%s pr_minutes=%s main_minutes=%s runs=%s main_runs=%s jobs=%s unpriced=%s unsure=%s\n' \
    "$pr" "$([ -n "$merged" ] && echo true || echo false)" \
    "$(( $(field "$a" minutes) + $(field "$b" minutes) ))" "$(field "$a" minutes)" "$(field "$b" minutes)" \
    "$n_pr" "$n_main" "$(( $(field "$a" jobs) + $(field "$b" jobs) ))" \
    "$(( $(field "$a" unpriced) + $(field "$b" unpriced) ))" "$(( $(field "$a" unsure) + $(field "$b" unsure) ))"
}

case "${1:-}" in
  price-jobs) price_jobs ;;
  price) shift; price "$@" ;;
  *) usage "merge-ahead.sh price-jobs | price <owner/name> <pr> [--keep <folder>]" ;;
esac
