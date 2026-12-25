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

JUDGE_LOG="$TMPROOT/judge-log-2021ctl"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#2021 the control: a setting of 500 from a start at 0 still makes the further reading and allows"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 the control made $n_calls judge calls, expected 2"; fi

JUDGE_LOG="$TMPROOT/judge-log-2021cap"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=95 REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 2 "#2021 a setting above 110 is held to 110, so 95 seconds in no reading starts"
want_stderr "ran out of time" "#2021 and the refusal says it ran out of time"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 a setting of 500 was not held to 110: 95 seconds in the gate made $n_calls judge calls, expected 0"; fi

NWN="$TMPROOT/no-whole-number"; mkdir -p "$NWN"
cp "$HOOK" "$NWN/require-tests-before-push.sh"
cp -RL "$DIR/lib" "$NWN/lib"
rm -f "$NWN/lib/whole-number.sh"
REAL_HOOK="$HOOK"; HOOK="$NWN/require-tests-before-push.sh"
if [ ! -e "$NWN/lib/whole-number.sh" ] && [ -f "$NWN/lib/push-changes.sh" ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 fixture: the copy without lib/whole-number.sh was not made as intended"; fi
JUDGE_LOG="$TMPROOT/judge-log-2021nw1"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_DEADLINE_SECONDS=1 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#2021 without lib/whole-number.sh the default deadline stands: a setting of 1 is not read, and the further reading runs"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 2 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh the gate made $n_calls judge calls, expected 2 under the default deadline"; fi
case "$ERR" in *'command not found'*) fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh the hook printed a shell error: $ERR" ;; *) pass=$((pass+1)) ;; esac
JUDGE_LOG="$TMPROOT/judge-log-2021nw2"; mkdir -p "$JUDGE_LOG"
W="$(mk_repo)"; seed_issue_push "$W"
SECONDS=95 REQUIRE_TESTS_DEADLINE_SECONDS=500 STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 2 "#2021 without lib/whole-number.sh the deadline is the default 110, so 95 seconds in no reading starts"
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 0 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2021 without lib/whole-number.sh, 95 seconds in, the gate made $n_calls judge calls, expected 0"; fi
HOOK="$REAL_HOOK"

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

TSTUB="$TMPROOT/timeout-stub"; mkdir -p "$TSTUB"
cat > "$TSTUB/timeout" <<'TSTUB'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$STUB_TIMEOUT_ARGS"
cat > /dev/null
exit 124
TSTUB
chmod +x "$TSTUB/timeout"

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

TARGS="$TMPROOT/timeout-args-2249full"; : > "$TARGS"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_TIMEOUT_ARGS="$TARGS" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push" "$TSTUB:$PATH_STUB"
want_allowed_notice "#2249 the control: a full length reading that times out is the DID NOT RUN allow, as before"
first_t="$(head -n 1 "$TARGS")"
if [ "$first_t" = 90 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #2249 started at 0, the first reading was given a timeout of [$first_t], expected the full 90"; fi

BRACE_COVERED="$(envelope 'Change 1 is covered: `busy(){ bash -c ". lib-ok.sh && f"; }` is expected to pass.

{"covered":[1]}')"
BRACE_BLOCK="$(envelope 'The change in `add(){ :; }` has no test.

{"verdict":"block","changes":[],"missing":["the add() fix"]}')"
TWO_ANSWERS="$(envelope '{"covered":[]}

Wait, correcting:

{"covered":[1]}')"
UNREADABLE='{"result":"I could not tell"}'

JUDGE_LOG="$TMPROOT/judge-log-3327a"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$BRACE_COVERED" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 0 "#3327 a further reading answering prose that quotes a brace before its JSON is read"
if [ "$(ledger_last 4)" = pass ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3327 the record says $(ledger_last 4), expected pass"; fi

W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="$BRACE_BLOCK" run_hook "$W" "git push"
want_code 2 "#3327 a first reading answering prose that quotes a brace is read as its verdict"
want_stderr "have no test covering them" "#3327 and refused for the missing test, not let through ungated"

JUDGE_LOG="$TMPROOT/judge-log-3327e"; mkdir -p "$JUDGE_LOG"
printf '%s\t%s\n' "$LATER_CALL" "$TWO_ANSWERS" > "$RULES"
W="$(mk_repo)"; seed_issue_push "$W"
STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#3327 a reply holding two different answers is not taken as either"
want_stderr "could not judge" "#3327 two different answers refuse as could not judge"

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
case "$ERR" in *'to its own branch'*) fail=$((fail+1)); echo "FAIL: #3327 an unreadable reading advises moving part of the work to its own branch, which does nothing for it" ;; *) pass=$((pass+1)) ;; esac
n_calls="$(calls_in "$JUDGE_LOG")"
if [ "$n_calls" = 4 ]; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #3327 a reading that never answers took $n_calls calls, expected 4 (first and three tries)"; fi
if [ "$(ledger_last 4)" = cantjudge ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #3327 the record says $(ledger_last 4), expected cantjudge"; fi
case "$(ledger_last 14)" in *'asked 3 times'*) pass=$((pass+1)) ;; *) fail=$((fail+1)); echo "FAIL: #3327 the record's detail does not say why the gate could not judge: [$(ledger_last 14)]" ;; esac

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
JUDGE_LOG="$TMPROOT/judge-log-3327g"; mkdir -p "$JUDGE_LOG"
printf 'NEW_FIELD_MARKER\t%s\n' "$COVERED_ONE" > "$RULES"
printf '%s\n' -500 > "$TMPROOT/clock-3327g"
W="$(mk_repo)"; seed_issue_push "$W"
REQUIRE_TESTS_CLOCK_FILE="$TMPROOT/clock-3327g" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" \
  run_hook "$W" "git push"
