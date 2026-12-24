#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/require-tests-before-push.sh"
. "$DIR/lib/require-tests-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/require-tests-suite-harness.sh is missing, so there is no stand in reviewer, scratch repository or gate call to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# --- claude-config#2021: the deadline setting's two untested edges ----------
# REQUIRE_TESTS_DEADLINE_SECONDS (#2009) can only end the further readings SOONER: it is capped at
# the hook's own 110, and it is read through lib/whole-number.sh, without which the 110 stands. The
# hook times itself with bash's SECONDS, which bash takes from the environment, so a run handed
# SECONDS=95 starts 95 seconds in: under a deadline of 110 that leaves 15, short of the 20 a further
# reading needs, and under anything past 115 it leaves enough. Every number here is one the hook or
# this test sets, not measured. That clock is what both edges are read through, with the judge
# stubbed as above; no real model is called.
#
# The control first: a run started at 0 under a setting of 500 makes the further reading, so a
# refusal below comes from the clock and the cap, not from the large value breaking the reading.
JUDGE_LOG="$TMPROOT/judge-log-2021ctl"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#2021 the control: a setting of 500 from a start at 0 still makes the further reading and allows"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 the control made $n_calls judge calls, expected 2"; fi

# 1. A setting above 110 is held to 110: 95 seconds in, it leaves no time for a further reading
# (a start this test sets, not measured).
JUDGE_LOG="$TMPROOT/judge-log-2021cap"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=95 REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 2 "#2021 a setting above 110 is held to 110, so 95 seconds in no reading starts"
want_stderr "ran out of time" "#2021 and the refusal says it ran out of time"
# None at all: 15 seconds is short of the 20 any reading needs, the first one included (#2249);
# both are numbers the hook and this test set, not measured.
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 a setting of 500 was not held to 110: 95 seconds in the gate made $n_calls judge calls, expected 0"; fi

# 2. Without lib/whole-number.sh the setting cannot be read, and the default 110 stands. A copy of
# the hook and its libraries with that one file taken away, so the real tree is never touched.
NWN="$TMPROOT/no-whole-number"; mkdir -p "$NWN"
cp "$HOOK" "$NWN/require-tests-before-push.sh"
cp -RL "$DIR/lib" "$NWN/lib"
rm -f "$NWN/lib/whole-number.sh"
REAL_HOOK="$HOOK"; HOOK="$NWN/require-tests-before-push.sh"
if [ ! -e "$NWN/lib/whole-number.sh" ] && [ -f "$NWN/lib/push-changes.sh" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 fixture: the copy without lib/whole-number.sh was not made as intended"; fi
# A setting of 1, unread, so the default leaves time for the further reading from a start at 0.
JUDGE_LOG="$TMPROOT/judge-log-2021nw1"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_DEADLINE_SECONDS=1 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#2021 without lib/whole-number.sh the default deadline stands: a setting of 1 is not read, and the further reading runs"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh the gate made $n_calls judge calls, expected 2 under the default deadline"; fi
case "$ERR" in *'command not found'*) fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh the hook printed a shell error: $ERR" ;; *) pass=$((pass+1)) ;; esac
# And the default is 110, not the setting taken raw: 95 seconds in, a setting of 500 still leaves
# no time for a further reading (a start this test sets, not measured).
JUDGE_LOG="$TMPROOT/judge-log-2021nw2"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=95 REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 2 "#2021 without lib/whole-number.sh the deadline is the default 110, so 95 seconds in no reading starts"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh, 95 seconds in, the gate made $n_calls judge calls, expected 0"; fi
HOOK="$REAL_HOOK"

