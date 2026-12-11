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

for f in "$LIB" "$PY"; do
  [ -f "$f" ] || { bad "#4841 $(basename "$f") exists"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }
done

# The stand in gh. Each call appends its arguments to $FAKE_LOG. It answers from $FAKE_DIR:
#   answers   one line per call, in order: "<resource> <remaining> <limit> <reset> <next url or ->"
#             then a tab and the body to print; a line whose resource is "none" logs no rate limit
#             headers (an answer served from gh's cache), and "fail" prints an error and exits 1.
# The log goes to standard error only under GH_DEBUG=api, as the real gh's does.
mkdir -p "$WORKDIR/bin"
cat > "$WORKDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
n=$(( $(wc -l < "$FAKE_LOG") ))
line="$(sed -n "${n}p" "$FAKE_DIR/answers")"
head="${line%%$'\t'*}"; body="${line#*$'\t'}"
read -r res rem lim rst next <<< "$head"
if [ "${GH_DEBUG:-}" = api ]; then
  {
    printf '* Request at 2026-12-10 16:17:37.392877 -0500 EST m=+0.045668918\n'
    printf '* Request to https://api.github.com/%s\n' "$2"
    printf '> GET /x HTTP/1.1\n> Authorization: token ████████████████████\n\n'
    printf 'query PullRequestList($owner: String!) {\n  repository(owner: $owner) { name }\n}\n'
    if [ "$res" = fail ]; then
      printf '* dial tcp: lookup api.github.com: no such host\n'
    else
      printf '< HTTP/2.0 200 OK\n< Content-Type: application/json; charset=utf-8\n'
      [ "$next" = - ] || printf '< Link: <%s>; rel="next", <https://api.github.com/x?page=9>; rel="last"\n' "$next"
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
GH
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/state"
mkdir -p "$GH_ALLOWANCE_STATE_DIR"
export GH_ALLOWANCE_NOW=1796938000      # 4:26 PM ET on 2026-12-10; the answers reset at 4:35 PM ET
unset GH_ALLOWANCE_FLOOR GHA_RUN 2>/dev/null || true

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
  printf '. %q || exit 99\n%s\n' "$LIB" "$1" > "$WORKDIR/driver.sh"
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

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
