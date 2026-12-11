#!/usr/bin/env bash
#
# merge-ahead.sh: the merge line's own script (claude-config#4769), run as a child process of
# merge-when-ready.sh and of the tools that measure the line, never sourced.
#
#   bash ~/.claude/hooks/lib/merge-ahead.sh price --repo <owner/repo> --since <iso> --until <iso> [--source jobs|billing]
#   bash ~/.claude/hooks/lib/merge-ahead.sh price-runs --repo <owner/repo> --runs <id>[,<id>...]
#   bash ~/.claude/hooks/lib/merge-ahead.sh price-check --repo <owner/repo> --since <iso> --until <iso>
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
# PRICE: billed CI minutes per merged pull request over a window, each job priced at GitHub's own rate
# for its runner (claude-config#4833) and counted in Linux minutes: its dollars over the table's Linux
# rate. Linux minutes are the unit the spending brake's level is set in (claude-config#4772), so in a
# private repository a Linux minute counts as one billed minute and a minute on a dearer runner counts
# as its rate over the Linux rate; billed= says the same total and usd= the dollars. It comes from the one
# pricing rule below, which every caller (the Phase 0 baseline, the later spending brake) uses rather
# than a query of its own (L107). Two sources, one unit:
#
#   --source jobs (the default) lists every workflow run CREATED in the window, from every workflow,
#   every event and every attempt (the jobs of each run are read with filter=all), and prices each
#   job as its runtime, completed_at minus started_at, rounded UP to whole minutes, as GitHub bills
#   it, at the rate of its runner. The rates are github-runner-rates.json beside this script, GitHub's
#   price list as read on the day it names. A standard runner is known by its label (ubuntu-latest,
#   windows-2025, macos-15 and the rest, each matched by exactly one SKU's patterns); a larger Linux or
#   Windows runner carries a name its owner chose, so when a job ran on a runner no GitHub label names,
#   the owner's hosted runner list (orgs/<owner>/actions/hosted-runners, needing a token that may read
#   runners) is read once and the runner priced by its platform, cores and GPU, found by its name in
#   the job's labels or by the job's runner group when every larger runner in that group is one SKU. A
#   list it cannot read is unreadable as api-error hosted runners. A job on a self hosted runner is
#   priced at 0 and its rounded minutes are reported apart: one whose labels include self-hosted, or
#   one in a runner group other than GitHub Actions, on a runner whose name does not start with
#   "GitHub Actions", whose group holds none of the owner's larger runners (a personal account has
#   none, so its list is never read). A job that ran on a runner it can price none of these ways, one
#   in a group of its own naming no group id included, is unknown, and the window is then unreadable,
#   never priced as 0 or as if Linux. In a public repository the standard runners are free: their
#   minutes are said apart and left out of usd, while list_usd prices every hosted minute. It costs
#   one call per page of runs and one per page of each run's jobs, so a busy window costs thousands:
#   above MERGE_AHEAD_PRICE_MAX_RUNS runs (default 500) it refuses at its first call, before reading
#   any job, and that limit is never above 1000, the most runs GitHub lists for a created filter.
#
#   --source billing reads the owner's billing usage report (organizations/<owner>/settings/billing/
#   usage, or users/<owner>/... for a personal account), one call per calendar month the window
#   touches, and sums what GitHub billed the repository for Actions minutes: its gross amount (the
#   minutes at GitHub's price before any discount) as the first field and billed, except that in a
#   public repository a line discounted in full reads 0, as the jobs source leaves its free minutes
#   out; the net amount (what was paid) as usd and net_usd; the gross as list_usd; and each SKU's minutes and prices, its
#   name made lowercase words joined by _. An item with no amount is unreadable, never a zero. GitHub
#   has already rounded each job up and priced self hosted jobs at nothing, so self hosted minutes,
#   free minutes, runs and jobs are unmeasured there. It dates usage by its own UTC day, not by when a
#   run was created, so the window must be whole UTC days (since and until at 00:00:00Z), and a run
#   crossing midnight counts on the day GitHub put it. It needs a token that may read billing
#   (admin:org for an organization).
#
#   Merged pull requests are counted by one search: merged into the default branch in the window.
#   The jobs source reads the window as GitHub's created filter does, both ends included; the
#   billing source reads the days from since up to, not including, until.
#
#   Answer:  price: <Linux equivalent billed minutes per merged pull request, two decimals> billed=<n> usd=<n> list_usd=<n> minutes=<n>
#            free_minutes=<n> selfhosted_minutes=<n> runs=<n> jobs=<n> merged=<n> skus=<sku:minutes,...|none>
#            calls=<n> source=jobs rates=<the day the rate table was read> window=<since>..<until>
#   or:      price: <Linux equivalent billed minutes per merged pull request> billed=<n> usd=<net> list_usd=<gross> net_usd=<net> minutes=<n>
#            free_minutes=unmeasured selfhosted_minutes=unmeasured runs=unmeasured jobs=unmeasured merged=<n>
#            skus=<sku:minutes,...|none> prices=<sku:price[+price],...|none> calls=<n> source=billing rates=github-bill window=<since>..<until>
#   or:      price: unreadable <reason> [<detail>] calls=<n>
#   Reasons: too-many-runs <n> (above the limit), no-merged-pull-requests (never a division by
#   zero), unfinished-jobs <n> (a job in the window has not finished, so its minutes are not known
#   yet), unknown-runner <n> <up to five labels> (jobs it has no rate for), runs-incomplete,
#   jobs-incomplete, window-not-whole-days, api-error <what was read> (with "(GitHub answered HTTP
#   <status> on each of <n> tries)" when GitHub's server errors, or a secondary rate limit, outlasted
#   the helper's retries),
#   allowance-floor, another-run <pid> (a price with the same arguments still has the checkpoint
#   open, so this one asked nothing). An unreadable answer is never a zero.
#
#   So that one run prices a whole window, price (and price-check, whose prices it runs) waits for
#   GitHub's hourly reset when the allowance falls under the floor, rather than stopping, unless the
#   caller set GH_ALLOWANCE_WAIT=0; a reset more than an hour and five minutes away still stops it, as
#   allowance-floor. It keeps a checkpoint for its repository, window and source (gh-allowance.sh,
#   THE CHECKPOINT): a price stopped at the floor or killed, run again with the same arguments within
#   a day, reads back what it had read and asks GitHub for the rest, saying so on stderr, and calls=
#   counts only what it asked. So does one unreadable for api-error, so a read GitHub did not answer
#   costs none of the good ones; any other answer closes the checkpoint. Pricing reads GitHub about 6 to
#   10 times per merged pull request, against 4,500 calls an hour above the default floor, so 1,000
#   merged pull requests are 6,000 to 10,000 calls: about 1.3 to 2.2 hours of allowance, and as
#   many waits for the reset as there are hours past the first. That is an estimate from those two
#   figures, not a measurement.
#
# PRICE-RUNS: the same rule for runs the caller names, for a caller that knows which runs are its
# own (the spending brake prices only the line's runs, a few an hour). One call for the repository
# (whether it is public), one per page of each run's jobs, and the owner's runner list as above.
#   Answer:  price-runs: billed=<n> usd=<n> list_usd=<n> minutes=<n> free_minutes=<n> selfhosted_minutes=<n> runs=<n>
#            jobs=<n> skus=<sku:minutes,...|none> calls=<n> rates=<the day the rate table was read>
#   or:      price-runs: unreadable <reason> [<detail>] calls=<n>
#
# PRICE-CHECK: the jobs price set beside GitHub's bill for the same whole UTC days, so a rate gone
# stale, a runner priced wrong or minutes the jobs never saw show as a gap rather than hiding. It runs
# this script's price twice as a child, billing first, then jobs, and compares list_usd with the
# bill's gross amount, both at list price, so a public repository's free use and an owner's included
# minutes leave both alike. The *_billed figures are Linux equivalent minutes, as the price's first
# field, and the *_usd ones the same in dollars. gap_pct is the jobs price less the bill, over the bill, in percent (none
# when the bill is 0); rate_diffs names each SKU whose price on the bill is not the table's (none
# where the table has no such SKU); skus gives each SKU's minutes as jobs/bill. The window ends are
# read as each source reads them, so a run near midnight can fall on either side.
#   Answer:  price-check: gap_pct=<n|none> gap_billed=<n> jobs_list_billed=<n> bill_billed=<n> gap_usd=<n>
#            jobs_list_usd=<n> bill_usd=<n> jobs_minutes=<n>
#            bill_minutes=<n> rates=<match|differ> rate_diffs=<sku:table/bill,...|none> compared=jobs-list_usd-vs-bill-gross
#            skus=<sku:jobs/bill,...|none> calls=<n> window=<since>..<until>
#   or:      price-check: unmeasured <billing|jobs> <the price's own reason> calls=<n>
#   or:      price-check: unmeasured window-not-whole-days calls=0
#   or:      price-check: unmeasured <billing|jobs> no-answer-line calls=unknown (a price that exited 0
#            with no answer line)
#   or:      price-check: unmeasured window-not-over last day <yyyy-mm-dd> is not over in UTC calls=0
#   A window whose last day is today or later in UTC is refused, since GitHub posts usage hours late.
#   A bill it cannot read (a token that may not read billing included) is unmeasured, never a gap of
#   0, and then no job is read; a window with no merged pull request is unmeasured too, since each
#   price is per merge.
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
# gh is reached through PATH, so a suite's fake gh answers every call. Only price-check reads a clock,
# MERGE_AHEAD_NOW (epoch seconds) when set, a test seam. Otherwise nothing here reads a clock: a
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

