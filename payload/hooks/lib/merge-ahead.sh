#!/usr/bin/env bash
#
# merge-ahead.sh: the merge line's own script (claude-config#4769), run as a child process of
# merge-when-ready.sh and of the tools that measure the line, never sourced.
#
#   bash ~/.claude/hooks/lib/merge-ahead.sh price --repo <owner/repo> --since <iso> --until <iso> [--source jobs|billing]
#   bash ~/.claude/hooks/lib/merge-ahead.sh price-runs --repo <owner/repo> --runs <id>[,<id>...]
#   bash ~/.claude/hooks/lib/merge-ahead.sh eligible < <the two pull requests' facts, as JSON>
#   bash ~/.claude/hooks/lib/merge-ahead.sh enabled --repo <owner/repo>
#   bash ~/.claude/hooks/lib/merge-ahead.sh record-merge --repo <owner/repo> --pr <n> --head <sha> --now <epoch> [--sha <merge commit>] [--merged-at <iso>]
#   bash ~/.claude/hooks/lib/merge-ahead.sh sweep --repo <owner/repo>
#
# THE CONTRACT EVERY SUBCOMMAND KEEPS. It exits 0 whenever it answered, and its answer is exactly one
# line on stdout starting with the subcommand's name and a colon. A "no" or an "unreadable" is an
# answer, exit 0, so a caller never reads a normal refusal as a crash. A non zero exit means the
# script itself failed (a crash, a missing tool, arguments it cannot read), and the caller treats
# that, a timeout or a line it cannot parse as a fault and behaves as it would without the line.
# Anything said for a person goes to stderr.
#
# PRICE: billed minutes per merged pull request over a window, from the one pricing rule below,
# which every caller (the Phase 0 baseline, the later spending brake) uses rather than a query of its
# own (L107). Two sources, one rule:
#
#   --source jobs (the default) lists every workflow run CREATED in the window, from every workflow,
#   every event and every attempt (the jobs of each run are read with filter=all), and prices each
#   job as its runtime, completed_at minus started_at, rounded UP to whole minutes, as GitHub bills
#   it. A job on a self hosted runner is priced at 0 and its rounded minutes are reported apart. A job
#   is self hosted when its labels include self-hosted, or when it names a runner group other than
#   GitHub Actions and a runner whose name does not start with "GitHub Actions" (the names GitHub's
#   hosted runners carry); a larger GitHub hosted runner in a group of its own is therefore read as
#   self hosted, which the separate figure shows. It costs one call per page of runs and one per
#   page of each run's jobs, so a busy window costs thousands: above MERGE_AHEAD_PRICE_MAX_RUNS runs
#   (default 500) it refuses at its first call, before reading any job, and that limit is never above
#   1000, the most runs GitHub lists for a created filter.
#
#   --source billing reads the owner's billing usage report (organizations/<owner>/settings/billing/
#   usage, or users/<owner>/... for a personal account), one call per calendar month the window
#   touches, and sums the Actions minutes GitHub billed to the repository. GitHub has already rounded
#   each job up and priced self hosted jobs at nothing, so self hosted minutes, runs and jobs are
#   unmeasured there. It dates usage by its own UTC day, not by when a run was created, so the window
#   must be whole UTC days (since and until at 00:00:00Z), and a run crossing midnight counts on the
#   day GitHub put it. It needs a token that may read billing (admin:org for an organization).
#
#   Merged pull requests are counted by one search: merged into the default branch in the window.
#   The jobs source reads the window as GitHub's created filter does, both ends included; the
#   billing source reads the days from since up to, not including, until.
#
#   Answer:  price: <billed minutes per merged pull request, two decimals> billed=<n> selfhosted_minutes=<n|unmeasured>
#            runs=<n|unmeasured> jobs=<n|unmeasured> merged=<n> calls=<n> source=<jobs|billing> window=<since>..<until>
#   or:      price: unreadable <reason> [<detail>] calls=<n>
#   Reasons: too-many-runs <n> (above the limit), no-merged-pull-requests (never a division by
#   zero), unfinished-jobs <n> (a job in the window has not finished, so its minutes are not known
#   yet), runs-incomplete, jobs-incomplete, window-not-whole-days, api-error <what was read>. An
#   unreadable answer is never a zero.
#
# PRICE-RUNS: the same rule for runs the caller names, for a caller that knows which runs are its
# own (the spending brake prices only the line's runs, a few an hour). One call per page of each
# run's jobs.
#   Answer:  price-runs: billed=<n> selfhosted_minutes=<n> runs=<n> jobs=<n> calls=<n>
#   or:      price-runs: unreadable <reason> [<detail>] calls=<n>
#
# ELIGIBLE: whether the second pull request in line may be tested ahead on top of the first, from
# facts the caller has already read (it calls nothing itself), so the Phase 0 replay over past merges
# and the line itself judge by this one function (L107). Every clause must hold:
#   fork / bot           both heads are in this repository and neither author is a bot
#   base / draft         both target the default branch and neither is a draft
#   stacked              the second is not stacked on another pull request
#   reuse-input          neither touches a file the reuse decision executes or reads (the caller
#                        passes those as patterns, a * matching across folders)
#   design-issue         neither closes a "Match the settled design" issue
#   approval             an update does not leave the second needing a fresh approval: the
#                        repository requires none, or the helper's own pull request bypass applies
#   queue                no jobs are queued in the owner's recently pushed repositories, unless the
#                        caller says the clause could not be applied and why (a personal account
#                        whose queue the token cannot read), which the answer then names
# A fact the input lacks is a "no", naming it (missing:<fact>), and so is one of the wrong type, a
# null included (invalid:<fact>): never a pass. Flags are true or false, names are non empty
# strings, file lists and patterns are lists of strings, and the queued count is a number.
#   Input (stdin):  {"repo": "o/r", "default_branch": "main", "approval_required": false,
#                    "reuse_inputs": [".github/workflows/*", ...],
#                    "queue": {"applied": true, "queued": 0} or {"applied": false, "why": "<word>"},
#                    "prs": [<first>, <second>]}, each pull request
#                   {"number": 1, "head_repo": "o/r", "author_is_bot": false, "base": "main",
#                    "draft": false, "stacked": false, "files": ["a.sh"], "closes_design_issue": false,
#                    "bypass_applies": true}
#   Answer:  eligible: yes [queue-not-applied=<why>]
#   or:      eligible: no <first failing clause>:<1|2|both> all=<every failing clause, comma separated>
#
# ENABLED: whether the line is switched on for a repository (claude-config#4770). The switch is the
# file .claude/merge-ahead.json on the repository's default branch, read raw through the contents API
# in one call that names no ref, and only a JSON object whose enabled is true is on. Everything else
# is off, and off is an answer, never a fault: a repository with no such file, one that says false, a
# read GitHub did not answer and a file that is not a switch. The answer also says how the read went,
# which merge-when-ready.sh records, so a switch that was on and then stops being readable is noticed.
# The file OFF in the line's folder turns the line off on this Mac for every repository, and then
# GitHub is asked nothing.
#   Answer:  enabled: on switched-on read=clean calls=1
#   or:      enabled: off <switched-off|no-switch|unreadable|malformed|off-file> read=<clean|absent|failed|none> calls=<n>
#
# RECORD-MERGE: adds one JSON line to this Mac's merged ledger, <the line's folder>/<owner>/<repo>/
# merged.jsonl, for a merge the helper made: the pull request, the head that merged, the merge commit
# and when GitHub says it merged, and the caller's time. A merge commit that is not 40 hex characters
# (GitHub had not said it yet) is recorded as null, so no reader can match a commit against it. The
# same pull request, head and merge commit recorded again leaves one line. It calls nothing. A ledger
# it cannot write is a non zero exit.
#   The ledger keeps 90 days (claude-config#4839), judged by each line's recorded field, the caller's
#   time when the line was written, never by merged_at, which a line can lack. As a new merge is
#   written, every line recorded more than 90 days before it is dropped; a merge already there writes
#   nothing and drops nothing, and a line that cannot be read has no age and is kept as it was. The
#   ledger is read, changed and put back whole, by a rename, under a lock (lib/pid-lock.sh, the file
#   merged.jsonl.lock beside it), so of several helpers recording at once each one's line is kept. A
#   lock not taken inside MERGE_AHEAD_LEDGER_LOCK_SECONDS (10, a setting, not measured) is a non zero
#   exit, never a line written without it. A record killed part way (the caller stops it at a bound)
#   leaves merged.jsonl.<pid> and merged.jsonl.lock.<pid> beside the ledger; the next record,
#   holding the lock, removes those whose pid is no longer running.
#   Answer:  record-merge: recorded sha=<merge commit|none>
#   or:      record-merge: already sha=<merge commit|none>
#
# SWEEP: the branches under merge-line/ the repository holds on GitHub, its first hundred, in one
# call. The line will keep the code it tests ahead on branches of that name, which never merge
# (merge-when-ready.sh and block-red-merge.sh refuse them), so one left behind is said. It deletes
# nothing: nothing makes such a branch yet, so none found is the line's own to delete.
#   Answer:  sweep: clean calls=1
#   or:      sweep: leftover <n> <up to five names, comma separated, an odd character shown as ?> calls=1
#   or:      sweep: unreadable api-error calls=1
#
# The line's folder is MWR_LINE_DIR, by default ~/.claude/state/merge-line, never synced.
#
# gh is reached through PATH, so a suite's fake gh answers every call. Nothing here reads a clock: a
# subcommand that records a time takes it from its caller.
set -uo pipefail

