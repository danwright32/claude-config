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
#   bash ~/.claude/hooks/lib/merge-ahead.sh sweep --repo <owner/repo> --now <epoch> --orphan-age <s> --retention <s> [--turn-dir <folder>] [--only opening]
#   bash ~/.claude/hooks/lib/merge-ahead.sh tick --repo <owner/repo> --pr <n> --holder-pr <n> --ticket <its own ticket> --pid <its own pid> [--account <login>] --now <epoch>
#   bash ~/.claude/hooks/lib/merge-ahead.sh opening --repo <owner/repo> --base <branch> --head <sha> --workflows <file>[,<file>...] --pid <its own pid> --now <epoch>
#   bash ~/.claude/hooks/lib/merge-ahead.sh declares-ahead --file <workflow file> [--file <workflow file>...]
#   bash ~/.claude/hooks/lib/merge-ahead.sh at-turn --repo <owner/repo> --pr <n> --now <epoch>
#   bash ~/.claude/hooks/lib/merge-ahead.sh after-update --repo <owner/repo> --pr <n> --head <sha> --now <epoch>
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
#   queue                no runs were queued in the last hour in the owner's recently pushed
#                        repositories, unless the caller says the clause could not be applied and
#                        why (a personal account whose queue the token cannot read), which the
#                        answer then names; older queued runs, counted as stale, are named and
#                        never hold it back
# A fact the input lacks is a "no", naming it (missing:<fact>), and so is one of the wrong type, a
# null included (invalid:<fact>): never a pass. Flags are true or false, names are non empty
# strings, file lists and patterns are lists of strings, and the queued and stale counts are numbers.
#   Input (stdin):  {"repo": "o/r", "default_branch": "main", "approval_required": false,
#                    "reuse_inputs": [".github/workflows/*", ...],
#                    "queue": {"applied": true, "queued": 0, "stale": 0} (stale optional)
#                             or {"applied": false, "why": "<word>"},
#                    "prs": [<first>, <second>]}, each pull request
#                   {"number": 1, "head_repo": "o/r", "author_is_bot": false, "base": "main",
#                    "draft": false, "stacked": false, "files": ["a.sh"], "closes_design_issue": false,
#                    "bypass_applies": true}
#   Answer:  eligible: yes [queue-not-applied=<why>|stale-queued=<n>]
#   or:      eligible: no <first failing clause>:<1|2|both> all=<every failing clause, comma separated> [stale-queued=<n>]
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
#   once the merge stands recorded, whether this record wrote its line or found it there: a record
#   run again after one killed past its last write answers as that one would have.
#
#   The merge's commit and time are also written into the ledger entry of the ahead tree this merge
#   consumed (claude-config#4772), from which the sweep keeps that tree's branch. That mark is
#   written when the line is already there too, so a record killed between its ledger line and a
#   mark leaves nothing the next record of the same merge does not finish; it answers only once
#   every mark is in. A mark made with no merge commit gets the commit from a later record of the
#   same merge that has it, since the sweep finds the push to main after the merge by that commit.
#
# THE AHEAD LINE AT DEPTH 2 (claude-config#4772). While the holder of the repository's turn (PR1) runs
# its own checks, the helper next behind it (PR2) tests PR2 on top of PR1 on top of main, so when
# PR1 merges and PR2 is updated, PR2's real run finds its tree already passed. Only that helper runs
# it, only for the merging account's own pull request, and only once PR1's head holds main's tip.
# Everything is built on GitHub with no checkout. Each ahead tree has one ledger entry, <the line's
# folder>/<owner>/<repo>/ahead/<h>.json, written before each write it records (planned, ref-created,
# merged, dispatched, concluded, then canceled, conflict, declined or cleaned), so any step can be
# run again: h is the sha256 of the base, the ordered "<pr>@<head>" pairs, the workflows and their
# folder's hash on main, so a retry, a restart or the other Mac arrive at the same branch,
# merge-line/<h's first 16>. The line writes no ref outside merge-line/, never starts a run on a
# commit that is a pull request's head (only on the merge commit it made, whose parents are exactly
# [PR1 head, PR2 head]), and starts only workflows the switch names whose file on main declares the
# ahead input.
#
# The switch for it is the same file as ENABLED's, which must also say {"testAhead": true, "depth":
# 2, "workflows": ["<file>.yml", ...], "accounts": ["<the helper's login>", ...], "reuse_inputs":
# ["<pattern>", ...]} and may say "brake": {"tolerance": <Linux minutes>, "window_days": <n>,
# "min_merges": <n>, "expiry_hours": <n>}, or "brake": "off" to turn the spending brake off in that
# repository. It is read again before every ahead run. A depth above 2, the most this script
# builds, is refused as depth-unbuilt.
#
# TICK, run by the helper next behind the holder while it waits. With no entry, it reads both pull
# requests and judges them by ELIGIBLE (files, closing issues, the branch's approval rule, the queue
# in the owner's five most recently pushed repositories), then creates merge-line/<h> at PR1's head,
# merges PR2's head into it with the merges API, starts each workflow by hand with ahead=true and
# finds its run by its head. With an entry for the same main and heads it reports the run. When main
# moved, either head moved or the holder changed, the run is canceled by its recorded id (once its
# head reads as the line's commit), its branch deleted by its exact name, and the tree built again
# from the new main, at most twice in one wait, counted from the ledger: a tick killed between a
# cancel and the next tree reads the count back from the tree it canceled.
#   Answer:  tick: started branch=<b> run=pending prev=<why the last tree was canceled|none> calls=<n>
#   or:      tick: running run=<id> since=<epoch> url=<url> prev=<...> calls=<n>
#   or:      tick: passed run=<id> url=<url> calls=<n>
#   or:      tick: failed run=<id> url=<url> calls=<n> job=<the failed job's name, the rest of the line>
#   or:      tick: canceled run=<id> url=<url> calls=<n>
#   or:      tick: conflict branch=<b> calls=<n>       (the two cannot be merged: no ahead test)
#   or:      tick: wait holder-behind calls=<n>        (PR1 does not hold main's tip yet)
#   or:      tick: off <why> [<detail>] calls=<n>       (no ahead test: the reason, for the record)
#   or:      tick: unreadable <what> calls=<n>
#
# AT-TURN, run once PR2 takes the turn. Main is as predicted when its tip's tree is PR1's head's tree
# (PR1's squash); anything else, or a new head on PR2, cancels the run and deletes the branch.
#   Answer:  at-turn: passed run=<id> url=<url> sha=<main> record=<yes|no|unread> tree=<tree|none> calls=<n>
#            (update for that main once the reuse record of the tree the update will make is stored)
#   or:      at-turn: running run=<id> elapsed=<s> took=<s|none|unread> url=<url> calls=<n>   (worth waiting on, bounded)
#   took is how long the repository's recent ahead runs took (see ahead_took), and record whether a
#   live artifact named green-tree-<tree> is there for the tree of the merge commit the line made
#   (see record_state).
#   or:      at-turn: failed run=<id> url=<url> calls=<n> job=<name>      (PR2's own real run decides)
#   or:      at-turn: canceled <outside-move sha=<tip>|holder-not-merged sha=<tip>|new-head-2 sha=<head>|run-canceled|no-run> calls=<n>
#            (holder-not-merged: main is still the tip the tree was built on, so the holder did not merge)
#   or:      at-turn: none calls=<n>   or   at-turn: unreadable <what> calls=<n>
#   A run again after one that canceled the tree and was killed before it answered gives the cancel
#   that run recorded, while the newest tree of the pull request is the one an at-turn ended.
#
# AFTER-UPDATE, run once PR2's real head after its update has finished its runs: whether those runs
# stood on the ahead run (the reuse line, lib/reuse-outcome.sh, in a job's log naming its run), and
# what the line spent, by PRICE-RUNS run as a child: the ahead runs' Linux minutes, and the real
# head's. On a hit the real head skipped what the ahead run ran, so the line's net is the real head's
# own minutes; otherwise it is the ahead runs'. A run it cannot price is unmeasured, never 0.
# A repository may keep its reuse switched off while it judges what reuse would do (observe mode):
# every job then runs, and its decide job's log says so and names the run its jobs would have stood
# on. A real head that ran in full on the ahead tree is an observed-match when that log names an
# ahead run, priced as any run in full, and full-despite-match when it names another run or none,
# which is what reuse that is on and failed to carry the pass over looks like. reuse=off is added
# to either answer whose logs say reuse is switched off, and kept in the ledger with the outcome.
#   Answer:  after-update: <hit|observed-match|full-despite-match|miss-tree|reused-other|wasted-<state>> run=<id> net=<n|unmeasured> [reuse=off] calls=<n>
#   or:      after-update: waiting <no-run|running> calls=<n>   or   after-update: none calls=<n>
#   A run again for a head whose tree is already consumed by it (a run killed after writing the
#   outcome and before answering) gives the outcome, run and net in the ledger, reading nothing.
#
# THE SPENDING BRAKE, judged in TICK before anything is built, from this Mac's ledger and merged
# ledger alone, never from total CI spend: the net Linux minutes of the line's ahead runs and of the
# full pushes to main after a hit (found by the sweep), less what real heads skipped on a hit, per
# merged pull request, over window_days, judged only once min_merges merges are in it. Above the
# tolerance (0 unless the switch says) it writes <the line's folder>/<owner>/<repo>/brake, standing
# expiry_hours, and while it stands every tick is "off brake". When it ends, the window starts at its
# end, so recovery is judged on samples after it, never on those that tripped it; a change of main's
# workflows folder hash starts the window again (a new baseline), and only entries built under the
# current workflows count. It is on unless the switch says "brake": "off". Then it is not judged,
# and nothing it would have said holds a tick, a brake already standing on this Mac included, which
# is why a tick reads the switch before it answers for a standing brake. Any other value in that
# place is a malformed switch, never a brake that is off. The line's runs are priced either way.
#
# SWEEP, at every helper start: the branches under merge-line/ the repository holds on GitHub, its
# first hundred, in one call, and this Mac's ledger. An entry whose helper is alive (the pid that built it running
# and, with --turn-dir, its ticket there naming that pid) is left alone. Otherwise a run still going
# is canceled by its id once its head reads as the line's commit, and the branch is deleted by its
# exact name once nothing can read it again and GitHub says each such run has ended (a canceled run
# keeps its branch until a later sweep reads it ended, and a cancel GitHub refuses is counted as
# uncanceled): for a tree never consumed, then (its runs priced as wasted); for a consumed one, once the push to main after its merge has finished (priced as the
# line's cost when it ran in full after a hit) or, with no such push found, --retention seconds after
# the merge. A consumed tree with no recorded merge time is kept, never deleted. A branch under
# merge-line/ with no entry here (the other Mac's, or a lost record) is deleted only once its commit
# is older than --orphan-age, its own runs canceled by its head.
#   Answer:  sweep: clean calls=1   (nothing under merge-line/, nothing in the ledger and no note
#            left by a killed sweep; with such a note it answers done, carrying it)
#   or:      sweep: done deleted=<n> canceled=<n> kept=<n> orphans=<n> unread=<n> uncanceled=<n> repriced=<n> unpriced=<n> calls=<n>
#   (repriced and unpriced: the prices written as unreadable that it took again, and those still unread;
#   deleted, orphans and canceled also count the branches deleted and the runs canceled by a sweep
#   killed before its answer, so a sweep run again after one answers what that one did as well)
#   or:      sweep: unreadable api-error calls=1
#   or:      sweep: unreadable notes-locked calls=<n>   (another sweep on this Mac held its notes)
#
# The line's folder is MWR_LINE_DIR, by default ~/.claude/state/merge-line, never synced.
#
# gh is reached through PATH, so a suite's fake gh answers every call. Only price-check reads a clock,
# MERGE_AHEAD_NOW (epoch seconds) when set, a test seam. Otherwise nothing here reads a clock: a
# subcommand that records a time takes it from its caller. MERGE_AHEAD_FIND_TRIES and
# MERGE_AHEAD_FIND_WAIT (3 looks, 3 seconds apart) bound how long a dispatch waits for its run.
# MERGE_AHEAD_KILL_AT, a test seam, kills the script just after its nth write (see wrote, below).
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
# shellcheck source=gh-allowance-checkpoint.sh
. "$LIB_DIR/gh-allowance-checkpoint.sh" 2>/dev/null || die "gh-allowance.sh or gh-allowance-checkpoint.sh is missing beside this script, so it could not keep the GitHub allowance floor."