want_code 0 "#3327 a clock file holding a negative number is ignored"

printf 'calc.test.js\t%s\n' "$UNREADABLE" > "$TMPROOT/once-3327h"
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_ONCE="$TMPROOT/once-3327h" STUB_CLAUDE_OUT='{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the add() fix\"]}"}' \
  run_hook "$W" "git push"
want_code 2 "#3327 a first reading unreadable once is asked again and its verdict stands"
want_stderr "have no test covering them" "#3327 the second answer's refusal"
W="$(mk_repo)"; seed_source_and_test "$W"
STUB_CLAUDE_OUT="$UNREADABLE" run_hook "$W" "git push"
want_allowed_notice "#3327 a first reading never readable"
want_stderr "asked 3 times" "#3327 the notice says how many times the first reading was asked"

BOTH="$TMPROOT/judge-both-4555"
printf 'LATE_SOURCE_MARKER\tLATE_TEST_MARKER\t%s\n' "$COVERED_ONE" > "$BOTH"
printf '%s\t%s\n' "$LATER_CALL" "$COVERED_NONE" > "$RULES"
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
call="$(cat "$JUDGE_LOG/call.1" 2>/dev/null)"
case "$call" in *LATE_TEST_MARKER*) fail=$((fail+1)); echo "FAIL: #4555 the first reading held the covering test, so this case never exercised the parts" ;; *) pass=$((pass+1)) ;; esac
W="$(mk_repo)"; seed_late_source "$W" 36 90
STUB_CLAUDE_RULES="$RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#4555 a change no part of the tests covers is still refused"
want_stderr "have no test covering them" "#4555 as missing a test"
want_stderr "the stand in reading the new field" "#4555 naming the change that lacks one"
case "$ERR" in *'more than one reading holds'*) fail=$((fail+1)); echo "FAIL: #4555 code that fits one reading whole was said to be more than one reading holds" ;; *) pass=$((pass+1)) ;; esac
W="$(mk_repo)"; seed_late_source "$W" 80 90
LATE_RULES="$TMPROOT/judge-rules-5703-late"
printf '%s\t%s\nLATE_SOURCE_MARKER\t%s\n' "$LATER_CALL" "$COVERED_NONE" '{"result":"{\"verdict\":\"block\",\"changes\":[],\"missing\":[\"the late field\"]}"}' > "$LATE_RULES"
JUDGE_LOG="$TMPROOT/judge-log-5703-late"; mkdir -p "$JUDGE_LOG"
STUB_CLAUDE_BOTH="$BOTH" STUB_CLAUDE_LOG="$JUDGE_LOG" STUB_CLAUDE_RULES="$LATE_RULES" STUB_CLAUDE_OUT="$BLOCK_ONE" run_hook "$W" "git push"
want_code 2 "#5703 code past one reading is refused for the parts whose change no test covers, the stand in calling the late part covered only where it is shown beside the late test"
want_stderr "the stand in reading the new field" "#5703 the refusal names the change of the parts no test covers"
case "$ERR" in *"  - the late field"*) fail=$((fail+1)); echo "FAIL: #5703 the late part of the code was left untested, so it was not read beside the later part of the tests that covers it" ;; *) pass=$((pass+1)) ;; esac
beside=0; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -q LATE_SOURCE_MARKER "$f" && grep -q LATE_TEST_MARKER "$f" && beside=1; done
if [ "$beside" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5703 no reading held the late part of the code beside the late test"; fi
late_first=0; for f in "$JUDGE_LOG"/call.*; do [ -e "$f" ] && grep -q LATE_SOURCE_MARKER "$f" && ! grep -q LATE_TEST_MARKER "$f" && ! grep -q "$LATER_CALL" "$f" && late_first=1; done
if [ "$late_first" = 1 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: #5703 (control) no first reading held the late part of the code without its test, so the late part was never called untested and the row above proves nothing"; fi
want_stderr "every byte of it" "#5703 and says every byte of the code was read"
case "$ERR" in *'Judging the parts named above did not finish'*) fail=$((fail+1)); echo "FAIL: #5703 a refusal for a change no test covers, every part of the code read, says the judging of a part did not finish" ;; *) pass=$((pass+1)) ;; esac

SHIM_4969="$TMPROOT/shim-4969"; mkdir -p "$SHIM_4969"
for prog in grep awk sed cut tr wc cat head tail paste sort uniq python3 mktemp rm comm xargs; do
  printf '#!/bin/bash\nprintf "%%s\\n" "${0##*/}" >> "$SHIM_4969_LOG"\nPATH="$SHIM_4969_REAL"\nexec "${0##*/}" "$@"\n' > "$SHIM_4969/$prog"
  chmod +x "$SHIM_4969/$prog"
done
seed_many_4969() {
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
programs_4969() {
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
tail -n 1 "$LEDGER" > "$TMPROOT/ledger-4969.tsv"
report_4969="$(python3 "$DIR/lib/push-gate-report.py" --ledger "$TMPROOT/ledger-4969.tsv" --days 1 2>&1)"
if grep -Fq "ran out of time before a verdict 1 times, 0 of them with the judge already called" <<< "$report_4969"; then pass=$((pass+1))
else fail=$((fail+1)); echo "FAIL: #4969 the report did not read the refusal as one for time:"; echo "$report_4969"; fi

echo

require_tests_suite_result