# A run's extra tries are counted for the whole run, which a child shares (price-check runs both
# prices as children), so this process counts only those made after it started.
calls=0; api_failed=""; replays=0; tries="$(gha_tries)"; refused="$(gha_refused)"
# Sets ans to the answer and returns gh's exit. Never in a command substitution, which would lose the
# count and the stop. A call through it keeps the allowance floor (gh-allowance.sh, #4841): once an
# answer leaves the hour's allowance under it, the next call is not made and the subcommand answers
# unreadable allowance-floor, saying why on stderr, unless the subcommand waits for the reset
# (GH_ALLOWANCE_WAIT, set by price and price-check). calls counts every try GitHub was asked, the
# helper's tries again after a server error or a secondary rate limit included, and no answer read
# back from a checkpoint. A read GitHub answered with either on every try leaves its cause in
# api_failed, which
# say_unreadable names.
api(){
  local rc r
  calls=$((calls + 1)); ans="$(gha_gh api "$@" 2>/dev/null)"; rc=$?
  if [ -n "${GHA_CHECKPOINT:-}" ]; then
    r="$(gha_replays)"; [ "$r" = "$replays" ] || { replays="$r"; calls=$((calls - 1)); }
  fi
  r="$(gha_tries)"; [ "$r" = "$tries" ] || { calls=$((calls + r - tries)); tries="$r"; }
  if [ "$rc" -eq "$GHA_STOP_EXIT" ]; then
    # A call GitHub refused for the rate limit was made; one the stop held was not.
    r="$(gha_refused)"; if [ "$r" = "$refused" ]; then calls=$((calls - 1)); else refused="$r"; fi
    gha_stopped
    r=""; [ -z "${GHA_CHECKPOINT:-}" ] || r=" Run the same price again after the reset and it picks up from its checkpoint."
    printf '%s merge-ahead %s stopped, because %s.%s\n' "$GHA_MARK" "$sub" "$GHA_SAID" "$r" >&2
    say_unreadable "$sub" allowance-floor
  fi
  api_failed=""; [ "$rc" -eq 0 ] || api_failed="$(gha_failed)"
  return "$rc"
}
# A bulk price waits for GitHub's reset rather than stopping, unless its caller set GH_ALLOWANCE_WAIT,
# and shows the helper's notices (a wait, a retry) on its own stderr, which api() keeps gh's from.
bulk_reader(){
  export GH_ALLOWANCE_WAIT="${GH_ALLOWANCE_WAIT:-1}"
  if [ -z "${GH_ALLOWANCE_NOTICE_FD:-}" ]; then exec 4>&2; export GH_ALLOWANCE_NOTICE_FD=4; fi
}