# A run's extra tries are counted for the whole run, which a child shares (price-check runs both
# prices as children), so this process counts only those made after it started.
gha_read_counts
calls=0; api_failed=""; replays=0; tries="$GHA_N_TRIES"; refused="$GHA_N_REFUSED"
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
  # Read with no subshell: this runs after every call.
  if [ -n "${GHA_CHECKPOINT:-}" ]; then
    gha_read_replays; r="$GHA_N_REPLAYS"; [ "$r" = "$replays" ] || { replays="$r"; calls=$((calls - 1)); }
  fi
  gha_read_counts
  r="$GHA_N_TRIES"; [ "$r" = "$tries" ] || { calls=$((calls + r - tries)); tries="$r"; }
  if [ "$rc" -eq "$GHA_STOP_EXIT" ]; then
    # A call GitHub refused for the rate limit was made; one the stop held was not.
    r="$GHA_N_REFUSED"; if [ "$r" = "$refused" ]; then calls=$((calls - 1)); else refused="$r"; fi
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
# A call the floor held was not made: it is not counted, and the subcommand ends there.
floor_held(){
  [ "$1" -eq "$GHA_STOP_EXIT" ] || return 0
  calls=$((calls - 1)); gha_stopped
  printf '%s merge-ahead %s stopped, because %s.\n' "$GHA_MARK" "$sub" "$GHA_SAID" >&2
  say_unreadable "$sub" allowance-floor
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
# A test seam: MERGE_AHEAD_KILL_AT=<n> kills this process outright just after its nth write lands
# (the merged ledger, a tree's entry, the brake's files, or a write to GitHub), as a caller's bound
# kills it, so a suite can run a step again from every point a kill can leave it. Unset, it does
# nothing. Every write a step makes calls it, in this process and never in a subshell, or the count
# misses that write.
writes=0
wrote(){
  writes=$((writes + 1))
  [ "${MERGE_AHEAD_KILL_AT:-}" != "$writes" ] || kill -KILL $$
}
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
            else "invalid:queue.applied" end),
           (if $f.queue | has("stale") then need($f.queue; "stale"; "num") else empty end)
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
        | (if ($f.queue.stale // 0) > 0 then " stale-queued=\($f.queue.stale)" else "" end) as $stale
        | if ($fails | length) > 0 then "no \($fails[0]) all=\($fails | join(","))\($stale)"
          elif $f.queue.applied == false then "yes queue-not-applied=\($f.queue.why | tostring | gsub("[^A-Za-z0-9_.-]"; "-"))"
          else "yes\($stale)" end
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
  local repo="" pr="" head="" sha="" at="" now="" file rc old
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
  if ! { [ -f "$file" ] && jq -R -e -n --arg pr "$pr" --arg head "$head" --arg sha "$sha" \
      'any(inputs | fromjson? | select(type == "object"); .pr == ($pr | tonumber) and .head == $head and (.sha // "") == $sha)' "$file" >/dev/null 2>&1; }; then
    record_ledger_line
  fi
  # The ahead tree this merge consumed (claude-config#4772) gets the merge's commit and time beside
  # it, from which the sweep keeps its branch for the push to main that may stand on it. A merge
  # already in the ledger is marked too: a record killed after its ledger line and before a mark
  # left that tree without one, and only a record run again writes it. A mark already there keeps
  # its first record's time and takes only the commit and merge time it lacks.
  local ch
  for ch in $(all_entries | jq -r --argjson pr "$pr" --arg head "$head" --arg sha "$sha" '.[]
      | select(.prs[1].pr == $pr and .consumer.head == $head and (.merged == null or (.merged.sha == null and $sha != ""))) | .h' 2>/dev/null); do
    entry_set "$ch" 'def or_null: if . == "" then null else . end;
      if .merged == null then .merged = {sha: ($sha | or_null), at: ($at | or_null), recorded: $now}
      else .merged.sha = $sha | .merged.at = (.merged.at // ($at | or_null)) end' \
      --arg sha "$sha" --arg at "$at" --argjson now "$now"
  done
  rm -f "$held_lock"; held_lock=""
  printf 'record-merge: recorded sha=%s\n' "${sha:-none}"
}
# The merge's line, written into the ledger by a rename, every line recorded before the cut dropped.
# Uses record-merge's repo, pr, head, sha, at, now and file.
record_ledger_line(){
  local line new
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
  wrote
}

# =================================================================================================
# THE AHEAD LINE AT DEPTH 2 (claude-config#4772): tick, at-turn, after-update, the spending brake and
# the sweep. See the header for each one's contract.
# =================================================================================================
BUILT_DEPTH=2
# How many times one waiting pull request may have its ahead tree rebuilt after a move, and how many
# looks, MERGE_AHEAD_FIND_WAIT seconds apart, a dispatch gets for GitHub to show the run it started.
# Settings, not measurements; a run not shown yet is looked for again at the next tick.
MAX_RESTARTS=2
FIND_TRIES="$(num_or "${MERGE_AHEAD_FIND_TRIES:-}" 3)"
FIND_WAIT="$(num_or "${MERGE_AHEAD_FIND_WAIT:-}" 3)"
# How long a recorded dispatch may show no run before it is read as never sent (a kill between its
# record and its send) and sent again: a setting, not a measurement.
DISPATCH_STALE="$(num_or "${MERGE_AHEAD_DISPATCH_STALE:-}" 300)"
resent=""
# The brake's defaults when the switch names none: no net spend at all (Dan's tolerance is set after
# the line has been measured, and strict until then), judged over seven days once ten merges are in
# them, standing for a day once it trips. Settings, not measurements.
BRAKE_TOLERANCE=0; BRAKE_WINDOW_DAYS=7; BRAKE_MIN_MERGES=10; BRAKE_EXPIRY_HOURS=24

# Sets ans and st, GitHub's status for the call (200 when gh succeeded, 0 when gh named none), and
# returns gh's exit. gh prints GitHub's status at the end of its error line. It keeps the allowance
# floor as api does: a held call is not made and the subcommand answers unreadable allowance-floor.
api_s(){
  local rc
  calls=$((calls + 1))
  ans="$(gha_gh api "$@" 2>"$tmp/api.err")"; rc=$?
  floor_held "$rc"
  st=200
  if [ "$rc" -ne 0 ]; then
    st="$(sed -n 's/.*(HTTP \([0-9][0-9][0-9]\)).*/\1/p' "$tmp/api.err" 2>/dev/null | tail -1)"
    st="${st:-0}"
  fi
  if [ "$rc" -eq 0 ]; then case " $* " in *" -X POST "*|*" -X DELETE "*) wrote ;; esac; fi
  return "$rc"
}
# The answer of a line subcommand that went no further, and its exit 0. say_as <prefix> <words>
say_as(){ printf '%s: %s calls=%s\n' "$1" "$2" "$calls"; exit 0; }
sha256_of(){ if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d ' ' -f 1; else sha256sum | cut -d ' ' -f 1; fi; }
is_sha(){ [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }
# The one pattern for a reuse line (lib/reuse-outcome.sh), shared with merge-when-ready.sh.
load_reuse_re(){
  # shellcheck source=reuse-outcome.sh
  . "$LIB_DIR/reuse-outcome.sh" 2>/dev/null
  [ -n "${REUSE_OUTCOME_RE:-}" ] || die "$LIB_DIR/reuse-outcome.sh is missing, so a reuse line cannot be read."
  # An empty pattern matches every log, so a copy of that file from before observe mode is refused.
  [ -n "${REUSE_OBSERVED_RE:-}" ] && [ -n "${REUSE_OFF_RE:-}" ] || die "$LIB_DIR/reuse-outcome.sh has no pattern for a repository whose reuse is switched off, so a run in full there cannot be told from a fault. Reinstall the hooks with claude-sync pull."
}

ledger=ahead
unsaid_name=sweep-unsaid
f_skip='[]'
ledger_dir(){ printf '%s/%s' "$line_dir" "$ledger"; }
entry_file(){ printf '%s/%s.json' "$(ledger_dir)" "$1"; }
entry_get(){ cat "$(entry_file "$1")" 2>/dev/null; }
# entry_put <h> <json>: written whole, or a crash, since a step taken with its record unwritten is
# one a retry could not find.
entry_put(){
  local f; f="$(entry_file "$1")"
  mkdir -p "$(ledger_dir)" 2>/dev/null || die "could not make $(ledger_dir)."
  { printf '%s\n' "$2" > "$f.$$" && mv -f "$f.$$" "$f"; } 2>/dev/null || { rm -f "$f.$$" 2>/dev/null; die "could not write the ledger entry $f."; }
  wrote
}
# entry_set <h> <jq filter> [jq arguments...]: the entry changed by that filter, written back.
entry_set(){
  local h="$1" f new; f="$2"; shift 2
  new="$(entry_get "$h" | jq -c "$@" "$f" 2>/dev/null)" && [ -n "$new" ] || die "could not change the ledger entry for $h."
  entry_put "$h" "$new"
}
# The newest entry of a pull request waiting behind the holder that has not ended: prints its h.
LIVE_STATES='["planned","ref-created","merged","dispatched","concluded"]'
all_entries(){
  local d f; d="$(ledger_dir)"
  # Each file whole or not at all, and an entry that is not JSON is passed over, never read as none.
  { for f in "$d"/*.json; do if [ -f "$f" ]; then jq -c 'select(type == "object" and (.h | type) == "string")' "$f" 2>/dev/null; fi; done; true; } \
    | jq -cs . 2>/dev/null
}
entry_for_pr(){   # entry_for_pr <pr>
  all_entries | jq -r --argjson pr "$1" --argjson live "$LIVE_STATES" \
    '[.[] | select(.prs[1].pr == $pr and (.state as $s | $live | index($s)) and .consumer == null)] | sort_by(.created) | last | .h // empty' 2>/dev/null
}

# THE SWITCH, read again before every ahead run (the file .claude/merge-ahead.json on the default
# branch). Sets sw, its workflows in wfs (one a line), the brake's settings, and b_off where the
# switch turns the brake off; or answers off.
read_switch(){   # read_switch <repo> <prefix>
  local v
  api_s "repos/$1/contents/.claude/merge-ahead.json" -H "Accept: application/vnd.github.raw" || {
    [ "$st" = 404 ] && say_as "$2" "off no-switch"
    say_as "$2" "unreadable api-error switch"; }
  sw="$ans"
  v="$(printf '%s' "$sw" | jq -r --argjson built "$BUILT_DEPTH" '
    def strs: type == "array" and all(.[]; type == "string" and length > 0);
    if type != "object" then "malformed"
    elif .enabled != true then "switched-off"
    elif .testAhead != true then "ahead-off"
    elif (.depth | type) != "number" or (.depth | floor) != .depth or .depth < 1 then "malformed-depth"
    elif .depth > $built then "depth-unbuilt \(.depth)"
    elif .depth < 2 then "depth-1"
    elif (.workflows | strs | not) or (.workflows | length) == 0 or any(.workflows[]; test("^[A-Za-z0-9_.-]+\\.ya?ml$") | not) then "malformed-workflows"
    elif (.accounts | strs | not) or (.accounts | length) == 0 then "malformed-accounts"
    elif (.reuse_inputs | strs | not) then "malformed-reuse_inputs"
    elif has("brake") and .brake != "off" and ((.brake | type) != "object" or any(.brake | to_entries[]; (.value | type) != "number" or .value < 0
        or (.key != "tolerance" and (.value | floor) != .value))) then "malformed-brake"
    else "ok" end' 2>/dev/null)"
  [ -n "$v" ] || v=malformed
  [ "$v" = ok ] || say_as "$2" "off $v"
  wfs="$(printf '%s' "$sw" | jq -r '.workflows[]')"
  # Off only by the exact word, which the check above has already told from every other value.
  b_off=""
  [ "$(printf '%s' "$sw" | jq -r 'if .brake == "off" then "off" else "on" end' 2>/dev/null)" != off ] || b_off=1
  read -r b_tol b_days b_min b_exp <<< "$(printf '%s' "$sw" | jq -r --argjson t "$BRAKE_TOLERANCE" --argjson d "$BRAKE_WINDOW_DAYS" --argjson m "$BRAKE_MIN_MERGES" --argjson e "$BRAKE_EXPIRY_HOURS" \
    '(if (.brake | type) == "object" then .brake else {} end) as $b | "\($b.tolerance // $t) \($b.window_days // $d) \($b.min_merges // $m) \($b.expiry_hours // $e)"')"
}

# THE SPENDING BRAKE. Its record is <line dir>/brake while it stands ("until", "since", "why"), and
# <line dir>/brake.ended once it has ("ended <epoch>"), so the window after it starts at its end and
# recovery is judged on what came after, never on the samples that tripped it. <line dir>/workflows
# holds "<the workflows folder's hash on main> <since>": a change to main's workflows starts the window
# again from that look (a re-baseline).
field_of(){ sed -n "/^$2 /{s/^$2 //p;q;}" "$1" 2>/dev/null; }
brake_standing(){   # brake_standing <now>: 0 with b_until while it stands
  local f="$line_dir/brake" u
  [ -f "$f" ] || return 1
  u="$(num_or "$(field_of "$f" until)" 0)"
  if [ "$u" -gt "$1" ]; then b_until="$u"; return 0; fi
  { printf 'ended %s\n' "$u" > "$line_dir/brake.ended.$$" && mv -f "$line_dir/brake.ended.$$" "$line_dir/brake.ended"; } 2>/dev/null && wrote
  rm -f "$f" 2>/dev/null && wrote
  return 1
}
# brake_judge <now> <workflows hash>: sets b_net (net Linux minutes per merged pull request, or
# "unmeasured" below the minimum sample), b_merges, b_since, b_unpriced; 0 when it trips now, having
# written the brake; 1 when it does not; 2 when the ledger or the merge record cannot be read, and 3
# when a run in the window could not be priced, neither of which is ever counted as nothing spent. A
# price not taken yet (no key) is no fault; one taken and unreadable is written as null.
brake_judge(){
  local now="$1" wsha="$2" since ended rebase wf_line merges files parsed summary
  since=$(( now - b_days * 86400 ))
  ended="$(num_or "$(field_of "$line_dir/brake.ended" ended)" 0)"
  [ "$ended" -le "$since" ] || since="$ended"
  wf_line="$(cat "$line_dir/workflows" 2>/dev/null)"
  if [ "${wf_line%% *}" != "$wsha" ]; then
    # The first look has nothing to change from, so only a change starts the window again; entries
    # of other workflows are left out by their own recorded hash either way.
    if [ -n "$wf_line" ]; then rebase="$now"; else rebase=0; fi
    mkdir -p "$line_dir" 2>/dev/null
    { printf '%s %s\n' "$wsha" "$rebase" > "$line_dir/workflows.$$" && mv -f "$line_dir/workflows.$$" "$line_dir/workflows"; } 2>/dev/null && wrote
  else
    rebase="$(num_or "${wf_line#* }" 0)"
  fi
  [ "$rebase" -le "$since" ] || since="$rebase"
  b_since="$since"
  merges=0
  if [ -e "$line_dir/merged.jsonl" ]; then
    merges="$(jq -R -n --argjson s "$since" '[inputs | fromjson? | select(type == "object" and (.recorded | type) == "number" and .recorded >= $s)] | length' "$line_dir/merged.jsonl" 2>/dev/null)" || merges=""
  fi
  case "$merges" in ''|*[!0-9]*) b_net=unreadable; return 2 ;; esac
  b_merges="$merges"
  # Every entry file is read, or the brake cannot say what the line spent.
  files="$(find "$(ledger_dir)" -maxdepth 1 -name '*.json' -type f 2>/dev/null | wc -l | tr -d ' ')"
  summary="$(all_entries)" || summary=""
  parsed="$(printf '%s' "$summary" | jq -r 'length' 2>/dev/null)"
  [ -n "$parsed" ] && [ "$parsed" = "$files" ] || { b_net=unreadable; return 2; }
  read -r b_sum b_unpriced <<< "$(printf '%s' "$summary" | jq -r --argjson s "$since" --arg w "$wsha" '
    [.[] | select(.created >= $s and .workflows_sha == $w and ((.runs // []) | map(select(.id != null)) | length) > 0)] as $e
    | [$e[] | select(((.cost // {}) | has("ahead") and .ahead == null) or ((.cost // {}) | has("main_push") and .main_push == null))] as $u
    | [$e[] | select((.cost.ahead | type) == "number" and ((.cost // {}) | has("main_push") and .main_push == null | not))] as $p
    | ([$p[] | .cost.ahead + (.cost.main_push // 0)
        - (if .consumer.outcome == "hit" and (.cost.consumer | type) == "number" then ([.cost.ahead - .cost.consumer, 0] | max) else 0 end)] | add // 0) as $sum
    | "\($sum) \($u | length)"' 2>/dev/null)"
  [[ "$b_sum" =~ ^-?[0-9]+([.][0-9]+)?$ ]] && [[ "$b_unpriced" =~ ^[0-9]+$ ]] || { b_net=unreadable; return 2; }
  if [ "$b_merges" -lt "$b_min" ] || [ "$b_merges" -eq 0 ]; then b_net=unmeasured; return 1; fi
  [ "$b_unpriced" -eq 0 ] || { b_net=unpriced; return 3; }
  b_net="$(awk -v s="$b_sum" -v m="$b_merges" 'BEGIN { printf "%.2f", s / m }')"
  awk -v n="$b_net" -v t="$b_tol" 'BEGIN { exit !(n > t) }' || return 1
  { printf 'until %s\nsince %s\nwhy net %s Linux minutes per merged pull request over %s merges since %s, above the tolerance %s\n' \
      "$(( now + b_exp * 3600 ))" "$now" "$b_net" "$b_merges" "$since" "$b_tol" > "$line_dir/brake.$$" && mv -f "$line_dir/brake.$$" "$line_dir/brake"; } 2>/dev/null \
    || die "could not write the brake to $line_dir/brake."
  wrote
  b_until=$(( now + b_exp * 3600 ))
  return 0
}

# A pull request's facts from GitHub: sets p_head p_repo p_login p_type p_base p_draft p_state p_files_n.
read_pull(){   # read_pull <repo> <number> <prefix>
  api "repos/$1/pulls/$2" || say_as "$3" "unreadable api-error pull request $2"
  read -r p_head p_repo p_login p_type p_base p_draft p_state p_files_n <<< "$(printf '%s' "$ans" | jq -r '
    [.head.sha // "-", .head.repo.full_name // "-", .user.login // "-", .user.type // "-", .base.ref // "-",
     (.draft | tostring), .state // "-", (.changed_files // -1 | tostring)] | join(" ")' 2>/dev/null)"
  is_sha "$p_head" || say_as "$3" "unreadable api-error pull request $2"
}
# Every file a pull request changes, one a line in $tmp/files-<n>; answers when they cannot all be read.
read_files(){   # read_files <repo> <number> <how many GitHub says> <prefix>
  local page=1 n got=0 out="$tmp/files-$2"
  : > "$out"
  while :; do
    api "repos/$1/pulls/$2/files?per_page=100&page=$page" || say_as "$4" "unreadable api-error files of $2"
    n="$(printf '%s' "$ans" | jq -r 'if type == "array" then length else empty end' 2>/dev/null)"
    case "$n" in ''|*[!0-9]*) say_as "$4" "unreadable api-error files of $2" ;; esac
    printf '%s' "$ans" | jq -r '.[].filename' >> "$out"
    got=$((got + n))
    { [ "$n" -lt 100 ] || [ "$got" -ge "$3" ]; } && break
    page=$((page + 1))
  done
  [ "$got" -eq "$3" ] || say_as "$4" "off files-incomplete $2 read=$got of=$3"
}
# Whether a pull request's closing keywords name a "Match the settled design" issue: sets dz to true
# or false.
closes_design(){   # closes_design <repo> <number> <prefix>
  api graphql -f "query=query(\$o:String!,\$n:String!,\$p:Int!){repository(owner:\$o,name:\$n){pullRequest(number:\$p){closingIssuesReferences(first:50){totalCount nodes{title}}}}}" \
    -f "o=${1%%/*}" -f "n=${1#*/}" -F "p=$2" || say_as "$3" "unreadable api-error closing issues of $2"
  dz="$(printf '%s' "$ans" | jq -r '.data.repository.pullRequest.closingIssuesReferences
    | if (.nodes | type) != "array" or .totalCount != (.nodes | length) then error("unread")
      else any(.nodes[]; (.title // "") | startswith("Match the settled design")) | tostring end' 2>/dev/null)"
  case "$dz" in true|false) ;; *) say_as "$3" "unreadable api-error closing issues of $2" ;; esac
}
# The queue clause's facts as JSON in qf: how many runs were queued in the last hour in the owner's
# most recently pushed repositories, and how many older ones were left out as stale. A personal
# account's full list is readable only by the owner itself, so for
# anyone else the clause is not applied, and the answer says so.
QUEUE_REPOS=5
# Only runs queued in the last QUEUE_RECENT_SECONDS count. GitHub can leave a run queued for ever
# with no job in it, one that refuses both cancel and delete (#5069), and counted it would hold every
# ahead run back for good. Those older runs are counted apart as stale, which the eligible answer
# names, so a stuck run is still seen.
QUEUE_RECENT_SECONDS=3600
queued_count(){   # queued_count <prefix> <repo> <query>: sets qn, or exits unreadable
  api "repos/$2/actions/runs?status=queued&$3&per_page=1" || say_as "$1" "unreadable api-error queued runs of $2"
  qn="$(printf '%s' "$ans" | jq -r '.total_count // empty' 2>/dev/null)"
  case "$qn" in ''|*[!0-9]*) say_as "$1" "unreadable api-error queued runs of $2" ;; esac
}
# In the line's own repository the recent runs queued at the holder's head (<head>) are left out:
# they are the run the line waits on, never a reason to hold back.
queue_facts(){   # queue_facts <repo> <owner type> <account> <prefix> <head> <now>
  local owner="${1%%/*}" r total=0 stale=0 n own cut
  cut="$(jq -rn --argjson n "$6" '$n - '"$QUEUE_RECENT_SECONDS"' | strftime("%Y-%m-%dT%H:%M:%SZ")' 2>/dev/null)"
  iso_ok "$cut" || die "$4: could not compute the queue clause's cutoff from --now."
  if [ "$2" = User ]; then
    [ "$3" = "$owner" ] || { qf='{"applied":false,"why":"personal-account-not-owner"}'; return 0; }
    api "user/repos?sort=pushed&affiliation=owner&per_page=$QUEUE_REPOS" || say_as "$4" "unreadable api-error recently pushed repositories"
  else
    api "orgs/$owner/repos?sort=pushed&per_page=$QUEUE_REPOS" || say_as "$4" "unreadable api-error recently pushed repositories"
  fi
  printf '%s' "$ans" | jq -r 'if type == "array" then .[].full_name else error("not a list") end' > "$tmp/pushed" 2>/dev/null \
    || say_as "$4" "unreadable api-error recently pushed repositories"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    queued_count "$4" "$r" "created=%3E%3D$cut"; n="$qn"
    if [ "$r" = "$1" ]; then
      queued_count "$4" "$r" "created=%3E%3D$cut&head_sha=$5"; own="$qn"
      n=$(( n > own ? n - own : 0 ))
    fi
    queued_count "$4" "$r" "created=%3C$cut"
    total=$((total + n)); stale=$((stale + qn))
  done < "$tmp/pushed"
  [ "$stale" -eq 0 ] || printf '%s: %s runs queued before %s were left out of the queue clause, as runs GitHub may never start.\n' "$4" "$stale" "$cut" >&2
  qf="{\"applied\":true,\"queued\":$total,\"stale\":$stale}"
}
# Whether a workflow file on main declares the ahead input of a run started by hand: a
# workflow_dispatch block whose inputs name ahead. Read as text: the line under workflow_dispatch's
# inputs, indented deeper than inputs.
declares_ahead(){   # declares_ahead <file>
  awk '
    /^[^ #]/ { inon = 0 }
    /^  workflow_dispatch:/ { wd = 1; ind = 0; next }
    wd && /^  [^ ]/ { wd = 0 }
    wd && /^    inputs:/ { ins = 1; next }
    wd && ins && /^    [^ ]/ { ins = 0 }
    wd && ins && /^      ahead:/ { found = 1 }
    END { exit !found }' "$1"
}

# A run of the entry: sets r_status r_conclusion r_url r_created r_head for run id $2.
read_run(){   # read_run <repo> <run id>; 1 when unread
  api "repos/$1/actions/runs/$2" || return 1
  read -r r_status r_conclusion r_url r_created r_head <<< "$(printf '%s' "$ans" | jq -r \
    '[.status // "-", (.conclusion // "none"), .html_url // "-", ((.created_at // "") | if . == "" then "0" else (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | tostring) end), .head_sha // "-"] | join(" ")' 2>/dev/null)"
  [ -n "$r_status" ] || return 1
}
# The run a dispatch on the branch started, looked for by its head: sets f_id, empty when not shown.
find_run(){   # find_run <repo> <workflow> <branch> <sha>
  f_id=""
  api "repos/$1/actions/workflows/$2/runs?branch=$3&event=workflow_dispatch&head_sha=$4&per_page=5" || return 1
  # Only GitHub's list of runs can say no run started; any other answer is a lookup that read nothing.
  [ "$(printf '%s' "$ans" | jq -r '.workflow_runs | type' 2>/dev/null)" = array ] || return 1
  f_id="$(printf '%s' "$ans" | jq -r --arg s "$4" --argjson skip "$f_skip" '[.workflow_runs[]? | select(.head_sha == $s) | select(.id as $i | $skip | index($i) | not)] | sort_by(.id) | .[0].id // empty' 2>/dev/null)"
  return 0
}
# A ref the line writes is always under merge-line/: the one guard every write of a ref passes, so no
# commit an ahead run tested is ever put on a pull request's branch.
line_ref(){ [[ "$1" == merge-line/?* ]] && [[ "$1" != *..* ]] || die "refused to write the ref $1: the merge line writes only refs under merge-line/."; }
delete_branch(){   # delete_branch <repo> <branch>: 0 when gone (already gone included)
  line_ref "$2"
  api_s -X DELETE "repos/$1/git/refs/heads/$2" && return 0
  case "$st" in 404|422) return 0 ;; esac
  return 1
}
# Cancels an entry's runs by their recorded ids, each only after reading that its head is the
# commit the line made, then deletes its branch by its exact name. Sets the state and why, and which
# subcommand ended it, in the one write, so a run of it killed before answering can be answered again.
cancel_entry(){   # cancel_entry <repo> <h> <state> <why> <subcommand>
  local e id msha branch
  e="$(entry_get "$2")"
  msha="$(printf '%s' "$e" | jq -r '.merge_sha // ""')"; branch="$(printf '%s' "$e" | jq -r '.branch')"
  for id in $(printf '%s' "$e" | jq -r '.runs[]? | .id // empty'); do
    read_run "$1" "$id" || continue
    [ "$r_head" = "$msha" ] || continue
    [ "$r_status" = completed ] && continue
    api_s -X POST "repos/$1/actions/runs/$id/cancel" || true
  done
  delete_branch "$1" "$branch" || true
  entry_set "$2" '.state = $s | .why = $w | .ended = $now | .ended_by = $by' --arg s "$3" --arg w "$4" --argjson now "$now" --arg by "$5"
}
# The state of an entry's runs, read from GitHub: sets a_word (running, passed, failed, canceled or
# pending), a_run, a_url, a_since and a_job (a failed job's name).
runs_state(){   # runs_state <repo> <h>
  local e id worst=passed going=""
  e="$(entry_get "$2")"
  a_run=""; a_url=""; a_since=""; a_job=""
  # No run recorded is never a pass.
  [ "$(printf '%s' "$e" | jq '(.runs // []) | length')" -gt 0 ] || { a_word=pending; return 0; }
  for id in $(printf '%s' "$e" | jq -r '.runs[]? | .id // "none"'); do
    [ "$id" != none ] || { worst=pending; going=pending; continue; }
    read_run "$1" "$id" || { worst=pending; going=pending; continue; }
    a_run="$id"; a_url="$r_url"; a_since="$r_created"
    entry_set "$2" '(.runs[] | select(.id == ($id | tonumber))) |= (.status = $st | .conclusion = $c)' --arg id "$id" --arg st "$r_status" --arg c "$r_conclusion"
    if [ "$r_status" != completed ]; then [ "$worst" = passed ] && worst=running; going="${going:-running}"; continue; fi
    case "$r_conclusion" in
      success) ;;
      cancelled) [ "$worst" = failed ] || worst=canceled ;;
      *) worst=failed
         if api "repos/$1/actions/runs/$id/jobs?per_page=100"; then
           a_job="$(printf '%s' "$ans" | jq -r '[.jobs[]? | select(.conclusion == "failure" or .conclusion == "timed_out")] | .[0].name // "a job"' 2>/dev/null)"
         fi ;;
    esac
  done
  # Fewer runs than workflows (a dispatch not answered yet, or refused) is never a pass.
  [ "$worst" != passed ] || [ "$(printf '%s' "$e" | jq '((.runs // []) | length) < ((.workflows // []) | length)')" != true ] || worst=pending
  [ "$sub" != opening ] || [ -z "$going" ] || worst="$going"
  a_word="$worst"
  case "$a_word" in passed|failed|canceled) entry_set "$2" '.state = "concluded" | .result = $r' --arg r "$a_word" ;; esac
}
# Looks for, and if needed starts, the run of every workflow on the entry's commit.
dispatch_all(){   # dispatch_all <repo> <h>
  local e wf branch msha i id finds
  resent=""
  e="$(entry_get "$2")"; branch="$(printf '%s' "$e" | jq -r .branch)"; msha="$(printf '%s' "$e" | jq -r .merge_sha)"
  line_ref "$branch"
  f_skip="$(printf '%s' "$e" | jq -c '.spent // [] | map(select(type == "number"))' 2>/dev/null)"; [ -n "$f_skip" ] || f_skip='[]'
  # Never a run on a commit that is a pull request's head: only the merge commit the line made.
  [ "$msha" != "$h1" ] && [ "$msha" != "$h2" ] && is_sha "$msha" || die "refused to start a run on $msha, which is not a commit the merge line made."
  i=0
  for wf in $(printf '%s' "$e" | jq -r '.workflows[]'); do
    id="$(printf '%s' "$e" | jq -r --argjson i "$i" '.runs[$i].id // empty')"
    if [ -z "$id" ]; then
      find_run "$1" "$wf" "$branch" "$msha" || say_as "$sub" "unreadable api-error runs of $branch"
      if [ -z "$f_id" ] && [ "$(printf '%s' "$e" | jq -r --argjson i "$i" --argjson now "$now" --argjson stale "$DISPATCH_STALE" \
          '.runs[$i] | (.dispatched == true and (.at | type) == "number" and $now - .at >= $stale)')" = true ]; then
        entry_set "$2" '.runs |= .[:$i]' --argjson i "$i"; e="$(entry_get "$2")"; resent="${resent:+$resent,}$wf"
      fi
      if [ -z "$f_id" ] && [ "$(printf '%s' "$e" | jq -r --argjson i "$i" '.runs[$i].dispatched // false')" != true ]; then
        # Written before it is sent, so a kill between leaves a dispatch the next tick never sends
        # again and the sweep finds on the line's branch; one GitHub refuses is taken back out.
        entry_set "$2" '.runs[$i] = {workflow: $wf, id: null, dispatched: true, at: $now} | .state = "dispatched"' --argjson i "$i" --arg wf "$wf" --argjson now "$now"
        if ! api_s -X POST "repos/$1/actions/workflows/$wf/dispatches" -f "ref=$branch" -f "inputs[ahead]=true"; then
          entry_set "$2" '.runs |= .[:$i] | .state = (if $i == 0 then "merged" else "dispatched" end)' --argjson i "$i"
          say_as "$sub" "unreadable api-error dispatch of $wf on $branch ($st)"
        fi
        # Not named tries: api() counts GitHub's own tries in the global of that name.
        finds=0
        while [ -z "$f_id" ] && [ "$finds" -lt "$FIND_TRIES" ]; do
          [ "$FIND_WAIT" -eq 0 ] || sleep "$FIND_WAIT"
          finds=$((finds + 1))
          find_run "$1" "$wf" "$branch" "$msha" || break
        done
      fi
      [ -z "$f_id" ] || entry_set "$2" '.runs[$i] = {workflow: $wf, id: ($id | tonumber), dispatched: true} | .state = "dispatched"' --argjson i "$i" --arg wf "$wf" --arg id "$f_id"
    fi
    i=$((i + 1))
  done
}

