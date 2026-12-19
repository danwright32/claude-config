#!/usr/bin/env bash
# Tests for lib/pr-review-report.sh, the measurement claude-config#562 gates the lessons core on.
#
# The ledgers are written by the real ar_pr_ledger and ar_pr_opened from lib/ai-review-common.sh over
# fixture review files, so the report is tested against what the writers produce rather than against
# lines typed to suit it (L58). A fake gh answers which pull request a commit belongs to and what the
# rate limit is, and logs every call so a test can count them and prove the fake was reached (L143).
# The "GitHub" remote is a local bare repository reached through a url.insteadOf rewrite, and git may
# use the file protocol only, so nothing can reach the network or Dan's review state (L2).
#
# claude-config#1006: openings are counted by pull request, GitHub lookups are batched and held to a
# budget, and the report never fetches into a person's checkout.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPORT="$DIR/lib/pr-review-report.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; fi; }
check_eq(){ if [ "$3" = "$2" ]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual: $3"; fi; }

export AI_REVIEW_STATE_DIR="$WORKDIR/state"
export AI_REVIEW_HOST="test-mac"
mkdir -p "$AI_REVIEW_STATE_DIR"

# --- git isolated from this machine's config, and from the network (the file's first line of
# code keeps it to the file protocol) ---
export GIT_CONFIG_GLOBAL="$WORKDIR/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
ORIGIN="$WORKDIR/origin.git"
SLUG_URL="https://github.com/test-owner/repo.git"
git config --file "$GIT_CONFIG_GLOBAL" user.name t
git config --file "$GIT_CONFIG_GLOBAL" user.email t@t
git config --file "$GIT_CONFIG_GLOBAL" commit.gpgsign false
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
git config --file "$GIT_CONFIG_GLOBAL" "url.$ORIGIN.insteadOf" "$SLUG_URL"
git init -q --bare "$ORIGIN"

# --- the person's primary checkout, and pull requests on the "GitHub" side ---
REPO="$WORKDIR/primary"; mkdir -p "$REPO/App"; git init -q "$REPO"
G(){ git -C "$REPO" "$@"; }
G remote add origin "$SLUG_URL"
printf 'a\n' > "$REPO/App/A.swift"; printf 'b\n' > "$REPO/App/B.swift"; printf 'c\n' > "$REPO/App/C.swift"
printf 'r\n' > "$REPO/README.md"
G add -A; G commit -q -m seed; SEED="$(G rev-parse HEAD)"
G push -q origin HEAD:refs/heads/main
branch(){ G checkout -q -B "$1" "$SEED"; }
edit(){ printf '%s\n' "$2" > "$REPO/$1"; G commit -q -am "$3"; G rev-parse HEAD; }
branch p1; S1="$(edit App/A.swift a2 'reviewed one')"; S2="$(edit App/A.swift a3 'fix after review')"
branch p2; S3="$(edit App/B.swift b2 'reviewed two')"; S4="$(edit README.md r2 'unrelated')"
branch p3; S5="$(edit README.md r3 'clean')"
branch p4; S6="$(edit README.md r4 'timed out')"
branch p6; S7="$(edit README.md r6 'could not run')"
branch p5; S8="$(edit App/C.swift c2 'reviewed five')"
branch p10; S10="$(edit README.md r10 'never pushed')"
G checkout -q main 2>/dev/null || G checkout -q -B main "$SEED"
G push -q origin "$S2:refs/pull/1/head" "$S4:refs/pull/2/head" "$S5:refs/pull/3/head" \
  "$S6:refs/pull/4/head" "$S7:refs/pull/6/head" "$S8:refs/pull/5/head"
# Pull request 5's final head exists only on "GitHub": made in another clone, never in the primary.
OTHER="$WORKDIR/other"; git clone -q "$SLUG_URL" "$OTHER"
git -C "$OTHER" fetch -q origin "refs/pull/5/head:p5"; git -C "$OTHER" checkout -q p5
printf 'c3\n' > "$OTHER/App/C.swift"; git -C "$OTHER" commit -q -am 'fix five'
S9="$(git -C "$OTHER" rev-parse HEAD)"
git -C "$OTHER" push -q origin "+$S9:refs/pull/5/head"
if G cat-file -e "$S9^{commit}" 2>/dev/null; then bad "fixture: pull request 5's final head must not be in the primary"; fi

# --- the fake gh: which pull request holds a commit, and the rate limit ---
now="$(date +%s)"
PRMAP="$WORKDIR/prmap"
printf '%s\t%s\t%s\t%s\n' \
  "$S1" 1 "$S2" "$now" "$S2" 1 "$S2" "$now" "$S3" 2 "$S4" "$now" "$S4" 2 "$S4" "$now" \
  "$S5" 3 "$S5" "$now" "$S6" 4 "$S6" "$now" "$S7" 6 "$S7" "$now" "$S8" 5 "$S9" "$now" > "$PRMAP"
export PRMAP
export GH_LOG="$WORKDIR/gh.log"
FAKEBIN="$WORKDIR/bin"; mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
# Under GH_DEBUG=api each answer logs its allowance as gh does, read by gh-allowance.sh.
. "$GHA_FAKE_LOG_LIB"
case "$1 ${2:-}" in
  "api rate_limit")
    # The REST view always looks healthy here. Measured 2026-10-09, it reported 4,876 GraphQL points
    # left while GraphQL's own rateLimit reported 502, so a check reading it must fail these tests.
    printf '5000 5000 1760000000\n' ;;
  "api graphql")
    case "$*" in *rateLimit*)
      [ -n "${RL_FAIL:-}" ] && { echo "HTTP 503: Service Unavailable" >&2; exit 1; }
      [ -n "${RL_UNLOGGED:-}" ] || gha_fake_log graphql "${RL_REMAINING:-5000}"
      # What the report's --jq makes of GraphQL's own rateLimit: remaining, limit, reset (epoch).
      printf '%s %s %s\n' "${RL_REMAINING:-5000}" 5000 "${RL_RESET:-1760000000}"; exit 0 ;;
    esac
    [ -n "${GH_GRAPHQL_FAIL:-}" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
    gha_fake_log graphql "${LOOKUP_REMAINING:-4000}"
    # What the report's --jq turns the answer into: one line per pull request holding each commit.
    for sha in $(printf '%s' "$*" | grep -oE 'c[0-9a-f]{40}:' | sed 's/^c//; s/:$//'); do
      awk -F '\t' -v s="$sha" '$1 == s' "$PRMAP"
    done ;;
  "api repos/"*)
    # The REST form the report used before #1006, so the old code can be run against these tests.
    sha="$(printf '%s' "$2" | sed -n 's#.*/commits/\([0-9a-f]*\)/pulls.*#\1#p')"
    awk -F '\t' -v s="$sha" '$1 == s { print $3; exit }' "$PRMAP" ;;
  *) exit 1 ;;
