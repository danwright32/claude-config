#!/usr/bin/env bash
# Tests for lib/merge-ahead.sh's pricing (claude-config#4769): the billed minutes of a merged pull
# request, from GitHub's jobs answers, each job rounded up to the minute. The merge line's spending
# brake (#4772), not yet built, is to call the same function once it lands, so the two count alike.
#
# The pull request case runs on GitHub's own answers for claude-config #4766, recorded on 2026-12-09
# and kept to the fields read (merge-ahead-fixtures/pr-4766-2026-12-09). Its expected minutes were
# worked out by hand from those answers, one job at a time, not by this script:
#   run 48359850282 (dd919b1): 18 jobs, 119 minutes
#   run 48357613547 (5eba73d): 18 jobs, 127 minutes
#   run 48357365624 (7d74667, cancelled): 18 jobs, 31 minutes
#   main's push run 48365964640 on the squash: 3 jobs (104 s, 3 s, 5 s), 4 minutes
# merge-ahead-fixtures/jobs-edge.json is made up, one job for each pricing rule.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MA="$DIR/lib/merge-ahead.sh"
FIX="$DIR/merge-ahead-fixtures"
PRF="$FIX/pr-4766-2026-12-09"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/merge-ahead.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
check_eq(){ if [ "$3" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fi; }
check(){ case "$3" in *"$2"*) pass=$((pass + 1)) ;; *) fail=$((fail + 1)); printf 'FAIL: %s\n  expected to contain: %s\n  got: %s\n' "$1" "$2" "${3:0:600}" ;; esac; }
field(){ printf '%s\n' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }

# --- price-jobs: the one pricing rule --------------------------------------------------------------
out="$(bash "$MA" price-jobs < "$PRF/jobs-48359850282.json")"; rc=$?
check_eq "#4769 price-jobs answers with exit 0" "0" "$rc"
check_eq "#4769 in one line" "1" "$(printf '%s\n' "$out" | grep -c .)"
check "#4769 that starts with its verdict" "priced " "$out"
check_eq "#4769 a real run of 18 jobs is 119 minutes, each job rounded up" "119" "$(field "$out" minutes)"
check_eq "#4769 counting each job" "18" "$(field "$out" jobs)"

out="$(cat "$PRF/jobs-48359850282.json" "$PRF/jobs-48357365624.json" | bash "$MA" price-jobs)"
check_eq "#4769 several answers in a row are priced together" "150" "$(field "$out" minutes)"

out="$(bash "$MA" price-jobs < "$FIX/jobs-edge.json")"
# Made up for the example, not measured: 61 s on Linux is 2; 30 s on macOS is 1 times 10; 90 s on Windows is 2 times 2; self hosted is
# free; a skipped job is 0; one still running is not priced; 59 s on a runner GitHub does not name
# as standard is 1, priced as Linux and counted as unsure; a job that ran but whose start and end
# read the same second is billed GitHub's one minute floor.
check_eq "#4769 each rule priced: Linux 2, macOS 10, Windows 4, self hosted 0, skipped 0, larger 1, 0 seconds 1" "18" "$(field "$out" minutes)"
check_eq "#4769 a job still running is not priced" "1" "$(field "$out" unpriced)"
check_eq "#4769 a runner priced on a guess is counted as unsure" "1" "$(field "$out" unsure)"
check_eq "#4769 every job is counted" "8" "$(field "$out" jobs)"

out="$(printf 'not json' | bash "$MA" price-jobs)"; rc=$?
check_eq "#4769 an answer that is not jobs is a fault, never zero minutes" "1" "$rc"
check "#4769 said as unread" "unread " "$out"

out="$(printf '{"total_count":0,"jobs":[]}' | bash "$MA" price-jobs)"; rc=$?
check_eq "#4769 a run with no jobs is priced at zero" "0 0" "$rc $(field "$out" minutes)"

# --- price: one merged pull request, read through gh ---------------------------------------------
BIN="$WORK/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$WORK/gh-calls"
[ -e "$WORK/gh-down" ] && { echo "error connecting to api.github.com" >&2; exit 1; }
f=""
case "\$*" in
  *"repos/acme/widget/pulls/4766/commits"*) f=commits.json ;;
  *"repos/acme/widget/pulls/4766"*) f=pull.json ;;
  *"actions/runs?branch=fix%2F4722-claim-by-worktree"*) f=branch-runs.json ;;
  *"actions/runs?head_sha=926542ec7a9589df397a7372571b349edf00667a"*) f=main-runs.json ;;
  *"actions/runs/"*"/jobs"*) id="\$(printf '%s\n' "\$*" | sed -nE 's#.*actions/runs/([0-9]+)/jobs.*#\1#p')"; f="jobs-\$id.json" ;;