cmd_tick(){
  local repo="" pr="" hpr="" ticket="" pid="" account="" h hold e why_prev="" restarts=0 facts verdict wf wsha rc standing
  now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
      --holder-pr) need_value "$1" $#; hpr="$2"; shift 2 ;;
      --ticket) need_value "$1" $#; ticket="$2"; shift 2 ;;
      --pid) need_value "$1" $#; pid="$2"; shift 2 ;;
      --account) need_value "$1" $#; account="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      *) die "tick: $1 is not an argument it takes." ;;
    esac
  done
  line_repo tick "$repo"
  for v in "$pr" "$hpr" "$ticket" "$pid" "$now"; do case "$v" in ''|*[!0-9]*) die "tick: --pr, --holder-pr, --ticket, --pid and --now must be whole numbers." ;; esac; done
  [ -z "$account" ] || [[ "$account" =~ ^[A-Za-z0-9_.-]+$ ]] || die "tick: --account must be a login."
  [ "$pr" != "$hpr" ] || die "tick: --pr and --holder-pr must be two pull requests."
  mktmp
  [ ! -e "$LINE_DIR/OFF" ] || say_as tick "off off-file"
  # A standing brake answers only once the switch is read, since the switch can turn the brake off.
  standing=""
  if brake_standing "$now"; then standing=1; fi
  read_switch "$repo" tick
  [ -z "$standing" ] || [ -n "$b_off" ] || say_as tick "off brake until=$b_until"
  # A helper merging as gh's active account may not know its login: it is the account gh answers as.
  if [ -z "$account" ]; then
    api user || say_as tick "unreadable api-error user"
    account="$(printf '%s' "$ans" | jq -r '.login // empty' 2>/dev/null)"
    [[ "$account" =~ ^[A-Za-z0-9_.-]+$ ]] || say_as tick "unreadable api-error user"
  fi
  printf '%s' "$sw" | jq -e --arg a "$account" '.accounts | index($a)' >/dev/null 2>&1 || say_as tick "off account-not-listed"
  default_branch "$repo" tick
  owner_type="$(printf '%s' "$repo_json" | jq -r '.owner.type // "unknown"' 2>/dev/null)"
  api "repos/$repo/git/ref/heads/$def" || say_as tick "unreadable api-error $def"
  tip="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
  is_sha "$tip" || say_as tick "unreadable api-error $def"
  read_pull "$repo" "$hpr" tick
  h1="$p_head"; p1="$p_repo $p_login $p_type $p_base $p_draft"; s1="$p_state"; n1_files="$p_files_n"
  read_pull "$repo" "$pr" tick
  h2="$p_head"
  # Only the merging account's own pull request is tested ahead: an update dismisses a teammate's
  # approval, so the time saved could not land.
  [ "$p_login" = "$account" ] || say_as tick "off not-own"
  [ "$s1 $p_state" = "open open" ] || say_as tick "off not-open"

  # The entry this pull request already has. Still for the same main and heads, it is reported; for
  # anything else (main moved outside the line, or either head moved) its run is canceled and its
  # branch deleted, and the tree is built again from the new main, at most MAX_RESTARTS times.
  h="$(entry_for_pr "$pr")"
  if [ -n "$h" ]; then
    e="$(entry_get "$h")"
    if [ "$(printf '%s' "$e" | jq -r '"\(.base) \(.prs[0].pr) \(.prs[0].head) \(.prs[1].head)"')" = "$tip $hpr $h1 $h2" ]; then
      entry_set "$h" '.holder = {pr: $pr, ticket: $t, pid: $p}' --argjson pr "$pr" --argjson t "$ticket" --argjson p "$pid"
      advance "$repo" "$h"
      return 0
    fi
    restarts="$(printf '%s' "$e" | jq -r '.restarts // 0')"
    if [ "$(printf '%s' "$e" | jq -r .base)" != "$tip" ]; then why_prev="outside-move:$tip"
    elif [ "$(printf '%s' "$e" | jq -r '.prs[0].pr')" != "$hpr" ]; then why_prev="new-holder:$hpr"
    elif [ "$(printf '%s' "$e" | jq -r '.prs[0].head')" != "$h1" ]; then why_prev="new-head-1:$h1"
    else why_prev="new-head-2:$h2"; fi
    cancel_entry "$repo" "$h" canceled "$why_prev" tick
    restarts=$((restarts + 1))
    [ "$restarts" -le "$MAX_RESTARTS" ] || say_as tick "off restarts-spent prev=$why_prev"
  else
    # A tick killed after canceling a moved tree and before writing the next one leaves no live
    # entry, so this wait's restarts and the reason are read back from the tree it canceled: the
    # newest of this pull request under this ticket and pid, when a move canceled it.
    e="$(all_entries | jq -c --argjson pr "$pr" --argjson t "$ticket" --argjson p "$pid" '
      [.[] | select(.prs[1].pr == $pr and .holder.ticket == $t and .holder.pid == $p)] | sort_by(.restarts // 0, .ended // 0) | last
      | select(.state == "canceled" and ((.why // "") | test("^(outside-move|new-holder|new-head-1|new-head-2):")))' 2>/dev/null)"
    if [ -n "$e" ]; then
      why_prev="$(printf '%s' "$e" | jq -r .why)"
      restarts=$(( $(printf '%s' "$e" | jq -r '.restarts // 0') + 1 ))
      [ "$restarts" -le "$MAX_RESTARTS" ] || say_as tick "off restarts-spent prev=$why_prev"
    fi
  fi

  # The holder's head must already hold main's tip: before its update there is nothing to test on.
  api "repos/$repo/compare/$tip...$h1" || say_as tick "unreadable api-error compare"
  [ "$(printf '%s' "$ans" | jq -r '.behind_by // "x"' 2>/dev/null)" = 0 ] || say_as tick "wait holder-behind"

  # Eligibility, judged by the one predicate (eligible), from facts read here.
  read_files "$repo" "$hpr" "$n1_files" tick
  read_files "$repo" "$pr" "$p_files_n" tick
  api "repos/$repo/rules/branches/$def" || say_as tick "unreadable api-error rules of $def"
  approval="$(printf '%s' "$ans" | jq -r 'if type == "array" then any(.[]; .type == "pull_request" and ((.parameters.required_approving_review_count // 0) > 0)) | tostring else error("x") end' 2>/dev/null)"
  case "$approval" in true|false) ;; *) say_as tick "unreadable api-error rules of $def" ;; esac
  closes_design "$repo" "$hpr" tick; d1="$dz"
  closes_design "$repo" "$pr" tick; d2="$dz"
  queue_facts "$repo" "$owner_type" "$account" tick "$h1" "$now"
  facts="$(jq -nc --arg repo "$repo" --arg def "$def" --argjson appr "$approval" --argjson q "$qf" --argjson pats "$(printf '%s' "$sw" | jq -c .reuse_inputs)" \
    --arg p1 "$p1" --rawfile f1 "$tmp/files-$hpr" --rawfile f2 "$tmp/files-$pr" --argjson d1 "$d1" --argjson d2 "$d2" \
    --argjson n1 "$hpr" --argjson n2 "$pr" --arg r2 "$p_repo" --arg t2 "$p_type" --arg b2 "$p_base" --argjson dr2 "$p_draft" '
    ($p1 | split(" ")) as $a
    | def lines: split("\n") | map(select(length > 0));
    {repo: $repo, default_branch: $def, approval_required: $appr, reuse_inputs: $pats, queue: $q,
     prs: [{number: $n1, head_repo: $a[0], author_is_bot: ($a[2] == "Bot"), base: $a[3], draft: ($a[4] == "true"),
            files: ($f1 | lines), closes_design_issue: $d1},
           {number: $n2, head_repo: $r2, author_is_bot: ($t2 == "Bot"), base: $b2, draft: $dr2, stacked: ($b2 != $def),
            files: ($f2 | lines), closes_design_issue: $d2, bypass_applies: true}]}')" || die "tick: could not build the eligibility facts."
  verdict="$(printf '%s' "$facts" | cmd_eligible)"
  case "$verdict" in "eligible: yes"*) ;; *) say_as tick "off ineligible ${verdict#eligible: no }" ;; esac

  # The workflows on main: their folder's hash names the tree, and each must declare the ahead input,
  # so no workflow the switch did not mean (a deploy) is ever started.
  api "repos/$repo/contents/.github?ref=$tip" || say_as tick "unreadable api-error workflows of $def"
  wsha="$(printf '%s' "$ans" | jq -r '[.[]? | select(.name == "workflows" and .type == "dir") | .sha] | if length == 1 then .[0] else empty end' 2>/dev/null)"
  is_sha "$wsha" || say_as tick "unreadable api-error workflows of $def"
  for wf in $wfs; do
    api "repos/$repo/contents/.github/workflows/$wf?ref=$tip" -H "Accept: application/vnd.github.raw" || say_as tick "off undeclared $wf"
    printf '%s\n' "$ans" > "$tmp/wf"
    declares_ahead "$tmp/wf" || say_as tick "off undeclared $wf"
  done
  if [ -z "$b_off" ]; then
    brake_judge "$now" "$wsha"; rc=$?
    case "$rc" in
      0) say_as tick "off brake-tripped until=$b_until net=$b_net merges=$b_merges tolerance=$b_tol" ;;
      2) say_as tick "off brake-unreadable the ledger or the merge record under $line_dir could not be read" ;;
      3) say_as tick "off brake-unpriced entries=$b_unpriced" ;;
    esac
  fi

  # The tree's name: the base, the ordered pull requests and heads, and the workflows, so a retry, a
  # restart or the other Mac building the same tree arrive at the same branch.
  h="$(printf '%s %s@%s %s@%s %s %s' "$tip" "$hpr" "$h1" "$pr" "$h2" "$(printf '%s' "$wfs" | paste -sd , -)" "$wsha" | sha256_of)"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || die "tick: could not hash the tree's name."
  hold="$(jq -nc --argjson pr "$pr" --argjson t "$ticket" --argjson p "$pid" '{pr: $pr, ticket: $t, pid: $p}')"
  if [ -f "$(entry_file "$h")" ]; then
    # The same tree again. One that ended without a conflict or a refusal is started over; one that
    # conflicted or was refused gives the same answer without building again.
    case "$(entry_get "$h" | jq -r .state)" in
      conflict) say_as tick "conflict branch=merge-line/${h:0:16}" ;;
      declined) say_as tick "off $(entry_get "$h" | jq -r '.why // "declined"')" ;;
      canceled|cleaned)
        # Who ended it, why and when go with it, or a later cancel by another reads as theirs.
        entry_set "$h" '.state = "planned" | .merge_sha = null | .runs = [] | .consumer = null | .cost = {} | .restarts = $r | .created = $now | del(.ended_by, .why, .ended)' --argjson r "$restarts" --argjson now "$now" ;;
    esac
    entry_set "$h" '.holder = $hold' --argjson hold "$hold"
  else
    entry_put "$h" "$(jq -nc --arg h "$h" --arg b "merge-line/${h:0:16}" --arg repo "$repo" --arg base "$tip" \
      --argjson n1 "$hpr" --arg h1 "$h1" --argjson n2 "$pr" --arg h2 "$h2" --arg wfs "$wfs" --arg wsha "$wsha" \
      --argjson hold "$hold" --argjson now "$now" --argjson r "$restarts" --arg prev "$why_prev" '
      {v: 1, h: $h, branch: $b, repo: $repo, base: $base, prs: [{pr: $n1, head: $h1}, {pr: $n2, head: $h2}],
       workflows: ($wfs | split("\n") | map(select(length > 0))), workflows_sha: $wsha, holder: $hold,
       state: "planned", created: $now, restarts: $r, prev: (if $prev == "" then null else $prev end),
       merge_sha: null, runs: [], consumer: null, merged: null, cost: {}}')"
  fi
  advance "$repo" "$h"
}