# --- claude-config#2249: the FIRST reading keeps to the deadline too -------
# The further readings were started only with PART_MIN_SECONDS left and timed to end by the deadline
# (#1998), but the first was always given the full JUDGE_TIMEOUT of 90 however late it started. A
# slow scan of a large push before it left the call running past the 120 second hook limit, and
# the hook was killed with no reason given. Every number in this block is one the hook or this
# test sets, not measured. Now the first reading is not started
# with less than PART_MIN_SECONDS left, its timeout is what is left when that is less than 90, and a
# reading cut short by that shortened timeout is refused as could not judge, never let through: a
# killed hook was a refusal already, so no push refused today is allowed by this.
#
# 1. Too late to start: 95 seconds in (a start this test sets) leaves 15, and no reading is made.
JUDGE_LOG="$TMPROOT/judge-log-2249late"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=95 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#2249 a first reading with 15 seconds left is refused"
want_stderr "could not judge" "#2249 as could not judge"
want_stderr "ran out of time" "#2249 saying it ran out of time"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2249 with 15 seconds left the gate still made $n_calls judge calls, expected 0"; fi
if [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2249 the late start is recorded as $(ledger_last 4), expected cantjudge"; fi

# A stand in for `timeout`, first on the PATH, that records the seconds it was handed and answers
# as GNU timeout does when the time runs out (124), without running the judge: what a slow judge
# looks like to the gate, with no real wait.
TSTUB="$TMPROOT/timeout-stub"; mkdir -p "$TSTUB"
cat > "$TSTUB/timeout" <<'TSTUB'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$STUB_TIMEOUT_ARGS"
cat > /dev/null
exit 124
TSTUB
chmod +x "$TSTUB/timeout"

# 2. Started 60 seconds in, the first reading is given the 50 left, not 90, and when it runs out
# the push is refused as could not judge, never the DID NOT RUN allow. These are numbers this test
# sets, not measured.
TARGS="$TMPROOT/timeout-args-2249short"; : > "$TARGS"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=60 STUB_TIMEOUT_ARGS="$TARGS" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push" "$TSTUB:$PATH_STUB"
want_code 2 "#2249 a first reading cut short by the deadline is refused"
want_stderr "could not judge" "#2249 a reading cut short is could not judge"
want_stderr "deadline" "#2249 naming the deadline it was cut short by"
case "$OUT$ERR" in *"DID NOT RUN"*) fail=$((fail+1)); echo "FAIL: #2249 a reading cut short by the deadline was let through ungated" ;; *) pass=$((pass+1)) ;; esac
first_t="$(head -n 1 "$TARGS")"
if [ -n "$first_t" ] && [ "$first_t" -ge 45 ] && [ "$first_t" -le 50 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2249 started 60 seconds in, the first reading was given a timeout of [$first_t], expected the 50 or so left"; fi
if [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #2249 the reading cut short is recorded as $(ledger_last 4), expected cantjudge"; fi

# 3. The control: started at 0 the first reading keeps its full 90, and a judge that times out
# there is still the DID NOT RUN allow it was, so the change narrows only the late start.
TARGS="$TMPROOT/timeout-args-2249full"; : > "$TARGS"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_TIMEOUT_ARGS="$TARGS" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push" "$TSTUB:$PATH_STUB"
want_allowed_notice "#2249 the control: a full length reading that times out is the DID NOT RUN allow, as before"
first_t="$(head -n 1 "$TARGS")"
if [ "$first_t" = 90 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2249 started at 0, the first reading was given a timeout of [$first_t], expected the full 90"; fi

# --- claude-config#3327: one unreadable reading must not decide a push --------------------------
# On 2026-11-19 and 2026-11-20 the push of fix/3252 was refused as could not judge, then the same
# head passed on a resend. Its one further reading had answered prose before its JSON, and the prose
# quoted a shell function, busy(){ ...; }: the reply was read from its FIRST brace to its LAST, which
# is not JSON, so a readable {"covered":[1]} counted as no answer. The replies below are shaped on
# those two (the judge transcripts of 2026-11-19 16:01 and 2026-11-20 08:13 ET).
BRACE_COVERED="$(envelope 'Change 1 is covered: `busy(){ bash -c ". lib-ok.sh && f"; }` is expected to pass.

{"covered":[1]}')"
BRACE_BLOCK="$(envelope 'The change in `add(){ :; }` has no test.

{"verdict":"block","changes":[],"missing":["the add() fix"]}')"
TWO_ANSWERS="$(envelope '{"covered":[]}

Wait, correcting:

{"covered":[1]}')"
UNREADABLE='{"result":"I could not tell"}'

# A further reading whose prose quotes a brace before its answer is read, and the push allowed.
JUDGE_LOG="$TMPROOT/judge-log-3327a"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$BRACE_COVERED" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#3327 a further reading answering prose that quotes a brace before its JSON is read"
if [ "$(ledger_last 4)" = pass ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3327 the record says $(ledger_last 4), expected pass"; fi

# The same reply shape from the FIRST reading is a verdict, not a fail open: a refusal for the
# missing test, where the push used to go through ungated.
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="$BRACE_BLOCK" run_hook "$W" "git push"
want_code 2 "#3327 a first reading answering prose that quotes a brace is read as its verdict"
want_stderr "have no test covering them" "#3327 and refused for the missing test, not let through ungated"

# Two different answers in one reply are not read as either: still could not judge, never allowed.
JUDGE_LOG="$TMPROOT/judge-log-3327e"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$TWO_ANSWERS" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3327 a reply holding two different answers is not taken as either"
want_stderr "could not judge" "#3327 two different answers refuse as could not judge"

# A further reading that answers unreadably ONCE is asked again, and the second answer decides.
JUDGE_LOG="$TMPROOT/judge-log-3327c"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
printf '%s\t%s\n' "$LATER_CALL" "$UNREADABLE" > "$TMPROOT/once-3327c"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_ONCE="$TMPROOT/once-3327c" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#3327 a further reading unreadable once is asked again and the push allowed"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 3 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3327 an unreadable reading asked again took $n_calls calls, expected 3 (first, unreadable, again)"; fi
if [ ! -e "$TMPROOT/once-3327c" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3327 the unreadable answer was never given, so this case did not exercise asking again"; fi

# A further reading that never answers readably: asked a set number of times, then refused as could
# not judge, saying how many times it asked, which files that reading held, that nothing in the push
# needs to change, and that the gate reads the branch as checked out, so fewer commits do not help.
JUDGE_LOG="$TMPROOT/judge-log-3327d"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$UNREADABLE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3327 a reading that never answers readably still refuses"
want_stderr "could not judge" "#3327 as could not judge"
want_stderr "asked 3 times" "#3327 saying how many times it asked"
want_stderr "tests/stand-in.test.js" "#3327 naming the files that reading held"
want_stderr "same push again" "#3327 saying the same push can be sent again"
want_stderr "checked out" "#3327 saying the gate reads the branch as checked out"
case "$ERR" in *'fewer commits'*) fail=$((fail+1)); echo "FAIL: #3327 an unreadable reading still advises pushing fewer commits" ;; *) pass=$((pass+1)) ;; esac
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 4 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3327 a reading that never answers took $n_calls calls, expected 4 (first and three tries)"; fi
if [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3327 the record says $(ledger_last 4), expected cantjudge"; fi
case "$(ledger_last 14)" in *'asked 3 times'*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #3327 the record's detail does not say why the gate could not judge: [$(ledger_last 14)]" ;; esac

# No time left to ask again: the clock jumps while the unreadable reading runs (no real wait), so
# the gate refuses after one try, saying there was no time to ask again, never asking past its deadline.
JUDGE_LOG="$TMPROOT/judge-log-3327f"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$UNREADABLE" > "$RULES"
printf '%s\t%s\n' "$LATER_CALL" 200 > "$TMPROOT/clock-at-3327f"
: > "$TMPROOT/clock-3327f"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_CLOCK_FILE="$TMPROOT/clock-3327f" STUB_CLAUDE_CLOCK_AT="$TMPROOT/clock-at-3327f" \
  STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3327 an unreadable reading with no time left refuses"
want_stderr "no time" "#3327 saying there was no time to ask again"
want_stderr "how busy the Mac is" "#3327 with the advice for running out of time, not for a reviewer that failed"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3327 with no time left the gate made $n_calls calls, expected 2"; fi
# The clock file can only move the clock forward: a value that is not a whole number above zero is
# ignored, and the push is read as usual.
JUDGE_LOG="$TMPROOT/judge-log-3327g"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
printf '%s\n' -500 > "$TMPROOT/clock-3327g"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_CLOCK_FILE="$TMPROOT/clock-3327g" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#3327 a clock file holding a negative number is ignored"

# The first reading unreadable once is asked again too, and its second answer decides: a refusal for
# the missing test where the push used to go through ungated.
printf 'calc.test.js\t%s\n' "$UNREADABLE" > "$TMPROOT/once-3327h"
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_ONCE="$TMPROOT/once-3327h" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add() fix\"]}"}' \
  run_hook "$W" "git push"
want_code 2 "#3327 a first reading unreadable once is asked again and its verdict stands"
want_stderr "have no test covering them" "#3327 the second answer's refusal"
# And one that never answers readably still fails open as before, saying how many times it asked.
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="$UNREADABLE" run_hook "$W" "git push"
want_allowed_notice "#3327 a first reading never readable"
want_stderr "asked 3 times" "#3327 the notice says how many times the first reading was asked"

# --- claude-config#4555: a change is read beside every part of the tests ------------------------
# The test changes past the first reading's share go to further readings, each shown the code
# again. The code was cut at half a reading whenever the tests were large too, so a change past
# that cut was in front of no reading at all: its test, in whichever part, was never read beside
# it, and the push was refused as untested. Now code that fits a reading beside a quarter of one
# for tests is shown whole in every reading.
#
# The stand in calls the change covered only when one input holds the change AND its test.
BOTH="$TMPROOT/judge-both-4555"
printf 'LATE_SOURCE_MARKER\tLATE_TEST_MARKER\t%s\n' "$COVERED_ONE" > "$BOTH"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
# Code past half a reading, which fits one beside a quarter of a reading of tests (the sizes are
# the fixture's own, not measured): the change at its end is in every reading, so the reading that
# holds its test holds it too.
JUDGE_LOG="$TMPROOT/judge-log-4555a"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_late_source "$W" 36 90
STUB_CLAUDE_BOTH="$BOTH" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#4555 a change past half a reading of code, its test in a later part, is read beside that test and allowed"
n_calls="$(calls_in "$JUDGE_LOG")"
unseen=0; big=0; n=1
while [ "$n" -le "$n_calls" ]; do
  call="$(cat "$JUDGE_LOG/call.$n" 2>/dev/null)"
  case "$call" in *LATE_SOURCE_MARKER*) ;; *) unseen=$((unseen + 1)) ;; esac
  [ "${#call}" -gt 70000 ] && big=1
  n=$((n + 1))
done
if [ "$n_calls" -ge 2 ] 2>/dev/null && [ "$unseen" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #4555 $unseen of $n_calls readings were not shown the change at the end of the code"; fi
if [ "$big" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4555 a reading was sent more than 70,000 bytes"; fi
# The control: the first reading did not hold the test, so the pass came from a later reading.
call="$(cat "$JUDGE_LOG/call.1" 2>/dev/null)"
case "$call" in *LATE_TEST_MARKER*) fail=$((fail+1)); echo "FAIL: #4555 the first reading held the covering test, so this case never exercised the parts" ;; *) pass=$((pass+1)) ;; esac
# The same push with no test for the change in any part is still refused, naming the change.
W="$(mk_repo)"; seed_late_source "$W" 36 90
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a change no part of the tests covers is still refused"
want_stderr "have no test covering them" "#4555 as missing a test"
want_stderr "the stand in reading the new field" "#4555 naming the change that lacks one"
case "$ERR" in *'shown to no reading'*) fail=$((fail+1)); echo "FAIL: #4555 code every reading was shown whole was called unseen" ;; *) pass=$((pass+1)) ;; esac
W="$(mk_repo)"; seed_late_source "$W" 80 90
STUB_CLAUDE_BOTH="$BOTH" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#5703 code past one reading, each part of which the judge calls untested, is refused"
want_stderr "the stand in reading the new field" "#5703 the refusal names the change"
want_stderr "every byte of it" "#5703 and says every byte of the code was read"
case "$ERR" in *'shown to no reading'*) fail=$((fail+1)); echo "FAIL: #5703 a refusal still says code was shown to no reading" ;; *) pass=$((pass+1)) ;; esac

