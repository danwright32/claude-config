#!/usr/bin/env bash
# Tests for lib/merge-ahead.sh (claude-config#4769): the pricing rule (billed minutes per merged pull
# request, each job rounded up and priced at its runner's rate from the rate table, counted in Linux
# minutes, self hosted jobs at 0 and reported apart, every page read, a call count and a limit on it,
# and an unreadable answer that is never a zero), the billing source, the check against the bill
# (claude-config#4833), and the eligibility predicate, a pure function judged clause by clause. GitHub is a fake gh on PATH answering from
# fixture files, so nothing reaches the network, and every call it gets is logged.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# A wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MA="$DIR/lib/merge-ahead.sh"
. "$DIR/lib/fifo-gate.sh" || { echo "FAIL: $(basename "$0"): lib/fifo-gate.sh could not be read, so its gates would have no ceiling."; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:2000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

# --- the fake gh: "gh api [-X GET] <endpoint> [-f k=v]..." answers the file named after the endpoint
# in $FX, with every character but letters and digits made _, or fails when <name>.fail is there.
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export FX="$WORKDIR/fx"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh).
export GHA_FAKE_LOG_LIB="$DIR/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
# Checkpoints in the suite's own folder; every wait and retry recorded, never slept (L524). The
# recording sleep is a stand in for GitHub's reset too: it puts the allowance back.
export GH_ALLOWANCE_CHECKPOINT_DIR="$WORKDIR/checkpoints"
export GH_ALLOWANCE_SLEEP="$WORKDIR/bin/fake-sleep"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GHA_CHECKPOINT GH_ALLOWANCE_NOTICE_FD GHA_FAKE_REMAINING_FILE 2>/dev/null || true
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/gh-calls"
[ "${1:-}" = api ] || { echo "fake gh: only api is faked" >&2; exit 3; }
shift
ep=""
while [ $# -gt 0 ]; do
  case "$1" in -X|-f|-F|-H) shift 2 ;; *) [ -z "$ep" ] && ep="$1"; shift ;; esac
done
key="$(printf '%s' "$ep" | tr -c 'A-Za-z0-9' '_')"
# <name>.502 answers HTTP 502 with gh's log of it, so the helper sees a server error.
# <name>.502once answers so once, and then as the endpoint's own file says.
once=""; [ ! -e "$FX/$key.502once" ] || { once=1; rm -f "$FX/$key.502once"; }
# GHA_FAKE_REFUSE=1 refuses every call for the rate limit, a 403 as the allowance names.
if [ -n "${GHA_FAKE_REFUSE:-}" ]; then
  GHA_FAKE_STATUS="403 Forbidden"; . "$GHA_FAKE_LOG_LIB" && gha_fake_log
  printf '%s' '{"message":"API rate limit exceeded"}'; echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1
fi
[ -e "$FX/$key.502" ] || [ -n "$once" ] && GHA_FAKE_STATUS="502 Bad Gateway"
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
[ -e "$FX/$key.502" ] || [ -n "$once" ] && { printf '%s' '{"message":"Server Error"}'; echo "gh: Server Error (HTTP 502)" >&2; exit 1; }
[ -e "$FX/$key.fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
# GitHub's own answer for a path that is not there, read with gh 2.89 on 2026-12-09.
[ -e "$FX/$key.404" ] && { printf '%s' '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
[ -e "$FX/$key" ] && { cat "$FX/$key"; exit 0; }
echo "fake gh: unexpected call $ep" >&2; exit 3
EOS
chmod +x "$BIN/gh"
cat > "$BIN/fake-sleep" <<'EOS'
#!/usr/bin/env bash
printf '%s after %s\n' "$1" "$(grep -c . "$FX/gh-calls" 2>/dev/null || echo 0)" >> "$FX/sleeps"
[ -z "${GHA_FAKE_REMAINING_FILE:-}" ] || echo 5000 > "$GHA_FAKE_REMAINING_FILE"
EOS
chmod +x "$BIN/fake-sleep"
export PATH="$BIN:$PATH"
key(){ printf '%s' "$1" | tr -c 'A-Za-z0-9' '_'; }
put(){ printf '%s' "$2" > "$FX/$(key "$1")"; }
breaks(){ : > "$FX/$(key "$1").fail"; }
calls(){ grep -c . "$FX/gh-calls" 2>/dev/null || echo 0; }
# The line's state on this Mac (claude-config#4770) is kept in the suite's own folder, emptied with
# the fixtures, so no case reads or writes this Mac's own.
export MWR_LINE_DIR="$WORKDIR/line"
reset(){ rm -rf "$FX" "$MWR_LINE_DIR" "$GH_ALLOWANCE_CHECKPOINT_DIR"; mkdir -p "$FX"; }

R=acme/widget
S=2026-11-01T00:00:00Z; U=2026-11-08T00:00:00Z
runs_ep(){ printf 'repos/%s/actions/runs?created=%s..%s&per_page=100&page=%s' "$R" "$S" "$U" "$1"; }
jobs_ep(){ printf 'repos/%s/actions/runs/%s/jobs?filter=all&per_page=100&page=%s' "$R" "$1" "$2"; }
job(){ # job <started> <completed> [<labels json>] [<runner group>] [<runner name>] [<status>] [<runner group id>]
  jq -nc --arg s "$1" --arg c "$2" --argjson l "${3:-[\"ubuntu-latest\"]}" --arg g "${4:-GitHub Actions}" --arg n "${5:-GitHub Actions 7}" --arg st "${6:-completed}" --arg gid "${7:-}" \
    '{status: $st, started_at: $s, completed_at: (if $c == "" then null else $c end), labels: $l, runner_group_name: $g, runner_name: $n}
     + (if $gid == "" then {} else {runner_group_id: ($gid | tonumber)} end)'
}
jobs_page(){ # jobs_page <total> <job>...
  local t="$1"; shift
  printf '%s\n' "$@" | jq -sc --argjson t "$t" '{total_count: $t, jobs: .}'
}
T0=2026-11-02T10:00:00Z
REPO_PRIVATE='{"default_branch":"main","private":true,"owner":{"type":"Organization"}}'
REPO_PUBLIC='{"default_branch":"main","private":false,"owner":{"type":"Organization"}}'
HOSTED_EP='orgs/acme/actions/hosted-runners?per_page=100&page=1'
RATES_READ="$(jq -r .read "$DIR/lib/github-runner-rates.json")"
world(){ # a window of three runs over two pages, six jobs, four merged pull requests
  reset
  put "$(runs_ep 1)" '{"total_count":3,"workflow_runs":[{"id":101},{"id":102}]}'
  put "$(runs_ep 2)" '{"total_count":3,"workflow_runs":[{"id":103}]}'
  put "repos/$R" "$REPO_PRIVATE"
  put "search/issues" '{"total_count":4,"items":[]}'
  # The owner's larger runners, read only because a job ran on a runner no GitHub label names.
  put "$HOSTED_EP" '{"total_count":0,"runners":[]}'
  # Run 101's jobs over two pages: 61s (2 min), 60s (1 min), and a self hosted job of 125s (3 min). Fixture
  # times this test sets, not measured.
  put "$(jobs_ep 101 1)" "$(jobs_page 3 "$(job $T0 2026-11-02T10:01:01Z)" "$(job $T0 2026-11-02T10:01:00Z)")"
  put "$(jobs_ep 101 2)" "$(jobs_page 3 "$(job $T0 2026-11-02T10:02:05Z '["self-hosted","linux"]' Default box-1)")"
  # Run 102: a skipped job (0s, 0 min), and a 59s job on a runner in a group of its own, group 99,
  # which holds none of the owner's larger runners (1 min, self hosted). Fixture times, not measured.
  put "$(jobs_ep 102 1)" "$(jobs_page 2 "$(job $T0 $T0)" "$(job $T0 2026-11-02T10:00:59Z '["build"]' "Our runners" build-box-1 completed 99)")"
  # Run 103: an hour and a second (61 min), a fixture time, not measured.
  put "$(jobs_ep 103 1)" "$(jobs_page 1 "$(job $T0 2026-11-02T11:00:01.000Z)")"
}
price(){ bash "$MA" price --repo "$R" --since "$S" --until "$U" 2>"$WORKDIR/stderr"; }

# =================================================================================================
# 1. The price of a window: every run on every page, every job of every attempt on every page, each
#    rounded up, self hosted at 0 and counted apart, divided by the merged pull requests.
# =================================================================================================
world
out="$(price)"; rc=$?
check_eq "#4769 price answers with exit 0" "0" "$rc"
check_eq "#4833 a Linux only window reads 16.00 billed minutes per merged pull request, as main read it before runners were priced (price: 16.00 billed=64), with its \$0.384 beside it" \
  "price: 16.00 billed=64 usd=0.384 list_usd=0.384 minutes=64 free_minutes=0 selfhosted_minutes=4 runs=3 jobs=6 merged=4 skus=actions_linux:64 calls=9 source=jobs rates=$RATES_READ window=$S..$U" "$out"
check "#4833 a job on a runner no GitHub label names sends it to the owner's larger runners, once" "$HOSTED_EP" "$(cat "$FX/gh-calls")"
check_eq "#4769 the result is one line" "1" "$(printf '%s\n' "$out" | grep -c .)"
check "#4769 the second page of runs was read" "page=2" "$(grep 'actions/runs?created' "$FX/gh-calls")"
check "#4769 and the second page of a run's jobs" "runs/101/jobs?filter=all&per_page=100&page=2" "$(cat "$FX/gh-calls")"
check "#4769 the jobs of every attempt are asked for" "filter=all" "$(grep -m 1 '/jobs' "$FX/gh-calls")"
check "#4769 merged pull requests are counted into the default branch, in the window" "q=repo:$R is:pr is:merged base:main merged:$S..$U" "$(grep search "$FX/gh-calls")"
check_eq "#4769 the call count printed is the calls made" "9" "$(calls)"

# Under the allowance floor (#4841) a price stops at its next call and answers unreadable for that
# reason, exit 0 as every answer here is, saying why on stderr; never a price of what it had read.
world
out="$(GH_ALLOWANCE_WAIT=0 GHA_FAKE_ALLOWANCE="core 300" price)"; rc=$?
check_eq "#4841 under the allowance floor a price is unreadable for the floor, after the one call" "price: unreadable allowance-floor calls=1|0" "$out|$rc"
check "#4841 ... saying why on stderr" "STOPPED FOR THE GITHUB ALLOWANCE: merge-ahead price stopped" "$(cat "$WORKDIR/stderr")"
check_eq "#4841 ... and GitHub was asked once" "1" "$(calls)"
# A call GitHub refuses for the rate limit was made, though it returns 75 as one the stop held does.
world
out="$(GH_ALLOWANCE_WAIT=0 GHA_FAKE_REFUSE=1 GHA_FAKE_ALLOWANCE="core 0" price)"
check_eq "#4830 a price whose first call GitHub refuses for the rate limit counts that call" "price: unreadable allowance-floor calls=1|1" "$out|$(calls)"

# One run prices the whole window (#4830): under the floor part way, a price waits for GitHub's reset
# and carries on, rather than stopping. The allowance runs down a call at a time from 502, so the
# fourth answer leaves it under the floor of 500; the reset puts it back.
WHOLE="price: 16.00 billed=64 usd=0.384 list_usd=0.384 minutes=64 free_minutes=0 selfhosted_minutes=4 runs=3 jobs=6 merged=4 skus=actions_linux:64 calls=9 source=jobs rates=$RATES_READ window=$S..$U"
world; echo 502 > "$FX/remaining"
out="$(GH_ALLOWANCE_NOW=1796938000 GHA_FAKE_ALLOWANCE="core 0 5000 1796938557" GHA_FAKE_REMAINING_FILE="$FX/remaining" price)"; rc=$?
check_eq "#4830 a price that goes under the floor part way waits and finishes in one run, the same price" "$WHOLE|0" "$out|$rc"
check_eq "#4830 ... waiting once, for the reset, after the fourth call and before the fifth" "562 after 4" "$(cat "$FX/sleeps" 2>/dev/null)"
check "#4830 ... saying it waits, on stderr" "gh-allowance: waiting until 4:35 PM ET" "$(cat "$WORKDIR/stderr")"
check_eq "#4830 ... and its checkpoint is closed once it answers" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-ahead-price/ 2>/dev/null)"

# Stopped (GH_ALLOWANCE_WAIT=0) and run again: it picks up from its checkpoint, asking GitHub only
# for what it had not read, and gives the same price.
world; echo 502 > "$FX/remaining"
out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_NOW=1796938000 GHA_FAKE_ALLOWANCE="core 0 5000 1796938557" GHA_FAKE_REMAINING_FILE="$FX/remaining" price)"
check_eq "#4830 a price stopped at the floor without the wait is unreadable for the floor" "price: unreadable allowance-floor calls=4" "$out"
check "#4830 ... and says it picks up from its checkpoint" "picks up from its checkpoint" "$(cat "$WORKDIR/stderr")"
# The checkpoint's age is read on the helper's clock, so a run again on the real clock would find
# the pinned first run more than a day old, once the real date passes it, and start afresh.
AGAIN=1796938600
out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_NOW=$AGAIN price)"
check_eq "#4830 run again, it gives the same price, counting as calls only the five it asked" "${WHOLE/calls=9/calls=5}" "$out"
check_eq "#4830 ... nine calls over both runs, as one whole run makes" "9" "$(calls)"
check "#4830 ... saying it resumed" "price resumes the run started at" "$(cat "$WORKDIR/stderr")"