esac
EOS
chmod +x "$FAKEBIN/gh"
export PATH="$FAKEBIN:$PATH"
export GHA_FAKE_LOG_LIB="$DIR/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GH_ALLOWANCE_FLOOR GH_ALLOWANCE_NOW PR_REVIEW_REPORT_RATE_MARGIN 2>/dev/null || true

review(){ # review <sha> <status> <findings> <body>: a finished review file, recorded by the real writer
  local f="$WORKDIR/r-$1-$2.txt"
  printf 'repo=repo\nbranch=b\nsha=%s\nstarted=%s\nfinished=%s\nstatus=%s\nkind=pr\nbase=x\nfindings=%s\n\n%s\n' \
    "$1" "$((now - 200))" "$now" "$2" "$3" "$4" > "$f"
  bash -c '. "$1/lib/ai-review-common.sh"; ar_pr_ledger "$2" "$3"' _ "$DIR" "$f" "$REPO"
}
opened(){ # opened <sha> [folder] [pull request url]: recorded by the real writer
  bash -c '. "$1/lib/ai-review-common.sh"; ar_pr_opened repo "$2" "$3" "$4"' _ "$DIR" "${2:-$REPO}" "$1" "${3:-}"
}

run(){ : > "$GH_LOG"; bash "$REPORT" "$@" 2>&1; }
calls(){ awk -v p="$1" 'index($0, p) == 1 { n++ } END { print n + 0 }' "$GH_LOG"; }
lookups(){ awk '/^api graphql/ && !/rateLimit/ { n++ } END { print n + 0 }' "$GH_LOG"; }
ratereads(){ awk '/^api graphql/ && /rateLimit/ { n++ } END { print n + 0 }' "$GH_LOG"; }

