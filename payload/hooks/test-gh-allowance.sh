#!/usr/bin/env bash
# Tests for lib/gh-allowance.sh and its Python twin lib/gh_allowance.py: the floor of GitHub
# allowance every bulk reader stops at, so merges and status checks keep room (claude-config#4841).
#
# gh is a stand in on PATH that answers as gh 2.89 does under GH_DEBUG=api: its log of each request
# and answer on standard error, the answer's own X-Ratelimit headers among it. The format is held to
# gh's real log by section 1, which reads the logs captured from the real gh into
# gh-allowance-fixtures (L48). Every clock is GH_ALLOWANCE_NOW, so nothing waits (L524).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/gh-allowance.sh"
CKPT_LIB="$DIR/lib/gh-allowance-checkpoint.sh"
PY="$DIR/lib/gh_allowance.py"
FIX="$DIR/gh-allowance-fixtures"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

for f in "$LIB" "$CKPT_LIB" "$PY"; do
  [ -f "$f" ] || { bad "#4841 $(basename "$f") exists"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }
done

# The stand in gh. Each call appends its arguments to $FAKE_LOG. It answers from $FAKE_DIR:
#   answers   one line per call, in order: "<resource> <remaining> <limit> <reset> <next url or ->"
#             then a tab and the body to print; a line whose resource is "none" logs no rate limit
#             headers (an answer served from gh's cache), and "fail" prints an error and exits 1.
#             Two more fields may follow the next url: the HTTP status (200 when left out), and a
#             Retry-After in seconds or -. A status other than 200 prints the body and then gh's
#             own "gh: ... (HTTP <status>)" and exits 1, as gh 2.89 does
#             (gh-allowance-fixtures/gh-2.89-not-found.stderr).
# The log goes to standard error only under GH_DEBUG=api, as the real gh's does.
mkdir -p "$WORKDIR/bin"
cat > "$WORKDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
n=$(( $(wc -l < "$FAKE_LOG") ))
line="$(sed -n "${n}p" "$FAKE_DIR/answers")"
head="${line%%$'\t'*}"; body="${line#*$'\t'}"
read -r res rem lim rst next st ra <<< "$head"
st="${st:-200}"
case "$st" in 200) word=OK ;; 403) word=Forbidden ;; 404) word="Not Found" ;; 429) word="Too Many Requests" ;; 502) word="Bad Gateway" ;; 503) word="Service Unavailable" ;; *) word=Status ;; esac
if [ "${GH_DEBUG:-}" = api ]; then
  {
    printf '* Request at 2026-12-10 16:17:37.392877 -0500 EST m=+0.045668918\n'
    printf '* Request to https://api.github.com/%s\n' "$2"
    printf '> GET /x HTTP/1.1\n> Authorization: token ████████████████████\n\n'
    printf 'query PullRequestList($owner: String!) {\n  repository(owner: $owner) { name }\n}\n'
    if [ "$res" = fail ]; then
      printf '* dial tcp: lookup api.github.com: no such host\n'
    else
      printf '< HTTP/2.0 %s %s\n< Content-Type: application/json; charset=utf-8\n' "$st" "$word"
      [ "$next" = - ] || [ -z "$next" ] || printf '< Link: <%s>; rel="next", <https://api.github.com/x?page=9>; rel="last"\n' "$next"
      [ -z "$ra" ] || [ "$ra" = - ] || printf '< Retry-After: %s\n' "$ra"
      if [ "$res" != none ]; then
        printf '< X-Ratelimit-Limit: %s\n< X-Ratelimit-Remaining: %s\n< X-Ratelimit-Reset: %s\n< X-Ratelimit-Resource: %s\n< X-Ratelimit-Used: 1\n' "$lim" "$rem" "$rst" "$res"
      fi
      printf '\n{\n  "data": 1\n}\n\n'
    fi
    printf '* Request took 247.705583ms\n\n'
  } >&2
fi
if [ "$res" = fail ]; then echo "error connecting to api.github.com" >&2; exit 1; fi
[ -z "${FAKE_STDERR:-}" ] || printf '%s\n' "$FAKE_STDERR" >&2
printf '%s\n' "$body"
[ "$st" = 200 ] || { echo "gh: $word (HTTP $st)" >&2; exit 1; }
GH
chmod +x "$WORKDIR/bin/gh"
# The sleep every wait and retry takes (GH_ALLOWANCE_SLEEP): it records the seconds asked for, and how
# many calls gh had answered by then, and returns at once (L524, L290).
cat > "$WORKDIR/bin/fake-sleep" <<'SL'
#!/usr/bin/env bash
printf '%s after %s\n' "$1" "$(awk 'END { print NR }' "$FAKE_LOG")" >> "$FAKE_DIR/sleeps"
SL
chmod +x "$WORKDIR/bin/fake-sleep"
export GH_ALLOWANCE_SLEEP="$WORKDIR/bin/fake-sleep"
export PATH="$WORKDIR/bin:$PATH"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/state"
mkdir -p "$GH_ALLOWANCE_STATE_DIR"
export GH_ALLOWANCE_CHECKPOINT_DIR="$WORKDIR/checkpoints"
export GH_ALLOWANCE_NOW=1796938000      # 4:26 PM ET on 2026-12-10; the answers reset at 4:35 PM ET
unset GH_ALLOWANCE_FLOOR GHA_RUN GH_ALLOWANCE_WAIT GH_ALLOWANCE_RETRIES GHA_CHECKPOINT GH_ALLOWANCE_NOTICE_FD 2>/dev/null || true

# A fresh scenario: its answers, an empty call log, and a run id of its own.
n_case=0
scenario(){
  n_case=$((n_case + 1))
  export FAKE_DIR="$WORKDIR/case$n_case" FAKE_LOG="$WORKDIR/case$n_case/log" GHA_RUN="t$n_case"
  mkdir -p "$FAKE_DIR"; : > "$FAKE_LOG"
  printf '%s\n' "$@" > "$FAKE_DIR/answers"
}
calls(){ awk 'END { print NR }' "$FAKE_LOG"; }
# Runs shell in a process of its own with the library sourced; standard error joined to the output.
# The call goes into a driver file, never a bash -c string (claude-config#2538).
run_sh(){
  printf '. %q || exit 99\n%s\n' "${RUN_LIB:-$LIB}" "$1" > "$WORKDIR/driver.sh"
  bash "$WORKDIR/driver.sh" 2>&1
}

# =================================================================================================
# 1. The reading is gh's own log of the answer, as the real gh 2.89 writes it (captured 2026-12-10),
#    of the bucket that answer was charged to; and nothing of the log reaches the caller's stderr.
# =================================================================================================
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-pr-list.stderr") 2>/dev/null; echo \"\$GHA_R_RES \$GHA_R_REM \$GHA_R_LIM \$GHA_R_RST\"")"
check_eq "#4841 gh pr list's own answer is read as the graphql bucket, from its headers" "graphql 4790 5000 1796938557" "$out"
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-rest-rate-limit.stderr") 2>/dev/null; echo \"\$GHA_R_RES \$GHA_R_REM \$GHA_R_LIM \$GHA_R_RST\"")"
check_eq "#4841 a REST answer is read as the core bucket" "core 4904 5000 1796939982" "$out"
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-branches-page.stderr") 2>/dev/null; echo \"\$GHA_R_NEXT\"")"
check_eq "#4841 the next page is read from the answer's Link header" "https://api.github.com/repositories/1277015047/branches?per_page=1&page=2" "$out"
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-pr-list.stderr")")"
check_eq "#4841 gh's log of a whole request and answer, GraphQL query text included, is kept from the caller" "" "$out"
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-no-host.stderr"); echo \"[\$GHA_R_REM]\"")"
check "#4841 gh's own error after its log reaches the caller" "error connecting to nonexistent.invalid" "$out"
check "#4841 ... all of it" "check your internet connection" "$out"
check_not "#4841 ... and none of the log" "Request took" "$out"
check "#4841 an answer that never came leaves no reading" "[]" "$out"

# =================================================================================================
# 2. Over the floor, gha_gh is gh: its output, its exit, its own stderr, and no stop.
# =================================================================================================
scenario $'core 4904 5000 1796938557 -\t{"ok":1}'
out="$(FAKE_STDERR="a warning gh printed" run_sh 'gha_gh api repos/a/b; echo "rc=$?"; gha_stopped && echo STOPPED || echo running')"
check "#4841 over the floor the answer is printed" '{"ok":1}' "$out"
check "#4841 ... gh's exit passes through" "rc=0" "$out"
check "#4841 ... and so does what gh said on stderr" "a warning gh printed" "$out"
check "#4841 ... and the run carries on" "running" "$out"
check_not "#4841 ... with no word of gh's log" "X-Ratelimit" "$out"

scenario $'fail - - - -\t'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check "#4841 gh failing passes its own exit and message through, not the stop's" "rc=1" "$out"
check "#4841 ... said in gh's words" "error connecting to api.github.com" "$out"

# =================================================================================================
# 3. Under the floor: the answer is good and printed, and every later call in the run is refused
#    with exit 75 and says why, without asking GitHub.
# =================================================================================================
scenario $'graphql 480 5000 1796938557 -\t[1]' $'graphql 470 5000 1796938557 -\t[2]'
out="$(run_sh 'gha_gh pr list --repo a/b; echo "rc1=$?"; gha_gh pr list --repo a/b; echo "rc2=$?"')"
check "#4841 the answer that went under the floor is still printed" "[1]" "$out"
check "#4841 ... with gh's exit" "rc1=0" "$out"
check "#4841 the next call is refused with the distinct exit" "rc2=75" "$out"
check_not "#4841 ... and prints nothing as an answer" "[2]" "$out"
check_eq "#4841 ... and never reaches GitHub" "1" "$(calls)"
check "#4841 the refusal says it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE" "$out"
check "#4841 ... names the bucket the call was charged to" "graphql" "$out"
check "#4841 ... how much was left" "480 of 5000" "$out"
check "#4841 ... the floor" "floor of 500" "$out"
check "#4841 ... and when it resets, in ET" "4:35 PM ET" "$out"

# The bucket judged is the answer's own: a REST answer well over the floor does not hide a GraphQL
# bucket under it (L82: REST's figure for GraphQL said 4,876 while GraphQL's own said 502).
scenario $'core 4876 5000 1796938557 -\t[1]' $'graphql 502 5000 1796938557 -\t[2]' $'core 4870 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api repos/a/b; gha_gh api graphql -f query=q; echo "rc2=$?"; gha_gh api repos/a/b; echo "rc3=$?"')"
check "#4841 a GraphQL answer at 502 is over the floor of 500" "rc2=0" "$out"
check "#4841 ... so the run carries on" "rc3=0" "$out"
scenario $'core 4876 5000 1796938557 -\t[1]' $'graphql 499 5000 1796938557 -\t[2]' $'core 4870 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api repos/a/b; gha_gh api graphql -f query=q; gha_gh api repos/a/b; echo "rc3=$?"')"
check "#4841 a GraphQL answer under the floor stops the run, though REST has plenty" "rc3=75" "$out"