o_made=""
opening_commit(){
  local tree
  o_made=""
  api "repos/$1/compare/$h1...$h2" || say_as "$sub" "unreadable api-error comparing the base's tip with the head"
  case "$(printf '%s' "$ans" | jq -r --arg b "$h1" '
      if (.merge_base_commit.sha | type) != "string" or (.behind_by | type) != "number" or (.ahead_by | type) != "number" then "unread"
      elif .merge_base_commit.sha == $b and .behind_by == 0 and .ahead_by > 0 then "holds"
      else "apart" end' 2>/dev/null)" in
    holds) ;;
    apart) return 0 ;;
    *) say_as "$sub" "unreadable api-error comparing the base's tip with the head" ;;
  esac
  api "repos/$1/git/commits/$h2" || say_as "$sub" "unreadable api-error the tree of $h2"
  tree="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
  is_sha "$tree" || say_as "$sub" "unreadable api-error the tree of $h2"
  api_s -X POST "repos/$1/git/commits" -f "message=$(printf '%s' "$2" | jq -r .message)" -f "tree=$tree" -f "parents[]=$h1" -f "parents[]=$h2" \
    || say_as "$sub" "unreadable api-error making the commit of the base's tip and the head ($st)"
  o_made="$(printf '%s' "$ans" | jq -r --arg t "$tree" --arg a "$h1" --arg b "$h2" \
    'if .tree.sha == $t and ([.parents[]?.sha] == [$a, $b]) then (.sha // "") else "" end' 2>/dev/null)"
  is_sha "$o_made" && [ "$o_made" != "$h1" ] && [ "$o_made" != "$h2" ] || say_as "$sub" "unreadable api-error the commit made of the base's tip and the head"
}
advance(){   # advance <repo> <h>
  local e state branch got parents each
  e="$(entry_get "$2")"
  state="$(printf '%s' "$e" | jq -r .state)"; branch="$(printf '%s' "$e" | jq -r .branch)"
  h1="$(printf '%s' "$e" | jq -r '.prs[0].head')"; h2="$(printf '%s' "$e" | jq -r '.prs[1].head')"
  line_ref "$branch"
  if [ "$state" = planned ]; then
    o_made=""
    [ "$sub" != opening ] || opening_commit "$1" "$e"
    if api_s -X POST "repos/$1/git/refs" -f "ref=refs/heads/$branch" -f "sha=${o_made:-$h1}"; then
      if [ -n "$o_made" ]; then entry_set "$2" '.state = "merged" | .merge_sha = $m' --arg m "$o_made"
      else entry_set "$2" '.state = "ref-created"'; fi
    elif [ "$st" = 422 ]; then
      # Already there: adopted only when it is this tree's, at the holder's head or at the merge.
      api "repos/$1/git/ref/heads/$branch" || say_as "$sub" "unreadable api-error $branch"
      got="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
      if [ "$got" = "$h1" ]; then entry_set "$2" '.state = "ref-created"'
      else
        api "repos/$1/git/commits/$got" || say_as "$sub" "unreadable api-error $branch"
        parents="$(printf '%s' "$ans" | jq -r '[.parents[]?.sha] | join(" ")' 2>/dev/null)"
        [ "$parents" = "$h1 $h2" ] || { entry_set "$2" '.state = "declined" | .why = "branch-taken"'; say_as "$sub" "off branch-taken $branch"; }
        entry_set "$2" '.state = "merged" | .merge_sha = $m' --arg m "$got"
      fi
    else
      say_as "$sub" "unreadable api-error creating $branch ($st)"
    fi
    e="$(entry_get "$2")"; state="$(printf '%s' "$e" | jq -r .state)"
  fi
  if [ "$state" = ref-created ]; then
    if api_s -X POST "repos/$1/merges" -f "base=$branch" -f "head=$h2" -f "commit_message=$(printf '%s' "$e" | jq -r '.message // "merge-line: #\(.prs[1].pr) on #\(.prs[0].pr)"')"; then
      got="$(printf '%s' "$ans" | jq -r '.sha // empty' 2>/dev/null)"
      parents="$(printf '%s' "$ans" | jq -r '[.parents[]?.sha] | join(" ")' 2>/dev/null)"
      if [ -z "$got" ]; then
        # 204: the base already holds the head. A branch that has moved off the holder's head holds a
        # merge an earlier try made before it could record it, adopted when it is this tree's; one
        # still at the holder's head means the holder already holds the second head.
        api "repos/$1/git/ref/heads/$branch" || say_as "$sub" "unreadable api-error $branch"
        got="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
        [ -n "$got" ] || say_as "$sub" "unreadable api-error $branch"
        if [ "$got" = "$h1" ]; then
          delete_branch "$1" "$branch" || true
          entry_set "$2" '.state = "declined" | .why = "nothing-to-merge"'
          say_as "$sub" "off nothing-to-merge"
        fi
        api "repos/$1/git/commits/$got" || say_as "$sub" "unreadable api-error $branch"
        parents="$(printf '%s' "$ans" | jq -r '[.parents[]?.sha] | join(" ")' 2>/dev/null)"
      fi
      # Exactly two parents, the line so far first: a CI that reads the change from the first parent
      # reads only the second pull request's change.
      if [ "$parents" != "$h1 $h2" ]; then
        delete_branch "$1" "$branch" || true
        entry_set "$2" '.state = "declined" | .why = "not-two-parents"'
        say_as "$sub" "off not-two-parents"
      fi
      entry_set "$2" '.state = "merged" | .merge_sha = $m' --arg m "$got"
    elif [ "$st" = 409 ]; then
      delete_branch "$1" "$branch" || true
      entry_set "$2" '.state = "conflict" | .why = "conflict"'
      say_as "$sub" "conflict branch=$branch"
    else
      say_as "$sub" "unreadable api-error merging into $branch ($st)"
    fi
    e="$(entry_get "$2")"; state="$(printf '%s' "$e" | jq -r .state)"
  fi
  if [ "$state" = merged ] || [ "$state" = dispatched ]; then
    dispatch_all "$1" "$2"
  fi
  runs_state "$1" "$2"
  e="$(entry_get "$2")"
  each=""
  if [ "$sub" = opening ]; then
    each=" runs=$(printf '%s' "$e" | jq -r '[.runs[]? | "\(.workflow)=\(.id // "none")=\(if .status == "completed" then (.conclusion // "none") else (.status // "pending") end)"] | join(",")' 2>/dev/null)"
    if [ "$a_word" = passed ] && delete_branch "$1" "$branch"; then
      entry_set "$2" '.state = "cleaned" | .cleaned = $now' --argjson now "$now"
    fi
  fi
  case "$a_word" in
    pending) say_as "$sub" "started branch=$branch run=pending prev=$(printf '%s' "$e" | jq -r '.prev // "none"')${resent:+ resent=$resent}$each" ;;
    running) say_as "$sub" "running run=$a_run since=$a_since url=$a_url prev=$(printf '%s' "$e" | jq -r '.prev // "none"')${resent:+ resent=$resent}$each" ;;
    passed) say_as "$sub" "passed run=$a_run url=$a_url$each" ;;
    canceled) say_as "$sub" "canceled run=$a_run url=$a_url$each" ;;
    failed) printf '%s: failed run=%s url=%s%s calls=%s job=%s\n' "$sub" "$a_run" "$a_url" "$each" "$calls" "${a_job//$'\n'/ }"; exit 0 ;;
  esac
}