# 1. Too few pull requests is UNMEASURED, never a verdict (L716).
opened "$S1"
review "$S1" ok 1 "App/A.swift:1: a finding (L11). Should be: fixed. [severity: minor]"
out="$(run)"
check "the report names this Mac" "test-mac" "$out"
check "a thin window is unmeasured, not a pass" "UNMEASURED" "$out"
check_not "and never says the gate is met" "GATE MET" "$out"

# 2. A full window, counted by pull request. Pull request 1 is opened three times: twice at S1 (a
# second gh pr create on a branch that already has one) and once at its later head S2.
opened "$S1"; opened "$S2"; opened "$S3"; opened "$S5"; opened "$S6"; opened "$S7"
review "$S3" ok 1 "App/B.swift:1: another finding (L215). Should be: fixed. [severity: major]"
review "$S5" ok 0 "No issues found."
review "$S6" timeout "" "did not finish"
review "$S7" could-not-run "" "python3 missing"
out="$(run)"
check "counts pull requests, not openings" "pull requests opened: 5" "$out"
check "keeps the opening count beside it, labelled as openings" "from 7 gh pr create openings" "$out"
check "counts finished reviews" "finished: 3" "$out"
check "names each outcome that did not finish" "timeout 1" "$out"
check "including could not run" "could-not-run 1" "$out"
check "a pull request is reviewed when any of its openings had a finished review of that head" \
  "pull requests with a finished review of a head they were opened at: 3 of 5 (60%)" "$out"
check "the per opening share stays visible, labelled as openings" "openings with a finished review of that head: 4 of 7" "$out"
check "counts findings per finished review" "total 2" "$out"
check "a flagged file changed later counts as acted on" "acted on 1" "$out"
check "one never changed again counts as not acted on" "not acted on 1" "$out"
check "a share under nearly every is not met" "GATE NOT MET" "$out"
check "the verdict is about pull requests" "60% of pull requests opened" "$out"
check_eq "seven openings over five pull requests take ONE batched GitHub lookup" 1 "$(lookups)"
check_eq "and no call per pull request's commits, let alone per review" 0 "$(awk '/pulls\/[0-9]+\/commits|commits\/[0-9a-f]+\/pulls/ { n++ } END { print n + 0 }' "$GH_LOG")"
check_eq "the allowance is read once, from GraphQL itself, before any lookup" 1 "$(ratereads)"
check_eq "never from the REST rate_limit view, which reports a different bucket" 0 "$(calls 'api rate_limit')"

# 3. The window: an opening older than it is not counted.
printf '%s\t%s\t%s\t%s\t%s\n' "$((now - 40 * 86400))" test-mac repo "$REPO" "$S4" >> "$AI_REVIEW_STATE_DIR/pr-opened.tsv"
out="$(run --days 21)"
check "an opening outside the window is not counted" "pull requests opened: 5 (from 7 gh pr create openings" "$out"