# The stop holds across a command substitution and a child process of the run, as a reader's calls are.
scenario $'core 100 5000 1796938557 -\t[1]' $'core 90 5000 1796938557 -\t[2]'
out="$(run_sh 'x="$(gha_gh api repos/a/b)"; y="$(gha_gh api repos/a/b 2>/dev/null)"; echo "rc=$? x=$x y=$y"')"
check "#4841 a stop found inside a command substitution holds for the next" "rc=75 x=[1] y=" "$out"
scenario $'core 100 5000 1796938557 -\t[1]' $'core 90 5000 1796938557 -\t[2]'
printf '. %q || exit 99\ngha_gh api repos/a/b >/dev/null 2>&1; exit $?\n' "$LIB" > "$WORKDIR/child.sh"
out="$(run_sh "bash $(printf %q "$WORKDIR/child.sh"); gha_gh api repos/a/b; echo \"rc=\$?\"")"
check "#4841 a stop found by a child process of the run holds in the run" "rc=75" "$out"
check_eq "#4841 ... with GitHub asked once" "1" "$(calls)"
out="$(GHA_RUN=another run_sh 'gha_stopped && echo STOPPED || echo running')"
check_eq "#4841 another run is not stopped by it" "running" "$out"
# Run as a command, `said` prints why the run is stopped, for a reader that words its own message
# (claude-sync's CI gate), and prints nothing, exiting 1, for a run that is not.
out="$(bash "$LIB" said; echo "rc=$?")"
check "#4841 said, run as a command, prints why the run is stopped" "100 of 5000" "$out"
check "#4841 ... and exits 0" "rc=0" "$out"
out="$(GHA_RUN=another bash "$LIB" said; echo "rc=$?")"
check_eq "#4841 said for a run not stopped prints nothing and exits 1" "rc=1" "$out"

# Once GitHub's reset time has passed, the allowance is back and the stop no longer holds.
scenario $'core 100 5000 1796938557 -\t[1]' $'core 4999 5000 1796942157 -\t[2]'
out="$(run_sh 'gha_gh api x >/dev/null 2>&1; GH_ALLOWANCE_NOW=1796938557 gha_gh api x; echo "rc=$?"')"
check "#4841 a stop ends at the reset GitHub named" "rc=0" "$out"

# gha_stop_exit: the reader's own last word, the distinct exit, and that what it printed is partial.
scenario $'core 100 5000 1796938557 -\t[1]'
out="$(run_sh 'gha_gh api x >/dev/null 2>&1; gha_stop_exit "the merge gap report"; echo "not reached"')"; rc=$?
check_eq "#4841 gha_stop_exit exits 75" "75" "$rc"
check "#4841 ... saying which reader stopped" "the merge gap report stopped" "$out"
check "#4841 ... and that what it printed is partial" "partial" "$out"
check_not "#4841 ... and nothing runs after it" "not reached" "$out"

# =================================================================================================
# 4. The floor: one setting, GH_ALLOWANCE_FLOOR (500, a tenth of 5,000), as the same share of a
#    bucket with another limit.
# =================================================================================================
scenario $'core 480 5000 1796938557 -\t[1]' $'core 470 5000 1796938557 -\t[2]'
out="$(GH_ALLOWANCE_FLOOR=100 run_sh 'gha_gh api x >/dev/null; gha_gh api x; echo "rc=$?"')"
check "#4841 a lower floor setting lets 480 left carry on" "rc=0" "$out"
check_eq "#4841 the default floor is 500" "500" "$(run_sh 'gha_floor 5000')"
check_eq "#4841 a bucket of 30 (search) keeps the same tenth" "3" "$(run_sh 'gha_floor 30')"
check_eq "#4841 a floor setting that is not a number is the default" "500" "$(GH_ALLOWANCE_FLOOR=lots run_sh 'gha_floor 5000' 2>/dev/null | tail -1)"
scenario $'search 3 30 1796938557 -\t[1]' $'search 2 30 1796938557 -\t[2]' $'search 1 30 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api search/issues >/dev/null; gha_gh api search/issues >/dev/null; echo "rc2=$?"; gha_gh api search/issues; echo "rc3=$?"')"
check "#4841 3 of 30 is at the floor, not under it" "rc2=0" "$out"
check "#4841 2 of 30 is under it" "rc3=75" "$out"

# An answer with no rate limit headers (served from gh's cache) is no reading: it neither stops nor
# lifts a stop.
scenario $'none - - - -\t[1]' $'core 4000 5000 1796938557 -\t[2]'
out="$(run_sh 'gha_gh api x; gha_gh api x; echo "rc=$?"')"
check "#4841 an answer with no rate limit headers does not stop the run" "rc=0" "$out"
check "#4841 ... and says the run is not held to the floor, never silently" "not held to the allowance floor" "$out"
scenario $'none - - - -\t[1]' $'none - - - -\t[2]'
out="$(run_sh 'gha_gh api x; gha_gh api x')"
check_eq "#4841 ... once a run" "1" "$(grep -c "not held to the allowance floor" <<< "$out")"
scenario $'core 4000 5000 1796938557 -\t[1]'
out="$(run_sh 'gha_gh api x')"
check_not "#4841 an answer with its headers says nothing of the kind" "not held" "$out"

# =================================================================================================
# 5. `gh api --paginate` is paged by the helper, one page a call, so a stop falls between pages.
# =================================================================================================
scenario $'core 4000 5000 1796938557 https://api.github.com/x?page=2\t[1]' \
         $'core 3999 5000 1796938557 https://api.github.com/x?page=3\t[2]' \
         $'core 3998 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api --paginate "repos/a/b/branches?per_page=100" --jq ".[]"; echo "rc=$?"')"
check_eq "#4841 every page is printed in order, as gh --paginate prints them" $'[1]\n[2]\n[3]\nrc=0' "$out"
check_eq "#4841 ... one call a page" "3" "$(calls)"
check "#4841 ... the first asks the endpoint given, without --paginate" "api repos/a/b/branches?per_page=100 --jq .[]" "$(sed -n 1p "$FAKE_LOG")"
check "#4841 ... the next asks the Link header's next page" "api https://api.github.com/x?page=2 --jq .[]" "$(sed -n 2p "$FAKE_LOG")"

scenario $'core 600 5000 1796938557 https://api.github.com/x?page=2\t[1]' \
         $'core 499 5000 1796938557 https://api.github.com/x?page=3\t[2]' \
         $'core 498 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api --paginate "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4841 pages up to the one that went under the floor are printed" $'[1]\n[2]' "$out"
check "#4841 ... the rest are not asked for" "2" "$(calls)"
check "#4841 ... and the listing ends with the distinct exit, so it never reads as whole" "rc=75" "$out"
check "#4841 ... saying why" "STOPPED FOR THE GITHUB ALLOWANCE" "$out"

scenario $'core 4000 5000 1796938557 https://api.github.com/x?page=2\t[1,2]' $'core 3999 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_gh api --paginate --slurp "repos/a/b/branches?per_page=100" | jq -c .')"
check_eq "#4841 --slurp gives every page in one array, as gh's does" "[[1,2],[3]]" "$out"

scenario $'core 4000 5000 1796938557 -\t[1]'
out="$(run_sh 'gha_gh api --paginate -f state=open repos/a/b/issues; echo "rc=$?"')"
check "#4841 a paged call with fields is refused, not paged wrong" "rc=64" "$out"
check_eq "#4841 ... before asking GitHub" "0" "$(calls)"

# =================================================================================================
# 6. The Python twin follows the same rule by running the shell helper: the same stop, the same
#    exit, one run shared between them.
# =================================================================================================
cat > "$WORKDIR/twin.py" <<'PYT'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_allowance
mode = sys.argv[2]
if mode == "two":
    r = gh_allowance.run(["api", "x"])
    print("first", r.returncode, r.stdout.strip())
    try:
        gh_allowance.run(["api", "x"])
        print("second ran")
    except gh_allowance.Stopped as e:
        print("stopped:", e.said)
elif mode == "exit":
    gh_allowance.run(["api", "x"])
    try:
        gh_allowance.run(["api", "x"])
    except gh_allowance.Stopped as e:
        gh_allowance.stop_exit("the score")
elif mode == "slurp":
    r = gh_allowance.run(["api", "--paginate", "--slurp", "repos/a/b/issues?per_page=100"])
    print(r.returncode, r.stdout.replace("\n", ""))
elif mode == "floor":
    print(gh_allowance.floor(5000))
PYT
scenario $'graphql 480 5000 1796938557 -\t[1]' $'graphql 470 5000 1796938557 -\t[2]'
out="$(python3 "$WORKDIR/twin.py" "$DIR/lib" two 2>&1)"
check "#4841 Python: the answer that went under the floor is returned" "first 0 [1]" "$out"
check "#4841 Python: the next call raises Stopped" "stopped:" "$out"
check "#4841 Python: ... with the same sentence as the shell" "480 of 5000" "$out"
check_not "#4841 Python: ... the sentence alone, for a reader to build on, never the shell's closing words" "call was not made" "$out"
check_eq "#4841 Python: ... without asking GitHub" "1" "$(calls)"
scenario $'graphql 480 5000 1796938557 -\t[1]'
out="$(python3 "$WORKDIR/twin.py" "$DIR/lib" exit 2>&1)"; rc=$?
check_eq "#4841 Python: stop_exit exits 75" "75" "$rc"
check "#4841 Python: ... naming the reader" "the score stopped" "$out"
scenario $'core 4000 5000 1796938557 https://api.github.com/x?page=2\t[1]' $'core 3999 5000 1796938557 -\t[2]'
out="$(python3 "$WORKDIR/twin.py" "$DIR/lib" slurp 2>&1)"
check "#4841 Python: a paged call is paged by the shell helper" "0 [  [    1  ],  [    2  ]]" "$out"
check_eq "#4841 Python: the floor is the shell's one setting" "250" "$(GH_ALLOWANCE_FLOOR=250 python3 "$WORKDIR/twin.py" "$DIR/lib" floor 2>&1)"

# A stop found by the Python twin holds for a shell call in the same run, and the other way round.
scenario $'core 100 5000 1796938557 -\t[1]' $'core 90 5000 1796938557 -\t[2]'
python3 "$WORKDIR/twin.py" "$DIR/lib" two >/dev/null 2>&1
out="$(run_sh 'gha_gh api x; echo "rc=$?"')"
check "#4841 a stop the Python twin found holds for the shell in the same run" "rc=75" "$out"