cmd_opening(){
  local repo="" base="" head="" wflist="" pid="" h e tip wf wfs v branch got
  now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --base) need_value "$1" $#; base="$2"; shift 2 ;;
      --head) need_value "$1" $#; head="$2"; shift 2 ;;
      --workflows) need_value "$1" $#; wflist="$2"; shift 2 ;;
      --pid) need_value "$1" $#; pid="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      *) die "opening: $1 is not an argument it takes." ;;
    esac
  done
  line_repo opening "$repo"
  for v in "$pid" "$now"; do case "$v" in ''|*[!0-9]*) die "opening: --pid and --now must be whole numbers." ;; esac; done
  is_sha "$head" || die "opening: --head must be a whole commit id."
  [[ "$base" =~ ^[A-Za-z0-9_./-]+$ ]] && [[ "$base" != *..* ]] && [[ "$base" != merge-line/* ]] || die "opening: --base must be a branch's name, and never one under merge-line/."
  wfs="$(printf '%s' "$wflist" | tr ',' '\n' | grep . | sort -u)"
  [ -n "$wfs" ] || die "opening: --workflows must name at least one workflow file."
  for wf in $wfs; do [[ "$wf" =~ ^[A-Za-z0-9_.-]+\.ya?ml$ ]] || die "opening: --workflows must be workflow file names, and $wf is not one."; done
  mktmp
  [ ! -e "$LINE_DIR/OFF" ] || say_as opening "off off-file"
  ledger=opening
  h="$(all_entries | jq -r --arg repo "$repo" --arg base "$base" --arg head "$head" --arg w "$(printf '%s' "$wfs" | paste -sd , -)" --argjson live "$LIVE_STATES" \
    '[.[] | select(.repo == $repo and .base_ref == $base and .prs[1].head == $head and (.workflows | join(",")) == $w and (.state as $s | $live | index($s)))] | sort_by(.created) | last | .h // empty' 2>/dev/null)"
  if [ -n "$h" ]; then
    e="$(entry_get "$h")"
    if [ "$(printf '%s' "$e" | jq -r '.state == "concluded" and .result != "passed"')" = true ]; then
      branch="$(printf '%s' "$e" | jq -r .branch)"; line_ref "$branch"
      got=""
      if api_s "repos/$repo/git/ref/heads/$branch"; then got="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
      elif [ "$st" != 404 ]; then say_as opening "unreadable api-error $branch ($st)"; fi
      if [ "$got" != "$(printf '%s' "$e" | jq -r '.merge_sha // ""')" ]; then
        entry_set "$h" '.state = "cleaned" | .why = "branch-gone" | .cleaned = $now' --argjson now "$now"
        h=""
      elif [ "$(printf '%s' "$e" | jq -r '(.spent // []) as $s | any(.runs[]?; (.id | type) == "number" and (.id as $i | $s | index($i)) != null)')" = true ]; then
        entry_set "$h" '.runs = [] | .result = null | .state = "merged"'
      fi
    fi
  fi
  if [ -n "$h" ]; then
    entry_set "$h" '.holder = {pr: 0, ticket: null, pid: $p}' --argjson p "$pid"
    advance "$repo" "$h"
    return 0
  fi
  api "repos/$repo/git/ref/heads/$base" || say_unreadable opening "api-error $base"
  tip="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
  is_sha "$tip" || say_unreadable opening "api-error $base"
  h="$(printf 'opening %s %s %s %s' "$base" "$tip" "$head" "$(printf '%s' "$wfs" | paste -sd , -)" | sha256_of)"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || die "opening: could not hash the tree's name."
  if [ -f "$(entry_file "$h")" ]; then
    case "$(entry_get "$h" | jq -r .state)" in
      conflict) say_as opening "conflict branch=merge-line/${h:0:16}" ;;
      declined) say_as opening "off $(entry_get "$h" | jq -r '.why // "declined"')" ;;
    esac
    entry_set "$h" '.state = "planned" | .merge_sha = null | .runs = [] | .result = null | .created = $now | .holder = {pr: 0, ticket: null, pid: $p} | del(.ended_by, .why, .ended, .cleaned)' --argjson now "$now" --argjson p "$pid"
  else
    entry_put "$h" "$(jq -nc --arg h "$h" --arg b "merge-line/${h:0:16}" --arg repo "$repo" --arg base "$tip" --arg ref "$base" --arg head "$head" \
      --arg wfs "$wfs" --argjson p "$pid" --argjson now "$now" '
      {v: 1, kind: "opening", h: $h, branch: $b, repo: $repo, base: $base, base_ref: $ref, prs: [{pr: 0, head: $base}, {pr: 0, head: $head}],
       message: "merge-line: \($head[0:7]) on \($ref), before its pull request opens",
       workflows: ($wfs | split("\n") | map(select(length > 0))), workflows_sha: null, holder: {pr: 0, ticket: null, pid: $p},
       state: "planned", created: $now, restarts: 0, prev: null, merge_sha: null, runs: [], consumer: null, merged: null, cost: {}}')"
  fi
  advance "$repo" "$h"
}

cmd_declares_ahead(){
  local f said=""
  [ $# -gt 0 ] || die "declares-ahead: name at least one workflow file with --file."
  while [ $# -gt 0 ]; do
    case "$1" in
      --file) need_value "$1" $#; f="$2"; shift 2 ;;
      *) die "declares-ahead: $1 is not an argument it takes." ;;
    esac
    [ -f "$f" ] && [ -r "$f" ] || die "declares-ahead: $f is not a file it can read."
    if declares_ahead "$f"; then said="${said:+$said }${f##*/}=yes"; else said="${said:+$said }${f##*/}=no"; fi
  done
  say_as declares-ahead "$said"
}

# How long the repository's recent ahead runs took, each from created to last updated, so a wait for
# a runner counts as it does in elapsed: the longest of the last 30 that passed on their first
# attempt on a branch under merge-line/, over the workflows the entry names. A re-run is left out,
# since it can finish hours after it was created. Read once a tree and kept in its entry, but never
# kept while unread. Sets a_took to seconds, none when no such run is listed, or unread.
ahead_took(){   # ahead_took <repo> <h>
  local e wf t longest=""
  e="$(entry_get "$2")"
  a_took="$(printf '%s' "$e" | jq -r '.took // empty' 2>/dev/null)"
  case "$a_took" in none|[0-9]*) return 0 ;; esac
  for wf in $(printf '%s' "$e" | jq -r '.workflows[]?'); do
    api "repos/$1/actions/workflows/$wf/runs?event=workflow_dispatch&status=success&per_page=30" || { a_took=unread; return 0; }
    t="$(printf '%s' "$ans" | jq -r 'if (.workflow_runs | type) != "array" then error("no list of runs") else
      [.workflow_runs[] | select(((.head_branch // "") | startswith("merge-line/")) and ((.run_attempt // 1) == 1)
        and ((.created_at | type) == "string") and ((.updated_at | type) == "string"))
        | (.updated_at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) - (.created_at | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)]
      | max // "none" end' 2>/dev/null)" || { a_took=unread; return 0; }
    case "$t" in
      none) ;;
      ''|*[!0-9]*) a_took=unread; return 0 ;;
      *) { [ -n "$longest" ] && [ "$longest" -ge "$t" ]; } || longest="$t" ;;
    esac
  done
  a_took="${longest:-none}"
  entry_set "$2" '.took = $t' --arg t "$a_took"
}
# Whether the tree the update will make has a reuse record: a live artifact named green-tree-<tree>,
# the name tools/ci-reuse-green-tree.sh looks one up by, whichever run uploaded it (the ahead run
# itself, or in some repositories a workflow of its own that runs once the ahead run has ended). That
# tree is the merge commit the line made, as at-turn has found main to be as predicted. Sets a_rec to
# yes, no or unread, and a_tree to the tree or none.
record_state(){   # record_state <repo> <h>
  local msha
  a_rec=unread; a_tree=none
  msha="$(entry_get "$2" | jq -r '.merge_sha // ""' 2>/dev/null)"
  is_sha "$msha" || return 0
  api "repos/$1/git/commits/$msha" || return 0
  a_tree="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
  is_sha "$a_tree" || { a_tree=none; return 0; }
  api "repos/$1/actions/artifacts?name=green-tree-$a_tree&per_page=20" || return 0
  a_rec="$(printf '%s' "$ans" | jq -r --arg n "green-tree-$a_tree" \
    'if (.artifacts | type) != "array" then "unread" elif any(.artifacts[]; .name == $n and .expired == false) then "yes" else "no" end' 2>/dev/null)"
  case "$a_rec" in yes|no) ;; *) a_rec=unread ;; esac
}
cmd_at_turn(){
  local repo="" pr="" h e t_tip t_h1 head
  now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      *) die "at-turn: $1 is not an argument it takes." ;;
    esac
  done
  line_repo at-turn "$repo"
  for v in "$pr" "$now"; do case "$v" in ''|*[!0-9]*) die "at-turn: --pr and --now must be whole numbers." ;; esac; done
  mktmp
  h="$(entry_for_pr "$pr")"
  if [ -z "$h" ]; then
    # An at-turn killed after its cancel was written and before it answered left the tree ended, so
    # no live entry is found: the cancel it recorded is the answer, while that tree is still the
    # pull request's newest, so an older wait's cancel never answers for this one.
    e="$(all_entries | jq -r --argjson pr "$pr" '[.[] | select(.prs[1].pr == $pr)] | sort_by(.created) | last
      | select(. != null and (.state == "canceled" or .state == "cleaned") and .ended_by == "at-turn" and .consumer == null) | .why // empty' 2>/dev/null)"
    case "$e" in
      '') say_as at-turn none ;;
      *:*) say_as at-turn "canceled ${e%%:*} sha=${e#*:}" ;;
      *) say_as at-turn "canceled $e" ;;
    esac
  fi
  e="$(entry_get "$h")"
  h1="$(printf '%s' "$e" | jq -r '.prs[0].head')"; h2="$(printf '%s' "$e" | jq -r '.prs[1].head')"
  default_branch "$repo" at-turn
  api "repos/$repo/git/ref/heads/$def" || say_as at-turn "unreadable api-error $def"
  tip="$(printf '%s' "$ans" | jq -r '.object.sha // empty' 2>/dev/null)"
  api "repos/$repo/git/commits/$tip" || say_as at-turn "unreadable api-error $def"
  t_tip="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
  api "repos/$repo/git/commits/$h1" || say_as at-turn "unreadable api-error holder head"
  t_h1="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
  api "repos/$repo/pulls/$pr" || say_as at-turn "unreadable api-error pull request $pr"
  head="$(printf '%s' "$ans" | jq -r '.head.sha // empty' 2>/dev/null)"
  is_sha "$tip" && is_sha "$head" && [ -n "$t_tip" ] && [ -n "$t_h1" ] || say_as at-turn "unreadable api-error trees"
  if [ "$head" != "$h2" ]; then cancel_entry "$repo" "$h" canceled "new-head-2:$head" at-turn; say_as at-turn "canceled new-head-2 sha=$head"; fi
  # Main as predicted is the holder's squash: its tree is exactly the holder's head's tree. Main still
  # at the tip the tree was built on means nothing merged: the holder stopped without merging.
  if [ "$t_tip" != "$t_h1" ]; then
    if [ "$tip" = "$(printf '%s' "$e" | jq -r .base)" ]; then
      cancel_entry "$repo" "$h" canceled "holder-not-merged:$tip" at-turn; say_as at-turn "canceled holder-not-merged sha=$tip"
    fi
    cancel_entry "$repo" "$h" canceled "outside-move:$tip" at-turn; say_as at-turn "canceled outside-move sha=$tip"
  fi
  entry_set "$h" '.squash = $t' --arg t "$tip"
  runs_state "$repo" "$h"
  case "$a_word" in
    passed) record_state "$repo" "$h"; say_as at-turn "passed run=$a_run url=$a_url sha=$tip record=$a_rec tree=$a_tree" ;;
    running) ahead_took "$repo" "$h"; say_as at-turn "running run=$a_run elapsed=$(( now - ${a_since:-$now} )) took=$a_took url=$a_url" ;;
    failed) printf 'at-turn: failed run=%s url=%s calls=%s job=%s\n' "$a_run" "$a_url" "$calls" "${a_job//$'\n'/ }"; exit 0 ;;
    canceled) say_as at-turn "canceled run-canceled" ;;
    *) cancel_entry "$repo" "$h" canceled "no-run" at-turn; say_as at-turn "canceled no-run" ;;
  esac
}