# 4. A pull request GitHub cannot name is unmeasured, never not acted on, and says why.
review "$S10" ok 1 "App/A.swift:9: third (L1). Should be: x. [severity: minor]"
out="$(run)"
check "a review whose pull request cannot be found is unmeasured" "unmeasured 1 (GitHub found no pull request 1)" "$out"

# 5. No ledgers at all is said as such, not as zeros (L98).
out="$(AI_REVIEW_STATE_DIR="$WORKDIR/empty" run)"
check "no ledger is a statement that nothing was recorded" "no pull request has been recorded" "$out"

# 6. A final head the checkout does not hold is fetched into a scratch repository, never into the
# person's checkout, and is still measured (L159: the positive and the negative in one fixture).
review "$S8" ok 1 "App/C.swift:1: fifth (L5). Should be: y. [severity: minor]"
snap(){ { G for-each-ref; find "$REPO/.git" -type f -exec ls -ln {} + | awk '{ print $5, $NF }' | sort; } 2>/dev/null; }
before="$(snap)"
out="$(run)"
check "a final head only GitHub holds is still measured" "acted on 2" "$out"
check "through one scratch fetch" "1 scratch fetch" "$out"
check_eq "nothing in the primary checkout was written" "$before" "$(snap)"
if G cat-file -e "$S9^{commit}" 2>/dev/null; then bad "the final head was fetched into the primary checkout"; else ok; fi

# 7. A worktree folder deleted since its opening is placed by the checkout around it; a folder in no
# checkout at all is unmeasured with its own reason.
opened "$S3" "$REPO/.claude/worktrees/gone"
mkdir -p "$WORKDIR/nowhere"; opened "$S5" "$WORKDIR/nowhere/x"
out="$(run)"
check "a deleted worktree's opening still counts toward its pull request" "pull requests opened: 5 (from 9 gh pr create openings" "$out"
check "an opening in no checkout is named, not dropped" "openings not tied to a pull request: 1 (folder or GitHub remote gone 1)" "$out"
check_eq "still one lookup call for five pull requests" 1 "$(lookups)"

# 8. The call budget: past it, the rest is UNMEASURED with its count, never zero (L90, L331).
shas_sorted="$(printf '%s\n' "$S1" "$S2" "$S3" "$S5" "$S6" "$S7" "$S8" "$S10" | sort)"
looked="$(printf '%s\n' "$shas_sorted" | awk 'NR <= 2')"
skipped(){ local n=0 s; for s in "$@"; do case "$looked" in *"$s"*) ;; *) n=$((n + 1)) ;; esac; done; echo "$n"; }
# Every opening in the window whose folder resolves (the one in no checkout is never looked up).
exp_o="$(skipped "$S1" "$S1" "$S2" "$S3" "$S5" "$S6" "$S7" "$S3")"
exp_r="$(skipped "$S1" "$S3" "$S10" "$S8")"
out="$(PR_REVIEW_REPORT_CALL_BUDGET=1 PR_REVIEW_REPORT_BATCH=2 run)"
check_eq "the budget stops the lookups at one call" 1 "$(lookups)"
check "openings past the budget are counted as unmeasured" "call budget of 1 reached $exp_o" "$out"
if [ "$exp_r" -gt 0 ]; then
  check "reviews past the budget are counted as unmeasured" "call budget of 1 reached $exp_r)" "$out"
fi
check "the pull request count past the budget is a floor, and says so" "pull requests opened: at least" "$out"
check "and so is the share per pull request" "the rest UNMEASURED" "$out"
check "a budget cut window has no verdict" "UNMEASURED (#562)" "$out"
check_not "and never a gate reading" "GATE" "$out"