# =================================================================================================
# 7. A run that reads GitHub and finds no allowance header at all says so once, whatever gh's log
#    looks like: a gh that logs nothing under GH_DEBUG=api leaves the floor off, and silence would
#    read as the floor being kept (L551).
# =================================================================================================
cat > "$WORKDIR/bin/gh-quiet" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
[ "${1:-}" != fail ] || { echo "gh: no such thing" >&2; exit 1; }
echo '[1]'
GH
chmod +x "$WORKDIR/bin/gh-quiet"
scenario
out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-quiet" run_sh 'gha_gh api x; gha_gh pr list --repo a/b; echo "rc=$?"')"
check_eq "#4841 a gh that logs nothing of its answers is said, once a run" "1" "$(grep -c "not held to the allowance floor" <<< "$out")"
check "#4841 ... and the calls are still made" "rc=0" "$out"
scenario
out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-quiet" run_sh 'gha_gh auth token -u someone; gha_gh fail')"
check_not "#4841 a command that asks GitHub nothing, or that failed, is not a missing reading" "not held" "$out"
# A stopped run still runs the words that ask GitHub nothing: an account's token comes from this
# Mac's own settings, and a caller walking its accounts needs it whatever the allowance is.
scenario
printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.$GHA_RUN"
out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-quiet" run_sh 'gha_gh auth token -u someone; echo "auth=$?"; gha_gh config get git_protocol; echo "config=$?"; gha_gh api x; echo "api=$?"')"
check "#4841 a stopped run still reads an account's token" $'[1]\nauth=0' "$out"
check "#4841 ... and gh's settings" "config=0" "$out"
check "#4841 ... while a call that asks GitHub is refused as before" "api=75" "$out"
check_eq "#4841 ... so gh ran for the two that ask nothing and not for the third" "2" "$(calls)"

# The reader of gh's log failing (awk broken) leaves no reading, said the same way: gh's exit is
# never taken for an allowance.
mkdir -p "$WORKDIR/noawk"
printf '#!/bin/bash\necho "awk: simulated failure" >&2\nexit 2\n' > "$WORKDIR/noawk/awk"
chmod +x "$WORKDIR/noawk/awk"
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]'
out="$(PATH="$WORKDIR/noawk:$PATH" run_sh 'gha_gh api x; echo "rc1=$?"; gha_gh api x; echo "rc2=$?"')"
check "#4841 with the log's reader failing, gh's answer still passes through" "[1]" "$out"
check "#4841 ... and its exit" "rc1=0" "$out"
check "#4841 ... the run is not stopped by a reading that was never made, nor gh cut off" $'[2]\nrc2=0' "$out"
check "#4841 ... and it is said that the floor is not being kept" "not held to the allowance floor" "$out"

# =================================================================================================
# 8. gh's log holds the answers' bodies, so no copy of it or of a listing's pages is left on disk,
#    whatever ends the call: here the whole process group is killed while gh is answering, as a
#    reader's deadline and the Python twin's timeout do.
# =================================================================================================
cat > "$WORKDIR/bin/gh-hold" <<'GH'
#!/usr/bin/env bash
n=$(( $(cat "$HOLD_DIR/n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$HOLD_DIR/n"
if [ "$n" -ge "$HOLD_ON" ]; then
  printf '* Request at 2026-12-10\n< HTTP/2.0 200 OK\n\n{"private": "body"}\n' >&2
  : > "$HOLD_DIR/started"
  exec sleep 60
fi
printf '* Request at 2026-12-10\n< HTTP/2.0 200 OK\n< Link: <https://api.github.com/x?page=2>; rel="next"\n< X-Ratelimit-Limit: 5000\n< X-Ratelimit-Remaining: 4000\n< X-Ratelimit-Reset: 1796938557\n< X-Ratelimit-Resource: core\n\n[1]\n\n* Request took 1ms\n\n' >&2
echo '[1]'
GH
chmod +x "$WORKDIR/bin/gh-hold"
cat > "$WORKDIR/kill.py" <<'PYK'
import os, signal, subprocess, sys, time
helper, hold_dir, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
env = dict(os.environ, TMPDIR=tmp, HOLD_DIR=hold_dir)
proc = subprocess.Popen(["bash", helper, "call"] + sys.argv[4:], env=env, start_new_session=True,
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
deadline = time.time() + 30
while not os.path.exists(os.path.join(hold_dir, "started")) and time.time() < deadline and proc.poll() is None:
    time.sleep(0.02)
print("gh answering: yes" if os.path.exists(os.path.join(hold_dir, "started")) else "gh answering: no")
try:
    os.killpg(proc.pid, signal.SIGKILL)
except OSError:
    pass
proc.wait()
print("left:", sorted(os.listdir(tmp)))
PYK
killed(){   # $1 = the call gh holds on, then the gh arguments; in the scenario just made
  local on="$1"; shift
  mkdir -p "$FAKE_DIR/hold" "$FAKE_DIR/tmp"
  GH_ALLOWANCE_GH="$WORKDIR/bin/gh-hold" HOLD_ON="$on" python3 "$WORKDIR/kill.py" "$LIB" "$FAKE_DIR/hold" "$FAKE_DIR/tmp" "$@" 2>&1
}
scenario
out="$(killed 1 api repos/a/b)"
check "#4841 the call was killed while gh was answering" "gh answering: yes" "$out"
check "#4841 ... and nothing of gh's log is left behind" "left: []" "$out"
scenario
out="$(killed 2 api --paginate --slurp "repos/a/b/branches?per_page=100")"
check "#4841 a paged listing was killed on its second page" "gh answering: yes" "$out"
check "#4841 ... and neither the log nor the pages read so far are left behind" "left: []" "$out"

# =================================================================================================
# 9. The run is more than a process id, which the system hands out again: a stop left under the id
#    alone does not hold a later process that was given the same one.
# =================================================================================================
scenario $'core 4000 5000 1796938557 -\t[1]'
out="$(unset GHA_RUN; run_sh 'printf "9999999999\tan older process\n" > "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.$$"; gha_gh api x; echo "rc=$?"')"
check "#4841 a stop filed under this process id alone does not hold this run" "rc=0" "$out"
cat > "$WORKDIR/reuse.py" <<'PYR'
import os, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_allowance
with open(os.path.join(os.environ["GH_ALLOWANCE_STATE_DIR"], "gh-allowance-stop.py%d" % os.getpid()), "w") as fh:
    fh.write("9999999999\tan older process\n")
try:
    print("ran", gh_allowance.run(["api", "x"]).returncode)
except gh_allowance.Stopped as e:
    print("stopped:", e.said)
PYR
scenario $'core 4000 5000 1796938557 -\t[1]'
out="$(unset GHA_RUN; python3 "$WORKDIR/reuse.py" "$DIR/lib" 2>&1)"
check_eq "#4841 Python: nor does one filed under the Python process id alone" "ran 0" "$out"

sleeps(){ [ ! -f "$FAKE_DIR/sleeps" ] || tr '\n' '|' < "$FAKE_DIR/sleeps"; }

# =================================================================================================
# 10. A server error (5xx) on a read is tried again a bounded number of times, with backoff, and
#     then named; it is never waited on as if the allowance would reset. The answer status is read
#     from gh's own log, as the real gh 2.89 writes it for an error (gh-2.89-not-found.stderr).
# =================================================================================================
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-not-found.stderr") 2>/dev/null; echo \"\$GHA_R_STATUS \$GHA_R_REM\"")"
check_eq "#4830 the answer's HTTP status is read from gh's log of an error" "404 4915" "$out"
out="$(run_sh "gha__read $(printf %q "$FIX/gh-2.89-pr-list.stderr") 2>/dev/null; echo \"\$GHA_R_STATUS\"")"
check_eq "#4830 ... and of a good answer" "200" "$out"

scenario $'core 4000 5000 1796938557 - 502\t{"message":"Server Error"}' $'core 3999 5000 1796938557 - 502\t{"message":"Server Error"}' $'core 3998 5000 1796938557 -\t{"ok":3}'
out="$(run_sh 'gha_gh api repos/a/b/actions/runs/1/jobs; echo "rc=$?"; echo "extra=$(gha_tries)"')"
check "#4830 a read GitHub answers 502 is tried again and its good answer printed" '{"ok":3}' "$out"
check "#4830 ... and the run counts the two tries beyond the first, for a reader's call count" "extra=2" "$out"
check "#4830 ... with gh's exit for that answer" "rc=0" "$out"
check_not "#4830 ... and none of the failed tries' bodies" "Server Error" "$out"
check_eq "#4830 ... after waits of 2 and 8 seconds, each before the next try" "2 after 1|8 after 2|" "$(sleeps)"
check_eq "#4830 ... three calls in all" "3" "$(calls)"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 - 502\t{"m":2}' $'core 3998 5000 1796938557 - 502\t{"m":3}' $'core 3997 5000 1796938557 - 502\t{"m":4}' $'core 3996 5000 1796938557 -\t[9]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api repos/a/b/actions/runs/1/jobs; echo "rc=$?"; gha_failed; echo "failed_rc=$?"; gha_stopped && echo STOPPED || echo running')"
check "#4830 a 502 on every try ends with gh's exit" "rc=1" "$out"
check_eq "#4830 ... after a bounded four tries, never a fifth" "4" "$(calls)"
check_eq "#4830 ... with backoff of 2, 8 and 32 seconds, never a wait for the reset" "2 after 1|8 after 2|32 after 3|" "$(sleeps)"
check "#4830 ... naming what failed, and how often" "GitHub answered HTTP 502 to \`gh api repos/a/b/actions/runs/1/jobs\` on each of 4 tries" "$out"
check "#4830 ... and saying a server error is not the allowance" "not the allowance running out" "$out"
check "#4830 ... which a reader reads back in short" $'HTTP 502 on each of 4 tries\nfailed_rc=0' "$out"
check "#4830 ... and the run is not stopped by it" "running" "$out"
check "#4830 the last try's body is what gh printed, as without a retry" '{"m":4}' "$out"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 4000 5000 1796938557 - 502\t{"m":2}' $'core 4000 5000 1796938557 - 502\t{"m":3}' \
  $'core 4000 5000 1796938557 - 502\t{"m":4}' $'core 4000 5000 1796938557 - 502\t{"m":5}' $'core 4000 5000 1796938557 - 502\t{"m":6}' \
  $'core 4000 5000 1796938557 - 502\t{"m":7}' $'core 4000 5000 1796938557 - 502\t{"m":8}' $'core 4000 5000 1796938557 - 502\t{"m":9}'
out="$(GH_ALLOWANCE_RETRIES=8 run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check_eq "#4830 with many retries the backoff stops growing at 300 seconds a wait" \
  "2 after 1|8 after 2|32 after 3|128 after 4|300 after 5|300 after 6|300 after 7|300 after 8|" "$(sleeps)"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
out="$(GH_ALLOWANCE_RETRIES=0 run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check_eq "#4830 GH_ALLOWANCE_RETRIES=0 tries a read once" "1|" "$(calls)|$(sleeps)"

scenario $'core 4000 5000 1796938557 - 404\t{"message":"Not Found"}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"; gha_failed || echo "none failed"')"
check_eq "#4830 a 404 is an answer, never tried again" "1|" "$(calls)|$(sleeps)"
check "#4830 ... its body and gh's exit pass through as before" $'{"message":"Not Found"}\n' "$out"
check "#4830 ... with nothing named as a server error" "none failed" "$out"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api -X POST repos/a/b/issues -f title=x; echo "rc=$?"')"
check_eq "#4830 a write is never tried again, since a server error does not say it was not made" "1|" "$(calls)|$(sleeps)"
scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b/issues -f title=x; echo "rc=$?"')"
check_eq "#4830 ... nor a call that sends fields, which gh sends as a POST" "1|" "$(calls)|$(sleeps)"
scenario $'graphql 4000 5000 1796938557 - 502\t{"m":1}' $'graphql 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api graphql -f query="mutation { addStar(input: {}) { clientMutationId } }"; echo "rc=$?"')"
check_eq "#4830 ... nor a GraphQL mutation" "1|" "$(calls)|$(sleeps)"
scenario $'graphql 4000 5000 1796938557 - 502\t{"m":1}' $'graphql 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api graphql -f query="query { viewer { login } }"; echo "rc=$?"')"
check_eq "#4830 a GraphQL query is a read and is tried again" "2|2 after 1|" "$(calls)|$(sleeps)"
scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api -X GET search/issues -f q=repo:a/b; echo "rc=$?"')"
check_eq "#4830 ... and so is a GET that carries its query as fields" "2|2 after 1|" "$(calls)|$(sleeps)"
scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh issue comment 5 --body x; echo "rc=$?"')"
check_eq "#4830 ... and a gh word that writes is never tried again" "1|" "$(calls)|$(sleeps)"
scenario $'graphql 4000 5000 1796938557 - 502\t{"m":1}' $'graphql 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh pr list --repo a/b; echo "rc=$?"')"
check_eq "#4830 ... while gh pr list, a read, is" "2|2 after 1|" "$(calls)|$(sleeps)"