esac
# A file under over/ stands in for the recorded one of that name.
src="$PRF/\$f"; [ -f "$WORK/over/\$f" ] && src="$WORK/over/\$f"
[ -n "\$f" ] && [ -f "\$src" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
# gh api --paginate --jq applies the filter to the page, as here.
jqf=""; prev=""
for a in "\$@"; do [ "\$prev" = "--jq" ] && jqf="\$a"; prev="\$a"; done
if [ -n "\$jqf" ]; then jq -r "\$jqf" "\$src"; else cat "\$src"; fi
EOS
chmod +x "$BIN/gh"

out="$(PATH="$BIN:$PATH" bash "$MA" price acme/widget 4766 --keep "$WORK/kept")"; rc=$?
check_eq "#4769 price answers with exit 0" "0" "$rc"
check_eq "#4769 in one line" "1" "$(printf '%s\n' "$out" | grep -c .)"
check_eq "#4769 naming the pull request" "4766" "$(field "$out" pr)"
check_eq "#4769 its own runs are 119, 127 and 31 minutes" "277" "$(field "$out" pr_minutes)"
check_eq "#4769 main's run on its squash is 4 minutes" "4" "$(field "$out" main_minutes)"
check_eq "#4769 in all 281" "281" "$(field "$out" minutes)"
check_eq "#4769 from three runs of its own" "3" "$(field "$out" runs)"
check_eq "#4769 and one of main's" "1" "$(field "$out" main_runs)"
check_eq "#4769 57 jobs" "57" "$(field "$out" jobs)"
check_eq "#4769 the runs are read by the branch, its name escaped" "1" "$(grep -c 'actions/runs?branch=fix%2F4722-claim-by-worktree' "$WORK/gh-calls")"
check_eq "#4769 each run's jobs are read with every attempt" "4" "$(grep -c 'jobs?filter=all' "$WORK/gh-calls")"
check_eq "#4769 what was read is kept for the gap report" "4" "$(jq length "$WORK/kept/runs.json" 2>/dev/null)"
check_eq "#4769 with each run's part" "pr pr pr main" "$(jq -r '[.[] | .part] | join(" ")' "$WORK/kept/runs.json" 2>/dev/null)"
check_eq "#4769 and its jobs" "18" "$(jq '.jobs | length' "$WORK/kept/jobs-48359850282.json" 2>/dev/null)"

# A run on the branch whose head is not one of the pull request's commits is another pull
# request's, and is not priced as this one's.
jq '.workflow_runs += [{"id": 1, "name": "tests", "event": "pull_request", "head_branch": "fix/4722-claim-by-worktree", "head_sha": "0000000000000000000000000000000000000000", "status": "completed", "conclusion": "success", "created_at": "2026-12-09T17:00:00Z", "run_attempt": 1}]' "$PRF/branch-runs.json" > "$WORK/branch-runs.json"
mkdir -p "$WORK/over" && mv "$WORK/branch-runs.json" "$WORK/over/branch-runs.json"
out="$(PATH="$BIN:$PATH" bash "$MA" price acme/widget 4766)"
check_eq "#4769 a branch run of another head is not this pull request's" "3" "$(field "$out" runs)"
rm -rf "$WORK/over"

# GitHub not answering is a fault said in one line, never a price of zero.
: > "$WORK/gh-down"
out="$(PATH="$BIN:$PATH" bash "$MA" price acme/widget 4766)"; rc=$?
check_eq "#4769 an unreadable pull request exits 1" "1" "$rc"
check "#4769 saying it is unread" "unread " "$out"
check_eq "#4769 in one line" "1" "$(printf '%s\n' "$out" | grep -c .)"
rm -f "$WORK/gh-down"

out="$(bash "$MA" price nonsense)"; rc=$?
check_eq "#4769 a bad call exits 2" "2" "$rc"
out="$(bash "$MA" no-such-subcommand)"; rc=$?
check_eq "#4769 an unknown subcommand exits 2" "2" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