# 9. Too little rate limit headroom refuses to start, naming why; enough runs (the same fixture).
# The headroom is the call budget plus the one floor every bulk reader keeps for merges
# (gh-allowance.sh, GH_ALLOWANCE_FLOOR, 500 of 5,000), never a margin of its own (#4841).
out="$(RL_REMAINING=599 run)"; rc=$?
check "low headroom refuses" "refusing to start" "$out"
check "naming what is left and what it would need" "599 of 5000" "$out"
check "and the budget plus the shared floor" "budget of 100 plus the floor of 500" "$out"
check_eq "a refusal exits as a temporary failure" 75 "$rc"
check_eq "and makes no lookup" 0 "$(lookups)"
out="$(RL_REMAINING=600 run)"; rc=$?
check_eq "exactly the budget plus the floor is enough" 0 "$rc"
check "and the report runs" "pull requests opened: 5" "$out"
out="$(RL_REMAINING=1099 GH_ALLOWANCE_FLOOR=1000 run)"; rc=$?
check_eq "the one floor setting moves the headroom" 75 "$rc"
check "and is named" "plus the floor of 1000" "$out"
out="$(RL_REMAINING=599 PR_REVIEW_REPORT_RATE_MARGIN=0 run)"; rc=$?
check_eq "the old margin setting no longer moves anything" 75 "$rc"

# 9b. An answer under the floor mid run holds every lookup after it: the rest is UNMEASURED by
# name, the run says it stopped for the allowance, and it exits 75 (#4841).
out="$(LOOKUP_REMAINING=499 PR_REVIEW_REPORT_BATCH=2 run)"; rc=$?
check_eq "the lookup that showed the floor is the last one made" 1 "$(lookups)"
check "openings past it are unmeasured for the allowance" "allowance floor reached" "$out"
check "the pull request count is a floor, and says so" "pull requests opened: at least" "$out"
check "no verdict" "UNMEASURED (#562)" "$out"
check_not "never a gate reading" "GATE" "$out"
check "says it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE" "$out"
check "and how much was left" "499 of 5000" "$out"
check_eq "exits as a temporary failure" 75 "$rc"

# 10. A rate limit that cannot be read refuses too, rather than spending blind.
out="$(RL_FAIL=1 run)"; rc=$?
check "an unreadable rate limit refuses" "could not read GitHub's rate limit" "$out"
check "naming what gh said" "HTTP 503" "$out"
check_eq "as a temporary failure" 75 "$rc"
check_eq "with no lookup" 0 "$(lookups)"

# 10b. What the allowance helper says on stderr about a good read stays out of the three numbers.
# It notes, once a run, a good answer whose log carried no allowance, and here that answer is the
# rate limit read itself.
out="$(RL_UNLOGGED=1 run)"; rc=$?
check_eq "a rate limit read with the helper's note beside it still starts the run" 0 "$rc"
check_not "with no refusal" "refusing to start" "$out"
check "and the report runs" "pull requests opened: 5" "$out"
check "and the note is still said" "no allowance header was read" "$out"

# 11. A lookup that fails is its own reason, and the window has no verdict.
out="$(GH_GRAPHQL_FAIL=1 run)"
check "a failed lookup is named" "GitHub lookup failed" "$out"
check "and leaves the window unmeasured" "UNMEASURED (#562)" "$out"

# 12. --no-github asks GitHub nothing and still prints what the ledgers alone can say.
out="$(run --no-github)"
check_eq "no gh call at all" "" "$(cat "$GH_LOG")"
check "rows without their pull request cannot be counted without GitHub" "pull requests opened: at least 0, UNMEASURED beyond that" "$out"
check "and says which switch left them unlooked up" "not looked up, --no-github" "$out"
check "the opening share is still printed" "openings with a finished review of that head:" "$out"
check "and there is no verdict" "UNMEASURED (#562)" "$out"