# A secondary rate limit (403 or 429 with allowance left) is waited out for its Retry-After.
scenario $'core 4000 5000 1796938557 - 403 30\t{"message":"secondary rate limit"}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check "#4830 a secondary rate limit is tried again after GitHub's Retry-After" $'[9]\nrc=0' "$out"
check_eq "#4830 ... waiting the 30 seconds it named" "30 after 1|" "$(sleeps)"
scenario $'core 4000 5000 1796938557 - 429\t{"m":1}' $'core 3999 5000 1796938557 - 429\t{"m":2}' $'core 3998 5000 1796938557 - 429\t{"m":3}' $'core 3997 5000 1796938557 - 429\t{"m":4}'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"; gha_failed')"
check "#4830 a secondary rate limit on every try is named as one" "on each of 4 tries, waiting 2, 8 and 32 seconds between them, so the call failed. A secondary rate limit is not the hourly allowance running out" "$out"
check "#4830 ... read back in short by its status" "HTTP 429 on each of 4 tries" "$out"
check_not "#4830 ... and never called a server error" "server error" "$out"
scenario $'core 4000 5000 1796938557 - 403\t{"message":"Resource not accessible"}' $'core 3999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check_eq "#4830 a 403 with allowance left and no Retry-After is a refusal, never tried again" "1|" "$(calls)|$(sleeps)"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
cat > "$WORKDIR/retry.py" <<'PYR'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_allowance
r = gh_allowance.run(["api", "repos/a/b"])
print("rc", r.returncode, r.stdout.strip())
PYR
out="$(python3 "$WORKDIR/retry.py" "$DIR/lib" 2>&1)"
check_eq "#4830 Python: a server error is tried again by the shell's one rule" "rc 0 [9]|2 after 1|" "$out|$(sleeps)"

# =================================================================================================
# 11. Refused for the rate limit: without GH_ALLOWANCE_WAIT the run stops (75); with it, the next
#     call waits for GitHub's reset and the run carries on, never asking under the floor first.
# =================================================================================================
scenario $'core 0 5000 1796938557 - 403\t{"message":"API rate limit exceeded"}' $'core 4999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b; echo "rc=$?"; gha_gh api repos/a/c; echo "rc2=$?"')"
check "#4830 a call GitHub refuses for the rate limit stops the run, 75, told apart from a server error" "rc=75" "$out"
check "#4830 ... saying it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE: the core allowance has 0 of 5000 left" "$out"
check_not "#4830 ... and printing no refusal body as an answer" "API rate limit exceeded\"}" "$out"
check "#4830 ... the next call is not made" "rc2=75" "$out"
check_eq "#4830 ... and nothing is tried again or waited on" "1|" "$(calls)|$(sleeps)"

# A reader under set -u (merge-ahead.sh is one) whose run is already stopped: a slurped listing's
# first page is held at the gate, before any reading is set, and the run stops with 75, no crash.
scenario $'core 480 5000 1796938557 -\t[1]'
run_sh 'gha_gh api x' >/dev/null
out="$(run_sh 'set -u; gha_gh api --paginate --slurp "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4830 under set -u a slurped listing a stopped run holds returns 75" "rc=75" "$out"
check_not "#4830 ... never crashing on a reading that was never set" "unbound variable" "$out"

# A reader counting its calls tells a call GitHub refused, which was made, from one the stop held,
# which was not: both return 75.
scenario $'core 0 5000 1796938557 - 403\t{"message":"API rate limit exceeded"}' $'core 4999 5000 1796938557 -\t[9]'
out="$(run_sh 'gha_gh api repos/a/b; echo "refused=$(gha_refused)"; gha_gh api repos/a/c; echo "refused2=$(gha_refused)"')"
check "#4830 a call GitHub refused for the rate limit is counted as one GitHub was asked" "refused=1" "$out"
check "#4830 ... and one the stop held, never made, is not" "refused2=1" "$out"
scenario $'core 0 5000 1796938557 - 403\t{"message":"API rate limit exceeded"}' $'core 4999 5000 1796938557 -\t[9]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api repos/a/b >/dev/null; echo "extra=$(gha_tries) refused=$(gha_refused)"')"
check "#4830 with the wait, the call made again after a refusal is an extra try, and nothing is left refused" "extra=1 refused=0" "$out"

scenario $'core 0 5000 1796938557 - 403\t{"message":"API rate limit exceeded"}' $'core 4999 5000 1796938557 -\t[9]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api -X POST repos/a/b/issues -f title=x; echo "rc=$?"')"
check "#4830 a write GitHub refuses for the rate limit returns 75 as a read does" "rc=75" "$out"
check "#4830 ... saying GitHub refused it for the rate limit" "GitHub refused gh api repos/a/b/issues for the rate limit" "$out"
check_eq "#4830 ... and is never made again, even with the wait on" "1|" "$(calls)|$(sleeps)"

scenario $'core 0 5000 1796938557 - 403\t{"message":"API rate limit exceeded"}' $'core 4999 5000 1796938557 -\t[9]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api repos/a/b; echo "rc=$?"')"
check "#4830 with GH_ALLOWANCE_WAIT=1 a call refused for the rate limit waits for the reset and is made again" $'[9]\nrc=0' "$out"
check_eq "#4830 ... waiting from the clock to GitHub's reset and 5 seconds more, before the second call" "562 after 1|" "$(sleeps)"
check "#4830 ... saying it waits, and until when in ET" "waiting until 4:35 PM ET" "$out"

scenario $'core 480 5000 1796938557 -\t[1]' $'core 4999 5000 1796938557 -\t[2]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api x; echo "rc1=$?"; gha_gh api y; echo "rc2=$?"; gha_stopped && echo STOPPED || echo running')"
check "#4830 waiting: the answer that went under the floor is printed" $'[1]\nrc1=0' "$out"
check "#4830 ... and the next call waits for the reset, then is made" $'[2]\nrc2=0' "$out"
check_eq "#4830 ... no call made under the floor: the wait comes before the second call" "562 after 1|" "$(sleeps)"
check "#4830 ... and the stop is lifted once waited out" "running" "$out"

scenario $'core 480 5000 1796945200 -\t[1]' $'core 4999 5000 1796945200 -\t[2]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api x; gha_gh api y; echo "rc2=$?"')"
check "#4830 a reset more than an hour and five minutes away is not waited for: the run stops" "rc2=75" "$out"
check "#4830 ... saying why" "more than 3900 seconds away" "$out"
check_eq "#4830 ... and nothing slept" "" "$(sleeps)"

scenario $'core 480 5000 1796938557 https://api.github.com/x?page=2\t[1]' $'core 4999 5000 1796938557 -\t[2]'
out="$(GH_ALLOWANCE_WAIT=1 run_sh 'gha_gh api --paginate "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4830 a paged listing under the floor waits between pages and comes back whole" $'[1]\ngh-allowance: waiting until 4:35 PM ET' "$out"
check "#4830 ... its second page after the wait" $'[2]\nrc=0' "$out"
check_eq "#4830 ... the wait before the second page" "562 after 1|" "$(sleeps)"

scenario $'core 480 5000 1796938557 -\t[1]' $'core 4999 5000 1796938557 -\t[2]'
out="$(GH_ALLOWANCE_WAIT=1 python3 "$WORKDIR/twin.py" "$DIR/lib" two 2>&1)"
check "#4830 Python: with GH_ALLOWANCE_WAIT=1 the twin waits as the shell does" "second ran" "$out"
check_eq "#4830 Python: ... for the same reset" "562 after 1|" "$(sleeps)"

# =================================================================================================
# 12. A checkpoint (gha_checkpoint_open) keeps each good answer to a read, so a run that is stopped
#     or killed and started again with the same name and key reads those again from it and asks
#     GitHub only for the rest. Each answer is written whole and then renamed, so a crash mid write
#     leaves nothing that is read as an answer.
# =================================================================================================
check_eq "#5757 a reader that keeps no checkpoint loads none of its code, nor the pid lock it takes" "" "$(run_sh 'declare -F gha_checkpoint_open gha_checkpoint_release take_pid_lock pid_running')"
mkdir -p "$WORKDIR/alone"
installed="$(python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORKDIR/alone" gh-allowance-checkpoint.sh 2>&1)"; irc=$?
check_eq "#5757 the checkpoint installs with what it sources: ${installed:0:300}" "0" "$irc"
rm "$WORKDIR/alone/gh-allowance.sh"
check_eq "#5757 the checkpoint refuses to load with no floor beside it" "99" "$(RUN_LIB="$WORKDIR/alone/gh-allowance-checkpoint.sh" run_sh 'gha_checkpoint_open k k' >/dev/null; echo $?)"
RUN_LIB="$CKPT_LIB"
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]' $'core 3998 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_checkpoint_open gap "acme/widget 7d"; echo "resumed=[$GHA_CKPT_RESUMED]"; gha_gh api x; gha_gh api y; gha_gh api -X POST z >/dev/null')"
check "#4830 a first run starts a checkpoint fresh" "resumed=[]" "$out"
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/gap/* 2>/dev/null)"
check_eq "#4830 ... in a folder only its owner can open" "700" "$(stat -c %a "$ck" 2>/dev/null || stat -f %Lp "$ck")"
check_eq "#4830 ... keeping the two reads, never the write" "2" "$(ls "$ck" | grep -c '^a\.')"
answers=("$ck"/a.*)
check_eq "#4830 ... each answer readable by its owner alone" "600" "$(stat -c %a "${answers[0]}" 2>/dev/null || stat -f %Lp "${answers[0]}")"
: > "$FAKE_LOG"; printf '%s\n' $'core 3000 5000 1796938557 -\t[3]' > "$FAKE_DIR/answers"
out="$(run_sh 'gha_checkpoint_open gap "acme/widget 7d"; echo "resumed=[$GHA_CKPT_RESUMED] kept=$GHA_CKPT_KEPT"; gha_gh api x; gha_gh api y; gha_gh api w; echo "replays=$(gha_replays)"')"
check "#4830 the same name and key resume it, saying when the first run started and what it kept" "resumed=[1796938000] kept=2" "$out"
check "#4830 ... the kept answers are read from it" $'[1]\n[2]\n[3]' "$out"
check_eq "#4830 ... and GitHub is asked only for the one not kept" "api w" "$(cat "$FAKE_LOG")"
check "#4830 ... and the reader can count what it did not ask" "replays=2" "$out"
out="$(run_sh 'gha_checkpoint_open gap "acme/widget 30d"; echo "resumed=[$GHA_CKPT_RESUMED]"')"
check "#4830 another key is another run, never resumed from this one" "resumed=[]" "$out"

scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]'
out="$(run_sh 'gha_checkpoint_open again k; gha_gh api x; gha_gh api x')"
check_eq "#4830 a run never reads its own answers back: only a stopped run's are kept for the next" "2" "$(calls)"

scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 4000 5000 1796938557 - 404\t{"m":2}'
out="$(GH_ALLOWANCE_RETRIES=0 run_sh 'gha_checkpoint_open bad k; gha_gh api x; gha_gh api y')"
check_eq "#4830 an answer that failed is never kept" "0" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/bad/*/ | grep -c '^a\.')"

scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[1]'
out="$(run_sh 'gha_checkpoint_open close k; gha_gh api x >/dev/null; d="$GHA_CHECKPOINT"; gha_checkpoint_close; [ -e "$d" ] && echo left || echo gone')"
check "#4830 closing a checkpoint removes it and every answer it held" "gone" "$out"
out="$(run_sh 'gha_checkpoint_open close k; echo "resumed=[$GHA_CKPT_RESUMED]"')"
check "#4830 ... so the next run starts fresh" "resumed=[]" "$out"

scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[1]'
run_sh 'gha_checkpoint_open old k; gha_gh api x' >/dev/null
out="$(GH_ALLOWANCE_NOW=$((GH_ALLOWANCE_NOW + 86401)) run_sh 'gha_checkpoint_open old k; echo "resumed=[$GHA_CKPT_RESUMED]"; gha_gh api x')"
check "#4830 a checkpoint started more than a day before is not resumed" "resumed=[]" "$out"
check_eq "#4830 ... and its answers are asked for again" "2" "$(calls)"

scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[fresh]'
run_sh 'gha_checkpoint_open torn k; gha_gh api x' >/dev/null
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/torn/*)"
a="$(ls "$ck" | grep '^a\.')"; printf '[1, 2' > "$ck/.tmp.999.${a#a.}.a"; rm -f "$ck/$a"
out="$(run_sh 'gha_checkpoint_open torn k; echo "kept=$GHA_CKPT_KEPT"; gha_gh api x')"
check "#4830 an answer whose write was cut short is never read as one" "kept=0" "$out"
check "#4830 ... and is asked for again" "[fresh]" "$out"

scenario $'core 4000 5000 1796938557 https://api.github.com/x?page=2\t[1]' $'core 480 5000 1796938557 https://api.github.com/x?page=3\t[2]' $'core 4999 5000 1796938557 -\t[3]'
out="$(run_sh 'gha_checkpoint_open pages k; gha_gh api --paginate "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4830 a paged listing stopped between pages" "rc=75" "$out"
check "#4830 ... says it picks up from its checkpoint when run again" "picks up from its checkpoint" "$(run_sh 'GHA_CHECKPOINT=/x; GHA_SAID=low; gha_stop_exit "the reader"' )"
# Run again as a new process is: a run of its own, which the stop above does not hold.
: > "$FAKE_LOG"; printf '%s\n' $'core 4999 5000 1796938557 -\t[3]' > "$FAKE_DIR/answers"
out="$(GHA_RUN="t${n_case}again" run_sh 'gha_checkpoint_open pages k; gha_gh api --paginate "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4830 ... run again, it comes back whole, its kept pages read with their next page links" $'[1]\n[2]\n[3]\nrc=0' "$out"
check_eq "#4830 ... asking GitHub only for the page it never read" "api https://api.github.com/x?page=3" "$(cat "$FAKE_LOG")"

scenario $'core 4000 5000 1796938557 -\t[1]'
out="$(run_sh 'gha_checkpoint_open pin k; gha_checkpoint_value now 111; echo; gha_checkpoint_value now 222')"
check_eq "#4830 a value a run pins in its checkpoint is the first one given" $'111\n111' "$out"
out="$(run_sh 'gha_checkpoint_open pin k; gha_checkpoint_value now 333')"
check_eq "#4830 ... and a resumed run reads it back" "111" "$out"

# A checkpoint left more than a day, of any reader, is removed by the next open of any. The sweep
# reads the folders' own times, so these are set on disk, a day and an hour back and a day less one.
# A checkpoint is a folder named for a hash, holding the started file its writer makes first.
hours_ago(){ date -v-"$1"H +%Y%m%d%H%M 2>/dev/null || date -d "$1 hours ago" +%Y%m%d%H%M; }
H1=11111111111111111111111111111111; H2=22222222222222222222222222222222; H3=33333333333333333333333333333333
fake_ckpt(){   # fake_ckpt <reader> <hash> <hours ago>: a checkpoint as gha_checkpoint_open leaves one
  mkdir -p "$GH_ALLOWANCE_CHECKPOINT_DIR/$1/$2"; printf '1\n' > "$GH_ALLOWANCE_CHECKPOINT_DIR/$1/$2/started"
  touch -t "$(hours_ago "$3")" "$GH_ALLOWANCE_CHECKPOINT_DIR/$1/$2"
}
here(){ [ -e "$1" ] && echo left || echo gone; }
scenario
fake_ckpt other "$H1" 25; fake_ckpt other "$H2" 23; fake_ckpt sweep "$H3" 25
run_sh 'gha_checkpoint_open sweep k' >/dev/null
check_eq "#4830 a checkpoint of this reader left 25 hours is removed when it next opens one" "gone" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/sweep/$H3")"
check_eq "#4830 ... and so is another reader's" "gone" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H1")"
check_eq "#4830 ... while one left 23 hours stays" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H2")"
# The sweep keeps what a run could still resume: a resume window set to two days keeps a folder
# the fixture ages to 25 hours (both are settings of this test, not measured).
fake_ckpt other "$H3" 25
GH_ALLOWANCE_CHECKPOINT_AGE=172800 run_sh 'gha_checkpoint_open sweep k' >/dev/null
check_eq "#4830 with GH_ALLOWANCE_CHECKPOINT_AGE at two days a folder left 25 hours is kept" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H3")"
# A run's own files in the state folder (its stop and the counts beside it) are removed by the next
# stop any run writes once they are a day old. find's -mtime +1 matched only files 48 hours old,
# on this Mac's find as on GNU's (measured 2026-12-11), so the age is said in minutes.
scenario $'core 300 5000 1796938557 -\t[1]'
st="$GH_ALLOWANCE_STATE_DIR"
printf '1\tlow\n' > "$st/gh-allowance-stop.day"; printf '..' > "$st/gh-allowance-stop.day.tries"; printf '1\tlow\n' > "$st/gh-allowance-stop.fresh"
touch -t "$(hours_ago 25)" "$st/gh-allowance-stop.day" "$st/gh-allowance-stop.day.tries"; touch -t "$(hours_ago 23)" "$st/gh-allowance-stop.fresh"
run_sh 'gha_gh api x >/dev/null'
check_eq "#4945 a run's stop and its count of tries left 25 hours are removed by the next stop written" "gone|gone" "$(here "$st/gh-allowance-stop.day")|$(here "$st/gh-allowance-stop.day.tries")"
check_eq "#4945 ... while a stop left 23 hours stays" "left" "$(here "$st/gh-allowance-stop.fresh")"
# GH_ALLOWANCE_CHECKPOINT_DIR is a caller's setting, so the sweep removes only what a checkpoint
# wrote there: a folder that is not one, however old, and a file that only looks like a lock, stay.
scenario
mkdir -p "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/$H1" "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/drafts"
printf 'keep\n' > "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/$H1/mine.txt"; printf '1\n' > "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/drafts/started"
printf 'keep\n' > "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.todo.lock"
dead="$(bash -c 'echo $$')"; printf '%s\n' "$dead" > "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.$H2.lock"
touch -t "$(hours_ago 25)" "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/$H1" "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/drafts" "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.todo.lock" "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.$H2.lock"
run_sh 'gha_checkpoint_open sweep3 k' >/dev/null
check_eq "#4830 an old folder named like a checkpoint but holding no started file is left alone" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/$H1/mine.txt")"
check_eq "#4830 ... and so is an old folder with a started file but not a checkpoint's name" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/drafts")"
check_eq "#4830 ... and an old file that is not a checkpoint's lock" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.todo.lock")"
check_eq "#4830 ... while an old checkpoint lock whose run has gone and whose folder is gone is removed" "gone" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/notes/.$H2.lock")"
# The other two places that remove a folder hold to the same rule. A folder at a checkpoint's own
# path that holds no started file was not written by a checkpoint, and is left as it is.
scenario
ck="$(run_sh 'gha_checkpoint_open shape k; printf %s "$GHA_CHECKPOINT"')"
rm -f "$ck/started"; printf 'keep\n' > "$ck/mine.txt"
out="$(run_sh 'gha_checkpoint_open shape k; echo "rc=$?"')"
check "#4830 a folder at a checkpoint's path with no started file is not opened as one" "rc=1" "$out"
check_eq "#4830 ... and nothing in it is removed" "left" "$(here "$ck/mine.txt")"
# Close removes only a checkpoint, whatever GHA_CHECKPOINT names (the Python twin passes it in).
mkdir -p "$WORKDIR/notmine"; printf '1\n' > "$WORKDIR/notmine/started"; printf 'keep\n' > "$WORKDIR/notmine/mine.txt"
run_sh "GHA_CHECKPOINT=$(printf %q "$WORKDIR/notmine"); gha_checkpoint_close" >/dev/null
check_eq "#4830 closing a GHA_CHECKPOINT that is not a checkpoint's folder removes nothing" "left" "$(here "$WORKDIR/notmine/mine.txt")"
# A close that cannot remove the folder says when the sweep will, by what the sweep goes by.
scenario
ck="$(run_sh 'gha_checkpoint_open stuck k; printf %s "$GHA_CHECKPOINT"')"
chmod 500 "${ck%/*}"
out="$(run_sh "GHA_CHECKPOINT=$(printf %q "$ck"); gha_checkpoint_close")"
chmod 700 "${ck%/*}"
check "#4830 a close that could not remove its checkpoint says so" "could not be removed" "$out"
check "#4830 ... and names the setting the sweep reads the folder's age against" "GH_ALLOWANCE_CHECKPOINT_AGE" "$out"

# KILL POINTS. The run is killed (SIGKILL, every shell of it) right before or after the first
# COMMAND whose arguments match PATTERN, as a crash there would leave it; the next run must resume
# or start clean, and never be left with no checkpoint for good.
die_at(){   # die_at before|after COMMAND PATTERN SCRIPT
  rm -f "$WORKDIR/fired"
  printf '. %q || exit 99\n%s(){ case "$*" in %s) [ %s = before ] || command %s "$@"; : > %q; kill -9 $$; sh -c "kill -9 \$PPID"; exit 137 ;; esac; command %s "$@"; }\n%s\n' \
    "$CKPT_LIB" "$2" "$3" "$1" "$2" "$WORKDIR/fired" "$2" "$4" > "$WORKDIR/driver.sh"
  ( bash "$WORKDIR/driver.sh" >/dev/null 2>&1; true ) 2>/dev/null
  check_eq "#4830 the kill $1 $2 $3 fired, in: $4" "fired" "$(fired)"
}
# Killed just after the removal of a checkpoint starts: the first rm -rf of a folder holding a
# started file, the checkpoint itself or the .del.<hash>.<pid> it was renamed to, gets as far as
# that file and the run is killed there.
die_mid_rm(){   # die_mid_rm SCRIPT
  rm -f "$WORKDIR/fired"
  printf '. %q || exit 99\nrm(){ if [ "$1" = -rf ] && [[ "${2##*/}" =~ ^(\\.del\\.)?[0-9a-f]{32}(\\.[0-9]+)?$ ]] && [ -f "$2/started" ]; then command rm -f "$2/started"; : > %q; kill -9 $$; sh -c "kill -9 \$PPID"; exit 137; fi; command rm "$@"; }\n%s\n' \
    "$CKPT_LIB" "$WORKDIR/fired" "$1" > "$WORKDIR/driver.sh"
  ( bash "$WORKDIR/driver.sh" >/dev/null 2>&1; true ) 2>/dev/null
  check_eq "#4830 the kill part way through an rm -rf fired, in: $1" "fired" "$(fired)"
}
fired(){ [ -e "$WORKDIR/fired" ] && echo fired || echo "never fired"; }
reopen(){ run_sh "gha_checkpoint_open $1 k; echo \"rc=\$? resumed=[\$GHA_CKPT_RESUMED] kept=\$GHA_CKPT_KEPT\""; }
leftovers(){ ls -A "$GH_ALLOWANCE_CHECKPOINT_DIR/$1" 2>/dev/null | grep -c -E '^\.(new|del)\.' || true; }
later=$((GH_ALLOWANCE_NOW + 86401))