# price_of <repo> <ids, comma separated>: sets priced to the Linux minutes those runs billed, by the
# one price rule run as a child, or empty when they cannot be priced. It answers in priced, never on
# stdout, because it also adds the child's calls to calls, which a command substitution would drop.
price_of(){
  local out c
  priced=""
  [ -n "$2" ] || { priced=0; return 0; }
  out="$(bash "${BASH_SOURCE[0]}" price-runs --repo "$1" --runs "$2" 2>/dev/null)" || return 0
  c="$(field "$out" calls)"; case "$c" in ''|*[!0-9]*) ;; *) calls=$((calls + c)) ;; esac
  case "$out" in "price-runs: billed="*) priced="$(field "$out" billed)" ;; esac
}
# Which run, if any, the checks of the runs named say they stood on: sets reused to its id, or empty.
# With none, it sets observed to the runs an observe mode line names as the ones its jobs would have
# stood on (lib/reuse-outcome.sh), each id between commas, and reuse_off to 1 when a log says reuse is
# switched off there. It answers in those, never on stdout, so the calls it makes stay counted in calls.
reused_from(){   # reused_from <repo> <run ids, one a line>
  local id jid
  reused=""; observed=","; reuse_off=""
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    api "repos/$1/actions/runs/$id/jobs?per_page=100" || return 1
    # A job skipped, or canceled before its first step, never ran, so GitHub keeps no log for it
    # and answers 404 for it however often it is asked, so it is left out rather than read as a fault.
    for jid in $(printf '%s' "$ans" | jq -r '.jobs[]? | select((.conclusion == "skipped"
        or (.conclusion == "cancelled" and ((.steps // []) | length) == 0)) | not) | .id' 2>/dev/null); do
      api "repos/$1/actions/jobs/$jid/logs" || return 1
      if [[ "$ans" =~ $REUSE_OUTCOME_RE ]]; then reused="${BASH_REMATCH[3]}"; observed=","; reuse_off=""; return 0; fi
      if [[ "$ans" =~ $REUSE_OBSERVED_RE ]]; then observed="$observed${BASH_REMATCH[3]},"; reuse_off=1
      elif [[ "$ans" =~ $REUSE_OFF_RE ]]; then reuse_off=1; fi
    done
  done <<< "$2"
  return 0
}

cmd_after_update(){
  local repo="" pr="" head="" h e runs ids outcome from t_head t_ahead ahead_ids c_ahead c_cons msha off="" v
  now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --pr) need_value "$1" $#; pr="$2"; shift 2 ;;
      --head) need_value "$1" $#; head="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      *) die "after-update: $1 is not an argument it takes." ;;
    esac
  done
  line_repo after-update "$repo"
  for v in "$pr" "$now"; do case "$v" in ''|*[!0-9]*) die "after-update: --pr and --now must be whole numbers." ;; esac; done
  is_sha "$head" || die "after-update: --head must be a commit, 40 hex characters."
  mktmp
  load_reuse_re
  h="$(entry_for_pr "$pr")"
  if [ -z "$h" ]; then
    # An after-update killed after writing the outcome and before answering left the tree consumed
    # by this head, so no unconsumed entry is found: the outcome it wrote is the answer.
    e="$(all_entries | jq -c --argjson pr "$pr" --arg head "$head" '[.[] | select(.prs[1].pr == $pr and .consumer.head == $head
      and (.consumer.outcome | type) == "string")] | sort_by(.created) | last | select(. != null)' 2>/dev/null)"
    [ -n "$e" ] || say_as after-update none
    after_said "$(printf '%s' "$e" | jq -r .consumer.outcome)" "$(printf '%s' "$e" | jq -r '[.runs[]? | .id // empty] | map(tostring) | join(",")')" \
      "$(printf '%s' "$e" | jq -r '.cost.ahead // ""')" "$(printf '%s' "$e" | jq -r '.cost.consumer // ""')" "$(printf '%s' "$e" | jq -r 'if .consumer.reuse == "off" then "off" else "" end')"
  fi
  e="$(entry_get "$h")"
  msha="$(printf '%s' "$e" | jq -r '.merge_sha // ""')"
  api "repos/$repo/actions/runs?head_sha=$head&event=pull_request&per_page=30" || say_as after-update "unreadable api-error runs of the head"
  runs="$(printf '%s' "$ans" | jq -c --argjson wfs "$(printf '%s' "$e" | jq -c '.workflows | map(".github/workflows/" + .)')" \
    '[.workflow_runs[]? | select(.path as $p | $wfs | index($p))]' 2>/dev/null)" || say_as after-update "unreadable api-error runs of the head"
  [ "$(printf '%s' "$runs" | jq 'length')" -gt 0 ] || say_as after-update "waiting no-run"
  [ "$(printf '%s' "$runs" | jq '[.[] | select(.status != "completed")] | length')" -eq 0 ] || say_as after-update "waiting running"
  ids="$(printf '%s' "$runs" | jq -r '.[].id')"
  runs_state "$repo" "$h"
  ahead_ids="$(entry_get "$h" | jq -r '[.runs[]? | .id // empty] | map(tostring) | join(",")')"
  if [ "$a_word" != passed ]; then
    outcome="wasted-$a_word"
  else
    api "repos/$repo/git/commits/$head" || say_as after-update "unreadable api-error trees"
    t_head="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
    api "repos/$repo/git/commits/$msha" || say_as after-update "unreadable api-error trees"
    t_ahead="$(printf '%s' "$ans" | jq -r '.tree.sha // empty' 2>/dev/null)"
    [ -n "$t_head" ] && [ -n "$t_ahead" ] || say_as after-update "unreadable api-error trees"
    if [ "$t_head" != "$t_ahead" ]; then outcome=miss-tree
    else
      reused_from "$repo" "$ids" || say_as after-update "unreadable api-error logs of the head's checks"
      from="$reused"; off="$reuse_off"
      if [ -z "$from" ]; then
        # Reuse switched off runs every job whatever the tree, so a run in full there is a fault only
        # when its log does not name an ahead run as the one it would have stood on.
        outcome=full-despite-match
        for v in ${ahead_ids//,/ }; do [[ "$observed" != *",$v,"* ]] || outcome=observed-match; done
      elif [[ ",$ahead_ids," == *",$from,"* ]]; then outcome=hit
      else outcome=reused-other; fi
    fi
  fi
  # What the line spent, by the one price rule: the ahead runs and the real head's runs, in Linux
  # minutes. Either one unpriced is left out, and the brake counts the entry as unpriced, never as 0.
  price_of "$repo" "$ahead_ids"; c_ahead="$priced"
  price_of "$repo" "$(printf '%s' "$ids" | paste -sd , -)"; c_cons="$priced"
  entry_set "$h" '.consumer = ({head: $head, outcome: $o, runs: ($ids | split("\n") | map(select(length > 0) | tonumber)), at: $now}
      + (if $off == "" then {} else {reuse: "off"} end))
    | .cost.ahead = (if $ca == "" then null else ($ca | tonumber) end) | .cost.consumer = (if $cc == "" then null else ($cc | tonumber) end)' \
    --arg head "$head" --arg o "$outcome" --arg ids "$ids" --argjson now "$now" --arg ca "$c_ahead" --arg cc "$c_cons" --arg off "$off"
  after_said "$outcome" "$ahead_ids" "$c_ahead" "$c_cons" "$off"
}
# after_said <outcome> <ahead run ids, comma separated> <their minutes> <the real head's minutes>
# <anything when the head's log said reuse is switched off>: after-update's answer, either price
# empty when unpriced. On a hit the real head skipped what the ahead runs ran, so the net is less
# that saving; with either price unknown it is unmeasured.
after_said(){
  local net
  if [ -n "$3" ] && [ -n "$4" ]; then
    net="$(awk -v a="$3" -v c="$4" -v hit="$([ "$1" = hit ] && echo 1 || echo 0)" 'BEGIN { d = a - c; if (d < 0) d = 0; n = hit ? a - d : a; printf "%.2f", n }')"
  else net=unmeasured; fi
  say_as after-update "$1 run=${2%%,*} net=$net${5:+ reuse=off}"
}