# 13. Openings recorded WITH their pull request URL (the hook writes it since #1006) need no lookup,
# not even a folder that still exists; older rows without it keep the batched lookup, and both kinds
# land on the same pull request whatever the case of the owner and name.
export AI_REVIEW_STATE_DIR="$WORKDIR/state-url"; mkdir -p "$AI_REVIEW_STATE_DIR"
U1="https://github.com/test-owner/repo/pull/1"
opened "$S1" "$REPO" "$U1"
opened "$S1" "$REPO" "$U1"
opened "$S2" "$REPO" "https://github.com/Test-Owner/Repo/pull/1"
opened "$S3" "$WORKDIR/nowhere/y" "https://github.com/test-owner/repo/pull/2"
review "$S1" ok 0 "No issues found."
out="$(run)"
check "rows carrying their pull request are counted by it" "pull requests opened: 2 (from 4 gh pr create openings" "$out"
check_not "a gone folder does not matter when the row names its pull request" "folder or GitHub remote gone" "$out"
check_eq "and GitHub is asked nothing" "" "$(cat "$GH_LOG")"
check "the per pull request share reads from them" "pull requests with a finished review of a head they were opened at: 1 of 2 (50%)" "$out"
out="$(run --no-github)"
check "--no-github still counts rows that name their pull request" "pull requests opened: 2 (from 4 gh pr create openings" "$out"
check_not "and, with nothing left unlooked up, is not partial" "UNMEASURED beyond that" "$out"
opened "$S5"
opened "$S2"
out="$(run)"
check "an older row without its pull request is still looked up and counted" "pull requests opened: 3 (from 6 gh pr create openings" "$out"
check_eq "in one batched lookup" 1 "$(lookups)"
check "which asks about the older rows' commits" "$S5" "$(cat "$GH_LOG")"
check_not "and not about the rows that already name their pull request" "c$S1:" "$(cat "$GH_LOG")"
check_not "nor the one in a gone folder" "c$S3:" "$(cat "$GH_LOG")"
export AI_REVIEW_STATE_DIR="$WORKDIR/state"

# 14. An EMPTY first input to a two file awk: FNR == NR then stays true through the second file,
# which would be read as the first. A window with reviews and no openings must count no openings;
# one with openings and no reviews must count every opening as unreviewed.
export AI_REVIEW_STATE_DIR="$WORKDIR/state-noopen"; mkdir -p "$AI_REVIEW_STATE_DIR"
printf '%s\t%s\t%s\t%s\t%s\n' "$((now - 40 * 86400))" test-mac repo "$REPO" "$S1" > "$AI_REVIEW_STATE_DIR/pr-opened.tsv"
review "$S1" ok 1 "App/A.swift:1: a finding (L11). Should be: fixed. [severity: minor]"
review "$S5" ok 0 "No issues found."
out="$(run)"
check "reviews with no opening in the window are not read as openings" "pull requests opened: 0 (from 0 gh pr create openings" "$out"
check "and there is no opening to share" "openings with a finished review of that head: 0 of 0" "$out"
check "the review with findings is still measured" "acted on 1" "$out"
export AI_REVIEW_STATE_DIR="$WORKDIR/state-noreview"; mkdir -p "$AI_REVIEW_STATE_DIR"
opened "$S1" "$REPO" "$U1"; opened "$S3" "$REPO" "https://github.com/test-owner/repo/pull/2"
out="$(run)"
check "openings with no review in the window are all unreviewed" "openings with a finished review of that head: 0 of 2" "$out"
check "and so are their pull requests" "pull requests with a finished review of a head they were opened at: 0 of 2 (0%)" "$out"
export AI_REVIEW_STATE_DIR="$WORKDIR/state"