scenario
die_at after mkdir "*/kmk/*" 'gha_checkpoint_open kmk k'
check "#4830 killed once open made the checkpoint's folder, the next run starts clean" "rc=0 resumed=[] kept=0" "$(reopen kmk)"
check_eq "#4830 ... and nothing of the killed open is left" "0" "$(leftovers kmk)"
scenario
die_at before mv "*/kmv/.new.*" 'gha_checkpoint_open kmv k'
check "#4830 killed with started written but the folder not yet in place, the next run starts clean" "rc=0 resumed=[] kept=0" "$(reopen kmv)"
check_eq "#4830 ... and the folder it was building is removed" "0" "$(leftovers kmv)"
scenario
die_at after mv "*/kin/.new.*" 'gha_checkpoint_open kin k'
check "#4830 killed just after the folder went into place, the next run resumes it" "rc=0 resumed=[1796938000] kept=0" "$(reopen kin)"
scenario
die_at before ln "*" 'gha_checkpoint_open kln k'
check "#4830 killed before taking the lock, the next run starts clean" "rc=0 resumed=[] kept=0" "$(reopen kln)"
scenario
die_at after ln "*" 'gha_checkpoint_open klk k'
check "#4830 killed holding the lock with no folder yet, the next run takes the lock and starts clean" "rc=0 resumed=[] kept=0" "$(reopen klk)"
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]' $'core 3998 5000 1796938557 -\t[3]'
run_sh 'gha_checkpoint_open krs k; gha_gh api x; gha_gh api y' >/dev/null
die_at after mv "*/kept/" 'gha_checkpoint_open krs k'
check "#4830 killed while a resume moved the kept answers, the next run resumes with both" "rc=0 resumed=[1796938000] kept=2" "$(reopen krs)"
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[1]'
die_at after mv "*/n.*" 'gha_checkpoint_open kan k; gha_gh api x'
check "#4830 killed between an answer's link and its body, the next run keeps no half answer" "rc=0 resumed=[1796938000] kept=0" "$(reopen kan)"
scenario $'core 4000 5000 1796938557 -\t[1]'
run_sh 'gha_checkpoint_open kex k; gha_gh api x' >/dev/null
GH_ALLOWANCE_NOW=$later die_at after mv "*/.del.*" 'gha_checkpoint_open kex k'
check "#4830 killed removing an expired checkpoint, the next run starts clean" "rc=0 resumed=[] kept=0" "$(GH_ALLOWANCE_NOW=$later reopen kex)"
check_eq "#4830 ... and what the killed run was removing is gone" "0" "$(leftovers kex)"
scenario $'core 4000 5000 1796938557 -\t[1]'
run_sh 'gha_checkpoint_open kxr k; gha_gh api x' >/dev/null
GH_ALLOWANCE_NOW=$later die_mid_rm 'gha_checkpoint_open kxr k'
check "#4830 killed part way through removing an expired checkpoint, the next run starts clean" "rc=0 resumed=[] kept=0" "$(GH_ALLOWANCE_NOW=$later reopen kxr)"
scenario $'core 4000 5000 1796938557 -\t[1]'
die_at after mv "*/.del.*" 'gha_checkpoint_open kcl k; gha_gh api x; gha_checkpoint_close'
check "#4830 killed closing a checkpoint, the next run starts clean" "rc=0 resumed=[] kept=0" "$(reopen kcl)"
check_eq "#4830 ... and what the close was removing is gone" "0" "$(leftovers kcl)"
scenario $'core 4000 5000 1796938557 -\t[1]'
die_mid_rm 'gha_checkpoint_open kcr k; gha_gh api x; gha_checkpoint_close'
check "#4830 killed part way through a close, the next run is not left without a checkpoint" "rc=0 resumed=[] kept=0" "$(reopen kcr)"
scenario
fake_ckpt other "$H1" 25
die_at after mv "*/.del.*" 'gha_checkpoint_open ksw k'
run_sh 'gha_checkpoint_open ksw2 k' >/dev/null
check_eq "#4830 killed while the sweep removed an old checkpoint, the next sweep finishes it" "gone|0" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H1")|$(leftovers other)"
scenario
fake_ckpt other "$H1" 25
die_mid_rm 'gha_checkpoint_open ksr k'
run_sh 'gha_checkpoint_open ksr2 k' >/dev/null
check_eq "#4830 killed part way through the sweep removing an old checkpoint, the next sweep removes the rest" "gone" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H1")"
scenario
fake_ckpt other "$H1" 25
die_at after ln "*/other/*" 'gha_checkpoint_open ksl k'
run_sh 'gha_checkpoint_open ksl2 k' >/dev/null
check_eq "#4830 killed holding an old checkpoint's lock in the sweep, the next sweep takes it over and removes it" "gone" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H1")"
# Something else making the folder just before the rename would have mv put the new one inside it:
# that is undone, refused, and what the other made is left as it was.
scenario
printf '. %q || exit 99\nmv(){ case "$1" in */.new.*) command mkdir "$2"; printf keep > "$2/mine.txt" ;; esac; command mv "$@"; }\ngha_checkpoint_open krace k; echo "rc=$?"\n' "$CKPT_LIB" > "$WORKDIR/driver.sh"
out="$(bash "$WORKDIR/driver.sh" 2>&1)"
check "#4830 a folder made in the checkpoint's place just before the rename is not opened as one" "rc=1" "$out"
check_eq "#4830 ... and is left holding only what was put there" "mine.txt" "$(ls -A "$GH_ALLOWANCE_CHECKPOINT_DIR"/krace/*/)"
check_eq "#4830 ... with nothing of the run's own left beside it" "0" "$(leftovers krace)"
# The sweep removes the leftover of a killed open or removal only in its exact shape and only once
# its run has gone: one of a live run, and anything merely named like one, stay.
scenario
mkdir -p "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.new.$H1.$$" "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.new.notahash.1" "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.del.$H2.x"
run_sh 'gha_checkpoint_open kshape k' >/dev/null
check_eq "#4830 a leftover of a run still going is kept" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.new.$H1.$$")"
check_eq "#4830 ... and folders only named like one stay" "left|left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.new.notahash.1")|$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.del.$H2.x")"

# Three runs: the third counts only its own read backs, never those of the run it resumed.
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]'
run_sh 'gha_checkpoint_open three k; gha_gh api x' >/dev/null
run_sh 'gha_checkpoint_open three k; gha_gh api x; gha_gh api y' >/dev/null
out="$(run_sh 'gha_checkpoint_open three k; echo "start=$(gha_replays)"; gha_gh api x >/dev/null; gha_gh api y >/dev/null; echo "replays=$(gha_replays)"')"
check "#4830 a run resumed from a resumed run starts with no read backs of its own" "start=0" "$out"
check "#4830 ... and counts the two it read back, not the second run's as well" "replays=2" "$out"
check_eq "#4830 ... GitHub asked twice over all three runs" "2" "$(calls)"

# Killed mid answer: the answers before are kept, the one being read is not, and the next run asks
# only for that one.
scenario
mkdir -p "$FAKE_DIR/hold" "$FAKE_DIR/tmp"
run_sh 'gha_checkpoint_open killed k' >/dev/null
ckpt="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/killed/*)"
out="$(GHA_CHECKPOINT="$ckpt" GH_ALLOWANCE_GH="$WORKDIR/bin/gh-hold" HOLD_ON=2 python3 "$WORKDIR/kill.py" "$LIB" "$FAKE_DIR/hold" "$FAKE_DIR/tmp" api --paginate "repos/a/b/branches?per_page=100" 2>&1)"
check "#4830 a paged listing in a checkpoint was killed on its second page" "gh answering: yes" "$out"
check_eq "#4830 ... its first page is kept whole, the second not at all" "1" "$(ls "$ckpt" | grep -c '^a\.')"
cat > "$WORKDIR/bin/gh-last" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
printf '* Request at 2026-12-10\n< HTTP/2.0 200 OK\n< X-Ratelimit-Limit: 5000\n< X-Ratelimit-Remaining: 4000\n< X-Ratelimit-Reset: 1796938557\n< X-Ratelimit-Resource: core\n\n[2]\n\n* Request took 1ms\n\n' >&2
echo '[2]'
GH
chmod +x "$WORKDIR/bin/gh-last"
out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-last" run_sh 'gha_checkpoint_open killed k; gha_gh api --paginate "repos/a/b/branches?per_page=100"; echo "rc=$?"')"
check "#4830 ... and the next run reads the kept page and asks only for the one it lost" $'[1]\n[2]\nrc=0' "$out"
check_eq "#4830 ... one call" "api https://api.github.com/x?page=2" "$(cat "$FAKE_LOG")"