# --- #4969: the gate's work grows with the files a push carries by work in the shell ----------
# Claude Code stops a hook at its 120 second limit (a setting, not measured) and refuses the push
# with no reason, so the work before a reading must not start programs per pattern or rescan the
# whole diff for each file. The programs named in the list below are counted, each through a stand
# in that logs its name, on a push of 10 files and on one of 70: the 60 more files may cost fewer
# than two of them each. A program not in the list is not counted. Both runs must be let through
# and count at least one program, or nothing was measured and the check fails.
SHIM_4969="$TMPROOT/shim-4969"; mkdir -p "$SHIM_4969"
for prog in grep awk sed cut tr wc cat head tail paste sort uniq python3 mktemp rm comm xargs; do
  printf '#!/bin/bash\nprintf "%%s\\n" "${0##*/}" >> "$SHIM_4969_LOG"\nPATH="$SHIM_4969_REAL"\nexec "${0##*/}" "$@"\n' > "$SHIM_4969/$prog"
  chmod +x "$SHIM_4969/$prog"
done
seed_many_4969() {   # $1 = repo  $2 = how many source files, each with a test file beside it
  (
    cd "$1" || exit 1
    mkdir -p lib tests
    i=0
    while [ "$i" -lt "$2" ]; do
      printf 'export function f%s(a) {\n  try { return a + %s; } catch (e) { throw e; }\n}\n' "$i" "$i" > "lib/f$i.js"
      printf 'test("f%s", () => { expect(f%s(1)).toBe(%s); });\n' "$i" "$i" "$((i + 1))" > "tests/f$i.test.js"
      i=$((i + 1))
    done
    git add lib tests
    git commit -qm "add many"
  ) >/dev/null 2>&1
}
programs_4969() {   # $1 = how many source files; prints how many listed programs the gate started, nothing when the push was not let through
  local w log
  w="$(mk_repo)"; seed_many_4969 "$w" "$1"
  log="$TMPROOT/shim-4969-$1.log"; : > "$log"
  SHIM_4969_LOG="$log" SHIM_4969_REAL="$PATH_STUB" \
    STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' \
    run_hook "$w" "git push" "$SHIM_4969:$PATH_STUB"
  if [ "$CODE" != 0 ]; then
    echo "#4969 the push of $1 source files and their tests was not let through (exit $CODE): $ERR" >&2
    return 1
  fi
  wc -l < "$log" | tr -d ' '
}
small_4969="$(programs_4969 5)" || small_4969=""
large_4969="$(programs_4969 35)" || large_4969=""
case "$small_4969:$large_4969" in
  *[!0-9:]*|:*|*:|0*|*:0*)
    fail=$((fail+1)); echo "FAIL: #4969 a run was not let through or counted no program (10 files: [$small_4969], 70 files: [$large_4969]), so nothing was measured" ;;
  *)
    if [ $(( large_4969 - small_4969 )) -lt 120 ]; then pass=$((pass+1))
    else fail=$((fail+1)); echo "FAIL: #4969 the gate started $small_4969 programs for a push of 10 files and $large_4969 for one of 70, so the 60 more files cost $(( (large_4969 - small_4969) / 60 )) or more programs each, where fewer than 2 each was expected"; fi ;;