# What a push to main that has finished cost the line after a hit (<outcome>): sets pc to 0 when it
# stood on a run, its Linux minutes when it ran in full, or empty when its logs or price cannot be read.
push_cost(){   # push_cost <repo> <outcome> <the push runs, a JSON list>
  pc=0
  [ "$2" = hit ] || return 0
  if reused_from "$1" "$(printf '%s' "$3" | jq -r '.[].id')"; then
    [ -n "$reused" ] || { price_of "$1" "$(printf '%s' "$3" | jq -r '[.[].id] | map(tostring) | join(",")')"; pc="$priced"; }
  else pc=""; fi
}
# Every entry of this repository with a price written as unreadable (null) is priced again once its
# runs have ended, so a brief fault does not keep the brake off for its whole window: sets repriced
# and still_unpriced.
reprice_all(){   # reprice_all <repo>
  local h e k ids id ended pushes
  repriced=0; still_unpriced=0
  for h in $(all_entries | jq -r --arg r "$1" '.[] | select(.repo == $r and ((.cost // {}) | to_entries | any(.value == null and (.key == "ahead" or .key == "consumer" or .key == "main_push")))) | .h' 2>/dev/null); do
    for k in ahead consumer main_push; do
      e="$(entry_get "$h")"
      [ "$(printf '%s' "$e" | jq -r --arg k "$k" '(.cost // {}) | has($k) and .[$k] == null')" = true ] || continue
      if [ "$k" = main_push ]; then
        pushes=""
        api "repos/$1/actions/runs?head_sha=$(printf '%s' "$e" | jq -r '.merged.sha // ""')&event=push&per_page=10" \
          && pushes="$(printf '%s' "$ans" | jq -c '[.workflow_runs[]?]' 2>/dev/null)"
        pc=""
        [ -z "$pushes" ] || push_cost "$1" "$(printf '%s' "$e" | jq -r '.consumer.outcome // ""')" "$pushes"
        priced="$pc"
      else
        if [ "$k" = ahead ]; then ids="$(printf '%s' "$e" | jq -r '.runs[]? | .id // empty')"
        else ids="$(printf '%s' "$e" | jq -r '.consumer.runs[]? // empty')"; fi
        ended=1
        for id in $ids; do read_run "$1" "$id" && [ "$r_status" = completed ] || { ended=""; break; }; done
        priced=""
        [ -z "$ended" ] || price_of "$1" "$(printf '%s' "$ids" | paste -sd , -)"
      fi
      if [ -n "$priced" ]; then
        entry_set "$h" '.cost[$k] = ($c | tonumber)' --arg k "$k" --arg c "$priced"; repriced=$((repriced + 1))
      else
        still_unpriced=$((still_unpriced + 1))
      fi
    done
  done
}