# Two runs of one checkpoint at once: the second is refused while the first lives, since it would ask
# for and keep the same answers and the first one's close would remove its folder under it. The
# lock is a hidden file beside the folder, holding the pid of the run that has it open.
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 3999 5000 1796938557 -\t[2]'
run_sh 'gha_checkpoint_open busy k; gha_gh api x' >/dev/null
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/busy/*)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 a run that ended without closing leaves its lock behind, with its pid" "yes" "$([ -s "$lock" ] && echo yes || echo no)"
printf '%s\n' "$$" > "$lock"
out="$(run_sh 'gha_checkpoint_open busy k; echo "rc=$? ck=[${GHA_CHECKPOINT:-}]"; gha_gh api x')"
check "#4830 a second run while the first lives is refused, 2, with no checkpoint" "rc=2 ck=[]" "$out"
check "#4830 ... naming the run that has it and what to do" "another run (pid $$) has the checkpoint" "$out"
check "#4830 ... and the lock to remove if no such run is going" "remove $lock" "$out"
check_eq "#4830 ... leaving the first run's folder and answers as they were" "1" "$(ls "$ck" | grep -c '^a\.')"
dead="$(bash -c 'echo $$')"
printf '%s\n' "$dead" > "$lock"
out="$(run_sh 'gha_checkpoint_open busy k; echo "rc=$? kept=$GHA_CKPT_KEPT"; echo "holder=$(cat '"$(printf %q "$lock")"')"; echo "me=$$"')"
check "#4830 a lock whose run has gone is taken over, and the checkpoint resumed" "rc=0 kept=1" "$out"
check_eq "#4830 ... the lock now this run's" "1" "$(printf '%s\n' "$out" | awk -F= '/^holder=/ { split($2, w, " "); h = w[1] } /^me=/ { m = $2 } END { print (h == m && h != "") }')"
check_eq "#4945 ... naming when this run started beside its pid, so a pid handed on later is told from it" "1" "$(printf '%s\n' "$out" | awk -F= '/^holder=/ { n = split($2, w, " ") } END { print (n >= 5) }')"
out="$(run_sh 'gha_checkpoint_open busy k; gha_checkpoint_close; echo closed')"
check_eq "#4830 closing removes the lock with the folder" "gone" "$([ -e "$lock" ] && echo left || echo gone)"
run_sh 'gha_checkpoint_open busy k; GHA_SAID=low; gha_stop_exit "the reader"' >/dev/null 2>&1
ck="$(ls -d "$GH_ALLOWANCE_CHECKPOINT_DIR"/busy/*)"; lock="${ck%/*}/.${ck##*/}.lock"
check_eq "#4830 a run that stops for the allowance lets go of the lock and keeps the folder to resume" "gone|kept" "$([ -e "$lock" ] && echo left || echo gone)|$([ -d "$ck" ] && echo kept || echo gone)"

# The sweep never removes a folder a live run has open, however long it has been left.
scenario
fake_ckpt other "$H1" 25; printf '%s\n' "$$" > "$GH_ALLOWANCE_CHECKPOINT_DIR/other/.$H1.lock"
run_sh 'gha_checkpoint_open sweep2 k' >/dev/null
check_eq "#4830 a folder left 25 hours whose run still lives is kept by the sweep" "left" "$(here "$GH_ALLOWANCE_CHECKPOINT_DIR/other/$H1")"

cat > "$WORKDIR/held.py" <<'PYH'
import os, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_allowance
gh_allowance.checkpoint_open("pyheld", "k")
folder = os.environ["GHA_CHECKPOINT"]
lock = os.path.join(os.path.dirname(folder), "." + os.path.basename(folder) + ".lock")
print("mine", open(lock).read().split()[0] == str(os.getpid()))
with open(lock, "w") as f:
    f.write(sys.argv[2] + "\n")
try:
    gh_allowance.checkpoint_open("pyheld", "k")
    print("opened twice")
except gh_allowance.CheckpointHeld as e:
    print("held", "GHA_CHECKPOINT" in os.environ)
PYH
scenario
out="$(python3 "$WORKDIR/held.py" "$DIR/lib" "$$" 2>&1)"
check "#4830 Python: the lock holds the Python process's own pid, not the helper's" "mine True" "$out"
check "#4830 Python: a checkpoint another live run holds raises CheckpointHeld, with no checkpoint set" "held False" "$out"

cat > "$WORKDIR/ckpt.py" <<'PYC'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import gh_allowance
resumed, kept = gh_allowance.checkpoint_open("py", "k")
print("resumed", resumed, "kept", kept, "now", gh_allowance.checkpoint_value("now", sys.argv[2]))
print(gh_allowance.run(["api", "x"]).stdout.strip(), "replays", gh_allowance.replays())
if sys.argv[3] == "close":
    gh_allowance.checkpoint_close()
PYC
scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[2]'
out1="$(python3 "$WORKDIR/ckpt.py" "$DIR/lib" 5 keep 2>&1)"
out2="$(python3 "$WORKDIR/ckpt.py" "$DIR/lib" 6 close 2>&1)"
check "#4830 Python: a first run starts the checkpoint" "resumed None kept 0 now 5" "$out1"
check "#4830 Python: the next run resumes it, its pinned value and its answer read back" $'resumed 1796938000 kept 1 now 5\n[1] replays 1' "$out2"
check_eq "#4830 Python: ... GitHub asked once over both runs" "1" "$(calls)"
check_eq "#4830 Python: closing it removes it" "" "$(ls "$GH_ALLOWANCE_CHECKPOINT_DIR"/py/ 2>/dev/null)"

scenario $'core 4000 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[2]'
out="$(run_sh 'gha_checkpoint_open child k; bash '"$(printf %q "$LIB")"' call api x; gha_checkpoint_release')"
check_eq "#5757 a child process of a run with a checkpoint keeps its answer there through the floor's file alone" "[1]" "$out"
out="$(run_sh 'gha_checkpoint_open child k; bash '"$(printf %q "$LIB")"' call api x')"
check_eq "#5757 ... and a resumed run's child reads it back" "[1]|1" "$out|$(calls)"
RUN_LIB=""
# =================================================================================================
# 13. TypeScript and JavaScript reach the library through mod-kit's hooks/ghallowance.ts, which builds
#     the command its call mode runs, with the run's id in it (#4886). Driven here by the real file,
#     against the real library, the way a hook runs it: no GHA_RUN inherited, each read a process of
#     its own, so only the id in the command can carry a stop from one read to the next.
# =================================================================================================
KIT="$DIR/../mods/mod-kit/hooks/ghallowance.ts"
cat > "$WORKDIR/kit.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { pathToFileURL } from 'node:url'
const [kitPath, lib, mode] = process.argv.slice(2)
const kit = await import(pathToFileURL(kitPath).href)
const read = (run, words) => {
  const [cmd, ...args] = kit.viaAllowance(run, words)
  const r = spawnSync(cmd, args, { encoding: 'utf8' })
  return { exitCode: r.status, stdout: r.stdout, stderr: r.stderr }
}
const a = kit.allowanceRun(lib, 'probe', 1796938000000)
if (mode === 'two') {
  const r1 = read(a, ['api', 'x']), r2 = read(a, ['api', 'x'])
  console.log(`rc1=${r1.exitCode} out1=${r1.stdout.trim()} stop1=${kit.allowanceStop(r1)}`)
  console.log(`rc2=${r2.exitCode} out2=${r2.stdout.trim()} stop2=${kit.allowanceStop(r2)}`)
} else if (mode === 'other') {
  read(a, ['api', 'x'])
  const b = kit.allowanceRun(lib, 'probe', 1796938000000)
  console.log(`ids differ=${a.run !== b.run} rc=${read(b, ['api', 'x']).exitCode}`)
} else if (mode === 'quiet') {
  const said = [read(a, ['api', 'x']), read(a, ['pr', 'list', '--repo', 'a/b']), read(a, ['api', 'y'])].map(r => kit.allowanceWarning(r.stderr))
  console.log(`warned=${said.map(w => (w === null ? 0 : 1)).join(',')} first=${said[0] ?? ''}`)
} else if (mode === 'once') {
  const r = read(a, ['api', 'x'])
  console.log(`rc=${r.exitCode} out=${r.stdout.trim()}`)
}
JS
kit(){ env -u GHA_RUN node --experimental-strip-types --no-warnings "$WORKDIR/kit.mjs" "$KIT" "$LIB" "$@" 2>&1; }
if [ ! -f "$KIT" ]; then
  bad "#4886 mod-kit's hooks/ghallowance.ts exists"
elif ! command -v node > /dev/null 2>&1; then
  bad "#4886 node is installed, so the route from TypeScript can be driven"
else
  scenario $'graphql 480 5000 1796938557 -\t[1]' $'graphql 470 5000 1796938557 -\t[2]'
  out="$(kit two)"
  check "#4886 TypeScript: the answer that went under the floor is still handed back" "rc1=0 out1=[1] stop1=null" "$out"
  check "#4886 TypeScript: the next read of the run is refused with the distinct exit" "rc2=75 out2= " "$out"
  check "#4886 ... read as stopped, in the library's own words" "stop2=STOPPED FOR THE GITHUB ALLOWANCE: the graphql allowance has 480 of 5000 left" "$out"
  check_eq "#4886 ... and never reaches GitHub" "1" "$(calls)"
  scenario $'core 100 5000 1796938557 -\t[1]' $'core 4000 5000 1796938557 -\t[2]'
  out="$(kit other)"
  check "#4886 TypeScript: the stop is the run's, so a run of its own is not held by it" "ids differ=true rc=0" "$out"
  scenario
  out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-quiet" kit quiet)"
  check "#4886 TypeScript: a run whose reads carry no allowance header is told once, on its first read" "warned=1,0,0 first=gh-allowance: no allowance header was read" "$out"
  check_eq "#4886 ... and every read was still made" "3" "$(calls)"
  # A hook's own timeout kills bash but not the sleep under it, so the library must not retry there.
  scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
  out="$(GH_ALLOWANCE_RETRIES=3 kit once)"
  check "#4886 TypeScript: a read GitHub answers 502 is not tried again, even under an inherited setting" "rc=1 out=" "$out"
  check_eq "#4886 ... one call" "1" "$(calls)"
  check_eq "#4886 ... and no sleep" "" "$(sleeps)"
  scenario $'core 4000 5000 1796938557 - 429\t{"m":1}' $'core 3999 5000 1796938557 -\t[9]'
  out="$(GH_ALLOWANCE_WAIT=1 kit once)"
  check_eq "#4886 TypeScript: a read refused for the rate limit is not waited on, even under an inherited setting" "1" "$(calls)"
  check_eq "#4886 ... and no sleep" "" "$(sleeps)"
fi

# =================================================================================================
# 14. What one call costs beyond gh itself: every subshell is a fork of a shell holding this whole
#     library, and on macOS under load that fork, not gh, is the time (#4934). Counted by a DEBUG
#     trap that every subshell inherits under functrace, which notes each subshell once, at its
#     first command; the counter's own subshell for the caller's $( ) is one of those counted.
# =================================================================================================
cat > "$WORKDIR/count.sh" <<'CNT'
count(){ local _lvl=$BASH_SUBSHELL; : > "$FC"; set -o functrace
  trap '[ "$BASH_SUBSHELL" = "$_lvl" ] || { _lvl=$BASH_SUBSHELL; printf x >> "$FC"; }' DEBUG
  "$@"
  trap - DEBUG; set +o functrace; printf '%s' "$(wc -c < "$FC" | tr -d ' ')"; }