# Its own folder by parameter expansion, never dirname (claude-config#1104, test-lib-self-locate.sh),
# made absolute once for the rate table and the ledger's lock library beside it.
LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$LIB_DIR" != "${BASH_SOURCE[0]}" ] || LIB_DIR=.; LIB_DIR="$(cd "${LIB_DIR:-/}" && pwd)"
# The rate table beside this script; MERGE_AHEAD_RATES_FILE names another, a test seam.
RATES_FILE="${MERGE_AHEAD_RATES_FILE:-$LIB_DIR/github-runner-rates.json}"

# THE PRICING RULE, the one place a job's price is worked out. Reads a JSON array of jobs from the jobs
# API and prices each finished job's rounded up minutes at GitHub's rate for its runner, from the rate
# table: a label matching exactly one SKU's pattern is that SKU; a label naming one of the owner's
# larger runners is the SKU of that runner's machine, and so is a job in the runner group of larger
# runners that are all one SKU. Self-hosted in the labels is self hosted, at 0 and counted apart, and
# so is a runner group of its own that holds none of the owner's larger runners, known only from the
# group the job names once their list is read, or when the owner is a personal account, which has
# none. Anything else that ran, a job naming no group included, is unknown and never priced at 0 or
# at the Linux rate. A job that took 0 minutes needs no rate.
#   price_jobs <public true|false> <owner type> <larger runners JSON array, or null>
# prints "<mills> <list mills> <minutes> <free minutes> <selfhosted> <jobs> <unfinished> <unknown> <unknown labels|none> <skus|none>",
# mills being thousandths of a dollar: what is billed (a public repository's standard runners free),
# and every hosted minute at its rate.
price_jobs(){
  jq -r --slurpfile rates "$RATES_FILE" --argjson public "$1" --arg owner "$2" --argjson larger "$3" '
    def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    def mins: if (.started_at and .completed_at) then (((.completed_at | t) - (.started_at | t)) as $s
      | if $s <= 0 then 0 else (($s + 59) / 60 | floor) end) else 0 end;
    def ingroup: ((.runner_group_name // "GitHub Actions") != "GitHub Actions")
      and ((.runner_name // "") | length > 0) and (((.runner_name // "") | startswith("GitHub Actions")) | not);
    def mills: .usd_per_minute * 1000 | round;
    def osof: ascii_downcase | if startswith("linux") then "linux" elif startswith("win") then "windows"
      elif startswith("mac") or startswith("osx") then "macos" else "unknown" end;
    def archof: ascii_downcase | if test("arm") then "arm64" else "x64" end;
    def free: $public and .r.free_on_public;
    def bigsku: . as $h | [$rates[0].skus[] | select((.labels | length) == 0 and .os == ($h.platform // "" | osof)
        and .arch == ($h.platform // "" | archof) and .cores == $h.machine_size_details.cpu_cores
        and .gpu == ($h.machine_size_details.id // "" | ascii_downcase | test("gpu")))]
      | if length == 1 then .[0] else null end;
    def firsts: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);
    $rates[0].skus as $skus
    | [.[] | mins as $m | ((.labels // []) | map(tostring)) as $ls | ($ls | map(ascii_downcase)) as $lc
      | {u: (.status != "completed"), m: $m, l: $ls}
      + if .status != "completed" or $m == 0 then {k: "none"}
        elif ($lc | index("self-hosted")) != null then {k: "self"}
        else
          [$skus[] | select(any(.labels[]; . as $p | any($lc[]; test($p))))] as $std
          | [($larger // [])[] | select(.name as $n | any($ls[]; . == $n))] as $named
          | .runner_group_id as $gid
          | [($larger // [])[] | select($gid != null and .runner_group_id == $gid)] as $grouped
          | if ($std | length) == 1 then {k: "sku", r: $std[0]}
            elif ($std | length) > 1 then {k: "unknown"}
            elif ($named | length) > 0 then ($named[0] | bigsku) as $b
              | if $b != null then {k: "sku", r: $b} else {k: "unknown"} end
            elif ($grouped | length) > 0 then ($grouped | map(bigsku) | unique) as $bs
              | if ($bs | length) == 1 and $bs[0] != null then {k: "sku", r: $bs[0]} else {k: "unknown"} end
            elif ingroup and $owner == "User" then {k: "self"}
            elif ingroup and $larger != null and $gid != null then {k: "self"}
            else {k: "unknown"} end
        end] as $j
    | [$j[] | select(.k == "sku")] as $p
    | [$j[] | select(.k == "unknown") | .l | map(gsub("[^A-Za-z0-9._-]"; "?")) | join("+") | if . == "" then "none" else . end] | firsts | .[:5] as $unk
    | "\([$p[] | select(free | not) | .m * (.r | mills)] | add // 0) \([$p[] | .m * (.r | mills)] | add // 0) \([$p[].m] | add // 0) \([$p[] | select(free) | .m] | add // 0) \([$j[] | select(.k == "self") | .m] | add // 0) \($j | length) \([$j[] | select(.u)] | length) \([$j[] | select(.k == "unknown")] | length) \($unk | join(",") | if . == "" then "none" else . end) \([$p[] | {s: .r.sku, m}] | group_by(.s) | map("\(.[0].s):\(map(.m) | add)") | join(",") | if . == "" then "none" else . end)"'
}

usd(){ awk -v m="$1" 'BEGIN { printf "%.3f", m / 1000 }'; }

# The unit of every price's first field: billed minutes counted as Linux minutes, a job's dollars over
# the standard Linux rate (actions_linux in the rate table), because the spending brake's level is set
# in billed Linux minutes (claude-config#4772). Sets lm, that rate in thousandths of a dollar; a table
# without it is a crash, never a price in some other unit.
linux_rate(){
  lm="$(jq -r '[.skus[] | select(.sku == "actions_linux") | .usd_per_minute * 1000 | round] | if length == 1 and .[0] > 0 then .[0] else empty end' "$RATES_FILE" 2>/dev/null)"
  [ -n "$lm" ] || die "the rate table $RATES_FILE has no Linux rate (actions_linux)."
}
# lmin <mills>: Linux equivalent minutes, two decimals, a whole number shown without them.
lmin(){ awk -v m="$1" -v r="$lm" 'BEGIN { s = sprintf("%.2f", m / r); sub(/\.00$/, "", s); print s }'; }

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

# The owner's larger GitHub hosted runners, every page, as one JSON array in $1; 1 when unreadable.
hosted_runners(){   # hosted_runners <owner> <out file>
  local page=1 total got=0 n
  : > "$2.parts"
  while :; do
    api "orgs/$1/actions/hosted-runners?per_page=100&page=$page" || return 1
    total="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
    n="$(printf '%s' "$ans" | jq -r '(.runners // empty) | length' 2>/dev/null)"
    case "$total$n" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s' "$ans" | jq -c '.runners[]' >> "$2.parts"
    got=$((got + n))
    { [ "$got" -ge "$total" ] || [ "$n" -eq 0 ]; } && break
    page=$((page + 1))
  done
  jq -s . "$2.parts" > "$2"; rm -f "$2.parts"
  [ "$got" -eq "$total" ] || return 1
}

# Prices the runs listed one id a line in $tmp/runs; sets mills list_mills minutes free selfhosted jobs
# skus, or answers. The owner's larger runners are read only when a job ran on a runner no GitHub label
# names, and then once.
price_listed_runs(){   # price_listed_runs <repo> <answer prefix>
  local id rc b l mi f s j u k kl sk all="$tmp/all-jobs" larger=null
  : > "$all"
  while read -r id; do
    [ -n "$id" ] || continue
    run_jobs "$1" "$id" "$tmp/jobs-$id"; rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 3 ] && say_unreadable "$2" "jobs-incomplete run $id"; say_unreadable "$2" "api-error jobs of run $id"; }
    jq -c '.[]' "$tmp/jobs-$id" >> "$all"
  done < "$tmp/runs"
  jq -s . "$all" > "$all.json"
  read -r b l mi f s j u k kl sk <<< "$(price_jobs "$public" "$owner_type" null < "$all.json")"
  case "$b$l$mi$f$s$j$u$k" in ''|*[!0-9]*) say_unreadable "$2" "api-error jobs could not be priced" ;; esac
  [ "$u" -eq 0 ] || say_unreadable "$2" "unfinished-jobs $u"
  if [ "$k" -gt 0 ] && [ "$owner_type" != User ]; then
    hosted_runners "${1%%/*}" "$tmp/larger" || say_unreadable "$2" "api-error hosted runners of ${1%%/*}"
    larger="$(cat "$tmp/larger")"
    read -r b l mi f s j u k kl sk <<< "$(price_jobs "$public" "$owner_type" "$larger" < "$all.json")"
    case "$b$l$mi$f$s$j$u$k" in ''|*[!0-9]*) say_unreadable "$2" "api-error jobs could not be priced" ;; esac
  fi
  [ "$k" -eq 0 ] || say_unreadable "$2" "unknown-runner $k $kl"
  mills="$b"; list_mills="$l"; minutes="$mi"; free="$f"; selfhosted="$s"; jobs="$j"; skus="$sk"
}

# A price stopped at the floor, or unreadable for a read GitHub did not answer, keeps its checkpoint
# and lets go of its lock, so the same price run again picks up from it; any other end closes it.
say_unreadable(){
  local why="$2"
  case "$why" in api-error*) [ -z "$api_failed" ] || why="$why (GitHub answered $api_failed)" ;; esac
  case "$2" in allowance-floor|api-error*) gha_checkpoint_release ;; *) gha_checkpoint_close ;; esac
  printf '%s: unreadable %s calls=%s\n' "$1" "$why" "$calls"; exit 0
}

default_branch(){   # default_branch <repo> [<answer prefix>]: sets def and repo_json, or answers
  local ans
  api "repos/$1" || say_unreadable "${2:-price}" "api-error repository"
  repo_json="$ans"
  def="$(printf '%s' "$ans" | jq -r '.default_branch // empty' 2>/dev/null)"
  [ -n "$def" ] || say_unreadable "${2:-price}" "api-error repository"
}

# From the repository answer default_branch read: sets public (true or false) and owner_type, or
# answers. A repository that does not say whether it is private is never priced as either.
visibility(){   # visibility <answer prefix>
  public="$(printf '%s' "$repo_json" | jq -r 'if (.private | type) == "boolean" then (.private | not) else empty end' 2>/dev/null)"
  [ -n "$public" ] || say_unreadable "$1" "api-error repository"
  owner_type="$(printf '%s' "$repo_json" | jq -r '.owner.type // "unknown"' 2>/dev/null)"
}

merged_count(){   # merged_count <repo> <since> <until>: sets merged, or answers
  local ans
  api -X GET search/issues -f q="repo:$1 is:pr is:merged base:$def merged:$2..$3" -f per_page=1 \
    || say_unreadable price "api-error merged pull requests"
  merged="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
  case "$merged" in ''|*[!0-9]*) say_unreadable price "api-error merged pull requests" ;; esac
  [ "$merged" -gt 0 ] || say_unreadable price "no-merged-pull-requests"
}

per_pr(){ awk -v b="$1" -v m="$2" -v r="$lm" 'BEGIN { printf "%.2f", b / r / m }'; }   # per_pr <mills> <merged>: Linux equivalent minutes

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
  linux_rate
  mktmp
  bulk_reader
  # The same window and source is the same price: one stopped or killed part way picks up from what
  # it had read (gh-allowance.sh, THE CHECKPOINT).
  local ckpt=0
  gha_checkpoint_open merge-ahead-price "$repo $since $until $source" || ckpt=$?
  # Another price with the same arguments still has it open, as the helper said on stderr.
  [ "$ckpt" != 2 ] || say_unreadable price "another-run $GHA_CKPT_HOLDER"
  [ "$ckpt" = 0 ] && [ -n "$GHA_CKPT_RESUMED" ] && printf 'merge-ahead: price resumes the run started at %s, reading back the %s answers it kept.\n' "$(gha_et "$GHA_CKPT_RESUMED")" "$GHA_CKPT_KEPT" >&2

  if [ "$source" = billing ]; then
    case "$since$until" in *T00:00:00Z*T00:00:00Z) ;; *) say_unreadable price "window-not-whole-days" ;; esac
    default_branch "$repo"
    visibility price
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
    # GitHub's own amounts, summed per SKU as it names them, made lowercase words joined by _. The
    # first field and billed count the gross amount (the quantity at GitHub's price before any
    # discount), so a private repository's included minutes do not shrink it below the minutes the
    # brake level was set in; in a public repository a line discounted in full (its free standard
    # runners) counts 0, as the jobs source leaves them out. usd is the net amount, what was paid, and
    # list_usd the gross. netAmount, grossAmount and discountAmount are the fields GitHub's REST
    # reference gives for this report; which discounts land on which line has not been read from a
    # real bill.
    read -r minutes mills net_mills billed_mills skus prices <<< "$(jq -s -r --argjson public "$public" --arg name "$name" --arg full "$repo" --arg s "${since:0:10}" --arg u "${until:0:10}" '
      def sku: (.sku // "unknown") | tostring | ascii_downcase | gsub("[^a-z0-9]+"; "_") | gsub("^_|_$"; "");
      [.[] | select((.product | ascii_downcase) == "actions" and (.unitType | ascii_downcase) == "minutes"
        and (.repositoryName == $name or .repositoryName == $full)
        and (.date[0:10] >= $s) and (.date[0:10] < $u))] as $it
      | if any($it[]; [.quantity, .grossAmount, .netAmount, .discountAmount, .pricePerUnit] | map(type == "number") | all | not) then error("an item is not priced") else . end
      | ($it | map({s: sku, q: .quantity, p: .pricePerUnit}) | group_by(.s)) as $g
      | "\([$it[].quantity] | add // 0 | ceil) \([$it[].grossAmount] | add // 0 | . * 1000 | round) \([$it[].netAmount] | add // 0 | . * 1000 | round) \([$it[] | if $public and .grossAmount > 0 and .discountAmount >= .grossAmount then 0 else .grossAmount end] | add // 0 | . * 1000 | round) \($g | map("\(.[0].s):\(map(.q) | add | ceil)") | join(",") | if . == "" then "none" else . end) \($g | map("\(.[0].s):\(map(.p) | unique | map(tostring) | join("+"))") | join(",") | if . == "" then "none" else . end)"' "$tmp/usage" 2>/dev/null)"
    case "$minutes$mills$net_mills$billed_mills" in ''|*[!0-9]*) say_unreadable price "api-error billing usage could not be summed" ;; esac
    gha_checkpoint_close
    printf 'price: %s billed=%s usd=%s list_usd=%s net_usd=%s minutes=%s free_minutes=unmeasured selfhosted_minutes=unmeasured runs=unmeasured jobs=unmeasured merged=%s skus=%s prices=%s calls=%s source=billing rates=github-bill window=%s..%s\n' \
      "$(per_pr "$billed_mills" "$merged")" "$(lmin "$billed_mills")" "$(usd "$net_mills")" "$(usd "$mills")" "$(usd "$net_mills")" "$minutes" "$merged" "$skus" "$prices" "$calls" "$since" "$until"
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
  visibility price
  merged_count "$repo" "$since" "$until"
  price_listed_runs "$repo" price
  gha_checkpoint_close
  printf 'price: %s billed=%s usd=%s list_usd=%s minutes=%s free_minutes=%s selfhosted_minutes=%s runs=%s jobs=%s merged=%s skus=%s calls=%s source=jobs rates=%s window=%s..%s\n' \
    "$(per_pr "$mills" "$merged")" "$(lmin "$mills")" "$(usd "$mills")" "$(usd "$list_mills")" "$minutes" "$free" "$selfhosted" "$total" "$jobs" "$merged" "$skus" "$calls" "$(rates_read)" "$since" "$until"
}

rates_read(){ jq -r '.read // "unknown"' "$RATES_FILE" 2>/dev/null || printf 'unknown'; }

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
  linux_rate
  mktmp
  printf '%s\n' "$runs" | tr ',' '\n' | sort -u > "$tmp/runs"
  default_branch "$repo" price-runs
  visibility price-runs
  price_listed_runs "$repo" price-runs
  printf 'price-runs: billed=%s usd=%s list_usd=%s minutes=%s free_minutes=%s selfhosted_minutes=%s runs=%s jobs=%s skus=%s calls=%s rates=%s\n' \
    "$(lmin "$mills")" "$(usd "$mills")" "$(usd "$list_mills")" "$minutes" "$free" "$selfhosted" "$(grep -c . "$tmp/runs")" "$jobs" "$skus" "$calls" "$(rates_read)"
}

# field <answer line> <name>: the value of one name=value field of an answer line.
field(){
  local w words
  read -r -a words <<< "$1"
  # An empty line leaves the array empty, which bash 3.2 under set -u reads as unbound.
  for w in ${words[@]+"${words[@]}"}; do
    case "$w" in "$2="*) printf '%s' "${w#"$2="}"; return 0 ;; esac
  done
}

cmd_price_check(){
  local repo="" since="" until="" self bill jobs bc jc r
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --since) need_value "$1" $#; since="$2"; shift 2 ;;
      --until) need_value "$1" $#; until="$2"; shift 2 ;;
      *) die "price-check: $1 is not an argument it takes." ;;
    esac
  done
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "price-check: --repo must be owner/name."
  iso_ok "$since" && iso_ok "$until" || die "price-check: --since and --until must be UTC times like 2026-12-01T00:00:00Z."
  [[ "$since" < "$until" ]] || die "price-check: --since must be before --until."
  linux_rate
  case "$since$until" in *T00:00:00Z*T00:00:00Z) ;; *) printf 'price-check: unmeasured window-not-whole-days calls=0\n'; return 0 ;; esac
  # GitHub posts usage hours late, so a window whose last day is not over in UTC is refused.
  local now today
  now="$(num_or "${MERGE_AHEAD_NOW:-}" "$(date +%s)")"
  today="$(jq -rn --argjson n "$now" '$n | strftime("%Y-%m-%dT00:00:00Z")')"
  if [[ ! "$until" < "$today" ]] && [ "$until" != "$today" ]; then
    printf 'price-check: unmeasured window-not-over last day %s is not over in UTC calls=0\n' "$(jq -rn --arg u "$until" '($u | fromdateiso8601) - 86400 | strftime("%Y-%m-%d")')"; return 0
  fi
  self="${BASH_SOURCE[0]}"
  bulk_reader
  # The bill first: it is a call a month, and without it there is nothing to compare the jobs with.
  bill="$(bash "$self" price --repo "$repo" --since "$since" --until "$until" --source billing)" || die "price-check: the billing price crashed."
  # A line that is not an answer is said before any field of it is read; its calls are not known.
  case "$bill" in
    "price: "*) bc="$(num_or "$(field "$bill" calls)" 0)" ;;
    *) printf 'price-check: unmeasured billing no-answer-line calls=unknown\n'; return 0 ;;
  esac
  case "$bill" in
    "price: unreadable "*) r="${bill#price: unreadable }"; printf 'price-check: unmeasured billing %s calls=%s\n' "${r% calls=*}" "$bc"; return 0 ;;
  esac
  jobs="$(bash "$self" price --repo "$repo" --since "$since" --until "$until" --source jobs)" || die "price-check: the jobs price crashed."
  case "$jobs" in
    "price: "*) jc="$(num_or "$(field "$jobs" calls)" 0)" ;;
    *) printf 'price-check: unmeasured jobs no-answer-line calls=unknown\n'; return 0 ;;
  esac
  case "$jobs" in
    "price: unreadable "*) r="${jobs#price: unreadable }"; printf 'price-check: unmeasured jobs %s calls=%s\n' "${r% calls=*}" "$((bc + jc))"; return 0 ;;
  esac
  local line
  # A comparison that cannot be worked out is a crash with its reason, never a clean exit with no line.
  line="$(jq -rn --slurpfile rates "$RATES_FILE" --arg jl "$(field "$jobs" list_usd)" --arg bu "$(field "$bill" list_usd)" \
    --arg jm "$(field "$jobs" minutes)" --arg bm "$(field "$bill" minutes)" --arg js "$(field "$jobs" skus)" \
    --arg bs "$(field "$bill" skus)" --arg bp "$(field "$bill" prices)" --arg calls "$((bc + jc))" --arg w "$since..$until" --argjson lm "$lm" '
    def pairs: if . == "none" or . == "" then {} else split(",") | map(split(":") | {key: .[0], value: .[1]}) | from_entries end;
    def mills: tonumber * 1000 | round;
    def lmin: (if . < 0 then "-" else "" end) + (((if . < 0 then -. else . end) * 100 / $lm | round) as $c
      | "\($c / 100 | floor)" + (if $c % 100 == 0 then "" else ".\(($c % 100) + 100 | tostring | .[1:])" end));
    def usd: (if . < 0 then "-" else "" end) + ((if . < 0 then -. else . end) as $a | "\($a / 1000 | floor).\(($a % 1000) + 1000 | tostring | .[1:])");
    ($rates[0].skus | map({key: .sku, value: .usd_per_minute}) | from_entries) as $table
    | ($js | pairs) as $j | ($bs | pairs) as $b | ($bp | pairs) as $p
    | ($jl | mills) as $jm1 | ($bu | mills) as $bm1 | ($jm1 - $bm1) as $gap
    | [$p | to_entries[] | .key as $k | (.value | split("+") | map(tonumber)) as $billed
        | select($table[$k] == null or any($billed[]; (. - $table[$k] | fabs) > 0.0000001))
        | "\($k):\($table[$k] // "none")/\(.value)"] as $diffs
    | "price-check: gap_pct=\(if $bm1 == 0 then "none" else ($gap * 1000 / $bm1 | round) as $t | (if $t < 0 then "-" else "" end) + "\(($t | fabs) / 10 | floor).\(($t | fabs) % 10)" end) gap_billed=\($gap | lmin) jobs_list_billed=\($jm1 | lmin) bill_billed=\($bm1 | lmin) gap_usd=\($gap | usd) jobs_list_usd=\($jm1 | usd) bill_usd=\($bm1 | usd) jobs_minutes=\($jm) bill_minutes=\($bm) rates=\(if ($diffs | length) == 0 then "match" else "differ" end) rate_diffs=\(if ($diffs | length) == 0 then "none" else $diffs | join(",") end) compared=jobs-list_usd-vs-bill-gross skus=\(($j + $b) | keys | map("\(.):\($j[.] // "0")/\($b[.] // "0")") | join(",") | if . == "" then "none" else . end) calls=\($calls) window=\($w)"' 2>/dev/null)" && [ -n "$line" ] \
    || die "price-check: the jobs price and the bill could not be compared (the rate table or an answer line could not be read)."
  printf '%s\n' "$line"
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
  price-check) cmd_price_check "$@" ;;
  eligible) cmd_eligible ;;
  enabled) cmd_enabled "$@" ;;
  record-merge) cmd_record_merge "$@" ;;
  sweep) cmd_sweep "$@" ;;
  *) die "usage: merge-ahead.sh price|price-runs|price-check|eligible|enabled|record-merge|sweep ... (see the file's header)" ;;
esac
exit 0