# Two prices with the same arguments at once: the second is unreadable, asking nothing, while the
# first lives.
world; echo 502 > "$FX/remaining"
GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_NOW=1796938000 GHA_FAKE_ALLOWANCE="core 0 5000 1796938557" GHA_FAKE_REMAINING_FILE="$FX/remaining" price >/dev/null
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-ahead-price/*)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 a price stopped at the floor lets go of its checkpoint's lock, keeping the folder" "gone|kept" "$([ -e "$lock" ] && echo left || echo gone)|$([ -d "$ck" ] && echo kept || echo gone)"
printf '%s\n' "$$" > "$lock"; : > "$FX/gh-calls"
out="$(GH_ALLOWANCE_WAIT=0 GH_ALLOWANCE_NOW=$AGAIN price)"
check_eq "#4830 a price whose checkpoint another live run holds is unreadable for it, before any call" "price: unreadable another-run $$ calls=0" "$out"
check "#4830 ... the helper saying which run and what to do" "another run (pid $$) has the checkpoint" "$(cat "$WORKDIR/stderr")"
check_eq "#4830 ... asking GitHub nothing" "0" "$(grep -c . "$FX/gh-calls")"
check_eq "#4830 ... and leaving the first run's checkpoint" "yes" "$([ -f "$ck/started" ] && echo yes || echo no)"
rm -f "$lock"

# A server error on every try is named in the unreadable answer, and never waited on as a reset.
world; : > "$FX/$(key "$(jobs_ep 102 1)").502"
out="$(GHA_FAKE_ALLOWANCE="core 4000" price)"
check_eq "#4830 a run's jobs GitHub answers 502 on every try are unreadable, naming the server error" \
  "price: unreadable api-error jobs of run 102 (GitHub answered HTTP 502 on each of 4 tries) calls=10" "$out"
check_eq "#4830 ... tried four times, waiting 2, 8 and 32 seconds, never for a reset" "2 after 7|8 after 8|32 after 9" "$(tr '\n' '|' < "$FX/sleeps" | sed 's/|$//')"
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-ahead-price/* 2>/dev/null)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 ... and the checkpoint is kept, so the good answers are not lost, with its lock let go" "kept|gone" "$([ -n "$ck" ] && [ -f "$ck/started" ] && echo kept || echo gone)|$([ -e "$lock" ] && echo left || echo gone)"
rm -f "$FX/$(key "$(jobs_ep 102 1)").502"; : > "$FX/gh-calls"
out="$(GHA_FAKE_ALLOWANCE="core 4000" price)"
check_eq "#4830 run again once GitHub answers, it gives the whole price, counting the three it asked" "${WHOLE/calls=9/calls=3}|3" "$out|$(grep -c . "$FX/gh-calls")"
check "#4830 ... beginning with the read that failed" "runs/102/jobs" "$(head -1 "$FX/gh-calls")"
check_eq "#4830 ... and closing the checkpoint once whole" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/merge-ahead-price/ 2>/dev/null)"

# Rounding, alone, through price-runs: 1s is 1 minute, 60s is 1, 61s is 2, 0s is 0 (fixture times,
# not measured).
reset; put "repos/$R" "$REPO_PRIVATE"
put "$(jobs_ep 7 1)" "$(jobs_page 4 "$(job $T0 2026-11-02T10:00:01Z)" "$(job $T0 2026-11-02T10:01:00Z)" "$(job $T0 2026-11-02T10:01:01Z)" "$(job $T0 $T0)")"
out="$(bash "$MA" price-runs --repo "$R" --runs 7)"; rc=$?
check_eq "#4769 each job is rounded up to whole minutes: 1 + 1 + 2 + 0" "price-runs: billed=4 usd=0.024 list_usd=0.024 minutes=4 free_minutes=0 selfhosted_minutes=0 runs=1 jobs=4 skus=actions_linux:4 calls=2 rates=$RATES_READ" "$out"
check_eq "#4769 price-runs answers with exit 0" "0" "$rc"
# Self hosted, alone: priced at 0, its rounded minutes reported apart.
reset; put "repos/$R" "$REPO_PRIVATE"
put "$(jobs_ep 8 1)" "$(jobs_page 2 "$(job $T0 2026-11-02T10:05:00Z '["Self-Hosted","macOS"]' Default mac-1)" "$(job $T0 2026-11-02T10:02:00Z)")"
out="$(bash "$MA" price-runs --repo "$R" --runs 8)"
check_eq "#4769 a self hosted job (by its labels) is billed 0 and its 5 minutes reported apart" "price-runs: billed=2 usd=0.012 list_usd=0.012 minutes=2 free_minutes=0 selfhosted_minutes=5 runs=1 jobs=2 skus=actions_linux:2 calls=2 rates=$RATES_READ" "$out"
# A named run listed twice is priced once.
out="$(bash "$MA" price-runs --repo "$R" --runs 8,8)"
check_eq "#4769 a run named twice is priced once" "price-runs: billed=2 usd=0.012 list_usd=0.012 minutes=2 free_minutes=0 selfhosted_minutes=5 runs=1 jobs=2 skus=actions_linux:2 calls=2 rates=$RATES_READ" "$out"

# =================================================================================================
# 1b. Each job at GitHub's rate for its runner (claude-config#4833): the rate table's own facts, each
#     label GitHub lists priced at the one rate it names, a public repository's standard runners free,
#     a larger runner priced from the owner's list, and a runner it cannot price refused, never 1x.
# =================================================================================================
RATES="$DIR/lib/github-runner-rates.json"
check_eq "#4833 the rate table is JSON" "object" "$(jq -r type "$RATES" 2>/dev/null)"
check_eq "#4833 the rate table says the day GitHub's price list was read" "true" "$(jq -r '.read | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")' "$RATES")"
check_eq "#4833 and where it was read" "https://docs.github.com/en/billing/reference/actions-runner-pricing" "$(jq -r .source "$RATES")"
check_eq "#4833 every rate is a positive whole number of tenths of a cent a minute, as GitHub writes them" "[]" \
  "$(jq -c '[.skus[] | select((.usd_per_minute | type) != "number" or .usd_per_minute <= 0 or ((.usd_per_minute * 1000 | round) - .usd_per_minute * 1000 | fabs) > 0.000001) | .sku]' "$RATES")"
check_eq "#4833 every SKU is named once" "[]" "$(jq -c '[.skus | group_by(.sku)[] | select(length > 1) | .[0].sku]' "$RATES")"
check_eq "#4833 no two larger runner SKUs share a machine, so the owner's runner list names one rate" "[]" \
  "$(jq -c '[.skus | map(select((.labels | length) == 0)) | group_by([.os, .arch, .cores, .gpu])[] | select(length > 1) | map(.sku)]' "$RATES")"
check_eq "#4833 macOS, Windows and Linux are at GitHub's rates as read" "0.006 0.010 0.062" "$(jq -r '[.skus[] | select(.sku == "actions_linux" or .sku == "actions_windows" or .sku == "actions_macos") | .usd_per_minute] | sort | map(tostring | if test("^0\\.0[0-9]$") then . + "0" else . end) | join(" ")' "$RATES")"

# Every label GitHub's hosted runner page listed on the read date, one minute each, in one run.
lab(){ job $T0 2026-11-02T10:01:00Z "[\"$1\"]"; }
labels_run(){
  local l all=()
  for l in ubuntu-latest ubuntu-24.04 ubuntu-22.04 ubuntu-26.04 ubuntu-slim ubuntu-24.04-arm ubuntu-22.04-arm ubuntu-26.04-arm \
    windows-latest windows-2025 windows-2025-vs2026 windows-2022 windows-11-arm windows-11-vs2026-arm \
    macos-15-intel macos-26-intel macos-latest macos-15 macos-26 xcode-27 macos-latest-large macos-15-large macos-latest-xlarge macos-26-xlarge; do
    all+=("$(lab "$l")")
  done
  put "$(jobs_ep 9 1)" "$(jobs_page "${#all[@]}" "${all[@]}")"
}
reset; put "repos/$R" "$REPO_PRIVATE"; labels_run
out="$(bash "$MA" price-runs --repo "$R" --runs 9)"
check_eq "#4833 every label GitHub lists is priced at the one SKU it names, with no call for larger runners" \
  "price-runs: billed=138.50 usd=0.831 list_usd=0.831 minutes=24 free_minutes=0 selfhosted_minutes=0 runs=1 jobs=24 skus=actions_linux:4,actions_linux_arm:3,actions_linux_slim:1,actions_macos:6,actions_windows:4,actions_windows_arm:2,macos_l:2,macos_xl:2 calls=2 rates=$RATES_READ" "$out"
# The same run in a public repository: the standard runners are free, the larger macOS ones are not.
reset; put "repos/$R" "$REPO_PUBLIC"; labels_run
out="$(bash "$MA" price-runs --repo "$R" --runs 9)"
check_eq "#4833 in a public repository the standard runners are free and said apart, the larger ones billed" \
  "price-runs: billed=59.67 usd=0.358 list_usd=0.831 minutes=24 free_minutes=20 selfhosted_minutes=0 runs=1 jobs=24 skus=actions_linux:4,actions_linux_arm:3,actions_linux_slim:1,actions_macos:6,actions_windows:4,actions_windows_arm:2,macos_l:2,macos_xl:2 calls=2 rates=$RATES_READ" "$out"

# A macOS minute in Linux minutes: $0.062 over $0.006, about 10.3 at the rates read.
reset; put "repos/$R" "$REPO_PRIVATE"
put "$(jobs_ep 12 1)" "$(jobs_page 2 "$(job $T0 2026-11-02T10:01:00Z '["macos-15"]')" "$(job $T0 2026-11-02T10:01:00Z)")"
out="$(bash "$MA" price-runs --repo "$R" --runs 12)"
check "#4833 one macOS minute and one Linux minute read 11.33 Linux minutes, a macOS minute about 10.3 at today's rates" "price-runs: billed=11.33 usd=0.068 " "$out"

# A larger runner carries its owner's name for it, in a runner group of its own: priced from the
# owner's hosted runner list by platform and cores, never read as self hosted or as 1x.
larger_world(){
  reset; put "repos/$R" "$REPO_PRIVATE"
  put "$(jobs_ep 10 1)" "$(jobs_page 3 "$(job $T0 2026-11-02T10:10:00Z '["big-linux"]' 'Larger runners' 'big-linux_1a2b')" \
    "$(job $T0 2026-11-02T10:05:00Z '["arm-win"]' 'Larger runners' 'arm-win_3c4d')" "$(job $T0 2026-11-02T10:01:00Z)")"
  put "$HOSTED_EP" '{"total_count":2,"runners":[{"id":1,"name":"big-linux","platform":"linux-x64","machine_size_details":{"id":"8-core","cpu_cores":8,"memory_gb":32,"storage_gb":300}},{"id":2,"name":"arm-win","platform":"win-arm64","machine_size_details":{"id":"4-core","cpu_cores":4,"memory_gb":16,"storage_gb":150}}]}'
}
larger_world
out="$(bash "$MA" price-runs --repo "$R" --runs 10)"
check_eq "#4833 a larger Linux runner of 8 cores and a Windows arm one of 4 are priced at their SKUs" \
  "price-runs: billed=49.33 usd=0.296 list_usd=0.296 minutes=16 free_minutes=0 selfhosted_minutes=0 runs=1 jobs=3 skus=actions_linux:1,linux_8_core:10,windows_4_core_arm:5 calls=3 rates=$RATES_READ" "$out"
larger_world; put "$HOSTED_EP" '{"total_count":1,"runners":[{"id":1,"name":"big-linux","platform":"linux-x64","machine_size_details":{"id":"8-core-gpu","cpu_cores":8,"memory_gb":32,"storage_gb":300}}]}'
out="$(bash "$MA" price-runs --repo "$R" --runs 10)"
check_eq "#4833 a larger runner whose machine has no rate in the table is unknown, and so is one the list lacks whose job names no group: refused, never 0 or 1x" \
  "price-runs: unreadable unknown-runner 2 big-linux,arm-win calls=3" "$out"
larger_world; breaks "$HOSTED_EP"
out="$(bash "$MA" price-runs --repo "$R" --runs 10)"; rc=$?
check_eq "#4833 an organization's runner list it cannot read is an api-error naming the list, never read as unknown runners" \
  "price-runs: unreadable api-error hosted runners of acme calls=3|0" "$out|$rc"
larger_world; put "repos/$R" '{"default_branch":"main","private":true,"owner":{"type":"User"}}'
out="$(bash "$MA" price-runs --repo "$R" --runs 10)"
check_eq "#4769 a personal account has no larger runners, so a runner in a group of its own is self hosted, with no list read" \
  "price-runs: billed=1 usd=0.006 list_usd=0.006 minutes=1 free_minutes=0 selfhosted_minutes=15 runs=1 jobs=3 skus=actions_linux:1 calls=2 rates=$RATES_READ" "$out"
# A job sent to a runner group rather than a runner's name: priced by the group's larger runners when
# they are all one SKU, unknown when they differ or when the job names no group, and self hosted only
# in a group that holds none of them.
group_world(){ # group_world <runner group id of the job, or empty>
  reset; put "repos/$R" "$REPO_PRIVATE"
  put "$(jobs_ep 13 1)" "$(jobs_page 1 "$(job $T0 2026-11-02T10:02:00Z '["linux-pool"]' Pool pool_9f completed "$1")")"
  put "$HOSTED_EP" '{"total_count":4,"runners":[
    {"id":1,"name":"eight-a","runner_group_id":7,"platform":"linux-x64","machine_size_details":{"id":"8-core","cpu_cores":8,"memory_gb":32,"storage_gb":300}},
    {"id":2,"name":"eight-b","runner_group_id":7,"platform":"linux-x64","machine_size_details":{"id":"8-core","cpu_cores":8,"memory_gb":32,"storage_gb":300}},
    {"id":3,"name":"mixed-a","runner_group_id":8,"platform":"linux-x64","machine_size_details":{"id":"4-core","cpu_cores":4,"memory_gb":16,"storage_gb":150}},
    {"id":4,"name":"mixed-b","runner_group_id":8,"platform":"linux-x64","machine_size_details":{"id":"8-core","cpu_cores":8,"memory_gb":32,"storage_gb":300}}]}'
}
group_world 7; out="$(bash "$MA" price-runs --repo "$R" --runs 13)"
check "#4833 a job in a group of larger runners all of one SKU is priced at it, never 0 as self hosted" "skus=linux_8_core:2 " "$out"
group_world 8; out="$(bash "$MA" price-runs --repo "$R" --runs 13)"
check_eq "#4833 a job in a group of larger runners of different SKUs is unknown" "price-runs: unreadable unknown-runner 1 linux-pool calls=3" "$out"
group_world ""; out="$(bash "$MA" price-runs --repo "$R" --runs 13)"
check_eq "#4833 a job in a group of its own that names no group id is unknown, never 0" "price-runs: unreadable unknown-runner 1 linux-pool calls=3" "$out"
group_world 9; out="$(bash "$MA" price-runs --repo "$R" --runs 13)"
check "#4769 a job in a group holding none of the owner's larger runners is self hosted, at 0 and said apart" "selfhosted_minutes=2 " "$out"

reset; put "repos/$R" "$REPO_PRIVATE"; put "$HOSTED_EP" '{"total_count":0,"runners":[]}'
put "$(jobs_ep 11 1)" "$(jobs_page 3 "$(job $T0 2026-11-02T10:03:00Z '["ubuntu-weird"]')" "$(job $T0 $T0 '["nobody-knows"]')" "$(job $T0 2026-11-02T10:01:00Z)")"
out="$(bash "$MA" price-runs --repo "$R" --runs 11)"
check_eq "#4833 a label on GitHub's own runners that no pattern names is unknown, never priced at the Linux rate" \
  "price-runs: unreadable unknown-runner 1 ubuntu-weird calls=3" "$out"
check_eq "#4833 and a job that never ran (0 minutes) needs no rate, so is not named" "0" "$(printf '%s' "$out" | grep -c nobody-knows)"
reset; put "repos/$R" '{"default_branch":"main"}'; put "$(jobs_ep 11 1)" "$(jobs_page 1 "$(job $T0 2026-11-02T10:01:00Z)")"
out="$(bash "$MA" price-runs --repo "$R" --runs 11)"
check_eq "#4833 a repository answer that does not say whether it is private is unreadable, never priced as either" \
  "price-runs: unreadable api-error repository calls=1" "$out"

# =================================================================================================
# 2. Every way it cannot price, each an answer with exit 0 and never a zero.
# =================================================================================================
world; breaks "$(runs_ep 1)"
out="$(price)"; rc=$?
check_eq "#4769 an API error answers unreadable, exit 0" "0" "$rc"
check_eq "#4769 an API error reading the runs is unreadable, naming what failed" "price: unreadable api-error workflow runs calls=1" "$out"

world; breaks "$(runs_ep 2)"
out="$(price)"
check_eq "#4769 a second page of runs that fails is unreadable, never a price of the first page" "price: unreadable api-error workflow runs calls=2" "$out"

world; breaks "$(jobs_ep 101 2)"
out="$(price)"
check_eq "#4769 a second page of jobs that fails is unreadable" "price: unreadable api-error jobs of run 101 calls=6" "$out"

world; put "$(jobs_ep 101 2)" "$(jobs_page 3)"
out="$(price)"
check_eq "#4769 a page of jobs that comes back short of GitHub's count is unreadable" "price: unreadable jobs-incomplete run 101 calls=6" "$out"

world; put "search/issues" '{"total_count":0,"items":[]}'
out="$(price)"; rc=$?
check_eq "#4769 no merged pull requests is unreadable, never a division by zero" "price: unreadable no-merged-pull-requests calls=4" "$out"
check_eq "#4769 and exits 0" "0" "$rc"

world; put "search/issues" '{"message":"API rate limit exceeded"}'
out="$(price)"
check_eq "#4769 a search answer with no count is unreadable" "price: unreadable api-error merged pull requests calls=4" "$out"

world; put "$(jobs_ep 103 1)" "$(jobs_page 1 "$(job $T0 '' '["ubuntu-latest"]' 'GitHub Actions' 'GitHub Actions 7' in_progress)")"
out="$(price)"
check_eq "#4769 a job still running is unreadable, since its minutes are not known yet" "price: unreadable unfinished-jobs 1 calls=8" "$out"

# =================================================================================================
# 3. The cost is bounded: a window of more runs than the limit is refused at the first call.
# =================================================================================================
world; put "$(runs_ep 1)" '{"total_count":501,"workflow_runs":[{"id":101}]}'
out="$(price)"
check_eq "#4769 above the default limit of 500 runs it refuses after one call, naming the count" "price: unreadable too-many-runs 501 limit=500 calls=1" "$out"
check_eq "#4769 and reads no job" "0" "$(grep -c '/jobs' "$FX/gh-calls")"

world
out="$(MERGE_AHEAD_PRICE_MAX_RUNS=2 price)"
check_eq "#4769 MERGE_AHEAD_PRICE_MAX_RUNS sets the limit" "price: unreadable too-many-runs 3 limit=2 calls=1" "$out"
out="$(MERGE_AHEAD_PRICE_MAX_RUNS=3 price)"
check "#4769 a window at the limit is priced" "price: 16.00 " "$out"

world; put "$(runs_ep 1)" '{"total_count":1001,"workflow_runs":[{"id":101}]}'
out="$(MERGE_AHEAD_PRICE_MAX_RUNS=5000 price)"
check_eq "#4769 the limit is never above 1000, the most runs GitHub lists for a created filter" "price: unreadable too-many-runs 1001 limit=1000 calls=1" "$out"

# =================================================================================================
# 4. The billing source: one call per month, the repository's Actions minutes on the window's days.
# =================================================================================================
BS=2026-11-29T00:00:00Z; BU=2026-12-02T00:00:00Z
usage(){ # usage <date> <repo> <quantity> [<unit>] [<sku>] [<price per unit>]: GitHub's item, its gross amount the quantity at the price
  jq -nc --arg d "$1" --arg r "$2" --argjson q "$3" --arg u "${4:-Minutes}" --arg k "${5:-Actions Linux}" --argjson p "${6:-0.006}" \
    '{date: $d, product: "actions", sku: $k, quantity: $q, unitType: $u, pricePerUnit: $p, grossAmount: ($q * $p), discountAmount: 0, netAmount: ($q * $p), repositoryName: $r}'
}
billing_world(){
  reset
  put "repos/$R" "$REPO_PRIVATE"
  put "search/issues" '{"total_count":5,"items":[]}'
  put "organizations/acme/settings/billing/usage?year=2026&month=11" "$(jq -sc '{usageItems: .}' <(usage 2026-11-28T00:10:00Z widget 1000) <(usage 2026-11-29T00:52:54Z widget 30) <(usage 2026-11-30T01:00:00Z widget 12) <(usage 2026-11-30T01:00:00Z gadget 400) <(usage 2026-11-30T00:00:00Z widget 9 GigabyteHours))"
  put "organizations/acme/settings/billing/usage?year=2026&month=12" "$(jq -sc '{usageItems: .}' <(usage 2026-12-01T03:00:00Z widget 8) <(usage 2026-12-02T03:00:00Z widget 500))"
}
billing_world
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"; rc=$?
check_eq "#4833 billing: 30 + 12 + 8 Linux minutes over 5 merged read 10.00 billed minutes, as main read them (price: 10.00 billed=50), with GitHub's amounts beside" \
  "price: 10.00 billed=50 usd=0.300 list_usd=0.300 net_usd=0.300 minutes=50 free_minutes=unmeasured selfhosted_minutes=unmeasured runs=unmeasured jobs=unmeasured merged=5 skus=actions_linux:50 prices=actions_linux:0.006 calls=4 source=billing rates=github-bill window=$BS..$BU" "$out"
check_eq "#4769 billing answers with exit 0" "0" "$rc"
billing_world
out="$(bash "$MA" price --repo "$R" --since 2026-11-29T00:00:00Z --until 2026-12-01T00:00:00Z --source billing)"
check "#4769 billing: a window ending at a month's start reads no call for that month" "minutes=42 " "$out"
check_eq "#4769 and so makes one billing call" "1" "$(grep -c 'billing/usage' "$FX/gh-calls" | tail -1)"
out="$(bash "$MA" price --repo "$R" --since 2026-11-29T06:00:00Z --until "$BU" --source billing)"
check_eq "#4769 billing: a window not of whole UTC days is unreadable, since usage is dated by day" "price: unreadable window-not-whole-days calls=0" "$out"
billing_world; breaks "organizations/acme/settings/billing/usage?year=2026&month=11"
put "users/acme/settings/billing/usage?year=2026&month=11" "$(jq -sc '{usageItems: .}' <(usage 2026-11-29T00:52:54Z widget 3))"
put "users/acme/settings/billing/usage?year=2026&month=12" '{"usageItems":[]}'
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4769 billing: a personal account's report is read under users/" "price: 0.60 billed=3 usd=0.018 " "$out"
billing_world; breaks "organizations/acme/settings/billing/usage?year=2026&month=12"
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check_eq "#4769 billing: a month that cannot be read is unreadable, never a partial sum" "price: unreadable api-error billing usage 2026-12 calls=4" "$out"
billing_world; put "organizations/acme/settings/billing/usage?year=2026&month=12" '{"message":"Must have admin rights"}'
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check_eq "#4769 billing: an answer with no usage items is unreadable, never zero" "price: unreadable api-error billing usage 2026-12 calls=4" "$out"
billing_world
put "organizations/acme/settings/billing/usage?year=2026&month=12" "$(jq -sc '{usageItems: .}' <(usage 2026-12-01T03:00:00Z widget 8) <(usage 2026-12-01T05:00:00Z widget 4 Minutes "Actions macOS" 0.062))"
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4833 billing: each SKU's minutes and price are said, and its amounts summed in dollars, a macOS minute at GitHub's own price" \
  "billed=91.33 usd=0.548 list_usd=0.548 net_usd=0.548 minutes=54 free_minutes=unmeasured selfhosted_minutes=unmeasured runs=unmeasured jobs=unmeasured merged=5 skus=actions_linux:50,actions_macos:4 prices=actions_linux:0.006,actions_macos:0.062 " "$out"
# One line of 30 Linux minutes, $0.180 gross, discounted in part or in full.
disc_world(){ # disc_world <repository answer> <discount>
  billing_world; put "repos/$R" "$1"
  put "organizations/acme/settings/billing/usage?year=2026&month=11" "$(jq -sc --argjson d "$2" '{usageItems: [.[] | .discountAmount = $d | .netAmount = (.grossAmount - $d)]}' <(usage 2026-11-29T00:52:54Z widget 30))"
  put "organizations/acme/settings/billing/usage?year=2026&month=12" '{"usageItems":[]}'
}
disc_world "$REPO_PRIVATE" 0.06
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4833 billing: a private repository's line discounted in part (included minutes) still reads its gross minutes, and usd what was paid" \
  "price: 6.00 billed=30 usd=0.120 list_usd=0.180 net_usd=0.120 minutes=30 " "$out"
disc_world "$REPO_PRIVATE" 0.18
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4833 billing: a private repository's line discounted in full by included minutes still reads its gross minutes, never 0" \
  "price: 6.00 billed=30 usd=0.000 list_usd=0.180 net_usd=0.000 minutes=30 " "$out"
disc_world "$REPO_PUBLIC" 0.18
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4833 billing: a public repository's line discounted in full (free standard runners) reads 0, as the jobs source reads it, with the gross beside" \
  "price: 0.00 billed=0 usd=0.000 list_usd=0.180 net_usd=0.000 minutes=30 " "$out"
disc_world "$REPO_PUBLIC" 0
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check "#4833 billing: a public repository's line with no discount (a larger runner) reads its gross minutes" \
  "price: 6.00 billed=30 usd=0.180 list_usd=0.180 net_usd=0.180 minutes=30 " "$out"
billing_world
put "organizations/acme/settings/billing/usage?year=2026&month=12" "$(jq -sc '{usageItems: .}' <(usage 2026-12-01T03:00:00Z widget 8 | jq -c 'del(.grossAmount)'))"
out="$(bash "$MA" price --repo "$R" --since "$BS" --until "$BU" --source billing)"
check_eq "#4833 billing: an item with no billed amount is unreadable, never summed as zero" "price: unreadable api-error billing usage could not be summed calls=4" "$out"

# =================================================================================================
# 4b. The check (claude-config#4833): the jobs price at the table's rates beside GitHub's bill for the
#     same whole UTC days, and how far apart they are, SKU by SKU and rate by rate. Billing it cannot
#     read is unmeasured with the reason, never a zero gap.
# =================================================================================================
CS=2026-11-29T00:00:00Z; CU=2026-11-30T00:00:00Z
# The check's clock, a second into the day after the window, so the window's last day is over.
export MERGE_AHEAD_NOW="$(jq -rn '"2026-11-30T00:00:01Z" | fromdateiso8601')"
CB="organizations/acme/settings/billing/usage?year=2026&month=11"
check_world(){
  reset
  put "repos/$R" "$REPO_PRIVATE"
  put "search/issues" '{"total_count":2,"items":[]}'
  put "repos/$R/actions/runs?created=$CS..$CU&per_page=100&page=1" '{"total_count":1,"workflow_runs":[{"id":201}]}'
  # A ten minute Linux job and a two minute macOS one, fixture times, not measured.
  put "$(jobs_ep 201 1)" "$(jobs_page 2 "$(job 2026-11-29T10:00:00Z 2026-11-29T10:10:00Z)" "$(job 2026-11-29T10:00:00Z 2026-11-29T10:02:00Z '["macos-15"]')")"
  put "$CB" "$(jq -sc '{usageItems: .}' <(usage 2026-11-29T00:00:00Z widget 10) <(usage 2026-11-29T00:00:00Z widget 2 Minutes "Actions macOS" 0.062))"
}
check_world
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"; rc=$?
check_eq "#4833 the check: jobs priced at the table's rates match the bill, SKU by SKU, and the calls of both reads are counted" \
  "price-check: gap_pct=0.0 gap_billed=0 jobs_list_billed=30.67 bill_billed=30.67 gap_usd=0.000 jobs_list_usd=0.184 bill_usd=0.184 jobs_minutes=12 bill_minutes=12 rates=match rate_diffs=none compared=jobs-list_usd-vs-bill-gross skus=actions_linux:10/10,actions_macos:2/2 calls=7 window=$CS..$CU|0" "$out|$rc"
# A retry in the billing price is counted once: the jobs price, a child of its own in the same run,
# does not count it again.
check_world; : > "$FX/$(key "$CB").502once"
out="$(GHA_FAKE_ALLOWANCE="core 4000" bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check "#4830 the check: a server error the billing price tried again past is one more call, counted once" " calls=8 window=" "$out"
check_eq "#4830 ... eight calls asked in all" "8" "$(calls)"
check_world; put "$CB" "$(jq -sc '{usageItems: .}' <(usage 2026-11-29T00:00:00Z widget 10) <(usage 2026-11-29T00:00:00Z widget 2 Minutes "Actions macOS" 0.07) <(usage 2026-11-29T00:00:00Z widget 3 Minutes "Actions Windows" 0.01))"
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check_eq "#4833 the check: a rate the table holds wrong and minutes the jobs never priced are each said, and the gap printed" \
  "price-check: gap_pct=-20.0 gap_billed=-7.67 jobs_list_billed=30.67 bill_billed=38.33 gap_usd=-0.046 jobs_list_usd=0.184 bill_usd=0.230 jobs_minutes=12 bill_minutes=15 rates=differ rate_diffs=actions_macos:0.062/0.07 compared=jobs-list_usd-vs-bill-gross skus=actions_linux:10/10,actions_macos:2/2,actions_windows:0/3 calls=7 window=$CS..$CU" "$out"
check_world; put "$CB" "$(jq -sc '{usageItems: .}' <(usage 2026-11-29T00:00:00Z widget 10) <(usage 2026-11-29T00:00:00Z widget 2 Minutes "Actions Mystery" 0.5))"
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check "#4833 the check: a SKU on the bill the table has no rate for is said as none" "rates=differ rate_diffs=actions_mystery:none/0.5 " "$out"
check_world; put "$CB" '{"usageItems":[]}'
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check "#4833 the check: a bill of nothing beside priced jobs has no percentage, never a gap of 0" "price-check: gap_pct=none gap_billed=30.67 jobs_list_billed=30.67 bill_billed=0 gap_usd=0.184 jobs_list_usd=0.184 bill_usd=0.000 " "$out"
check_world; breaks "$CB"
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"; rc=$?
check_eq "#4833 the check: a bill it cannot read is unmeasured with the reason, exit 0, and no job is read" \
  "price-check: unmeasured billing api-error billing usage 2026-11 calls=4|0|0" "$out|$rc|$(grep -c '/jobs' "$FX/gh-calls")"
check_world; breaks "repos/$R/actions/runs?created=$CS..$CU&per_page=100&page=1"
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check_eq "#4833 the check: jobs it cannot read are unmeasured with the reason" "price-check: unmeasured jobs api-error workflow runs calls=4" "$out"
check_world; put "$(jobs_ep 201 1)" "$(jobs_page 1 "$(job 2026-11-29T10:00:00Z 2026-11-29T10:10:00Z '["mystery-box"]')")"; put "$HOSTED_EP" '{"total_count":0,"runners":[]}'
out="$(bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check_eq "#4833 the check: a runner the jobs price cannot name is unmeasured, never compared as 1x" "price-check: unmeasured jobs unknown-runner 1 mystery-box calls=8" "$out"
out="$(bash "$MA" price-check --repo "$R" --since 2026-11-29T06:00:00Z --until "$CU")"
check_eq "#4833 the check: a window not of whole UTC days is unmeasured before any call" "price-check: unmeasured window-not-whole-days calls=0" "$out"
# A price child that exits 0 with no answer line at all: a bash on PATH that answers the billing price
# with nothing and runs every other script with the bash this suite runs under.
EMPTY_BIN="$WORKDIR/empty-bin"; mkdir -p "$EMPTY_BIN"
printf '#!%s\ncase " $* " in *" --source billing "*) exit 0 ;; esac\nexec %q "$@"\n' "$BASH" "$BASH" > "$EMPTY_BIN/bash"
chmod +x "$EMPTY_BIN/bash"
check_world
out="$(PATH="$EMPTY_BIN:$PATH" bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU" 2>"$WORKDIR/stderr")"; rc=$?
jobs_read="$(grep -c '/jobs' "$FX/gh-calls" 2>/dev/null)"
check_eq "#4833 the check: a bill price with no answer line is unmeasured with that reason, exit 0, and no job is read" \
  "price-check: unmeasured billing no-answer-line calls=unknown|0|0" "$out|$rc|${jobs_read:-0}"
check_eq "#4833 and never an unbound variable" "0" "$(grep -c 'unbound variable' "$WORKDIR/stderr")"
# A comparison that cannot be worked out: a rate table whose macOS rate is not a number, met only by
# the bill's macOS line, so both prices answer and the comparison itself fails.
jq '(.skus[] | select(.sku == "actions_macos") | .usd_per_minute) = "x"' "$DIR/lib/github-runner-rates.json" > "$WORKDIR/bad-rates.json"
check_world
put "$(jobs_ep 201 1)" "$(jobs_page 1 "$(job 2026-11-29T10:00:00Z 2026-11-29T10:10:00Z)")"
out="$(MERGE_AHEAD_RATES_FILE="$WORKDIR/bad-rates.json" bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU" 2>"$WORKDIR/stderr")"; rc=$?
check_eq "#4833 the check: a comparison that cannot be worked out is a crash, exit 2, never a clean exit with no line" "2|" "$rc|$out"
check "#4833 and it says why" "could not be compared" "$(cat "$WORKDIR/stderr")"
check_world
out="$(MERGE_AHEAD_NOW="$(jq -rn '"2026-11-29T23:59:59Z" | fromdateiso8601')" bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check_eq "#4833 the check: a window whose last day is still today in UTC is unmeasured before any call, since the bill is still arriving" \
  "price-check: unmeasured window-not-over last day 2026-11-29 is not over in UTC calls=0|0" "$out|$(calls)"
out="$(MERGE_AHEAD_NOW="$(jq -rn '"2026-11-20T00:00:00Z" | fromdateiso8601')" bash "$MA" price-check --repo "$R" --since "$CS" --until "$CU")"
check "#4833 the check: and so is a window in the future" "price-check: unmeasured window-not-over " "$out"
unset MERGE_AHEAD_NOW

# =================================================================================================
# 5. The eligibility predicate: pure, one clause at a time.
# =================================================================================================
reset
BASE='{"repo":"acme/widget","default_branch":"main","approval_required":false,
  "reuse_inputs":[".github/workflows/*","tools/ci-reuse-*.sh"],
  "queue":{"applied":true,"queued":0},
  "prs":[{"number":1,"head_repo":"acme/widget","author_is_bot":false,"base":"main","draft":false,"files":["a.sh"],"closes_design_issue":false},
         {"number":2,"head_repo":"acme/widget","author_is_bot":false,"base":"main","draft":false,"stacked":false,"files":["b.sh"],"closes_design_issue":false,"bypass_applies":true}]}'
elig(){ jq -c "$1" <<<"$BASE" | bash "$MA" eligible; }
out="$(elig .)"; rc=$?
check_eq "#4769 eligible: two ordinary pull requests are eligible" "eligible: yes" "$out"
check_eq "#4769 eligible answers with exit 0" "0" "$rc"
check_eq "#4769 a fork's head (first) is not eligible" "eligible: no fork:1 all=fork:1" "$(elig '.prs[0].head_repo = "someone/widget"')"
check_eq "#4769 a bot's pull request (second) is not eligible" "eligible: no bot:2 all=bot:2" "$(elig '.prs[1].author_is_bot = true')"
check_eq "#4769 a pull request into another branch is not eligible" "eligible: no base:2 all=base:2" "$(elig '.prs[1].base = "release"')"
check_eq "#4769 a draft is not eligible" "eligible: no draft:1 all=draft:1" "$(elig '.prs[0].draft = true')"
check_eq "#4769 a stacked second pull request is not eligible" "eligible: no stacked:2 all=stacked:2" "$(elig '.prs[1].stacked = true')"
check_eq "#4769 one touching a workflow file the reuse decision reads is not eligible" "eligible: no reuse-input:1 all=reuse-input:1" "$(elig '.prs[0].files += [".github/workflows/tests.yml"]')"
check_eq "#4769 a * pattern matches across folders the way the caller wrote it" "eligible: no reuse-input:2 all=reuse-input:2" "$(elig '.prs[1].files = ["tools/ci-reuse-green-tree.sh"]')"
check_eq "#4769 one closing a Match the settled design issue is not eligible" "eligible: no design-issue:both all=design-issue:both" "$(elig '.prs[0].closes_design_issue = true | .prs[1].closes_design_issue = true')"
check_eq "#4769 a second pull request an update would leave needing approval is not eligible" "eligible: no approval:2 all=approval:2" "$(elig '.approval_required = true | .prs[1].bypass_applies = false')"
check_eq "#4769 an approval rule the helper's bypass covers keeps it eligible" "eligible: yes" "$(elig '.approval_required = true')"
check_eq "#4769 queued jobs in the owner's repositories make it ineligible" "eligible: no queue:both all=queue:both" "$(elig '.queue.queued = 2')"
check_eq "#4769 a queue clause not applied is said, with why" "eligible: yes queue-not-applied=personal-account-queue-unreadable" "$(elig '.queue = {"applied": false, "why": "personal account queue unreadable"}')"
check_eq "#4769 every failing clause is listed, the first named" "eligible: no fork:2 all=fork:2,draft:1,design-issue:1" "$(elig '.prs[1].head_repo = "x/y" | .prs[0].draft = true | .prs[0].closes_design_issue = true')"
check_eq "#4769 a missing fact is a no naming it, never a pass" "eligible: no missing:draft all=missing:draft" "$(elig 'del(.prs[1].draft)')"
check_eq "#4769 a missing queue reading is a no" "eligible: no missing:queue all=missing:queue" "$(elig 'del(.queue)')"
check_eq "#4769 a queue not applied with no reason is a no" "eligible: no missing:why all=missing:why" "$(elig '.queue = {"applied": false}')"
check_eq "#4769 one pull request is a no" "eligible: no missing:prs all=missing:prs" "$(elig '.prs = [.prs[0]]')"
check_eq "#4769 a null draft is a no naming it, never read as not a draft" "eligible: no invalid:draft all=invalid:draft" "$(elig '.prs[0].draft = null')"
check_eq "#4769 a null file list is a no, never read as no file touched" "eligible: no invalid:files all=invalid:files" "$(elig '.prs[1].files = null')"
check_eq "#4769 a file list holding a non string is a no" "eligible: no invalid:files all=invalid:files" "$(elig '.prs[1].files = ["a.sh", 3]')"
check_eq "#4769 a bot flag given as a string is a no, never read as false" "eligible: no invalid:author_is_bot all=invalid:author_is_bot" "$(elig '.prs[1].author_is_bot = "false"')"
check_eq "#4769 an empty head repository is a no" "eligible: no invalid:head_repo all=invalid:head_repo" "$(elig '.prs[0].head_repo = ""')"
check_eq "#4769 a queue whose applied is null is a no" "eligible: no invalid:queue.applied all=invalid:queue.applied" "$(elig '.queue = {"applied": null, "queued": 0}')"
check_eq "#4769 a queued count that is not a number is a no" "eligible: no invalid:queued all=invalid:queued" "$(elig '.queue.queued = null')"
check_eq "#5069 old queued runs left out are named on a yes" "eligible: yes stale-queued=9" "$(elig '.queue.stale = 9')"
check_eq "#5069 and on a no" "eligible: no queue:both all=queue:both stale-queued=9" "$(elig '.queue.queued = 1 | .queue.stale = 9')"
check_eq "#5069 none left out says nothing" "eligible: yes" "$(elig '.queue.stale = 0')"
check_eq "#5069 a left out count that is not a number is a no" "eligible: no invalid:stale all=invalid:stale" "$(elig '.queue.stale = "9"')"
check_eq "#5069 and so it is beside a queue not applied" "eligible: no invalid:stale all=invalid:stale" "$(elig '.queue = {"applied": false, "why": "x", "stale": "9"}')"
check_eq "#4769 a null approval rule is a no" "eligible: no invalid:approval_required all=invalid:approval_required" "$(elig '.approval_required = null')"
out="$(printf 'not json' | bash "$MA" eligible)"; rc=$?
check_eq "#4769 input that is not JSON is a no, exit 0" "eligible: no missing:facts all=missing:facts|0" "$out|$rc"
check_eq "#4769 eligible makes no call to GitHub" "0" "$(calls)"

# =================================================================================================
# 6. A crash is a non zero exit, never an answer line a caller would read as one.
# =================================================================================================
out="$(bash "$MA" frobnicate 2>/dev/null)"; rc=$?
check_eq "#4769 an unknown subcommand exits non zero with nothing on stdout" "2|" "$rc|$out"
out="$(bash "$MA" price --repo "$R" --since yesterday --until "$U" 2>/dev/null)"; rc=$?
check_eq "#4769 arguments it cannot read exit non zero with nothing on stdout" "2|" "$rc|$out"

# =================================================================================================
# 7. The switch (claude-config#4770): .claude/merge-ahead.json on the default branch, read through
#    the contents API in one call. Only {"enabled": true} is on. No file, a file that says off, a read
#    that failed and a file that is not a switch are each off, each an answer with exit 0, and each
#    says how the read went, which the helper records. The OFF file turns the line off on this Mac
#    without asking GitHub anything.
# =================================================================================================
SW="repos/$R/contents/.claude/merge-ahead.json"
enabled(){ bash "$MA" enabled --repo "$R" 2>"$WORKDIR/stderr"; }
reset; put "$SW" '{"enabled": true}'
out="$(enabled)"; rc=$?
check_eq "#4770 a switch that says enabled true is on" "enabled: on switched-on read=clean calls=1|0" "$out|$rc"
check_eq "#4770 the switch is one call" "1" "$(calls)"
check_eq "#4770 read from the default branch (no ref named), as the raw file" "api $SW -H Accept: application/vnd.github.raw" "$(cat "$FX/gh-calls")"
reset; put "$SW" '{"enabled": false}'
check_eq "#4770 a switch that says enabled false is off, read cleanly" "enabled: off switched-off read=clean calls=1" "$(enabled)"
reset; : > "$FX/$(key "$SW").404"
out="$(enabled)"; rc=$?
check_eq "#4770 no switch file is off, an answer and never a fault" "enabled: off no-switch read=absent calls=1|0" "$out|$rc"
reset; breaks "$SW"
out="$(enabled)"; rc=$?
check_eq "#4770 a switch GitHub would not give is off, an answer and never a fault" "enabled: off unreadable read=failed calls=1|0" "$out|$rc"
for body in 'not json' '[]' '{}' '{"enabled": "true"}' '{"enabled": 1}' '{"enabled": null}' ''; do
  reset; put "$SW" "$body"
  check_eq "#4770 a file that is not a switch ($body) is off, never on" "enabled: off malformed read=failed calls=1" "$(enabled)"
done
reset; put "$SW" '{"enabled": true}'; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/OFF"
out="$(enabled)"; rc=$?
check_eq "#4770 the OFF file turns the line off on this Mac" "enabled: off off-file read=none calls=0|0" "$out|$rc"
check_eq "#4770 and GitHub is asked nothing" "0" "$(calls)"
out="$(bash "$MA" enabled --repo nonsense 2>/dev/null)"; rc=$?
check_eq "#4770 enabled without a repository it can read exits non zero with nothing on stdout" "2|" "$rc|$out"

# =================================================================================================
# 8. The merged ledger (claude-config#4770): one JSON line per merge this Mac's helper made, with the
#    merge commit GitHub gave. A merge whose commit could not be read is recorded without one, so no
#    later reader can match it. It calls nothing, takes the time from its caller, and recording the
#    same merge twice leaves one line.
# =================================================================================================
HEAD_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_A=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
LEDGER="$MWR_LINE_DIR/acme/widget/merged.jsonl"
rec(){ bash "$MA" record-merge --repo "$R" --pr 7 --head "$HEAD_A" --now 1000000 "$@" 2>"$WORKDIR/stderr"; }
reset
out="$(rec --sha "$SHA_A" --merged-at 2026-12-09T03:15:20Z)"; rc=$?
check_eq "#4770 a merge is recorded with its merge commit" "record-merge: recorded sha=$SHA_A|0" "$out|$rc"
check_eq "#4770 the ledger line holds the pull request, its head, the merge commit and both times" \
  "{\"v\":1,\"repo\":\"$R\",\"pr\":7,\"head\":\"$HEAD_A\",\"sha\":\"$SHA_A\",\"merged_at\":\"2026-12-09T03:15:20Z\",\"recorded\":1000000}" "$(cat "$LEDGER" 2>/dev/null)"
check_eq "#4770 the same merge recorded again leaves one line" "record-merge: recorded sha=$SHA_A|1" "$(rec --sha "$SHA_A" --merged-at 2026-12-09T03:15:20Z)|$(grep -c . "$LEDGER")"
reset
check_eq "#4770 a merge whose commit was not read is recorded without one" "record-merge: recorded sha=none" "$(rec)"
check_eq "#4770 and its line holds a null commit, never an empty string a reader could match" "null|null" "$(jq -r '"\(.sha | tojson)|\(.merged_at | tojson)"' "$LEDGER" 2>/dev/null)"
check_eq "#4770 a commit read later is added beside the line without one" "record-merge: recorded sha=$SHA_A|2" "$(rec --sha "$SHA_A")|$(grep -c . "$LEDGER")"
reset
check_eq "#4770 a merge commit that is not a commit is recorded as none" "record-merge: recorded sha=none" "$(rec --sha 'not-a-sha' --merged-at yesterday)"
check_eq "#4770 record-merge makes no call to GitHub" "0" "$(calls)"
out="$(bash "$MA" record-merge --repo "$R" --pr seven --head "$HEAD_A" --now 1000000 2>/dev/null)"; rc=$?
check_eq "#4770 a pull request number it cannot read exits non zero with nothing on stdout" "2|" "$rc|$out"
out="$(bash "$MA" record-merge --repo "$R" --pr 7 --head short --now 1000000 2>/dev/null)"; rc=$?
check_eq "#4770 a head that is not a commit exits non zero" "2|" "$rc|$out"
out="$(bash "$MA" record-merge --repo "$R" --pr 7 --head "$HEAD_A" 2>/dev/null)"; rc=$?
check_eq "#4770 record-merge reads no clock: with no time from its caller it exits non zero" "2|" "$rc|$out"
# A ledger it cannot write is the script failing, never an answer: the folder's place is a file.
reset; mkdir -p "$MWR_LINE_DIR"; : > "$MWR_LINE_DIR/acme"
out="$(rec --sha "$SHA_A")"; rc=$?
check_eq "#4770 a ledger that cannot be written exits non zero with nothing on stdout" "2|" "$rc|$out"
# With no override the ledger is under this Mac's own state: measured by where the write lands, in
# a home of the suite's own.
reset; mkdir -p "$WORKDIR/home"
out="$(env -u MWR_LINE_DIR HOME="$WORKDIR/home" bash "$MA" record-merge --repo "$R" --pr 7 --head "$HEAD_A" --now 1000000 2>/dev/null)"
check_eq "#4770 with no override the ledger is written under ~/.claude/state/merge-line" "record-merge: recorded sha=none|1" "$out|$(grep -c . "$WORKDIR/home/.claude/state/merge-line/acme/widget/merged.jsonl" 2>/dev/null)"

# The ledger keeps 90 days (claude-config#4839), judged by each line's recorded time, which is the
# caller's: as a new merge is written, every line recorded more than 90 days before it is dropped. A
# line that cannot be read has no age, so it is kept as it was.
DAY=86400; NOW=20000000
led_line(){ printf '{"v":1,"repo":"%s","pr":%s,"head":"%s","sha":null,"merged_at":null,"recorded":%s}\n' "$R" "$1" "$HEAD_A" "$2"; }
led_prs(){ jq -R -r 'fromjson? | .pr' "$LEDGER" 2>/dev/null | paste -sd ' ' -; }
rec_at(){ bash "$MA" record-merge --repo "$R" --pr "$1" --head "$HEAD_A" --now "$NOW" 2>"$WORKDIR/stderr"; }
reset; mkdir -p "${LEDGER%/*}"
{ led_line 1 $(( NOW - 400 * DAY )); led_line 2 $(( NOW - 90 * DAY - 1 )); led_line 3 $(( NOW - 90 * DAY ))
  printf 'not a ledger line\n'; led_line 4 $(( NOW - DAY )); led_line 5 $(( NOW + 60 )); } > "$LEDGER"
out="$(rec_at 9)"; rc=$?
check_eq "#4839 a merge recorded over a ledger with old lines is recorded" "record-merge: recorded sha=none|0" "$out|$rc"
check_eq "#4839 lines recorded more than 90 days before it are dropped, one of exactly 90 days is kept, and the new line is last" "3 4 5 9" "$(led_prs)"
check_eq "#4839 a line that cannot be read is kept as it was, in its place" "2:not a ledger line" "$(grep -n -x 'not a ledger line' "$LEDGER" 2>/dev/null)"
check_eq "#4839 nothing is left beside the ledger: no lock and no half written copy" "merged.jsonl" "$(ls "${LEDGER%/*}" | paste -sd ' ' -)"
check_eq "#4839 a merge already in a ledger holding a line that cannot be read is still found there" "record-merge: recorded sha=none|3 4 5 9" "$(rec_at 9)|$(led_prs)"
# Nothing is dropped but when a new merge is written: the same merge again changes no line.
reset; mkdir -p "${LEDGER%/*}"
{ led_line 1 $(( NOW - 400 * DAY )); led_line 9 $(( NOW - DAY )); } > "$LEDGER"
check_eq "#4839 a merge already recorded drops nothing" "record-merge: recorded sha=none|1 9" "$(rec_at 9)|$(led_prs)"
# A ledger with nothing old in it keeps every line.
reset; mkdir -p "${LEDGER%/*}"
{ led_line 1 $(( NOW - 89 * DAY )); led_line 2 $(( NOW - 1 )); } > "$LEDGER"
check_eq "#4839 a ledger with no line older than 90 days keeps every line" "record-merge: recorded sha=none|1 2 9" "$(rec_at 9)|$(led_prs)"
# Six merges recorded at once over a ledger with lines to drop, each a process of its own as the
# helper's is, and each held at a gate until all six are there: every one is in the ledger after.
# Each holds its own gate, says it has arrived, and records once it is let go (lib/fifo-gate.sh,
# claude-config#5000), so a gate that is never opened fails at the hang ceiling, naming its step.
reset; mkdir -p "${LEDGER%/*}"; pids=""
{ led_line 1 $(( NOW - 400 * DAY )); led_line 2 $(( NOW - 91 * DAY )); led_line 3 $(( NOW - DAY )); } > "$LEDGER"
rm -f "$WORKDIR"/rec-gate.* "$WORKDIR"/rec-err.*
fifo_gate_make "$WORKDIR/rec-here"
fifo_gate_hold 3 "$WORKDIR/rec-here" "#4839 six merges at once: holding the arrivals"
for i in 3 4 5 6 7 8; do
  fifo_gate_make "$WORKDIR/rec-gate.$i"
  bash -c '. "$1"; . "$2"; fifo_gate_hold 4 "$3" "record $6 holding its gate" && fifo_gate_say "$4" "record $6 arriving" "here $6" && fifo_gate_wait 4 "record $6 waiting to be let go" || exit 1
    fifo_gate_drop 3 4; exec bash "$5" record-merge --repo "$7" --pr "10$6" --head "$8" --now "$9" 2>/dev/null' \
    _ "$DIR/lib/hang-wait.sh" "$DIR/lib/fifo-gate.sh" "$WORKDIR/rec-gate.$i" "$WORKDIR/rec-here" "$MA" "$i" "$R" "$HEAD_A" "$NOW" \
    > "$WORKDIR/rec-said.$i" 2> "$WORKDIR/rec-err.$i" &
  pids="$pids $!"
done
for _ in 3 4 5 6 7 8; do
  fifo_gate_wait 3 "#4839 six merges at once: waiting for all six to arrive" || { bad "#4839 six merges at once: not every record reached its gate"; break; }
done
for i in 3 4 5 6 7 8; do fifo_gate_say "$WORKDIR/rec-gate.$i" "#4839 six merges at once: letting record $i go"; done
fifo_gate_drop 3
for p in $pids; do
  fifo_gate_reap "$p" "#4839 six merges at once: waiting for each record to end"
  [ $? != 124 ] || bad "#4839 six merges at once: record process $p never ended"
done
gate_said="$(cat "$WORKDIR"/rec-err.* 2>/dev/null)"
[ -z "$gate_said" ] || bad "#4839 six merges at once: a record's gate failed: $gate_said"
check_eq "#4839 six merges recorded at once each answer recorded" "6" "$(cat "$WORKDIR"/rec-said.* 2>/dev/null | grep -c -x 'record-merge: recorded sha=none')"
check_eq "#4839 and each is in the ledger once, beside the line kept, with the old lines dropped" "3 103 104 105 106 107 108" "$(jq -r '.pr' "$LEDGER" 2>/dev/null | sort -n | paste -sd ' ' -)"
check_eq "#4839 and no lock or half written copy is left behind" "merged.jsonl" "$(ls "${LEDGER%/*}" | paste -sd ' ' -)"
# A lock another live process holds is waited for, and a record that cannot take it is the script
# failing, never a line written without it: the ledger is left as it was.
reset; mkdir -p "${LEDGER%/*}"; led_line 1 $(( NOW - DAY )) > "$LEDGER"
printf '%s\n' "$$" > "$LEDGER.lock"
out="$(MERGE_AHEAD_LEDGER_LOCK_SECONDS=1 rec_at 9)"; rc=$?
check_eq "#4839 a ledger whose lock a live process holds past the wait exits non zero with nothing on stdout, and is left as it was" "2||1" "$rc|$out|$(led_prs)"
check "#4839 and says for a person which lock it waited for" "$LEDGER.lock" "$(cat "$WORKDIR/stderr")"
# A lock left by a process that has gone is taken over.
( : ) & gone=$!; wait "$gone"
printf '%s\n' "$gone" > "$LEDGER.lock"
check_eq "#4839 a lock whose holder has gone is taken over" "record-merge: recorded sha=none|1 9" "$(rec_at 9)|$(led_prs)"
# A record stopped at its bound is killed outright, so it leaves its copy of the ledger and the file
# its lock was linked from, each named by its pid. The next record removes those whose pid has
# gone, and leaves one whose pid is still running, which may be writing it.
reset; mkdir -p "${LEDGER%/*}"; led_line 1 $(( NOW - DAY )) > "$LEDGER"
( : ) & gone=$!; wait "$gone"
led_line 77 "$NOW" > "$LEDGER.$gone"; printf '%s\n' "$gone" > "$LEDGER.lock.$gone"
led_line 78 "$NOW" > "$LEDGER.$$"; printf '%s\n' "$$" > "$LEDGER.lock.$$"
: > "$LEDGER.bak"
check_eq "#4839 a record made beside what a killed record left is recorded, with none of the left copy's lines" "record-merge: recorded sha=none|1 9" "$(rec_at 9)|$(led_prs)"
check_eq "#4839 and it removes the copy and the lock's pid file of a process that has gone, and no other file" \
  "merged.jsonl merged.jsonl.$$ merged.jsonl.bak merged.jsonl.lock.$$" "$(ls "${LEDGER%/*}" | paste -sd ' ' -)"
# A merge already in the ledger writes nothing, and still clears them.
led_line 77 "$NOW" > "$LEDGER.$gone"; printf '%s\n' "$gone" > "$LEDGER.lock.$gone"
check_eq "#4839 a merge already recorded removes them too" \
  "record-merge: recorded sha=none|merged.jsonl merged.jsonl.$$ merged.jsonl.bak merged.jsonl.lock.$$" "$(rec_at 9)|$(ls "${LEDGER%/*}" | paste -sd ' ' -)"

# =================================================================================================
# 9. The sweep (claude-config#4770, #4772): the branches under merge-line/ the repository holds on
#    GitHub, in one call, and nothing more when there are none and the ledger is empty. What it
#    deletes, and when, is tested in test-merge-ahead-line-turn.sh, section 7.
# =================================================================================================
REFS="repos/$R/git/matching-refs/heads/merge-line/?per_page=100"
sweep(){ bash "$MA" sweep --repo "$R" --now 1000 --orphan-age 100 --retention 100 2>"$WORKDIR/stderr"; }
reset; put "$REFS" '[]'
out="$(sweep)"; rc=$?
check_eq "#4770 a repository with no merge-line/ branch sweeps clean" "sweep: clean calls=1|0" "$out|$rc"
reset; breaks "$REFS"
out="$(sweep)"; rc=$?
check_eq "#4770 a list GitHub would not give is unreadable, never clean" "sweep: unreadable api-error calls=1|0" "$out|$rc"
reset; put "$REFS" '{"message":"odd"}'
check_eq "#4770 an answer that is not a list of branches is unreadable, never clean" "sweep: unreadable api-error calls=1" "$(sweep)"
reset; put "$REFS" '[]'
bash "$MA" sweep --repo "$R" >/dev/null 2>"$WORKDIR/stderr"; rc=$?
check_eq "#4772 a sweep not told the time and its limits refuses, exit 2, rather than judge ages it cannot" "2" "$rc"

# The switch and the sweep are read by a merge, which the allowance floor keeps room for, so neither
# keeps the floor (claude-config#4841): in a run already stopped at it each still asks GitHub, where
# a price in that same run asks nothing.
printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"
world
out="$(GHA_RUN=held price)"
check_eq "#4841 the run is held: a price in it asks GitHub nothing" "price: unreadable allowance-floor calls=0|0" "$out|$(calls)"
reset; put "$SW" '{"enabled": true}'
out="$(GHA_RUN=held enabled)"; rc=$?
check_eq "#4841 a run stopped at the allowance floor still reads the switch" "enabled: on switched-on read=clean calls=1|0" "$out|$rc"
check_eq "#4841 ... by asking GitHub once" "1" "$(calls)"
reset; put "$REFS" '[{"ref":"refs/heads/merge-line/7-on-6"}]'
out="$(GHA_RUN=held sweep)"; rc=$?
check_eq "#4841 and still lists the line's branches" "sweep: done deleted=0 canceled=0 kept=0 orphans=0 unread=1 uncanceled=0 repriced=0 unpriced=0 calls=1|0" "$out|$rc"
check_eq "#4841 ... by asking GitHub once" "1" "$(calls)"
out="$(GHA_FAKE_ALLOWANCE="core 300" GHA_RUN=low sweep)"
check_eq "#4841 a sweep that sees an allowance under the floor stops no run" "sweep: done deleted=0 canceled=0 kept=0 orphans=0 unread=1 uncanceled=0 repriced=0 unpriced=0 calls=1|absent" \
  "$out|$([ -e "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.low" ] && echo filed || echo absent)"
rm -f "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.held"

# An option given last with no value after it is refused with exit 2, never read as nothing. A script
# that never answers is stopped at the hang ceiling and reads as "hung".
trailing(){ # trailing <arguments...>: the exit code, or "hung"
  local _trailing_pid
  bash "$MA" "$@" >/dev/null 2>"$WORKDIR/stderr" & _trailing_pid=$!
  if ! hang_wait '! kill -0 "$_trailing_pid" 2>/dev/null'; then
    kill "$_trailing_pid" 2>/dev/null; wait "$_trailing_pid" 2>/dev/null; echo hung; return
  fi
  wait "$_trailing_pid"; echo "$?"
}
reset
for args in "enabled --repo" "sweep --repo" "price --repo" "price-runs --repo" "price-check --repo" "price-check --repo $R --since" "price --repo $R --since" \
  "price --repo $R --until" "price --repo $R --source" "price-runs --repo $R --runs" \
  "record-merge --repo" "record-merge --repo $R --pr" "record-merge --repo $R --pr 7 --head" \
  "record-merge --repo $R --pr 7 --head $HEAD_A --sha" "record-merge --repo $R --pr 7 --head $HEAD_A --merged-at" \
  "record-merge --repo $R --pr 7 --head $HEAD_A --now" "tick --repo" "tick --repo $R --account" "at-turn --repo $R --pr" \
  "after-update --repo $R --head" "sweep --repo $R --retention"; do
  # shellcheck disable=SC2086 # each case is a list of words
  got="$(trailing $args)"
  check_eq "#4770 '${args/$R/<repo>}' with no value after its last option is refused, exit 2" "2" "$got"
  check "#4770 and the refusal names the option that has no value" "${args##* } needs a value" "$(cat "$WORKDIR/stderr")"
done

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