MAX_RUNS_CEILING=1000
num_or(){ case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
MAX_RUNS="$(num_or "${MERGE_AHEAD_PRICE_MAX_RUNS:-}" 500)"
[ "$MAX_RUNS" -le "$MAX_RUNS_CEILING" ] || MAX_RUNS="$MAX_RUNS_CEILING"

die(){ printf 'merge-ahead: %s\n' "$1" >&2; exit 2; }
# An option given last has no value after it, and `shift 2` on one argument shifts nothing, so the
# loop reading the options would never end: it is refused instead. need_value <option> <$#>
need_value(){ [ "$2" -ge 2 ] || die "$1 needs a value after it."; }
for t in jq gh; do command -v "$t" >/dev/null 2>&1 || die "$t is not on PATH."; done

LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$LIB_DIR" != "${BASH_SOURCE[0]}" ] || LIB_DIR=.
# shellcheck source=gh-allowance.sh
. "$LIB_DIR/gh-allowance.sh" 2>/dev/null || die "gh-allowance.sh is missing beside this script, so it could not keep the GitHub allowance floor."

calls=0
# Sets ans to the answer and returns gh's exit. Never in a command substitution, which would lose the
# count and the stop. Every call through it keeps the allowance floor (gh-allowance.sh, #4841), which
# is every read but the two a merge makes, the switch and the sweep: once an answer
# leaves the hour's allowance under it, the next call is not made and the subcommand answers
# unreadable allowance-floor, saying why on stderr.
api(){
  local rc
  calls=$((calls + 1)); ans="$(gha_gh api "$@" 2>/dev/null)"; rc=$?
  if [ "$rc" -eq "$GHA_STOP_EXIT" ]; then
    calls=$((calls - 1)); gha_stopped
    printf '%s merge-ahead %s stopped, because %s.\n' "$GHA_MARK" "$sub" "$GHA_SAID" >&2
    say_unreadable "$sub" allowance-floor
  fi
  return "$rc"
}

# THE PRICING RULE, the one place a job's minutes are worked out. Reads a JSON array of jobs from the
# jobs API and prints "<billed> <selfhosted> <jobs> <unfinished>".
price_jobs(){
  jq -r '
    def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    def selfhosted: ((.labels // []) | map(ascii_downcase) | index("self-hosted")) != null
      or (((.runner_group_name // "GitHub Actions") != "GitHub Actions")
          and ((.runner_name // "") | length > 0) and (((.runner_name // "") | startswith("GitHub Actions")) | not));
    def mins: if (.started_at and .completed_at) then (((.completed_at | t) - (.started_at | t)) as $s
      | if $s <= 0 then 0 else (($s + 59) / 60 | floor) end) else 0 end;
    [.[] | {u: (.status != "completed"), s: selfhosted, m: mins}] as $j
    | "\([$j[] | select(.s | not) | .m] | add // 0) \([$j[] | select(.s) | .m] | add // 0) \($j | length) \([$j[] | select(.u)] | length)"'
}

# Every job of one run, every attempt, all pages, as one JSON array in $1's file; 1 when unreadable,
# 3 when GitHub's count and the jobs read disagree.
run_jobs(){   # run_jobs <repo> <run id> <out file>
  local page=1 total got=0 ans n
  : > "$3.parts"
  while :; do
    api "repos/$1/actions/runs/$2/jobs?filter=all&per_page=100&page=$page" || return 1
    total="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
    n="$(printf '%s' "$ans" | jq -r '(.jobs // empty) | length' 2>/dev/null)"
    case "$total$n" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s' "$ans" | jq -c '.jobs[]' >> "$3.parts"
    got=$((got + n))
    { [ "$got" -ge "$total" ] || [ "$n" -eq 0 ]; } && break
    page=$((page + 1))
  done
  jq -s . "$3.parts" > "$3"; rm -f "$3.parts"
  [ "$got" -eq "$total" ] || return 3
  return 0
}

tmp=""; held_lock=""
cleanup(){ [ -z "$held_lock" ] || rm -f "$held_lock" "${held_lock%.lock}.$$"; [ -z "$tmp" ] || rm -rf "$tmp"; }
trap cleanup EXIT
mktmp(){ tmp="$(mktemp -d)" || die "could not make a temporary folder."; }

# Prices the runs listed one id a line in $tmp/runs; sets billed selfhosted jobs, or answers.
price_listed_runs(){   # price_listed_runs <repo> <answer prefix>
  local id rc b s j u all="$tmp/all-jobs"
  : > "$all"
  while read -r id; do
    [ -n "$id" ] || continue
    run_jobs "$1" "$id" "$tmp/jobs-$id"; rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 3 ] && say_unreadable "$2" "jobs-incomplete run $id"; say_unreadable "$2" "api-error jobs of run $id"; }
    jq -c '.[]' "$tmp/jobs-$id" >> "$all"
  done < "$tmp/runs"
  read -r b s j u <<< "$(jq -s . "$all" | price_jobs)"
  case "$b$s$j$u" in ''|*[!0-9]*) say_unreadable "$2" "api-error jobs could not be priced" ;; esac
  [ "$u" -eq 0 ] || say_unreadable "$2" "unfinished-jobs $u"
  billed="$b"; selfhosted="$s"; jobs="$j"
}

say_unreadable(){ printf '%s: unreadable %s calls=%s\n' "$1" "$2" "$calls"; exit 0; }

default_branch(){   # sets def, or answers
  local ans
  api "repos/$1" || say_unreadable price "api-error repository"
  def="$(printf '%s' "$ans" | jq -r '.default_branch // empty' 2>/dev/null)"
  [ -n "$def" ] || say_unreadable price "api-error repository"
}

merged_count(){   # merged_count <repo> <since> <until>: sets merged, or answers
  local ans
  api -X GET search/issues -f q="repo:$1 is:pr is:merged base:$def merged:$2..$3" -f per_page=1 \
    || say_unreadable price "api-error merged pull requests"
  merged="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
  case "$merged" in ''|*[!0-9]*) say_unreadable price "api-error merged pull requests" ;; esac
  [ "$merged" -gt 0 ] || say_unreadable price "no-merged-pull-requests"
}

per_pr(){ awk -v b="$1" -v m="$2" 'BEGIN { printf "%.2f", b / m }'; }

iso_ok(){ [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; }

cmd_price(){
  local repo="" since="" until="" source=jobs ans total n got=0 page=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --since) need_value "$1" $#; since="$2"; shift 2 ;;
      --until) need_value "$1" $#; until="$2"; shift 2 ;;
      --source) need_value "$1" $#; source="$2"; shift 2 ;;
      *) die "price: $1 is not an argument it takes." ;;
    esac
  done
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "price: --repo must be owner/name."
  iso_ok "$since" && iso_ok "$until" || die "price: --since and --until must be UTC times like 2026-12-01T00:00:00Z."
  [[ "$since" < "$until" ]] || die "price: --since must be before --until."
  case "$source" in jobs|billing) ;; *) die "price: --source is jobs or billing." ;; esac
  mktmp

  if [ "$source" = billing ]; then
    case "$since$until" in *T00:00:00Z*T00:00:00Z) ;; *) say_unreadable price "window-not-whole-days" ;; esac
    default_branch "$repo"
    merged_count "$repo" "$since" "$until"
    local owner="${repo%%/*}" name="${repo#*/}" y m end_y end_m kind=organizations
    y="${since:0:4}"; m="${since:5:2}"; m="${m#0}"
    # The last day counted is the one before until, so a window ending at the start of a month
    # reads no call for that month.
    end_y="$(jq -rn --arg u "$until" '($u | fromdateiso8601) - 86400 | strftime("%Y")')"
    end_m="$(jq -rn --arg u "$until" '($u | fromdateiso8601) - 86400 | strftime("%m")')"; end_m="${end_m#0}"
    local first=1
    : > "$tmp/usage"
    while [ $(( y * 12 + m )) -le $(( end_y * 12 + end_m )) ]; do
      if ! api "$kind/$owner/settings/billing/usage?year=$y&month=$m"; then
        # A personal account's report is under users/: tried once, for the first month only.
        if [ -n "$first" ] && api "users/$owner/settings/billing/usage?year=$y&month=$m"; then
          kind=users
        else
          say_unreadable price "api-error billing usage $y-$m"
        fi
      fi
      printf '%s' "$ans" | jq -c 'if (.usageItems | type) == "array" then .usageItems[] else error("no usage items") end' >> "$tmp/usage" 2>/dev/null \
        || say_unreadable price "api-error billing usage $y-$m"
      first=""
      m=$((m + 1)); [ "$m" -le 12 ] || { m=1; y=$((y + 1)); }
    done
    billed="$(jq -s -r --arg name "$name" --arg full "$repo" --arg s "${since:0:10}" --arg u "${until:0:10}" '
      [.[] | select((.product | ascii_downcase) == "actions" and (.unitType | ascii_downcase) == "minutes"
        and (.repositoryName == $name or .repositoryName == $full)
        and (.date[0:10] >= $s) and (.date[0:10] < $u)) | .quantity] | add // 0 | ceil' "$tmp/usage" 2>/dev/null)"
    case "$billed" in ''|*[!0-9]*) say_unreadable price "api-error billing usage could not be summed" ;; esac
    printf 'price: %s billed=%s selfhosted_minutes=unmeasured runs=unmeasured jobs=unmeasured merged=%s calls=%s source=billing window=%s..%s\n' \
      "$(per_pr "$billed" "$merged")" "$billed" "$merged" "$calls" "$since" "$until"
    return 0
  fi

  # The runs first: their count, from the first page, decides whether the window is affordable at all.
  : > "$tmp/runs"
  while :; do
    api "repos/$repo/actions/runs?created=$since..$until&per_page=100&page=$page" \
      || say_unreadable price "api-error workflow runs"
    total="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
    n="$(printf '%s' "$ans" | jq -r '(.workflow_runs // empty) | length' 2>/dev/null)"
    case "$total$n" in ''|*[!0-9]*) say_unreadable price "api-error workflow runs" ;; esac
    [ "$total" -le "$MAX_RUNS" ] || say_unreadable price "too-many-runs $total limit=$MAX_RUNS"
    printf '%s' "$ans" | jq -r '.workflow_runs[].id' >> "$tmp/runs"
    got=$((got + n))
    { [ "$got" -ge "$total" ] || [ "$n" -eq 0 ]; } && break
    page=$((page + 1))
  done
  [ "$(sort -u "$tmp/runs" | grep -c .)" -eq "$total" ] || say_unreadable price "runs-incomplete $(sort -u "$tmp/runs" | grep -c .) of $total"
  default_branch "$repo"
  merged_count "$repo" "$since" "$until"
  price_listed_runs "$repo" price
  printf 'price: %s billed=%s selfhosted_minutes=%s runs=%s jobs=%s merged=%s calls=%s source=jobs window=%s..%s\n' \
    "$(per_pr "$billed" "$merged")" "$billed" "$selfhosted" "$total" "$jobs" "$merged" "$calls" "$since" "$until"
}