one_sub(){ x="$(echo a)"; }
two_subs(){ x="$(echo "$(echo a)")"; }
read1(){ ans="$(gha_gh api repos/a/b)"; }
write1(){ ans="$(gha_gh api -X POST repos/a/b)"; }
counts(){ gha_read_counts; }
replays1(){ gha_read_replays; }
CNT
export FC="$WORKDIR/forks"
scenario $'core 4904 5000 1796938557 -\t{"ok":1}' $'core 4903 5000 1796938557 -\t{"ok":2}' $'core 4902 5000 1796938557 -\t{"ok":3}'
out="$(run_sh ". $(printf %q "$WORKDIR/count.sh"); echo \"control=\$(count one_sub),\$(count two_subs) read=\$(count read1) again=\$(count read1) write=\$(count write1) counts=\$(count counts) tries=\$(gha_read_counts; echo \$GHA_N_TRIES) refused=\$(gha_read_counts; echo \$GHA_N_REFUSED)\"")"
check "#4934 the counter counts one subshell as one and a nested one as two, so its numbers mean something" "control=1,2 " "$out"
check "#4934 a read over the floor costs the caller's subshell and the helper's three: the answer's, and gh and its log's reader either side of the pipe" "read=4 again=4 " "$out"
check "#4934 so does a write" "write=4 " "$out"
check "#4934 reading the run's counts of tries and refusals starts no subshell" "counts=0 tries=0 refused=0" "$out"
check_eq "#4934 every call above reached the stand in gh" "3" "$(calls)"
scenario $'core 4000 5000 1796938557 - 502\t{"m":1}' $'core 4000 5000 1796938557 -\t[9]' $'core 0 5000 1796938557 - 403\t{"m":1}'
out="$(GH_ALLOWANCE_RETRIES=1 GH_ALLOWANCE_WAIT=0 run_sh 'gha_gh api repos/a/b >/dev/null; gha_gh api repos/a/c >/dev/null; gha_read_counts; echo "tries=$GHA_N_TRIES refused=$GHA_N_REFUSED same=$([ "$GHA_N_TRIES $GHA_N_REFUSED" = "$(gha_tries) $(gha_refused)" ] && echo yes || echo no)"')"
check "#4934 the counts read without a subshell are the counts gha_tries and gha_refused print" "tries=1 refused=1 same=yes" "$out"
scenario $'core 4000 5000 1796938557 -\t[1]'
RUN_LIB="$CKPT_LIB" run_sh 'gha_checkpoint_open cnt k; gha_gh api x' >/dev/null
out="$(RUN_LIB="$CKPT_LIB" run_sh ". $(printf %q "$WORKDIR/count.sh"); gha_checkpoint_open cnt k; gha_gh api x >/dev/null; echo \"replays=\$(count replays1) n=\$(gha_read_replays; echo \$GHA_N_REPLAYS) printed=\$(gha_replays)\"")"
check "#4934 reading a checkpoint's replays starts no subshell, and reads what gha_replays prints" "replays=0 n=1 printed=1" "$out"

# =================================================================================================
# 15. With no GH_ALLOWANCE_STATE_DIR, a run's files are kept in a folder of their own in TMPDIR, so
#     the day old sweep reads that folder and never the whole of TMPDIR, which on a Mac holds tens of
#     thousands of entries; the sweep's find took up to 5 seconds on the personal MacBook
#     (measured 2026-12-16 and 17, #5312). A process that sourced
#     an older copy of this library reads and writes the stop in TMPDIR itself, and one run can span
#     both copies, so the stop is also written there and held from either place.
# =================================================================================================
T="$WORKDIR/tmpdir"; G="$T/gh-allowance"; mkdir -p "$T" "$WORKDIR/findbin"
# A find that notes the folder each call was given, then runs the real one.
cat > "$WORKDIR/findbin/find" <<'FD'
#!/bin/bash
printf '%s\n' "$1" >> "$FIND_LOG"
exec /usr/bin/find "$@"
FD
chmod +x "$WORKDIR/findbin/find"
export FIND_LOG="$WORKDIR/find-log"
run_default(){ (unset GH_ALLOWANCE_STATE_DIR; export TMPDIR="$T/" PATH="$WORKDIR/findbin:$PATH"; run_sh "$1"); }
scenario $'core 300 5000 1796938557 -\t[1]' $'core 290 5000 1796938557 -\t[2]'
: > "$FIND_LOG"
out="$(run_default 'gha_gh api x >/dev/null; gha_gh api x; echo "rc=$?"')"
check "#5312 with no state folder set, a run under the floor is still held" "rc=75" "$out"
check_eq "#5312 ... and its stop is kept in TMPDIR's gh-allowance folder" "left" "$(here "$G/gh-allowance-stop.$GHA_RUN")"
check_eq "#5312 ... the sweep before it read only that folder, never the whole of TMPDIR" "$G" "$(sort -u "$FIND_LOG")"
check_eq "#5312 ... and the stop is written where an older copy of the library looks, in TMPDIR itself" "left" "$(here "$T/gh-allowance-stop.$GHA_RUN")"
check_eq "#5312 ... so an older copy in the same run, which reads TMPDIR itself, is held by it" "75" \
  "$(GH_ALLOWANCE_STATE_DIR="$T" run_sh 'gha_gh api x >/dev/null 2>&1; echo $?')"
check_eq "#5312 ... and gh was asked once in all" "1" "$(calls)"
# The other way round: a stop an older copy wrote in TMPDIR itself holds this copy's calls.
scenario $'core 4000 5000 1796938557 -\t[1]'
printf '9999999999\tthe core allowance has 300 of 5000 left\n' > "$T/gh-allowance-stop.$GHA_RUN"
out="$(run_default 'gha_gh api x; echo "rc=$?"; gha_stopped && echo "said=$GHA_SAID"')"
check "#5312 a stop an older copy of the library wrote in TMPDIR itself holds the run" "rc=75" "$out"
check "#5312 ... with that stop's sentence" "said=the core allowance has 300 of 5000 left" "$out"
check_eq "#5312 ... and gh is not asked" "0" "$(calls)"
# Once GitHub's reset has passed, the stop is lifted in both places.
scenario $'core 4000 5000 1796938557 -\t[1]'
mkdir -p "$G"
printf '1796938000\tlow\n' > "$G/gh-allowance-stop.$GHA_RUN"; printf '1796938000\tlow\n' > "$T/gh-allowance-stop.$GHA_RUN"
out="$(GH_ALLOWANCE_NOW=1796938001 run_default 'gha_gh api x; echo "rc=$?"')"
check "#5312 after the reset a stop kept in both places no longer holds" "rc=0" "$out"
check_eq "#5312 ... and both are removed" "gone|gone" "$(here "$G/gh-allowance-stop.$GHA_RUN")|$(here "$T/gh-allowance-stop.$GHA_RUN")"
# A gh whose log carries no allowance header leaves the run's said once marker in the folder too,
# and the sweep it starts reads only the folder.
scenario
: > "$FIND_LOG"
out="$(GH_ALLOWANCE_GH="$WORKDIR/bin/gh-quiet" run_default 'gha_gh api x')"
check "#5312 a run that read no allowance header says so" "not held to the allowance floor" "$out"
check_eq "#5312 ... its marker is kept in the folder" "left" "$(here "$G/gh-allowance-stop.$GHA_RUN.unread")"
check_eq "#5312 ... and nothing of it in TMPDIR itself" "gone" "$(here "$T/gh-allowance-stop.$GHA_RUN.unread")"
check_eq "#5312 ... and its sweep read only the folder" "$G" "$(sort -u "$FIND_LOG")"
# The sweep removes a day old stop from the folder, and the copy written beside it in TMPDIR with it,
# so writing that copy leaves nothing behind; a stop written in TMPDIR alone is left to the older
# copy of the library that wrote it, which still sweeps there.
scenario $'core 300 5000 1796938557 -\t[1]'
mkdir -p "$G"
for n in day fresh; do printf '1\tlow\n' > "$G/gh-allowance-stop.$n"; printf '1\tlow\n' > "$T/gh-allowance-stop.$n"; done
printf '1\tlow\n' > "$T/gh-allowance-stop.older"
touch -t "$(hours_ago 25)" "$G/gh-allowance-stop.day" "$T/gh-allowance-stop.day" "$T/gh-allowance-stop.older"
touch -t "$(hours_ago 23)" "$G/gh-allowance-stop.fresh" "$T/gh-allowance-stop.fresh"
run_default 'gha_gh api x >/dev/null'
check_eq "#5312 a stop left 25 hours in the folder is removed, with its copy in TMPDIR" "gone|gone" "$(here "$G/gh-allowance-stop.day")|$(here "$T/gh-allowance-stop.day")"
check_eq "#5312 ... while one left 23 hours stays in both places" "left|left" "$(here "$G/gh-allowance-stop.fresh")|$(here "$T/gh-allowance-stop.fresh")"
check_eq "#5312 ... and a stop in TMPDIR alone is not read by this copy's sweep" "left" "$(here "$T/gh-allowance-stop.older")"
# The folder is used only when it is a real folder of this user's: anything else in its place is
# never written through, and the run keeps its files in TMPDIR itself, as before.
scenario $'core 300 5000 1796938557 -\t[1]' $'core 290 5000 1796938557 -\t[2]'
rm -rf "$G"; mkdir -p "$WORKDIR/elsewhere"; ln -s "$WORKDIR/elsewhere" "$G"
out="$(run_default 'gha_gh api x >/dev/null; gha_gh api x; echo "rc=$?"')"
check "#5312 with a link in the folder's place the run is still held" "rc=75" "$out"
check_eq "#5312 ... nothing is written through the link" "" "$(ls -A "$WORKDIR/elsewhere")"
check_eq "#5312 ... and the stop is kept in TMPDIR itself" "left" "$(here "$T/gh-allowance-stop.$GHA_RUN")"
rm -f "$G"
# A caller's own GH_ALLOWANCE_STATE_DIR is used as it is, and no copy of the stop is left in TMPDIR.
scenario $'core 300 5000 1796938557 -\t[1]'
out="$(TMPDIR="$T/" run_sh 'gha_gh api x >/dev/null; gha_stopped && echo STOPPED')"
check "#5312 a state folder the caller set holds the run" "STOPPED" "$out"
check_eq "#5312 ... with its stop there" "left" "$(here "$GH_ALLOWANCE_STATE_DIR/gh-allowance-stop.$GHA_RUN")"
check_eq "#5312 ... and none in TMPDIR" "gone|gone" "$(here "$T/gh-allowance-stop.$GHA_RUN")|$(here "$G/gh-allowance-stop.$GHA_RUN")"
# The Python twin runs the same library, so it keeps the same folder.
scenario $'graphql 480 5000 1796938557 -\t[1]' $'graphql 470 5000 1796938557 -\t[2]'
out="$(unset GH_ALLOWANCE_STATE_DIR; TMPDIR="$T/" python3 "$WORKDIR/twin.py" "$DIR/lib" two 2>&1)"
check "#5312 Python: with no state folder set the run is held" "stopped:" "$out"
check_eq "#5312 Python: ... its stop is in TMPDIR's gh-allowance folder" "left" "$(here "$G/gh-allowance-stop.$GHA_RUN")"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