# 15. Openings that cannot be placed on a pull request (folder gone, no URL) are unknowns, not
# absences: a verdict is given only when it holds however they fall. Each pull request here is
# named by its URL, and reviewed when its opening head has a finished review.
reviewed_prs(){ # reviewed_prs <first> <last> <reviewed: yes|no>
  local i
  for i in $(seq "$1" "$2"); do
    opened "feed$i" "$REPO" "https://github.com/test-owner/repo/pull/$((100 + i))"
    [ "$3" = yes ] && review "feed$i" ok 0 "No issues found."
  done
  return 0
}
export AI_REVIEW_STATE_DIR="$WORKDIR/state-bounds"; mkdir -p "$AI_REVIEW_STATE_DIR"
reviewed_prs 1 5 yes
opened "$S7" "$WORKDIR/nowhere/z"
out="$(run)"
check "5 of 5 reviewed, plus one unplaced opening that may be an unreviewed pull request, has no verdict" "UNMEASURED (#562)" "$out"
check_not "rather than reading as met on the placed ones alone" "GATE MET" "$out"
check "and gives the range the unknown allows" "from 83% to 100%" "$out"
reviewed_prs 6 10 yes
out="$(run)"
check "10 of 10 reviewed is met even if the unplaced opening was an unreviewed pull request" "GATE MET" "$out"
export AI_REVIEW_STATE_DIR="$WORKDIR/state-bounds-low"; mkdir -p "$AI_REVIEW_STATE_DIR"
reviewed_prs 1 5 no
opened "$S7" "$WORKDIR/nowhere/z"
out="$(run)"
check "0 of 5 reviewed is not met however the unplaced opening falls" "GATE NOT MET" "$out"
export AI_REVIEW_STATE_DIR="$WORKDIR/state"

# 16. claude-config#1168: each review reads its pull request's description and comments when it
# starts, and a read that failed is counted with the review's other outcomes, so a lasting failure
# (gh logged out on one Mac) shows in the report, not only inside each review's input (L77). The
# record is the one the review writes beside itself, read by the real ledger writer.
export AI_REVIEW_STATE_DIR="$WORKDIR/state-prread"; mkdir -p "$AI_REVIEW_STATE_DIR"
review_read(){ # review_read <sha> <outcome> <what gh said>: a finished review with its read record
  local f="$WORKDIR/r-$1-read.txt"
  printf 'repo=repo\nbranch=b\nsha=%s\nstarted=%s\nfinished=%s\nstatus=ok\nkind=pr\nbase=x\nfindings=0\n\nNo issues found.\n' \
    "$1" "$((now - 200))" "$now" > "$f"
  printf '%s\t%s\n' "$2" "$3" > "$f.prread"
  bash -c '. "$1/lib/ai-review-common.sh"; ar_pr_ledger "$2" "$3"' _ "$DIR" "$f" "$REPO"
}
review "$S5" ok 0 "No issues found."
out="$(run --no-github)"
check "rows written before #1168 say no read was recorded, never zero failures" "reads of the pull request at review start: none recorded" "$out"
review_read "$S1" read ""
review_read "$S3" none ""
review_read "$S6" failed $'HTTP 401: Bad credentials\twith a tab\nand a second line'
review_read "$S7" failed $'HTTP 401: Bad credentials\twith a tab\nand a second line'
check_eq "the ledger row carries the outcome" "failed" "$(awk -F '\t' -v s="$S6" '$5 == s { print $12 }' "$AI_REVIEW_STATE_DIR/pr-reviews.tsv")"
check_eq "and what gh said, on one line with no tab, so the row keeps its columns" "HTTP 401: Bad credentials with a tab and a second line" "$(awk -F '\t' -v s="$S6" '$5 == s { print $13 }' "$AI_REVIEW_STATE_DIR/pr-reviews.tsv")"
check_eq "every row still has thirteen columns" "13" "$(awk -F '\t' -v s="$S6" '$5 == s { print NF }' "$AI_REVIEW_STATE_DIR/pr-reviews.tsv")"
out="$(run --no-github)"
check "the report counts the reads by outcome" "reads of the pull request at review start: 4 of 5 reviews; read 1, no open pull request 1, could not be read 2" "$out"
check "naming what gh said, with how often" "2 HTTP 401: Bad credentials with a tab and a second line" "$out"
export AI_REVIEW_STATE_DIR="$WORKDIR/state"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