cmd_price_runs(){
  local repo="" runs=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --runs) need_value "$1" $#; runs="$2"; shift 2 ;;
      *) die "price-runs: $1 is not an argument it takes." ;;
    esac
  done
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "price-runs: --repo must be owner/name."
  [[ "$runs" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "price-runs: --runs must be run ids, comma separated."
  mktmp
  printf '%s\n' "$runs" | tr ',' '\n' | sort -u > "$tmp/runs"
  price_listed_runs "$repo" price-runs
  printf 'price-runs: billed=%s selfhosted_minutes=%s runs=%s jobs=%s calls=%s\n' \
    "$billed" "$selfhosted" "$(grep -c . "$tmp/runs")" "$jobs" "$calls"
}

# THE ELIGIBILITY PREDICATE. Pure: reads the facts on stdin and calls nothing.
cmd_eligible(){
  local facts verdict f pat i hit pats files
  facts="$(cat)"
  printf '%s' "$facts" | jq -e 'type == "object"' >/dev/null 2>&1 || { printf 'eligible: no missing:facts all=missing:facts\n'; return 0; }
  # Which pull request touches a reuse input is matched here as a shell pattern, the one place a
  # pattern is read, and handed to the rest of the rule as a fact. Each list is read into a variable
  # first, so no child is left unwaited, and the empty line a here document of an empty list gives is
  # skipped.
  hit=""
  pats="$(printf '%s' "$facts" | jq -r '(.reuse_inputs // [])[]' 2>/dev/null)"
  for i in 0 1; do
    files="$(printf '%s' "$facts" | jq -r --argjson i "$i" '(.prs[$i].files // [])[]' 2>/dev/null)"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      while IFS= read -r pat; do
        [ -n "$pat" ] || continue
        # shellcheck disable=SC2053
        if [[ "$f" == $pat ]]; then hit="$hit$((i + 1)) "; break 2; fi
      done <<PATS
$pats
PATS
    done <<FILES
$files
FILES
  done
  verdict="$(printf '%s' "$facts" | jq -r --arg hit "$hit" '
    def fits($v; $kind): if $kind == "bool" then ($v | type) == "boolean"
      elif $kind == "str" then ($v | type) == "string" and ($v | length) > 0
      elif $kind == "strs" then ($v | type) == "array" and all($v[]; type == "string")
      elif $kind == "num" then ($v | type) == "number" and $v >= 0
      elif $kind == "obj" then ($v | type) == "object"
      else false end;
    def need($o; $k; $kind): if ($o | type) != "object" or ($o | has($k) | not) then "missing:\($k)"
      elif fits($o[$k]; $kind) then empty else "invalid:\($k)" end;
    def who($c): if $c == [true, true] then "both" elif $c[0] then "1" elif $c[1] then "2" else empty end;
    def clause($name; $c): (who($c)) as $w | "\($name):\($w)";
    . as $f
    | ($f.prs // []) as $p
    | [ (if ($p | length) != 2 then "missing:prs" else empty end),
        need($f; "repo"; "str"), need($f; "default_branch"; "str"), need($f; "approval_required"; "bool"),
        need($f; "reuse_inputs"; "strs"), need($f; "queue"; "obj"),
        ($p[] | need(.; "head_repo"; "str"), need(.; "author_is_bot"; "bool"), need(.; "base"; "str"),
                need(.; "draft"; "bool"), need(.; "files"; "strs"), need(.; "closes_design_issue"; "bool")),
        (if ($p | length) == 2 then need($p[1]; "stacked"; "bool"), need($p[1]; "bypass_applies"; "bool") else empty end),
        (if ($f.queue | type) == "object" then
           (if ($f.queue | has("applied") | not) then "missing:queue.applied"
            elif $f.queue.applied == true then need($f.queue; "queued"; "num")
            elif $f.queue.applied == false then need($f.queue; "why"; "str")
            else "invalid:queue.applied" end)
         else empty end)
      ] | unique as $missing
    | if ($missing | length) > 0 then "no \($missing[0]) all=\($missing | join(","))"
      else
        [ clause("fork"; [$p[] | .head_repo != $f.repo]),
          clause("bot"; [$p[] | .author_is_bot == true]),
          clause("base"; [$p[] | .base != $f.default_branch]),
          clause("draft"; [$p[] | .draft == true]),
          clause("stacked"; [false, $p[1].stacked == true]),
          clause("reuse-input"; [($hit | contains("1 ")), ($hit | contains("2 "))]),
          clause("design-issue"; [$p[] | .closes_design_issue == true]),
          clause("approval"; [false, ($f.approval_required == true and $p[1].bypass_applies != true)]),
          clause("queue"; (($f.queue.applied == true and ($f.queue.queued // 0) > 0)) as $q | [$q, $q])
        ] as $fails
        | if ($fails | length) > 0 then "no \($fails[0]) all=\($fails | join(","))"
          elif $f.queue.applied == false then "yes queue-not-applied=\($f.queue.why | tostring | gsub("[^A-Za-z0-9_.-]"; "-"))"
          else "yes" end
      end' 2>/dev/null)"
  [ -n "$verdict" ] || verdict="no missing:facts all=missing:facts"
  printf 'eligible: %s\n' "$verdict"
}

LINE_DIR="${MWR_LINE_DIR:-$HOME/.claude/state/merge-line}"
# Its own folder by parameter expansion, never dirname (claude-config#1104, test-lib-self-locate.sh).
LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$LIB_DIR" != "${BASH_SOURCE[0]}" ] || LIB_DIR=.
# How long the merged ledger keeps a line, 90 days, and how long a record waits for the ledger's
# lock, which another helper holds only for the moment it takes to put the ledger back. Settings,
# not measurements.
LEDGER_KEEP_SECONDS=$(( 90 * 86400 ))
LEDGER_LOCK_SECONDS="$(num_or "${MERGE_AHEAD_LEDGER_LOCK_SECONDS:-}" 10)"
# The repository's name becomes two folder names under the line's folder, so neither part may be a
# dot name.
line_repo(){   # line_repo <subcommand> <repo>: sets line_dir, or exits
  [[ "$2" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "$1: --repo must be owner/name."
  case "/$2/" in */./*|*/../*) die "$1: --repo must be owner/name." ;; esac
  line_dir="$LINE_DIR/${2%%/*}/${2#*/}"
}

cmd_enabled(){
  local repo="" ans rc verdict
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      *) die "enabled: $1 is not an argument it takes." ;;
    esac
  done
  line_repo enabled "$repo"
  if [ -e "$LINE_DIR/OFF" ]; then printf 'enabled: off off-file read=none calls=0\n'; return 0; fi
  mktmp
  calls=1
  # A merge reads the switch, and the allowance floor keeps room for merges, so this read is not
  # held by it: held, it would answer off and the merge would go on without its line.
  ans="$(gh api "repos/$repo/contents/.claude/merge-ahead.json" -H "Accept: application/vnd.github.raw" 2>"$tmp/err")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    # gh names GitHub's status at the end of its error line, and a path that is not there is a 404.
    if grep -q '(HTTP 404)' "$tmp/err" 2>/dev/null; then printf 'enabled: off no-switch read=absent calls=1\n'
    else printf 'enabled: off unreadable read=failed calls=1\n'; fi
    return 0
  fi
  verdict="$(printf '%s' "$ans" | jq -r 'if type == "object" and (.enabled | type) == "boolean" then (.enabled | tostring) else "malformed" end' 2>/dev/null)"
  case "$verdict" in
    true) printf 'enabled: on switched-on read=clean calls=1\n' ;;
    false) printf 'enabled: off switched-off read=clean calls=1\n' ;;
    *) printf 'enabled: off malformed read=failed calls=1\n' ;;
  esac
}

cmd_record_merge(){
  local repo="" pr="" head="" sha="" at="" now="" file line new rc old
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
      --head) need_value "$1" $#; head="$2"; shift 2 ;;
      --sha) need_value "$1" $#; sha="$2"; shift 2 ;;
      --merged-at) need_value "$1" $#; at="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      *) die "record-merge: $1 is not an argument it takes." ;;
    esac
  done
  line_repo record-merge "$repo"
  case "$pr" in ''|*[!0-9]*) die "record-merge: --pr must be a pull request number." ;; esac
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || die "record-merge: --head must be a commit, 40 hex characters."
  case "$now" in ''|*[!0-9]*) die "record-merge: --now must be the time in epoch seconds: it reads no clock." ;; esac
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || sha=""
  iso_ok "$at" || at=""
  file="$line_dir/merged.jsonl"
  mkdir -p "$line_dir" 2>/dev/null || die "record-merge: could not make $line_dir."
  # The ledger is read, changed and put back whole below, so two helpers doing that at once would
  # each put back a copy without the other's line: one at a time, under the lock.
  # shellcheck source=pid-lock.sh
  . "$LIB_DIR/pid-lock.sh" 2>/dev/null
  declare -F take_pid_lock >/dev/null || die "record-merge: $LIB_DIR/pid-lock.sh is missing, so the ledger's lock cannot be taken."
  rc=0; take_pid_lock "$file.lock" "$LEDGER_LOCK_SECONDS" 2>/dev/null || rc=$?
  [ "$rc" -eq 0 ] || die "record-merge: could not take the ledger's lock, $file.lock, $(if [ "$rc" -eq 1 ]; then printf 'inside %ss' "$LEDGER_LOCK_SECONDS"; else printf 'because nothing can be written beside it'; fi), so nothing was recorded. $(pid_lock_unread_sentence)"
  held_lock="$file.lock"
  # A record stopped at its bound is killed outright and cleans up nothing, so its copy of the
  # ledger and the file its lock was linked from stay, each named by its pid. They are removed once
  # that pid has gone, and only then: a file whose process may still be there is that process's.
  for old in "$file".[0-9]* "$file".lock.[0-9]*; do
    [ -f "$old" ] || continue
    case "${old##*.}" in ''|*[!0-9]*) continue ;; esac
    rc=0; pid_running "${old##*.}" || rc=$?
    [ "$rc" -ne 1 ] || rm -f "$old" 2>/dev/null
  done
  # Read a line at a time, so one line that is not JSON hides no line after it.
  if [ -f "$file" ] && jq -R -e -n --arg pr "$pr" --arg head "$head" --arg sha "$sha" \
      'any(inputs | fromjson? | select(type == "object"); .pr == ($pr | tonumber) and .head == $head and (.sha // "") == $sha)' "$file" >/dev/null 2>&1; then
    rm -f "$held_lock"; held_lock=""
    printf 'record-merge: already sha=%s\n' "${sha:-none}"; return 0
  fi
  line="$(jq -nc --arg repo "$repo" --arg pr "$pr" --arg head "$head" --arg sha "$sha" --arg at "$at" --arg now "$now" '
    def or_null: if . == "" then null else . end;
    {v: 1, repo: $repo, pr: ($pr | tonumber), head: $head, sha: ($sha | or_null), merged_at: ($at | or_null),
     recorded: ($now | tonumber)}' 2>/dev/null)"
  [ -n "$line" ] || die "record-merge: could not build the ledger line."
  # Every line but those recorded before the cut, each as it was written, then the new one. Only a
  # line whose recorded time reads as a number is ever dropped.
  new="$file.$$"
  if [ -f "$file" ]; then
    jq -R -r --argjson cut "$(( now - LEDGER_KEEP_SECONDS ))" '
      . as $raw | (try fromjson catch null) as $l
      | select((($l | type) == "object" and ($l.recorded | type) == "number" and $l.recorded < $cut) | not)
      | $raw' "$file" > "$new" 2>/dev/null || die "record-merge: could not read $file into its next copy, $new, so the ledger is as it was."
  else
    { : > "$new"; } 2>/dev/null || die "record-merge: could not write $new, the ledger's first copy."
  fi
  { printf '%s\n' "$line" >> "$new"; } 2>/dev/null || die "record-merge: could not write $new, the ledger's next copy, so $file is as it was."
  mv -f "$new" "$file" 2>/dev/null || die "record-merge: could not put $new in place of $file, which is as it was."
  rm -f "$held_lock"; held_lock=""
  printf 'record-merge: recorded sha=%s\n' "${sha:-none}"
}