# THE SWEEP, at every helper start: each ledger entry whose holder is gone has its run canceled and,
# once nothing can read it again, its branch deleted, by exact name; a branch under merge-line/ with
# no entry here is deleted by age only.
holder_alive(){   # holder_alive <entry json> <turn dir or empty>
  local pid tk f
  pid="$(printf '%s' "$1" | jq -r '.holder.pid // empty')"; tk="$(printf '%s' "$1" | jq -r '.holder.ticket // empty')"
  [ -n "$pid" ] || return 1
  # shellcheck source=pid-lock.sh
  declare -F pid_running >/dev/null || . "$LIB_DIR/pid-lock.sh" 2>/dev/null
  declare -F pid_running >/dev/null || return 0
  pid_running "$pid"; [ $? -ne 1 ] || return 1
  if [ -n "$2" ] && [ -n "$tk" ]; then
    f="$2/$tk"
    [ -f "$f" ] && grep -qx "pid $pid" "$f" 2>/dev/null || return 1
  fi
  return 0
}
cmd_sweep(){
  local repo="" turn_dir="" orphan="" keep="" ans n refs entries h e state branch msha runs id deleted=0 canceled=0 kept=0 orphans=0 unread=0 uncanceled=0 cons merged at pushes c live ids said gone_now="" rst only="" lh opening_entries mine sent seen ended
  now=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) need_value "$1" $#; repo="$2"; shift 2 ;;
      --now) need_value "$1" $#; now="$2"; shift 2 ;;
      --turn-dir) need_value "$1" $#; turn_dir="$2"; shift 2 ;;
      --orphan-age) need_value "$1" $#; orphan="$2"; shift 2 ;;
      --retention) need_value "$1" $#; keep="$2"; shift 2 ;;
      --only) need_value "$1" $#; only="$2"; shift 2 ;;
      *) die "sweep: $1 is not an argument it takes." ;;
    esac
  done
  line_repo sweep "$repo"
  for v in "$now" "$orphan" "$keep"; do case "$v" in ''|*[!0-9]*) die "sweep: --now, --orphan-age and --retention must be whole numbers of seconds." ;; esac; done
  [ -z "$only" ] || [ "$only" = opening ] || die "sweep: --only takes opening and nothing else."
  mktmp
  if [ -n "$only" ]; then
    unsaid_name=sweep-unsaid-opening
    [ ! -e "$LINE_DIR/OFF" ] || say_as sweep "off off-file"
  fi
  load_reuse_re
  refs='[]'; entries='[]'; repriced=0; still_unpriced=0
  if [ -z "$only" ]; then
    calls=$((calls + 1))
    ans="$(gh api "repos/$repo/git/matching-refs/heads/merge-line/?per_page=100" 2>/dev/null)" || say_unreadable sweep api-error
    refs="$(printf '%s' "$ans" | jq -c '
      if type == "array" and all(.[]; type == "object" and (.ref | type) == "string") then
        [.[] | select(.ref | startswith("refs/heads/merge-line/")) | {name: (.ref | ltrimstr("refs/heads/")), sha: (.object.sha // "")}]
      else error("not a list of branches") end' 2>/dev/null)" || say_unreadable sweep api-error
    reprice_all "$repo"
    entries="$(all_entries | jq -c '[.[] | select(.repo == $r and .state != "cleaned")]' --arg r "$repo")"
  fi
  ledger=opening
  opening_entries="$(all_entries | jq -c '[.[] | select(.repo == $r and .state != "cleaned")]' --arg r "$repo")"
  ledger=ahead
  if [ "$(printf '%s' "$refs" | jq length)" -eq 0 ] && [ "$(printf '%s' "$entries" | jq length)" -eq 0 ] && [ "$(printf '%s' "$opening_entries" | jq length)" -eq 0 ] \
      && [ $(( repriced + still_unpriced )) -eq 0 ] && [ -z "$(unsaid_list)" ]; then
    printf 'sweep: clean calls=%s\n' "$calls"; return 0
  fi
  for lh in $(printf '%s' "$entries" | jq -r '.[] | "ahead:\(.h)"') $(printf '%s' "$opening_entries" | jq -r '.[] | "opening:\(.h)"'); do
    ledger="${lh%%:*}"; h="${lh#*:}"
    e="$(entry_get "$h")"; state="$(printf '%s' "$e" | jq -r .state)"; branch="$(printf '%s' "$e" | jq -r .branch)"
    if holder_alive "$e" "$turn_dir"; then kept=$((kept + 1)); continue; fi
    # Its holder is gone: a run still going is canceled by its id, once its head reads as the line's.
    # Its branch and entry stay until GitHub says every such run has ended, since a cancel only asks.
    msha="$(printf '%s' "$e" | jq -r '.merge_sha // ""')"
    live=""
    ids="$(printf '%s' "$e" | jq -r '.runs[]? | .id // empty')"
    # A dispatch recorded without its run's id: the run is found on the line's branch at its commit.
    if [ "$(printf '%s' "$e" | jq -r '[.runs[]? | select(.dispatched == true and .id == null)] | length')" != 0 ] && is_sha "$msha"; then
      if api "repos/$repo/actions/runs?head_sha=$msha&per_page=20"; then
        ids="$(printf '%s\n%s' "$ids" "$(printf '%s' "$ans" | jq -r --arg b "$branch" '.workflow_runs[]? | select(.head_branch == $b) | .id' 2>/dev/null)" | sort -u)"
      else
        unread=$((unread + 1)); live=unread
      fi
    fi
    seen=0; ended=0
    for id in $ids; do
      seen=$((seen + 1))
      read_run "$repo" "$id" || { unread=$((unread + 1)); live=unread; continue; }
      [ "$r_head" = "$msha" ] || continue
      [ "$r_status" != completed ] || [ "$(printf '%s' "$e" | jq -r --argjson id "$id" '(.spent // []) | index($id) != null' 2>/dev/null)" != false ] || ended=$((ended + 1))
      mine=""
      if [ "$ledger" = opening ] && [ "$r_status" != completed ] \
        && [ "$(entry_get "$h" | jq -r --argjson id "$id" '(.spent // []) | index($id) != null' 2>/dev/null)" != true ]; then
        mine=1; sent="$uncanceled"
        entry_set "$h" '.spent = (((.spent // []) + [$id]) | unique)' --argjson id "$id"
      fi
      sweep_cancel "$repo" "$id" "$([ "$r_status" != completed ] && echo 1)"
      if [ -n "$mine" ] && [ "$uncanceled" != "$sent" ]; then
        entry_set "$h" '.spent = ((.spent // []) - [$id])' --argjson id "$id"
      fi
    done
    if [ "$ledger" = opening ] && [ "$state" = dispatched ] && [ -z "$live" ] && [ "$ended" -eq "$seen" ] \
        && [ "$(printf '%s' "$e" | jq -r --argjson n "$ended" --argjson now "$now" --argjson keep "$keep" \
          '$n > 0 and $n >= ((.workflows // []) | length) and (.created | type) == "number" and $now - .created < $keep' 2>/dev/null)" = true ]; then
      kept=$((kept + 1)); continue
    fi
    case "$state" in planned|ref-created|merged|dispatched) entry_set "$h" '.state = "canceled" | .why = "holder-gone" | .ended = $now | .ended_by = "sweep"' --argjson now "$now" ;; esac
    case "$live" in running) kept=$((kept + 1)); continue ;; unread|uncanceled) continue ;; esac
    cons="$(printf '%s' "$e" | jq -r '.consumer.outcome // ""')"
    merged="$(printf '%s' "$e" | jq -r '.merged.recorded // ""')"
    if [ -n "$cons" ]; then
      # Consumed: the push to main after its merge may stand on it (one hop), so it is kept until that
      # push run has finished, or for the retention from the merge when no such run is found. With
      # no merge time it is kept, never deleted.
      [ -n "$merged" ] || { kept=$((kept + 1)); continue; }
      at="$(printf '%s' "$e" | jq -r '(.merged.at // "") as $a | if $a != "" then ($a | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) else .merged.recorded end' 2>/dev/null)"
      if [ "$(printf '%s' "$e" | jq -r '.main_push.checked // false')" != true ]; then
        pushes=""
        if [ -n "$(printf '%s' "$e" | jq -r '.merged.sha // ""')" ] && api "repos/$repo/actions/runs?head_sha=$(printf '%s' "$e" | jq -r .merged.sha)&event=push&per_page=10"; then
          pushes="$(printf '%s' "$ans" | jq -c '[.workflow_runs[]?]' 2>/dev/null)"
        fi
        if [ -n "$pushes" ] && [ "$(printf '%s' "$pushes" | jq length)" -gt 0 ]; then
          [ "$(printf '%s' "$pushes" | jq '[.[] | select(.status != "completed")] | length')" -eq 0 ] || { kept=$((kept + 1)); continue; }
          # A push that ran in full after a hit is a cost of the line; one whose logs cannot be read is
          # left unpriced, which the brake counts as such, never as 0.
          push_cost "$repo" "$cons" "$pushes"; c="$pc"
          entry_set "$h" '.main_push = {checked: true} | .cost.main_push = (if $c == "" then null else ($c | tonumber) end)' --arg c "$c"
        elif [ $(( now - $(num_or "${at%.*}" "$now") )) -lt "$keep" ]; then
          kept=$((kept + 1)); continue
        else
          entry_set "$h" '.main_push = {checked: true, found: false}'
        fi
      fi
    else
      # Never consumed: nothing will read it once its run has ended. Its runs are priced, as wasted.
      if [ "$ledger" = ahead ] && [ "$(printf '%s' "$e" | jq -r '(.cost.ahead | type) == "number"')" != true ]; then
        price_of "$repo" "$(printf '%s' "$e" | jq -r '[.runs[]? | .id // empty] | map(tostring) | join(",")')"; c="$priced"
        # One it cannot price is written unpriced, for the brake to count and a later sweep to price.
        entry_set "$h" '.cost.ahead = (if $c == "" then null else ($c | tonumber) end)' --arg c "$c"
      fi
    fi
    if delete_branch "$repo" "$branch"; then
      unsaid_add "tree $h"
      entry_set "$h" '.state = "cleaned" | .cleaned = $now' --argjson now "$now"
    else
      unread=$((unread + 1))
    fi
  done
  ledger=ahead
  entries="$(jq -nc --argjson a "$entries" --argjson b "$opening_entries" '$a + $b')"
  # Branches under merge-line/ with no entry on this Mac (the other Mac's, or a lost record) go only
  # by age, past the longest a helper could still be using one.
  for n in $(printf '%s' "$refs" | jq -r --argjson e "$entries" '.[] | select(.name as $b | ($e | map(.branch) | index($b)) | not) | "\(.name)|\(.sha)"'); do
    branch="${n%%|*}"; msha="${n#*|}"
    is_sha "$msha" && api "repos/$repo/git/commits/$msha" || { unread=$((unread + 1)); continue; }
    at="$(printf '%s' "$ans" | jq -r '.committer.date // empty | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601' 2>/dev/null)"
    case "$at" in ''|*[!0-9]*) unread=$((unread + 1)); continue ;; esac
    [ $(( now - at )) -ge "$orphan" ] || { kept=$((kept + 1)); continue; }
    api "repos/$repo/actions/runs?head_sha=$msha&per_page=20" || { unread=$((unread + 1)); continue; }
    live=""
    while read -r id rst; do
      [ -n "$id" ] || continue
      sweep_cancel "$repo" "$id" "$([ "$rst" != completed ] && echo 1)"
    done <<< "$(printf '%s' "$ans" | jq -r --arg b "$branch" '.workflow_runs[]? | select(.head_branch == $b) | "\(.id) \(.status)"' 2>/dev/null)"
    case "$live" in running) kept=$((kept + 1)); continue ;; uncanceled) continue ;; esac
    # No entry keeps this branch's record, so it is noted before the delete: a sweep killed between
    # the two finds the branch still listed and deletes it then. One GitHub refuses is taken back out.
    unsaid_add "branch $branch"
    if delete_branch "$repo" "$branch"; then gone_now="$gone_now $branch"
    else unsaid_drop "branch $branch"; unread=$((unread + 1)); fi
  done
  # What this answer carries: every note, but a branch noted by a killed sweep that GitHub still lists
  # and this sweep did not delete, which is left for the sweep that does.
  unsaid_lock
  said="$(unsaid_list | while read -r k v; do
    if [ "$k" = branch ] && [[ " $gone_now " != *" $v "* ]] && printf '%s' "$refs" | jq -e --arg b "$v" 'any(.[]; .name == $b)' >/dev/null 2>&1; then continue; fi
    printf '%s %s\n' "$k" "$v"
  done)"
  sweep_hold
  deleted="$(printf '%s\n' "$said" | grep -c '^tree ')"; orphans="$(printf '%s\n' "$said" | grep -c '^branch ')"
  canceled="$(printf '%s\n' "$said" | grep -c '^run ')"
  printf 'sweep: done deleted=%s canceled=%s kept=%s orphans=%s unread=%s uncanceled=%s repriced=%s unpriced=%s calls=%s\n' "$deleted" "$canceled" "$kept" "$orphans" "$unread" "$uncanceled" "$repriced" "$still_unpriced" "$calls"
  unsaid_clear "$said"
  unsaid_unlock
  [ -z "$said" ] || wrote
}
# What a sweep did that no answer has carried yet, one note a line in <line dir>/sweep-unsaid: "tree
# <h>" for an entry's deleted branch, "branch <name>" for a branch with no entry deleted by age, and
# "run <id>" for a canceled run. Each is noted before the step is counted as done (a tree's just
# after its delete, since its entry is marked cleaned only after; a branch's and a run's just before
# the call, since nothing else records them), so a sweep killed after the step leaves a note the next
# sweep's answer counts, and one killed before it does the step again. The answer is counted from
# the notes, and the notes it carried are cleared only after it is printed. The caller drops the
# answer of a run it killed, so a kill between the print and the clear is counted once, by the rerun;
# the error this order keeps is a kill after the clear and before the exit, which loses that answer's
# counts. The other order, clearing first, would lose them for a kill anywhere between the clear and
# the print, a wider window, so the narrow one is kept.

# A test seam: MERGE_AHEAD_SWEEP_HOLD=<file> stops the sweep once it has listed its notes, writes
# <file>.held to say so, and goes on when <file> appears, or after a bound of 30 seconds (a setting,
# not a measurement), so a test can run a second sweep while this one stands between its list and
# its clear.
sweep_hold(){
  local f="${MERGE_AHEAD_SWEEP_HOLD:-}" i=0
  [ -n "$f" ] || return 0
  : > "$f.held"
  while [ ! -e "$f" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
}
unsaid_file(){ printf '%s/%s' "$line_dir" "$unsaid_name"; }
unsaid_list(){   # only the three kinds of note, one pattern each
  sort -u "$(unsaid_file)" 2>/dev/null | grep -E \
    -e '^tree [0-9a-f]+$' \
    -e '^run [0-9]+$' \
    -e '^branch merge-line/[^ ]+$'
}
unsaid_has(){ grep -q -x -F "$1" "$(unsaid_file)" 2>/dev/null; }
# Two helpers starting at once sweep at once, so every change to the notes, and one sweep's list,
# answer and clear together, happen under one lock (lib/pid-lock.sh, sweep-unsaid.lock): a note is
# then carried by exactly one answer, and a clear never puts back a copy without another's note. A
# lock not taken inside MERGE_AHEAD_LEDGER_LOCK_SECONDS stops the sweep as unreadable notes-locked,
# never a count it cannot stand behind; a tree deleted and not yet noted is left unmarked, so the
# next sweep deletes it again and counts it.
unsaid_lock(){
  local f rc old; f="$(unsaid_file).lock"
  mkdir -p "$line_dir" 2>/dev/null || die "sweep: could not make $line_dir."
  if ! declare -F take_pid_lock >/dev/null; then
    # shellcheck source=pid-lock.sh
    . "$LIB_DIR/pid-lock.sh" 2>/dev/null
    declare -F take_pid_lock >/dev/null || die "sweep: $LIB_DIR/pid-lock.sh is missing, so the lock on its notes cannot be taken."
  fi
  rc=0; take_pid_lock "$f" "$LEDGER_LOCK_SECONDS" 2>/dev/null || rc=$?
  case "$rc" in
    0) ;;
    1) say_unreadable sweep notes-locked ;;
    *) die "sweep: could not take the lock on its notes, $f, because nothing can be written beside it." ;;
  esac
  held_lock="$f"
  # A sweep killed holding the lock leaves its copy of the notes and the file its lock was linked
  # from, each named by its pid; they are removed once that pid has gone, and only then.
  for old in "$(unsaid_file)".[0-9]* "$f".[0-9]*; do
    [ -f "$old" ] || continue
    case "${old##*.}" in ''|*[!0-9]*) continue ;; esac
    rc=0; pid_running "${old##*.}" || rc=$?
    [ "$rc" -ne 1 ] || rm -f "$old" 2>/dev/null
  done
}
unsaid_unlock(){ rm -f "$held_lock"; held_lock=""; }
unsaid_add(){   # unsaid_add <note>
  unsaid_lock
  { printf '%s\n' "$1" >> "$(unsaid_file)"; } 2>/dev/null || die "sweep: could not write the note $1 in $(unsaid_file)."
  unsaid_unlock
  wrote
}
# unsaid_clear <notes, one a line>: only those, so a note another sweep wrote since stays for its own
# answer; the caller holds the lock. unsaid_drop <note>: one note, for a step GitHub refused.
unsaid_clear(){
  local f new; f="$(unsaid_file)"
  [ -n "$1" ] && [ -f "$f" ] || return 0
  new="$f.$$"
  { grep -v -x -F -f /dev/stdin "$f" > "$new" <<< "$1"; mv -f "$new" "$f"; } 2>/dev/null || { rm -f "$new" 2>/dev/null; die "sweep: could not clear the notes its answer carried from $f."; }
}
unsaid_drop(){
  unsaid_lock
  if unsaid_has "$1"; then unsaid_clear "$1"; unsaid_unlock; wrote; else unsaid_unlock; fi
}
# sweep_cancel <repo> <run id> <1 when GitHub reads the run as still going>: cancels a run still going,
# noted first, and sets live to running while a cancel this sweep or a killed one sent is ending,
# so its branch is kept this pass as the sweep that sent it would have kept it.
sweep_cancel(){
  if [ "$3" = 1 ]; then
    unsaid_has "run $2" || unsaid_add "run $2"
    if api_s -X POST "repos/$1/actions/runs/$2/cancel"; then [ -n "$live" ] || live=running
    else unsaid_drop "run $2"; uncanceled=$((uncanceled + 1)); live=uncanceled; fi
  elif unsaid_has "run $2"; then
    [ -n "$live" ] || live=running
  fi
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
  tick) cmd_tick "$@" ;;
  opening) cmd_opening "$@" ;;
  declares-ahead) cmd_declares_ahead "$@" ;;
  at-turn) cmd_at_turn "$@" ;;
  after-update) cmd_after_update "$@" ;;
  *) die "usage: merge-ahead.sh price|price-runs|price-check|eligible|enabled|record-merge|sweep|tick|opening|declares-ahead|at-turn|after-update ... (see the file's header)" ;;
esac
exit 0