esac

# --- #4969: the gate keeps to its deadline while it reads the files, not only before a reading --
# With the deadline gone before the files are read, it refuses at once saying where it stopped,
# asks the judge nothing, and records the refusal, as it does for a reading cut short.
W="$(mk_repo)"; seed_source_and_test "$W"
printf '200\n' > "$TMPROOT/clock-4969"
JUDGE_LOG="$TMPROOT/judge-4969"; rm -rf "$JUDGE_LOG"; mkdir -p "$JUDGE_LOG"
REQUIRE_TESTS_CLOCK_FILE="$TMPROOT/clock-4969" STUB_CLAUDE_LOG="$JUDGE_LOG" \
  STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"pass\",\"changes\":[],\"missing\":[]}"}' run_hook "$W" "git push"
want_code 2 "#4969 a deadline gone while the files are read refuses"
want_stderr "ran out of time while reading the files this push carries" "#4969 the refusal says the time ran out while the files were read"
want_stderr "SKIP_TEST_CHECK=1" "#4969 the refusal names the override"
calls_4969=("$JUDGE_LOG"/call.*)
if [ ! -e "${calls_4969[0]}" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #4969 the judge was asked after the deadline had gone"; fi
if [ "$(ledger_last 3)" = tests ] && [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #4969 the refusal for time was not recorded as cantjudge, got [$(ledger_last 3) $(ledger_last 4)]"; fi
# The report reads that line as a refusal for time, not a block.
tail -n 1 "$LEDGER" > "$TMPROOT/ledger-4969.tsv"
report_4969="$(python3 "$DIR/lib/push-gate-report.py" --ledger "$TMPROOT/ledger-4969.tsv" --days 1 2>&1)"
if grep -Fq "ran out of time before a verdict 1 times, 0 of them with the judge already called" <<< "$report_4969"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #4969 the report did not read the refusal as one for time:"; echo "$report_4969"; fi

echo

require_tests_suite_result