cmd_sweep(){
  local repo="" ans n names
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      *) die "sweep: $1 is not an argument it takes." ;;
    esac
  done
  line_repo sweep "$repo"
  # A merge runs the sweep, one read, so it is not held by the allowance floor either.
  calls=$((calls + 1))
  ans="$(gh api "repos/$repo/git/matching-refs/heads/merge-line/?per_page=100" 2>/dev/null)" || say_unreadable sweep api-error
  read -r n names <<< "$(printf '%s' "$ans" | jq -r '
    if type == "array" and all(.[]; type == "object" and (.ref | type) == "string") then
      [.[] | .ref | select(startswith("refs/heads/merge-line/")) | ltrimstr("refs/heads/")]
      | "\(length) \(.[0:5] | map(gsub("[^A-Za-z0-9._/-]"; "?")) | join(","))"
    else error("not a list of branches") end' 2>/dev/null)"
  case "$n" in ''|*[!0-9]*) say_unreadable sweep api-error ;; esac
  if [ "$n" -eq 0 ]; then printf 'sweep: clean calls=%s\n' "$calls"
  else printf 'sweep: leftover %s %s calls=%s\n' "$n" "$names" "$calls"; fi
}

sub="${1:-}"; [ $# -gt 0 ] && shift
case "$sub" in
  price) cmd_price "$@" ;;
  price-runs) cmd_price_runs "$@" ;;
  eligible) cmd_eligible ;;
  enabled) cmd_enabled "$@" ;;
  record-merge) cmd_record_merge "$@" ;;
  sweep) cmd_sweep "$@" ;;
  *) die "usage: merge-ahead.sh price|price-runs|eligible|enabled|record-merge|sweep ... (see the file's header)" ;;
esac
exit 0
